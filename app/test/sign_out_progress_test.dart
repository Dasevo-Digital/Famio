// Signing out offline waits for the last sync and the sign-out at the
// server to give up: meanwhile "Abmelden …" shows that something happens
// (#498). The plain copies of photos, scans and files the pickers left go
// with the session, and the start takes the old ones (#515).
import 'dart:async';
import 'dart:io';

import 'package:famio/src/app.dart';
import 'package:famio/src/app_state.dart';
import 'package:famio/src/l10n.dart';
import 'package:famio/src/platform/temporary_copies.dart';
import 'package:famio/src/screens/settings_screen.dart';
import 'package:famio_client/famio_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _members =
    '[{"id":"m1","username":"mama","displayName":"Mama","isAdmin":true}]';

void main() {
  setUpAll(() => initializeDateFormatting('de'));

  late Directory dir;
  late Directory copies;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('famio_signout_');
    copies = Directory('${dir.path}/picker')..createSync();
    AppState.debugSupportDir = dir.path;
    TemporaryCopies.debugFolders = () async => [CopyFolder(copies.path)];
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });
  tearDown(() {
    AppState.debugSupportDir = null;
    TemporaryCopies.debugFolders = null;
    TemporaryCopies.running = null;
    dir.deleteSync(recursive: true);
  });

  testWidgets('offline: "Abmelden …" while it waits, then the copies go', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1000, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // A photo the camera left yesterday, one just taken.
    final old = File('${copies.path}/image_picker_old.jpg')
      ..writeAsStringSync('old')
      ..setLastModifiedSync(DateTime.now().subtract(const Duration(days: 1)));
    final fresh = File('${copies.path}/image_picker_new.jpg')
      ..writeAsStringSync('new');

    final state = AppState();
    await state.init();
    await tester.runAsync(() => TemporaryCopies.running!);
    expect(old.existsSync(), isFalse);
    expect(fresh.existsSync(), isTrue);

    // The server does not answer until it gives up.
    final giveUp = Completer<void>();
    final engine = SyncEngine(
      store: LocalStore.open(':memory:')..setMeta('members', _members),
      api: FamioApiClient(
        'localhost:1',
        httpClient: MockClient((request) async {
          if (request.url.path.endsWith('api/sync')) await giveUp.future;
          throw http.ClientException('offline');
        }),
      ),
      memberId: 'm1',
    );
    state
      ..me = engine.members.single
      ..engine = engine;
    await tester.pumpWidget(FamioApp(state: state));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Einstellungen').first);
    await tester.pumpAndSettle();
    expect(find.byType(SettingsScreen), findsOneWidget);

    final tile = find.widgetWithText(ListTile, 'Abmelden');
    await tester.ensureVisible(tile);
    await tester.pumpAndSettle();
    await tester.tap(tile);
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text(tr.signOutBusy), findsOneWidget);
    expect(state.me, isNotNull);

    giveUp.complete();
    for (var i = 0; i < 50 && state.me != null; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.pumpAndSettle();
    expect(state.me, isNull);
    expect(find.text(tr.signOutBusy), findsNothing);
    await tester.runAsync(() => TemporaryCopies.running!);
    expect(fresh.existsSync(), isFalse);
  });

  testWidgets('a quick sign-out shows no progress', (tester) async {
    tester.view.physicalSize = const Size(1000, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final state = AppState();
    await state.init();
    final engine = SyncEngine(
      store: LocalStore.open(':memory:')..setMeta('members', _members),
      api: FamioApiClient(
        'localhost:1',
        httpClient: MockClient((_) async => throw http.ClientException('x')),
      ),
      memberId: 'm1',
    );
    state
      ..me = engine.members.single
      ..engine = engine;
    await tester.pumpWidget(FamioApp(state: state));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Einstellungen').first);
    await tester.pumpAndSettle();
    final tile = find.widgetWithText(ListTile, 'Abmelden');
    await tester.ensureVisible(tile);
    await tester.pumpAndSettle();
    await tester.tap(tile);
    await tester.pump();
    await tester.pump();
    expect(find.text(tr.signOutBusy), findsNothing);
    await tester.pumpAndSettle();
    expect(state.me, isNull);
    expect(find.text(tr.signOutBusy), findsNothing);
  });
}
