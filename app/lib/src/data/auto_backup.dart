import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:clock/clock.dart';
import 'package:crypto/crypto.dart';
import 'package:famio_client/famio_client.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../platform/backup_folder.dart';
import '../secure_vault.dart';

/// Why the last automatic backup did not work.
enum AutoBackupProblem {
  /// The folder is not reachable (any more).
  folder,

  /// Its password is not on this device: one set up from another's backup.
  password,

  /// No room, on this device or in the folder.
  space,

  /// Anything else; it is tried again later.
  failed,
}

/// Famio without a server (#635) puts an encrypted backup into a folder the
/// person chose, every week by itself (#711).
///
/// Not in the background, which phones do not promise: [opened] is called
/// when Famio opens or comes back, and starts one a moment later if the last
/// is a week old. The new file is copied into the folder, read back from
/// there and opened with its password; only then do older ones go, and only
/// this device's own automatic ones ([kept] stay).
class AutoBackup extends ChangeNotifier {
  AutoBackup({
    required this._prefs,
    required this._vault,
    required this._write,
    required this._scratch,
    required this._ready,
    required this._saved,
    BackupFolders? folders,
  }) : _folders = folders ?? debugFolders;

  // Asked for when needed: both exist once the app has started.
  final SharedPreferences Function() _prefs;
  final SecureVault Function() _vault;

  /// Writes a backup of everything to a path, with a password.
  final Future<void> Function(
    String path,
    String password,
    TransferCancellation cancellation,
  )
  _write;

  /// The folder in the app's own space for a backup on its way.
  final Future<String> Function() _scratch;

  /// Whether Famio runs without a server, and nothing replaces or deletes
  /// its data just now.
  final bool Function() _ready;

  /// A backup is in the folder, checked.
  final Future<void> Function() _saved;

  final BackupFolders? _folders;

  /// Tests: folders on the disk instead of the platform's.
  @visibleForTesting
  static BackupFolders? debugFolders;

  late final BackupFolders folders = _folders ?? BackupFolders();

  static const every = Duration(days: 7);

  /// After one that did not work, or never came to an end.
  static const retryAfter = Duration(hours: 6);

  /// How many of this device's automatic backups stay in the folder.
  static const kept = 3;

  /// Not while the app is still drawing its first pages.
  static Duration startDelay = const Duration(seconds: 8);

  /// A folder of a cloud that does not answer must not hold up the next
  /// try for good.
  static const _copyLimit = Duration(minutes: 15);
  static const _askLimit = Duration(minutes: 2);

  static const _prefix = 'local.autoBackup.';
  static const _enabledKey = '${_prefix}enabled';
  static const _folderKey = '${_prefix}folder';
  static const _folderNameKey = '${_prefix}folderName';
  static const _lastKey = '${_prefix}last';
  static const _triedKey = '${_prefix}tried';
  static const _problemKey = '${_prefix}problem';
  static const _madeKey = '${_prefix}made';

  /// In the vault: the password of the backups, and this device's short mark
  /// in their names. Not in the preferences, which an iPhone's backup takes
  /// to a new phone: two devices with one mark would delete each other's.
  static const passwordEntry = 'autoBackupPassword';
  static const deviceEntry = 'autoBackupDevice';

  Timer? _timer;
  Timer? _regularly;
  Future<bool>? _running;
  Future<void>? _reading;
  TransferCancellation? _cancellation;

  /// Whether this device can keep the password safe: not on a Linux
  /// computer without a keyring (it would lie next to the data), not in the
  /// browser.
  bool get available => !kIsWeb && _vault().secure;

  /// Switched on, and possible here.
  bool get active => (_prefs().getBool(_enabledKey) ?? false) && available;

  bool get running => _running != null;

  /// One is under way, or starts in a moment.
  bool get pending => running || _timer != null;

  String? get folderName => _prefs().getString(_folderNameKey);

  /// When the last one was in the folder of now, checked.
  DateTime? get last => _time(_lastKey);

  DateTime? _time(String key) => switch (_prefs().getInt(key)) {
    final ms? => DateTime.fromMillisecondsSinceEpoch(ms),
    null => null,
  };

