// Famio without a server (#635) in the real app: the device's keychain,
// the encrypted database and file store, a backup with a password, and
// everything back from it after "Alle Daten löschen".
//
//   tool/integration_tests.sh macos integration_test/local_mode_e2e_test.dart
import 'dart:io';

import 'package:famio/src/app.dart';
import 'package:famio/src/app_state.dart';
import 'package:famio/src/data/device_databases.dart';
import 'package:famio/src/screens/local_mode_screens.dart';
import 'package:famio_client/famio_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'catalog_kit.dart';
import 'fresh_start.dart';

void main() {
  catalogBinding();

  testWidgets('#635 ohne Server: Start, Sicherung, Wiederherstellung', (
    tester,
  ) async {
    await freshStart();
    final state = AppState();
    await state.init();
    await tester.pumpWidget(FamioApp(state: state));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('Ohne Server starten'));
    await tester.tap(find.text('Ohne Server starten'));
    await tester.pumpAndSettle();
    expect(find.byType(LocalStartScreen), findsOneWidget);
    await tester.enterText(find.byType(TextFormField), 'Marie');
    await tester.tap(find.text("Los geht's"));
    for (var i = 0; i < 100 && !state.signedIn; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.pumpAndSettle();
    expect(state.localMode, isTrue);
    expect(find.text('Zeit für eine Sicherung'), findsOneWidget);

    final engine = state.engine!;
    engine.put(Collections.notes, 'e2e-n1', {'title': 'Nur hier'});
    final file = await state.files!.uploadBytes(
      bytes: List.generate(300000, (i) => i % 251),
      name: 'brief.pdf',
      mime: 'application/pdf',
    );
    engine.put(Collections.documents, 'e2e-d1', {
      'title': 'Brief',
      'file': file.toJson(),
    });
    final me = state.me!.id;

    final dir = await Directory(
      '${(await getTemporaryDirectory()).path}/famio-e2e-local',
    ).create(recursive: true);
    final backup = '${dir.path}/sicherung.${LocalBackup.extension}';
    await state.writeLocalBackup(backup, 'e2e Passwort 635');
    // Saved where wanted (the share sheet or folder of the app's own flow).
    await state.markLocalBackupSaved();
    await tester.pumpAndSettle();
    expect(find.text('Zeit für eine Sicherung'), findsNothing);
    expect(File(backup).lengthSync(), greaterThan(300000));

    await state.resetLocal();
    await tester.pumpAndSettle();
    expect(state.signedIn, isFalse);
    expect(find.text('Ohne Server starten'), findsOneWidget);

    await state.restoreLocalBackup(backup, 'e2e Passwort 635');
    await tester.pumpAndSettle();
    expect(state.me!.id, me);
    expect(
      state.engine!.record(Collections.notes, 'e2e-n1')!.data['title'],
      'Nur hier',
    );
    expect(await state.files!.bytes(file), hasLength(300000));

    // Started again: the keychain's key opens the same data.
    final again = AppState();
    await again.init();
    expect(again.localMode, isTrue);
    expect(again.engine!.record(Collections.documents, 'e2e-d1'), isNotNull);

    // As 2.0.72 left it once a server's account had signed in: found
    // without the preferences, and opened with the same key (#641).
    await again.debugClose();
    await state.debugClose();
    final prefs = await SharedPreferences.getInstance();
    for (final key in [AppState.localProfileKey, AppState.localModeKey, 'me']) {
      await prefs.remove(key);
    }
    final later = AppState();
    await later.init();
    expect(later.signedIn, isFalse);
    for (var i = 0; i < 100 && !later.hasLocalData; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(later.hasLocalData, isTrue);
    await later.openLocalData();
    expect(later.me!.id, me);
    expect(later.me!.displayName, 'Marie');
    expect(later.engine!.record(Collections.documents, 'e2e-d1'), isNotNull);

    await later.resetLocal();
    await tester.pumpAndSettle();
    final support = (await getApplicationSupportDirectory()).path;
    expect(DeviceDatabases.localIds(support), isEmpty);
    dir.deleteSync(recursive: true);
  });
}
