import 'dart:async';
import 'dart:io';

import 'package:famio_client/famio_client.dart';
import 'package:famio_server/famio_server.dart';
import 'package:shelf/shelf_io.dart' as io;
import 'package:test/test.dart';

/// Between the app and the server: forwards bytes until [cut], then
/// swallows them, like a connection that broke on the way. With
/// [swallowSockets], WebSocket handshakes go nowhere from the start (a
/// proxy or a network that lets requests through, but not the upgrade).
class _Gate {
  late final ServerSocket _listener;
  var _cut = false;
  var swallowSockets = false;
  final _sockets = <Socket>[];

  int get port => _listener.port;

  Future<void> start(int target) async {
    _listener = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    _listener.listen((client) async {
      final server = await Socket.connect(InternetAddress.loopbackIPv4, target);
      _sockets.addAll([client, server]);
      var swallowed = false;
      client.listen(
        (d) {
          if (swallowSockets &&
              String.fromCharCodes(
                d,
              ).toLowerCase().contains('upgrade: websocket')) {
            swallowed = true;
          }
          if (!_cut && !swallowed) server.add(d);
        },
        onError: (_) {},
        onDone: () {},
      );
      server.listen(
        (d) {
          if (!_cut) client.add(d);
        },
        onError: (_) {},
        onDone: () {},
      );
    });
  }

  void cut() => _cut = true;

  Future<void> close() async {
    for (final s in _sockets) {
      s.destroy();
    }
    await _listener.close();
  }
}

/// Signing out stops the engine; closing its WebSocket waited for the
/// server's answer, which never comes over a broken connection. The
/// sign-out then never finished: session, keychain entry and the device's
/// data stayed (a sign-out from another device, GRU-051).
void main() {
  late FamioServerApp app;
  late HttpServer server;
  late _Gate gate;
  late String token;
  late String memberId;

  setUp(() async {
    app = FamioServerApp.inMemory();
    server = await io.serve(app.handler, InternetAddress.loopbackIPv4, 0);
    gate = _Gate();
    await gate.start(server.port);
    final m = app.accounts.create(username: 'mama', displayName: 'Mama');
    memberId = m.id;
    token = app.accounts.createSession(m.id);
  });
  tearDown(() async {
    await gate.close();
    await server.close(force: true);
    await app.close();
  });

  SyncEngine engine() => SyncEngine(
    store: LocalStore.open(':memory:'),
    api: FamioApiClient('http://127.0.0.1:${gate.port}', token: token),
    memberId: memberId,
  );

  Future<void> stopsSoon(SyncEngine e) async {
    final watch = Stopwatch()..start();
    await e.dispose().timeout(const Duration(seconds: 10));
    expect(watch.elapsed, lessThan(const Duration(seconds: 4)));
  }

  test('a socket whose handshake is never answered', () async {
    gate.swallowSockets = true;
    final e = engine()..start();
    // The first sync goes through; the socket waits for its answer.
    final idle = DateTime.now().add(const Duration(seconds: 10));
    while (e.status.state != SyncState.idle && DateTime.now().isBefore(idle)) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    expect(e.live, isFalse);
    await stopsSoon(e);
  });

  test('an open socket when the connection broke', () async {
    final e = engine()..start();
    final up = DateTime.now().add(const Duration(seconds: 10));
    while (!e.live && DateTime.now().isBefore(up)) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    expect(e.live, isTrue);
    gate.cut();
    await stopsSoon(e);
  });
}
