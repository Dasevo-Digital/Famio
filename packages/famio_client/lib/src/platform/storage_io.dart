import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:famio_shared/famio_shared.dart';
import 'package:sqlite3/sqlite3.dart';

import '../device_storage.dart';
import '../encrypted_db.dart';
import '../snapshot_codec.dart';
import 'storage.dart';
import '../unreadable.dart';

RecordBackend openRecordBackend(
  String path, {
  String? hexKey,
  UnreadableDatabase unreadable = UnreadableDatabase.fail,
}) =>
    recordsIn(openDeviceDatabase(path, hexKey: hexKey, unreadable: unreadable));

BlobBackend openBlobBackend(
  String path, {
  String? hexKey,
  UnreadableDatabase unreadable = UnreadableDatabase.fail,
}) => blobsIn(openDeviceDatabase(path, hexKey: hexKey, unreadable: unreadable));

/// The records or files kept in [db] (tests hand in one without room).
RecordBackend recordsIn(Database db) => _SqliteRecords(db);
BlobBackend blobsIn(Database db) => _SqliteBlobs(db);

/// Writes a plain copy of a file for another app (PDF viewer …); returns
/// its path.
Future<String> writeTempFile(String dir, String name, List<int> data) async {
  Directory(dir).createSync(recursive: true);
  await _keepPrivate(dir);
  final file = File('$dir/$name');
  await file.writeAsBytes(data, flush: true);
  return file.path;
}

/// Writes [data] to a new file in [dir]; it must have exactly
/// [expectedBytes], unless that is null (a length the server did not tell).
Future<String> writeTempStream(
  String dir,
  String name,
  Stream<List<int>> data,
  int? expectedBytes,
) async {
  await Directory(dir).create(recursive: true);
  await _keepPrivate(dir);
  final file = File('$dir/$name');
  await file.create(exclusive: true);
  final output = await file.open(mode: FileMode.writeOnly);
  var complete = false, count = 0;
  try {
    await for (final chunk in data) {
      if (expectedBytes != null && chunk.length > expectedBytes - count) {
        throw const FormatException('File length mismatch');
      }
      await output.writeFrom(chunk);
      count += chunk.length;
    }
    if (expectedBytes != null && count != expectedBytes) {
      throw const FormatException('File length mismatch');
    }
    await output.flush();
    complete = true;
  } finally {
    await output.close();
    if (!complete && await file.exists()) await file.delete();
  }
  await markFromElsewhere(file.path);
  return file.path;
}

/// Writes the plain copy [from] to [to], the place someone chose for it.
Future<void> copyTempFile(String from, String to) async {
  await File(from).openRead().pipe(File(to).openWrite());
  await markFromElsewhere(to);
}

void deleteTempFile(String path) {
  try {
    File(path).deleteSync();
  } on FileSystemException {
    // In use (Windows): the next sweep takes it.
  }
}

/// Marks [path] as Windows marks what a browser downloaded: it then asks
/// before running it, and Office opens it read-only (#721). Other systems
/// have no mark an app writes itself.
Future<void> markFromElsewhere(String path) async {
  if (!Platform.isWindows) return;
  try {
    await File(
      '$path:Zone.Identifier',
    ).writeAsString('[ZoneTransfer]\r\nZoneId=3\r\n', flush: true);
  } on FileSystemException {
    // A drive that keeps no such marks (a USB stick, a network folder).
  }
}

/// Only the browser restores a copy before opening (storage_web.dart).
void restoreCopy(String path, StoreSnapshot snapshot) {}

void clearTempFiles(String dir) {
  final directory = Directory(dir);
  if (directory.existsSync()) directory.deleteSync(recursive: true);
}

/// Removes plain copies older than [age]. One a viewer still has open may
/// stay (Windows refuses); the next round takes it.
void sweepTempFiles(String dir, Duration age) {
  final directory = Directory(dir);
  if (!directory.existsSync()) return;
  final limit = DateTime.now().subtract(age);
  for (final entry in directory.listSync()) {
    try {
      if (entry is File && entry.lastModifiedSync().isBefore(limit)) {
        entry.deleteSync();
      }
    } on FileSystemException {
      // In use.
    }
  }
}

/// Phones keep each app's files apart, and Windows and macOS each user's
/// temp folder. A Linux desktop may have several users: only theirs reads it.
Future<void> _keepPrivate(String dir) async {
  if (Platform.isLinux) await Process.run('chmod', ['700', dir]);
}

