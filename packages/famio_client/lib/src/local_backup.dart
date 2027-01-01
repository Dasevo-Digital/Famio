import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:famio_shared/famio_shared.dart';
import 'package:sqlite3/sqlite3.dart';

import 'device_storage.dart';
import 'file_cache.dart';
import 'local_store.dart';
import 'platform/storage_io.dart';

/// The backup of Famio without a server (#635): everything of this device
/// in one file, encrypted with a password the family chooses.
///
/// Without a server the device holds the only copy, and its database does
/// not go into the phone's own backup (its key stays on the phone, #490).
/// This file is how the data gets onto a new phone.
///
/// It is a SQLite database encrypted by SQLite3MultipleCiphers like the
/// device's own (ChaCha20-Poly1305), its key derived from the password
/// with PBKDF2-SHA256 ([kdfRounds]): no part of it is readable without it.
abstract final class LocalBackup {
  /// File extension, without the dot.
  static const extension = 'famiobackup';

  /// Version of the format; a newer one is refused (see [check]).
  static const format = 1;

  /// PBKDF2 rounds for the key: slow for guessing, about a second here.
  static const kdfRounds = 256000;

  /// A password shorter than this is not accepted.
  static const minPasswordLength = 8;

  /// Writes the backup of [store] and [files] to [path] (replacing it);
  /// [settings] are the app's own (the profile of this device, the
  /// country), given back by [check].
  static Future<void> write({
    required String path,
    required String password,
    required LocalStore store,
    required FileCache files,
    required Map<String, String> settings,
  }) async {
    _checkPassword(password);
    await _replace(path, password, _OpenContents(store, files), settings);
  }

  /// Like [write], from the databases of this device at [records] and
  /// [files] (both encrypted with [hexKey]) on another isolate: deriving the
  /// key and copying everything never holds up the screen (#711). They are
  /// read through connections of their own, which their write-ahead logs
  /// allow while the app goes on writing; nobody may move or delete them
  /// before this is done ([cancellation] ends it soon).
  static Future<void> writeFromDatabases({
    required String path,
    required String password,
    required String records,
    required String files,
    required String hexKey,
    required Map<String, String> settings,
    TransferCancellation? cancellation,
  }) async {
    _checkPassword(password);
    final control = ReceivePort();
    SendPort? cancel;
    control.listen((message) {
      cancel = message as SendPort;
      if (cancellation?.cancelled ?? false) cancel!.send(null);
    });
    final forget = cancellation?.listen(() => cancel?.send(null));
    try {
      if (cancellation?.cancelled ?? false) {
        throw const LocalBackupError.cancelled();
      }
      await Isolate.run(
        _export(
          control.sendPort,
          path: path,
          password: password,
          records: records,
          files: files,
          hexKey: hexKey,
          settings: settings,
        ),
      );
    } finally {
      forget?.call();
      control.close();
    }
  }

  /// The work of [writeFromDatabases]: a function of its own, so that it
  /// takes nothing along that cannot go to another isolate.
  static Future<void> Function() _export(
    SendPort control, {
    required String path,
    required String password,
    required String records,
    required String files,
    required String hexKey,
    required Map<String, String> settings,
  }) => () async {
    var cancelled = false;
    final inbox = ReceivePort()..listen((_) => cancelled = true);
    control.send(inbox.sendPort);
    final opened = <Database>[];
    Database open(String path) {
      final db = sqlite3.open(path, mode: OpenMode.readOnly);
      opened.add(db);
      db.execute("PRAGMA hexkey = '$hexKey'");
      db.execute('PRAGMA busy_timeout = 5000');
      // One state of it from here on, whatever the app writes meanwhile.
      db.execute('BEGIN');
      db.select('SELECT count(*) FROM sqlite_master');
      return db;
    }

    try {
      // The entries first: a file added since is one too many, not one that
      // an entry misses.
      final contents = _DatabaseContents(open(records), open(files));
      await _replace(path, password, contents, settings, () {
        if (cancelled) throw const LocalBackupError.cancelled();
      });
    } on SqliteException catch (e) {
      // 13: SQLITE_FULL.
      if (e.resultCode == 13) throw const LocalBackupError.noSpace();
      // Without the entry it failed at, which an exception would name.
      throw DeviceStorageException(e.extendedResultCode);
    } finally {
      for (final db in opened) {
        db.close();
      }
      inbox.close();
    }
  };

  static Future<void> _replace(
    String path,
    String password,
    _Contents contents,
    Map<String, String> settings, [
    void Function()? check,
  ]) async {
    final partial = File('$path.partial');
    _deleteDatabase(partial.path);
    try {
      await _write(partial.path, password, contents, settings, check);
    } catch (_) {
      // Nothing half-written stays (on a computer in the chosen folder).
      _deleteDatabase(partial.path);
      rethrow;
    }
    _deleteDatabase(path);
    partial.renameSync(path);
  }

