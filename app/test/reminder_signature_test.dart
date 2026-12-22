import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:famio/src/data/family_extras.dart';
import 'package:famio/src/reminders/reminder_service.dart';
import 'package:famio_client/famio_client.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _members =
    '[{"id":"m1","username":"mama","displayName":"Mama","isAdmin":true},'
    '{"id":"k1","username":"mia","displayName":"Mia","role":"child"}]';

const _keyA =
    '000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f';
const _keyB =
    'f0f1f2f3f4f5f6f7f8f9fafbfcfdfeff000102030405060708090a0b0c0d0e0f';

List<int> _bytes(String hex) => [
  for (var i = 0; i < hex.length; i += 2)
    int.parse(hex.substring(i, i + 2), radix: 16),
];

/// Which reminders are planned is kept in the preferences, which go into
/// device backups. A plain SHA-256 of time, title and text could be
/// guessed back from a list of medicines, names and times; with a key of
/// this device from the keystore it cannot (#514).
void main() {
  setUpAll(() => initializeDateFormatting('de'));
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('dexterous.com/flutter/local_notifications');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  /// Calls of the plugin in order: `plan <id>` and `cancel <id>`.
  late List<String> calls;

  /// What was planned, per id.
  late Map<int, Map<Object?, Object?>> planned;

  /// What the system shows now.
  late List<int> shown;

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    IOSFlutterLocalNotificationsPlugin.registerWith();
    SharedPreferences.setMockInitialValues({});
    calls = [];
    planned = {};
    shown = [];
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'zonedSchedule':
          final args = call.arguments as Map<Object?, Object?>;
          calls.add('plan ${args['id']}');
          planned[args['id'] as int] = args;
          return null;
        case 'cancel':
          calls.add('cancel ${call.arguments}');
          return null;
        case 'pendingNotificationRequests':
          return [
            for (final id in planned.keys) {'id': id},
          ];
        case 'getActiveNotifications':
          return [
            for (final id in shown) {'id': id},
          ];
        default:
          return true;
      }
    });
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    debugDefaultTargetPlatformOverride = null;
  });

  SyncEngine engine() {
    final engine = SyncEngine(
      store: LocalStore.open(':memory:')..setMeta('members', _members),
      api: FamioApiClient('localhost:1'),
      memberId: 'm1',
    );
    engine.saveMedication(
      Medication(
        id: 'med1',
        name: 'Methylphenidat',
        personName: 'Mia',
        dose: '10 mg',
        times: const ['08:00'],
        start: DateTime.now().subtract(const Duration(days: 1)),
        careIds: const ['m1'],
      ),
    );
    return engine;
  }

  /// Plans the reminders of [engine] once, as a new start of the app
  /// would, with [key] from the keystore (none: not available).
  Future<void> plan(SyncEngine engine, {String? key}) async {
    final prefs = await SharedPreferences.getInstance();
    final reminders = (await ReminderService.create(prefs))!;
    if (key != null) reminders.signingKey = () async => key;
    reminders.attach(engine);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    reminders.detach();
  }

  Future<Map<String, String>> stored() async {
    final prefs = await SharedPreferences.getInstance();
    return (jsonDecode(prefs.getString('reminders.scheduled')!) as Map)
        .cast<String, String>();
  }

  /// What the signature covers, as the plugin was asked to plan it; the
  /// payload as the service passes it (an empty one was null).
  List<String> contents(Map<Object?, Object?> args) {
    final at = DateTime.parse(
      args['scheduledDateTimeISO8601'] as String,
    ).millisecondsSinceEpoch;
    final payload = args['payload'] as String;
    return [
      for (final p in [payload, if (payload.isEmpty) 'null'])
        '$at|${args['title']}|${args['body']}|$p',
    ];
  }

  test('the plain hash of what a reminder says is never kept (#514)', () async {
    await plan(engine());
    final signatures = await stored();
    expect(planned, isNotEmpty);
    for (final MapEntry(:key, :value) in planned.entries) {
      final plain = [
        for (final c in contents(value))
          sha256.convert(utf8.encode(c)).toString(),
      ];
      expect(signatures['$key'], isNot(isIn(plain)));
    }
  });

  test('signatures are keyed with the key from the keystore', () async {
    await plan(engine(), key: _keyA);
    final signatures = await stored();
    for (final MapEntry(:key, :value) in planned.entries) {
      final keyed = [
        for (final c in contents(value))
          Hmac(sha256, _bytes(_keyA)).convert(utf8.encode(c)).toString(),
      ];
      expect(signatures['$key'], isIn(keyed));
    }
  });

  test('with the same key, a new start plans nothing again', () async {
    final family = engine();
    await plan(family, key: _keyA);
    expect(calls, isNotEmpty);
    calls.clear();
    await plan(family, key: _keyA);
    expect(calls, isEmpty);
  });

  test('older signatures plan each reminder anew once, without a second '
      'notification', () async {
    final family = engine();
    // As an older version (or another key) left them.
    await plan(family, key: _keyB);
    final before = planned.keys.toSet();
    expect(before, isNotEmpty);
    calls.clear();
    await plan(family, key: _keyA);
    // Every one is taken back and planned again under its own id, which
    // replaces the planned one: no id more than before.
    for (final id in before) {
      final cancel = calls.indexOf('cancel $id');
      expect(cancel, isNot(-1));
      expect(calls.indexOf('plan $id'), greaterThan(cancel));
    }
    expect(
      calls
          .where((c) => c.startsWith('plan '))
          .map((c) => int.parse(c.split(' ')[1]))
          .toSet(),
      before,
    );
    expect((await stored()).keys.map(int.parse).toSet(), before);
    // And then they stay.
    calls.clear();
    await plan(family, key: _keyA);
    expect(calls, isEmpty);
  });

  test('one already shown keeps no older signature', () async {
    // Planned by an older version, shown now, its time past.
    SharedPreferences.setMockInitialValues({
      'reminders.scheduled': jsonEncode({'4711': 'ab' * 32}),
    });
    shown = [4711];
    await plan(engine(), key: _keyA);
    expect((await stored())['4711'], '');
    expect(calls, isNot(contains('cancel 4711')));
  });
}