/// The records in [db] and whether each still has to be pushed.
Iterable<(SyncRecord, bool)> readRecords(Database db) sync* {
  for (final row in db.select('SELECT * FROM records')) {
    yield (
      SyncRecord(
        collection: row['collection'] as String,
        id: row['id'] as String,
        data: (jsonDecode(row['data'] as String) as Map).cast(),
        deleted: row['deleted'] == 1,
        updatedAt: row['updated_at'] as int,
        updatedBy: row['updated_by'] as String?,
        rev: row['rev'] as int,
      ),
      row['dirty'] == 1,
    );
  }
}

/// Runs [action] on the database; an error comes without the values it was
/// about (see [DeviceStorageException]).
T withoutValues<T>(T Function() action) {
  try {
    return action();
  } on SqliteException catch (e, stack) {
    Error.throwWithStackTrace(
      DeviceStorageException(e.extendedResultCode),
      stack,
    );
  }
}

class _SqliteRecords implements RecordBackend {
  _SqliteRecords(this._db) {
    // Every tick or keystroke is a write of its own. With the rollback
    // journal each one waited for the disk: 2000 took half a second on the
    // UI isolate (#493). A crash never corrupts the file with a log; a
    // power cut may lose the last writes, as on the server.
    _db.execute('PRAGMA journal_mode = WAL');
    _db.execute('PRAGMA synchronous = NORMAL');
    _db.execute('''
      CREATE TABLE IF NOT EXISTS records (
        collection TEXT NOT NULL,
        id TEXT NOT NULL,
        data TEXT NOT NULL,
        deleted INTEGER NOT NULL,
        updated_at INTEGER NOT NULL,
        updated_by TEXT,
        rev INTEGER NOT NULL,
        dirty INTEGER NOT NULL,
        PRIMARY KEY (collection, id)
      );
      CREATE TABLE IF NOT EXISTS meta (key TEXT PRIMARY KEY, value TEXT);
    ''');
  }

  final Database _db;

  void _run(String statement, [List<Object?> values = const []]) =>
      withoutValues(() => _db.execute(statement, values));

  @override
  Iterable<(SyncRecord, bool)> load() => readRecords(_db);

  @override
  void put(SyncRecord record, {required bool dirty}) => _run(
    'INSERT OR REPLACE INTO records (collection, id, data, deleted,'
    ' updated_at, updated_by, rev, dirty) VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
    [
      record.collection,
      record.id,
      jsonEncode(record.data),
      record.deleted ? 1 : 0,
      record.updatedAt,
      record.updatedBy,
      record.rev,
      dirty ? 1 : 0,
    ],
  );

  @override
  void markClean(String collection, String id) => _run(
    'UPDATE records SET dirty = 0 WHERE collection = ? AND id = ?',
    [collection, id],
  );

  @override
  void remove(String collection, String id) => _run(
    'DELETE FROM records WHERE collection = ? AND id = ?',
    [collection, id],
  );

  @override
  void removeCleanDeleted() =>
      _run('DELETE FROM records WHERE deleted = 1 AND dirty = 0');

  @override
  void begin() => _run('BEGIN');

  @override
  void commit() => _run('COMMIT');

  @override
  void rollback() {
    // A full disk may have ended the transaction already.
    if (!_db.autocommit) _run('ROLLBACK');
  }

  @override
  String? getMeta(String key) {
    final rows = withoutValues(
      () => _db.select('SELECT value FROM meta WHERE key = ?', [key]),
    );
    return rows.isEmpty ? null : rows.first.columnAt(0) as String?;
  }

  @override
  void setMeta(String key, String? value) => _run(
    'INSERT OR REPLACE INTO meta (key, value) VALUES (?, ?)',
    [key, value],
  );

  @override
  void compact() => _run('VACUUM');

  @override
  void keepCopy(bool keep) {}

  @override
  void close() => _db.close();
}

/// Clears away copies that were never finished, when the cache opens.
///
/// The keys to delete come from the index of the primary key alone. A plain
/// `DELETE … WHERE key LIKE …` reads (and decrypts) the rows with the
/// blocks in them: a good part of the app's start with a full cache (#663).
const dropUnfinishedBlobs =
    'DELETE FROM blobs WHERE key IN'
    " (SELECT key FROM blobs WHERE key LIKE '%:pending:%')";

/// Clears away blocks without an entry, in the same way.
const dropStrayBlobs =
    'DELETE FROM blobs WHERE key IN'
    ' (SELECT key FROM blobs EXCEPT SELECT key FROM entries)';

