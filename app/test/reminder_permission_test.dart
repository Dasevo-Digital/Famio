import 'package:famio/src/data/family_data.dart';
import 'package:famio/src/reminders/notification_permission.dart';
import 'package:famio/src/reminders/reminder_service.dart';
import 'package:famio_client/famio_client.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _members = '[{"id":"m1","username":"mama","displayName":"Mama"}]';

/// Apple's platforms take no reminder while notifications are not allowed,
/// and say nothing about it. Famio asks for them only once a reminder is
/// set (#503), so the very first reminders of a new iPhone never came: the
/// list of planned ones said they were planned, also after "Erlauben" and
/// the next start (#665).
void main() {
  setUpAll(() => initializeDateFormatting('de'));
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('dexterous.com/flutter/local_notifications');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  /// Whether the person allowed notifications.
  late bool allowed;

  /// What the system really has planned: titles by id.
  late Map<int, String> system;

  /// What Famio asked it to plan or cancel.
  late List<String> calls;

  /// The system does not say what it has planned.
  late bool silent;

  /// The one reminder the system refuses.
  String? refused;

  void use(TargetPlatform os) {
    debugDefaultTargetPlatformOverride = os;
    if (os == TargetPlatform.macOS) {
      MacOSFlutterLocalNotificationsPlugin.registerWith();
    } else {
      IOSFlutterLocalNotificationsPlugin.registerWith();
    }
  }

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    use(TargetPlatform.iOS);
    allowed = false;
    system = {};
    calls = [];
    silent = false;
    refused = null;
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'zonedSchedule':
          final args = call.arguments as Map<Object?, Object?>;
          calls.add('plan ${args['title']}');
          if (args['title'] == refused) {
            throw PlatformException(code: 'refused');
          }
          if (allowed) system[args['id'] as int] = '${args['title']}';
          return null;
        case 'show':
          final args = call.arguments as Map<Object?, Object?>;
          calls.add('show ${args['title']}');
          return null;
        case 'cancel':
          calls.add('cancel');
          system.remove(call.arguments);
          return null;
        case 'pendingNotificationRequests':
          if (silent) throw PlatformException(code: 'unavailable');
          return [
            for (final MapEntry(:key, :value) in system.entries)
              {'id': key, 'title': value},
          ];
        case 'getActiveNotifications':
          return <Object?>[];
        case 'requestPermissions':
          return allowed = true;
        case 'checkPermissions':
          return {
            'isEnabled': allowed,
            'isAlertEnabled': allowed,
            'isBadgeEnabled': allowed,
            'isSoundEnabled': allowed,
            'isProvisionalEnabled': false,
            'isCriticalEnabled': false,
            'isProvidesAppNotificationSettingsEnabled': false,
            'isCarPlayEnabled': false,
          };
        default:
          return true;
      }
    });
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    debugDefaultTargetPlatformOverride = null;
  });

  SyncEngine family({Duration remindIn = const Duration(hours: 2)}) =>
      SyncEngine(
        store: LocalStore.open(':memory:')..setMeta('members', _members),
        api: FamioApiClient('localhost:1'),
        memberId: 'm1',
      )..saveTask(
        Task(
          id: 't1',
          title: 'Zahnarzt anrufen',
          remindAt: DateTime.now().add(remindIn),
        ),
      );

  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 300));

  /// A start of the app.
  Future<ReminderService> start(SyncEngine engine) async {
    final reminders = (await ReminderService.create(
      await SharedPreferences.getInstance(),
    ))!;
    reminders.signingKey = () async => '0f' * 32;
    addTearDown(reminders.detach);
    reminders.attach(engine);
    await settle();
    return reminders;
  }

  for (final os in [TargetPlatform.iOS, TargetPlatform.macOS]) {
    test('a reminder set before allowing notifications comes after all '
        '(${os.name})', () async {
      use(os);
      final reminders = await start(family());
      expect(calls, ['plan Zahnarzt anrufen']);
      expect(system, isEmpty, reason: 'not allowed yet: dropped');

      // "Erlauben" on the start page or after saving the reminder.
      final access = NotificationAccess(
        await SharedPreferences.getInstance(),
        onGranted: reminders.refresh,
      );
      expect(await access.request(), isTrue);
      await settle();
      expect(system.values, ['Zahnarzt anrufen']);
    });
  }

  test('a device that lost reminders before gets them at the next '
      'start', () async {
    final engine = family();
    (await start(engine)).detach();
    expect(system, isEmpty);
    // Allowed since, by a Famio that did not plan them again.
    allowed = true;
    await start(engine);
    expect(system.values, ['Zahnarzt anrufen']);
  });

  test('what the system has is not planned again', () async {
    allowed = true;
    final engine = family();
    final reminders = await start(engine);
    expect(system, hasLength(1));
    calls.clear();
    reminders.refresh();
    await settle();
    reminders.detach();
    await start(engine);
    expect(calls, isEmpty);
  });

  test('one just coming up is not planned a second time', () async {
    allowed = true;
    final reminders = await start(
      family(remindIn: const Duration(milliseconds: 900)),
    );
    expect(system, hasLength(1));
    calls.clear();
    // The system took it a moment early.
    system.clear();
    reminders.refresh();
    await settle();
    expect(calls, isEmpty);
  });

  test('a system that does not say what it has: as planned', () async {
    allowed = true;
    final engine = family();
    final reminders = await start(engine);
    calls.clear();
    silent = true;
    reminders.refresh();
    await settle();
    expect(calls, isEmpty);
  });

  test('a kitchen timer started before allowing them rings too', () async {
    final reminders = await start(family());
    DateTime inMinutes(int n) => DateTime.now().add(Duration(minutes: n));
    await reminders.scheduleTimer(
      0,
      inMinutes(8),
      title: 'Nudeln',
      body: 'Schritt 1',
    );
    await reminders.scheduleTimer(
      1,
      inMinutes(20),
      title: 'Soße',
      body: 'Schritt 2',
    );
    await reminders.cancelTimer(1);
    expect(system, isEmpty);

    allowed = true;
    reminders.refresh();
    await settle();
    expect(system.values, unorderedEquals(['Nudeln', 'Zahnarzt anrufen']));

    // Stopped: it does not come back.
    await reminders.cancelTimer(0);
    reminders.refresh();
    await settle();
    expect(system.values, ['Zahnarzt anrufen']);
  });

  // One reminder ended the planning of all the others, until something
  // changed or six hours had passed (#379).
  group('one that cannot be planned', () {
    SyncEngine withLater(SyncEngine engine) {
      for (final h in [1, 2, 3]) {
        engine.saveTask(
          Task(
            id: 'later$h',
            title: 'Später $h',
            remindAt: DateTime.now().add(Duration(hours: h)),
          ),
        );
      }
      return engine;
    }

    test('due while planning: shown at once, the others are planned', () async {
      allowed = true;
      final engine = withLater(
        family(remindIn: const Duration(milliseconds: 300)),
      );
      final reminders = (await ReminderService.create(
        await SharedPreferences.getInstance(),
      ))!;
      // Slow enough for the first one to come due in between.
      reminders.signingKey = () async {
        await Future<void>.delayed(const Duration(milliseconds: 400));
        return '0f' * 32;
      };
      addTearDown(reminders.detach);
      reminders.attach(engine);
      await Future<void>.delayed(const Duration(milliseconds: 1200));
      expect(calls.where((c) => c.startsWith('show')), [
        'show Zahnarzt anrufen',
      ]);
      expect(
        system.values,
        unorderedEquals(['Später 1', 'Später 2', 'Später 3']),
      );
    });

    test('refused by the system: tried again the next time', () async {
      allowed = true;
      refused = 'Später 1';
      final reminders = await start(withLater(family()));
      expect(
        system.values,
        unorderedEquals(['Zahnarzt anrufen', 'Später 2', 'Später 3']),
      );
      refused = null;
      calls.clear();
      reminders.refresh();
      await settle();
      expect(calls, ['plan Später 1']);
      expect(system, hasLength(4));
    });
  });
}
