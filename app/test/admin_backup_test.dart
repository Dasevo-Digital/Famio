import 'dart:convert';

import 'package:famio/src/app.dart';
import 'package:famio/src/app_state.dart';
import 'package:famio/src/screens/admin_screens.dart';
import 'package:famio_client/famio_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// "Check backup" also starts a server with it, if the server can (#712).
void main() {
  setUpAll(() => initializeDateFormatting('de'));

  late List<String> asked;

  Future<void> open(
    WidgetTester tester, {
    Map<String, Object?>? trial,
    bool checkOk = true,
    bool old = false,
  }) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    asked = [];
    http.Response json(Object body) => http.Response(
      jsonEncode(body),
      200,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );
    final check = {
      'ok': checkOk,
      'at': '2026-12-31T03:00:00.000Z',
      'users': 4,
      'records': 12,
      'files': 1,
      'filesChecked': true,
      'problems': [if (!checkOk) 'files.db fehlt'],
    };
    final client = MockClient((r) async {
      final path = r.url.path;
      if (path.endsWith('api/admin/overview')) {
        return json({
          'version': '2.0.79',
          'startedAt': 0,
          'settings': <String, Object?>{},
          'defaults': <String, Object?>{},
          'effective': <String, Object?>{},
        });
      }
      if (path.endsWith('backups/check')) {
        asked.add('check');
        return json(check);
      }
      if (path.endsWith('backups/rehearse')) {
        asked.add('rehearse');
        if (old) return http.Response('Route not found', 404);
        return json(trial!);
      }
      if (path.endsWith('api/admin/backups')) {
        return json({
          'enabled': true,
          'dir': 'backups',
          'lastAt': '2026-12-31T03:00:00.000Z',
          'backups': [
            {'name': 'famio-20261231-030000', 'bytes': 1000},
          ],
          'lastCheck': check,
          'lastRehearsal': ?(asked.contains('rehearse') && !old ? trial : null),
        });
      }
      return http.Response('{}', 200);
    });
    final state = AppState();
    await state.init();
    final engine = SyncEngine(
      store: LocalStore.open(':memory:')
        ..setMeta(
          'members',
          '[{"id":"m1","username":"mama","displayName":"Mama","isAdmin":true}]',
        ),
      api: FamioApiClient('localhost:1', httpClient: client),
      memberId: 'm1',
    );
    state
      ..me = engine.members.first
      ..engine = engine;
    await tester.pumpWidget(FamioApp(state: state));
    await tester.pump();
    Navigator.of(
      tester.element(find.byType(Scaffold).first),
    ).push(MaterialPageRoute<void>(builder: (_) => const AdminScreen()));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Status'));
    await tester.pumpAndSettle();
    final button = find.text('Sicherung prüfen');
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();
  }

  testWidgets('says what the trial start read', (tester) async {
    await open(
      tester,
      trial: {
        'ok': true,
        'at': '2026-12-31T03:00:00.000Z',
        'members': 4,
        'records': 1,
        'fileRead': true,
      },
    );
    expect(asked, ['check', 'rehearse']);
    expect(
      find.text(
        'Sicherung geprüft und Wiederherstellung geprobt: alles in Ordnung',
      ),
      findsOneWidget,
    );
    expect(
      find.textContaining(
        RegExp(
          r'^Wiederherstellung geprobt .*: Ein Server startet mit der '
          r'Sicherung \(4 Mitglieder, 1 Eintrag, eine Datei geöffnet\)$',
        ),
      ),
      findsOneWidget,
    );
  });

  testWidgets('and why it failed', (tester) async {
    await open(
      tester,
      trial: {
        'ok': false,
        'at': '2026-12-31T03:00:00.000Z',
        'problems': ['Kein Eintrag der Sicherung ist lesbar.'],
      },
    );
    expect(
      find.textContaining('Kein Eintrag der Sicherung ist lesbar.'),
      findsNWidgets(2),
    );
  });

  testWidgets('a faulty backup is not even tried', (tester) async {
    await open(tester, checkOk: false);
    expect(asked, ['check']);
    expect(find.textContaining('files.db fehlt'), findsWidgets);
  });

  testWidgets('an older server only checks', (tester) async {
    await open(tester, old: true);
    expect(asked, ['check', 'rehearse']);
    expect(
      find.text('Sicherung geprüft: lässt sich wiederherstellen'),
      findsOneWidget,
    );
  });
}