class _SqliteBlobs implements BlobBackend {
  _SqliteBlobs(this._db) {
    _db.execute('PRAGMA journal_mode = WAL');
    _db.execute(
      'CREATE TABLE IF NOT EXISTS blobs (key TEXT NOT NULL, seq INTEGER NOT'
      ' NULL, data BLOB NOT NULL, PRIMARY KEY (key, seq))',
    );
    // Size and last use per file, for trimming the least recently used.
    _db.execute(
      'CREATE TABLE IF NOT EXISTS entries (key TEXT PRIMARY KEY, size INTEGER'
      ' NOT NULL, used INTEGER NOT NULL)',
    );
    _db.execute(dropUnfinishedBlobs);
    // Caches from before 1.0.10 have no entries yet: count as never used.
    if (_db.select('SELECT 1 FROM entries LIMIT 1').isEmpty) {
      _db.execute(
        'INSERT INTO entries (key, size, used) SELECT key, SUM(length(data)),'
        ' 0 FROM blobs GROUP BY key',
      );
    }
    _db.execute(dropStrayBlobs);
  }

  final Database _db;

  void _run(String statement, [List<Object?> values = const []]) =>
      withoutValues(() => _db.execute(statement, values));

  ResultSet _rows(String statement, [List<Object?> values = const []]) =>
      withoutValues(() => _db.select(statement, values));

  void _rollback() {
    // A full disk may have ended the transaction already.
    if (!_db.autocommit) _run('ROLLBACK');
  }

  /// Notes that [key] was used. Without room for the note the file is read
  /// all the same.
  void _touch(String key) {
    try {
      _run('UPDATE entries SET used = ? WHERE key = ?', [_tick(), key]);
    } on DeviceStorageException {
      // Only the order in which files make room.
    }
  }

  var _closed = false;
  var _generation = 0;
  final _readers = <String, int>{};

  void _check(int generation) {
    if (_closed || generation != _generation) {
      throw StateError('Cache no longer current');
    }
  }

  /// Check block continuity and length before returning an offline copy.
  /// Broken entries are misses, so a download can repair them.
  int? _entrySize(String key) {
    final row = _rows(
      '''
      SELECT e.size, COUNT(b.seq) AS blocks, MIN(b.seq) AS first,
             MAX(b.seq) AS last, COALESCE(SUM(length(b.data)), 0) AS actual
      FROM entries e LEFT JOIN blobs b ON b.key = e.key
      WHERE e.key = ? GROUP BY e.key
    ''',
      [key],
    ).firstOrNull;
    if (row == null) return null;
    final blocks = row['blocks'] as int;
    if (blocks > 0 &&
        row['first'] == 0 &&
        row['last'] == blocks - 1 &&
        row['actual'] == row['size']) {
      return row['actual'] as int;
    }
    _run('DELETE FROM blobs WHERE key = ?', [key]);
    _run('DELETE FROM entries WHERE key = ?', [key]);
    return null;
  }

  /// Strictly increasing, so files touched in the same millisecond still
  /// have an order.
  var _clock = 0;

  int _tick() {
    final now = DateTime.now().millisecondsSinceEpoch;
    return _clock = now > _clock ? now : _clock + 1;
  }

  static const _chunk = 1024 * 1024;

  @override
  ({int size, Stream<List<int>> stream})? readStream(String key) {
    final generation = _generation;
    _check(generation);
    final size = _entrySize(key);
    if (size == null) return null;
    _touch(key);
    final stream = () async* {
      _readers[key] = (_readers[key] ?? 0) + 1;
      try {
        for (var seq = 0; ; seq++) {
          _check(generation);
          final row = _rows(
            'SELECT data FROM blobs WHERE key = ? AND seq = ?',
            [key, seq],
          ).firstOrNull;
          if (row == null) break;
          yield row['data'] as List<int>;
        }
      } finally {
        final remaining = _readers[key]! - 1;
        if (remaining == 0) {
          _readers.remove(key);
        } else {
          _readers[key] = remaining;
        }
      }
    }();
    return (size: size, stream: stream);
  }

