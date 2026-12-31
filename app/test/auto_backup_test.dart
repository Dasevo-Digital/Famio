// The weekly backup of Famio without a server (#711), with a real folder on
// the disk: when it is made, that only a copy that was read back and opened
// pushes older ones out, that nothing else in the folder is touched, and
// what becomes of its password.
import 'dart:async';
import 'dart:io';

import 'package:clock/clock.dart';
import 'package:famio/src/app_state.dart';
import 'package:famio/src/data/auto_backup.dart';
import 'package:famio/src/data/country.dart';
import 'package:famio/src/data/waiting_changes.dart';
import 'package:famio/src/platform/backup_folder.dart';
import 'package:famio/src/secure_vault.dart';
import 'package:famio_client/famio_client.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

const _password = 'sehr geheim';

/// The disk, with whatever goes wrong there.
class _Folders extends PathBackupFolders {
  /// Runs instead of, or before, writing a copy.
  Future<void> Function(String token, String source, String name)? onWrite;

  /// Runs after a copy is in place.
  void Function(File copy)? onWritten;
  final released = <String>[];
  var writes = 0;

  @override
  Future<void> write(String token, String source, String name) async {
    writes++;
    await onWrite?.call(token, source, name);
    await super.write(token, source, name);
    onWritten?.call(File(p.join(token, name)));
  }

