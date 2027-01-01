import 'dart:convert';
import 'dart:io';

import 'package:famio_server/famio_server.dart';
import 'package:famio_server/src/calendar/event_ics.dart';
import 'package:famio_shared/famio_shared.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';
import 'package:timezone/timezone.dart' as tz;
import 'package:xml/xml.dart';

/// An appointment in a year no calendar has is refused, and one stored
/// before costs only itself (#717).
void main() {
  late FamioServerApp app;
  late FamilyMember mama;
  late String token;
  late String basic;

  setUp(() {
    app = FamioServerApp.inMemory();
    mama = app.accounts.create(username: 'mama', displayName: 'Mama');
    token = app.accounts.createSession(mama.id);
    final (_, secret) = app.accounts.createAppPassword(mama.id, name: 'x');
    basic = 'Basic ${base64.encode(utf8.encode('mama:$secret'))}';
  });
  tearDown(() async {
    await app.close();
    Directory(app.dataDir).deleteSync(recursive: true);
  });

  Future<Response> send(
    String method,
    String path, {
    Object? body,
    bool dav = false,
  }) => Future.sync(
    () => app.handler(
      Request(
        method,
        Uri.parse('http://localhost:8765$path'),
        headers: {
          'authorization': dav ? basic : 'Bearer $token',
          'content-type': dav ? 'application/xml' : 'application/json',
          'depth': '1',
        },
        body: body is String ? body : (body == null ? null : jsonEncode(body)),
      ),
    ),
  );

  Map<String, Object?> event(
    String title, {
    String? start,
    String? end,
    String frequency = 'daily',
  }) => {
    'title': title,
    'start': start ?? '2027-01-05T16:00:00.000Z',
    'end': end ?? '2027-01-05T17:00:00.000Z',
    'allDay': false,
    'countdown': true,
    'recurrence': {'frequency': frequency, 'interval': 1},
  };
  SyncRecord record(String collection, String id, Map<String, Object?> data) =>
      SyncRecord(collection: collection, id: id, data: data, updatedAt: 1000);

  test('only that entry of a sync is refused', () async {
    Future<Map<String, Object?>> sync(List<SyncRecord> changes) async {
      final r = await send(
        'POST',
        '/api/sync',
        body: SyncRequest(
          since: 0,
          changes: changes,
          deferInvalidFiles: true,
        ).toJson(),
      );
      expect(r.statusCode, 200);
      return (jsonDecode(await r.readAsString()) as Map).cast();
    }

    final answer = await sync([
      record(Collections.events, 'first', event('x', start: '1600-01-01')),
      record(Collections.events, 'last', event('x', end: '2200-12-31')),
      record(Collections.events, 'before', event('x', start: '1599-12-31')),
      record(Collections.events, 'after', event('x', end: '2201-01-01')),
      record(Collections.tasks, 'task', {'title': 'x', 'due': '0001-01-01'}),
      record(Collections.tasks, 'fine', {'title': 'x', 'due': '2027-01-05'}),
    ]);
    expect(
      [for (final b in answer['blocked'] as List) (b as Map)['id']],
      ['before', 'after', 'task'],
    );
    for (final id in ['first', 'last']) {
      expect(app.records.get(Collections.events, id), isNotNull, reason: id);
    }
    expect(app.records.get(Collections.tasks, 'fine'), isNotNull);
  });

  test('birthdays without a year and old memorial days stay', () async {
    // Apple's year for them is 1604; the one of 31 December ends in 1605.
    app.records.writeAsServer([
      for (final (id, start, end) in [
        ('silvester', '1604-12-31', '1605-01-01'),
        ('april', '1604-04-12', '1604-04-13'),
        ('uroma', '1889-04-12', '1889-04-13'),
      ])
        record(Collections.events, id, {
          'title': id,
          'start': start,
          'end': end,
          'allDay': true,
          'recurrence': {'frequency': 'yearly', 'interval': 1},
        }),
    ]);
    for (final id in ['silvester', 'april', 'uroma']) {
      expect(
        recordDataIsValid(app.records.get(Collections.events, id)!),
        isTrue,
        reason: id,
      );
    }
    final answer = await send(
      'GET',
      '/api/calendar/occurrences?from=2026-12-01&to=2027-12-31',
    );
    final text = await answer.readAsString();
    for (final id in ['silvester', 'april', 'uroma']) {
      expect(text, contains(id));
    }
  });

  group('with some from before', () {
    setUp(() {
      app.records.writeAsServer([
        record(Collections.events, 'good', event('Training')),
        record(
          Collections.events,
          'late',
          event('Spät', end: '+275760-09-12T00:00:00.000Z'),
        ),
        record(
          Collections.events,
          'early',
          event('Früh', start: '-271821-04-21T00:00:00.000Z'),
        ),
        record(Collections.events, 'odd', event('Zahl')..['title'] = 7),
        record(Collections.tasks, 'rubbish', {'title': 'Müll'}),
        record(Collections.tasks, 'never', {
          'title': 'Nie',
          'due': '+275760-09-12T00:00:00.000',
        }),
      ]);
    });

    test('Home Assistant still gets the others', () async {
      final r = await send(
        'GET',
        '/api/calendar/occurrences?from=2027-01-01&to=2027-02-01',
      );
      expect(r.statusCode, 200);
      final found = jsonDecode(await r.readAsString()) as Map;
      expect(
        {for (final o in found['occurrences'] as List) (o as Map)['title']},
        {'Training'},
      );
      final overview = await send('GET', '/api/overview');
      expect(overview.statusCode, 200);
      final days = jsonDecode(await overview.readAsString()) as Map;
      expect(
        [for (final c in days['countdowns'] as List) (c as Map)['title']],
        ['Training'],
      );
    });

    test('and so do calendar apps and subscriptions', () async {
      const ns = 'xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav"';
      Future<String> ask(String calendar, String component) async {
        final r = await send(
          'REPORT',
          '/dav/calendars/mama/$calendar/',
          dav: true,
          body:
              '<c:calendar-query $ns><d:prop><d:getetag/><c:calendar-data/>'
              '</d:prop><c:filter><c:comp-filter name="VCALENDAR">'
              '<c:comp-filter name="$component"><c:time-range '
              'start="20270101T000000Z" end="20280101T000000Z"/>'
              '</c:comp-filter></c:comp-filter></c:filter></c:calendar-query>',
        );
        expect(r.statusCode, 207);
        return r.readAsString();
      }

      int entries(String xml) => XmlDocument.parse(xml)
          .rootElement
          .childElements
          .where((e) => e.localName == 'response')
          .length;
      final events = await ask('famio', 'VEVENT');
      expect(entries(events), 1);
      expect(events, contains('SUMMARY:Training'));
      final tasks = await ask('aufgaben', 'VTODO');
      expect(entries(tasks), 1);
      expect(tasks, contains('SUMMARY:Müll'));

      final feed = app.api.feeds.create(
        mama.id,
        name: 'Familie',
        scope: FeedScope.all,
      );
      final file = await send('GET', '/${feed.path}');
      expect(file.statusCode, 200);
      expect(
        'BEGIN:VEVENT'.allMatches(await file.readAsString()),
        hasLength(1),
      );
    });
  });

  group('from other calendars', () {
    ParsedEvent parse(String lines) => parseEventIcs(
      'BEGIN:VCALENDAR\r\nVERSION:2.0\r\nBEGIN:VEVENT\r\nUID:u\r\n'
      '${lines.trim().split('\n').map((l) => l.trim()).join('\r\n')}\r\n'
      'SUMMARY:x\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n',
      id: 'x',
      location: tz.getLocation('Europe/Berlin'),
    );
    void expectStorable(ParsedEvent parsed) => expect(
      recordDataIsValid(
        record(Collections.events, 'x', parsed.event!.toData()),
      ),
      isTrue,
    );

    test('a birthday without a year and a series without an end are kept', () {
      final birthday = parse('''
        DTSTART;VALUE=DATE:16040412
        RRULE:FREQ=YEARLY''');
      expectStorable(birthday);
      expect(
        birthday.event!.occurrencesBetween(DateTime(2027), DateTime(2028)),
        hasLength(1),
      );
      expectStorable(
        parse('''
          DTSTART:20270105T160000Z
          RRULE:FREQ=WEEKLY;UNTIL=99991231T235959Z'''),
      );
      final exceptions = parse('''
        DTSTART:20270105T160000Z
        RRULE:FREQ=WEEKLY
        EXDATE:00010101T160000Z,20270112T160000Z''');
      expectStorable(exceptions);
      expect(exceptions.event!.exceptions, {DateTime(2027, 1, 12)});
    });

    test('one in another age is not', () async {
      expect(parse('DTSTART:00010101T160000Z').unsupported, dateOutOfRange);
      Future<int> put(String calendar, String component, String date) async =>
          (await send(
            'PUT',
            '/dav/calendars/mama/$calendar/neu.ics',
            dav: true,
            body:
                'BEGIN:VCALENDAR\r\nVERSION:2.0\r\nBEGIN:$component\r\n'
                'UID:neu\r\n$date\r\nSUMMARY:x\r\nEND:$component\r\n'
                'END:VCALENDAR\r\n',
          )).statusCode;
      expect(await put('famio', 'VEVENT', 'DTSTART:30000101T100000Z'), 403);
      expect(await put('famio', 'VEVENT', 'DTSTART:20270101T100000Z'), 201);
      expect(await put('aufgaben', 'VTODO', 'DUE;VALUE=DATE:00010101'), 403);
      expect(await put('aufgaben', 'VTODO', 'DUE;VALUE=DATE:20270101'), 201);
    });
  });
}
