import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:timezone/timezone.dart' as tz;

import '../background.dart';
import '../crypto/encrypted_db.dart';
import '../files/file_store.dart';
import 'backup_check.dart';
import 'restore_rehearsal.dart';
import '../i18n.dart';

/// One stored backup: a folder with `famio.db` and optional `files.db`.
class BackupInfo {
  const BackupInfo({
    required this.name,
    required this.at,
    required this.bytes,
    required this.hasFiles,
    this.check,
  });

  final String name;
  final DateTime at;
  final int bytes;
  final bool hasFiles;

  /// The last test of this backup, if any.
  final BackupCheck? check;

  /// A stored successful report may predate the loss of the file database.
  bool get fullyVerified =>
      hasFiles && check?.ok == true && check?.filesChecked == true;

  Map<String, Object?> toJson() => {
    'name': name,
    'at': at.toUtc().toIso8601String(),
    'bytes': bytes,
    'check': ?check?.toJson(),
  };
}

class _FailedBackupCheck implements Exception {
  const _FailedBackupCheck(this.problems);
  final List<String> problems;

  @override
  String toString() => problems.join('; ');
}

/// Backups while the server runs: SQLite's `VACUUM INTO` writes a
/// consistent copy of both databases, encrypted with the same data key
/// (restoring needs the key file too). Nightly at [hour] (family time),
/// keeping the last [daily] days and one per week for [weekly] weeks.
class BackupJob {
  BackupJob({
    required this.db,
    required this.blobs,
    required this.dir,
    required this.location,
    DateTime Function()? clock,
    this.dbPath,
    this.blobsPath,
    this.hexKey,
    this.hour = 3,
    this.daily = 7,
    this.weekly = 4,
    this.filesKeep = 2,
    this.onError,
  }) : _clock = clock ?? DateTime.now;

  final Database db;
  final Database blobs;

  /// The database files: with them the copy runs in a separate isolate on
  /// its own connection, so the server keeps answering (a large files.db
  /// takes minutes). Without (in-memory tests) it runs here.
  final String? dbPath;
  final String? blobsPath;
  final String? hexKey;

  /// Only this many newest backups keep files.db: it holds every document
  /// and photo (up to the storage limit) and would otherwise be copied a
  /// dozen times. Older backups have famio.db only.
  final int filesKeep;
  final String dir;
  final tz.Location Function() location;
  final DateTime Function() _clock;
  final int hour;
  final int daily;
  final int weekly;
  final void Function(String line)? onError;

  Timer? _timer;
  DateTime? lastAt;
  String? lastError;
  var _running = false;

  /// Whether a backup is being written right now.
  bool get running => _running;

  /// The latest test of a backup (see [verify]).
  BackupCheck? lastCheck;

  /// The latest rehearsal of a restore (see [rehearse]).
  RestoreRehearsal? get lastRehearsal =>
      _lastRehearsal ??= RestoreRehearsal.load(dir);
  RestoreRehearsal? _lastRehearsal;
  var _rehearsing = false;

  /// After a nightly backup a restore is rehearsed when the last time is
  /// this long ago, after a failed one the next night.
  static const rehearseEvery = Duration(days: 30);
  static const _workPrefix = '.rehearsal-';

  static const _createdAtFile = 'created-at';
  static const _filesDb = 'files.db';
  static const _fileScope = 'file-scope';
  static const _full = 'full\n';
  static const _pruned = 'pruned\n';
  static final _name = RegExp(r'^famio-(\d{8})-(\d{6})(?:-(\d{6}))?$');

  /// A nightly backup is missing when the newest is older than this: one
  /// night plus the retries of the following day.
  static const freshFor = Duration(hours: 36);

  /// After the same fault twice in a row the nightly run waits this long
  /// before it tries again, not just half an hour (#572).
  static const retryAfterSameFault = Duration(hours: 6);

  /// The last fault of [run] (an error, or contents missing in the running
  /// data), when it happened and whether it came twice in a row.
  String? _fault;
  DateTime? _faultAt;
  var _faultRepeated = false;

