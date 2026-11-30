// "Famio … ist da" leads straight to the update, and Settings → Über Famio
// has "Nach Updates suchen" (#622): it offers the server's package where
// the app installs it, and otherwise says whether Famio is current.
import 'dart:convert';

import 'package:famio/src/app.dart';
import 'package:famio/src/app_state.dart';
import 'package:famio/src/data/app_update.dart';
import 'package:famio/src/screens/settings_screen.dart';
import 'package:famio_client/famio_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUpAll(() => initializeDateFormatting('de'));
  tearDown(() => debugUpdatePlatform = null);

  late AppState state;

  /// The app at [app] with a server at [server] (null: not reachable) that
  /// offers [package] for Linux.
  Future<void> run(
    WidgetTester tester, {
    required String app,
    String? server,
    String? package,
  }) async {
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({
      'tour.offered': true,
      'tips.off': true,
    });
    FlutterSecureStorage.setMockInitialValues({});
    PackageInfo.setMockInitialValues(
      appName: 'Famio',
      packageName: 'de.status403.famio',
      version: app,
      buildNumber: '1',
      buildSignature: '',
    );
    debugUpdatePlatform = AppPlatform.linux;
    final api = FamioApiClient(
      'https://famio.test',
      token: 't',
      httpClient: MockClient((request) async {
        if (server == null) return http.Response('Unavailable', 503);
        if (request.url.path == '/api/health') {
          return http.Response(
            jsonEncode({
              'name': 'famio',
              'version': server,
              'setupRequired': false,
            }),
            200,
          );
        }
        if (request.url.path == '/api/app-update' && package != null) {
          return http.Response(
            jsonEncode({
              'version': package,
              'file': AppPlatform.linux.fileName(package),
              'size': 16 * 1024 * 1024,
              'sha256': 'ab' * 32,
              'sums': '',
              'signature': '',
            }),
            200,
          );
        }
        return http.Response('{}', 404);
      }),
    );
    const me = FamilyMember(id: 'm1', username: 'mama', displayName: 'Mama');
    state = AppState();
    await state.init();
    state
      ..me = me
      ..engine = SyncEngine(
        store: LocalStore.open(':memory:'),
        api: api,
        memberId: me.id,
      );
    await tester.pumpWidget(FamioApp(state: state));
    await tester.pumpAndSettle();
  }

  Finder inDialog(String text) =>
      find.descendant(of: find.byType(AlertDialog), matching: find.text(text));

  testWidgets('the notice opens the install of the server\'s package', (
    tester,
  ) async {
    await run(tester, app: '2.0.63', server: '2.0.64', package: '2.0.64');
    state.openRequest.value = const NoticeTarget.page(NoticeTarget.update);
    await tester.pumpAndSettle();
    expect(inDialog('Famio 2.0.64 ist da'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.widgetWithText(FilledButton, 'Aktualisieren'),
      ),
      findsOneWidget,
    );
    // Over the settings, where the search stays.
    expect(find.byType(SettingsScreen), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('the notice on a device that is current says so', (tester) async {
    await run(tester, app: '2.0.64', server: '2.0.64');
    state.openRequest.value = const NoticeTarget.page(NoticeTarget.update);
    await tester.pumpAndSettle();
    expect(inDialog('Famio ist aktuell'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.textContaining('Famio 2.0.64, auf dem Server 2.0.64'),
      ),
      findsOneWidget,
    );
    await tester.tap(find.widgetWithText(FilledButton, 'OK'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('"Nach Updates suchen" in the settings', (tester) async {
    await run(tester, app: '2.0.63', server: '2.0.64');
    state.openRequest.value = const NoticeTarget.section('settings');
    await tester.pumpAndSettle();
    final tile = find.text('Nach Updates suchen');
    await tester.scrollUntilVisible(
      tile,
      300,
      scrollable: find
          .descendant(
            of: find.byType(SettingsScreen),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.tap(tile);
    await tester.pumpAndSettle();
    // No package from this server: install the new version by hand.
    expect(inDialog('Famio auf diesem Gerät ist veraltet'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('a server out of reach is named', (tester) async {
    await run(tester, app: '2.0.64');
    state.openRequest.value = const NoticeTarget.page(NoticeTarget.update);
    await tester.pumpAndSettle();
    expect(inDialog('Suche nicht möglich'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
  });
}
