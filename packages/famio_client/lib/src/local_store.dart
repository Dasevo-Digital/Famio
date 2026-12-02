import 'package:famio_shared/famio_shared.dart';

import 'platform/browser_copy.dart' as browser;
import 'platform/platform.dart';
import 'snapshot_codec.dart';
import 'unreadable.dart';

/// A record in the local store plus whether it still has to be pushed.
class LocalRecord {
  const LocalRecord(this.record, {required this.dirty});

  final SyncRecord record;
  final bool dirty;
}

/// On-device SQLite copy of all records, plus small key/value metadata.
///
/// All records are also kept in memory: family data is small, and it makes
/// reads synchronous for the UI.
class LocalStore {
  LocalStore._(this._backend) {
    // Deletions the server knows need no copy (kept by apps before 1.0.10).
    _backend.removeCleanDeleted();
    for (final (record, dirty) in _backend.load()) {
      _cache.putIfAbsent(record.collection, () => {})[record.id] = LocalRecord(
        record,
        dirty: dirty,
      );
      if (dirty) _dirty.add((record.collection, record.id));
    }
  }

  /// Uses an adapter with the same transaction contract on every platform.
  factory LocalStore.fromBackend(RecordBackend backend) =>
      LocalStore._(backend);

  /// Opens the store at [path], encrypted with [hexKey]; pass `:memory:`
  /// for tests. In the browser everything stays in memory.
  /// [unreadable]: see [openDeviceDatabase].
  factory LocalStore.open(
    String path, {
    String? hexKey,
    UnreadableDatabase unreadable = UnreadableDatabase.fail,
  }) => LocalStore._(
    openRecordBackend(path, hexKey: hexKey, unreadable: unreadable),
  );

  /// Opens the store at [path]; in the browser starting from the copy kept
  /// there ([keepInBrowser]), so the web app shows the family's data at
  /// once, also offline, and only fetches what changed. Elsewhere the same
  /// as [LocalStore.open].
  static Future<LocalStore> openWithBrowserCopy(
    String path, {
    String? hexKey,
  }) async {
    final bytes = await browser.readBrowserCopy(path);
    final snapshot = bytes == null ? null : decodeSnapshot(bytes);
    if (snapshot != null) restoreCopy(path, snapshot);
    return LocalStore.open(path, hexKey: hexKey);
  }

  /// Browser: deletes the copy of [path] and its key (signing out, or the
  /// member no longer wants it).
  static Future<void> deleteBrowserCopy(String path) =>
      browser.deleteBrowserCopy(path);

  /// Browser: keeps an encrypted copy of the records from now on (true), or
  /// deletes it (false). No effect in the apps, which keep their database.
  void keepInBrowser(bool keep) => _backend.keepCopy(keep);

  final RecordBackend _backend;
  final _cache = <String, Map<String, LocalRecord>>{};
  Map<(String, String), LocalRecord?>? _undo;

  /// Keys of the records still to be pushed, in the order they became so:
  /// a sync asks for them on every page, and there are few of them among
  /// years of records.
  final _dirty = <(String, String)>{};

  /// Per collection, the [_clock] of its last change (see [version]).
  final _versions = <String, int>{};
  var _clock = 0;

  /// Changes whenever a record of [collection] is written, removed or
  /// restored by a failed [transaction] – synchronously, before the call
  /// returns. Never the same number again for different contents, so a
  /// result computed from the collection at one version is valid as long
  /// as the version stays (see `SyncEngine.memo`). Marking a record clean
  /// keeps it: the record itself is the same.
  int version(String collection) => _versions[collection] ?? 0;

  void _changed(String collection) => _versions[collection] = ++_clock;

  void _remember(String collection, String id) =>
      _undo?.putIfAbsent((collection, id), () => get(collection, id));

  LocalRecord? get(String collection, String id) => _cache[collection]?[id];

  Iterable<LocalRecord> all(String collection) =>
      _cache[collection]?.values ?? const [];

  List<LocalRecord> get dirty => [
    for (final (collection, id) in _dirty) _cache[collection]![id]!,
  ];

  void put(SyncRecord record, {required bool dirty}) {
    _remember(record.collection, record.id);
    _backend.put(record, dirty: dirty);
    _cache.putIfAbsent(record.collection, () => {})[record.id] = LocalRecord(
      record,
      dirty: dirty,
    );
    _markDirty(record.collection, record.id, dirty);
    _changed(record.collection);
  }

  void _markDirty(String collection, String id, bool dirty) {
    if (dirty) {
      _dirty.add((collection, id));
    } else {
      _dirty.remove((collection, id));
    }
  }

  void markClean(String collection, String id) {
    final local = get(collection, id);
    if (local == null || !local.dirty) return;
    _remember(collection, id);
    if (local.record.deleted) {
      // The server has the deletion; the device needs no copy.
      remove(collection, id);
      return;
    }
    _backend.markClean(collection, id);
    _cache[collection]![id] = LocalRecord(local.record, dirty: false);
    _dirty.remove((collection, id));
  }

  void remove(String collection, String id) {
    _remember(collection, id);
    _backend.remove(collection, id);
    _cache[collection]?.remove(id);
    _dirty.remove((collection, id));
    _changed(collection);
  }

  /// Keys of all records, for finding the ones a full download lacks.
  Iterable<(String, String)> get keys => [
    for (final c in _cache.entries)
      for (final id in c.value.keys) (c.key, id),
  ];

  /// Runs [action] in one SQLite transaction.
  T transaction<T>(T Function() action) {
    if (_undo != null) throw StateError('Nested transaction');
    _backend.begin();
    final undo = _undo = <(String, String), LocalRecord?>{};
    try {
      final result = action();
      _backend.commit();
      return result;
    } catch (_) {
      try {
        _backend.rollback();
      } finally {
        // Read again what the rollback restored.
        _meta.clear();
        for (final entry in undo.entries) {
          final (collection, id) = entry.key;
          final previous = entry.value;
          if (previous == null) {
            _cache[collection]?.remove(id);
          } else {
            _cache.putIfAbsent(collection, () => {})[id] = previous;
          }
          _markDirty(collection, id, previous?.dirty ?? false);
          // What was read during the transaction is no longer there.
          _changed(collection);
        }
      }
      rethrow;
    } finally {
      _undo = null;
    }
  }

  /// Metadata read so far: some of it (the family's zone) is asked for once
  /// or twice per appointment while drawing a calendar.
  final _meta = <String, String?>{};

  String? getMeta(String key) => _meta.containsKey(key)
      ? _meta[key]
      : (_meta[key] = _backend.getMeta(key));

  void setMeta(String key, String? value) {
    _backend.setMeta(key, value);
    _meta[key] = value;
  }

  /// See [RecordBackend.compact].
  void compact() => _backend.compact();

  void close() => _backend.close();
}