  /// Why there is no newer one; null while all is well.
  AutoBackupProblem? get problem {
    if (!active || running) return null;
    final name = _prefs().getString(_problemKey);
    if (AutoBackupProblem.values.asNameMap()[name] case final known?) {
      return known;
    }
    // Begun and neither finished nor failed: Famio was ended meanwhile.
    final tried = _time(_triedKey);
    if (tried == null) return null;
    final last = this.last;
    return last == null || tried.isAfter(last)
        ? AutoBackupProblem.failed
        : null;
  }

  /// Whether [time] is at least [span] ago; one in the future (the clock
  /// was wrong) counts as long ago.
  static bool _past(DateTime? time, Duration span) {
    if (time == null) return true;
    final since = clock.now().difference(time);
    return since >= span || since < const Duration(minutes: -5);
  }

  bool get _due =>
      active && _past(last, every) && _past(_time(_triedKey), retryAfter);

  /// Famio was opened, or came back: makes a backup in a moment if one is
  /// due.
  void opened() {
    _watch();
    if (pending || !_due) return;
    _timer = Timer(startDelay, () {
      _timer = null;
      // Not while a backup is being restored, say: then the next time.
      if (_due && _ready()) {
        unawaited(run());
      } else {
        notifyListeners();
      }
    });
    notifyListeners();
  }

  /// A tablet on the kitchen wall shows Famio all the time: it never comes
  /// back to it.
  void _watch() {
    if (!active) return;
    _regularly ??= Timer.periodic(const Duration(hours: 1), (_) => opened());
  }

  /// Switches it on for [folder] with [password], and makes the first one.
  Future<void> turnOn(BackupFolder folder, String password) async {
    if (!available) throw StateError('No place for the password');
    await stop();
    await _vault().write(passwordEntry, password);
    await _useFolder(folder);
    await _prefs().setBool(_enabledKey, true);
    _runAnew();
  }

  /// Another folder; what lies in the old one stays there.
  Future<void> changeFolder(BackupFolder folder) async {
    await stop();
    await _useFolder(folder);
    _runAnew();
  }

  /// Another [password], for new backups. One is made with it at once:
  /// else the newest would open with the old one for a week.
  Future<void> changePassword(String password) async {
    await stop();
    await _vault().write(passwordEntry, password);
    await _prefs().remove(_problemKey);
    _runAnew();
  }

  /// Switches it off and forgets the password; the backups stay in their
  /// folder. If the keystore does not let go of it, it stays on.
  Future<void> turnOff() async {
    await stop();
    await _vault().write(passwordEntry, null);
    await _dropSettings();
  }

  /// The data of this device is gone: off in any case, and whatever is set
  /// up here next leaves the backups of before alone.
  Future<void> forget() async {
    await stop();
    await _dropSettings();
    await _vault().write(passwordEntry, null);
    await _vault().write(deviceEntry, null);
  }

  Future<void> _dropSettings() async {
    final prefs = _prefs();
    final folder = prefs.getString(_folderKey);
    for (final key in const [
      _enabledKey,
      _folderKey,
      _folderNameKey,
      _lastKey,
      _triedKey,
      _problemKey,
      _madeKey,
    ]) {
      await prefs.remove(key);
    }
    notifyListeners();
    if (folder != null) await _release(folder);
  }

  /// This device goes on with other data, as its own did not open (#490) or
  /// a backup replaced it: the next automatic ones must not push out those
  /// of before, maybe the only ones with everything.
  Future<void> keepEarlier() async {
    try {
      await _vault().write(deviceEntry, null);
    } catch (e) {
      // No reason not to start.
      debugPrint('Famio: earlier backups not set apart: $e');
    }
  }

  /// Ends one under way. Once this returns, the databases are no longer
  /// read; a copy on its way into the folder is dropped when it is there.
  Future<void> stop() async {
    _timer?.cancel();
    _regularly?.cancel();
    _timer = null;
    _regularly = null;
    _cancellation?.cancel();
    await _reading;
  }

  /// Makes one now, or waits for the one under way; whether it worked.
  Future<bool> run() {
    final running = _running;
    if (running != null) return running;
    if (!active || !_ready()) return Future.value(false);
    final cancellation = _cancellation = TransferCancellation();
    final done = _running = _run(cancellation).whenComplete(() {
      _running = null;
      notifyListeners();
    });
    notifyListeners();
    return done;
  }

