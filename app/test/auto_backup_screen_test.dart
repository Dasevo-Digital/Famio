// "Automatisch sichern" under "Famio ohne Server" (#711): setting it up,
// what it tells, the hint on the start page when it does not get on, and
// all of it at twice the text size on a phone.
import 'dart:io';

import 'package:famio/src/app.dart';
import 'package:famio/src/app_state.dart';
import 'package:famio/src/data/auto_backup.dart';
import 'package:famio/src/data/country.dart';
import 'package:famio/src/platform/backup_folder.dart';
import 'package:famio/src/screens/local_mode_screens.dart';
import 'package:famio/src/secure_vault.dart';
import 'package:famio_client/famio_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

class _Folders extends PathBackupFolders {
  /// What the person chooses next.
  BackupFolder? choice;
  Object? failure;
  final released = <String>[];

  @override
  Future<BackupFolder?> pick({required String title}) async {
    if (failure case final failure?) throw failure;
    return choice;
  }

  @override
  Future<void> release(String token) async => released.add(token);
}

/// The app's own fonts: the test font is wider than any phone's.
Future<void> _loadFonts() async {
  for (final (family, assets) in [
    (
      'Nunito',
      [
        for (final w in [400, 600, 700, 800]) 'assets/fonts/Nunito-$w.ttf',
      ],
    ),
    (
      'Fredoka',
      ['assets/fonts/Fredoka-500.ttf', 'assets/fonts/Fredoka-600.ttf'],
    ),
    ('Lucide', ['assets/fonts/Lucide.ttf']),
  ]) {
    final loader = FontLoader(family);
    for (final asset in assets) {
      loader.addFont(rootBundle.load(asset));
    }
    await loader.load();
  }
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await initializeDateFormatting('de');
    await _loadFonts();
  });

  late Directory root, target;
  late _Folders folders;
  final states = <AppState>[];

  setUp(() {
    root = Directory.systemTemp.createTempSync('famio_auto_ui_');
    target = Directory(p.join(root.path, 'Sicherungen'))..createSync();
    AppState.debugSupportDir = (Directory(
      p.join(root.path, 'app'),
    )..createSync()).path;
    AutoBackup.debugFolders = folders = _Folders();
    SharedPreferences.setMockInitialValues({
      'language': 'de',
      'tour.offered': true,
    });
    FlutterSecureStorage.setMockInitialValues({});
    familyCountry = FamilyCountry.de;
  });
  tearDown(() async {
    for (final state in states) {
      await state.debugClose();
      if (state.autoBackup.running) await state.autoBackup.run();
    }
    states.clear();
    AppState.debugSupportDir = null;
    AutoBackup.debugFolders = null;
    root.deleteSync(recursive: true);
  });

  /// Famio without a server on a phone, on its page in the settings.
  Future<AppState> open(
    WidgetTester tester, {
    double scale = 1,
    bool page = true,
  }) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final state = (await tester.runAsync(() async {
      final state = AppState();
      states.add(state);
      await state.init();
      await state.startLocal(displayName: 'Marie');
      return state;
    }))!;
    await tester.pumpWidget(FamioApp(state: state));
    await tester.pumpAndSettle();
    if (page) {
      Navigator.of(
        tester.element(find.byType(LocalBackupBanner, skipOffstage: false)),
      ).push(MaterialPageRoute<void>(builder: (_) => const LocalDataScreen()));
      await tester.pumpAndSettle();
    }
    return state;
  }

  /// Waits for what the last tap began on the disk.
  Future<void> settle(WidgetTester tester, bool Function() done) async {
    for (var i = 0; i < 400 && !done(); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 10));
    }
    expect(done(), isTrue);
    await tester.pumpAndSettle();
  }

  /// [starts] a backup: then something turns until it is done (see
  /// [settle]).
  Future<void> tap(
    WidgetTester tester,
    Finder finder, {
    bool starts = false,
  }) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    starts ? await tester.pump() : await tester.pumpAndSettle();
  }

  final dialog = find.byType(AlertDialog);
  Finder inDialog(String text) =>
      find.descendant(of: dialog, matching: find.text(text));

  for (final scale in [1.0, 2.0]) {
    testWidgets('set up, used and switched off, text × $scale', (tester) async {
      final semantics = tester.ensureSemantics();
      final state = await open(tester, scale: scale);
      expect(find.text('Automatisch sichern'), findsOneWidget);
      expect(find.text('Jetzt sichern'), findsNothing);
      await tap(tester, find.byType(Switch));
      expect(
        find.textContaining('Auf einem neuen Gerät brauchst du es'),
        findsOneWidget,
      );
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));

      // A folder and a password twice are needed.
      final fields = find.descendant(
        of: dialog,
        matching: find.byType(TextField),
      );
      await tap(tester, inDialog('Einschalten'));
      expect(find.text('Bitte wähle einen Ordner.'), findsOneWidget);
      folders.choice = BackupFolder(target.path, 'Sicherungen');
      await tap(tester, inDialog('Ordner wählen'));
      expect(inDialog('Ordner: Sicherungen'), findsOneWidget);
      await tester.enterText(fields.first, 'kurz');
      await tap(tester, inDialog('Einschalten'));
      expect(dialog, findsOneWidget);
      await tester.enterText(fields.first, 'sehr geheim');
      await tester.enterText(fields.last, 'sehr geheimm');
      await tap(tester, inDialog('Einschalten'));
      expect(
        find.text('Die Passwörter stimmen nicht überein.'),
        findsOneWidget,
      );
      expect(state.autoBackup.active, isFalse);
      await tester.enterText(fields.last, 'sehr geheim');
      await tap(tester, inDialog('Einschalten'), starts: true);
      // The first one runs, and says how it went.
      await settle(
        tester,
        () => state.autoBackup.last != null && !state.autoBackup.running,
      );
      expect(dialog, findsNothing);
      expect(target.listSync(), hasLength(1));
      expect(folders.released, isEmpty);
      final status = find.textContaining(', nach Sicherungen');
      await tester.ensureVisible(status);
      expect(
        tester.widget<Text>(status).data,
        startsWith('Zuletzt gesichert: '),
      );
      await tester.pumpAndSettle();
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));

      // Another password, at once in use.
      await tap(tester, find.text('Passwort ändern'));
      await tester.enterText(fields.first, 'ganz anders');
      await tester.enterText(fields.last, 'ganz anders');
      await tap(tester, inDialog('Speichern'), starts: true);
      await settle(
        tester,
        () => target.listSync().length == 2 && !state.autoBackup.running,
      );
      expect(dialog, findsNothing);

      await tap(tester, find.byType(Switch));
      expect(find.textContaining('bleiben liegen'), findsOneWidget);
      await tap(tester, inDialog('Ausschalten'));
      await settle(tester, () => folders.released.isNotEmpty);
      expect(state.autoBackup.active, isFalse);
      expect(find.text('Jetzt sichern'), findsNothing);
      expect(target.listSync(), hasLength(2));
      expect(
        await tester.runAsync(() => state.vault.read(AutoBackup.passwordEntry)),
        isNull,
      );
      semantics.dispose();
    });
  }

  testWidgets('cancelled, nothing is set up and the folder given back', (
    tester,
  ) async {
    final state = await open(tester);
    await tap(tester, find.byType(Switch));
    // The picker does not open, or the person closes it.
    folders.failure = StateError('test');
    await tap(tester, inDialog('Ordner wählen'));
    expect(
      inDialog('Der Ordner ist nicht mehr erreichbar. Bitte neu wählen.'),
      findsOneWidget,
    );
    folders.failure = null;
    await tap(tester, inDialog('Ordner wählen'));
    expect(inDialog('Ordner wählen'), findsOneWidget);
    folders.choice = const BackupFolder('/erst', 'Erst');
    await tap(tester, inDialog('Ordner wählen'));
    folders.choice = const BackupFolder('/dann', 'Dann');
    await tap(tester, inDialog('Ordner: Erst'));
    expect(folders.released, ['/erst']);
    await tap(tester, inDialog('Abbrechen'));
    expect(folders.released, ['/erst', '/dann']);
    expect(state.autoBackup.active, isFalse);
    expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
  });

  /// On since [days] ago, with the folder gone since.
  Future<void> stuck(AppState state, int days) async {
    final prefs = await SharedPreferences.getInstance();
    final then = DateTime.now().subtract(Duration(days: days));
    await state.vault.write(AutoBackup.passwordEntry, 'sehr geheim');
    await prefs.setBool('local.autoBackup.enabled', true);
    await prefs.setString(
      'local.autoBackup.folder',
      p.join(root.path, 'nicht mehr da'),
    );
    await prefs.setString('local.autoBackup.folderName', 'USB-Stick');
    await prefs.setInt('local.autoBackup.last', then.millisecondsSinceEpoch);
    await prefs.setInt(AppState.localBackupKey, then.millisecondsSinceEpoch);
  }

  for (final scale in [1.0, 2.0]) {
    testWidgets('the start page says why there is no backup, text × $scale', (
      tester,
    ) async {
      final state = await open(tester, scale: scale, page: false);
      // Never one, and none by itself: the hint of before.
      expect(find.text('Automatisch sichern prüfen'), findsNothing);
      expect(find.text('Zeit für eine Sicherung'), findsOneWidget);

      // On, and the last is only ten days old: quiet, also about a problem.
      await tester.runAsync(() => stuck(state, 10));
      await tester.runAsync(state.autoBackup.run);
      await tester.pumpAndSettle();
      expect(state.autoBackup.problem, AutoBackupProblem.folder);
      expect(find.text('Zeit für eine Sicherung'), findsNothing);

      await tester.runAsync(() => stuck(state, 15));
      await tester.runAsync(state.autoBackup.run);
      await tester.pumpAndSettle();
      expect(find.text('Zeit für eine Sicherung'), findsOneWidget);
      expect(
        find.text(
          'Automatisch sichern klappt gerade nicht. Der Ordner ist nicht '
          'mehr erreichbar. Bitte neu wählen.',
        ),
        findsOneWidget,
      );
      await tap(tester, find.text('Automatisch sichern prüfen'));
      expect(find.byType(LocalDataScreen), findsOneWidget);
      expect(
        find.text('Der Ordner ist nicht mehr erreichbar. Bitte neu wählen.'),
        findsOneWidget,
      );

      // Chosen again on the spot, it goes on.
      folders.choice = BackupFolder(target.path, 'Sicherungen');
      await tap(tester, find.text('USB-Stick'), starts: true);
      await settle(
        tester,
        () => target.listSync().isNotEmpty && !state.autoBackup.running,
      );
      expect(state.autoBackup.problem, isNull);
      expect(find.textContaining('nicht mehr erreichbar'), findsNothing);
      expect(state.localBackupDue, isFalse);

      // Back on the start page, which was built anew underneath: nothing to
      // go back to from there.
      await tap(tester, find.byTooltip('Zurück'));
      expect(find.byType(LocalDataScreen), findsNothing);
      expect(find.text('Zeit für eine Sicherung'), findsNothing);
      expect(find.byTooltip('Zurück'), findsNothing);
      await tester.runAsync(state.autoBackup.stop);
    });
  }

  testWidgets('deleting everything says that the files stay', (tester) async {
    final state = await open(tester);
    await tap(tester, find.text('Alle Daten auf diesem Gerät löschen'));
    expect(dialog, findsOneWidget);
    expect(find.textContaining('Sicherungen in deinem Ordner'), findsNothing);
    await tap(tester, inDialog('Abbrechen'));
    await tester.runAsync(() => stuck(state, 1));
    await tap(tester, find.text('Alle Daten auf diesem Gerät löschen'));
    expect(
      find.textContaining('Sicherungen in deinem Ordner bleiben liegen'),
      findsOneWidget,
    );
    await tap(tester, inDialog('Abbrechen'));
  });

  testWidgets('not offered without a keyring', (tester) async {
    final state = await open(tester, page: false);
    final keyring = state.vault;
    state.vault = _NoKeyring();
    addTearDown(() => state.vault = keyring);
    Navigator.of(
      tester.element(find.byType(LocalBackupBanner)),
    ).push(MaterialPageRoute<void>(builder: (_) => const LocalDataScreen()));
    await tester.pumpAndSettle();
    expect(find.byType(Switch), findsNothing);
    expect(find.textContaining('Ohne Schlüsselbund'), findsOneWidget);
  });
}

class _NoKeyring implements SecureVault {
  @override
  bool get secure => false;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
