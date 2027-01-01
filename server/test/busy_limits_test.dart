@Timeout(Duration(minutes: 1))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:famio_server/famio_server.dart';
import 'package:famio_server/src/dav/caldav_server.dart';
import 'package:famio_shared/famio_shared.dart';
import 'package:http/http.dart' as http;
import 'package:shelf/shelf_io.dart' as io;
import 'package:test/test.dart';
import 'package:web_socket_channel/io.dart';
import 'package:xml/xml.dart';

/// No single request holds up the server for the others (#716).
void main() {
  late FamioServerApp app;
  late FamilyMember mama;
  late HttpServer server;
  late String basic;
  late String token;

  setUp(() async {
    app = FamioServerApp.inMemory();
    mama = app.accounts.create(username: 'mama', displayName: 'Mama');
    token = app.accounts.createSession(mama.id);
    final (_, secret) = app.accounts.createAppPassword(mama.id, name: 'x');
    basic = 'Basic ${base64.encode(utf8.encode('mama:$secret'))}';
    server = await io.serve(app.handler, InternetAddress.loopbackIPv4, 0);
  });
  tearDown(() async {
    await server.close(force: true);
    await app.close();
    Directory(app.dataDir).deleteSync(recursive: true);
  });

  Uri url(String path) => Uri.parse('http://127.0.0.1:${server.port}$path');

  void appointments(int count, {String notes = ''}) =>
      app.records.writeAs(mama.id, [
        for (var i = 0; i < count; i++)
          SyncRecord(
            collection: Collections.events,
            id: 'e$i',
            data: {
              'title': 'Termin $i',
              'start': '2027-01-05T16:00:00.000Z',
              'end': '2027-01-05T17:00:00.000Z',
              'notes': notes,
            },
            updatedAt: 1000,
          ),
      ]);

  Future<http.Response> dav(String method, String body) async {
    final request = http.Request(method, url('/dav/calendars/mama/famio/'))
      ..headers['authorization'] = basic
      ..headers['content-type'] = 'application/xml'
      ..headers['depth'] = '1'
      ..body = body;
    return http.Response.fromStream(
      await request.send().timeout(const Duration(seconds: 20)),
    );
  }

  const ns = 'xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav"';
  String multiget(Iterable<String> ids) =>
      '<c:calendar-multiget $ns><d:prop><d:getetag/><c:calendar-data/></d:prop>'
      '${ids.map((id) => '<d:href>/dav/calendars/mama/famio/$id.ics</d:href>').join()}'
      '</c:calendar-multiget>';
  int entries(http.Response r) => XmlDocument.parse(
    utf8.decode(r.bodyBytes),
  ).rootElement.childElements.where((e) => e.name.local == 'response').length;

  test('a calendar app gets each appointment once', () async {
    appointments(3, notes: 'n' * 20000);
    final r = await dav('REPORT', multiget(List.filled(4000, 'e0')));
    expect(r.statusCode, 207);
    expect(entries(r), 1);
  });

  test('and some hundred at once, with those that are gone', () async {
    appointments(600);
    final r = await dav(
      'REPORT',
      multiget([for (var i = 0; i < 700; i++) 'e$i']),
    );
    expect(r.statusCode, 207);
    expect(entries(r), 700);
    expect(RegExp('HTTP/1.1 404').allMatches(r.body), hasLength(100));
  });

  test('but not thousands by name', () async {
    final r = await dav(
      'REPORT',
      multiget([for (var i = 0; i <= CalDavServer.maxEntries; i++) 'e$i']),
    );
    expect(r.statusCode, 403);
    expect(r.body, contains('<d:number-of-matches-within-limits/>'));
  });

  test('each property is answered once, and not any number of them', () async {
    appointments(100);
    Future<http.Response> ask(Iterable<String> names) => dav(
      'PROPFIND',
      '<d:propfind $ns><d:prop><d:getetag/>'
          '${names.map((n) => '<$n/>').join()}</d:prop></d:propfind>',
    );
    final same = await ask(List.filled(20000, 'a'));
    expect(same.statusCode, 207);
    expect(same.body.length, lessThan(100000));
    expect((await ask([for (var i = 0; i < 90; i++) 'a$i'])).statusCode, 207);
    expect((await ask([for (var i = 0; i < 101; i++) 'a$i'])).statusCode, 413);
  });

  test('others are answered while a large calendar goes out', () async {
    appointments(3000, notes: 'Notiz <&> ' * 100);
    final client = HttpClient();
    addTearDown(() => client.close(force: true));
    var done = false;
    var answered = 0;
    final all =
        dav(
          'REPORT',
          '<c:calendar-query $ns><d:prop><d:getetag/><c:calendar-data/></d:prop>'
              '<c:filter><c:comp-filter name="VCALENDAR">'
              '<c:comp-filter name="VEVENT"/></c:comp-filter></c:filter>'
              '</c:calendar-query>',
        ).then((r) {
          done = true;
          return r;
        });
    while (!done) {
      final request = await client.getUrl(url('/api/health'));
      await (await request.close()).drain<void>();
      if (!done) answered++;
    }
    expect(entries(await all), 3000);
    expect(answered, greaterThan(5));
  });

  test('the Apple profile takes an address, not a novel', () async {
    Future<int> profile(String address) async => (await http.post(
      url('/api/me/apple-profile'),
      headers: {
        'authorization': 'Bearer $token',
        'content-type': 'application/json',
      },
      body: jsonEncode({'url': address}),
    )).statusCode;
    expect(await profile('https://famio.example.org/famio/'), 201);
    expect(await profile('https://famio.example.org/${'a' * 2000}'), 400);
  });

  test('an address loses what it ends with, however often', () {
    expect(trimEnd('https://a.example/b/?#//', '?#/'), 'https://a.example/b');
    expect(trimEnd('///', '/'), '');
    final watch = Stopwatch()..start();
    expect(trimEnd('${'/' * 1000000}x//', '/'), hasLength(1000001));
    expect(watch.elapsed, lessThan(const Duration(seconds: 1)));
  });

  group('the connection for hints', () {
    test('ends when much comes in', () async {
      final socket = await Socket.connect('127.0.0.1', server.port);
      socket.done.ignore();
      final closed = Completer<void>();
      final answer = Completer<String>();
      socket.listen(
        (data) {
          if (!answer.isCompleted) answer.complete(latin1.decode(data));
        },
        onDone: closed.complete,
        onError: (Object _) => closed.isCompleted ? null : closed.complete(),
        cancelOnError: true,
      );
      socket.write(
        'GET /api/ws HTTP/1.1\r\nhost: x\r\nauthorization: Bearer $token\r\n'
        'connection: Upgrade\r\nupgrade: websocket\r\n'
        'sec-websocket-version: 13\r\n'
        'sec-websocket-key: ${base64.encode(List.filled(16, 1))}\r\n\r\n',
      );
      expect(await answer.future, startsWith('HTTP/1.1 101'));
      expect(app.hub.connectedClients, 1);
      // A message in parts that never ends.
      final part = Uint8List(64 * 1024);
      for (var i = 0; i < 16 && !closed.isCompleted; i++) {
        socket
          ..add([i == 0 ? 0x02 : 0x00, 0x80 | 127, 0, 0, 0, 0, 0, 1, 0, 0])
          ..add([0, 0, 0, 0])
          ..add(part);
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      await closed.future.timeout(const Duration(seconds: 10));
      socket.destroy();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(app.hub.connectedClients, 0);
    });

    test('still tells the apps about changes', () async {
      final ws = IOWebSocketChannel.connect(
        Uri.parse('ws://127.0.0.1:${server.port}/api/ws'),
        headers: {'authorization': 'Bearer $token'},
      );
      final hints = _Messages(ws.stream);
      expect(await hints.next, contains('"rev"'));
      ws.sink.add('hallo');
      app.hub.notifyMembersChanged();
      expect(await hints.next, contains('members'));
      await ws.sink.close();
    });
  });
}

/// The next message of [stream], one after the other.
class _Messages {
  _Messages(Stream<Object?> stream) : _messages = StreamIterator(stream);

  final StreamIterator<Object?> _messages;

  Future<String> get next async {
    await _messages.moveNext();
    return _messages.current! as String;
  }
}