  @override
  Future<void> writeStream(
    String key,
    Stream<List<int>> input, {
    required int expectedBytes,
    TransferCancellation? cancellation,
  }) async {
    final generation = _generation;
    _check(generation);
    void active() {
      _check(generation);
      if (cancellation?.cancelled ?? false) {
        throw StateError('Cache copy cancelled');
      }
    }

    final staging = '$key:pending:${newId()}';
    var count = 0, seq = 0;
    try {
      await for (final chunk in input) {
        active();
        if (chunk.length > expectedBytes - count) {
          throw const FormatException('File length mismatch');
        }
        for (var offset = 0; offset < chunk.length; offset += _chunk) {
          final end = offset + _chunk < chunk.length
              ? offset + _chunk
              : chunk.length;
          _run('INSERT INTO blobs (key, seq, data) VALUES (?, ?, ?)', [
            staging,
            seq++,
            chunk.sublist(offset, end),
          ]);
        }
        count += chunk.length;
      }
      active();
      if (count != expectedBytes) {
        throw const FormatException('File length mismatch');
      }
      if (seq == 0) {
        _run('INSERT INTO blobs (key, seq, data) VALUES (?, 0, ?)', [
          staging,
          Uint8List(0),
        ]);
      }
      _run('BEGIN');
      try {
        _run('DELETE FROM blobs WHERE key = ?', [key]);
        _run('UPDATE blobs SET key = ? WHERE key = ?', [key, staging]);
        _run(
          'INSERT OR REPLACE INTO entries (key, size, used) VALUES (?, ?, ?)',
          [key, count, _tick()],
        );
        _run('COMMIT');
      } catch (_) {
        _rollback();
        rethrow;
      }
    } finally {
      if (!_closed) _run('DELETE FROM blobs WHERE key = ?', [staging]);
    }
  }

  @override
  List<int>? read(String key, {int? maxBytes}) {
    _check(_generation);
    final size = _entrySize(key);
    if (size == null) return null;
    if (maxBytes != null && size > maxBytes) throw TransferTooLarge();
    final rows = _rows('SELECT data FROM blobs WHERE key = ? ORDER BY seq', [
      key,
    ]);
    if (rows.isEmpty) return null;
    _touch(key);
    final out = BytesBuilder(copy: false);
    for (final r in rows) {
      out.add(r.columnAt(0) as List<int>);
    }
    return out.takeBytes();
  }

  @override
  void write(String key, List<int> data) {
    _check(_generation);
    _run('BEGIN');
    try {
      _run('DELETE FROM blobs WHERE key = ?', [key]);
      for (var o = 0, seq = 0; o < data.length || seq == 0; o += _chunk) {
        final end = o + _chunk < data.length ? o + _chunk : data.length;
        _run('INSERT INTO blobs (key, seq, data) VALUES (?, ?, ?)', [
          key,
          seq++,
          data.sublist(o, end),
        ]);
      }
      _run(
        'INSERT OR REPLACE INTO entries (key, size, used) VALUES (?, ?, ?)',
        [key, data.length, _tick()],
      );
      _run('COMMIT');
    } catch (_) {
      _rollback();
      rethrow;
    }
  }

  @override
  int get size =>
      _rows('SELECT COALESCE(SUM(size), 0) FROM entries').first.columnAt(0)
          as int;

  @override
  void trim(int maxBytes) {
    var total = size;
    if (total <= maxBytes) return;
    final oldest = _rows('SELECT key, size FROM entries ORDER BY used');
    _run('BEGIN');
    try {
      for (final r in oldest) {
        if (total <= maxBytes) break;
        final key = r.columnAt(0) as String;
        if (_readers.containsKey(key)) continue;
        _run('DELETE FROM blobs WHERE key = ?', [key]);
        _run('DELETE FROM entries WHERE key = ?', [key]);
        total -= r.columnAt(1) as int;
      }
      _run('COMMIT');
    } catch (_) {
      _rollback();
      rethrow;
    }
  }

  @override
  Iterable<String> get keys => [
    for (final r in _rows('SELECT key FROM entries ORDER BY key'))
      r.columnAt(0) as String,
  ];

  @override
  void remove(String key) {
    _check(_generation);
    _run('BEGIN');
    try {
      _run('DELETE FROM blobs WHERE key = ?', [key]);
      _run('DELETE FROM entries WHERE key = ?', [key]);
      _run('COMMIT');
    } catch (_) {
      _rollback();
      rethrow;
    }
  }

  @override
  void clear() {
    _generation++;
    _run('DELETE FROM blobs');
    _run('DELETE FROM entries');
    // Gives the space back to the device.
    _run('VACUUM');
  }

  @override
  void close() {
    if (_closed) return;
    _closed = true;
    _generation++;
    _db.close();
  }
}
