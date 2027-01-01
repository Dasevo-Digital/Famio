import 'dart:async';
import 'dart:io';

import 'package:famio_server/famio_server.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

/// Connections that do nothing end early, all others stay (#732).
void main() {
  const idle = Duration(milliseconds: 400);
  late FamioServerApp app;
  late HttpServer server;

  setUp(() async {
    app = FamioServerApp.inMemory();
    server = await serveFamio(
      (request) => request.url.path == 'slow'
          ? Response.ok(
              Stream.periodic(
                const Duration(milliseconds: 200),
                (i) => [65 + i],
              ).take(8),
            )
          : app.handler(request),
      InternetAddress.loopbackIPv4,
      0,
      log: fail,
      idle: idle,
    );
  });
  tearDown(() async {
    await server.close(force: true);
    await app.close();
    Directory(app.dataDir).deleteSync(recursive: true);
  });

  test('75 seconds unless told otherwise', () async {
    final usual = await serveFamio(
      (_) => Response.ok(''),
      InternetAddress.loopbackIPv4,
      0,
      log: fail,
    );
    addTearDown(() => usual.close(force: true));
    expect(usual.idleTimeout, const Duration(seconds: 75));
  });

  test('a silent connection and half a request are closed', () async {
    for (final sent in [
      '',
      'GET /api/health HTTP/1.1\r\nhost: loc',
      // Answered, then silent.
      'GET /api/health HTTP/1.1\r\nhost: localhost\r\n\r\n',
    ]) {
      final socket = await Socket.connect('127.0.0.1', server.port);
      socket.write(sent);
      await socket
          .listen((_) {}, onError: (Object _) {})
          .asFuture<void>()
          .catchError((_) {})
          .timeout(idle * 4, onTimeout: () => fail('still open after "$sent"'));
      socket.destroy();
    }
  });

  test('a long answer and the connection for hints are not', () async {
    final mama = app.accounts.create(username: 'mama', displayName: 'Mama');
    final hints = await WebSocket.connect(
      'ws://127.0.0.1:${server.port}/api/ws',
      headers: {
        'authorization': 'Bearer ${app.accounts.createSession(mama.id)}',
      },
    );
    var closed = false;
    hints.listen((_) {}, onDone: () => closed = true);

    final client = HttpClient();
    addTearDown(() => client.close(force: true));
    final response = await (await client.getUrl(
      Uri.parse('http://127.0.0.1:${server.port}/slow'),
    )).close();
    expect(
      (await response.expand((c) => c).toList()).length,
      8,
      reason: 'longer than ${idle * 4}',
    );
    expect(closed, isFalse);
    await hints.close();
  });
}
