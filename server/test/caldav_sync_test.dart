import 'dart:convert';
import 'dart:io';

import 'package:famio_server/famio_server.dart';
import 'package:famio_shared/famio_shared.dart';
import 'package:http/http.dart' as http;
import 'package:shelf/shelf_io.dart' as io;
import 'package:test/test.dart';

/// A Famio server with one member, reachable over HTTP.
class Node {
  Node._(this.app, this.server, this.base, this.token, this.memberId);

  static Future<Node> start(String username) async {
    final app = FamioServerApp.inMemory();
    Node? node;
    final server = await io.serve(
      (request) async {
        final response = await app.handler(request);
        final rewrite = node?.rewrite;
        if (rewrite == null || request.method != 'REPORT') return response;
        final body = utf8.encode(rewrite(await response.readAsString()));
        return response.change(
          headers: {'content-length': '${body.length}'},
          body: body,
        );
      },
      InternetAddress.loopbackIPv4,
      0,
    );
    final base = Uri.parse('http://localhost:${server.port}/');
    final login = await http.post(
      base.resolve('api/auth/setup'),
      headers: {'content-type': 'application/json'},
      body: jsonEncode({
        'username': username,
        'password': 'tulpe-regal-7',
        'setupCode': app.setupCode,
      }),
    );
    final body = jsonDecode(login.body) as Map;
    return node = Node._(
      app,
      server,
      base,
      body['token'] as String,
      (body['member'] as Map)['id'] as String,
    );
  }

  final FamioServerApp app;
  final HttpServer server;

  /// Changes what it answers a calendar query with: what Famio itself never
  /// sends, but other calendars do.
  String Function(String body)? rewrite;
  final Uri base;
  final String token;
  final String memberId;

  Future<Object?> call(String method, String path, [Object? body]) async {
    final request = http.Request(method, base.resolve(path))
      ..headers['authorization'] = 'Bearer $token'
      ..headers['content-type'] = 'application/json';
    if (body != null) request.body = jsonEncode(body);
    final response = await http.Response.fromStream(await request.send());
    if (response.statusCode >= 300) {
      throw StateError('${response.statusCode}: ${response.body}');
    }
    return jsonDecode(response.body);
  }

  void save(CalendarEvent e, {int? updatedAt, bool deleted = false}) {
    // Always later than the last one: two changes within the same
    // millisecond, and the second would not count as newer.
    final now = DateTime.now().millisecondsSinceEpoch;
    _lastSave = now > _lastSave ? now : _lastSave + 1;
    app.records.writeAs(memberId, [
      SyncRecord(
        collection: Collections.events,
        id: e.id,
        data: deleted ? const {} : e.toData(),
        deleted: deleted,
        updatedAt: updatedAt ?? _lastSave,
      ),
    ]);
  }

  var _lastSave = 0;

  Map<String, CalendarEvent> get events => {
    for (final r in app.records.all(Collections.events))
      r.id: CalendarEvent.fromRecord(r),
  };

  Future<void> close() async {
    await server.close(force: true);
    await app.close();
  }
}

CalendarEvent event(String id, String title, {int days = 3}) {
  final start = DateTime.now().add(Duration(days: days));
  final at = DateTime(start.year, start.month, start.day, 10);
  return CalendarEvent(
    id: id,
    title: title,
    start: at,
    end: at.add(const Duration(hours: 1)),
  );
}

