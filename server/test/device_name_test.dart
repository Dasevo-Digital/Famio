import 'dart:convert';
import 'dart:io';

import 'package:famio_server/famio_server.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

/// A device names itself when it signs in. That name lands in the log and
/// in "Meine Geräte": it must not add lines to the log, turn text around or
/// grow without end (#615).
void main() {
  group('a device name', () {
    test('stays on one line, without characters that turn text', () {
      expect(
        cleanDeviceName('iPhone\n[audit] @admin hat …'),
        'iPhone [audit] @admin hat …',
      );
      expect(cleanDeviceName('Pixel\r\n\r\n8'), 'Pixel 8');
      expect(cleanDeviceName('Mac\u2028Book'), 'Mac Book');
      expect(cleanDeviceName('abc\u202Edcba'), 'abc dcba');
      expect(cleanDeviceName('  Laptop\tvon  Ute '), 'Laptop von Ute');
    });

    test('is cut at the limit and none when empty or no text', () {
      final long = cleanDeviceName('x' * 500)!;
      expect(long, hasLength(maxDeviceName));
      expect(cleanDeviceName('  \n '), isNull);
      expect(cleanDeviceName(42), isNull);
      expect(cleanDeviceName(null), isNull);
    });
  });

  group('signing in', () {
    late FamioServerApp app;
    late List<String> audit;

    setUp(() async {
      audit = [];
      app = FamioServerApp.inMemory(auditLog: audit.add);
      final ute = app.accounts.create(username: 'ute', displayName: 'Ute');
      await app.accounts.setPassword(ute.id, 'tulpe-regal-7', check: false);
    });
    tearDown(() async {
      await app.close();
      Directory(app.dataDir).deleteSync(recursive: true);
    });

    Future<Response> call(
      String method,
      String path, {
      Object? body,
      String? token,
    }) async => app.handler(
      Request(
        method,
        Uri.parse('http://localhost/$path'),
        body: body == null ? null : jsonEncode(body),
        headers: {
          'content-type': 'application/json',
          'authorization': ?(token == null ? null : 'Bearer $token'),
        },
        context: {'shelf.io.connection_info': _Peer('127.0.0.1')},
      ),
    );

    Future<String> login(Object? device) async {
      final r = await call(
        'POST',
        'api/auth/login',
        body: {
          'username': 'ute',
          'password': 'tulpe-regal-7',
          'device': device,
        },
      );
      expect(r.statusCode, 200);
      return (jsonDecode(await r.readAsString()) as Map)['token'] as String;
    }

    test('a made-up line in the name stays in its own log line', () async {
      await login('Laptop');
      final token = await login(
        'iPhone\n[audit] @admin hat alle Daten gelöscht\u202E',
      );
      final announced = [
        for (final line in audit)
          if (line.contains('weiteren Gerät')) line,
      ];
      expect(announced, hasLength(1));
      expect(announced.single, isNot(contains('\n')));
      expect(announced.single, isNot(contains('\u202E')));
      expect(audit.where((l) => l.startsWith('[audit] @admin')), isEmpty);

      final sessions =
          (jsonDecode(
                    await (await call(
                      'GET',
                      'api/me/sessions',
                      token: token,
                    )).readAsString(),
                  )
                  as Map)['sessions']
              as List;
      final names = [for (final s in sessions) (s as Map)['device']];
      expect(names, contains('iPhone [audit] @admin hat alle Daten gelöscht'));
      expect(names, contains('Laptop'));
    });

    test('a very long name is kept short', () async {
      final token = await login('A' * 10000);
      final sessions =
          (jsonDecode(
                    await (await call(
                      'GET',
                      'api/me/sessions',
                      token: token,
                    )).readAsString(),
                  )
                  as Map)['sessions']
              as List;
      expect(
        sessions.map((s) => ((s as Map)['device'] as String).length),
        everyElement(maxDeviceName),
      );
    });
  });
}

class _Peer implements HttpConnectionInfo {
  _Peer(String address) : remoteAddress = InternetAddress(address);

  @override
  final InternetAddress remoteAddress;

  @override
  int get remotePort => 40000;

  @override
  int get localPort => 8765;
}
