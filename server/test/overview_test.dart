import 'dart:convert';

import 'package:famio_server/famio_server.dart';
import 'package:famio_shared/famio_shared.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';
import 'package:timezone/timezone.dart' as tz;

void main() {
  late FamioServerApp app;
  late String token;
  late String mama;
  late String papa;

  setUp(() async {
    app = FamioServerApp.inMemory();
    final setup = await app.handler(
      Request(
        'POST',
        Uri.parse('http://famio.test/api/auth/setup'),
        headers: {'content-type': 'application/json'},
        body: jsonEncode({
          'username': 'mama',
          'password': 'tulpe-regal-7',
          'setupCode': app.setupCode,
        }),
      ),
    );
    token = (jsonDecode(await setup.readAsString()) as Map)['token'] as String;
    mama = app.accounts.members().single.id;
    papa = app.accounts
        .create(username: 'papa', displayName: 'Papa', passwordHash: 'x')
        .id;
  });

  tearDown(() => app.close());

  Future<Map<String, Object?>> overview({String? language}) async {
    final r = await app.handler(
      Request(
        'GET',
        Uri.parse('http://famio.test/api/overview'),
        headers: {
          'authorization': 'Bearer $token',
          'accept-language': ?language,
        },
      ),
    );
    expect(r.statusCode, 200);
    return (jsonDecode(await r.readAsString()) as Map).cast();
  }

  /// Today in the family's time zone, as the server works it out: on a
  /// machine in UTC the family day starts an hour earlier.
  DateTime familyToday() {
    final now = tz.TZDateTime.now(app.location);
    return DateTime(now.year, now.month, now.day);
  }

  void write(String collection, String id, Map<String, Object?> data) => expect(
    app.records.writeAs(mama, [
      SyncRecord(
        collection: collection,
        id: id,
        data: data,
        updatedAt: DateTime.now().millisecondsSinceEpoch,
      ),
    ]),
    isEmpty,
  );

  test('today\'s chores with whose turn it is and what is done', () async {
    final start = familyToday();
    write(
      Collections.chores,
      'tisch',
      Chore(
        id: 'tisch',
        title: 'Tisch decken',
        emoji: '🍽️',
        memberIds: [mama, papa],
        rotate: true,
        start: start,
      ).toData(),
    );
    write(
      Collections.chores,
      'muell',
      Chore(
        id: 'muell',
        title: 'Müll',
        repeat: ChoreRepeat.weekly,
        start: start,
      ).toData(),
    );
    write(
      Collections.chores,
      'pause',
      Chore(id: 'pause', title: 'Fenster', start: start, paused: true).toData(),
    );
    final weekly = Chore(
      id: 'muell',
      title: 'Müll',
      repeat: ChoreRepeat.weekly,
      start: start,
    );
    write(
      Collections.pointEntries,
      weekly.completionId(start),
      PointEntry(
        id: weekly.completionId(start),
        memberId: papa,
        points: 1,
        title: 'Müll',
        kind: PointKind.chore,
        at: DateTime.now(),
        refId: 'muell',
      ).toData(),
    );

    final chores = (await overview())['chores'] as List;
    expect(chores.map((c) => (c as Map)['title']), ['Müll', 'Tisch decken']);
    final table = chores.last as Map;
    expect(table['assigneeId'], mama);
    expect(table['done'], isFalse);
    final bins = chores.first as Map;
    expect((bins['done'], bins['doneBy']), (true, papa));
  });

  test('a chore passes over who left the family (#726)', () async {
    final start = familyToday();
    for (final (id, members, rotate) in [
      ('reihum', ['gone', papa], true),
      ('beide', ['gone', mama], false),
      ('weg', ['gone'], false),
    ]) {
      write(
        Collections.chores,
        id,
        Chore(
          id: id,
          title: id,
          memberIds: members,
          rotate: rotate,
          start: start,
        ).toData(),
      );
    }
    final chores = {
      for (final c in (await overview())['chores'] as List)
        (c as Map)['title']: (c['assigneeId'], c['memberIds']),
    };
    expect(chores['reihum']!.$1, papa);
    expect(chores['beide']!.$1, isNull);
    expect(chores['beide']!.$2, [mama]);
    // Nobody left: anyone may do it.
    expect(chores['weg']!.$2, isEmpty);
  });

  test('next bin pickups with who puts them out, and countdowns', () async {
    final today = familyToday();
    DateTime inDays(int n) => DateTime(today.year, today.month, today.day + n);
    write(
      Collections.wasteSettings,
      WasteSettings.recordId,
      WasteSettings(memberIds: [papa]).toData(),
    );
    for (final (id, title, day) in [
      ('w1', 'Gelber Sack', 2),
      ('w2', 'Altpapier', 2),
      ('w3', 'Restmüll', 9),
      ('x', 'Zahnarzt', 1),
    ]) {
      write(
        Collections.events,
        id,
        CalendarEvent(
          id: id,
          title: title,
          start: inDays(day),
          end: inDays(day + 1),
          allDay: title != 'Zahnarzt',
        ).toData(),
      );
    }
    write(
      Collections.events,
      'urlaub',
      CalendarEvent(
        id: 'urlaub',
        title: 'Ostsee',
        start: inDays(40),
        end: inDays(47),
        allDay: true,
        countdown: true,
      ).toData(),
    );

    final data = await overview(language: 'en');
    final waste = (data['waste'] as List).cast<Map>();
    expect(waste.map((w) => w['days']), [2, 9]);
    expect(waste.first['kinds'], ['paper', 'packaging']);
    expect(waste.first['labels'], ['Paper', 'Packaging']);
    expect(waste.first['memberIds'], [papa]);
    final countdowns = (data['countdowns'] as List).cast<Map>();
    expect(countdowns.single['title'], 'Ostsee');
    expect(countdowns.single['days'], 40);
    expect(countdowns.single['running'], isFalse);
  });

  test('a chosen waste calendar that is gone counts as none', () async {
    final today = familyToday();
    write(
      Collections.wasteSettings,
      WasteSettings.recordId,
      const WasteSettings(sourceId: 'gone').toData(),
    );
    write(
      Collections.events,
      'p',
      CalendarEvent(
        id: 'p',
        title: 'Altpapier',
        start: DateTime(today.year, today.month, today.day + 3),
        end: DateTime(today.year, today.month, today.day + 4),
        allDay: true,
      ).toData(),
    );
    final waste = ((await overview())['waste'] as List).cast<Map>();
    expect(waste.map((w) => w['days']), [3]);
  });

  test('a waste calendar that has ended leaves the rest to titles '
      '(#728)', () async {
    final today = familyToday();
    DateTime inDays(int n) => DateTime(today.year, today.month, today.day + n);
    write(
      Collections.calendarSubscriptions,
      'abfall',
      const CalendarSubscription(
        id: 'abfall',
        name: 'Abfall',
        url: 'https://example.org/abfall.ics',
      ).toData(),
    );
    write(
      Collections.wasteSettings,
      WasteSettings.recordId,
      const WasteSettings(sourceId: 'abfall').toData(),
    );
    CalendarEvent bin(String id, String title, int days, {String? source}) =>
        CalendarEvent(
          id: id,
          title: title,
          start: inDays(days),
          end: inDays(days + 1),
          allDay: true,
          sourceId: source,
        );
    write(Collections.events, 'own', bin('own', 'Restmüll', 9).toData());
    Future<List<Object?>> days() async => [
      for (final p in (await overview())['waste'] as List) (p as Map)['days'],
    ];
    void imported(List<CalendarEvent> events) => app.records.writeAsServer([
      for (final e in events)
        SyncRecord(
          collection: Collections.externalEvents,
          id: e.id,
          data: e.toData(),
          updatedAt: 0,
        ),
      SyncRecord(
        collection: Collections.calendarSyncStatus,
        id: 'abfall',
        data: SubscriptionStatus(
          id: 'abfall',
          lastSync: DateTime.now(),
          eventCount: events.length,
        ).toData(),
        updatedAt: 0,
      ),
    ]);
    // Not read yet.
    expect(await days(), isEmpty);
    imported([bin('x1', 'Tour 3', -5, source: 'abfall')]);
    expect(await days(), [9]);
    // The next one goes on, into the new year too: only that one counts.
    imported([
      bin('x2', 'Tour 3', 16, source: 'abfall'),
      bin('x3', 'Tour 3', 45, source: 'abfall'),
    ]);
    expect(await days(), [16, 45]);
  });

  test('turns go pickup by pickup, as in the apps', () async {
    final today = familyToday();
    DateTime inDays(int n) => DateTime(today.year, today.month, today.day + n);
    // Someone who left the family is still in the settings.
    write(
      Collections.wasteSettings,
      WasteSettings.recordId,
      WasteSettings(memberIds: [mama, 'gone', papa], rotate: true).toData(),
    );
    for (var n = 0; n < 4; n++) {
      write(
        Collections.events,
        'p$n',
        CalendarEvent(
          id: 'p$n',
          title: 'Altpapier',
          start: inDays(1 + 14 * n),
          end: inDays(2 + 14 * n),
          allDay: true,
        ).toData(),
      );
    }
    final waste = (await overview())['waste'] as List;
    final who = [for (final w in waste.cast<Map>()) (w['memberIds'] as List)];
    expect(who, hasLength(4));
    for (final ids in who) {
      expect(ids, hasLength(1));
      expect([mama, papa], contains(ids.single));
    }
    for (var i = 1; i < who.length; i++) {
      expect(who[i], isNot(who[i - 1]), reason: 'pickup $i');
    }
  });

  test('without bin settings there are no pickups', () async {
    expect((await overview())['waste'], isEmpty);
  });
}