void main() {
  late Node remote; // Plays iCloud: another Famio via its CalDAV server.
  late Node famio;
  late String secret;
  late CalDavAccount account;

  Future<CalDavAccount> sync() async => CalDavAccount.fromJson(
    (await famio.call('POST', 'api/calendar/caldav/${account.id}/sync') as Map)
        .cast(),
  );

  setUp(() async {
    remote = await Node.start('oma');
    famio = await Node.start('mama');
    secret =
        (await remote.call('POST', 'api/me/app-passwords', {
                  'name': 'Famio von Mama',
                  'password': 'tulpe-regal-7',
                })
                as Map)['secret']
            as String;
    remote.save(event('r1', 'Omas Geburtstag', days: 5));
    famio.save(event('f1', 'Elternabend'));
    famio.save(event('secret', 'Kinderarzt').copyWith(confidential: true));
    famio.save(event('old', 'Längst vorbei', days: -200));

    final found =
        await famio.call('POST', 'api/calendar/caldav/discover', {
              // Only the server address: found via /.well-known/caldav.
              'url': remote.base.toString(),
              'username': 'oma',
              'password': secret,
            })
            as Map;
    final calendars = [
      for (final c in found['calendars'] as List)
        CalDavCalendarInfo.fromJson((c as Map).cast()),
    ];
    expect(calendars.single.name, 'Famio');
    expect(calendars.single.readOnly, isFalse);

    account = CalDavAccount.fromJson(
      (await famio.call('POST', 'api/calendar/caldav', {
                'serverUrl': remote.base.toString(),
                'username': 'oma',
                'password': secret,
                'calendarUrl': calendars.single.url,
                'calendarName': calendars.single.name,
              })
              as Map)
          .cast(),
    );
  });

  tearDown(() async {
    await famio.close();
    await remote.close();
  });

  test('first sync brings both sides together', () async {
    expect(account.error, isNull);
    // Remote event arrived in Famio …
    expect(
      famio.events.values.map((e) => e.title),
      contains('Omas Geburtstag'),
    );
    // … and Famio's own went there, except the confidential and old one.
    final there = remote.events.values.map((e) => e.title).toSet();
    expect(there, containsAll(['Elternabend', 'Omas Geburtstag']));
    expect(there, isNot(contains('Kinderarzt')));
    expect(there, isNot(contains('Längst vorbei')));
    expect(account.linkedEvents, 2);

    // Nothing changed: a second sync is quiet.
    final revRemote = remote.app.records.currentRev;
    final revFamio = famio.app.records.currentRev;
    await sync();
    expect(remote.app.records.currentRev, revRemote);
    expect(famio.app.records.currentRev, revFamio);
  });

  test('edits and deletions travel both ways', () async {
    // Edited there.
    remote.save(remote.events['r1']!.copyWith(title: 'Omas 80.'));
    // Edited here (the event Famio pushed).
    famio.save(famio.events['f1']!.copyWith(title: 'Elternabend Kita'));
    await sync();
    expect(
      famio.events.values.map((e) => e.title),
      containsAll(['Omas 80.', 'Elternabend Kita']),
    );
    expect(
      remote.events.values.map((e) => e.title),
      containsAll(['Omas 80.', 'Elternabend Kita']),
    );

    // Deleted there, and deleted here.
    remote.save(remote.events['r1']!, deleted: true);
    famio.save(famio.events['f1']!, deleted: true);
    await sync();
    expect(
      famio.events.values.map((e) => e.title),
      isNot(contains('Omas 80.')),
    );
    expect(remote.events, isEmpty);
  });

  test('one in a year no calendar has does not hold up the others', () async {
    final start = RegExp('DTSTART:[0-9]{4}');
    remote.rewrite = (body) => body.replaceFirstMapped(
      RegExp(r'BEGIN:VEVENT(?:(?!END:VEVENT)[^])*Urzeit'),
      (m) => m[0]!.replaceFirst(start, 'DTSTART:0001'),
    );
    remote.save(event('odd', 'Urzeit'));
    remote.save(event('next', 'Zahnarzt'));
    final state = await sync();
    expect(state.error, isNull);
    final titles = famio.events.values.map((e) => e.title);
    expect(titles, contains('Zahnarzt'));
    expect(titles, isNot(contains('Urzeit')));
  });

  test('marking an event confidential removes it there', () async {
    famio.save(famio.events['f1']!.copyWith(confidential: true));
    await sync();
    expect(remote.events.values.map((e) => e.title), ['Omas Geburtstag']);
    // Famio keeps it.
    expect(famio.events['f1']!.confidential, isTrue);
  });

  test('when both sides changed, the newer change wins', () async {
    final pulledId = famio.events.values
        .firstWhere((e) => e.title == 'Omas Geburtstag')
        .id;
    final now = DateTime.now().millisecondsSinceEpoch;
    famio.save(
      famio.events[pulledId]!.copyWith(title: 'Älter (Famio)'),
      updatedAt: now - 60000,
    );
    await Future<void>.delayed(const Duration(milliseconds: 1100));
    remote.save(remote.events['r1']!.copyWith(title: 'Neuer (dort)'));
    await sync();
    expect(famio.events[pulledId]!.title, 'Neuer (dort)');
    expect(remote.events['r1']!.title, 'Neuer (dort)');
  });

  test('removing the connection removes only imported events', () async {
    await famio.call('DELETE', 'api/calendar/caldav/${account.id}');
    expect(
      famio.events.values.map((e) => e.title),
      isNot(contains('Omas Geburtstag')),
    );
    expect(famio.events.values.map((e) => e.title), contains('Elternabend'));
    // The other calendar keeps everything.
    expect(remote.events.length, 2);
    final list = await famio.call('GET', 'api/calendar/caldav') as Map;
    expect(list['accounts'], isEmpty);
  });

  group('only in Famio\'s books (#675)', () {
    late FamilyMember papa;
    late int from;
    List<String> told() {
      famio.app.push.tellEventChanges();
      return [
        for (final n in famio.app.notices.after(papa.id, from)) '${n['title']}',
      ];
    }

    setUp(() async {
      papa = famio.app.accounts.create(username: 'papa', displayName: 'Papa');
      final party = famio.events.values.firstWhere(
        (e) => e.title == 'Omas Geburtstag',
      );
      famio.save(party.copyWith(memberIds: [papa.id]));
      await sync();
      famio.app.push.tellEventChanges();
      from = famio.app.notices.latest(papa.id);
    });

    test('removing the connection cancels nothing', () async {
      await famio.call('DELETE', 'api/calendar/caldav/${account.id}');
      expect(
        famio.events.values.map((e) => e.title),
        isNot(contains('Omas Geburtstag')),
      );
      expect(told(), isEmpty);
    });

    test('neither does showing a series read-only', () async {
      final party = remote.events['r1']!;
      remote.save(
        party.copyWith(
          recurrence: const Recurrence(RecurrenceFrequency.weekly),
        ),
      );
      // One date of it was moved there, which Famio cannot write back.
      String utc(DateTime t) {
        final iso = t.toUtc().toIso8601String().substring(0, 19);
        return '${iso.replaceAll(RegExp('[-:]'), '')}Z';
      }

      final date = party.start.add(const Duration(days: 7));
      remote.rewrite = (body) => body.replaceFirstMapped(
        RegExp(r'(BEGIN:VEVENT(?:(?!END:VEVENT)[^])*Omas 80\.[^]*?END:VEVENT)'),
        (m) {
          final uid = RegExp(r'UID:[^\r\n&]+').firstMatch(m[1]!)![0];
          return '${m[1]}\r\nBEGIN:VEVENT\r\n$uid\r\n'
              'RECURRENCE-ID:${utc(date)}\r\n'
              'DTSTART:${utc(date.add(const Duration(hours: 2)))}\r\n'
              'DTEND:${utc(date.add(const Duration(hours: 3)))}\r\n'
              'SUMMARY:Omas 80. später\r\nEND:VEVENT';
        },
      );
      remote.save(remote.events['r1']!.copyWith(title: 'Omas 80.'));
      final state = await sync();
      expect(state.error, isNull);
      expect(
        famio.events.values.map((e) => e.title),
        isNot(contains('Omas 80.')),
      );
      expect(
        famio.app.records
            .all(Collections.externalEvents)
            .map((r) => r.data['title']),
        contains('Omas 80. später'),
        reason: 'shown read-only from now on',
      );
      expect(told(), isEmpty);
    });

    test('deleted there is a cancellation', () async {
      remote.save(remote.events['r1']!, deleted: true);
      await sync();
      expect(told(), ['Abgesagt: Omas Geburtstag']);
    });
  });

  test('a wrong password is reported, not thrown', () async {
    await famio.call('PATCH', 'api/calendar/caldav/${account.id}', {
      'password': 'falsch',
    });
    final state = await sync();
    expect(state.error, contains('Anmeldung'));
  });

  test('a resource renamed on the other side stays the same event', () async {
    // Like Google: the event Famio pushed shows up under another address,
    // still with its UID.
    final pushed = remote.events['f1']!;
    remote.save(pushed, deleted: true);
    remote.app.records.writeAs(remote.memberId, [
      SyncRecord(
        collection: Collections.events,
        id: 'renamed-by-server',
        data: {...pushed.toData(), 'icalUid': 'f1@famio'},
        updatedAt: DateTime.now().millisecondsSinceEpoch,
      ),
    ]);
    final state = await sync();
    expect(state.error, isNull);
    // Neither deleted nor duplicated in Famio.
    expect(
      famio.events.values.where((e) => e.title == 'Elternabend'),
      hasLength(1),
    );
    expect(famio.events['f1'], isNotNull);
    // Edits keep going to the new address.
    famio.save(famio.events['f1']!.copyWith(title: 'Elternabend neu'));
    await sync();
    expect(remote.events['renamed-by-server']!.title, 'Elternabend neu');
    expect(remote.events.containsKey('f1'), isFalse);
  });
}