  void start() {
    _removeLeftovers();
    _timer ??= Timer.periodic(const Duration(minutes: 30), (_) => _tick());
    _tick();
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }

  void _tick() => inBackground('sicherung', _maybe, log: onError);

  /// Once a day after [hour], if today has none yet.
  void _maybe() {
    final at = _clock();
    final now = tz.TZDateTime.from(at, location());
    if (now.hour < hour) return;
    final today = '${now.year}${_two(now.month)}${_two(now.day)}';
    if (list().any(
      (b) =>
          b.name.startsWith('famio-$today') &&
          b.hasFiles &&
          b.check?.ok != false,
    )) {
      return;
    }
    // Errors are recorded in lastError; tried again in half an hour, but
    // a fault that came back unchanged needs more than half an hour.
    if (_faultRepeated &&
        _faultAt != null &&
        at.difference(_faultAt!) < retryAfterSameFault) {
      return;
    }
    unawaited(
      run()
          .then((backup) async {
            if (_rehearsalDue) await rehearse(backup.name);
          })
          .then((_) {}, onError: (Object _) {}),
    );
  }

  bool get _rehearsalDue {
    final last = lastRehearsal;
    return last == null ||
        !last.ok ||
        _clock().difference(last.at) >= rehearseEvery;
  }

  void _noteFault(String fault) {
    _faultRepeated = fault == _fault;
    _fault = fault;
    _faultAt = _clock();
  }

  static String _two(int n) => n.toString().padLeft(2, '0');

  /// Writes a backup now and prunes old ones.
  Future<BackupInfo> run() async {
    if (_running) throw StateError(t('Sicherung läuft bereits'));
    _running = true;
    Directory? partial;
    try {
      final now = tz.TZDateTime.from(_clock(), location());
      final stamp =
          'famio-${now.year}${_two(now.month)}${_two(now.day)}-'
          '${_two(now.hour)}${_two(now.minute)}${_two(now.second)}';
      final root = Directory(dir)..createSync(recursive: true);
      await _checkSpace();
      partial = root.createTempSync('.$stamp.partial-');
      await _copy(db, dbPath, p.join(partial.path, 'famio.db'));
      await _copy(blobs, blobsPath, p.join(partial.path, _filesDb));
      File(
        p.join(partial.path, _fileScope),
      ).writeAsStringSync(_full, flush: true);
      final createdAt = now.toUtc();
      File(p.join(partial.path, _createdAtFile)).writeAsStringSync(
        '${createdAt.toIso8601String()}\n${now.timeZoneOffset.inSeconds}',
        flush: true,
      );
      var check = await _inspect(partial.path, name: stamp, requireFiles: true);
      // Contents the running data lacks itself are no fault of the copy:
      // famio.db and the other files are still worth keeping (#572).
      final inherited = _inherited(check);
      if (inherited) check = check.withNotes([_inheritedNote()]);
      if (!check.ok && !inherited) {
        lastCheck = check;
        throw _FailedBackupCheck(check.problems);
      }
      final name = _publish(partial, root, stamp, check);
      partial = null;
      prune(protectedName: name);
      final backup = list().firstWhere((b) => b.name == name);
      lastAt = createdAt;
      lastCheck = backup.check;
      if (inherited) {
        final count = check.damagedFiles.length;
        final fault = count == 1
            ? t('In den laufenden Daten fehlt der Inhalt einer Datei.')
            : t(
                'In den laufenden Daten fehlen die Inhalte von {count} Dateien.',
                {'count': count},
              );
        lastError = fault;
        _noteFault(fault);
        onError?.call(
          '[backup] Sicherung $name ohne $count Dateiinhalte, die schon in '
          'den laufenden Daten fehlen',
        );
      } else {
        lastError = null;
        _fault = _faultAt = null;
        _faultRepeated = false;
      }
      return backup;
    } catch (e) {
      // A database error also names the statement and its values (#720).
      final what = e is SqliteException ? errorWithoutContents(e) : '$e';
      lastError = what;
      _noteFault(what);
      onError?.call('[backup] Sicherung fehlgeschlagen: $what');
      if (partial != null && partial.existsSync()) {
        partial.deleteSync(recursive: true);
      }
      rethrow;
    } finally {
      _running = false;
    }
  }

