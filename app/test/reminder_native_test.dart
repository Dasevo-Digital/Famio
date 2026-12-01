import 'package:famio/src/data/family_data.dart';
import 'package:famio/src/environment.dart';
import 'package:famio/src/l10n.dart';
import 'package:famio/src/reminders/reminder_service.dart';
import 'package:famio_client/famio_client.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _members = '[{"id":"m1","username":"mama","displayName":"Mama"}]';

/// On Android the notification plugin keeps what it plans – title and
/// text, e.g. a child's name and a medicine – in plain preferences. Famio
/// plans its reminders in its own encrypted store there instead, and moves
/// what an older version planned (#609).
void main() {
  setUpAll(() => initializeDateFormatting('de'));
  TestWidgetsFlutterBinding.ensureInitialized();

  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const plugin = MethodChannel('dexterous.com/flutter/local_notifications');
  const native = MethodChannel('famio/reminders');

  /// What the plugin is asked to plan: title per id.
  late Map<int, String> pluginPlanned;
  late List<int> pluginCancelled;
  late List<int> pluginPending;

  /// What Famio's own store keeps: title per id; [keeps] false: the phone
  /// cannot write it.
  late Map<int, String> stored;
  late List<String> nativeCalls;
  late bool keeps;

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    AndroidFlutterLocalNotificationsPlugin.registerWith();
    SharedPreferences.setMockInitialValues({});
    pluginPlanned = {};
    pluginCancelled = [];
    pluginPending = [];
    stored = {};
    nativeCalls = [];
    keeps = true;
    messenger.setMockMethodCallHandler(plugin, (call) async {
      final args = call.arguments;
      switch (call.method) {
        case 'zonedSchedule':
          final map = args as Map;
          pluginPlanned[map['id'] as int] = map['title'] as String;
          return null;
        case 'cancel':
          pluginCancelled.add((args as Map)['id'] as int);
          return null;
        case 'pendingNotificationRequests':
          return [
            for (final id in pluginPending)
              {'id': id, 'title': 'alt', 'body': 'alt', 'payload': null},
          ];
        case 'getActiveNotifications':
          return [];
        default:
          return true;
      }
    });
    messenger.setMockMethodCallHandler(native, (call) async {
      final args = (call.arguments as Map?) ?? const {};
      nativeCalls.add(call.method);
      switch (call.method) {
        case 'schedule':
          if (!keeps) return false;
          stored[args['id'] as int] = args['title'] as String;
          return true;
        case 'cancel':
          stored.remove(args['id']);
          return null;
        case 'cancelAll':
          stored.clear();
          return null;
      }
      return null;
    });
  });
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    messenger.setMockMethodCallHandler(plugin, null);
    messenger.setMockMethodCallHandler(native, null);
  });

  Future<(ReminderService, SharedPreferences)> planned() async {
    final prefs = await SharedPreferences.getInstance();
    final reminders = (await ReminderService.create(prefs))!;
    final engine = SyncEngine(
      store: LocalStore.open(':memory:')..setMeta('members', _members),
      api: FamioApiClient('localhost:1'),
      memberId: 'm1',
    );
    engine.saveTask(
      Task(
        id: 't1',
        title: 'Fiebersaft für Mia',
        remindAt: DateTime.now().add(const Duration(hours: 2)),
      ),
    );
    reminders.attach(engine);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    return (reminders, prefs);
  }

  test('a reminder is planned in the encrypted store, not by the '
      'plugin', () async {
    final (reminders, _) = await planned();
    expect(stored.values, ['Fiebersaft für Mia']);
    expect(pluginPlanned, isEmpty);

    await reminders.clear();
    expect(nativeCalls, contains('cancelAll'));
    expect(stored, isEmpty);
  });

  test('if the phone cannot keep it, the plugin plans it without saying '
      'what it is about', () async {
    keeps = false;
    await planned();
    expect(stored, isEmpty);
    expect(pluginPlanned.values, [AppEnv.appName]);
    expect(
      pluginPlanned.values.join(),
      isNot(contains('Mia')),
      reason: tr.remindersOpenFamioDetails,
    );
  });

  test('what an older Famio planned with the plugin moves over once', () async {
    pluginPending = [7, 8];
    final (reminders, prefs) = await planned();
    expect(pluginCancelled, containsAll([7, 8]));
    expect(stored.values, ['Fiebersaft für Mia']);
    expect(prefs.getBool('reminders.native'), isTrue);

    // Planning again does not ask the plugin any more.
    pluginCancelled.clear();
    reminders.refresh();
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(pluginCancelled, isEmpty);
  });
}
