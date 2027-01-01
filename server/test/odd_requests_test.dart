import 'dart:convert';
import 'dart:io';

import 'package:famio_server/famio_server.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

/// Nonsense is refused like other nonsense, not reported as an error of
/// this server (#732).
void main() {
  late FamioServerApp app;
  late String token;

  setUp(() {
    app = FamioServerApp.inMemory(
      httpClient: MockClient(
        (_) async => throw http.ClientException('No route to host'),
      ),
    );
    token = app.accounts.createSession(
      app.accounts
          .create(username: 'mama', displayName: 'Mama', isAdmin: true)
          .id,
    );
  });
  tearDown(() async {
    await app.close();
    Directory(app.dataDir).deleteSync(recursive: true);
  });

  Future<(int, String)> post(
    String path,
    String body, {
    String type = 'application/json',
  }) async {
    final r = await app.handler(
      Request(
        'POST',
        Uri.parse('http://localhost$path'),
        headers: {
          'authorization': 'Bearer $token',
          'content-type': type,
          'origin': 'http://localhost',
        },
        body: body,
      ),
    );
    return (r.statusCode, await r.readAsString());
  }

  test('a broken form when confirming a sign-in', () async {
    final (status, _) = await post(
      '/api/auth/sso/confirm',
      'state=x&code=%zz',
      type: 'application/x-www-form-urlencoded',
    );
    expect(status, 400);
  });

  test('a PhotoVault nobody reaches', () async {
    final (status, body) = await post(
      '/api/admin/photovault/connect',
      jsonEncode({
        'url': 'https://fotos.example',
        'name': 'mama',
        'password': 'x',
      }),
    );
    expect(status, 400);
    expect(body, contains('No route to host'));
  });

  test('sharing again for somebody who is not there', () async {
    final (status, _) = await post(
      '/api/location/resume',
      '{"memberId":"niemand"}',
    );
    expect(status, 404);
    expect((await post('/api/location/resume', '{}')).$1, 200);
  });
}
