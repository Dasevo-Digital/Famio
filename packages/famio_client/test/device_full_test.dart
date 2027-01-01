@TestOn('vm')
library;

import 'dart:convert';

import 'package:famio_client/famio_client.dart';
import 'package:famio_client/src/platform/storage_io.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

/// A device with no room left: what was entered stays where it is, a message
/// can say so, and no error carries the contents (#733).
void main() {
  const secret = 'Methylphenidat';
  late Database db;

  /// No page more than there are now: every larger write fails.
  void fill() {
    final pages = db.select('PRAGMA page_count').first.columnAt(0) as int;
    db.execute('PRAGMA max_page_count = $pages');
  }

  void makeRoom() => db.execute('PRAGMA max_page_count = 1000000');

  Map<String, Object?> note(String text) => {
    'title': text,
    'text': '$secret ${'x' * 20000}',
  };

  SyncEngine engine(LocalStore store, {http.Client? client}) => SyncEngine(
    store: store,
    api: FamioApiClient('https://famio.test', token: 't', httpClient: client),
    memberId: 'm1',
  );

  setUp(() => db = sqlite3.openInMemory());

  test('an entry that does not fit is told, and is nowhere', () async {
    final store = LocalStore.fromBackend(recordsIn(db));
    final e = engine(store);
    e.put(Collections.notes, 'n1', note('vorher'));
    fill();
    final told = <DeviceStorageException>[];
    e.storageFailures.listen(told.add);

    Object? error;
    try {
      e.put(Collections.notes, 'n2', note('neu'));
    } catch (caught) {
      error = caught;
    }
    expect(error, isA<DeviceStorageException>());
    expect((error! as DeviceStorageException).full, isTrue);
    expect('$error', isNot(contains(secret)));
    expect('$error', isNot(contains('INSERT')));
    await pumpEventQueue();
    expect(told, hasLength(1));
    expect(store.get(Collections.notes, 'n2'), isNull);
    expect(store.dirty.map((r) => r.record.id), ['n1']);

    // What nobody asked to be saved is not told.
    expect(
      () => e.put(Collections.notes, 'n3', note('leise'), quiet: true),
      throwsA(isA<DeviceStorageException>()),
    );
    await pumpEventQueue();
    expect(told, hasLength(1));

    makeRoom();
    e.put(Collections.notes, 'n2', note('neu'));
    expect(store.get(Collections.notes, 'n2')!.record.data['title'], 'neu');
    await e.dispose();
    store.close();
  });

  test('a transaction without room leaves everything as it was', () {
    final store = LocalStore.fromBackend(recordsIn(db));
    SyncRecord record(String id) => SyncRecord(
      collection: Collections.notes,
      id: id,
      data: note(id),
      updatedAt: 1,
    );
    store.put(record('a'), dirty: false);
    fill();
    Object? error;
    try {
      store.transaction(() {
        for (var i = 0; i < 20; i++) {
          store.put(record('b$i'), dirty: false);
        }
      });
    } catch (caught) {
      error = caught;
    }
    // The reason itself, not that the transaction had ended already.
    expect(error, isA<DeviceStorageException>());
    expect((error! as DeviceStorageException).full, isTrue);
    expect(store.keys, [(Collections.notes, 'a')]);
    makeRoom();
    store.transaction(() => store.put(record('c'), dirty: false));
    expect(store.keys, hasLength(2));
    store.close();
  });

  test('a sync that does not fit says why', () async {
    final store = LocalStore.fromBackend(recordsIn(db));
    final e = engine(
      store,
      client: MockClient((r) async {
        if (!r.url.path.endsWith('/sync')) return http.Response('[]', 200);
        return http.Response(
          jsonEncode(
            SyncResponse(
              rev: 20,
              hasMore: false,
              serverTime: DateTime.now().millisecondsSinceEpoch,
              changes: [
                for (var i = 1; i <= 20; i++)
                  SyncRecord(
                    collection: Collections.notes,
                    id: 'n$i',
                    data: note('$i'),
                    updatedAt: i,
                    rev: i,
                  ),
              ],
            ).toJson(),
          ),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }),
    );
    fill();
    await e.sync();
    expect(e.lastError?.message, ClientTexts.deviceFull);
    expect(e.status.state, SyncState.offline);
    expect(store.keys, isEmpty);
    makeRoom();
    await e.sync();
    expect(e.lastError, isNull);
    expect(store.keys, hasLength(20));
    await e.dispose();
    store.close();
  });

  group('files', () {
    const ref = FileRef(
      id: 'f1',
      name: 'foto.jpg',
      mime: 'image/jpeg',
      size: 50000,
    );
    FileCache cache({bool local = false}) => FileCache.fromBackend(
      blobsIn(db),
      local
          ? FamioApiClient.local()
          : FamioApiClient(
              'https://famio.test',
              token: 't',
              httpClient: MockClient(
                (_) async => http.Response.bytes(List.filled(50000, 7), 200),
              ),
            ),
      tempDir: '',
      local: local,
    );

    test('are shown although no copy fits', () async {
      final files = cache();
      fill();
      expect(await files.bytes(ref), hasLength(50000));
      makeRoom();
      expect(await files.bytes(ref), hasLength(50000));
      // Kept now, and readable when the device is full again.
      fill();
      expect(files.size, 50000);
      expect(await files.bytes(ref), hasLength(50000));
      files.close();
    });

    test('without a server they are not half kept', () async {
      final files = cache(local: true);
      fill();
      await expectLater(
        files.uploadBytes(
          bytes: List.filled(50000, 7),
          name: 'a.pdf',
          mime: 'application/pdf',
        ),
        throwsA(
          isA<ApiError>().having(
            (e) => e.message,
            'message',
            ClientTexts.deviceFull,
          ),
        ),
      );
      expect(files.keys, isEmpty);
      files.close();
    });
  });
}
