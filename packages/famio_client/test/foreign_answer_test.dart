import 'dart:convert';

import 'package:famio_client/famio_client.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

/// An answer that is none of Famio's left the sync "running" for good
/// (#380).
void main() {
  test('something else under the address: offline, with a reason, and the '
      'next sync goes on', () async {
    Object answer = {'status': 'ok'};
    final engine = SyncEngine(
      store: LocalStore.open(':memory:'),
      api: FamioApiClient(
        'http://localhost:1',
        httpClient: MockClient(
          (_) async => http.Response(
            jsonEncode(answer),
            200,
            headers: {'content-type': 'application/json'},
          ),
        ),
      ),
      memberId: 'm1',
    );
    final seen = <SyncState>[];
    engine.statusChanges.listen((s) => seen.add(s.state));
    await engine.sync();
    expect(engine.status.state, SyncState.offline);
    expect(engine.status.message, ClientTexts.syncFailed);
    expect(engine.lastError?.isUnauthorized, isFalse);

    answer = SyncResponse(rev: 1, changes: const [], serverTime: 1).toJson();
    await engine.sync();
    expect(engine.status.state, SyncState.idle);
    expect(engine.lastError, isNull);
    await engine.dispose();
    expect(seen.last, SyncState.idle);
  });

  test('signed out while the answer is on its way: silent', () async {
    late SyncEngine engine;
    engine = SyncEngine(
      store: LocalStore.open(':memory:'),
      api: FamioApiClient(
        'http://localhost:1',
        httpClient: MockClient((_) async {
          await engine.dispose();
          return http.Response(
            '{"status":"ok"}',
            200,
            headers: {'content-type': 'application/json'},
          );
        }),
      ),
      memberId: 'm1',
    );
    await engine.sync();
  });
}
