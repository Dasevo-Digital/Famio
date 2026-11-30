// A peer that takes the connection but never answers TLS (a tarpit) must
// not keep it open (#613): cancelling and the HTTP client's time limit end
// the attempt and close the connection. What TLS carries afterwards still
// arrives in full, both ways.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:famio_server/famio_server.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:test/test.dart';

/// Takes connections and never says a word.
class _Tarpit {
  late final ServerSocket _server;
  final _open = <Socket>{};
  var accepted = 0;

  int get port => _server.port;
  int get open => _open.length;

  Future<void> start() async {
    _server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    _server.listen((socket) {
      accepted++;
      _open.add(socket);
      void gone([_]) {
        if (_open.remove(socket)) socket.destroy();
      }

      socket.listen((_) {}, onDone: gone, onError: gone);
    });
  }

  Future<void> stop() async {
    for (final socket in _open.toList()) {
      socket.destroy();
    }
    await _server.close();
  }
}

/// Waits until [done] holds; fails after [within].
Future<void> _until(
  bool Function() done, {
  Duration within = const Duration(seconds: 3),
}) async {
  final clock = Stopwatch()..start();
  while (!done()) {
    if (clock.elapsed > within) fail('not within $within');
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

void main() {
  group('a TLS handshake nobody answers', () {
    late _Tarpit tarpit;
    setUp(() async {
      tarpit = _Tarpit();
      await tarpit.start();
    });
    tearDown(() => tarpit.stop());

    Uri url([String path = '']) =>
        Uri.parse('https://kalender.example:${tarpit.port}/$path');

    test('ends when cancelled, and its connection is closed', () async {
      final task = await connectToAddresses(url(), [
        InternetAddress.loopbackIPv4,
      ]);
      await _until(() => tarpit.accepted == 1);
      // The handshake has started and waits for an answer.
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(tarpit.open, 1);

      final clock = Stopwatch()..start();
      task.cancel();
      await expectLater(
        task.socket.timeout(const Duration(seconds: 2)),
        throwsA(isA<SocketException>()),
      );
      expect(clock.elapsed, lessThan(const Duration(seconds: 1)));
      await _until(() => tarpit.open == 0);
    });

    test('the time limit of the HTTP client closes the connections', () async {
      final client = HttpClient()
        ..connectionTimeout = const Duration(milliseconds: 300)
        ..connectionFactory = (uri, _, _) =>
            connectToAddresses(uri, [InternetAddress.loopbackIPv4]);
      addTearDown(() => client.close(force: true));

      const fetches = 10;
      final failures = await Future.wait([
        for (var i = 0; i < fetches; i++)
          client
              .getUrl(url('$i'))
              .then<Object?>((_) => null, onError: (Object e) => e),
      ]);
      expect(failures, everyElement(isA<SocketException>()));
      expect(tarpit.accepted, fetches);
      await _until(() => tarpit.open == 0);
    });

    test('also through the client of the remote URL policy', () async {
      // As [RemoteUrlPolicy.client] builds it, with the server's limit.
      final client = IOClient(
        HttpClient()
          ..connectionTimeout = const Duration(milliseconds: 300)
          ..connectionFactory = (uri, _, _) =>
              connectToAddresses(uri, [InternetAddress.loopbackIPv4]),
      );
      addTearDown(client.close);
      for (var i = 0; i < 3; i++) {
        await expectLater(
          client.get(url('$i')),
          throwsA(isA<http.ClientException>()),
        );
      }
      expect(tarpit.accepted, 3);
      await _until(() => tarpit.open == 0);
    });
  });

  group('a TLS connection that answers', () {
    late HttpServer server;
    late SecurityContext trusted;
    final connections = <int>{};

    setUp(() async {
      final dir = Directory.systemTemp.createTempSync('famio_tls_stall_');
      addTearDown(() => dir.delete(recursive: true));
      final identity = TlsIdentity.loadOrCreate(
        dir.path,
        names: ['rezepte.example'],
      );
      trusted = SecurityContext(withTrustedRoots: false)
        ..setTrustedCertificatesBytes(utf8.encode(identity.caPem!));
      server = await HttpServer.bindSecure(
        InternetAddress.loopbackIPv4,
        0,
        identity.context,
      );
      connections.clear();
      server.listen((request) async {
        connections.add(request.connectionInfo!.remotePort);
        final body = BytesBuilder(copy: false);
        await request.forEach(body.add);
        final bytes = body.takeBytes();
        // The body back, reversed, then as much again of a pattern.
        request.response
          ..headers.contentType = ContentType.binary
          ..contentLength = 2 * bytes.length
          ..add(bytes.reversed.toList())
          ..add(_pattern(bytes.length));
        await request.response.close();
      });
    });
    tearDown(() => server.close(force: true));

    HttpClient client() => HttpClient()
      ..connectionTimeout = const Duration(seconds: 5)
      ..connectionFactory = (uri, _, _) => connectToAddresses(uri, [
        InternetAddress.loopbackIPv4,
      ], context: trusted);

    test('carries large bodies both ways and is used again', () async {
      final web = IOClient(client());
      addTearDown(web.close);
      final url = Uri.parse('https://rezepte.example:${server.port}/');
      for (final size in [3 << 20, 100000]) {
        final sent = _pattern(size, seed: size);
        final response = await web.post(url, body: sent);
        expect(response.statusCode, 200);
        final got = response.bodyBytes;
        expect(got.length, 2 * size);
        expect(got.sublist(0, size), sent.reversed.toList());
        expect(got.sublist(size), _pattern(size));
      }
      // Kept alive: the second request went over the same connection.
      expect(connections, hasLength(1));
      // Closing the client closes it.
      web.close();
      await _until(() => server.connectionsInfo().total == 0);
    });

    test('reads no faster than the reader takes it', () async {
      final httpClient = client();
      addTearDown(() => httpClient.close(force: true));
      final request = await httpClient.postUrl(
        Uri.parse('https://rezepte.example:${server.port}/'),
      );
      final sent = _pattern(2 << 20, seed: 3);
      request.add(sent);
      final response = await request.close();
      final got = BytesBuilder(copy: false);
      var chunks = 0;
      await for (final chunk in response) {
        got.add(chunk);
        // Pauses the connection now and then.
        if (++chunks % 16 == 0) {
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
      }
      final bytes = got.takeBytes();
      expect(bytes.length, 2 * sent.length);
      expect(bytes.sublist(sent.length), _pattern(sent.length));
    });

    test('stays open when its task is cancelled after it connected', () async {
      final task = await connectToAddresses(
        Uri.parse('https://rezepte.example:${server.port}/'),
        [InternetAddress.loopbackIPv4],
        context: trusted,
      );
      final socket = await task.socket;
      task.cancel();
      expect(socket, isA<SecureSocket>());
      expect((socket as SecureSocket).peerCertificate, isNotNull);
      socket.write(
        'POST / HTTP/1.1\r\nHost: rezepte.example\r\n'
        'Content-Length: 3\r\nConnection: close\r\n\r\nabc',
      );
      await socket.flush();
      final answer = await utf8.decoder
          .bind(socket)
          .join()
          .timeout(const Duration(seconds: 5));
      expect(answer, startsWith('HTTP/1.1 200'));
      expect(answer, endsWith('cba${String.fromCharCodes(_pattern(3))}'));
      socket.destroy();
    });
  });
}

/// [length] bytes of a repeating pattern.
Uint8List _pattern(int length, {int seed = 7}) => Uint8List.fromList([
  for (var i = 0; i < length; i++) (i * 31 + seed) & 0x7f,
]);