  @override
  Future<void> release(String token) async => released.add(token);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => initializeDateFormatting('de'));

  late Directory root, support, target;
  late _Folders folders;
  final states = <AppState>[];
  var now = DateTime(2026, 12, 4, 9);

  setUp(() {
    now = DateTime(2026, 12, 4, 9);
    root = Directory.systemTemp.createTempSync('famio_auto_');
    support = Directory(p.join(root.path, 'app'))..createSync();
    target = Directory(p.join(root.path, 'Sicherungen'))..createSync();
    AppState.debugSupportDir = support.path;
    folders = _Folders();
    AutoBackup.debugFolders = folders;
    AutoBackup.startDelay = Duration.zero;
    SharedPreferences.setMockInitialValues({'language': 'de'});
    FlutterSecureStorage.setMockInitialValues({});
    familyCountry = FamilyCountry.de;
  });
  tearDown(() async {
    for (final state in states) {
      await state.debugClose();
      // Also a copy on its way: Windows deletes no open file.
      if (state.autoBackup.running) await state.autoBackup.run();
    }
    states.clear();
    AppState.debugSupportDir = null;
    AutoBackup.debugFolders = null;
    AutoBackup.startDelay = const Duration(seconds: 8);
    root.deleteSync(recursive: true);
  });

  /// [body] with the time of [now].
  Future<T> timed<T>(Future<T> Function() body) =>
      withClock(Clock(() => now), body);

  Future<AppState> started() async {
    final state = AppState();
    states.add(state);
    await state.init();
    return state;
  }

  List<String> files() =>
      [for (final f in target.listSync()) p.basename(f.path)]..sort();

  BackupFolder chosen([Directory? folder]) => BackupFolder(
    (folder ?? target).path,
    p.basename((folder ?? target).path),
  );

  /// Famio without a server with one note, and automatic backups on.
  Future<AppState> set() async {
    final state = await started();
    await state.startLocal(displayName: 'Marie');
    state.engine!.put(Collections.notes, 'n1', {'title': 'Erste Woche'});
    await state.autoBackup.turnOn(chosen(), _password);
    expect(await state.autoBackup.run(), isTrue);
    return state;
  }

  /// Famio comes back to the foreground; whether that made a backup.
  Future<bool> opened(AppState state) async {
    final before = folders.writes;
    state.autoBackup.opened();
    await Future<void>.delayed(const Duration(milliseconds: 30));
    if (state.autoBackup.running) await state.autoBackup.run();
    return folders.writes > before;
  }

  Future<String?> password() async => (await SecureVault.open(
    await SharedPreferences.getInstance(),
  )).read(AutoBackup.passwordEntry);

  test('the first one follows at once, and opens on another device', () async {
    await timed(() async {
      final state = await started();
      await state.startLocal(displayName: 'Marie');
      expect(state.autoBackup.active, isFalse);
      expect(state.localBackupDue, isTrue);
      state.engine!.put(Collections.notes, 'n1', {'title': 'Zahnarzt'});
      final scan = await state.files!.uploadBytes(
        bytes: List.generate(3 * 1024 * 1024 + 7, (i) => i * 7 % 256),
        name: 'pass.pdf',
        mime: 'application/pdf',
      );
      state.engine!.put(Collections.documents, 'd1', {
        'title': 'Pass',
        'file': scan.toJson(),
      });

      await state.autoBackup.turnOn(chosen(), _password);
      expect(state.autoBackup.running, isTrue);
      expect(await state.autoBackup.run(), isTrue);
      expect(state.autoBackup.problem, isNull);
      expect(state.autoBackup.last, now);
      expect(state.autoBackup.folderName, 'Sicherungen');
      // The reminder keeps quiet: there is a backup.
      expect(state.lastLocalBackup, now);
      expect(state.localBackupDue, isFalse);
      expect(
        files().single,
        matches(RegExp(r'^famio-auto-2026-12-04-[0-9a-f]{6}\.famiobackup$')),
      );
      // Nothing of it stays in the app's own space.
      expect(
        Directory(p.join(support.path, 'famio_backup')).existsSync(),
        isFalse,
      );
      // Encrypted: nothing readable in it.
      final backup = p.join(target.path, files().single);
      expect(
        String.fromCharCodes(File(backup).readAsBytesSync()),
        isNot(contains('Zahnarzt')),
      );

      // Another device, with the password from the note at home.
      AppState.debugSupportDir = (Directory(
        p.join(root.path, 'neu'),
      )..createSync()).path;
      SharedPreferences.setMockInitialValues({'language': 'de'});
      FlutterSecureStorage.setMockInitialValues({});
      final fresh = await started();
      await fresh.restoreLocalBackup(backup, _password);
      expect(
        fresh.engine!.record(Collections.notes, 'n1')!.data['title'],
        'Zahnarzt',
      );
      expect(await fresh.files!.bytes(scan), await state.files!.bytes(scan));
      // Restoring sets nothing up by itself.
      expect(fresh.autoBackup.active, isFalse);
    });
  });

  test('every seven days, when Famio is opened', () async {
    await timed(() async {
      final state = await set();
      expect(await opened(state), isFalse);
      now = now.add(const Duration(days: 6, hours: 23));
      expect(await opened(state), isFalse);
      now = now.add(const Duration(hours: 1));
      expect(await opened(state), isTrue);
      expect(files(), hasLength(2));
      expect(await opened(state), isFalse);

      // Also at the start of the app.
      now = now.add(const Duration(days: 7));
      await state.debugClose();
      final again = await started();
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(again.autoBackup.running, isTrue);
      expect(await again.autoBackup.run(), isTrue);
      expect(files(), hasLength(3));

      // Away for weeks: the next one is about to run, no reason to worry.
      now = now.add(const Duration(days: 40));
      again.autoBackup.opened();
      expect(again.localBackupDue, isFalse);
      expect(await opened(again), isTrue);

      // A clock that was wrong does not stop it for years.
      now = DateTime(2026, 11, 1);
      expect(await opened(again), isTrue);
    });
  });

  test('a tablet that always shows Famio makes one too', () {
    // No start and no coming back in between, only time.
    return timed(() async {
      final state = await set();
      expect(state.localBackupDue, isFalse);
      final hourly = <void Function(Timer)>[];
      await state.autoBackup.stop();
      runZoned(
        state.autoBackup.opened,
        zoneSpecification: ZoneSpecification(
          createPeriodicTimer: (self, parent, zone, period, f) {
            if (period == const Duration(hours: 1)) hourly.add(f);
            return parent.createPeriodicTimer(zone, period, f);
          },
        ),
      );
      final timer = Timer(Duration.zero, () {});
      final before = folders.writes;
      hourly.single(timer);
      expect(state.autoBackup.pending, isFalse, reason: 'not due');
      now = now.add(const Duration(days: 7));
      hourly.single(timer);
      expect(state.autoBackup.pending, isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(await state.autoBackup.run(), isTrue);
      expect(folders.writes, before + 1);
    });
  });

  test('without a new one for two weeks it tells, whatever the reason', () {
    return timed(() async {
      final state = await set();
      now = now.add(const Duration(days: 15));
      // Nothing failed, nothing ran.
      expect(state.autoBackup.problem, isNull);
      expect(state.localBackupDue, isTrue);
      // Opened, it does its work first.
      state.autoBackup.opened();
      expect(state.localBackupDue, isFalse);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(state.localBackupDue, isFalse);
      expect(await state.autoBackup.run(), isTrue);
      expect(state.localBackupDue, isFalse);
    });
  });

  test('three stay; nothing else in the folder is touched', () async {
    await timed(() async {
      const others = [
        'famio-sicherung-2026-01-01.famiobackup',
        // A second device's, and names that only look alike.
        'famio-auto-2020-01-01-00zz00.famiobackup',
        'famio-auto-2020-01-01-0a0a0a.famiobackup',
        'famio-auto-2020-01-01-0a0a0a.famiobackup.partial',
        'famio-auto-2020-01-01.famiobackup',
        'Urlaub.pdf',
      ];
      for (final name in others) {
        File(p.join(target.path, name)).writeAsStringSync(name);
      }
      final state = await set();
      final device = files()
          .firstWhere((f) => f.startsWith('famio-auto-2026-12-04-'))
          .substring(22, 28);
      // Half a copy of this device's own, from an app that was ended.
      File(
        p.join(
          target.path,
          'famio-auto-2026-12-03-$device.famiobackup.partial',
        ),
      ).writeAsStringSync('halb');
      for (var week = 0; week < 4; week++) {
        now = now.add(const Duration(days: 7));
        state.engine!.put(Collections.notes, 'n1', {'title': 'Woche $week'});
        expect(await opened(state), isTrue);
      }
      expect(
        files(),
        unorderedEquals([
          ...others,
          'famio-auto-2026-12-18-$device.famiobackup',
          'famio-auto-2026-12-25-$device.famiobackup',
          'famio-auto-2027-01-01-$device.famiobackup',
        ]),
      );
      for (final name in others) {
        expect(File(p.join(target.path, name)).readAsStringSync(), name);
      }
      // Several on one day: names of their own, the newest three stay.
      expect(await state.autoBackup.run(), isTrue);
      expect(await state.autoBackup.run(), isTrue);
      expect(
        files().where((f) => f.contains(device)),
        unorderedEquals([
          'famio-auto-2027-01-01-$device.famiobackup',
          'famio-auto-2027-01-01-$device-2.famiobackup',
          'famio-auto-2027-01-01-$device-3.famiobackup',
        ]),
      );
      // The newest holds the last state.
      AppState.debugSupportDir = (Directory(
        p.join(root.path, 'neu'),
      )..createSync()).path;
      SharedPreferences.setMockInitialValues({'language': 'de'});
      FlutterSecureStorage.setMockInitialValues({});
      final fresh = await started();
      await fresh.restoreLocalBackup(
        p.join(target.path, 'famio-auto-2027-01-01-$device-3.famiobackup'),
        _password,
      );
      expect(
        fresh.engine!.record(Collections.notes, 'n1')!.data['title'],
        'Woche 3',
      );
    });
  });

  test('a folder that is gone: nothing is made, the hint after two weeks', () {
    return timed(() async {
      final state = await set();
      final away = p.join(root.path, 'weg');
      target.renameSync(away);
      now = now.add(const Duration(days: 7));
      expect(await opened(state), isFalse);
      expect(state.autoBackup.problem, AutoBackupProblem.folder);
      expect(Directory(target.path).existsSync(), isFalse);
      expect(Directory(away).listSync(), hasLength(1));
      // A week old is no reason to worry yet; and it is not tried all the
      // time.
      expect(state.localBackupDue, isFalse);
      Directory(away).renameSync(target.path);
      now = now.add(const Duration(hours: 5));
      expect(await opened(state), isFalse);
      Directory(target.path).renameSync(away);
      now = now.add(const Duration(days: 8));
      await opened(state);
      expect(state.localBackupDue, isTrue);

      // Another folder: on at once, the old one given back.
      final other = Directory(p.join(root.path, 'Neu'))..createSync();
      await state.autoBackup.changeFolder(chosen(other));
      expect(folders.released, [target.path]);
      expect(await state.autoBackup.run(), isTrue);
      expect(other.listSync(), hasLength(1));
      expect(Directory(away).listSync(), hasLength(1));
      expect(state.autoBackup.problem, isNull);
      expect(state.localBackupDue, isFalse);
    });
  });

  test('a copy that breaks off leaves the older ones, and no half', () {
    return timed(() async {
      final state = await set();
      for (var week = 0; week < 2; week++) {
        now = now.add(const Duration(days: 7));
        await opened(state);
      }
      final before = files();
      expect(before, hasLength(3));

      now = now.add(const Duration(days: 7));
      folders.onWrite = (_, _, _) async => throw const BackupFolderFull();
      await opened(state);
      expect(state.autoBackup.problem, AutoBackupProblem.space);
      expect(files(), before);

      // The disk's own answer half-way.
      folders.onWrite = (token, source, name) async {
        File(source).deleteSync();
      };
      now = now.add(const Duration(hours: 6));
      await opened(state);
      expect(state.autoBackup.problem, AutoBackupProblem.failed);
      expect(files(), before);
      expect(
        Directory(p.join(support.path, 'famio_backup')).existsSync(),
        isFalse,
      );

      // Six hours later it works again, and the oldest goes.
      folders.onWrite = null;
      now = now.add(const Duration(hours: 6));
      expect(await opened(state), isTrue);
      expect(state.autoBackup.problem, isNull);
      expect(files(), hasLength(3));
      expect(files(), isNot(contains(before.first)));
    });
  });

  test('a damaged copy is found, and pushes nothing out', () {
    return timed(() async {
      final state = await set();
      for (var week = 0; week < 2; week++) {
        now = now.add(const Duration(days: 7));
        await opened(state);
      }
      final before = files();
      for (final damage in <void Function(File)>[
        // Cut short.
        (f) => f.writeAsBytesSync(
          f.readAsBytesSync().sublist(0, f.lengthSync() ~/ 2),
        ),
        // One byte near the end: its first page still opens.
        (f) {
          final bytes = f.readAsBytesSync();
          bytes[bytes.length - 100] ^= 1;
          f.writeAsBytesSync(bytes);
        },
        // Not there.
        (f) => f.deleteSync(),
      ]) {
        folders.onWritten = damage;
        now = now.add(const Duration(days: 7));
        await opened(state);
        expect(state.autoBackup.problem, AutoBackupProblem.failed);
        expect(files(), before);
      }
      expect(state.autoBackup.last, isNot(now));
    });
  });

  test('an app that was ended half-way tells and tries again', () {
    return timed(() async {
      final state = await set();
      now = now.add(const Duration(days: 7));
      // The process ends while the copy is on its way.
      final reached = Completer<void>();
      final never = Completer<void>();
      addTearDown(() {
        if (!never.isCompleted) never.completeError(StateError('test over'));
      });
      folders.onWrite = (_, _, _) {
        reached.complete();
        return never.future;
      };
      state.autoBackup.opened();
      await reached.future.timeout(const Duration(seconds: 20));
      folders.onWrite = null;
      final scratch = Directory(p.join(support.path, 'famio_backup'));
      expect(scratch.existsSync(), isTrue);

      now = now.add(const Duration(hours: 1));
      final again = await started();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(again.autoBackup.problem, AutoBackupProblem.failed);
      expect(again.autoBackup.running, isFalse);
      expect(scratch.existsSync(), isFalse);
      now = now.add(const Duration(hours: 5));
      expect(await opened(again), isTrue);
      expect(again.autoBackup.problem, isNull);
    });
  });

  test('switching it off forgets the password and leaves the files', () {
    return timed(() async {
      final state = await set();
      expect(await password(), _password);
      // Not where a phone's own backup would take it along.
      final prefs = await SharedPreferences.getInstance();
      for (final key in prefs.getKeys()) {
        expect('${prefs.get(key)}', isNot(contains(_password)), reason: key);
      }
      await state.autoBackup.turnOff();
      expect(state.autoBackup.active, isFalse);
      expect(await password(), isNull);
      expect(files(), hasLength(1));
      expect(folders.released, [target.path]);
      now = now.add(const Duration(days: 20));
      expect(await opened(state), isFalse);
      expect(state.localBackupDue, isFalse);
      now = now.add(const Duration(days: 11));
      expect(state.localBackupDue, isTrue);
      // The key of the data is still there.
      await state.debugClose();
      final again = await started();
      expect(again.engine!.record(Collections.notes, 'n1'), isNotNull);
    });
  });

  test('switched off or changed while one is under way', () async {
    await timed(() async {
      final state = await set();
      // On its way into the folder.
      final reached = Completer<void>();
      final go = Completer<void>();
      addTearDown(() {
        if (!go.isCompleted) go.complete();
      });
      folders.onWrite = (_, _, _) {
        if (!reached.isCompleted) reached.complete();
        return go.future;
      };
      final running = state.autoBackup.run();
      await reached.future.timeout(const Duration(seconds: 20));
      await state.autoBackup.changePassword('ganz anders');
      go.complete();
      expect(await running, isFalse);
      folders.onWrite = null;
      expect(await state.autoBackup.run(), isTrue);
      // The one stopped half-way is gone, the new one opens with the new
      // password, the old one still with its own.
      expect(files(), hasLength(2));
      String made({required bool second}) => p.join(
        target.path,
        files().singleWhere((f) => f.contains('-2.famio') == second),
      );
      LocalBackup.check(made(second: true), 'ganz anders');
      LocalBackup.check(made(second: false), _password);

      final other = state.autoBackup.run();
      await state.autoBackup.turnOff();
      expect(await other, isFalse);
      expect(files(), hasLength(2));
      expect(state.autoBackup.running, isFalse);
      expect(state.autoBackup.active, isFalse);
      final prefs = await SharedPreferences.getInstance();
      expect(
        prefs.getKeys().where((k) => k.startsWith('local.autoBackup')),
        isEmpty,
      );
    });
  });

  test('"Alle Daten löschen" ends it and leaves the files', () async {
    await timed(() async {
      final state = await set();
      final first = files().single;
      // Even while one reads the databases that are deleted.
      final running = state.autoBackup.run();
      final me = state.me!.id;
      await state.resetLocal();
      expect(await running, isFalse);
      expect(state.autoBackup.active, isFalse);
      expect(await password(), isNull);
      expect(files(), [first]);
      expect(
        File(
          p.join(support.path, WaitingChanges.databaseName(me)),
        ).existsSync(),
        isFalse,
      );

      // Set up anew in the same folder: the old data's backup is not this
      // one's to push out.
      await state.startLocal(displayName: 'Marie');
      await state.autoBackup.turnOn(chosen(), _password);
      for (var i = 0; i < 4; i++) {
        expect(await state.autoBackup.run(), isTrue);
      }
      expect(files(), hasLength(4));
      expect(files(), contains(first));
    });
  });

  test('data that did not open does not push out its backups', () async {
    await timed(() async {
      final state = await set();
      final good = files().single;
      final database = File(
        p.join(support.path, WaitingChanges.databaseName(state.me!.id)),
      );
      await state.debugClose();
      for (final suffix in const ['-wal', '-shm']) {
        final part = File('${database.path}$suffix');
        if (part.existsSync()) part.deleteSync();
      }
      database.writeAsBytesSync(List.filled(8192, 7));
      final again = await started();
      expect(again.localDataSetAside, isTrue);
      expect(again.autoBackup.active, isTrue);
      for (var i = 0; i < 4; i++) {
        expect(await again.autoBackup.run(), isTrue);
      }
      expect(files(), hasLength(4));
      expect(files(), contains(good));
    });
  });

  test('restoring keeps the setting, and waits for the databases', () async {
    await timed(() async {
      final state = await set();
      final backup = p.join(target.path, files().single);
      state.engine!.put(Collections.notes, 'n2', {'title': 'Danach'});
      final running = state.autoBackup.run();
      await state.restoreLocalBackup(backup, _password);
      expect(await running, isFalse);
      expect(state.engine!.record(Collections.notes, 'n2'), isNull);
      expect(state.autoBackup.active, isTrue);
      expect(state.autoBackup.folderName, 'Sicherungen');
      expect(state.autoBackup.problem, isNull);
      expect(await state.autoBackup.run(), isTrue);
    });
  });

  test('an older backup restored does not push out the newer data', () async {
    await timed(() async {
      final state = await set();
      final old = p.join(root.path, 'alt.famiobackup');
      File(p.join(target.path, files().single)).copySync(old);
      state.engine!.put(Collections.notes, 'n2', {'title': 'Danach'});
      now = now.add(const Duration(days: 7));
      expect(await state.autoBackup.run(), isTrue);
      final before = files();
      // By mistake.
      await state.restoreLocalBackup(old, _password);
      expect(state.engine!.record(Collections.notes, 'n2'), isNull);
      for (var i = 0; i < 5; i++) {
        now = now.add(const Duration(days: 7));
        expect(await state.autoBackup.run(), isTrue);
      }
      expect(files(), containsAll(before));
      expect(files(), hasLength(before.length + 3));
      await state.restoreLocalBackup(
        p.join(target.path, before.last),
        _password,
      );
      expect(state.engine!.record(Collections.notes, 'n2'), isNotNull);
    });
  });

  test('the folder is given back once nothing is on its way there', () async {
    await timed(() async {
      final state = await set();
      final reached = Completer<void>();
      final go = Completer<void>();
      addTearDown(() {
        if (!go.isCompleted) go.complete();
      });
      folders.onWrite = (_, _, _) {
        if (!reached.isCompleted) reached.complete();
        return go.future;
      };
      final running = state.autoBackup.run();
      await reached.future.timeout(const Duration(seconds: 20));
      final other = Directory(p.join(root.path, 'Neu'))..createSync();
      await state.autoBackup.changeFolder(chosen(other));
      expect(folders.released, isEmpty);
      go.complete();
      expect(await running, isFalse);
      folders.onWrite = null;
      await Future<void>.delayed(Duration.zero);
      expect(folders.released, [target.path]);
      expect(files(), hasLength(1));
      expect(await state.autoBackup.run(), isTrue);

      // Switched off and on again for the same one: it is still needed.
      final again = state.autoBackup.run();
      await state.autoBackup.turnOff();
      await state.autoBackup.turnOn(chosen(other), _password);
      await again;
      await state.autoBackup.run();
      expect(folders.released, [target.path]);
    });
  });

  test('without its password on this device it asks for it', () async {
    // An iPhone set up from another's backup: the preferences came along,
    // the keychain entry did not.
    await timed(() async {
      final state = await set();
      final mark = files().single;
      await state.vault.write(AutoBackup.passwordEntry, null);
      await state.vault.write(AutoBackup.deviceEntry, null);
      now = now.add(const Duration(days: 15));
      expect(await opened(state), isFalse);
      expect(state.autoBackup.problem, AutoBackupProblem.password);
      expect(state.localBackupDue, isTrue);
      await state.autoBackup.changePassword('neues Passwort');
      expect(await state.autoBackup.run(), isTrue);
      // With a mark of its own: the other phone's stay.
      expect(files(), hasLength(2));
      expect(files().last.substring(22, 28), isNot(mark.substring(22, 28)));
      expect(state.localBackupDue, isFalse);
    });
  });

  test('not on a computer without a keyring', () async {
    await timed(() async {
      final state = await started();
      await state.startLocal(displayName: 'Marie');
      expect(state.autoBackup.available, isTrue);
      final keyring = state.vault;
      state.vault = _Insecure(keyring);
      expect(state.autoBackup.available, isFalse);
      await expectLater(
        state.autoBackup.turnOn(chosen(), _password),
        throwsStateError,
      );
      expect(files(), isEmpty);
      state.vault = keyring;
    });
  });

  test('a keystore that keeps the password: still on, or off for good', () {
    return timed(() async {
      final state = await set();
      final keystore = state.vault;
      state.vault = _Stuck(keystore);
      await expectLater(state.autoBackup.turnOff(), throwsStateError);
      expect(state.autoBackup.active, isTrue);
      expect(await state.autoBackup.run(), isTrue);
      // Without the data there is nothing to back up any more.
      await state.resetLocal();
      expect(state.autoBackup.active, isFalse);
      expect(state.signedIn, isFalse);
      state.vault = keystore;
    });
  });

  test('two secrets written at once are both kept', () async {
    final vault = await SecureVault.open(await SharedPreferences.getInstance());
    await Future.wait([
      vault.write('one', '1'),
      vault.write('two', '2'),
      vault.write('one', null),
      vault.write('three', '3'),
    ]);
    final again = await SecureVault.open(await SharedPreferences.getInstance());
    expect(await again.read('one'), isNull);
    expect(await again.read('two'), '2');
    expect(await again.read('three'), '3');
  });

  group('names', () {
    final names = AutoBackupNames('a1b2c3');
    String own(String day, [int n = 1]) =>
        'famio-auto-$day-a1b2c3${n == 1 ? '' : '-$n'}.famiobackup';

    test('a new one never takes a name that is there', () {
      final day = DateTime(2026, 3, 9, 23, 59);
      expect(names.next(day, []), own('2026-03-09'));
      expect(
        names.next(day, [
          own('2026-03-09'),
          '${own('2026-03-09', 2)}$partialSuffix',
        ]),
        own('2026-03-09', 3),
      );
    });

    test('those checked count before a date in the name', () {
      // Made while the clock was ten years ahead: the oldest all the same.
      final ahead = own('2036-01-01');
      final checked = [ahead, own('2026-01-01'), own('2026-01-08')];
      final made = own('2026-01-15');
      final (:keep, :drop) = names.settle(
        [...checked, made],
        [...checked, made],
      );
      expect(drop, [ahead]);
      expect(keep, {own('2026-01-01'), own('2026-01-08'), made});
    });

    test('of others of its own the newest fill up the three', () {
      final made = own('2026-02-01');
      final (:keep, :drop) = names.settle(
        [own('2026-01-09'), own('2026-01-25', 2), own('2026-01-25', 10), made],
        [made],
      );
      expect(keep, {made, own('2026-01-25', 10), own('2026-01-25', 2)});
      expect(drop, [own('2026-01-09')]);
    });
  });
}

/// A keystore that reads, but does not write.
class _Stuck implements SecureVault {
  _Stuck(this._vault);

  final SecureVault _vault;

  @override
  bool get secure => true;

  @override
  Future<String?> read(String key) => _vault.read(key);

  @override
  Future<String> deviceKey() => _vault.deviceKey();

  @override
  Future<void> write(String key, String? value) async =>
      throw StateError('locked');

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// The preferences of a Linux computer without a keyring.
class _Insecure implements SecureVault {
  _Insecure(this._vault);

  final SecureVault _vault;

  @override
  bool get secure => false;

  @override
  Future<String?> read(String key) => _vault.read(key);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
