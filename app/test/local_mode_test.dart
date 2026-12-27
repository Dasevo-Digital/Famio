// Famio without a server (#635): started from the sign-in page, everything
// stays on the device, survives a restart, goes into a backup with a
// password and comes back from it; signing out (which would delete it all)
// is not offered, "Alle Daten löschen" is.
import 'dart:async';
import 'dart:io';

import 'package:famio/src/app.dart';
import 'package:famio/src/app_state.dart';
import 'package:famio/src/data/country.dart';
import 'package:famio/src/data/family_data.dart';
import 'package:famio/src/data/family_extras.dart';
import 'package:famio/src/data/waiting_changes.dart';
import 'package:famio/src/screens/local_mode_screens.dart';
import 'package:famio/src/screens/settings_screen.dart';
import 'package:famio_client/famio_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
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

  // The prepared copy was gone when it was to be put in place: the data of
  // this device was deleted all the same and the restore reported success
  // (#641).
  test('a prepared backup that is gone keeps what is here (#641)', () async {
    final state = await started();
    await state.startLocal(displayName: 'Marie');
    state.engine!.put(Collections.notes, 'n1', {'title': 'In der Sicherung'});
    final backup = '${dir.path}/sicherung.${LocalBackup.extension}';
    await state.writeLocalBackup(backup, 'sehr geheim');
    state.engine!.put(Collections.notes, 'n2', {'title': 'Danach'});
    final prepared = await state.prepareLocalRestore(backup, 'sehr geheim');
    deleteDeviceDatabase(
      dir.path,
      '${WaitingChanges.databaseName(state.me!.id)}.restoring',
    );
    await expectLater(state.finishLocalRestore(prepared), throwsA(anything));
    expect(state.localMode, isTrue);
    expect(state.engine!.record(Collections.notes, 'n2'), isNotNull);
    expect(state.engine!.record(Collections.notes, 'n1'), isNotNull);
  });

  group('a restore that stops half-way puts back what was here (#641)', () {
    late AppState state;
    late String backup;
    setUp(() async {
      state = await started();
      await state.startLocal(displayName: 'Marie');
      state.engine!.put(Collections.notes, 'n1', {'title': 'Gesichert'});
      await state.setLocalCountry(FamilyCountry.at);
      backup = '${dir.path}/sicherung.${LocalBackup.extension}';
      await state.writeLocalBackup(backup, 'sehr geheim');
      await state.setLocalCountry(FamilyCountry.de);
      state.engine!.put(Collections.notes, 'n2', {'title': 'Danach'});
    });
    tearDown(() => AppState.debugRestoreStep = null);

    void expectAsBefore(AppState s) {
      expect(s.localMode, isTrue);
      expect(s.engine!.record(Collections.notes, 'n2'), isNotNull);
      expect(familyCountry, FamilyCountry.de);
      expect(
        dir.listSync().where(
          (f) =>
              f.path.contains('.before-restore') ||
              f.path.contains('.restoring') ||
              f.path.endsWith('local-restore.json'),
        ),
        isEmpty,
      );
    }

    test('an error after putting the backup in place', () async {
      AppState.debugRestoreStep = (step) async {
        if (step == 'movedIn') throw StateError('test');
      };
      await expectLater(
        state.restoreLocalBackup(backup, 'sehr geheim'),
        throwsA(isA<StateError>()),
      );
      expectAsBefore(state);
    });

    for (final step in const ['aside', 'movedAside', 'movedIn']) {
      test('the app stops at "$step"', () async {
        final reached = Completer<void>();
        AppState.debugRestoreStep = (s) {
          if (s != step) return Future<void>.value();
          reached.complete();
          return Completer<void>().future;
        };
        unawaited(state.restoreLocalBackup(backup, 'sehr geheim'));
        await reached.future.timeout(const Duration(seconds: 10));
        AppState.debugRestoreStep = null;
        familyCountry = FamilyCountry.at;
        expectAsBefore(await started());
      });
    }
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

  // What still asked for a server (#702).
  group('without a server', () {
    testWidgets('the weather asks for home on the spot', (tester) async {
      tester.view.physicalSize = const Size(1400, 2600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({
        'language': 'de',
        'tour.offered': true,
      });
      final state = (await tester.runAsync(() async {
        final state = await started();
        await state.startLocal(displayName: 'Marie');
        return state;
      }))!;
      final engine = state.engine!;
      await tester.pumpWidget(FamioApp(state: state));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Wetter einschalten'));
      await tester.pumpAndSettle();
      // Not the way to an area that is not there.
      expect(find.textContaining('Standort → Orte'), findsNothing);
      await tester.tap(find.text('Zuhause festlegen'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(TextField, 'Zuhause'), findsOneWidget);
      // Nobody arrives anywhere without a server.
      expect(find.text('Meine Position'), findsNothing);
      expect(find.byType(Slider), findsNothing);
      expect(find.byType(SwitchListTile), findsNothing);
      await tester.tap(find.byType(FlutterMap));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text('Speichern'));
      await tester.pumpAndSettle();
      final home = engine.places.single;
      expect(home.name, 'Zuhause');
      expect(home.notifyMemberIds, isEmpty);
      expect(find.text('Zuhause festlegen'), findsNothing);
      await tester.pump(const Duration(seconds: 5));
    });

    test('children keep their own ticks and points in a routine', () async {
      final state = await started();
      await state.startLocal(displayName: 'Marie');
      final e = state.engine!;
      const mia = FamilyMember(
        id: 'local-3f2a9c10-1111-4111-8111-111111111111',
        username: 'mia',
        displayName: 'Mia',
        role: MemberRole.child,
      );
      const ben = FamilyMember(
        id: 'local-3fb7d2e4-2222-4222-8222-222222222222',
        username: 'ben',
        displayName: 'Ben',
        role: MemberRole.child,
      );
      state
        ..saveLocalMember(mia)
        ..saveLocalMember(ben);
      const routine = Routine(
        id: 'morgens',
        title: 'Morgenroutine',
        points: 2,
        steps: [RoutineStep(id: 's1', title: 'Zähne putzen')],
      );
      e.saveRoutine(routine);
      final day = DateTime(2026, 12, 27);
      e.toggleRoutineStep(routine, day, mia.id, 's1');
      expect(e.routineRun(routine, day, mia.id).done, {'s1'});
      expect(e.routineRun(routine, day, ben.id).done, isEmpty);
      e.toggleRoutineStep(routine, day, ben.id, 's1');
      expect(e.routineRun(routine, day, mia.id).done, {'s1'});
      expect((e.pointBalance(mia.id), e.pointBalance(ben.id)), (2, 2));

      // Ticked before the update, on the same day: still ticked, taken
      // back with its points, and nobody else's.
      final next = DateTime(2026, 12, 28);
      final old = Routine.idBefore(routine.runId(next, mia.id), mia.id);
      final oldPoints = Routine.idBefore(
        routine.pointsId(next, mia.id),
        mia.id,
      );
      expect(old, 'rr-morgens-2026-12-28-local-3f');
      e
        ..put(
          Collections.routineRuns,
          old,
          RoutineRun(
            id: old,
            routineId: routine.id,
            memberId: mia.id,
            day: next,
            done: const {'s1'},
          ).toData(),
        )
        ..savePointEntry(
          PointEntry(
            id: oldPoints,
            memberId: mia.id,
            points: 2,
            title: 'Morgenroutine',
            kind: PointKind.routine,
            at: next,
          ),
        );
      expect(e.pointBalance(mia.id), 4);
      expect(e.routineRun(routine, next, mia.id).done, {'s1'});
      expect(e.routineRun(routine, next, ben.id).done, isEmpty);
      e.toggleRoutineStep(routine, next, mia.id, 's1');
      expect(e.routineRun(routine, next, mia.id).done, isEmpty);
      expect(e.pointBalance(mia.id), 2);
    });
  });
}
