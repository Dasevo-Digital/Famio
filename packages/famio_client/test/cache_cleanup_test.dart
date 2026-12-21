import 'dart:io';

import 'package:famio_client/src/encrypted_db.dart';
import 'package:famio_client/src/platform/storage_io.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

/// Opening the file cache clears away what a stopped app left behind,
/// without reading the files in it (#663).
void main() {
  late Directory dir;
  late String path;
  final key = 'ab' * 32;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('famio_cache');
    path = '${dir.path}/files.db';
  });
  tearDown(() => dir.deleteSync(recursive: true));

  void raw(void Function(Database db) action) {
    final db = openDeviceDatabase(path, hexKey: key);
    action(db);
    db.close();
  }

  void block(Database db, String key, int seq) =>
      db.execute('INSERT INTO blobs (key, seq, data) VALUES (?, ?, ?)', [
        key,
        seq,
        [1, 2, 3],
      ]);

  test('unfinished copies and blocks without an entry go, files stay', () {
    openBlobBackend(path, hexKey: key)
      ..write('a', [1, 2, 3, 4])
      ..write('b', [])
      ..close();
    raw((db) {
      block(db, 'a:pending:x', 0);
      block(db, 'a:pending:x', 1);
      // Even one that got an entry somehow.
      block(db, 'c:pending:y', 0);
      db.execute("INSERT INTO entries VALUES ('c:pending:y', 3, 1)");
      block(db, 'stray', 0);
      block(db, 'stray', 1);
    });
    final blobs = openBlobBackend(path, hexKey: key);
    expect(blobs.read('a'), [1, 2, 3, 4]);
    expect(blobs.read('b'), isEmpty);
    expect(blobs.read('stray'), isNull);
    blobs.close();
    raw((db) {
      expect(
        [
          for (final r in db.select('SELECT DISTINCT key FROM blobs'))
            r.columnAt(0),
        ],
        ['a', 'b'],
      );
    });
  });

  test('a cache from before there were entries keeps its files', () {
    raw((db) {
      db.execute(
        'CREATE TABLE blobs (key TEXT NOT NULL, seq INTEGER NOT NULL,'
        ' data BLOB NOT NULL, PRIMARY KEY (key, seq))',
      );
      block(db, 'old', 0);
      block(db, 'old', 1);
      block(db, 'old:pending:x', 0);
    });
    final blobs = openBlobBackend(path, hexKey: key);
    expect(blobs.keys, ['old']);
    expect(blobs.size, 6);
    expect(blobs.read('old'), [1, 2, 3, 1, 2, 3]);
    blobs.close();
  });

  test('both read only the indexes', () {
    openBlobBackend(path, hexKey: key).close();
    raw((db) {
      for (final sql in [dropUnfinishedBlobs, dropStrayBlobs]) {
        final plan = [
          for (final r in db.select('EXPLAIN QUERY PLAN $sql'))
            '${r['detail']}',
        ];
        final reads = plan.where((p) => p.contains(RegExp('SCAN|SEARCH')));
        expect(reads, isNotEmpty);
        expect(reads, everyElement(contains('COVERING INDEX')), reason: sql);
      }
    });
  });
}