  /// Only complete backups get a final name. The first keeps the old
  /// format. Further backups in the same second sort after it.
  static String _publish(
    Directory partial,
    Directory root,
    String stamp,
    BackupCheck check,
  ) {
    while (true) {
      var next = 0;
      // Pruning can already have removed the name without a suffix. Find
      // the highest retained sequence so a later backup still sorts last.
      for (final entry in root.listSync(followLinks: false)) {
        final name = p.basename(entry.path);
        if (!name.startsWith(stamp)) continue;
        final match = _name.firstMatch(name);
        if (match == null) continue;
        final sequence = int.parse(match[3] ?? '0');
        if (sequence >= next) next = sequence + 1;
      }
      if (next > 999999) {
        throw FileSystemException('Backup sequence exhausted', root.path);
      }
      final name = next == 0
          ? stamp
          : '$stamp-${next.toString().padLeft(6, '0')}';
      final target = p.join(root.path, name);
      check.save(partial.path, publishedName: name);
      try {
        partial.renameSync(target);
        return name;
      } on FileSystemException {
        // The name may have appeared between listing and renaming. Keep
        // the completed temporary copy and allocate another name.
        if (FileSystemEntity.typeSync(target, followLinks: false) ==
            FileSystemEntityType.notFound) {
          rethrow;
        }
      }
    }
  }

  /// Tries backup [name] without changing it (read-only, in an isolate):
  /// opens both databases with the data key, checks their integrity, that
  /// there are members and every file has its contents, and compares with
  /// the server now. The result is kept in the backup's folder.
  Future<BackupCheck> verify(String name) async {
    final d = folder(name);
    if (d == null) throw ArgumentError.value(name, 'name', 'unbekannt');
    final requireFiles = _requiresFiles(d, name);
    var check = await _inspect(d.path, name: name, requireFiles: requireFiles);
    // Retention can remove the file database while the isolate is running.
    if (requireFiles &&
        !File(p.join(d.path, _filesDb)).existsSync() &&
        !_requiresFiles(d, name)) {
      check = await _inspect(d.path, name: name, requireFiles: false);
    }
    if (_inherited(check)) check = check.withNotes([_inheritedNote()]);
    check.save(d.path);
    lastCheck = check;
    if (!check.ok) {
      onError?.call(
        '[backup] Prüfung von $name fehlgeschlagen: '
        '${check.problems.join('; ')}',
      );
    }
    return check;
  }

  /// Rehearses the restore of backup [name] (see [rehearseRestore]): the
  /// result is kept beside the backups. It changes nothing about whether a
  /// backup counts as good: that a rehearsal cannot run is no reason to
  /// drop one.
  Future<RestoreRehearsal> rehearse(String name) async {
    final d = folder(name);
    if (d == null) throw ArgumentError.value(name, 'name', 'unbekannt');
    if (_rehearsing) throw StateError(t('Die Probe läuft bereits'));
    _rehearsing = true;
    Directory? work;
    try {
      final now = _clock();
      RestoreRehearsal result;
      try {
        final size = File(p.join(d.path, 'famio.db')).lengthSync();
        // The copy, and as much again for bringing it up to date.
        await _needSpace(64 * 1024 * 1024 + 2 * size);
        work = Directory(dir).createTempSync(_workPrefix);
        result = await rehearseRestore(
          d.path,
          workDir: work.path,
          name: name,
          now: now,
          hexKey: hexKey,
        );
      } on StateError catch (e) {
        result = RestoreRehearsal(name: name, at: now, problems: [e.message]);
      } on FileSystemException catch (e) {
        result = RestoreRehearsal(
          name: name,
          at: now,
          problems: [
            t('Der Probestart ist fehlgeschlagen ({error}).', {
              'error': e.osError?.message ?? e.message,
            }),
          ],
        );
      }
      // Nobody can sign in to a server backed up before its first account
      // was made: that says nothing about the backups to come.
      if (!result.noAccounts) _lastRehearsal = result..save(dir);
      onError?.call(
        result.ok
            ? '[backup] Wiederherstellung von $name geprobt: '
                  '${result.members} Mitglieder, ${result.records} Einträge'
            : '[backup] Wiederherstellung von $name: Probe fehlgeschlagen: '
                  '${result.problems.join('; ')}',
      );
      return result;
    } finally {
      _rehearsing = false;
      if (work != null && work.existsSync()) work.deleteSync(recursive: true);
    }
  }

