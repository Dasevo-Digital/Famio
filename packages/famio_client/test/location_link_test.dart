// After signing in again on a phone that shares its location, the app
// claims the service's location token for its new session (#610).
import 'dart:convert';

import 'package:famio_client/famio_client.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

void main() {
  test('the location token goes to the server in the body, with the app '
      'session as the bearer', () async {
    final asked = <http.Request>[];
    final api = FamioApiClient(
      'https://famio.test',
      token: 'app-session',
      httpClient: MockClient((request) async {
        asked.add(request);
        return http.Response(
          '{"ok":true}',
          200,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
    await api.linkLocationToken('location-token');
    final request = asked.single;
    expect(request.method, 'POST');
    expect(request.url.path, '/api/location/device-token/link');
    expect(request.headers['authorization'], 'Bearer app-session');
    expect(jsonDecode(request.body), {'token': 'location-token'});
  });

  test('an unknown token, or an older server, is an error', () async {
    for (final answer in [
      http.Response(
        '{"error":"not_found","message":"Standortfreigabe nicht gefunden"}',
        404,
        headers: {'content-type': 'application/json'},
      ),
      http.Response('Route not found', 404),
    ]) {
      final api = FamioApiClient(
        'https://famio.test',
        token: 'app-session',
        httpClient: MockClient((_) async => answer),
      );
      await expectLater(
        api.linkLocationToken('location-token'),
        throwsA(isA<ApiError>().having((e) => e.status, 'status', 404)),
      );
    }
  });
}
