import 'dart:io';

import 'package:sqlite3/sqlite3.dart';

import 'unreadable.dart';

/// Opens the on-device database at [path], encrypted with [hexKey]
/// (SQLite3MultipleCiphers). A plain database from an older app version is
/// encrypted in place. `:memory:` or no key: unencrypted (tests).
///
/// [unreadable]: what happens when this key does not open the database, see
/// [UnreadableDatabase].
Database openDeviceDatabase(
  String path, {
  String? hexKey,
  UnreadableDatabase unreadable = UnreadableDatabase.fail,
}) {
  if (path == ':memory:') return sqlite3.openInMemory();
  final file = File(path);
  final plain = file.existsSync() && _isPlain(file);
  final db = sqlite3.open(path);
  if (hexKey == null) return db;
  try {
    if (plain) {
      db.execute('PRAGMA journal_mode = DELETE');
      db.execute("PRAGMA hexrekey = '$hexKey'");
    } else {
      db.execute("PRAGMA hexkey = '$hexKey'");
    }
    db.select('SELECT count(*) FROM sqlite_master');
    return db;
  } on SqliteException catch (e) {
    db.close();
    // 26: not a database for this key; 11: damaged.
    final unopened = e.resultCode == 26 || e.resultCode == 11;
    if (plain || !unopened) rethrow;
    switch (unreadable) {
      case UnreadableDatabase.fail:
        rethrow;
      case UnreadableDatabase.reset when e.resultCode == 26:
        for (final suffix in _parts) {
          final part = File('$path$suffix');
          if (part.existsSync()) part.deleteSync();
        }
      case UnreadableDatabase.reset || UnreadableDatabase.setAside:
        // Every copy set aside keeps its own name: the first one may hold
        // the real data, made with a key that comes back later (#640).
        final aside = _freeAsideName(path);
        _move(path, aside);
        // From now, for how long the app keeps it (#561).
        final copy = File(aside);
        if (copy.existsSync()) copy.setLastModifiedSync(DateTime.now());
        noteSetAside(aside);
        // A copy set aside earlier that this key opens holds this device's
        // data from before (a keystore that answered with another key for
        // one start): it comes back (#640).
        if (unreadable == UnreadableDatabase.setAside) {
          final back = _openableCopy(path, hexKey, except: aside);
          if (back != null) _move(back, path);
        }
    }
    return openDeviceDatabase(path, hexKey: hexKey);
  }
}

const _parts = ['', '-wal', '-shm', '-journal'];

/// The copies of [path] set aside: `<path>.unreadable`, then
/// `<path>.unreadable.2`, `.3` and so on.
List<String> _setAsideCopies(String path) {
  final dir = File(path).parent;
  if (!dir.existsSync()) return const [];
  final name = File(path).uri.pathSegments.last;
  final pattern = RegExp('^${RegExp.escape(name)}\\.unreadable(\\.\\d+)?\$');
  return [
    for (final entry in dir.listSync())
      if (entry is File && pattern.hasMatch(entry.uri.pathSegments.last))
        entry.path,
  ];
}

String _freeAsideName(String path) {
  var aside = '$path.unreadable';
  for (var n = 2; File(aside).existsSync(); n++) {
    aside = '$path.unreadable.$n';
  }
  return aside;
}

/// Moves the database at [from] with its journal files to [to].
void _move(String from, String to) {
  for (final suffix in _parts) {
    final old = File('$to$suffix');
    if (old.existsSync()) old.deleteSync();
    final part = File('$from$suffix');
    if (part.existsSync()) part.renameSync('$to$suffix');
  }
}

/// The newest copy of [path] set aside that [hexKey] opens, other than
/// [except].
String? _openableCopy(String path, String hexKey, {required String except}) {
  final copies = _setAsideCopies(path).where((c) => c != except).toList()
    ..sort(
      (a, b) =>
          File(b).lastModifiedSync().compareTo(File(a).lastModifiedSync()),
    );
  for (final copy in copies) {
    // A plain file is never set aside; opening one would encrypt it.
    if (_isPlain(File(copy))) continue;
    final db = sqlite3.open(copy);
    try {
      db.execute("PRAGMA hexkey = '$hexKey'");
      db.select('SELECT count(*) FROM sqlite_master');
      return copy;
    } on SqliteException {
      // Another key, or damaged.
    } finally {
      db.close();
    }
  }
  return null;
}

bool _isPlain(File file) {
  final raf = file.openSync();
  try {
    return String.fromCharCodes(raf.readSync(16)) == 'SQLite format 3\u0000';
  } finally {
    raf.closeSync();
  }
}