  static Future<void> _write(
    String path,
    String password,
    _Contents contents,
    Map<String, String> settings,
    void Function()? check,
  ) async {
    final db = _open(path, password);
    try {
      db.execute('PRAGMA journal_mode = DELETE');
      db.execute(
        'CREATE TABLE info (key TEXT PRIMARY KEY, value TEXT NOT NULL)',
      );
      db.execute(
        'CREATE TABLE records (collection TEXT NOT NULL, id TEXT NOT NULL,'
        ' record TEXT NOT NULL, dirty INTEGER NOT NULL,'
        ' PRIMARY KEY (collection, id))',
      );
      db.execute(
        'CREATE TABLE meta (key TEXT PRIMARY KEY, value TEXT NOT NULL)',
      );
      db.execute(
        'CREATE TABLE files (id TEXT PRIMARY KEY, size INTEGER NOT NULL)',
      );
      db.execute(
        'CREATE TABLE blobs (id TEXT NOT NULL, seq INTEGER NOT NULL,'
        ' data BLOB NOT NULL, PRIMARY KEY (id, seq))',
      );
      db.execute('BEGIN');
      final info = db.prepare('INSERT INTO info (key, value) VALUES (?, ?)');
      for (final MapEntry(:key, :value) in {
        'format': '$format',
        'created': DateTime.now().toUtc().toIso8601String(),
        'settings': jsonEncode(settings),
      }.entries) {
        info.execute([key, value]);
      }
      info.close();
      final records = db.prepare(
        'INSERT INTO records (collection, id, record, dirty)'
        ' VALUES (?, ?, ?, ?)',
      );
      for (final (record, dirty) in contents.records) {
        records.execute([
          record.collection,
          record.id,
          jsonEncode(record.toJson()),
          dirty ? 1 : 0,
        ]);
      }
      records.close();
      for (final key in metaKeys) {
        final value = contents.meta(key);
        if (value == null) continue;
        db.execute('INSERT INTO meta (key, value) VALUES (?, ?)', [key, value]);
      }
      db.execute('COMMIT');
      for (final id in contents.files) {
        check?.call();
        final stored = contents.file(id);
        if (stored == null) continue;
        db.execute('BEGIN');
        try {
          var seq = 0, size = 0;
          await for (final chunk in stored.stream) {
            check?.call();
            size += chunk.length;
            db.execute('INSERT INTO blobs (id, seq, data) VALUES (?, ?, ?)', [
              id,
              seq++,
              chunk,
            ]);
          }
          if (size != stored.size) {
            // Not whole on the device either: it counts as missing there.
            db.execute('ROLLBACK');
            continue;
          }
          db.execute('INSERT INTO files (id, size) VALUES (?, ?)', [
            id,
            stored.size,
          ]);
          db.execute('COMMIT');
        } catch (_) {
          db.execute('ROLLBACK');
          rethrow;
        }
        // Room for the screen (or for being cancelled) between files.
        await Future<void>.delayed(Duration.zero);
      }
      check?.call();
    } finally {
      db.close();
    }
  }

  /// The [store] metadata a backup takes along: the family's profiles, and
  /// since when pocket money is booked (#727; without it, as in a backup
  /// from before, it is from the day of the restore on).
  static const metaKeys = ['members', PocketMoneyDue.fromKey];

  /// Reads the app's settings from the backup at [path], which checks the
  /// password and the format first. Throws [LocalBackupError].
  static Map<String, String> check(String path, String password) {
    final db = _openExisting(path, password);
    try {
      return _settings(db);
    } finally {
      db.close();
    }
  }

  /// Puts everything of the backup at [path] into [store] and [files],
  /// both just created and empty. Returns the app's settings.
  static Future<Map<String, String>> restore({
    required String path,
    required String password,
    required LocalStore store,
    required FileCache files,
  }) async {
    final db = _openExisting(path, password);
    try {
      final settings = _settings(db);
      store.transaction(() {
        for (final row in db.select(
          'SELECT record, dirty FROM records ORDER BY collection, id',
        )) {
          final json = (jsonDecode(row['record'] as String) as Map)
              .cast<String, Object?>();
          // Nothing of it is on a server yet.
          store.put(SyncRecord.fromJson(json), dirty: true);
        }
        for (final row in db.select('SELECT key, value FROM meta')) {
          store.setMeta(row['key'] as String, row['value'] as String);
        }
      });
      for (final row in db.select('SELECT id, size FROM files ORDER BY id')) {
        final id = row['id'] as String;
        Stream<List<int>> chunks() async* {
          for (var seq = 0; ; seq++) {
            final block = db.select(
              'SELECT data FROM blobs WHERE id = ? AND seq = ?',
              [id, seq],
            ).firstOrNull;
            if (block == null) break;
            yield block['data'] as List<int>;
          }
        }

        await files.store(id, chunks(), row['size'] as int);
      }
      return settings;
    } on DeviceStorageException catch (e) {
      if (e.full) throw const LocalBackupError.noSpace();
      rethrow;
    } finally {
      db.close();
    }
  }

