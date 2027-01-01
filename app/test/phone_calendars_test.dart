// Busy times from this phone's calendars (#691): what is read, what is sent
// and when, and what ends it. The native side is a stand-in; what it reads
// of real calendars is tested there (DeviceCalendarTest.kt, RunnerTests).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:clock/clock.dart';
import 'package:famio/src/app_state.dart';
import 'package:famio/src/data/busy_times.dart';
import 'package:famio/src/data/phone_calendars.dart';
import 'package:famio/src/platform/device_calendar.dart';
import 'package:famio/src/secure_vault.dart';
import 'package:famio_client/famio_client.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest_all.dart' as zones;

/// The phone's side of `famio/device_calendar`.
class FakePhone {
  FakePhone() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, _handle);
  }

  static const _channel = MethodChannel('famio/device_calendar');

  var granted = true;
  var broken = false;

  /// What `calendars` answers.
  var calendars = [
    {'id': 'work', 'name': 'Arbeit', 'account': 'Firma'},
    {'id': 'sport', 'name': 'Verein', 'account': 'iCloud'},
    {'id': 'ours', 'name': 'Familie', 'account': 'Famio'},
  ];

  /// What `busy` and `events` answer.
  List<Map<String, Object?>> times = [];
  final calls = <MethodCall>[];

  int count(String method) => calls.where((c) => c.method == method).length;

  void remove() => TestDefaultBinaryMessengerBinding
      .instance
      .defaultBinaryMessenger
      .setMockMethodCallHandler(_channel, null);

  Future<Object?> _handle(MethodCall call) async {
    calls.add(call);
    if (call.method == 'granted' || call.method == 'request') return granted;
    if (!granted) throw PlatformException(code: 'denied');
    if (broken) throw PlatformException(code: 'unreadable');
    return switch (call.method) {
      'calendars' => calendars,
      _ => times,
    };
  }

  /// The system tells that something in the calendars changed.
  Future<void> changed() => TestDefaultBinaryMessengerBinding
      .instance
      .defaultBinaryMessenger
      .handlePlatformMessage(
        _channel.name,
        const StandardMethodCodec().encodeMethodCall(
          const MethodCall('changed'),
        ),
        (_) {},
      );
}

