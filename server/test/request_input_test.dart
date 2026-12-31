import 'dart:convert';
import 'dart:io';

import 'package:famio_server/famio_server.dart';
import 'package:famio_shared/famio_shared.dart';
import 'package:http/http.dart' as http;
import 'package:shelf/shelf_io.dart' as io;
import 'package:test/test.dart';

/// What a request may contain (#479) and how many attempts it may make at
/// the same time (#478), over real connections.
void main() {
  late FamioServerApp app;
  late HttpServer server;
  late Uri base;
  late String mama;
  late String mia;

  Future<http.Response> send(
    String path,
    Object body, {
    String? token,
    String method = 'POST',
  }) async {
    final request = http.Request(method, base.resolve(path))
      ..headers['content-type'] = 'application/json'
      ..body = body is String ? body : jsonEncode(body);
    if (token != null) request.headers['authorization'] = 'Bearer $token';
    return http.Response.fromStream(await request.send());
  }

  Map<int, int> tally(List<http.Response> all) => {
    for (final code in {for (final r in all) r.statusCode})
      code: all.where((r) => r.statusCode == code).length,
  };

  setUp(() async {
    app = FamioServerApp.inMemory();
    server = await io.serve(app.handler, InternetAddress.loopbackIPv4, 0);
    base = Uri.parse('http://localhost:${server.port}/');
    final setup = await send('api/auth/setup', {
      'username': 'mama',
      'password': 'tulpe-regal-7',
      'setupCode': app.setupCode,
    });
    mama = (jsonDecode(setup.body) as Map)['token'] as String;
    await send('api/members', {
      'username': 'mia',
      'displayName': 'Mia',
      'password': 'mia-geheim',
    }, token: mama);
    final login = await send('api/auth/login', {
      'username': 'mia',
      'password': 'mia-geheim',
    });
    mia = (jsonDecode(login.body) as Map)['token'] as String;
  });
  tearDown(() async {
    await server.close(force: true);
    await app.close();
  });

  test('logins at the same time: five guesses, no more', () async {
    final all = await Future.wait([
      for (var i = 0; i < 30; i++)
        send('api/auth/login', {'username': 'mama', 'password': 'falsch-$i'}),
    ]);
    expect(tally(all), {401: 5, 429: 25});
  });

  test("the parents' code is not found by trying many at once", () async {
    await app.locations.setCode('4711');
    final all = await Future.wait([
      for (var i = 4690; i < 4720; i++)
        send('api/location/code', {'code': '$i'}, token: mia),
    ]);
    expect(tally(all), {403: 5, 429: 25});
  });

  test('confirming with the password: the same limit', () async {
    final all = await Future.wait([
      for (var i = 0; i < 30; i++)
        send(
          'api/me/password',
          {'currentPassword': 'falsch-$i', 'newPassword': 'regal-tulpe-8'},
          token: mia,
          method: 'PUT',
        ),
    ]);
    expect(tally(all), {403: 5, 429: 25});
  });

  test('a number beyond what a double holds is refused', () async {
    for (final (path, body) in [
      (
        'api/sync',
        '{"since":0,"changes":[{"collection":"notes","id":"n1","updatedAt":5,'
            '"data":{"title":"a","text":"b","x":[{"y":-1e999}]}}]}',
      ),
      ('api/location/report', '{"fixes":[{"lat":1e400,"lon":9,"at":1}]}'),
    ]) {
      final r = await send(path, body, token: mia);
      expect(r.statusCode, 400, reason: '$path ${r.body}');
      expect((jsonDecode(r.body) as Map)['error'], isNotNull);
    }
    expect(app.records.get(Collections.notes, 'n1'), isNull);
    // As deep as a body can be: refused or read, not a crash.
    final deep = await send(
      'api/auth/login',
      '{"x":${'[' * 200000}${']' * 200000}}',
    );
    expect(deep.statusCode, lessThan(500));
  });

  test('a display name stays on one line', () async {
    final r = await send(
      'api/me',
      {'displayName': 'Mia\n[audit] Mama\u202E'},
      token: mia,
      method: 'PATCH',
    );
    expect(r.statusCode, 200, reason: r.body);
    expect(
      app.accounts
          .members()
          .singleWhere((m) => m.username == 'mia')
          .displayName,
      'Mia [audit] Mama',
    );
  });
}
