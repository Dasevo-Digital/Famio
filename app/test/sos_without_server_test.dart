// Without a server nobody can be alerted: the emergency button calls,
// texts and says so, instead of promising an alarm (#657).
import 'dart:async';

import 'package:famio/src/app.dart';
import 'package:famio/src/app_state.dart';
import 'package:famio/src/l10n.dart';
import 'package:famio/src/platform/live_activities.dart';
import 'package:famio/src/screens/sos_screens.dart';
import 'package:famio/src/sos/sos_controller.dart';
import 'package:famio/src/widgets/famio_tour.dart';
import 'package:famio_client/famio_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher_platform_interface/link.dart';
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';

const _members =
    '[{"id":"m1","username":"mama","displayName":"Mama","isAdmin":true},'
    '{"id":"m2","username":"papa","displayName":"Papa"}]';

class _Phone extends UrlLauncherPlatform {
  final calls = <String>[];

  /// Whether there is a phone to call with.
  bool starts = true;

  @override
  LinkDelegate? get linkDelegate => null;

  @override
  Future<bool> canLaunch(String url) async => true;

  @override
  Future<bool> launchUrl(String url, LaunchOptions options) async {
    calls.add(url);
    return starts;
  }
}

void main() {
  setUpAll(() => initializeDateFormatting('de'));

  const channel = MethodChannel('famio/sos');
  late SyncEngine engine;
  late _Phone phone;
  late List<String> native;
  late UrlLauncherPlatform before;

  setUp(() {
    native = [];
    before = UrlLauncherPlatform.instance;
    UrlLauncherPlatform.instance = phone = _Phone();
    TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          native.add(call.method);
          return call.method == 'sendSms' ? true : null;
        });
  });

  tearDown(() {
    SosController.current?.dispose();
    SosController.current = null;
    UrlLauncherPlatform.instance = before;
    TestWidgetsFlutterBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  Future<void> open(
    WidgetTester tester, {
    SosSettings settings = const SosSettings(siren: false),
    String members = _members,
  }) async {
    tester.view.physicalSize = const Size(1400, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final state = AppState();
    await state.init();
    engine = SyncEngine(
      store: LocalStore.open(':memory:')..setMeta('members', members),
      api: FamioApiClient.local(),
      memberId: 'm1',
    );
    engine.put(
      Collections.sosSettings,
      SosSettings.recordId,
      settings.toData(),
    );
    state
      ..me = engine.members.first
      ..engine = engine;
    await tester.pumpWidget(FamioApp(state: state));
    await tester.pumpAndSettle();
  }

  Future<void> hold(WidgetTester tester) async {
    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(SosHoldButton)),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(const Duration(milliseconds: 100));
    await gesture.up();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 16));
    await tester.pump(const Duration(seconds: 1));
  }

  /// Nothing on the screen may sound like a sent alarm or a bad connection.
  void promisesNothing() {
    for (final text in [
      tr.sosNoInternet,
      tr.sosAlarmCouldNotSent,
      tr.sosAlarmSent,
      tr.sosFamilyWasAlertedSees,
      tr.sosParentsGotTextMessage,
    ]) {
      expect(find.text(text), findsNothing, reason: text);
    }
    expect(LiveActivities.sos.value, isNull, reason: 'no alarm is running');
  }

  testWidgets('with a number: calls and texts, and says whom', (tester) async {
    await open(
      tester,
      settings: const SosSettings(siren: false, phones: {'m2': '0152 222'}),
    );
    await tester.tap(find.byType(SosHoldButton));
    await tester.pump();
    expect(find.text(tr.sosLocalHold), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));

    await hold(tester);
    expect(phone.calls, ['tel:0152222']);
    expect(native, contains('sendSms'));
    expect(find.text(tr.sosLocalCalling('Papa')), findsOneWidget);
    expect(find.text(tr.sosLocalTextSent), findsOneWidget);
    promisesNothing();
    // The emergency number is at hand, too.
    await tester.tap(find.text(tr.sosCall112));
    await tester.pump();
    expect(phone.calls.last, 'tel:112');
    await tester.tap(find.text(tr.sosIAmSafeEnd));
    await tester.pumpAndSettle();
    expect(SosController.current, isNull);
  });

  testWidgets('without a number: says so before and offers 112', (
    tester,
  ) async {
    await open(tester);
    await tester.tap(find.byType(SosHoldButton));
    await tester.pump();
    expect(find.text(tr.sosLocalNoNumber), findsOneWidget);
    await tester.pumpAndSettle();
    await tester.tap(find.text(tr.sosLocalAddNumber));
    await tester.pumpAndSettle();
    expect(find.byType(SosSettingsScreen), findsOneWidget);
    Navigator.of(tester.element(find.byType(SosSettingsScreen))).pop();
    await tester.pumpAndSettle();

    await hold(tester);
    expect(phone.calls, isEmpty);
    expect(find.text(tr.sosLocalNobody), findsOneWidget);
    expect(find.text(tr.sosLocalNobodyText), findsOneWidget);
    expect(find.text(tr.commonCall), findsNothing);
    expect(find.text(tr.sosCall112), findsOneWidget);
    promisesNothing();
  });

  testWidgets('no phone to call with: names the number', (tester) async {
    await open(
      tester,
      settings: const SosSettings(
        siren: false,
        sms: false,
        call: {'m1': SosSettings.emergency},
      ),
    );
    phone.starts = false;
    await hold(tester);
    expect(find.text(tr.sosLocalCallFailed), findsOneWidget);
    expect(find.text(tr.sosLocalCallFailedText('112')), findsOneWidget);
    // It is the button above already.
    expect(find.text(tr.sosCall112), findsNothing);
    promisesNothing();
  });

  testWidgets('the settings promise no alarm to others', (tester) async {
    await open(
      tester,
      members: '[{"id":"m1","username":"mama","displayName":"Mama"}]',
    );
    unawaited(
      Navigator.of(tester.element(find.byType(SosHoldButton))).push(
        MaterialPageRoute<void>(builder: (_) => const SosSettingsScreen()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text(tr.sosLocalIntro), findsOneWidget);
    expect(find.text(tr.sosNotRescueService), findsOneWidget);
    expect(find.text(tr.sosLocalNoPerson), findsOneWidget);
    expect(find.text(tr.sosWhoGetsAlarms), findsNothing);
    expect(find.text(tr.sosStartPageBigKids), findsNothing);
    expect(find.text(tr.sosSosAlarmParents), findsNothing);
  });

  testWidgets('the tour neither', (tester) async {
    await open(tester);
    List<String> texts({required bool local}) => [
      for (final step in tourSteps(
        me: engine.members.first,
        sections: const [],
        local: local,
      ))
        step.text,
    ];
    expect(texts(local: true), contains(tr.tourSosLocalText));
    expect(texts(local: true), isNot(contains(tr.tourSosText)));
    expect(texts(local: false), contains(tr.tourSosText));
  });

  test('an alarm to the family is never called an emergency call', () {
    addTearDown(() => useLanguage('de'));
    for (final (language, wrong) in [
      ('en', 'emergency call'),
      ('es', 'llamada de emergencia'),
      ('de', 'notruf'),
    ]) {
      useLanguage(language);
      for (final text in [
        tr.sosHold3SecondsEmergency,
        tr.sosEmergencyCall,
        tr.sosEmergencyCallRunning,
        tr.liveSosRunning,
        tr.notificationsAskSos,
        tr.notificationsAskGeneral,
        tr.notificationsOffHint,
        tr.pushKindAlwaysSubtitle,
        tr.liveSettingSubtitleIos,
        tr.liveSettingSubtitleAndroid,
      ]) {
        expect(text.toLowerCase(), isNot(contains(wrong)));
      }
    }
  });
}
