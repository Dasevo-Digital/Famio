import 'dart:convert';
import 'dart:io';

import 'package:famio_client/famio_client.dart';
import 'package:famio_server/famio_server.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

/// Large entries and the sync (#426): one too large, or many large ones
/// in one request, refused everything, and nothing arrived any more.
void main() {
  late FamioServerApp app;
  late FamilyMember mama;
  late SyncEngine engine;
  final requests = <({int bytes, SyncRequest request})>[];

  setUp(() {
    requests.clear();
    app = FamioServerApp.inMemory();
    mama = app.accounts.create(username: 'mama', displayName: 'Mama');
    final token = app.accounts.createSession(mama.id);
    final api = FamioApiClient(
      'http://localhost',
      httpClient: MockClient((request) async {
        requests.add((
          bytes: request.bodyBytes.length,
          request: SyncRequest.fromJson(
            (jsonDecode(request.body) as Map).cast(),
          ),
        ));
        final result = await app.handler(
          Request(
            request.method,
            request.url,
            headers: {
              'authorization': 'Bearer $token',
              'content-type': 'application/json',
            },
            body: request.bodyBytes,
          ),
        );
        return http.Response(
          await result.readAsString(),
          result.statusCode,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }),
    );
    engine = SyncEngine(
      store: LocalStore.open(':memory:'),
      api: api,
      memberId: mama.id,
    );
  });

  tearDown(() async {
    await engine.dispose();
    await app.close();
    Directory(app.dataDir).deleteSync(recursive: true);
  });

  /// [bytes] of text in one note.
  String text(int bytes) => 'x' * bytes;

  test('many large entries go in several requests', () async {
    // 80 notes of 220 KB: 17 MB, more than the server takes at once.
    for (var i = 0; i < 80; i++) {
      engine.put(Collections.notes, 'n$i', {
        'title': 'Notiz $i',
        'text': text(220 * 1024),
      });
    }
    await engine.sync();
    expect(engine.status.state, SyncState.idle);
    expect(engine.store.dirty, isEmpty);
    expect(app.records.all(Collections.notes), hasLength(80));
    expect(requests.length, greaterThan(1));
    for (final r in requests) {
      expect(r.bytes, lessThan(FamioApi.maxLargeJsonBytes ~/ 2));
    }
  });

  test('a too large entry waits, the others arrive', () async {
    engine.put(Collections.notes, 'small', {'title': 'Klein', 'text': ''});
    engine.put(Collections.notes, 'big', {
      'title': 'Groß',
      'text': text(SyncRecord.maxDataBytes),
    });
    engine.put(Collections.tasks, 'task', {'title': 'Aufgabe'});
    await engine.sync();
    expect(app.records.get(Collections.notes, 'small'), isNotNull);
    expect(app.records.get(Collections.tasks, 'task'), isNotNull);
    expect(app.records.get(Collections.notes, 'big'), isNull);
    // Not even sent: an older server would refuse the whole request.
    expect(
      requests.expand((r) => r.request.changes).map((c) => c.id),
      isNot(contains('big')),
    );
    expect(engine.status.state, SyncState.attention);
    expect(engine.blockedChanges.single.id, 'big');
    expect(engine.blockedReason(engine.blockedChanges.single), 'too_large');

    // Shortened, it goes.
    engine.put(Collections.notes, 'big', {'title': 'Groß', 'text': 'kurz'});
    await engine.sync();
    expect(app.records.get(Collections.notes, 'big')!.data['text'], 'kurz');
    expect(engine.blockedChanges, isEmpty);
    expect(engine.status.state, SyncState.idle);
  });

  test('deleting a too large entry deletes it', () async {
    engine.put(Collections.notes, 'big', {
      'title': 'Groß',
      'text': text(SyncRecord.maxDataBytes),
    });
    engine.put(Collections.notes, 'other', {'title': 'Andere', 'text': ''});
    await engine.sync();
    engine.delete(Collections.notes, 'big');
    await engine.sync();
    expect(engine.status.state, SyncState.idle);
    expect(engine.store.dirty, isEmpty);
    expect(app.records.get(Collections.notes, 'other'), isNotNull);
    // Without a copy for the bin, which the server could not keep.
    final deletion = requests.last.request.changes.single;
    expect(deletion.deleted, isTrue);
    expect(deletion.data.containsKey('deletionSnapshot'), isFalse);
  });

  test('a deletion an older version kept with a copy the server cannot '
      'take goes without it', () async {
    for (final (id, copy) in [
      ('large', {'title': 'Groß', 'text': text(SyncRecord.maxDataBytes)}),
      ('invalid', {'title': 42}),
      ('fine', {'title': 'Passt', 'text': ''}),
    ]) {
      engine.store.put(
        SyncRecord(
          collection: Collections.notes,
          id: id,
          data: {'deletionSnapshot': copy},
          deleted: true,
          updatedAt: 1,
        ),
        dirty: true,
      );
    }
    final sent = {for (final r in engine.pushOrder) r.id: r.data};
    expect(sent['large'], isEmpty);
    expect(sent['invalid'], isEmpty);
    expect(sent['fine'], contains('deletionSnapshot'));
    await engine.sync();
    expect(engine.store.dirty, isEmpty);
    expect(app.records.get(Collections.notes, 'large')!.deleted, isTrue);
  });
}
