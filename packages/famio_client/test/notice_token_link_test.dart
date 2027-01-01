import 'dart:convert';

import 'package:famio_client/famio_client.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

void main() {
  FamioApiClient api(http.Response Function(http.Request request) answer) =>
      FamioApiClient(
        'https://famio.test',
        token: 'session',
        httpClient: MockClient((r) async => answer(r)),
      );

  test('the app claims the notifications of its phone (#718)', () async {
    final asked = <http.Request>[];
    final known = await api((r) {
      asked.add(r);
      return http.Response('{"ok":true}', 200);
    }).linkNoticeToken('notify-token');
    expect(known, isTrue);
    expect(asked.single.url.path, '/api/notifications/device-token/link');
    expect(jsonDecode(asked.single.body), {'token': 'notify-token'});

    expect(
      await api(
        (_) => http.Response('{"error":"unknown_token","message":"?"}', 404),
      ).linkNoticeToken('gone'),
      isFalse,
    );
    // A server that does not know the question.
    expect(
      await api(
        (_) => http.Response('Route not found', 404),
      ).linkNoticeToken('notify-token'),
      isTrue,
    );
    await expectLater(
      api(
        (_) => http.Response('{"error":"x","message":"x"}', 401),
      ).linkNoticeToken('notify-token'),
      throwsA(isA<ApiError>()),
    );
  });
}
