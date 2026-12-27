import 'dart:convert';

import 'package:famio/src/app.dart';
import 'package:famio/src/app_state.dart';
import 'package:famio/src/data/family_data.dart';
import 'package:famio/src/screens/list_connect_screen.dart';
import 'package:famio_client/famio_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// "Listen zuordnen" sent the links of deleted lists along, and the server
/// refused them all (#699).
void main() {
  setUpAll(() => initializeDateFormatting('de'));

  testWidgets('a new list is linked after the linked one was deleted', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({'tour.offered': true});
    FlutterSecureStorage.setMockInitialValues({});
    final account = {
      'id': 'acc',
      'provider': 'bring',
      'name': 'Bring! (mama@example.com)',
      'lastSync': null,
      'lastError': null,
      'links': [
        {'famioList': 'alt', 'remoteList': 'B', 'remoteName': 'Zuhause'},
      ],
    };
    final sent = <String>[];
    http.Response json(Object body, [int status = 200]) => http.Response(
      jsonEncode(body),
      status,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );
    final api = FamioApiClient(
      'https://famio.test',
      token: 't',
      httpClient: MockClient((r) async {
        if (r.url.path == '/api/lists/accounts') {
          return json({
            'accounts': [account],
          });
        }
        if (r.url.path.endsWith('/remote')) {
          return json({
            'lists': [
              {'id': 'B', 'name': 'Zuhause'},
            ],
          });
        }
        if (r.url.path.endsWith('/links')) {
          sent.add(r.body);
          // As the server answers (see the server probe).
          return r.body.contains('"alt"')
              ? json({
                  'error': 'invalid_link',
                  'message': 'Diese Einkaufsliste gibt es nicht.',
                }, 400)
              : json({'account': account});
        }
        return json({}, 404);
      }),
    );
    const me = FamilyMember(id: 'm1', username: 'mama', displayName: 'Mama');
    final state = AppState();
    await state.init();
    state
      ..me = me
      ..engine = (SyncEngine(
        store: LocalStore.open(':memory:'),
        api: api,
        memberId: 'm1',
      )..saveShoppingList(const ShoppingList(id: 'neu', name: 'Einkauf')));
    await tester.pumpWidget(FamioApp(state: state));
    await tester.pumpAndSettle();
    Navigator.of(
      tester.element(find.byType(Scaffold).first),
    ).push(MaterialPageRoute<void>(builder: (_) => const ListConnectScreen()));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(PopupMenuButton<String>).last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Listen zuordnen …'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButtonFormField<String?>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Zuhause').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();
    expect(jsonDecode(sent.single), {
      'links': [
        {'famioList': 'neu', 'remoteList': 'B', 'remoteName': 'Zuhause'},
      ],
    });
    expect(find.text('Diese Einkaufsliste gibt es nicht.'), findsNothing);
    // Saved, so the page is closed.
    expect(find.byType(DropdownButtonFormField<String?>), findsNothing);
    await tester.pump(const Duration(seconds: 5));
  });
}