  /// Copies of a rehearsal the server was stopped in.
  void _removeLeftovers() {
    final root = Directory(dir);
    if (!root.existsSync()) return;
    for (final entry in root.listSync(followLinks: false)) {
      if (entry is Directory &&
          p.basename(entry.path).startsWith(_workPrefix)) {
        entry.deleteSync(recursive: true);
      }
    }
  }

  bool _requiresFiles(Directory folder, String name) {
    final scope = File(p.join(folder.path, _fileScope));
    if (scope.existsSync()) {
      try {
        return scope.readAsStringSync() != _pruned;
      } on FileSystemException {
        return true;
      } on FormatException {
        return true;
      }
    }
    // Older servers pruned without leaving a marker. Only backups outside
    // the file retention window may be legacy data-only copies.
    return list().take(filesKeep).any((backup) => backup.name == name);
  }

  /// Whether all that is wrong with [check] are file contents the running
  /// data lacks as well (as after restoring an older backup without
  /// files.db): then the copy is as good as it gets.
  bool _inherited(BackupCheck check) =>
      !check.ok &&
      check.onlyDamagedFiles &&
      check.damagedFiles.isNotEmpty &&
      check.damagedFiles.every(_liveLacks);

  /// Whether file [id] has no complete contents in the running data.
  bool _liveLacks(String id) {
    final file = db.select('SELECT size FROM files WHERE id = ?', [
      id,
    ]).firstOrNull;
    // Removed since the copy was made: the copy differs from the data.
    if (file == null) return false;
    final blocks = blobs.select(
      'SELECT COUNT(*) AS n, MIN(seq) AS first, MAX(seq) AS last,'
      ' SUM(length(data)) AS bytes FROM blobs WHERE id = ? AND kind = ?',
      [id, FileStore.originalKind],
    ).first;
    final n = blocks['n'] as int;
    return n == 0 ||
        blocks['first'] != 0 ||
        blocks['last'] != n - 1 ||
        blocks['bytes'] != file['size'];
  }

  static String _inheritedNote() => t(
    'Diese Inhalte fehlen schon in den laufenden Daten. Alles Übrige ist gesichert, und die letzte vollständige Sicherung wird aufbewahrt.',
  );

  Future<BackupCheck> _inspect(
    String path, {
    required String name,
    required bool requireFiles,
  }) {
    int count(String sql) => db.select(sql).first.columnAt(0) as int;
    return _checkIn(
      path,
      name,
      hexKey,
      count('SELECT count(*) FROM users'),
      count('SELECT count(*) FROM records WHERE deleted = 0'),
      requireFiles,
    );
  }

  /// [checkBackup] in an isolate; static so the closure carries nothing
  /// but these values (a database connection cannot be sent).
  static Future<BackupCheck> _checkIn(
    String path,
    String name,
    String? key,
    int liveUsers,
    int liveRecords,
    bool requireFiles,
  ) => Isolate.run(
    () => checkBackup(
      path,
      name: name,
      hexKey: key,
      liveUsers: liveUsers,
      liveRecords: liveRecords,
      requireFiles: requireFiles,
    ),
  );

  static String _quoted(String path) => "'${path.replaceAll("'", "''")}'";

