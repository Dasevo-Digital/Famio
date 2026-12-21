import 'package:famio/src/app.dart';
import 'package:famio/src/app_state.dart';
import 'package:famio/src/data/family_data.dart';
import 'package:famio/src/reminders/notification_permission.dart';
import 'package:famio/src/reminders/reminder_service.dart';
import 'package:famio/src/screens/settings_screen.dart';
import 'package:famio/src/screens/tasks_screen.dart';
import 'package:famio/src/widgets/notification_ask.dart';
import 'package:famio_client/famio_client.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _members =
    '[{"id":"m1","username":"mama","displayName":"Mama","isAdmin":true},'
    '{"id":"k1","username":"mia","displayName":"Mia","role":"child"}]';

/// What the device answers about notifications.
class _FakePlatform implements NotificationPermissionPlatform {
  _FakePlatform(this.state, {this.grants = true});

  /// True, false, or null where there is nothing to ask.
  bool? state;
  final bool grants;
  var requests = 0;

  @override
  Future<bool?> allowed() async => state;

  @override
  Future<bool> request() async {
    requests++;
    if (state == false && grants) state = true;
    return state ?? false;
  }
}

/// Famio asks for notifications where they are needed, not when it starts
/// or someone signs in (#503, App Review).
void main() {
  setUpAll(() => initializeDateFormatting('de'));
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const channel = MethodChannel('dexterous.com/flutter/local_notifications');

  group('starting the reminders asks nobody', () {
    late List<MethodCall> calls;

    void answer(Object? Function(MethodCall call) reply) {
      calls = [];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return reply(call);
      });
    }

    tearDown(() {
      messenger.setMockMethodCallHandler(channel, null);
      debugDefaultTargetPlatformOverride = null;
    });

    for (final (name, platform, register) in [
      (
        'iPhone',
        TargetPlatform.iOS,
        IOSFlutterLocalNotificationsPlugin.registerWith,
      ),
      (
        'Mac',
        TargetPlatform.macOS,
        MacOSFlutterLocalNotificationsPlugin.registerWith,
      ),
    ]) {
      test('$name: no question, and reminders all the same', () async {
        debugDefaultTargetPlatformOverride = platform;
        register();
        SharedPreferences.setMockInitialValues({});
        // Apple's platforms answer `initialize` with whether notifications
        // were allowed – false, as nobody was asked.
        answer((call) => call.method == 'initialize' ? false : null);
        final service = await ReminderService.create(
          await SharedPreferences.getInstance(),
        );
        expect(service, isNotNull);
        final init = calls.singleWhere((c) => c.method == 'initialize');
        expect(init.arguments['requestAlertPermission'], isFalse);
        expect(init.arguments['requestSoundPermission'], isFalse);
        expect(init.arguments['requestBadgePermission'], isFalse);
        expect(calls.where((c) => c.method == 'requestPermissions'), isEmpty);
      });
    }

    test('Android: no question for notifications', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      AndroidFlutterLocalNotificationsPlugin.registerWith();
      SharedPreferences.setMockInitialValues({});
      answer((call) => call.method == 'initialize' ? true : false);
      final service = await ReminderService.create(
        await SharedPreferences.getInstance(),
      );
      expect(service, isNotNull);
      expect(
        calls.where((c) => c.method == 'requestNotificationsPermission'),
        isEmpty,
      );
    });
  });

  group('NotificationAccess', () {
    late SharedPreferences prefs;
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
    });
    tearDown(
      () => NotificationAccess.platform = PluginNotificationPermission(),
    );

    test('allowing plans the reminders again', () async {
      final platform = _FakePlatform(false);
      NotificationAccess.platform = platform;
      var planned = 0;
      final access = NotificationAccess(prefs, onGranted: () => planned++);
      expect(await access.refresh(), isFalse);
      expect(access.missing, isTrue);
      expect(await access.request(), isTrue);
      expect(planned, 1);
      expect(access.asked, isTrue);
      expect(access.missing, isFalse);
    });

    test('a no from the device: still off, nothing planned again', () async {
      NotificationAccess.platform = _FakePlatform(false, grants: false);
      var planned = 0;
      final access = NotificationAccess(prefs, onGranted: () => planned++);
      expect(await access.request(), isFalse);
      expect(access.asked, isTrue);
      expect(access.missing, isTrue);
      expect(planned, 0);
    });

    test('back from the settings with notifications on', () async {
      final platform = _FakePlatform(false);
      NotificationAccess.platform = platform;
      var planned = 0;
      final access = NotificationAccess(prefs, onGranted: () => planned++);
      await access.refresh();
      platform.state = true;
      await access.refresh();
      expect(planned, 1);
      expect(platform.requests, 0);
    });
  });

  group('asking in context', () {
    late SyncEngine engine;
    late AppState state;
    late _FakePlatform platform;

    tearDown(
      () => NotificationAccess.platform = PluginNotificationPermission(),
    );

    Future<void> open(
      WidgetTester tester, {
      bool? allowed = false,
      Map<String, Object> prefs = const {},
    }) async {
      tester.view.physicalSize = const Size(1200, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({...prefs});
      FlutterSecureStorage.setMockInitialValues({});
      platform = _FakePlatform(allowed);
      NotificationAccess.platform = platform;
      state = AppState();
      await state.init();
      engine = SyncEngine(
        store: LocalStore.open(':memory:')..setMeta('members', _members),
        api: FamioApiClient('localhost:1'),
        memberId: 'm1',
      );
      state
        ..me = engine.members.first
        ..engine = engine;
      await tester.pumpWidget(FamioApp(state: state));
      await tester.pumpAndSettle();
    }

    Future<void> ask(WidgetTester tester) async {
      askForNotifications(tester.element(find.byType(Scaffold).first));
      await tester.pumpAndSettle();
    }

    testWidgets('Famio says why first, then the device asks, once', (
      tester,
    ) async {
      await open(tester);
      await ask(tester);
      expect(find.text('Mitteilungen erlauben?'), findsOneWidget);
      expect(platform.requests, 0);
      await tester.tap(find.text('Weiter'));
      await tester.pumpAndSettle();
      expect(platform.requests, 1);
      expect(state.notifications.asked, isTrue);
      // Allowed now: nothing more, the next time neither.
      await ask(tester);
      expect(find.text('Mitteilungen erlauben?'), findsNothing);
      expect(platform.requests, 1);
    });

    testWidgets('"Später" asks the device nothing, and Famio not again', (
      tester,
    ) async {
      await open(tester);
      await ask(tester);
      await tester.tap(find.text('Später'));
      await tester.pumpAndSettle();
      expect(platform.requests, 0);
      await ask(tester);
      expect(find.text('Mitteilungen erlauben?'), findsNothing);
      expect(platform.requests, 0);
    });

    testWidgets('allowed already, or nothing to ask: nothing new', (
      tester,
    ) async {
      for (final allowed in [true, null]) {
        await open(tester, allowed: allowed);
        await ask(tester);
        expect(find.byType(AlertDialog), findsNothing);
        expect(platform.requests, 0);
      }
    });

    testWidgets('saving a task with a reminder asks', (tester) async {
      await open(tester);
      engine.saveTask(
        Task(
          id: 't1',
          title: 'Müll rausbringen',
          createdAt: DateTime(2026, 11, 1),
          remindAt: DateTime.now().add(const Duration(days: 1)),
        ),
      );
      Navigator.of(
        tester.element(find.byType(Scaffold).first),
      ).push(MaterialPageRoute<void>(builder: (_) => const TasksScreen()));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Müll rausbringen'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Speichern'));
      await tester.pumpAndSettle();
      expect(find.text('Mitteilungen erlauben?'), findsOneWidget);
      await tester.tap(find.text('Weiter'));
      await tester.pumpAndSettle();
      expect(platform.requests, 1);
    });

    testWidgets('a task without a reminder does not ask', (tester) async {
      await open(tester);
      engine.saveTask(
        Task(id: 't1', title: 'Aufräumen', createdAt: DateTime(2026, 11, 1)),
      );
      Navigator.of(
        tester.element(find.byType(Scaffold).first),
      ).push(MaterialPageRoute<void>(builder: (_) => const TasksScreen()));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Aufräumen'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Speichern'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
    });

    testWidgets('the start page offers it while reminders cannot show', (
      tester,
    ) async {
      await open(tester);
      // Nothing planned: no hint.
      expect(find.byType(NotificationHint), findsOneWidget);
      expect(find.text('Erinnerungen als Mitteilung'), findsNothing);
      state.notifications.plannedReminders.value = 3;
      await tester.pumpAndSettle();
      expect(find.text('Erinnerungen als Mitteilung'), findsOneWidget);
      await tester.tap(find.text('Erlauben'));
      await tester.pumpAndSettle();
      expect(platform.requests, 1);
      expect(find.text('Erinnerungen als Mitteilung'), findsNothing);
    });

    testWidgets('the start page hint can be closed', (tester) async {
      await open(tester);
      state.notifications.plannedReminders.value = 3;
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(NotificationHint),
          matching: find.byTooltip('Ausblenden'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Erinnerungen als Mitteilung'), findsNothing);
      expect(state.notifications.hintHidden, isTrue);
      expect(platform.requests, 0);
    });

    testWidgets('settings show the switch only while it is off', (
      tester,
    ) async {
      await open(tester);
      final context = tester.element(find.byType(Scaffold).first);
      Navigator.of(
        context,
      ).push(MaterialPageRoute<void>(builder: (_) => const SettingsScreen()));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Mitteilungen sind aus'),
        300,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.tap(find.text('Erlauben').last);
      await tester.pumpAndSettle();
      expect(platform.requests, 1);
      expect(find.text('Mitteilungen sind aus'), findsNothing);
    });

    testWidgets('an adult opening the emergency setup is asked', (
      tester,
    ) async {
      await open(tester);
      Navigator.of(
        tester.element(find.byType(Scaffold).first),
      ).push(MaterialPageRoute<void>(builder: (_) => const SettingsScreen()));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Notfallknopf'),
        300,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.tap(find.text('Notfallknopf'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Damit dich ein SOS-Alarm aus der Familie'),
        findsOneWidget,
      );
    });
  });
}