  void _runAnew() {
    _watch();
    notifyListeners();
    final ended = _running;
    unawaited(ended == null ? run() : ended.then((_) => run()));
  }

  Future<void> _useFolder(BackupFolder folder) async {
    final prefs = _prefs();
    final before = prefs.getString(_folderKey);
    await prefs.setString(_folderKey, folder.token);
    await prefs.setString(_folderNameKey, folder.name);
    for (final key in const [_lastKey, _triedKey, _problemKey, _madeKey]) {
      await prefs.remove(key);
    }
    if (before != null && before != folder.token) await _release(before);
  }

  Future<void> _release(String token) async {
    // A copy on its way still needs the folder, at least to take itself
    // back.
    if (_running case final running?) {
      unawaited(running.then((_) => _release(token)));
      return;
    }
    // Chosen again meanwhile.
    if (_prefs().getString(_folderKey) == token) return;
    try {
      await folders.release(token);
    } catch (_) {
      // Withdrawn already.
    }
  }

  /// What an app that was ended half-way left in its own space.
  Future<void> clean() async {
    try {
      final folder = Directory(await _scratch());
      if (await folder.exists()) await folder.delete(recursive: true);
    } catch (_) {
      // In use, or no such place: the next one tries again.
    }
  }

  Future<bool> _run(TransferCancellation cancellation) async {
    final prefs = _prefs();
    AutoBackupProblem? problem;
    try {
      await prefs.setInt(_triedKey, clock.now().millisecondsSinceEpoch);
      await _make(cancellation);
      return true;
    } on _NoPassword {
      problem = AutoBackupProblem.password;
    } on BackupFolderGone {
      problem = AutoBackupProblem.folder;
    } on BackupFolderFull {
      problem = AutoBackupProblem.space;
    } on LocalBackupError catch (e) {
      problem = e.reason == 'no_space'
          ? AutoBackupProblem.space
          : AutoBackupProblem.failed;
    } catch (e) {
      debugPrint('Famio: no automatic backup: $e');
      problem = AutoBackupProblem.failed;
    } finally {
      if (cancellation.cancelled) {
        // Nothing went wrong: the next time Famio opens it starts again.
        await prefs.remove(_triedKey);
      } else if (problem != null) {
        await prefs.setString(_problemKey, problem.name);
      }
      await clean();
    }
    return false;
  }

  Future<void> _make(TransferCancellation cancellation) async {
    void check() {
      if (cancellation.cancelled) throw const LocalBackupError.cancelled();
    }

    final prefs = _prefs();
    final vault = _vault();
    final password = await vault.read(passwordEntry);
    if (password == null) throw const _NoPassword();
    final token = prefs.getString(_folderKey);
    if (token == null) throw const BackupFolderGone();
    // The folder first: without it there is no use in making one.
    final folder = await folders.open(token).timeout(_askLimit);
    check();
    if (folder.token != token || folder.name != folderName) {
      await prefs.setString(_folderKey, folder.token);
      await prefs.setString(_folderNameKey, folder.name);
    }
    final there = await folders.list(folder.token).timeout(_askLimit);
    check();
    final names = AutoBackupNames(await _device(vault));
    final name = names.next(clock.now(), there);
    await clean();
    final scratch = await Directory(await _scratch()).create(recursive: true);
    final made = p.join(scratch.path, 'new.${LocalBackup.extension}');
    check();
    final written = _write(made, password, cancellation);
    _reading = written.then<void>((_) {}, onError: (Object _) {});
    try {
      await written;
    } finally {
      _reading = null;
    }
    check();
    final digest = await _digest(made);
    check();
    await folders.write(folder.token, made, name).timeout(_copyLimit);
    // In place, and no longer needed here: the way back needs the room.
    await File(made).delete();
    try {
      final back = p.join(scratch.path, 'back.${LocalBackup.extension}');
      await folders.read(folder.token, name, back).timeout(_copyLimit);
      await _verify(back, digest, password);
      check();
    } catch (_) {
      // Not a backup anyone could rely on; the older ones stay.
      await _delete(folder.token, name);
      rethrow;
    }
    // All at once: switching it off from now on removes them again.
    await Future.wait([
      prefs.setInt(_lastKey, clock.now().millisecondsSinceEpoch),
      prefs.remove(_problemKey),
      _saved(),
    ]);
    if (cancellation.cancelled) return;
    await _prune(folder.token, names, there, name);
  }

