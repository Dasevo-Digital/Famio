// What names the databases of this device, and what becomes of the data of
// Famio without a server when a server's account signs in:
//
// - an id out of a backup or a server's answer never leads out of the app's
//   folder (#647);
// - the data without a server stays findable, opens again and can be
//   deleted, also when a server's account signed in since, and also what an
//   earlier version lost sight of (#641);
// - a device set up from a backup of the device, which leaves the data out,
//   says so instead of starting empty (#641).
import 'dart:convert';
import 'dart:io';

import 'package:famio/src/app.dart';
import 'package:famio/src/app_state.dart';
import 'package:famio/src/data/country.dart';
import 'package:famio/src/data/device_databases.dart';
import 'package:famio/src/data/waiting_changes.dart';
import 'package:famio/src/screens/connect_screen.dart';
import 'package:famio/src/screens/local_mode_screens.dart';
import 'package:famio_client/famio_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

const _password = 'sehr geheim';

/// A server on loopback that signs anybody in as [member].
Future<HttpServer> _server(Map<String, Object?> member) async {
  final http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  http.listen((request) async {
    await request.drain<void>();
    final response = request.response..headers.contentType = ContentType.json;
    final path = request.uri.path;
    if (path.endsWith('api/auth/login')) {
      response.write(jsonEncode({'token': 'session', 'member': member}));
    } else if (path.endsWith('api/sync')) {
      response.write(
        jsonEncode({
          'rev': 1,
          'serverTime': DateTime.now().millisecondsSinceEpoch,
          'changes': const <Object>[],
        }),
      );
    } else if (path.endsWith('api/members')) {
      response.write(jsonEncode([member]));
    } else if (path.endsWith('api/auth/logout')) {
      response.write('{}');
    } else {
      response
        ..statusCode = 404
        ..write(jsonEncode({'error': 'not_found', 'message': 'Fehlt'}));
    }
    await response.close();
  });
  return http;
}

