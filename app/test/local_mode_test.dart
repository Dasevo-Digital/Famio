// Famio without a server (#635): started from the sign-in page, everything
// stays on the device, survives a restart, goes into a backup with a
// password and comes back from it; signing out (which would delete it all)
// is not offered, "Alle Daten löschen" is.
import 'dart:io';

import 'package:famio/src/app.dart';
import 'package:famio/src/app_state.dart';
import 'package:famio/src/data/country.dart';
import 'package:famio/src/data/waiting_changes.dart';
import 'package:famio/src/screens/local_mode_screens.dart';
import 'package:famio/src/screens/settings_screen.dart';
import 'package:famio_client/famio_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUpAll(() => initializeDateFormatting('de'));

  late Directory dir;
  // Every state of a test, closed at its end: Windows deletes no open file.
  final states = <AppState>[];
  setUp(() {
    dir = Directory.systemTemp.createTempSync('famio_local_');
    AppState.debugSupportDir = dir.path;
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
    dir.deleteSync(recursive: true);
  });

  Future<AppState> started() async {
    final state = AppState();
    states.add(state);
    await state.init();
    return state;
  }

  test('starts without a server and opens again after a restart', () async {
    final state = await started();
    expect(state.signedIn, isFalse);
    await state.startLocal(displayName: '  Marie  ');
    expect(state.localMode, isTrue);
    expect(state.me!.name, 'Marie');
    expect(state.me!.id, startsWith('local-'));
    expect(state.engine!.members.map((m) => m.name), ['Marie']);
    expect(state.hiddenModules, containsAll(['chat', 'location']));
    expect(state.canSignOut, isFalse);
    expect(state.serverUrl, isNull);
    // Nothing to sign out of: it would delete everything.
    expect(await state.signOut(), isFalse);
    expect(state.signedIn, isTrue);

    state.engine!.put(Collections.notes, 'n1', {'title': 'Zahnarzt anrufen'});
    final photo = await state.files!.uploadBytes(
      bytes: [1, 2, 3],
      name: 'foto.jpg',
      mime: 'image/jpeg',
    );
    final unused = await state.files!.uploadBytes(
      bytes: [4],
      name: 'weg.jpg',
      mime: 'image/jpeg',
    );
    state.engine!.put(Collections.documents, 'd1', {
      'title': 'Foto',
      'file': photo.toJson(),
    });
    final me = state.me!.id;
    expect(
      File('${dir.path}/${WaitingChanges.databaseName(me)}').existsSync(),
      isTrue,
    );

    // A restart: the app opens the same data, without asking anything.
    await state.debugClose();
    final again = await started();
    expect(again.localMode, isTrue);
    expect(again.me!.id, me);
    expect(
      again.engine!.record(Collections.notes, 'n1')!.data['title'],
      'Zahnarzt anrufen',
    );
    expect(await again.files!.bytes(photo), [1, 2, 3]);
    // A file nothing refers to went at the start.
    expect(again.files!.stored(unused.id), isNull);
  });

  test('profiles of the family, without sign-ins', () async {
    final state = await started();
    await state.startLocal(displayName: 'Marie');
    const kid = FamilyMember(
      id: 'local-kid',
      username: 'lena',
      displayName: 'Lena',
      role: MemberRole.child,
    );
    state.saveLocalMember(kid);
    expect(state.engine!.members.map((m) => m.name), ['Marie', 'Lena']);
    state.saveLocalMember(
      FamilyMember(
        id: state.me!.id,
        username: state.me!.username,
        displayName: 'Mama',
        relation: 'Mama',
      ),
    );
    expect(state.me!.displayName, 'Mama');
    // Not the own one.
    state.removeLocalMember(state.me!.id);
    state.removeLocalMember(kid.id);
    expect(state.engine!.members.map((m) => m.displayName), ['Mama']);

    await state.debugClose();
    final again = await started();
    expect(again.me!.displayName, 'Mama');
    expect(again.engine!.members, hasLength(1));
  });

  test('a backup brings everything to a new device', () async {
    final state = await started();
    await state.startLocal(displayName: 'Marie');
    await state.setLocalCountry(FamilyCountry.at);
    state.engine!.put(Collections.notes, 'n1', {'title': 'Urlaub planen'});
    final scan = await state.files!.uploadBytes(
      bytes: List.generate(5000, (i) => i % 256),
      name: 'pass.pdf',
      mime: 'application/pdf',
    );
    state.engine!.put(Collections.documents, 'd1', {
      'title': 'Pass',
      'file': scan.toJson(),
    });
    expect(state.localBackupDue, isTrue);
    final backup = '${dir.path}/sicherung.${LocalBackup.extension}';
    await state.writeLocalBackup(backup, 'sehr geheim');
    // Written is not saved yet (the share sheet may be closed).
    expect(state.localBackupDue, isTrue);
    await state.markLocalBackupSaved();
    expect(state.localBackupDue, isFalse);
    expect(state.lastLocalBackup, isNotNull);

    // Everything goes from this device.
    final me = state.me!.id;
    await state.resetLocal();
    expect(state.signedIn, isFalse);
    expect(
      File('${dir.path}/${WaitingChanges.databaseName(me)}').existsSync(),
      isFalse,
    );
    expect((await started()).signedIn, isFalse);

    // A new device: the backup's password brings it all back.
    familyCountry = FamilyCountry.de;
    final fresh = await started();
    await expectLater(
      fresh.restoreLocalBackup(backup, 'falsch geraten'),
      throwsA(
        isA<LocalBackupError>().having(
          (e) => e.reason,
          'reason',
          'wrong_password',
        ),
      ),
    );
    expect(fresh.signedIn, isFalse);
    await fresh.restoreLocalBackup(backup, 'sehr geheim');
    expect(fresh.localMode, isTrue);
    expect(fresh.me!.id, me);
    expect(familyCountry, FamilyCountry.at);
    expect(
      fresh.engine!.record(Collections.notes, 'n1')!.data['title'],
      'Urlaub planen',
    );
    expect(await fresh.files!.bytes(scan), hasLength(5000));

    // Restoring over data that is there replaces it.
    fresh.engine!.put(Collections.notes, 'n2', {'title': 'Danach'});
    await fresh.restoreLocalBackup(backup, 'sehr geheim');
    expect(fresh.engine!.record(Collections.notes, 'n2'), isNull);
    expect(fresh.engine!.record(Collections.notes, 'n1'), isNotNull);
  });

  test('a restore that fails changes nothing here', () async {
    final state = await started();
    await state.startLocal(displayName: 'Marie');
    state.engine!.put(Collections.notes, 'n1', {'title': 'Bleibt'});
    final backup = '${dir.path}/sicherung.${LocalBackup.extension}';
    await state.writeLocalBackup(backup, 'sehr geheim');
    state.engine!.put(Collections.notes, 'n2', {
      'title': 'Neuer als die Sicherung',
    });
    final engine = state.engine;

    // Reading the backup fails half-way (here: no room for its copy).
    final me = state.me!.id;
    Directory(
      '${dir.path}/${WaitingChanges.databaseName(me)}.restoring',
    ).createSync();
    await expectLater(
      state.restoreLocalBackup(backup, 'sehr geheim'),
      throwsA(anything),
    );
    expect(state.engine, same(engine));
    expect(state.engine!.record(Collections.notes, 'n2'), isNotNull);
    Directory(
      '${dir.path}/${WaitingChanges.databaseName(me)}.restoring',
    ).deleteSync();

    // A wrong password neither.
    await expectLater(
      state.restoreLocalBackup(backup, 'falsch geraten'),
      throwsA(isA<LocalBackupError>()),
    );
    expect(state.engine!.record(Collections.notes, 'n2'), isNotNull);
    // Then it works, and the staging copies are gone.
    await state.restoreLocalBackup(backup, 'sehr geheim');
    expect(state.engine!.record(Collections.notes, 'n2'), isNull);
    expect(dir.listSync().where((f) => f.path.contains('.restoring')), isEmpty);
  });

  test('entries that did not open keep their files', () async {
    final state = await started();
    await state.startLocal(displayName: 'Marie');
    final photo = await state.files!.uploadBytes(
      bytes: [1, 2, 3],
      name: 'foto.jpg',
      mime: 'image/jpeg',
    );
    state.engine!.put(Collections.documents, 'd1', {
      'title': 'Foto',
      'file': photo.toJson(),
    });
    final database = File(
      '${dir.path}/${WaitingChanges.databaseName(state.me!.id)}',
    );
    // The entries are damaged: set aside, Famio starts empty ...
    await state.debugClose();
    for (final suffix in const ['-wal', '-shm']) {
      final part = File('${database.path}$suffix');
      if (part.existsSync()) part.deleteSync();
    }
    database.writeAsBytesSync(List.filled(8192, 7));
    final again = await started();
    expect(again.localMode, isTrue);
    expect(again.localDataSetAside, isTrue);
    expect(again.engine!.record(Collections.documents, 'd1'), isNull);
    // ... and no file went for looking unused.
    expect(again.files!.stored(photo.id), isNotNull);
  });

  test('a server account is never opened as Famio without a server', () async {
    SharedPreferences.setMockInitialValues({
      'language': 'de',
      AppState.localModeKey: true,
      'me': '{"id":"m1","username":"mama","displayName":"Mama"}',
    });
    final state = await started();
    expect(state.signedIn, isFalse);
    expect(state.hasLocalData, isFalse);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool(AppState.localModeKey), isNull);
  });

  testWidgets('from the sign-in page into Famio without a server', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1000, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final state = await tester.runAsync(started);
    await tester.pumpWidget(FamioApp(state: state!));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('Ohne Server starten'));
    await tester.tap(find.text('Ohne Server starten'));
    await tester.pumpAndSettle();
    expect(find.byType(LocalStartScreen), findsOneWidget);
    expect(find.textContaining('Nicht dabei: Chat'), findsOneWidget);

    // A name is needed.
    await tester.tap(find.text("Los geht's"));
    await tester.pumpAndSettle();
    expect(find.text('Bitte einen Namen eingeben'), findsOneWidget);

    await tester.enterText(find.byType(TextFormField), 'Marie');
    await tester.runAsync(() async {
      await tester.tap(find.text("Los geht's"));
      for (var i = 0; i < 100 && !state.signedIn; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    });
    await tester.pumpAndSettle();
    expect(state.localMode, isTrue);
    expect(find.byType(LocalStartScreen), findsNothing);
    // Without a server: no chat, a reminder to make a backup.
    expect(find.text('Chat'), findsNothing);
    expect(find.text('Zeit für eine Sicherung'), findsOneWidget);

    await tester.tap(find.text('Einstellungen').first);
    await tester.pumpAndSettle();
    expect(find.byType(SettingsScreen), findsOneWidget);
    expect(find.text('Famio ohne Server'), findsOneWidget);
    expect(find.text('Abmelden'), findsNothing);
    expect(find.text('Passwort ändern'), findsNothing);
    expect(find.text('Mein Konto löschen'), findsNothing);
    expect(find.text('Person hinzufügen'), findsOneWidget);

    await tester.tap(find.text('Famio ohne Server'));
    await tester.pumpAndSettle();
    expect(find.byType(LocalDataScreen), findsOneWidget);
    expect(find.text('Noch keine Sicherung'), findsOneWidget);
    expect(find.text('Alle Daten auf diesem Gerät löschen'), findsOneWidget);
  });
}