Map<String, Object?> meeting(DateTime start, DateTime end) => {
  'start': start.millisecondsSinceEpoch,
  'end': end.millisecondsSinceEpoch,
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => initializeDateFormatting('de'));

  late FakePhone phone;
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  DateTime at(int day, int hour) =>
      DateTime(today.year, today.month, today.day + day, hour);

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    phone = FakePhone();
  });
  tearDown(() => phone.remove());

  group('for the family', () {
    late SyncEngine engine;
    late PhoneCalendars calendars;
    late SecureVault vault;
    final sent = <SyncRecord>[];
    var unsupported = <String>[];
    var hang = false;

    SyncEngine open(String member, {String role = 'adult'}) => SyncEngine(
      store: LocalStore.open(':memory:')
        ..setMeta(
          'members',
          jsonEncode([
            {
              'id': member,
              'username': member,
              'displayName': member,
              'role': role,
            },
          ]),
        ),
      api: FamioApiClient(
        'localhost:1',
        httpClient: MockClient((request) async {
          if (hang) return Completer<http.Response>().future;
          final body = SyncRequest.fromJson(
            (jsonDecode(request.body) as Map).cast(),
          );
          sent.addAll(body.changes);
          return http.Response(
            jsonEncode({
              'rev': 1,
              'serverTime': DateTime.now().millisecondsSinceEpoch,
              'unsupported': unsupported,
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }),
      ),
      memberId: member,
    );

    PhoneCalendars opened(SecureVault vault) => PhoneCalendars(
      vault: () => vault,
      leaveLimit: const Duration(milliseconds: 200),
    );

    setUp(() async {
      vault = SecureVault.memory(await SharedPreferences.getInstance());
      sent.clear();
      unsupported = [];
      hang = false;
      engine = open('papa');
      calendars = opened(vault);
    });
    tearDown(() async {
      calendars.detach();
      await engine.dispose();
    });

    List<SyncRecord> records() => [...engine.records(Collections.busyTimes)];

    test('nothing is chosen before, and nothing is read', () async {
      await calendars.attach(engine);
      expect(calendars.on, isFalse);
      expect(calendars.chosen, isEmpty);
      expect(phone.calls, isEmpty);
      expect(records(), isEmpty);
    });

    test('tells the times of the chosen calendars and nothing else', () async {
      phone.times = [
        // Even if the phone's side told more: it goes no further.
        {...meeting(at(1, 9), at(1, 10)), 'title': 'Vorstellungsgespräch'},
        {...meeting(at(1, 10), at(1, 11)), 'location': 'Hafenstraße'},
        {'first': dayKey(at(2, 0)), 'last': dayKey(at(3, 0))},
        // An all-day one from yesterday, by the clock of another zone.
        {'first': dayKey(at(-1, 0)), 'last': dayKey(at(-1, 0))},
      ];
      await calendars.attach(engine);
      await calendars.choose({'work', 'ours', 'gone'});

      final asked = phone.calls.singleWhere((c) => c.method == 'busy');
      expect((asked.arguments as Map)['calendars'], [
        'work',
      ], reason: "Famio's own calendar would show everything twice");
      expect((asked.arguments as Map)['from'], at(0, 0).millisecondsSinceEpoch);
      expect((asked.arguments as Map)['to'], at(56, 0).millisecondsSinceEpoch);
      expect(phone.count('events'), 0, reason: 'never the titles');

      final record = records().single;
      expect(BusyTimes.isOwnId(record.id, 'papa'), isTrue);
      expect(record.data.keys, {
        'memberId',
        'from',
        'to',
        'blocks',
        'days',
        'updatedAt',
      });
      final times = BusyTimes.fromRecord(record);
      expect(times.blocks, [
        (
          start: at(1, 9).millisecondsSinceEpoch,
          end: at(1, 11).millisecondsSinceEpoch,
        ),
      ]);
      expect(record.data['days'], [
        [dayKey(at(2, 0)), dayKey(at(3, 0))],
      ]);
      expect(jsonEncode(record.data), isNot(contains('Vorstellung')));
      expect(jsonEncode(record.data), isNot(contains('work')));

      await engine.sync();
      expect(sent.single.collection, Collections.busyTimes);
      expect(jsonEncode(sent.single.toJson()), isNot(contains('Hafen')));
    });

    test('sends only what changed, or once a day', () async {
      phone.times = [meeting(at(1, 9), at(1, 10))];
      await calendars.attach(engine);
      await calendars.choose({'work'});
      final first = records().single;

      await calendars.refresh(force: true);
      expect(phone.count('busy'), 2);
      expect(records().single.updatedAt, first.updatedAt);

      phone.times = [meeting(at(1, 9), at(1, 12))];
      await calendars.refresh(force: true);
      final changed = records().single;
      expect(changed.id, first.id);
      expect(changed.updatedAt, greaterThan(first.updatedAt));

      // Told more than a day ago: confirmed, though nothing changed.
      final old = engine.now - const Duration(hours: 25).inMilliseconds;
      engine.store.put(
        changed.copyWith(
          data: {...changed.data, 'updatedAt': old},
          updatedAt: old,
        ),
        dirty: false,
      );
      await calendars.refresh(force: true);
      expect(records().single.updatedAt, greaterThan(old));
    });

    test('opening Famio reads at most every quarter of an hour', () async {
      var now = DateTime.now();
      await withClock(Clock(() => now), () async {
        await calendars.attach(engine);
        await calendars.choose({'work'});
        expect(phone.count('busy'), 1);
        now = now.add(const Duration(minutes: 14));
        await calendars.refresh();
        expect(phone.count('busy'), 1);
        now = now.add(const Duration(minutes: 2));
        await calendars.refresh();
        expect(phone.count('busy'), 2);
      });
    });

    test('a change in the calendar is read soon, and once', () async {
      await calendars.attach(engine);
      await calendars.choose({'work'});
      phone.times = [meeting(at(4, 9), at(4, 10))];
      await phone.changed();
      await phone.changed();
      expect(phone.count('busy'), 1);
      await Future<void>.delayed(const Duration(milliseconds: 2200));
      expect(phone.count('busy'), 2);
      expect(BusyTimes.fromRecord(records().single).blocks, hasLength(1));
    });

    test('without permission the family sees nothing outdated', () async {
      phone.times = [meeting(at(1, 9), at(1, 10))];
      await calendars.attach(engine);
      await calendars.choose({'work'});
      phone.granted = false;
      await calendars.refresh(force: true);
      expect(records(), isEmpty);
      expect(calendars.refused, isTrue);
      expect(calendars.chosen, {'work'});
      // Given back in the settings: at once, not after a quarter of an hour.
      phone.granted = true;
      await calendars.refresh();
      expect(calendars.refused, isFalse);
      expect(records(), hasLength(1));
    });

    test('a calendar that cannot be read just now changes nothing', () async {
      phone.times = [meeting(at(1, 9), at(1, 10))];
      await calendars.attach(engine);
      await calendars.choose({'work'});
      phone.broken = true;
      await calendars.refresh(force: true);
      expect(calendars.failed, isTrue);
      expect(calendars.refused, isFalse);
      expect(records(), hasLength(1));
    });

    test('a calendar set up again is found by its name', () async {
      phone.times = [meeting(at(1, 9), at(1, 10))];
      await calendars.attach(engine);
      await calendars.choose({'work'});
      phone.calendars = [
        {'id': 'neu', 'name': 'Arbeit', 'account': 'Firma'},
        {'id': 'andere', 'name': 'Arbeit', 'account': 'iCloud'},
      ];
      await calendars.refresh(force: true);
      expect(calendars.chosen, {'neu'});
      expect(calendars.missing, isEmpty);
      expect((phone.calls.last.arguments as Map)['calendars'], ['neu']);
      expect(BusyTimes.fromRecord(records().single).blocks, hasLength(1));
      // Kept: also after a restart.
      calendars.detach();
      await calendars.attach(engine);
      expect(calendars.chosen, {'neu'});
    });

    test('a calendar that is gone is told, never "nothing planned"', () async {
      phone.times = [meeting(at(1, 9), at(1, 10))];
      await calendars.attach(engine);
      await calendars.choose({'work', 'sport'});
      final all = phone.calendars;
      // One of two: the rest goes on.
      phone.calendars = [all[1]];
      await calendars.refresh(force: true);
      expect(calendars.missing, ['Arbeit']);
      expect((phone.calls.last.arguments as Map)['calendars'], ['sport']);
      expect(records(), hasLength(1));
      // Both, and one with their name twice: no guessing.
      phone
        ..calendars = [
          {'id': 'a', 'name': 'Arbeit', 'account': 'Firma'},
          {'id': 'b', 'name': 'Arbeit', 'account': 'Firma'},
        ]
        ..times = [];
      await calendars.refresh(force: true);
      expect(calendars.missing.toSet(), {'Arbeit', 'Verein'});
      expect(calendars.chosen, {'work', 'sport'});
      expect(records(), isEmpty, reason: 'nobody takes that for free time');
      // An account that was only signed out for a while.
      phone
        ..calendars = all
        ..times = [meeting(at(1, 9), at(1, 10))];
      await calendars.refresh(force: true);
      expect(calendars.missing, isEmpty);
      expect(records(), hasLength(1));
      // Chosen anew without it, nothing is missing.
      phone.calendars = [all[1]];
      await calendars.refresh(force: true);
      await calendars.choose({'sport'});
      expect(calendars.missing, isEmpty);
    });

    test('a new phone with the data of the old one leaves its times', () async {
      phone.times = [meeting(at(1, 9), at(1, 10))];
      await calendars.attach(engine);
      await calendars.choose({'work'});
      final old = records().single.id;
      calendars.detach();
      // The preferences came along, the vault did not; nobody has allowed
      // reading the calendars there yet.
      final prefs = await SharedPreferences.getInstance();
      calendars = opened(SecureVault.memory(prefs));
      phone.granted = false;
      await calendars.attach(engine);
      expect(calendars.refused, isTrue);
      expect(records().single.id, old);
      phone.granted = true;
      await calendars.refresh(force: true);
      expect(records().map((r) => r.id), hasLength(2));
      await calendars.turnOff();
      expect(records().single.id, old);
    });

    test('names and accounts are kept in the vault only (#734)', () async {
      await calendars.attach(engine);
      await calendars.choose({'work', 'sport'});
      await calendars.refresh(force: true);
      final prefs = await SharedPreferences.getInstance();
      String inClear() => [
        for (final key in prefs.getKeys()) '$key=${prefs.get(key)}',
      ].join('\n');
      expect(inClear(), contains('work'));
      for (final word in ['Arbeit', 'Firma', 'Verein', 'iCloud']) {
        expect(inClear(), isNot(contains(word)), reason: word);
      }
      const entry = 'phoneCalendarsNames:papa';
      expect(await vault.read(entry), contains('Firma'));
      // One that is no longer chosen is forgotten there as well.
      await calendars.choose({'sport'});
      expect(await vault.read(entry), isNot(contains('Firma')));
      await calendars.turnOff();
      expect(await vault.read(entry), isNull);
      expect(inClear(), isNot(contains('sport')));
    });

    test('the names of an earlier version move to the vault (#734)', () async {
      SharedPreferences.setMockInitialValues({
        '${PhoneCalendars.prefsPrefix}papa':
            '[{"id":"work","name":"Arbeit","account":"Firma"},{"id":"sport"}]',
      });
      final prefs = await SharedPreferences.getInstance();
      vault = SecureVault.memory(prefs);
      calendars = opened(vault);
      // The account was set up again meanwhile: the name still finds it.
      phone.calendars = [
        {'id': 'neu', 'name': 'Arbeit', 'account': 'Firma'},
        phone.calendars[1],
      ];
      await calendars.attach(engine);
      expect(calendars.chosen, {'neu', 'sport'});
      expect(calendars.missing, isEmpty);
      expect(
        prefs.getString('${PhoneCalendars.prefsPrefix}papa'),
        '[{"id":"sport"},{"id":"neu"}]',
      );
      calendars.detach();

      // Also where the calendars may not be read just now.
      await prefs.setString(
        '${PhoneCalendars.prefsPrefix}papa',
        '[{"id":"neu","name":"Arbeit","account":"Firma"}]',
      );
      phone.granted = false;
      await calendars.attach(engine);
      expect(
        prefs.getString('${PhoneCalendars.prefsPrefix}papa'),
        '[{"id":"neu"}]',
      );
      expect(await vault.read('phoneCalendarsNames:papa'), contains('Firma'));
    });

    test('a new phone without the names asks to choose anew (#734)', () async {
      await calendars.attach(engine);
      await calendars.choose({'work'});
      calendars.detach();
      final prefs = await SharedPreferences.getInstance();
      calendars = opened(SecureVault.memory(prefs));
      phone.calendars = [
        {'id': 'neu', 'name': 'Arbeit', 'account': 'Firma'},
      ];
      final before = phone.count('busy');
      await calendars.attach(engine);
      expect(calendars.unknown, isTrue);
      expect(calendars.missing, isEmpty);
      expect(calendars.on, isTrue, reason: 'not silently off');
      expect(phone.count('busy'), before, reason: 'no guessing');
      await calendars.choose({'neu'});
      expect(calendars.unknown, isFalse);
      expect(phone.count('busy'), before + 1);
    });

    test('turned off, the times go and the choice is forgotten', () async {
      phone.times = [meeting(at(1, 9), at(1, 10))];
      await calendars.attach(engine);
      await calendars.choose({'work'});
      final id = records().single.id;
      await calendars.turnOff();
      expect(records(), isEmpty);
      expect(
        engine.store.get(Collections.busyTimes, id)!.record.deleted,
        isTrue,
      );
      expect(calendars.on, isFalse);
      final prefs = await SharedPreferences.getInstance();
      expect(
        prefs.getKeys().where((k) => k.startsWith(PhoneCalendars.prefsPrefix)),
        isEmpty,
      );
      // Chosen again it works, with a new code for the device.
      await calendars.choose({'work'});
      expect(records().single.id, isNot(id));
    });

    test('goes on after a restart, but not for another account', () async {
      await calendars.attach(engine);
      await calendars.choose({'work'});
      final id = records().single.id;
      calendars.detach();
      expect(calendars.on, isFalse);
      expect(records(), hasLength(1), reason: 'closing Famio takes nothing');

      await calendars.attach(engine);
      expect(calendars.chosen, {'work'});
      expect(records().single.id, id);

      final mama = open('mama');
      addTearDown(mama.dispose);
      phone.calls.clear();
      await calendars.attach(mama);
      expect(calendars.on, isFalse);
      expect(phone.calls, isEmpty);
      expect(mama.records(Collections.busyTimes), isEmpty);
      // Nor does the first one's choice wait on her device.
      await calendars.attach(engine);
      expect(calendars.on, isFalse);
    });

    test('guests share nothing', () async {
      final guest = open('oma', role: 'guest');
      addTearDown(guest.dispose);
      await calendars.attach(guest);
      await calendars.choose({'work'});
      expect(phone.count('busy'), 0);
      expect(guest.records(Collections.busyTimes), isEmpty);
    });

    test('an older server: they wait, and signing out does not ask', () async {
      unsupported = [Collections.busyTimes];
      phone.times = [meeting(at(1, 9), at(1, 10))];
      await calendars.attach(engine);
      await calendars.choose({'work'});
      expect(calendars.serverTooOld, isFalse);
      await engine.sync();
      expect(calendars.serverTooOld, isTrue);
      expect(engine.store.dirty, hasLength(1));
      expect(engine.unsentChanges, 0);
    });

    test('signing out takes the times back from the server', () async {
      phone.times = [meeting(at(1, 9), at(1, 10))];
      await calendars.attach(engine);
      await calendars.choose({'work'});
      await engine.sync();
      final told = sent.single;
      sent.clear();
      await calendars.leave(engine);
      expect(sent.single.id, told.id);
      expect(sent.single.deleted, isTrue);
      expect(sent.single.data, isEmpty);
      expect(sent.single.updatedAt, greaterThan(told.updatedAt));
      // Nothing is told any more, also not by a change on the way.
      await calendars.refresh(force: true);
      expect(phone.count('busy'), 1);
    });

    test('signing out does not hang on a server that is silent', () async {
      await calendars.attach(engine);
      await calendars.choose({'work'});
      await engine.sync();
      // The sync the choice started itself is over too.
      await Future<void>.delayed(const Duration(milliseconds: 400));
      hang = true;
      final watch = Stopwatch()..start();
      await calendars.leave(engine);
      expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
      expect(
        PhoneCalendars(vault: () => vault).leaveLimit,
        const Duration(seconds: 5),
      );
    });

    test('offline, signing out does not even try', () async {
      await calendars.attach(engine);
      await calendars.choose({'work'});
      await engine.sync();
      sent.clear();
      engine.lastError = const ApiError(0, 'unreachable', 'offline');
      await calendars.leave(engine);
      expect(sent, isEmpty);
    });

    test('other platforms have no such thing', () {
      expect(DeviceCalendar.supported, isTrue);
      for (final platform in [
        TargetPlatform.macOS,
        TargetPlatform.windows,
        TargetPlatform.linux,
      ]) {
        debugDefaultTargetPlatformOverride = platform;
        expect(DeviceCalendar.supported, isFalse, reason: '$platform');
      }
      debugDefaultTargetPlatformOverride = null;
    });
  });

  group('what the family sees', () {
    late SyncEngine engine;
    setUp(() {
      engine = SyncEngine(
        store: LocalStore.open(':memory:')
          ..setMeta(
            'members',
            jsonEncode([
              for (final id in ['mama', 'papa', 'mia'])
                {
                  'id': id,
                  'username': id,
                  'displayName': id,
                  'role': id == 'mia' ? 'child' : 'adult',
                },
            ]),
          ),
        api: FamioApiClient('localhost:1'),
        memberId: 'mama',
      );
    });
    tearDown(() => engine.dispose());

    void told(
      String member,
      String device, {
      List<(DateTime, DateTime)> blocks = const [],
      List<(DateTime, DateTime)> days = const [],
      Duration age = Duration.zero,
    }) {
      DateTime utc(DateTime d) => DateTime.utc(d.year, d.month, d.day);
      final read = DateTime.now().subtract(age).millisecondsSinceEpoch;
      final times = BusyTimes.of(
        id: BusyTimes.recordId(member, device * 10),
        memberId: member,
        from: at(-20, 0).millisecondsSinceEpoch,
        to: at(36, 0).millisecondsSinceEpoch,
        blocks: [
          for (final (a, b) in blocks)
            (start: a.millisecondsSinceEpoch, end: b.millisecondsSinceEpoch),
        ],
        days: [for (final (a, b) in days) (first: utc(a), last: utc(b))],
        updatedAt: read,
      );
      engine.store.put(
        SyncRecord(
          collection: Collections.busyTimes,
          id: times.id,
          data: times.toData(),
          updatedAt: read,
        ),
        dirty: false,
      );
    }

    test('two phones of one person are one, oneself comes last', () {
      told('mama', 'a', blocks: [(at(1, 8), at(1, 9))]);
      told('papa', 'b', blocks: [(at(1, 9), at(1, 12))]);
      told(
        'papa',
        'c',
        blocks: [(at(1, 11), at(1, 13)), (at(2, 9), at(2, 10))],
        age: const Duration(hours: 3),
      );
      final day = engine.busyOn(at(1, 0));
      expect(day.map((b) => b.memberId), ['papa', 'mama']);
      expect(day.first.times, [(start: at(1, 9), end: at(1, 13))]);
      // As old as the older of the two.
      expect(
        DateTime.now().difference(day.first.readAt).inMinutes,
        closeTo(180, 1),
      );
      expect(engine.busyOn(at(3, 0)), isEmpty);
    });

    test('a night belongs to both days, a whole day needs no times', () {
      told(
        'papa',
        'b',
        blocks: [(at(1, 22), at(2, 6)), (at(4, 0), at(5, 0))],
        days: [(at(6, 0), at(7, 0))],
      );
      expect(engine.busyOn(at(1, 0)).single.times, [
        (start: at(1, 22), end: at(2, 0)),
      ]);
      expect(engine.busyOn(at(2, 0)).single.times, [
        (start: at(2, 0), end: at(2, 6)),
      ]);
      expect(engine.busyOn(at(4, 0)).single.allDay, isTrue);
      expect(engine.busyOn(at(5, 0)), isEmpty);
      expect(engine.busyOn(at(6, 0)).single.allDay, isTrue);
      expect(engine.busyOn(at(7, 0)).single.allDay, isTrue);
      expect(engine.busyOn(at(8, 0)), isEmpty);
    });

    test('what no phone confirms for two weeks counts no more', () {
      told(
        'papa',
        'b',
        blocks: [(at(1, 9), at(1, 12))],
        age: const Duration(days: 15),
      );
      told('mia', 'c', blocks: [(at(1, 9), at(1, 12))]);
      told('gone', 'd', blocks: [(at(1, 9), at(1, 12))]);
      expect(engine.busyOn(at(1, 0)).map((b) => b.memberId), ['mia']);
      expect(engine.busyForDays(at(0, 0), at(15, 0)).map((b) => b.memberId), [
        'mia',
      ]);
    });

    test('times follow the family\'s zone, all-day ones the date', () {
      zones.initializeTimeZones();
      engine.store.setMeta('familyTimeZone', 'Pacific/Kiritimati');
      final noon = DateTime.utc(today.year, today.month, today.day + 1, 12);
      told(
        'papa',
        'b',
        blocks: [(noon, noon.add(const Duration(hours: 1)))],
        days: [(at(1, 0), at(1, 0))],
      );
      // 12:00 UTC is 2:00 the next day there; the day stays the day.
      final next = engine.busyOn(at(2, 0)).single;
      expect(next.allDay, isFalse);
      expect(next.times.single.start.hour, 2);
      expect(engine.busyOn(at(1, 0)).single.allDay, isTrue);
    });
  });

  group('sessions', () {
    late Directory dir;
    final states = <AppState>[];
    late _Server server;
    setUp(() async {
      dir = Directory.systemTemp.createTempSync('famio_calendars_');
      AppState.debugSupportDir = dir.path;
      FlutterSecureStorage.setMockInitialValues({});
      // flutter_test answers every HttpClient with 400; this needs the real
      // loopback connection.
      HttpOverrides.global = null;
      server = _Server();
      await server.start();
    });
    tearDown(() async {
      for (final state in states) {
        await state.debugClose();
      }
      states.clear();
      await server.close();
      AppState.debugSupportDir = null;
      dir.deleteSync(recursive: true);
    });

    Future<AppState> started() async {
      final state = AppState();
      states.add(state);
      await state.init();
      return state;
    }

    Future<void> signIn(AppState state, String user) => state.signIn(
      ResolvedServer(
        server.url,
        const ServerInfo(version: '2.0.80', setupRequired: false),
      ),
      user,
      'geheim',
    );

    Iterable<SyncRecord> pushed(String member) => [
      for (final (who, r) in server.pushed)
        if (who == member && r.collection == Collections.busyTimes) r,
    ];

    test('signing out takes the times back and keeps no choice', () async {
      phone.times = [meeting(at(1, 9), at(1, 10))];
      final state = await started();
      await signIn(state, 'papa');
      await state.phoneCalendars.choose({'work'});
      await _until('told', () => pushed('m2').isNotEmpty);
      expect(await state.signOut(), isTrue);
      expect(pushed('m2').last.deleted, isTrue);
      expect(pushed('m2').last.id, pushed('m2').first.id);

      await signIn(state, 'papa');
      await _until('synced', () => state.engine!.status.lastSync != null);
      expect(state.phoneCalendars.on, isFalse);
    });

    test('a session ended elsewhere: the same account goes on, the times '
        'alone are nothing to keep', () async {
      phone.times = [meeting(at(1, 9), at(1, 10))];
      final state = await started();
      await signIn(state, 'papa');
      await state.phoneCalendars.choose({'work'});
      await _until('told', () => pushed('m2').isNotEmpty);
      // Changed offline, so it waits when the session ends.
      server.offline = true;
      phone.times = [meeting(at(1, 9), at(1, 12))];
      await state.phoneCalendars.refresh(force: true);
      server
        ..offline = false
        ..endSessions();
      await state.engine!.sync();
      await _until('signed out', () => state.me == null);
      expect(state.waitingChanges, isNull);

      server.pushed.clear();
      await signIn(state, 'papa');
      await _until('told again', () => pushed('m2').isNotEmpty);
      expect(state.phoneCalendars.chosen, {'work'});
    });

    test('without a server the appointments stay in memory', () async {
      phone.times = [
        {
          ...meeting(at(1, 9), at(1, 10)),
          'title': 'Vorstellungsgespräch',
          'free': false,
        },
        {
          'first': dayKey(at(2, 0)),
          'last': dayKey(at(3, 0)),
          'title': 'Messe',
          'free': true,
        },
      ];
      final state = await started();
      await state.startLocal(displayName: 'Marie');
      final calendars = state.phoneCalendars;
      await calendars.choose({'work'});
      expect(phone.count('busy'), 0);
      expect(calendars.events.map((e) => e.title), [
        'Vorstellungsgespräch',
        'Messe',
      ]);
      final messe = calendars.events.last;
      expect(messe.allDay, isTrue);
      expect((messe.start, messe.end), (at(2, 0), at(4, 0)));
      // Marked as free: it takes none of her time.
      expect(calendars.busyEvents('me').single.start, at(1, 9));

      final store = state.engine!.store;
      expect(store.keys.where((k) => k.$1 == Collections.busyTimes), isEmpty);
      final backup = '${dir.path}/sicherung.famio';
      await state.writeLocalBackup(backup, 'geheim-geheim');
      final prefs = await SharedPreferences.getInstance();
      expect(
        [for (final k in prefs.getKeys()) '${prefs.get(k)}'].join(),
        isNot(contains('Vorstellung')),
      );
      for (final file in dir.listSync().whereType<File>()) {
        expect(
          latin1.decode(file.readAsBytesSync()),
          isNot(contains('Vorstellung')),
          reason: file.path,
        );
      }
      // Started again it reads them anew; all data deleted, nothing is left.
      await state.debugClose();
      final again = await started();
      await _until('read', () => again.phoneCalendars.events.isNotEmpty);
      await again.resetLocal();
      expect(again.phoneCalendars.events, isEmpty);
      expect(
        prefs.getKeys().where((k) => k.startsWith(PhoneCalendars.prefsPrefix)),
        isEmpty,
      );
    });
  });
}

/// Waits (for real) until [check] holds.
Future<void> _until(String what, bool Function() check) async {
  for (var i = 0; i < 200; i++) {
    if (check()) return;
    await Future<void>.delayed(const Duration(milliseconds: 25));
  }
  fail('waited in vain: $what');
}

/// A Famio server on loopback for the accounts mama (m1) and papa (m2).
class _Server {
  late final HttpServer _http;
  final _tokens = <String, String>{};
  var _next = 0;
  var rev = 0;
  var offline = false;
  final pushed = <(String, SyncRecord)>[];

  String get url => 'http://127.0.0.1:${_http.port}/';

  static const _accounts = {
    'mama': {'id': 'm1', 'username': 'mama', 'displayName': 'Mama'},
    'papa': {'id': 'm2', 'username': 'papa', 'displayName': 'Papa'},
  };

  Future<void> start() async {
    _http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _http.listen(_handle);
  }

  Future<void> close() => _http.close(force: true);

  void endSessions() => _tokens.clear();

  Future<void> _handle(HttpRequest request) async {
    final body = await utf8.decoder.bind(request).join();
    final response = request.response..headers.contentType = ContentType.json;
    final path = request.uri.path;
    final token = request.headers.value('authorization')?.substring(7);
    final member = _tokens[token];
    var status = 200;
    Object json = const <String, Object?>{};
    if (path.endsWith('api/auth/login')) {
      final account =
          _accounts[(jsonDecode(body) as Map)['username'] as String]!;
      final token = 'session-${_next++}';
      _tokens[token] = account['id']!;
      json = {'token': token, 'member': account};
    } else if (member == null) {
      status = 401;
      json = {'error': 'unauthorized', 'message': 'Sitzung abgelaufen'};
    } else if (offline) {
      status = 503;
      json = {'error': 'unavailable', 'message': 'Nicht erreichbar'};
    } else if (path.endsWith('api/sync')) {
      for (final change in SyncRequest.fromJson(
        (jsonDecode(body) as Map).cast(),
      ).changes) {
        pushed.add((member, change));
      }
      json = {
        'rev': ++rev,
        'serverTime': DateTime.now().millisecondsSinceEpoch,
      };
    } else if (path.endsWith('api/members')) {
      json = _accounts.values.toList();
    } else if (!path.endsWith('api/auth/logout')) {
      status = 404;
      json = {'error': 'not_found', 'message': 'Nicht gefunden'};
    } else {
      _tokens.remove(token);
    }
    response
      ..statusCode = status
      ..write(jsonEncode(json));
    await response.close();
  }
}