const _mama = {'id': 'm1', 'username': 'mama', 'displayName': 'Mama'};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => initializeDateFormatting('de'));

  // The app's folder is [support]; whatever is beside it belongs to others.
  late Directory root, support;
  final states = <AppState>[];
  setUp(() {
    // The binding answers every request itself otherwise.
    HttpOverrides.global = null;
    root = Directory.systemTemp.createTempSync('famio_kept_');
    support = Directory(p.join(root.path, 'support'))..createSync();
    AppState.debugSupportDir = support.path;
    SharedPreferences.setMockInitialValues({'language': 'de'});
    FlutterSecureStorage.setMockInitialValues({});
    familyCountry = FamilyCountry.de;
  });
  tearDown(() async {
    for (final state in states) {
      await state.debugClose();
    }
    states.clear();
    AppState.debugSupportDir = null;
    root.deleteSync(recursive: true);
  });

  Future<AppState> started() async {
    final state = AppState();
    states.add(state);
    await state.init();
    return state;
  }

  Future<void> signIn(AppState state, HttpServer server) => state.signIn(
    ResolvedServer(
      'http://127.0.0.1:${server.port}/',
      const ServerInfo(version: '2.0.73', setupRequired: false),
    ),
    'mama',
    'geheim',
  );

  Future<HttpServer> server([Map<String, Object?> member = _mama]) async {
    final http = await _server(member);
    addTearDown(() => http.close(force: true));
    return http;
  }

  /// Everything below [root], with the contents of small files.
  Map<String, String> tree(Directory of) => {
    for (final entry in of.listSync(recursive: true))
      p.relative(entry.path, from: root.path): entry is File
          ? base64Encode(entry.readAsBytesSync())
          : 'folder',
  };

  Iterable<String> names() =>
      support.listSync().map((entry) => p.basename(entry.path));

  File records(String id) =>
      File(p.join(support.path, DeviceDatabases.records(id)));

  /// The files of [id] do not open at the next start.
  void breakFiles(String id) {
    final path = p.join(support.path, DeviceDatabases.files(id));
    for (final suffix in const ['', '-wal', '-shm']) {
      final part = File('$path$suffix');
      if (part.existsSync()) part.deleteSync();
    }
    Directory(path).createSync();
  }

  void repairFiles(String id) =>
      Directory(p.join(support.path, DeviceDatabases.files(id))).deleteSync();

  group('the id in the name of a database (#647)', () {
    test('only one that stays in the folder', () {
      for (final id in const [
        '',
        '.',
        '..',
        'open/../../target',
        r'open\..\..\target',
        'c:target',
        'a.db',
        'a\nb',
        'a ',
        'ä',
      ]) {
        expect(DeviceDatabases.isAccountId(id), isFalse, reason: id);
        expect(DeviceDatabases.isLocalId(id), isFalse, reason: id);
        expect(() => DeviceDatabases.records(id), throwsFormatException);
        expect(() => DeviceDatabases.files(id), throwsFormatException);
      }
      expect(DeviceDatabases.isAccountId('a' * 65), isFalse);
      expect(DeviceDatabases.isAccountId(newId()), isTrue);

      final local = DeviceDatabases.newLocalId();
      expect(DeviceDatabases.isLocalId(local), isTrue);
      expect(DeviceDatabases.isLocalId('local-x/../../y'), isFalse);
      expect(DeviceDatabases.isLocalId('$local/../y'), isFalse);
      expect(DeviceDatabases.isLocalId(newId()), isFalse);
      // A server names none of the profiles without one, however written:
      // macOS and Windows ignore the case of a file name.
      expect(DeviceDatabases.isAccountId(local), isFalse);
      expect(DeviceDatabases.isAccountId(local.toUpperCase()), isFalse);
      expect(DeviceDatabases.records(local), 'famio_$local.db');
    });

    /// A backup whose profile has the id [id].
    Future<String> backupOf(String id) async {
      final source = Directory(p.join(root.path, 'source'))..createSync();
      final store = LocalStore.open(
        p.join(source.path, 's.db'),
        hexKey: 'ab' * 32,
      );
      final files = FileCache.open(
        p.join(source.path, 'f.db'),
        FamioApiClient.local(),
        hexKey: 'ab' * 32,
        tempDir: p.join(source.path, 'temp'),
        local: true,
      );
      store.put(
        const SyncRecord(
          collection: Collections.notes,
          id: 'n1',
          updatedAt: 1,
          data: {'title': 'Gesichert'},
        ),
        dirty: true,
      );
      final path = p.join(root.path, 'sicherung.${LocalBackup.extension}');
      await LocalBackup.write(
        path: path,
        password: _password,
        store: store,
        files: files,
        settings: {
          'me': jsonEncode({'id': id, 'username': 'x', 'displayName': 'X'}),
        },
      );
      store.close();
      files.close();
      source.deleteSync(recursive: true);
      return path;
    }

    for (final id in const [
      'open/../../target',
      'local-open/../../target',
      // Would not open again after a restart.
      'fremd',
    ]) {
      test('a backup with the profile "$id" changes nothing', () async {
        // With the folders the way out leads through, as Windows needs none.
        for (final name in const ['famio_open', 'files_open']) {
          Directory(p.join(support.path, name)).createSync();
        }
        final backup = await backupOf(id);
        for (final name in const [
          'target.db',
          'target.db-wal',
          'target.db.restoring',
          'target.db.before-restore',
        ]) {
          File(p.join(root.path, name)).writeAsStringSync('Von jemand anderem');
        }
        final state = await started();
        final before = tree(root);
        await expectLater(
          state.prepareLocalRestore(backup, _password),
          throwsA(
            isA<LocalBackupError>().having(
              (e) => e.reason,
              'reason',
              const LocalBackupError.notABackup().reason,
            ),
          ),
        );
        expect(tree(root), before);
        expect(state.signedIn, isFalse);
        expect(state.hasLocalData, isFalse);
      });
    }

    test('a backup of Famio still comes back', () async {
      final backup = await backupOf(DeviceDatabases.newLocalId());
      final state = await started();
      await state.restoreLocalBackup(backup, _password);
      expect(state.engine!.record(Collections.notes, 'n1'), isNotNull);
      await state.debugClose();
      final again = await started();
      expect(again.engine!.record(Collections.notes, 'n1'), isNotNull);
    });

    for (final id in const ['open/../../target', 'local-x', '..']) {
      test('a server that calls its account "$id" is refused', () async {
        for (final name in const ['famio_open', 'files_open']) {
          Directory(p.join(support.path, name)).createSync();
        }
        Directory(p.join(root.path, 'target')).createSync();
        File(
          p.join(root.path, 'target', 'brief.txt'),
        ).writeAsStringSync('Von jemand anderem');
        File(
          p.join(root.path, 'target.db'),
        ).writeAsStringSync('Von jemand anderem');
        final http = await server({..._mama, 'id': id});
        final state = await started();
        final before = tree(root);
        await expectLater(
          signIn(state, http),
          throwsA(
            isA<ApiError>().having((e) => e.code, 'code', 'invalid_response'),
          ),
        );
        expect(tree(root), before);
        expect(state.signedIn, isFalse);
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getString('me'), isNull);
      });
    }
  });

  group('the data without a server after signing in to one (#641)', () {
    /// Famio without a server with one note that does not open any more;
    /// returns the id of its profile.
    Future<(AppState, String)> notOpened({String? backup}) async {
      final first = await started();
      await first.startLocal(displayName: 'Marie');
      final id = first.me!.id;
      first.engine!.put(Collections.notes, 'n1', {'title': 'Nur hier'});
      if (backup != null) await first.writeLocalBackup(backup, _password);
      await first.debugClose();
      breakFiles(id);
      final state = await started();
      expect(state.signedIn, isFalse);
      expect(state.notice, startsWith('Die Daten auf diesem Gerät ließen'));
      expect(state.hasLocalData, isTrue);
      return (state, id);
    }

    test('stays, and opens again after signing out', () async {
      final (state, id) = await notOpened();
      // A copy set aside is the only one there is.
      final aside = File('${records(id).path}.unreadable')
        ..writeAsStringSync('Nicht lesbar')
        ..setLastModifiedSync(
          DateTime.now().subtract(setAsideKeptFor + const Duration(days: 1)),
        );
      // One of a server's account goes when another one signs in.
      final other = File('${records('papa').path}.unreadable')
        ..writeAsStringSync('Nicht lesbar');
      await signIn(state, await server());
      expect(state.localMode, isFalse);
      expect(state.me!.id, 'm1');
      expect(state.hasLocalData, isTrue);
      expect(aside.existsSync(), isTrue);
      expect(other.existsSync(), isFalse);

      // Also after a restart, which opens the server's account.
      await state.debugClose();
      final again = await started();
      expect(again.me!.id, 'm1');
      expect(again.hasLocalData, isTrue);
      await again.signOut();
      expect(again.signedIn, isFalse);
      expect(again.hasLocalData, isTrue);

      repairFiles(id);
      await again.openLocalData();
      expect(again.localMode, isTrue);
      expect(again.me!.id, id);
      expect(again.me!.displayName, 'Marie');
      expect(again.engine!.record(Collections.notes, 'n1'), isNotNull);
    });

    test('opens again behind the app lock', () async {
      final (state, id) = await notOpened();
      repairFiles(id);
      await signIn(state, await server());
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('appLock.enabled', true);
      await state.signOut();
      expect(state.lock.locked, isFalse);
      // The sign-in page asks for nothing: the device's unlock does.
      await state.openLocalData();
      expect(state.lock.locked, isTrue);

      // Whoever sets Famio up anew sees nothing of anyone.
      await state.resetLocal();
      await state.startLocal(displayName: 'Paul');
      expect(state.lock.locked, isFalse);
    });

    test('goes on request, the account signed in stays', () async {
      final (state, id) = await notOpened();
      repairFiles(id);
      File('${records(id).path}.unreadable').writeAsStringSync('x');
      await signIn(state, await server());
      state.engine!.put(Collections.notes, 'n2', {'title': 'Vom Server'});
      await state.resetLocal();
      expect(names().where(DeviceDatabases.isLocal), isEmpty);
      expect(state.hasLocalData, isFalse);
      expect(state.me!.id, 'm1');
      expect(state.engine!.record(Collections.notes, 'n2'), isNotNull);

      await state.debugClose();
      final again = await started();
      expect(again.me!.id, 'm1');
      expect(again.engine!.record(Collections.notes, 'n2'), isNotNull);
      expect(again.hasLocalData, isFalse);
    });

    test('can be deleted when it does not open', () async {
      final (state, id) = await notOpened();
      repairFiles(id);
      await state.resetLocal();
      expect(names().where(DeviceDatabases.isLocal), isEmpty);
      final again = await started();
      expect(again.signedIn, isFalse);
      expect(again.hasLocalData, isFalse);
      expect(again.localDataMissing, isFalse);
      expect(again.notice, isNull);
    });

    test('is found although an earlier version lost sight of it', () async {
      final (state, id) = await notOpened();
      repairFiles(id);
      await state.debugClose();
      // As 2.0.72 left it: the server's account took the profile over.
      SharedPreferences.setMockInitialValues({
        'language': 'de',
        'me': jsonEncode(_mama),
      });
      final again = await started();
      expect(again.signedIn, isFalse);
      // Looked for beside the start.
      for (var i = 0; i < 200 && !again.hasLocalData; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(again.hasLocalData, isTrue);
      await again.openLocalData();
      expect(again.me!.id, id);
      // The name comes from the data.
      expect(again.me!.displayName, 'Marie');
      expect(again.engine!.record(Collections.notes, 'n1'), isNotNull);
      await again.debugClose();
      expect((await started()).me!.displayName, 'Marie');
    });

    test('a backup of another profile replaces all of it', () async {
      final backup = p.join(root.path, 'sicherung.${LocalBackup.extension}');
      final (state, id) = await notOpened(backup: backup);
      repairFiles(id);
      await state.resetLocal();
      // Another profile, whose data does not open.
      await state.startLocal(displayName: 'Paul');
      final other = state.me!.id;
      expect(other, isNot(id));
      await state.debugClose();
      breakFiles(other);
      final again = await started();
      expect(again.signedIn, isFalse);
      repairFiles(other);

      // A restore that fails leaves everything, and starts nothing.
      AppState.debugRestoreStep = (step) async {
        if (step == 'movedIn') throw StateError('test');
      };
      addTearDown(() => AppState.debugRestoreStep = null);
      await expectLater(
        again.restoreLocalBackup(backup, _password),
        throwsStateError,
      );
      expect(again.signedIn, isFalse);
      expect(again.hasLocalData, isTrue);
      expect(DeviceDatabases.localIds(support.path), [other]);

      AppState.debugRestoreStep = null;
      await again.restoreLocalBackup(backup, _password);
      expect(again.me!.id, id);
      expect(again.engine!.record(Collections.notes, 'n1'), isNotNull);
      expect(names().where((n) => n.contains(other)), isEmpty);
      await again.resetLocal();
      expect(names().where(DeviceDatabases.isLocal), isEmpty);
    });
  });

  group('a device set up without the data (#641)', () {
    /// The preferences of Famio without a server, as a backup of the device
    /// has them; its databases are left out.
    Future<String> moved() async {
      final old = await started();
      await old.startLocal(displayName: 'Marie');
      old.engine!.put(Collections.notes, 'n1', {'title': 'Nur dort'});
      final backup = p.join(root.path, 'sicherung.${LocalBackup.extension}');
      await old.writeLocalBackup(backup, _password);
      await old.markLocalBackupSaved();
      await old.debugClose();
      for (final entry in support.listSync()) {
        if (entry is File) entry.deleteSync();
      }
      return backup;
    }

    test('says so at every start, until a backup is restored', () async {
      final backup = await moved();
      for (var start = 0; start < 2; start++) {
        final state = await started();
        expect(state.signedIn, isFalse);
        expect(state.localDataMissing, isTrue);
        expect(state.hasLocalData, isFalse);
        // No empty database that would look like the family's data.
        expect(names(), isEmpty);
      }
      final state = states.last;
      await state.restoreLocalBackup(backup, _password);
      expect(state.localDataMissing, isFalse);
      expect(state.engine!.record(Collections.notes, 'n1'), isNotNull);
    });

    test('is over once Famio starts anew', () async {
      await moved();
      final state = await started();
      await state.startLocal(displayName: 'Paul');
      expect(state.me!.displayName, 'Paul');
      expect(state.localDataMissing, isFalse);
      // The last backup was one of the other data.
      expect(state.lastLocalBackup, isNull);
    });

    test('is over once hidden, or with a server', () async {
      await moved();
      final prefs = await SharedPreferences.getInstance();
      final state = await started();
      await signIn(state, await server());
      expect(state.localDataMissing, isFalse);
      expect(state.hasLocalData, isFalse);
      await state.signOut();
      expect((await started()).localDataMissing, isFalse);

      await prefs.setBool(AppState.localModeKey, true);
      await prefs.setString(
        AppState.localProfileKey,
        jsonEncode({..._mama, 'id': DeviceDatabases.newLocalId()}),
      );
      final again = await started();
      expect(again.localDataMissing, isTrue);
      await again.forgetMissingLocalData();
      expect(again.localDataMissing, isFalse);
      expect((await started()).localDataMissing, isFalse);
    });
  });

  group('on the sign-in page and in the settings (#641)', () {
    /// On a phone with large type, or a [wide] window.
    Future<void> show(
      WidgetTester tester,
      AppState state, {
      bool wide = false,
    }) async {
      tester.view.physicalSize = Size(wide ? 1000 : 390, 2400);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = wide ? 1 : 2;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpWidget(FamioApp(state: state));
      await tester.pumpAndSettle();
    }

    Future<void> until(WidgetTester tester, bool Function() done) async {
      for (var i = 0; i < 200 && !done(); i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      expect(done(), isTrue);
      await tester.pumpAndSettle();
    }

    /// Data of Famio without a server from before the server's account.
    Future<AppState> left() async {
      final first = await started();
      await first.startLocal(displayName: 'Marie');
      first.engine!.put(Collections.notes, 'n1', {'title': 'Nur hier'});
      await first.debugClose();
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(AppState.localModeKey);
      return started();
    }

    testWidgets('the data left opens without asking for a name', (
      tester,
    ) async {
      final state = (await tester.runAsync(left))!;
      await show(tester, state);
      expect(find.byType(ConnectScreen), findsOneWidget);
      expect(find.textContaining('liegen noch Daten'), findsOneWidget);
      expect(find.text('Sicherung wiederherstellen'), findsOneWidget);
      await tester.tap(find.text('Ohne Server starten'));
      await until(tester, () => state.signedIn);
      expect(find.byType(LocalStartScreen), findsNothing);
      expect(state.me!.displayName, 'Marie');
      expect(state.engine!.record(Collections.notes, 'n1'), isNotNull);
    });

    testWidgets('the data left goes after asking', (tester) async {
      final state = (await tester.runAsync(left))!;
      await show(tester, state);
      await tester.tap(find.text('Löschen …'));
      await tester.pumpAndSettle();
      expect(find.text('Daten von Famio ohne Server löschen?'), findsOneWidget);
      await tester.tap(find.text('Abbrechen'));
      await tester.pumpAndSettle();
      expect(state.hasLocalData, isTrue);
      await tester.tap(find.text('Löschen …'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Löschen'));
      await until(tester, () => !state.hasLocalData);
      expect(find.textContaining('liegen noch Daten'), findsNothing);
      expect(names().where(DeviceDatabases.isLocal), isEmpty);
    });

    testWidgets('a device without the data offers a backup', (tester) async {
      final state = (await tester.runAsync(() async {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setBool(AppState.localModeKey, true);
        await prefs.setString(
          'me',
          jsonEncode({..._mama, 'id': DeviceDatabases.newLocalId()}),
        );
        return started();
      }))!;
      await show(tester, state);
      expect(find.textContaining('Sicherung des Geräts'), findsOneWidget);
      expect(find.text('Sicherung wiederherstellen'), findsOneWidget);
      await tester.tap(find.text('Ausblenden'));
      await until(tester, () => !state.localDataMissing);
      expect(find.byType(LocalDataNote), findsNothing);
      expect(find.textContaining('Sicherung des Geräts'), findsNothing);
    });

    testWidgets('signed in to a server, the settings delete it', (
      tester,
    ) async {
      final http = (await tester.runAsync(server))!;
      final state = (await tester.runAsync(() async {
        final state = await left();
        await signIn(state, http);
        return state;
      }))!;
      await show(tester, state, wide: true);
      await tester.tap(find.text('Einstellungen').first);
      await tester.pumpAndSettle();
      final tile = find.text('Daten von Famio ohne Server');
      await tester.scrollUntilVisible(
        tile,
        300,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.tap(tile);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Löschen'));
      await until(tester, () => !state.hasLocalData);
      expect(tile, findsNothing);
      expect(state.signedIn, isTrue);
      expect(state.me!.id, 'm1');
      // Timers end with the session, that of the request for the server's
      // version with its time limit.
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(state.debugClose);
      await tester.pump(const Duration(seconds: 30));
    });
  });
}
