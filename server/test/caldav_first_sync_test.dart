import 'dart:async';
import 'dart:io';

import 'package:famio_server/famio_server.dart';
import 'package:famio_server/src/dav/caldav_sync.dart';
import 'package:famio_shared/famio_shared.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

String _two(int n) => n.toString().padLeft(2, '0');
String _day(DateTime d) => '${d.year}${_two(d.month)}${_two(d.day)}';

/// A calendar with [n] entries over the last years, one every other day.
http.Client _calendar(int n, {bool old = true, String Function(int i)? uid}) {
  final now = DateTime.now();
  String ics(int i) {
    final d = DateTime(
      now.year,
      now.month,
      old ? now.day - 100 - i * 2 : now.day + 1 + i % 300,
    );
    return 'BEGIN:VCALENDAR\r\nVERSION:2.0\r\nBEGIN:VEVENT\r\n'
        'UID:${uid?.call(i) ?? 'uid-$i@icloud'}\r\nDTSTAMP:20240101T080000Z\r\n'
        'DTSTART:${_day(d)}T090000Z\r\nDTEND:${_day(d)}T100000Z\r\n'
        'SUMMARY:Termin $i\r\nLOCATION:Musterstadt\r\n'
        'END:VEVENT\r\nEND:VCALENDAR\r\n';
  }

  http.Response multi(String body) => http.Response(
    '<?xml version="1.0"?><d:multistatus xmlns:d="DAV:"'
    ' xmlns:c="urn:ietf:params:xml:ns:caldav"'
    ' xmlns:cs="http://calendarserver.org/ns/">$body</d:multistatus>',
    207,
    headers: {'content-type': 'application/xml; charset=utf-8'},
  );
  return MockClient((r) async {
    if (r.method == 'PROPFIND' && r.headers['depth'] == '1') {
      return multi(
        [
          for (var i = 0; i < n; i++)
            '<d:response><d:href>/cal/e$i.ics</d:href><d:propstat><d:prop>'
                '<d:getetag>"$i"</d:getetag></d:prop>'
                '<d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>',
        ].join(),
      );
    }
    if (r.method == 'PROPFIND') {
      return multi(
        '<d:response><d:href>/cal/</d:href><d:propstat><d:prop>'
        '<cs:getctag>1</cs:getctag></d:prop>'
        '<d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>',
      );
    }
    if (r.method == 'REPORT') {
      return multi(
        [
          for (final m in RegExp(r'/cal/e(\d+)\.ics').allMatches(r.body))
            '<d:response><d:href>/cal/e${m[1]}.ics</d:href><d:propstat><d:prop>'
                '<d:getetag>"${m[1]}"</d:getetag><c:calendar-data>'
                '${ics(int.parse(m[1]!))}</c:calendar-data></d:prop>'
                '<d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>',
        ].join(),
      );
    }
    return http.Response('', 201, headers: {'etag': '"x"'});
  });
}

/// The first sync looked through all appointments for every entry of the
/// calendar: seconds in which the server answered nobody (#703).
void main() {
  late FamioServerApp app;
  late String mama;

  setUp(() {
    app = FamioServerApp.inMemory();
    mama = app.accounts.create(username: 'mama', displayName: 'Mama').id;
  });
  tearDown(() async {
    await app.close();
    Directory(app.dataDir).deleteSync(recursive: true);
  });

  CalDavSync connect(http.Client calendar) {
    app.db.execute(
      'INSERT INTO caldav_accounts (id, user_id, name, server_url, username,'
      ' password, calendar_url, calendar_name, only_mine, private_import,'
      " created_at) VALUES ('a', ?, 'iCloud', 'https://203.0.113.10/', 'u',"
      " 'p', 'https://203.0.113.10/cal/', 'Familie', 0, 0, 0)",
      [mama],
    );
    return CalDavSync(
      db: app.db,
      records: app.records,
      location: () => app.location,
      onChanged: () {},
      client: calendar,
      urlPolicy: RemoteUrlPolicy(lookup: (_) async => []),
    );
  }

  test('a big calendar does not hold up the server', () async {
    app.records.writeAs(mama, [
      for (var i = 0; i < 1500; i++)
        SyncRecord(
          collection: Collections.events,
          id: 'own$i',
          data: CalendarEvent(
            id: 'own$i',
            title: 'Familientermin $i',
            start: DateTime(2020, 1, 1 + i, 9),
            end: DateTime(2020, 1, 1 + i, 10),
          ).toData(),
          updatedAt: 1000 + i,
        ),
    ]);
    final sync = connect(_calendar(1500));
    var longest = Duration.zero;
    final beat = Stopwatch()..start();
    final timer = Timer.periodic(const Duration(milliseconds: 5), (_) {
      if (beat.elapsed > longest) longest = beat.elapsed;
      beat.reset();
    });
    final account = await sync.syncNow(mama, 'a');
    await Future<void>.delayed(const Duration(milliseconds: 20));
    timer.cancel();
    expect(account.error, isNull);
    // Took more than four seconds in one go; generous for slow machines.
    expect(longest, lessThan(const Duration(milliseconds: 1500)));
  });

  test('two addresses with the same appointment stay one', () async {
    // The second address carries the UID of the first.
    final sync = connect(_calendar(2, old: false, uid: (_) => 'gleich'));
    expect((await sync.syncNow(mama, 'a')).error, isNull);
    expect(app.records.all(Collections.events), hasLength(1));
  });
}
