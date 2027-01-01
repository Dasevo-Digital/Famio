// A backup written from the databases themselves on another isolate (#711):
// the same as one written from the open store, one state of it while the
// app goes on writing, and nothing left when it is cancelled or fails.
import 'dart:io';
import 'dart:typed_data';

import 'package:famio_client/famio_client.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

const _key = '000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f';
const _password = "ein 'gutes' Passwort";

void main() {
  late Directory dir;
  late LocalStore store;
  late FileCache files;
  String at(String name) => '${dir.path}/$name';

  FileCache cache(String name, {String? key}) => FileCache.open(
    at(name),
    FamioApiClient.local(),
    hexKey: key,
    tempDir: at('open'),
    local: true,
  );

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('famio_from_db_');
    store = LocalStore.open(at('famio.db'), hexKey: _key);
    files = cache('files.db', key: _key);
    store
      ..setMeta('members', '[{"id":"a"}]')
      ..setMeta('lastRev', '7');
    for (var i = 0; i < 300; i++) {
      store.put(
        SyncRecord(
          collection: 'notes',
          id: 'n$i',
          data: {
            'title': 'Notiz $i',
            'nested': {
              'list': [i],
            },
          },
          updatedAt: i,
          updatedBy: 'a',
        ),
        dirty: i.isEven,
      );
    }
    store.put(
      SyncRecord(
        collection: 'notes',
        id: 'weg',
        data: const {},
        deleted: true,
        updatedAt: 1,
      ),
      dirty: true,
    );
    await files.store('leer', const Stream.empty(), 0);
    final big = Uint8List(2 * 1024 * 1024 + 5)..fillRange(0, 99, 42);
    await files.store('gross', Stream.value(big), big.length);
  });
  tearDown(() {
    store.close();
    files.close();
    dir.deleteSync(recursive: true);
  });

  Future<void> write(
    String name, {
    String key = _key,
    TransferCancellation? cancellation,
  }) => LocalBackup.writeFromDatabases(
    path: at(name),
    password: _password,
    records: at('famio.db'),
    files: at('files.db'),
    hexKey: key,
    settings: const {'country': 'AT'},
    cancellation: cancellation,
  );

  /// All that is in the backup [name], once restored.
  Future<Map<String, Object?>> contents(String name) async {
    final into = LocalStore.open(at('$name.famio.db'));
    final cached = cache('$name.files.db');
    try {
      final settings = await LocalBackup.restore(
        path: at(name),
        password: _password,
        store: into,
        files: cached,
      );
      return {
        'settings': settings,
        'members': into.getMeta('members'),
        'rev': into.getMeta('lastRev'),
        for (final (collection, id) in into.keys)
          '$collection/$id': into.get(collection, id)!.record.toJson(),
        for (final id in cached.keys)
          'file $id': (
            cached.stored(id)!.size,
            Object.hashAll([
              await for (final chunk in cached.stored(id)!.stream) ...chunk,
            ]),
          ),
      };
    } finally {
      into.close();
      cached.close();
    }
  }

  test('holds the same as one from the open store', () async {
    await write('a');
    await LocalBackup.write(
      path: at('b'),
      password: _password,
      store: store,
      files: files,
      settings: const {'country': 'AT'},
    );
    final fromDatabases = await contents('a');
    expect(fromDatabases, await contents('b'));
    expect(fromDatabases, hasLength(3 + 301 + 2));
    expect(fromDatabases['settings'], {'country': 'AT'});
    expect(fromDatabases['rev'], isNull);
    expect(
      () => LocalBackup.check(at('a'), 'falsch geraten'),
      throwsA(anything),
    );
  });

  test('the app writes on meanwhile', () async {
    final writing = write('a');
    var n = 0;
    var done = false;
    final watched = writing.whenComplete(() => done = true);
    while (!done) {
      // Never "database is locked", and the event loop goes on turning.
      store.put(
        SyncRecord(
          collection: 'later',
          id: 'l${n++}',
          data: const {'title': 'x'},
          updatedAt: n,
        ),
        dirty: true,
      );
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
    await watched;
    expect(n, greaterThan(1));
    expect(await contents('a'), containsPair('notes/n299', isNotNull));
  });

  test('cancelled or failed, nothing is left', () async {
    List<String> left() => [
      for (final f in dir.listSync())
        if (f.uri.pathSegments.last.startsWith('a')) f.path,
    ];
    Matcher reason(String reason) => throwsA(
      isA<LocalBackupError>().having((e) => e.reason, 'reason', reason),
    );
    final before = TransferCancellation()..cancel();
    await expectLater(write('a', cancellation: before), reason('cancelled'));
    expect(left(), isEmpty);
    final during = TransferCancellation();
    final writing = write('a', cancellation: during);
    during.cancel();
    await expectLater(writing, reason('cancelled'));
    expect(left(), isEmpty);
    await expectLater(
      write('a', key: _key.replaceAll('0', 'f')),
      throwsA(isA<DeviceStorageException>()),
    );
    expect(left(), isEmpty);
    // An older one of that name stays then.
    await write('a');
    final whole = File(at('a')).lengthSync();
    final again = TransferCancellation();
    final second = write('a', cancellation: again);
    again.cancel();
    await expectLater(second, reason('cancelled'));
    expect(File(at('a')).lengthSync(), whole);
  });

  test('a file that is not whole counts as missing', () async {
    files.close();
    final db = sqlite3.open(at('files.db'))
      ..execute("PRAGMA hexkey = '$_key'")
      ..execute("DELETE FROM blobs WHERE key = 'gross' AND seq = 1");
    db.close();
    files = cache('files.db', key: _key);
    await write('a');
    final found = await contents('a');
    expect(found.keys.where((k) => k.startsWith('file ')), ['file leer']);
  });
}
