import 'dart:convert';

import 'package:famio/src/app_state.dart';
import 'package:famio/src/design/theme.dart';
import 'package:famio/src/l10n.dart';
import 'package:famio/src/screens/caldav_screens.dart';
import 'package:famio_client/famio_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:intl/date_symbol_data_local.dart';

const _members =
    '[{"id":"m1","username":"mama","displayName":"Mama","isAdmin":true}]';

/// "Apple-Gerät einrichten" with an empty or broken address says so in the
/// form instead of failing behind it, and asks no password first (#498).
void main() {
  setUpAll(() => initializeDateFormatting('de'));

  for (final address in ['', '   ', 'https://']) {
    testWidgets('the address "$address" is told off in the form', (
      tester,
    ) async {
      final requests = <String>[];
      final engine = SyncEngine(
        store: LocalStore.open(':memory:')..setMeta('members', _members),
        api: FamioApiClient(
          'localhost:1',
          httpClient: MockClient((request) async {
            requests.add('${request.method} ${request.url.path}');
            final path = request.url.path;
            final Object body = path.endsWith('api/me/app-passwords')
                ? {'passwords': []}
                : path.endsWith('api/calendar/feeds')
                ? {'feeds': []}
                : {'hasPassword': true};
            return http.Response(
              jsonEncode(body),
              200,
              headers: {'content-type': 'application/json'},
            );
          }),
        ),
        memberId: 'm1',
      );
      final state = AppState()
        ..engine = engine
        ..me = engine.members.single;
      tester.view.physicalSize = const Size(1000, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        AppScope(
          state: state,
          child: MaterialApp(
            theme: famioTheme(Brightness.light),
            home: const Scaffold(
              body: SingleChildScrollView(child: CalDavAppsSection()),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text(tr.caldavSetUpAppleDevice));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField).at(1), address);
      requests.clear();
      await tester.tap(find.text(tr.caldavCreateProfile));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text(tr.settingsInvalidServerAddress), findsOneWidget);
      // Still the form, no password asked, nothing sent.
      expect(find.text(tr.accountPasswordTitle), findsNothing);
      expect(find.text(tr.caldavCreateProfile), findsOneWidget);
      expect(requests, isEmpty);
    });
  }
}
