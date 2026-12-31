import 'dart:convert';

import 'package:famio_client/famio_client.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

/// What an older server did not take goes to it once it is updated, without
/// Famio being started anew (#691).
void main() {
  test('records of a new collection follow the server\'s update', () async {
    var instance = 'alt';
    final taken = <String>[];
    final engine = SyncEngine(
      store: LocalStore.open(':memory:'),
      memberId: 'papa',
      api: FamioApiClient(
        'localhost:1',
        httpClient: MockClient((request) async {
          final body = SyncRequest.fromJson(
            (jsonDecode(request.body) as Map).cast(),
          );
          final knows = instance == 'neu';
          for (final r in body.changes) {
            if (knows || r.collection != Collections.busyTimes) {
              taken.add(r.id);
            }
          }
          return http.Response(
            jsonEncode({
              'rev': 1,
              'serverTime': DateTime.now().millisecondsSinceEpoch,
              'scope': instance,
              if (body.scope != instance) 'reset': true,
              if (!knows)
                'unsupported': [
                  for (final r in body.changes)
                    if (r.collection == Collections.busyTimes) r.collection,
                ],
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }),
      ),
    );
    addTearDown(engine.dispose);
    final times = BusyTimes.of(
      id: BusyTimes.recordId('papa', 'abcdef123456'),
      memberId: 'papa',
      from: 0,
      to: 1000,
      blocks: const [(start: 1, end: 2)],
      days: const [],
      updatedAt: engine.now,
    );
    engine
      ..put(Collections.busyTimes, times.id, times.toData())
      ..put(Collections.notes, 'n1', {'title': 'Notiz'});
    await engine.sync();
    expect(taken, ['n1']);
    expect(engine.serverTakes(Collections.busyTimes), isFalse);
    await engine.sync();
    expect(taken, ['n1']);

    instance = 'neu';
    await engine.sync();
    expect(taken, ['n1', times.id]);
    expect(engine.serverTakes(Collections.busyTimes), isTrue);
  });
}