  /// `VACUUM INTO` [target]: in a separate isolate when the database is a
  /// file, so the server is not blocked.
  Future<void> _copy(Database open, String? path, String target) async {
    if (path == null || !File(path).existsSync()) {
      open.execute('VACUUM INTO ${_quoted(target)}');
      return;
    }
    final key = hexKey;
    await Isolate.run(() {
      final own = openEncrypted(path, hexKey: key);
      try {
        own.execute('VACUUM INTO ${_quoted(target)}');
      } finally {
        own.close();
      }
    });
  }

  /// Refuses to start when the disk would run (nearly) full: the copy
  /// needs about the size of both databases.
  Future<void> _checkSpace() async {
    var needed = 64 * 1024 * 1024;
    for (final path in [dbPath, blobsPath]) {
      if (path == null) continue;
      for (final f in [path, '$path-wal']) {
        final file = File(f);
        if (file.existsSync()) needed += file.lengthSync();
      }
    }
    await _needSpace(needed);
  }

  Future<void> _needSpace(int needed) async {
    final free = await freeBytes(dir);
    if (free != null && free < needed) {
      throw StateError(
        t(
          'Zu wenig Speicherplatz für die Sicherung: frei {free} MB, nötig etwa {needed} MB',
          {'free': free ~/ (1024 * 1024), 'needed': needed ~/ (1024 * 1024)},
        ),
      );
    }
  }

  /// Free bytes on the disk of [path] (via `df`), or null if unknown.
  static Future<int?> freeBytes(String path) async {
    try {
      final r = await Process.run('df', ['-Pk', path]);
      if (r.exitCode != 0) return null;
      final lines = (r.stdout as String).trim().split('\n');
      final cols = lines.last.trim().split(RegExp(r'\s+'));
      final kb = int.tryParse(cols.length > 3 ? cols[3] : '');
      return kb == null ? null : kb * 1024;
    } catch (_) {
      return null;
    }
  }

  static DateTime? _recordedAt(
    Directory folder,
    DateTime wall,
    tz.Location zone,
  ) {
    try {
      final lines = File(
        p.join(folder.path, _createdAtFile),
      ).readAsStringSync().split('\n');
      final at = DateTime.tryParse(lines.first);
      if (at == null || !at.isUtc || at.toIso8601String() != lines.first) {
        return null;
      }
      // Older UTC-only metadata can be verified against the current zone.
      // New backups keep their original offset even after a zone change.
      final seconds = switch (lines.length) {
        1 => zone.timeZone(at.millisecondsSinceEpoch).offset.inSeconds,
        2 => int.tryParse(lines[1]),
        _ => null,
      };
      if (seconds == null || seconds.abs() >= Duration.secondsPerDay) {
        return null;
      }
      final local = at.add(Duration(seconds: seconds));
      return !local.isBefore(wall) &&
              local.isBefore(wall.add(const Duration(seconds: 1)))
          ? at
          : null;
    } on FileSystemException {
      return null;
    } on FormatException {
      return null;
    }
  }

  static DateTime _legacyAt(DateTime wall, tz.Location zone) {
    final resolved = tz.TZDateTime(
      zone,
      wall.year,
      wall.month,
      wall.day,
      wall.hour,
      wall.minute,
      wall.second,
    );
    // A legacy name cannot tell the two occurrences of a repeated hour
    // apart. Prefer the earlier instant so an older copy cannot displace
    // a new backup with a recorded timestamp during the changeover.
    final previousOffset = zone
        .timeZone(wall.subtract(const Duration(days: 1)).millisecondsSinceEpoch)
        .offset;
    final earlier = tz.TZDateTime.from(wall.subtract(previousOffset), zone);
    return earlier.isBefore(resolved) &&
            earlier.timeZoneOffset == previousOffset
        ? earlier.toUtc()
        : resolved.toUtc();
  }

