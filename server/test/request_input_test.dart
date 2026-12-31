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

  test(
    "the parents' code: many at once get no more than five answers",
    () async {
      // None of them is the right one: which five come first is chance.
      await app.locations.setCode('4711');
      final all = await Future.wait([
        for (var i = 4720; i < 4750; i++)
          send('api/location/code', {'code': '$i'}, token: mia),
      ]);
      expect(tally(all), {403: 5, 429: 25});
      // Nor is the right one told from the others now.
      final right = await send('api/location/code', {
        'code': '4711',
      }, token: mia);
      expect(right.statusCode, 429);
    },
  );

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
    String change(String id, String data) =>
        '{"collection":"notes","id":"$id","updatedAt":5,"data":$data}';
    final broken = change('n1', '{"title":"a","text":"b","x":[{"y":-1e999}]}');
    final fine = change('n2', '{"title":"a","text":"b"}');
    Future<(int, Map)> sync(String more) async {
      final r = await send(
        'api/sync',
        '{"since":0,"changes":[$broken,$fine]$more}',
        token: mia,
      );
      return (r.statusCode, jsonDecode(r.body) as Map);
    }

    final (old, error) = await sync('');
    expect((old, error['error']), (400, 'invalid_record'));
    // Newer apps: only the entry itself, the rest goes on.
    final (now, answer) = await sync(',"deferInvalidFiles":true');
    expect(now, 200);
    expect((answer['blocked'] as List).single['id'], 'n1');
    expect(app.records.get(Collections.notes, 'n1'), isNull);
    expect(app.records.get(Collections.notes, 'n2'), isNotNull);

    // Where nobody looks at numbers.
    final other = await send(
      'api/me',
      '{"displayName":"Mia","x":1e400}',
      token: mia,
      method: 'PATCH',
    );
    expect(other.statusCode, 400);
    // An emergency is raised all the same.
    final sos = await send(
      'api/sos',
      '{"latitude":1e400,"longitude":9.98}',
      token: mia,
    );
    expect(sos.statusCode, 201, reason: sos.body);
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
    // Nothing left to show is no name.
    for (final name in ['\u200B', '\u2060 \u200E', ' ']) {
      final empty = await send(
        'api/me',
        {'displayName': name},
        token: mia,
        method: 'PATCH',
      );
      expect(empty.statusCode, 400, reason: empty.body);
    }
  });
}
