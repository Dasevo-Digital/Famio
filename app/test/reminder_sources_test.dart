import 'package:famio/src/data/family_data.dart';
import 'package:famio/src/reminders/reminder_service.dart';
import 'package:famio_client/famio_client.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _members = '[{"id":"m1","username":"mama","displayName":"Mama"}]';

/// One broken source of reminders costs only its own (#345): before, an
/// appointment whose reminder lay far beyond any date stopped the planning
/// of all reminders of the device, of medications and deadlines too.
void main() {
  setUpAll(() => initializeDateFormatting('de'));
  TestWidgetsFlutterBinding.ensureInitialized();

  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const plugin = MethodChannel('dexterous.com/flutter/local_notifications');
  const native = MethodChannel('famio/reminders');

  /// What Famio's own store keeps: title per id.
  late Map<int, String> stored;

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    AndroidFlutterLocalNotificationsPlugin.registerWith();
    SharedPreferences.setMockInitialValues({'reminders.native': true});
    stored = {};
    messenger.setMockMethodCallHandler(
      plugin,
      (call) async => switch (call.method) {
        'pendingNotificationRequests' || 'getActiveNotifications' => [],
        _ => true,
      },
    );
    messenger.setMockMethodCallHandler(native, (call) async {
      final args = (call.arguments as Map?) ?? const {};
      if (call.method == 'schedule') {
        stored[args['id'] as int] = args['title'] as String;
        return true;
      }
      if (call.method == 'cancel') stored.remove(args['id']);
      return null;
    });
  });
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    messenger.setMockMethodCallHandler(plugin, null);
    messenger.setMockMethodCallHandler(native, null);
  });

  SyncEngine family() {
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
    return engine;
  }

  Future<ReminderService> plan(
    SyncEngine engine, [
    void Function(ReminderService)? setUp,
  ]) async {
    final prefs = await SharedPreferences.getInstance();
    final reminders = (await ReminderService.create(prefs))!;
    setUp?.call(reminders);
    reminders.attach(engine);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    return reminders;
  }

  test('an appointment with a reminder far beyond any date: the others '
      'are planned', () async {
    final engine = family();
    final start = DateTime.now().add(const Duration(days: 2));
    // As a child's app or a calendar app could have written it.
    engine.put(Collections.events, 'far', {
      'title': 'Zahnarzt',
      'start': start.toUtc().toIso8601String(),
      'end': start.add(const Duration(hours: 1)).toUtc().toIso8601String(),
      'reminders': [150000000000, 60],
      'reminderMinutes': 150000000000,
    });
    // Not the look at the week: on a weekend it would name the appointment
    // as well (#643).
    final reminders = await plan(engine, (r) => r.weekPreview = () => false);
    expect(stored.values, unorderedEquals(['Fiebersaft für Mia', 'Zahnarzt']));
    reminders.detach();
  });

  test('a source that fails costs only its own reminders', () async {
    final engine = family();
    final reminders = await plan(engine, (r) {
      // The morning's look at the day, with a weather that breaks.
      r.dayPreview = () => 7 * 60;
      r.dayWeather = () => throw StateError('broken');
    });
    expect(stored.values, contains('Fiebersaft für Mia'));
    reminders.detach();
  });
}
