import 'dart:async';

import 'package:famio/src/app.dart';
import 'package:famio/src/app_state.dart';
import 'package:famio/src/l10n.dart';
import 'package:famio/src/screens/sos_screens.dart';
import 'package:famio/src/sos/sos_controller.dart';
import 'package:famio_client/famio_client.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher_platform_interface/link.dart';
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';

const _members =
    '[{"id":"m1","username":"mama","displayName":"Mama","isAdmin":true},'
    '{"id":"m2","username":"papa","displayName":"Papa"},'
    '{"id":"k1","username":"mia","displayName":"Mia","role":"child"}]';

/// Records the calls (tel:) among the channel's methods.
class _Phone extends UrlLauncherPlatform {
  _Phone(this.events);

  final List<String> events;

  /// Whether the phone app takes the call.
  bool starts = true;

  @override
  LinkDelegate? get linkDelegate => null;

  @override
  Future<bool> canLaunch(String url) async => true;

  @override
  Future<bool> launchUrl(String url, LaunchOptions options) async {
    events.add(url);
    return starts;
  }
}

/// The emergency text without internet: Android sends it, an iPhone opens
/// it ready to send (#605).
void main() {
  setUpAll(() => initializeDateFormatting('de'));

  group('an iPhone without internet calls first (#605)', () {
    const channel = MethodChannel('famio/sos');
    late List<String> events;
    late Completer<bool> composer;
    late _Phone phone;
    late UrlLauncherPlatform before;

    void lifecycle(List<AppLifecycleState> states) {
      for (final state in states) {
        TestWidgetsFlutterBinding.instance.handleAppLifecycleStateChanged(
          state,
        );
      }
    }

    Future<void> moment([int ms = 20]) =>
        Future<void>.delayed(Duration(milliseconds: ms));

    setUp(() {
      TestWidgetsFlutterBinding.ensureInitialized();
      lifecycle([AppLifecycleState.resumed]);
      events = [];
      // The text stays open until the person taps Send or Cancel, or
      // Famio closes it.
      composer = Completer<bool>();
      before = UrlLauncherPlatform.instance;
      UrlLauncherPlatform.instance = phone = _Phone(events);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            events.add(call.method);
            switch (call.method) {
              case 'composeSms':
                return composer.future;
              case 'sendSms':
                return true;
              case 'dismissSms':
                if (!composer.isCompleted) composer.complete(false);
            }
            return null;
          });
    });
    tearDown(() {
      debugDefaultTargetPlatformOverride = null;
      UrlLauncherPlatform.instance = before;
      lifecycle([AppLifecycleState.resumed]);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    SosController offline({
      Duration callLeaveWait = const Duration(milliseconds: 60),
    }) {
      final engine = SyncEngine(
        store: LocalStore.open(':memory:')..setMeta('members', _members),
        api: FamioApiClient(
          'https://famio.test',
          httpClient: MockClient(
            (r) async => throw http.ClientException('offline', r.url),
          ),
        ),
        memberId: 'k1',
      );
      engine.put(
        Collections.sosSettings,
        SosSettings.recordId,
        SosSettings(
          siren: false,
          sms: true,
          call: const {'k1': SosSettings.emergency},
          phones: const {'m1': '0151 111', 'm2': '+49 152 222'},
        ).toData(),
      );
      return SosController(
        engine,
        device: 'Telefon',
        callLeaveWait: callLeaveWait,
      );
    }

    test(
      'the call goes out first, the text opens once Famio is back',
      () async {
        debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
        final sos = offline();
        var changes = 0;
        sos.addListener(() => changes++);
        final done = sos.trigger();
        await moment();
        expect(events, ['tel:112']);
        // The phone app takes over; while it has the screen, no text.
        lifecycle([
          AppLifecycleState.inactive,
          AppLifecycleState.hidden,
          AppLifecycleState.paused,
        ]);
        await moment(150);
        expect(events, ['tel:112']);
        lifecycle([
          AppLifecycleState.hidden,
          AppLifecycleState.inactive,
          AppLifecycleState.resumed,
        ]);
        await moment();
        expect(events, ['tel:112', 'composeSms']);
        expect(sos.smsSent, isFalse);
        // Sent after the call: the screen hears of it.
        final seen = changes;
        composer.complete(true);
        await done;
        expect(sos.smsSent, isTrue);
        expect(changes, greaterThan(seen));
      },
    );

    test('a text nobody answers does not hold up the call', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      final sos = offline();
      unawaited(sos.trigger());
      await moment(200);
      // The text is open and unanswered; the call went out before it.
      expect(events, ['tel:112', 'composeSms']);
      sos.stop();
    });

    test(
      'without the phone app coming up the text opens after a while',
      () async {
        debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
        final sos = offline(callLeaveWait: const Duration(milliseconds: 100));
        final done = sos.trigger();
        await moment();
        expect(events, ['tel:112']);
        await moment(200);
        expect(events, ['tel:112', 'composeSms']);
        composer.complete(false);
        await done;
        expect(sos.smsSent, isFalse);
      },
    );

    test('a call that cannot start opens the text at once', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      phone.starts = false;
      final sos = offline(callLeaveWait: const Duration(seconds: 30));
      final done = sos.trigger();
      await moment();
      expect(events, ['tel:112', 'composeSms']);
      composer.complete(true);
      await done;
      expect(sos.smsSent, isTrue);
    });

    test('ending the alarm closes the open text', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      final sos = offline();
      final done = sos.trigger();
      await moment(200);
      expect(events, ['tel:112', 'composeSms']);
      sos.stop();
      await done;
      expect(events, ['tel:112', 'composeSms', 'dismissSms']);
      expect(sos.smsSent, isFalse);
    });

    test('an alarm ended during the call opens no text afterwards', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      final sos = offline();
      final done = sos.trigger();
      await moment();
      lifecycle([AppLifecycleState.inactive, AppLifecycleState.hidden]);
      sos.stop();
      await done;
      lifecycle([AppLifecycleState.inactive, AppLifecycleState.resumed]);
      await moment(150);
      expect(events, ['tel:112']);
    });

    test('without a call the text opens right away', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      final sos = offline(callLeaveWait: const Duration(seconds: 30));
      final done = sos.trigger(call: false);
      await moment();
      expect(events, ['composeSms']);
      composer.complete(true);
      await done;
    });

    test('Android still texts on its own and calls right after', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final sos = offline(callLeaveWait: const Duration(seconds: 30));
      await sos.trigger();
      expect(events, ['sendSms', 'tel:112']);
      expect(sos.smsSent, isTrue);
      sos.stop();
      expect(events, isNot(contains('dismissSms')));
    });
  });

  group('an alarm without internet', () {
    const channel = MethodChannel('famio/sos');
    late List<MethodCall> calls;
    late bool sent;

    setUp(() {
      TestWidgetsFlutterBinding.ensureInitialized();
      calls = [];
      sent = true;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            return switch (call.method) {
              'composeSms' || 'sendSms' => sent,
              _ => null,
            };
          });
    });
    tearDown(() {
      debugDefaultTargetPlatformOverride = null;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    SosController offline({bool sms = true}) {
      final engine = SyncEngine(
        store: LocalStore.open(':memory:')..setMeta('members', _members),
        api: FamioApiClient(
          'https://famio.test',
          httpClient: MockClient(
            (r) async => throw http.ClientException('offline', r.url),
          ),
        ),
        memberId: 'k1',
      );
      engine.put(
        Collections.sosSettings,
        SosSettings.recordId,
        SosSettings(
          siren: false,
          sms: sms,
          phones: const {'m1': '0151 111', 'm2': '+49 152 222'},
        ).toData(),
      );
      return SosController(engine, device: 'Telefon');
    }

    List<String> methods() => [for (final c in calls) c.method];

    test('an iPhone opens the prepared text', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      final sos = offline();
      await sos.trigger(call: false);
      expect(sos.step, SosStep.offline);
      expect(methods(), contains('composeSms'));
      expect(methods(), isNot(contains('sendSms')));
      final args =
          calls.firstWhere((c) => c.method == 'composeSms').arguments as Map;
      expect(args['numbers'], ['0151111', '+49152222']);
      expect(args['text'], startsWith('SOS von Mia (Famio)'));
      expect(sos.smsSent, isTrue);
    });

    test('a cancelled text on the iPhone counts as not sent', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      sent = false;
      final sos = offline();
      await sos.trigger(call: false);
      expect(methods(), contains('composeSms'));
      expect(sos.smsSent, isFalse);
    });

    test('Android still sends on its own', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final sos = offline();
      await sos.trigger(call: false);
      expect(methods(), contains('sendSms'));
      expect(methods(), isNot(contains('composeSms')));
      expect(sos.smsSent, isTrue);
    });

    test('nothing is texted when it is switched off or on a desktop', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      await offline(sms: false).trigger(call: false);
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      await offline().trigger(call: false);
      expect(methods(), isNot(contains('composeSms')));
      expect(methods(), isNot(contains('sendSms')));
    });
  });

  group('the emergency settings', () {
    Future<void> open(WidgetTester tester) async {
      tester.view.physicalSize = const Size(900, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({'tour.offered': true});
      FlutterSecureStorage.setMockInitialValues({});
      final state = AppState();
      await state.init();
      final engine = SyncEngine(
        store: LocalStore.open(':memory:')..setMeta('members', _members),
        api: FamioApiClient('localhost:1'),
        memberId: 'm1',
      );
      state
        ..me = engine.members.firstWhere((m) => m.id == 'm1')
        ..engine = engine;
      await tester.pumpWidget(FamioApp(state: state));
      await tester.pump();
      Navigator.of(tester.element(find.byType(Scaffold).first)).push(
        MaterialPageRoute<void>(builder: (_) => const SosSettingsScreen()),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('an iPhone explains the text and Apple\'s Emergency SOS', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      try {
        await open(tester);
        expect(find.text(tr.sosIfPhoneOfflineTextApple), findsOneWidget);
        expect(find.text(tr.sosAppleEmergencySos), findsOneWidget);
        expect(find.textContaining('Android'), findsNothing);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    testWidgets('Android shows the plain switch', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      try {
        await open(tester);
        expect(
          find.text(tr.sosTextMessageWithoutInternetShort),
          findsOneWidget,
        );
        expect(find.text(tr.sosIfPhoneOfflineText), findsOneWidget);
        expect(find.text(tr.sosAppleEmergencySos), findsNothing);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  });
}
