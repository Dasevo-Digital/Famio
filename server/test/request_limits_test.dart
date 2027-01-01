import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:famio_server/famio_server.dart';
import 'package:famio_server/src/api_exception.dart';
import 'package:famio_server/src/request_body.dart';
import 'package:famio_shared/famio_shared.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as io;
import 'package:test/test.dart';

/// What a request may bring along (#713): little without a login, a form's
/// worth with one, much only for syncing and calendar files.
void main() {
  late FamioServerApp app;
  late FamilyMember mama;

  setUp(() {
    app = FamioServerApp.inMemory(
      httpClient: MockClient((_) async => http.Response('', 404)),
    );
    mama = app.accounts.create(
      username: 'mama',
      displayName: 'Mama',
      isAdmin: true,
    );
  });
  tearDown(() async {
    await app.close();
    Directory(app.dataDir).deleteSync(recursive: true);
  });

  const chunk = 8 * 1024;

  /// Sends [size] bytes of JSON in chunks; how many the server took.
  Future<({Response response, int taken})> send(
    String method,
    String path, {
    String? token,
    int size = 1024 * 1024,
    bool announced = false,
  }) async {
    var taken = 0;
    Stream<List<int>> body() async* {
      yield utf8.encode('{"x":"');
      while (taken < size) {
        taken += chunk;
        yield Uint8List(chunk)..fillRange(0, chunk, 0x61);
      }
      yield utf8.encode('"}');
    }

    final response = await app.handler(
      Request(
        method,
        Uri.parse('http://localhost:8765$path'),
        headers: {
          'content-type': 'application/json',
          'origin': 'http://localhost:8765',
          'host': 'localhost:8765',
          if (announced) 'content-length': '${size + 8}',
          if (token != null) 'authorization': 'Bearer $token',
        },
        body: body(),
      ),
    );
    return (response: response, taken: taken);
  }

  final writes = ['POST', 'PUT', 'PATCH', 'DELETE'];
  Iterable<String> paths() => app.routes
      .where((r) => r.startsWith('/api/'))
      .map((r) => r.replaceAll(RegExp('<[^>]+>'), 'x'))
      .toSet();

  test('without a login, no route takes more than a form', () async {
    for (final path in paths()) {
      for (final method in writes) {
        final r = await send(method, path);
        expect(
          r.taken,
          lessThanOrEqualTo(16 * 1024 + 2 * chunk),
          reason: '$method $path',
        );
        // Signing out needs none, and looks at none.
        if (r.response.statusCode == 200) expect(r.taken, 0, reason: path);
      }
    }
  });

  test(
    'the routes without a login refuse it by its announced length',
    () async {
      for (final path in [
        '/api/auth/login',
        '/api/auth/login/two-factor',
        '/api/auth/device-pair',
        '/api/auth/passkey',
        '/api/auth/sso/start',
        '/api/auth/sso/confirm',
        '/api/auth/sso/poll',
        '/api/auth/invite/check',
        '/api/auth/invite',
      ]) {
        final r = await send(
          'POST',
          path,
          size: 16 * 1024 + 1,
          announced: true,
        );
        expect(r.response.statusCode, 413, reason: path);
        expect(r.taken, 0, reason: path);
      }
    },
  );

  test('with a login, most routes take a form', () async {
    // More on purpose: 1000 positions, and the two large ones.
    final more = {
      '/api/location/report': 512 * 1024,
      '/api/sync': 1 << 30,
      '/api/calendar/ics-file': 1 << 30,
      // Files have the upload limit.
      '/api/files': 1 << 30,
    };
    for (final path in paths()) {
      for (final method in writes) {
        // Some routes end the session or the account's other ones.
        final token = app.accounts.createSession(mama.id);
        final r = await send(method, path, token: token);
        expect(
          r.taken,
          lessThanOrEqualTo((more[path] ?? 64 * 1024) + 2 * chunk),
          reason: '$method $path',
        );
      }
    }
  });

  test('a phone reports 1000 positions', () async {
    final token = app.accounts.createSession(mama.id);
    final body = jsonEncode({
      'device': 'Telefon',
      'platform': 'android',
      'alertsSince': 1767254400000,
      'fixes': [
        for (var i = 0; i < 1000; i++)
          {
            'lat': 52.123456789012345,
            'lon': 13.123456789012345,
            'acc': 12.300000190734863,
            'battery': 80,
            'at': DateTime.now().millisecondsSinceEpoch - i * 60000,
            'speed': 1.2345678901234567,
          },
      ],
    });
    expect(body.length, greaterThan(64 * 1024));
    final r = await app.handler(
      Request(
        'POST',
        Uri.parse('http://localhost:8765/api/location/report'),
        headers: {
          'content-type': 'application/json',
          'authorization': 'Bearer $token',
        },
        body: body,
      ),
    );
    expect(r.statusCode, 200);
  });

  Future<Response> sync(List<SyncRecord> changes) => Future.sync(
    () => app.handler(
      Request(
        'POST',
        Uri.parse('http://localhost:8765/api/sync'),
        headers: {
          'content-type': 'application/json',
          'authorization': 'Bearer ${app.accounts.createSession(mama.id)}',
        },
        body: jsonEncode(
          SyncRequest(since: app.records.currentRev, changes: changes).toJson(),
        ),
      ),
    ),
  );

  test('an app syncs 500 large entries at once', () async {
    final r = await sync([
      for (var i = 0; i < 500; i++)
        SyncRecord(
          collection: Collections.notes,
          id: 'n$i',
          data: {
            'title': 'Notiz $i',
            'text': '“Übung” ${'ä, [x] {y} ' * 2000}',
          },
          updatedAt: 1000,
        ),
    ]);
    expect(r.statusCode, 200);
    expect(app.records.get(Collections.notes, 'n499'), isNotNull);
  });

  test('a calendar file of 10 MB is read', () async {
    final ics = StringBuffer('BEGIN:VCALENDAR\r\nVERSION:2.0\r\n');
    for (var i = 0; i < 1000; i++) {
      ics.write(
        'BEGIN:VEVENT\r\nUID:e$i\r\nDTSTART:20270105T100000Z\r\n'
        'DTEND:20270105T110000Z\r\nSUMMARY:Termin $i\r\n'
        'DESCRIPTION:${r'Zeile\, und \"mehr\"\n' * 500}\r\nEND:VEVENT\r\n',
      );
    }
    ics.write('END:VCALENDAR\r\n');
    expect(ics.length, greaterThan(10 * 1000 * 1000));
    final r = await app.handler(
      Request(
        'POST',
        Uri.parse('http://localhost:8765/api/calendar/ics-file'),
        headers: {
          'content-type': 'application/json',
          'authorization': 'Bearer ${app.accounts.createSession(mama.id)}',
        },
        body: jsonEncode({'ics': '$ics'}),
      ),
    );
    expect(r.statusCode, 200);
    final answer = jsonDecode(await r.readAsString()) as Map;
    expect(answer['events'], hasLength(1000));
  });

  group('the values of a JSON body', () {
    void check(
      String json, {
      int maxValues = 10,
      int maxDepth = 3,
      int at = 1,
    }) {
      final bounds = JsonBounds(maxValues: maxValues, maxDepth: maxDepth);
      final bytes = utf8.encode(json);
      for (var i = 0; i < bytes.length; i += at) {
        bounds.add(bytes.sublist(i, (i + at).clamp(0, bytes.length)));
      }
    }

    final refused = throwsA(
      isA<ApiException>().having((e) => e.status, 'status', 413),
    );

    test('are counted before it is parsed', () {
      check('{"a":[1,2,3,4,5,6,7,8]}');
      expect(() => check('{"a":[${'{},' * 10}{}]}'), refused);
      check('[[[1]]]');
      expect(() => check('[[[[1]]]]'), refused);
    });

    test('but not what is inside a text', () {
      final text = jsonEncode({'a': '${'[{,' * 50}"\\ä🎂\\"${'[{,' * 50}'});
      for (final at in [1, 2, 3, 7, 1000]) {
        check(text, at: at);
      }
    });

    test('a request beyond gets no further', () async {
      Future<int> post(String x) async => (await app.handler(
        Request(
          'POST',
          Uri.parse('http://localhost:8765/api/auth/login'),
          headers: {'content-type': 'application/json'},
          body: '{"username":"mama","x":$x}',
        ),
      )).statusCode;
      expect(await post('${'[' * 60}${']' * 60}'), 401);
      expect(await post('${'[' * 100}${']' * 100}'), 413);
    });

    test('a sync with very many values is refused', () async {
      final r = await app.handler(
        Request(
          'POST',
          Uri.parse('http://localhost:8765/api/sync'),
          headers: {
            'content-type': 'application/json',
            'authorization': 'Bearer ${app.accounts.createSession(mama.id)}',
          },
          body: '{"since":0,"x":[${'{},' * 400000}{}]}',
        ),
      );
      expect(r.statusCode, 413);
    });
  });

  group('large requests', () {
    Request request(Stream<List<int>> body, {int? length}) => Request(
      'POST',
      Uri.parse('http://localhost:8765/api/sync'),
      headers: {if (length != null) 'content-length': '$length'},
      body: body,
    );

    test('go two at a time, the others wait their turn', () async {
      final large = LargeRequests();
      final bodies = [
        for (var i = 0; i < 4; i++) StreamController<List<int>>(),
      ];
      final size = LargeRequests.from + 1;
      final done = <int>[];
      final all = [
        for (final (i, body) in bodies.indexed)
          large.run((turn) async {
            // The third announces no length: it notices while reading.
            await readBody(
              request(body.stream, length: i == 2 ? null : size),
              limit: 1 << 20,
              turn: turn,
            );
            done.add(i);
          }),
      ];
      Future<void> finish(int i) async {
        bodies[i].add(Uint8List(size));
        await bodies[i].close();
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }

      await Future<void>.delayed(Duration.zero);
      // The first two have their place, and keep it while they go on. The
      // others' data waits, as does the end of their streams.
      bodies[2].add(Uint8List(size));
      unawaited(bodies[2].close());
      bodies[3].add(Uint8List(size));
      unawaited(bodies[3].close());
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(done, isEmpty);
      await finish(1);
      expect(done, unorderedEquals([1, 2, 3]));
      await finish(0);
      await Future.wait(all);
      expect(done.last, 0);
    });

    test('a place is handed on, whatever became of its request', () async {
      final large = LargeRequests(atOnce: 1);
      final first = Completer<void>();
      final order = <String>[];
      final a = large.run((turn) async {
        await turn.take();
        order.add('a');
        await first.future;
        throw StateError('broken');
      });
      final b = large.run((turn) async {
        await turn.take();
        order.add('b');
      });
      await Future<void>.delayed(Duration.zero);
      // Never large: it does not wait.
      await large.run((turn) async => order.add('small'));
      expect(order, ['a', 'small']);
      first.complete();
      await expectLater(a, throwsStateError);
      await b;
      await large.run((turn) => turn.take());
      expect(order, ['a', 'small', 'b']);
    });
  });

  group('a body that stops arriving', () {
    late HttpServer server;
    setUp(() async {
      app.api.bodyPatience = const BodyPatience(
        pause: Duration(milliseconds: 300),
        uploadPause: Duration(milliseconds: 600),
      );
      server = await io.serve(app.handler, InternetAddress.loopbackIPv4, 0);
    });
    tearDown(() => server.close(force: true));

    /// The answer to a request that announces 100 bytes and sends one.
    Future<String> stall(String head) async {
      final socket = await Socket.connect('127.0.0.1', server.port);
      socket.write('$head\r\nhost: localhost\r\ncontent-length: 100\r\n\r\n{');
      // Ends only because the server closes the connection.
      final answer = await utf8
          .decodeStream(socket)
          .timeout(const Duration(seconds: 10));
      socket.destroy();
      return answer.split('\r\n').first;
    }

    test('ends with 408, and the connection is free', () async {
      expect(
        await stall(
          'POST /api/auth/login HTTP/1.1\r\ncontent-type: application/json',
        ),
        startsWith('HTTP/1.1 408'),
      );
      final (_, secret) = app.accounts.createAppPassword(mama.id, name: 'x');
      final basic = base64.encode(utf8.encode('mama:$secret'));
      expect(
        await stall(
          'PROPFIND /dav/calendars/mama/famio/ HTTP/1.1\r\n'
          'authorization: Basic $basic',
        ),
        startsWith('HTTP/1.1 408'),
      );
    });

    test('an unfinished upload leaves nothing behind', () async {
      // Given up on while it is being stored: without an answer.
      await stall(
        'POST /api/files?name=a.pdf HTTP/1.1\r\ncontent-type: application/pdf'
        '\r\nauthorization: Bearer ${app.accounts.createSession(mama.id)}',
      );
      expect(app.files.usage().$1, 0);
    });

    test('one that arrives slowly is fine', () async {
      final socket = await Socket.connect('127.0.0.1', server.port);
      final body = jsonEncode({'username': 'mama', 'password': 'x'});
      socket.write(
        'POST /api/auth/login HTTP/1.1\r\nhost: localhost\r\n'
        'connection: close\r\n'
        'content-type: application/json\r\ncontent-length: ${body.length}\r\n\r\n',
      );
      for (final part in [body.substring(0, 9), body.substring(9)]) {
        await Future<void>.delayed(const Duration(milliseconds: 150));
        socket.write(part);
      }
      final answer = await utf8.decodeStream(socket);
      expect(answer, startsWith('HTTP/1.1 401'));
      socket.destroy();
    });
  });
}