  Future<String> _device(SecureVault vault) async {
    final known = await vault.read(deviceEntry);
    if (known != null) return known;
    final device = AutoBackupNames.newDevice();
    await vault.write(deviceEntry, device);
    return device;
  }

  /// Deletes what [names] no longer keeps of [there] now that [made] is in
  /// the folder.
  Future<void> _prune(
    String token,
    AutoBackupNames names,
    List<String> there,
    String made,
  ) async {
    final prefs = _prefs();
    final checked = [
      for (final name in prefs.getStringList(_madeKey) ?? const <String>[])
        if (name != made && there.contains(name)) name,
      made,
    ];
    final (:keep, :drop) = names.settle([...there, made], checked);
    await prefs.setStringList(_madeKey, [
      for (final name in checked)
        if (keep.contains(name)) name,
    ]);
    for (final name in drop) {
      await _delete(token, name);
    }
  }

  Future<void> _delete(String token, String name) async {
    try {
      await folders.delete(token, name).timeout(_askLimit);
    } catch (e) {
      // It stays; the next backup tries again.
      debugPrint('Famio: backup not deleted: $e');
    }
  }

  static Future<String> _digest(String path) =>
      Isolate.run(() async => _hash(path));

  static Future<void> _verify(String path, String digest, String password) =>
      Isolate.run(() async {
        if (await _hash(path) != digest) {
          throw StateError('The copy in the folder is damaged');
        }
        LocalBackup.check(path, password);
      });

  static Future<String> _hash(String path) async =>
      (await sha256.bind(File(path).openRead()).first).toString();
}

class _NoPassword implements Exception {
  const _NoPassword();
}

/// The names of the automatic backups of one device:
/// `famio-auto-2026-12-31-a1b2c3.famiobackup`, with `-2` and so on for more
/// on one day. Several devices may use one folder (#711).
class AutoBackupNames {
  AutoBackupNames(this.device)
    : _own = RegExp(
        '^famio-auto-(\\d{4}-\\d{2}-\\d{2})-${RegExp.escape(device)}'
        '(?:-(\\d{1,4}))?\\.${LocalBackup.extension}\$',
      );

  /// This device's mark: random, it says nothing about the device.
  final String device;
  final RegExp _own;

  static String newDevice() {
    final random = Random.secure();
    return [
      for (var i = 0; i < 6; i++) random.nextInt(16).toRadixString(16),
    ].join();
  }

  /// The name for one made at [time], which none in [there] has.
  String next(DateTime time, List<String> there) {
    final base = 'famio-auto-${dayKey(time)}-$device';
    for (var n = 1; ; n++) {
      final name = '$base${n == 1 ? '' : '-$n'}.${LocalBackup.extension}';
      if (!there.contains(name) && !there.contains('$name$partialSuffix')) {
        return name;
      }
    }
  }

  /// Which of [there] stay and which go. The newest [AutoBackup.kept] stay:
  /// first those this device made and [checked] (oldest first; the clock
  /// may have been wrong when one was made), then others of its own by
  /// their date. Only its own are ever dropped, and halves of a copy.
  ({Set<String> keep, List<String> drop}) settle(
    List<String> there,
    List<String> checked,
  ) {
    (String, int)? made(String name) => switch (_own.firstMatch(name)) {
      final m? => (m.group(1)!, int.parse(m.group(2) ?? '1')),
      null => null,
    };
    final known = {...checked.reversed};
    final others =
        [
          for (final name in there)
            if (!known.contains(name))
              if (made(name) case final own?) (name, own),
        ]..sort((a, b) {
          final day = b.$2.$1.compareTo(a.$2.$1);
          return day != 0 ? day : b.$2.$2.compareTo(a.$2.$2);
        });
    final ranked = [
      for (final name in known)
        if (made(name) != null) name,
      for (final (name, _) in others) name,
    ];
    return (
      keep: {...ranked.take(AutoBackup.kept)},
      drop: [
        ...ranked.skip(AutoBackup.kept),
        for (final name in there)
          if (name.endsWith(partialSuffix) &&
              made(name.substring(0, name.length - partialSuffix.length)) !=
                  null)
            name,
      ],
    );
  }
}