  /// Stored backups, newest first.
  List<BackupInfo> list() {
    final root = Directory(dir);
    if (!root.existsSync()) return const [];
    final zone = location();
    final found = <BackupInfo>[];
    for (final entry in root.listSync().whereType<Directory>()) {
      final name = p.basename(entry.path);
      final m = _name.firstMatch(name);
      if (m == null) continue;
      final wall = DateTime.parse('${m[1]}T${m[2]}Z');
      final at = _recordedAt(entry, wall, zone) ?? _legacyAt(wall, zone);
      final bytes = entry.listSync().whereType<File>().fold<int>(
        0,
        (sum, f) => sum + f.lengthSync(),
      );
      found.add(
        BackupInfo(
          name: name,
          at: at,
          bytes: bytes,
          hasFiles: File(p.join(entry.path, _filesDb)).existsSync(),
          check: BackupCheck.load(entry.path),
        ),
      );
    }
    return found..sort((a, b) {
      final byTime = b.at.compareTo(a.at);
      return byTime == 0 ? b.name.compareTo(a.name) : byTime;
    });
  }

  /// Keeps the newest per day for [daily] days and the newest per week
  /// for [weekly] weeks. Backups whose check failed fill none of these:
  /// they stay as long as they would were they fine, besides the others.
  /// The newest fully intact backup (with its files) always stays (#572).
  void prune({String? protectedName}) {
    final backups = list();
    final keep = _retained(backups.where((b) => b.check?.ok != false));
    final term = _retained(backups);
    for (final b in backups) {
      if (b.check?.ok == false && term.contains(b.name)) keep.add(b.name);
    }
    final intact = backups.where((b) => b.fullyVerified).firstOrNull?.name;
    if (intact != null) keep.add(intact);
    // A corrected clock or old metadata may still put the successful
    // copy behind an existing one. Give it a chance to be restored too.
    if (protectedName != null) keep.add(protectedName);
    for (final b in backups) {
      if (!keep.contains(b.name)) {
        Directory(p.join(dir, b.name)).deleteSync(recursive: true);
      }
    }
    // Documents and photos only in the newest few.
    for (final b
        in backups.where((b) => keep.contains(b.name)).skip(filesKeep)) {
      if (b.name == protectedName || b.name == intact) continue;
      final files = File(p.join(dir, b.name, _filesDb));
      if (!files.existsSync()) continue;
      // Record the intentional removal first. A missing file alone is
      // never evidence that retention pruned a full backup.
      File(
        p.join(files.parent.path, _fileScope),
      ).writeAsStringSync(_pruned, flush: true);
      files.deleteSync();
    }
  }

  /// Names of [backups] (newest first) the days and weeks keep.
  Set<String> _retained(Iterable<BackupInfo> backups) {
    final keep = <String>{};
    final days = <String>{};
    final weeks = <String>{};
    var dailyKept = 0;
    var weeklyKept = 0;
    for (final b in backups) {
      // The name retains the family day in effect when the copy was made.
      final day = b.name.substring(6, 14);
      final date = DateTime.parse('${day}T00:00:00Z');
      final monday = date.subtract(Duration(days: date.weekday - 1));
      final week = monday.toIso8601String();
      // An older backup of a day already kept.
      if (!days.add(day)) continue;
      if (dailyKept < daily) {
        dailyKept++;
        weeks.add(week);
        keep.add(b.name);
      } else if (weeklyKept < weekly && weeks.add(week)) {
        weeklyKept++;
        keep.add(b.name);
      }
    }
    return keep;
  }

  /// The directory of backup [name], or null.
  Directory? folder(String name) {
    if (_name.firstMatch(name) == null) return null;
    final d = Directory(p.join(dir, name));
    return d.existsSync() ? d : null;
  }

  Map<String, Object?> status() {
    final backups = list();
    final check =
        lastCheck ??
        [
          for (final b in backups)
            if (b.check != null) b.check!,
        ].fold<BackupCheck?>(
          null,
          (a, c) => a == null || c.at.isAfter(a.at) ? c : a,
        );
    return {
      'dir': dir,
      'lastAt': (lastAt ?? backups.firstOrNull?.at)?.toUtc().toIso8601String(),
      'lastError': lastError,
      'lastCheck': check?.toJson(),
      'lastRehearsal': lastRehearsal?.toJson(),
      'backups': [for (final b in backups) b.toJson()],
    };
  }
}
