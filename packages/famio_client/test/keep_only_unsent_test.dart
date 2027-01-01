import 'dart:convert';

import 'package:famio_client/famio_client.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

/// A session that ended elsewhere keeps only what was not sent yet (#560).
void main() {
  test('keeps unsent changes, drops the rest and what the device knew', () {
    final store = LocalStore.open(':memory:')
      ..setMeta('members', '[]')
      ..setMeta('careAccesses', '[]')
      ..setMeta('lastRev', '42')
      ..setMeta('syncScope', 'adult')
      ..setMeta('familyTimeZone', 'Europe/Berlin')
      // A carer's last page (#316).
      ..setMeta(SyncEngine.careSheetKey, '{"sheet":{"children":[]}}');
    SyncRecord record(String collection, String id, {bool deleted = false}) =>
        SyncRecord(
          collection: collection,
          id: id,
          data: deleted ? const {} : {'title': id},
          deleted: deleted,
          updatedAt: 1,
          rev: 1,
        );
    store
      ..put(record(Collections.medications, 'med'), dirty: false)
      ..put(record(Collections.notes, 'note'), dirty: false)
      ..put(record(Collections.tasks, 'new'), dirty: true)
      ..put(record(Collections.notes, 'gone', deleted: true), dirty: true);
    final engine = SyncEngine(
      store: store,
      api: FamioApiClient('localhost:1'),
      memberId: 'm1',
    );
    engine.keepOnlyUnsent();
    expect(store.keys.toSet(), {
      (Collections.tasks, 'new'),
      (Collections.notes, 'gone'),
    });
    expect(store.dirty, hasLength(2));
    expect(store.getMeta('members'), isNull);
    expect(store.getMeta('careAccesses'), isNull);
    expect(store.getMeta('lastRev'), isNull);
    expect(store.getMeta('syncScope'), isNull);
    expect(store.getMeta(SyncEngine.careSheetKey), isNull);
    // What is no one's data stays.
    expect(store.getMeta('familyTimeZone'), 'Europe/Berlin');
    expect(engine.lastRev, 0);
    store.close();
  });

  test('what the device makes itself is no change to keep or to tell about '
      '(#691)', () async {
    final store = LocalStore.open(':memory:');
    final engine = SyncEngine(
      store: store,
      api: FamioApiClient(
        'localhost:1',
        httpClient: MockClient((request) async {
          final sent = SyncRequest.fromJson(
            (jsonDecode(request.body) as Map).cast(),
          ).changes;
          return http.Response(
            jsonEncode({
              'rev': 1,
              'serverTime': DateTime.now().millisecondsSinceEpoch,
              'refused': [
                for (final r in sent)
                  SyncWriteIssue(
                    collection: r.collection,
                    id: r.id,
                    updatedAt: r.updatedAt,
                    code: 'not_allowed',
                  ).toJson(),
              ],
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }),
      ),
      memberId: 'm1',
    );
    final times = BusyTimes.of(
      id: BusyTimes.recordId('m1', '0123456789'),
      memberId: 'm1',
      from: 0,
      to: 1000,
      blocks: [(start: 1, end: 2)],
      days: const [],
      updatedAt: 1,
    );
    engine
      ..put(Collections.busyTimes, times.id, times.toData())
      ..put(Collections.notes, 'note', const {'title': 'Milch'});
    expect(store.dirty, hasLength(2));
    expect(engine.unsentChanges, 1);
    // A member who became a guest meanwhile: only the note is worth a word.
    await engine.sync();
    expect(engine.takeRefusedChanges().map((i) => i.collection), [
      Collections.notes,
    ]);

    engine.put(Collections.busyTimes, times.id, times.toData());
    await engine.stop();
    engine.keepOnlyUnsent();
    expect(store.keys, isEmpty);
    await engine.dispose();
    store.close();
  });
}