  static Map<String, String> _settings(Database db) {
    try {
      final info = {
        for (final row in db.select('SELECT key, value FROM info'))
          row['key'] as String: row['value'] as String,
      };
      final version = int.tryParse(info['format'] ?? '');
      if (version == null) throw const LocalBackupError.notABackup();
      if (version > format) throw const LocalBackupError.newer();
      return (jsonDecode(info['settings'] ?? '{}') as Map)
          .cast<String, String>();
    } on LocalBackupError {
      rethrow;
    } on Object {
      throw const LocalBackupError.notABackup();
    }
  }

  static Database _openExisting(String path, String password) {
    final file = File(path);
    if (!file.existsSync()) throw const LocalBackupError.notABackup();
    // An unencrypted database is no backup (a wrong password could not
    // be the reason).
    final head = file.openSync();
    try {
      if (String.fromCharCodes(head.readSync(16)) == 'SQLite format 3\u0000') {
        throw const LocalBackupError.notABackup();
      }
    } finally {
      head.closeSync();
    }
    final Database db;
    try {
      db = _open(path, password);
    } on SqliteException {
      throw const LocalBackupError.notABackup();
    }
    try {
      db.select('SELECT count(*) FROM sqlite_master');
      return db;
    } on SqliteException catch (e) {
      db.close();
      // 26: not a database for this password (or not one at all).
      if (e.resultCode == 26) throw const LocalBackupError.wrongPassword();
      throw const LocalBackupError.notABackup();
    }
  }

  static Database _open(String path, String password) {
    final db = sqlite3.open(path);
    try {
      db.execute("PRAGMA cipher = 'chacha20'");
      db.execute('PRAGMA kdf_iter = $kdfRounds');
      db.execute("PRAGMA key = '${password.replaceAll("'", "''")}'");
      return db;
    } catch (_) {
      db.close();
      rethrow;
    }
  }

  static void _checkPassword(String password) {
    if (password.length < minPasswordLength || password.contains('\u0000')) {
      throw const LocalBackupError.weakPassword();
    }
  }

  static void _deleteDatabase(String path) {
    for (final suffix in const ['', '-journal', '-wal', '-shm']) {
      final file = File('$path$suffix');
      if (file.existsSync()) file.deleteSync();
    }
  }
}

/// What a backup takes along.
abstract interface class _Contents {
  Iterable<(SyncRecord, bool)> get records;
  String? meta(String key);

  /// The files' ids (previews as `<id>_t<width>`).
  List<String> get files;
  ({int size, Stream<List<int>> stream})? file(String id);
}

/// Of the store and the files the app has open.
class _OpenContents implements _Contents {
  _OpenContents(this._store, this._files);

  final LocalStore _store;
  final FileCache _files;

  @override
  Iterable<(SyncRecord, bool)> get records sync* {
    for (final (collection, id) in _store.keys) {
      final local = _store.get(collection, id);
      if (local != null) yield (local.record, local.dirty);
    }
  }

  @override
  String? meta(String key) => _store.getMeta(key);

  @override
  List<String> get files => _files.keys.toList();

  @override
  ({int size, Stream<List<int>> stream})? file(String id) => _files.stored(id);
}

/// Of the databases themselves, only read.
class _DatabaseContents implements _Contents {
  _DatabaseContents(this._records, this._files);

  final Database _records;
  final Database _files;

  @override
  Iterable<(SyncRecord, bool)> get records => readRecords(_records);

  @override
  String? meta(String key) =>
      _records.select('SELECT value FROM meta WHERE key = ?', [
            key,
          ]).firstOrNull?['value']
          as String?;

  @override
  List<String> get files => [
    for (final row in _files.select('SELECT key FROM entries ORDER BY key'))
      row['key'] as String,
  ];

  @override
  ({int size, Stream<List<int>> stream})? file(String id) {
    final entry = _files.select('SELECT size FROM entries WHERE key = ?', [
      id,
    ]).firstOrNull;
    if (entry == null) return null;
    Stream<List<int>> blocks() async* {
      for (var seq = 0; ; seq++) {
        final block = _files.select(
          'SELECT data FROM blobs WHERE key = ? AND seq = ?',
          [id, seq],
        ).firstOrNull;
        if (block == null) break;
        yield block['data'] as List<int>;
      }
    }

    return (size: entry['size'] as int, stream: blocks());
  }
}

/// Why a backup could not be read or written (see [LocalBackup]).
class LocalBackupError implements Exception {
  const LocalBackupError.wrongPassword() : reason = 'wrong_password';
  const LocalBackupError.notABackup() : reason = 'not_a_backup';
  const LocalBackupError.newer() : reason = 'newer';
  const LocalBackupError.weakPassword() : reason = 'weak_password';
  const LocalBackupError.noSpace() : reason = 'no_space';
  const LocalBackupError.cancelled() : reason = 'cancelled';

  /// `wrong_password`, `not_a_backup`, `newer` (made by a newer Famio),
  /// `weak_password`, `no_space` or `cancelled`.
  final String reason;

  @override
  String toString() => 'LocalBackupError($reason)';
}
