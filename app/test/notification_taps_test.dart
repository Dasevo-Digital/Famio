// The notification settings show the last notifications tapped that reached
// Famio, and a reminder on trial (#666): whether reminders come on this
// device, and whether the system passes a tap on at all (#646).
import 'package:clock/clock.dart';
import 'package:famio/src/app_state.dart';
import 'package:famio/src/design/theme.dart';
import 'package:famio/src/platform/opened_files.dart';
import 'package:famio/src/reminders/notification_permission.dart';
import 'package:famio/src/reminders/notification_taps.dart';
import 'package:famio/src/reminders/reminder_service.dart';
import 'package:famio/src/screens/push_settings_screen.dart';
import 'package:famio_client/famio_client.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _channel = MethodChannel('dexterous.com/flutter/local_notifications');

class _Permission implements NotificationPermissionPlatform {
  _Permission(this.state);
  bool? state;

  @override
  Future<bool?> allowed() async => state;

  @override
  Future<bool> request() async => state ?? false;
}

void main() {
  setUpAll(() => initializeDateFormatting('de'));
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = binding.defaultBinaryMessenger;

  /// What the system was asked: planned notifications and cancelled ids.
  late List<Map<Object?, Object?>> planned;
  late List<Object?> cancelled;

  /// The answer to "did a notification start the app?".
  Map<String, Object?>? launch;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    planned = [];
    cancelled = [];
    launch = null;
    messenger.setMockMethodCallHandler(_channel, (call) async {
      switch (call.method) {
        case 'zonedSchedule':
          planned.add(call.arguments as Map<Object?, Object?>);
          return null;
        case 'cancel':
          cancelled.add(call.arguments);
          return null;
        case 'getNotificationAppLaunchDetails':
          return launch;
        case 'pendingNotificationRequests' || 'getActiveNotifications':
          return <Object?>[];
        default:
          return true;
      }
    });
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(_channel, null);
    ReminderService.onTapped = null;
    NotificationAccess.platform = PluginNotificationPermission();
  });

  Future<SharedPreferences> prefs() => SharedPreferences.getInstance();

  /// As an iPhone, for [body].
  Future<void> onIphone(Future<void> Function() body) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    IOSFlutterLocalNotificationsPlugin.registerWith();
    try {
      await body();
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  }

  /// The system hands over a tapped notification.
  Future<void> tapped(String? payload) => messenger.handlePlatformMessage(
    _channel.name,
    _channel.codec.encodeMethodCall(
      MethodCall('didReceiveNotificationResponse', {
        'notificationId': 1,
        'actionId': null,
        'input': null,
        'payload': payload,
        'notificationResponseType': 0,
      }),
    ),
    (_) {},
  );

  group('the list', () {
    test('says how Famio was, newest first, and keeps five', () async {
      final taps = NotificationTaps(await prefs());
      addTearDown(taps.dispose);
      var now = DateTime(2026, 12, 22, 9);
      void tap({bool target = true, bool started = false}) => withClock(
        Clock(() => now),
        () => taps.add(target: target, started: started),
      );

      tap(started: true);
      expect(taps.all.single, (
        at: DateTime(2026, 12, 22, 9),
        state: TapState.closed,
        target: true,
      ));

      // Open for a while: a banner over Famio itself.
      now = now.add(const Duration(minutes: 1));
      tap(target: false);
      expect(taps.all.first.state, TapState.open);
      expect(taps.all.first.target, isFalse);

      // The tap may arrive while Famio is still behind …
      for (final s in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
      ]) {
        binding.handleAppLifecycleStateChanged(s);
      }
      tap();
      expect(taps.all.first.state, TapState.background);

      // … or right after it came back.
      now = now.add(const Duration(minutes: 5));
      withClock(Clock(() => now), () {
        for (final s in [
          AppLifecycleState.hidden,
          AppLifecycleState.inactive,
          AppLifecycleState.resumed,
        ]) {
          binding.handleAppLifecycleStateChanged(s);
        }
      });
      now = now.add(const Duration(seconds: 1));
      tap();
      expect(taps.all.first.state, TapState.background);
      now = now.add(const Duration(seconds: 10));
      tap();
      expect(taps.all.first.state, TapState.open);
      expect(taps.all, hasLength(NotificationTaps.kept));
      tap();
      expect(taps.all, hasLength(NotificationTaps.kept));
      expect(taps.all.last.state, isNot(TapState.closed));
    });

    test('survives a restart, and what another version wrote', () async {
      final p = await prefs();
      final taps = NotificationTaps(p)..add(target: true, started: true);
      addTearDown(taps.dispose);
      final again = NotificationTaps(p);
      addTearDown(again.dispose);
      expect(again.all.single.state, TapState.closed);
      await p.setString(NotificationTaps.key, '[{"at":1,"state":"new"}]');
      expect(again.all, isEmpty);
      again.add(target: true);
      expect(again.all, hasLength(1));
      await again.clear();
      expect(p.containsKey(NotificationTaps.key), isFalse);
    });
  });

  group('every tapped notification is noted, with nothing of its content', () {
    test(
      'while Famio runs, also one without a target',
      () => onIphone(() async {
        final p = await prefs();
        final taps = NotificationTaps(p);
        addTearDown(taps.dispose);
        ReminderService.onTapped = taps.add;
        final opened = <NoticeTarget>[];
        final sub = ReminderService.taps.listen(opened.add);
        addTearDown(sub.cancel);
        await ReminderService.create(p);

        await tapped('child:mia-geheim');
        await tapped(null);
        await tapped('something unknown');
        expect([for (final t in taps.all) t.target], [false, false, true]);
        expect(opened, [const NoticeTarget.child('mia-geheim')]);
        expect(p.getString(NotificationTaps.key), isNot(contains('mia')));
        expect(p.getString(NotificationTaps.key), isNot(contains('child')));
      }),
    );

    test(
      'the one that started Famio, once',
      () => onIphone(() async {
        launch = {
          'notificationLaunchedApp': true,
          'notificationResponse': {
            'notificationId': 1,
            'payload': 'task:t1',
            'notificationResponseType': 0,
          },
        };
        final p = await prefs();
        final taps = NotificationTaps(p);
        addTearDown(taps.dispose);
        ReminderService.onTapped = taps.add;
        final reminders = (await ReminderService.create(p))!;
        expect(await reminders.launchTarget(), const NoticeTarget.task('t1'));
        expect(await reminders.launchTarget(), isNull);
        expect(taps.all.single.state, TapState.closed);
        expect(taps.all.single.target, isTrue);
      }),
    );

    test('those Android hands over itself, and links from ntfy', () async {
      const channel = MethodChannel('famio/open_file');
      final waiting = <String?>['task:t1', null, 'notice:R4nd0mKeyOfANot_12'];
      messenger.setMockMethodCallHandler(
        channel,
        (call) async => waiting.removeAt(0),
      );
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final heard = <(bool, bool)>[];
      Future<NoticeTarget?> take() => OpenedFiles.takeTarget(
        // Offline: nothing opens, but the tap got here.
        resolve: (_) async => throw const ApiError(0, 'offline', ''),
        tapped: ({required target, started = false}) =>
            heard.add((target, started)),
      );
      expect(await take(), const NoticeTarget.task('t1'));
      expect(await take(), isNull);
      expect(await take(), isNull);
      // Nothing was waiting the second time.
      expect(heard, [(true, true), (true, false)]);
    });
  });

  group('the test reminder', () {
    test(
      'is planned like any other and opens the settings',
      () => onIphone(() async {
        final reminders = (await ReminderService.create(await prefs()))!;
        final before = DateTime.now();
        await reminders.scheduleTest();
        await reminders.scheduleTest();
        expect(planned, hasLength(2));
        expect({for (final p in planned) p['id']}, hasLength(1));
        expect(planned.last['title'], 'Testerinnerung');
        expect(
          NoticeTarget.decode(planned.last['payload'] as String?),
          const NoticeTarget.page(NoticeTarget.notifications),
        );
        final at = DateTime.parse('${planned.first['scheduledDateTime']}Z');
        expect(
          at.difference(before.toUtc()).inSeconds,
          inInclusiveRange(28, 31),
        );
        // Signing out takes it back; without one there is nothing to take.
        cancelled.clear();
        await reminders.clear();
        expect(cancelled, [planned.last['id']]);
        cancelled.clear();
        await reminders.clear();
        expect(cancelled, isEmpty);
      }),
    );

    Future<AppState> show(
      WidgetTester tester, {
      required bool? allowed,
      double text = 1,
    }) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      tester.platformDispatcher.textScaleFactorTestValue = text;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      SharedPreferences.setMockInitialValues({
        NotificationAccess.askedKey: true,
      });
      FlutterSecureStorage.setMockInitialValues({});
      NotificationAccess.platform = _Permission(allowed);
      final state = AppState();
      await state.init();
      state.debugReminders = await ReminderService.create(await prefs());
      await tester.pumpWidget(
        AppScope(
          state: state,
          child: MaterialApp(
            theme: famioTheme(Brightness.light),
            home: const Scaffold(
              body: SingleChildScrollView(child: ReminderTestCard()),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return state;
    }

    testWidgets('the button plans it and says what to do', (tester) async {
      await onIphone(() async {
        await show(tester, allowed: true);
        expect(find.text('Noch keine'), findsOneWidget);
        await tester.tap(find.text('Testerinnerung in 30 Sekunden'));
        await tester.pump();
        await tester.pump();
        expect(planned, hasLength(1));
        expect(find.textContaining('in etwa 30 Sekunden'), findsOneWidget);
        await tester.pumpAndSettle(const Duration(seconds: 5));
      });
    });

    testWidgets('with notifications off it says so and plans nothing', (
      tester,
    ) async {
      await onIphone(() async {
        final state = await show(tester, allowed: false);
        await state.notifications.refresh();
        await tester.tap(find.text('Testerinnerung in 30 Sekunden'));
        await tester.pump();
        await tester.pump();
        expect(planned, isEmpty);
        expect(find.textContaining('bis du Mitteilungen'), findsOneWidget);
        await tester.pumpAndSettle(const Duration(seconds: 5));
      });
    });

    testWidgets('a tap appears at once, also in large text', (tester) async {
      await onIphone(() async {
        final state = await show(tester, allowed: true, text: 2);
        state.notificationTaps
          ..add(target: true, started: true)
          ..add(target: false);
        await tester.pump();
        expect(tester.takeException(), isNull);
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        await expectLater(tester, meetsGuideline(textContrastGuideline));
        expect(find.text('Noch keine'), findsNothing);
        expect(find.textContaining('Famio war beendet'), findsOneWidget);
        expect(
          find.textContaining('Famio war offen · öffnet nur Famio'),
          findsOneWidget,
        );
      });
    });
  });
}
