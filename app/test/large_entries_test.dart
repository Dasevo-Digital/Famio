// A too large entry (#426): the editors say so before saving, and one
// that waits anyway is explained as such.
import 'dart:convert';

import 'package:famio/src/app.dart';
import 'package:famio/src/app_state.dart';
import 'package:famio/src/data/family_data.dart';
import 'package:famio/src/design/theme.dart';
import 'package:famio/src/l10n.dart';
import 'package:famio/src/screens/chat_screens.dart';
import 'package:famio/src/screens/notes_screen.dart';
import 'package:famio/src/widgets/sync_issues_dialog.dart';
import 'package:famio_client/famio_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _tooLong = 'x' * SyncRecord.maxDataBytes;

void main() {
  setUpAll(() => initializeDateFormatting('de'));

  Future<SyncEngine> app(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final state = AppState();
    await state.init();
    final engine = SyncEngine(
      store: LocalStore.open(':memory:')
        ..setMeta(
          'members',
          '[{"id":"m1","username":"mama","displayName":"Mama"}]',
        ),
      api: FamioApiClient('localhost:1'),
      memberId: 'm1',
    );
    state
      ..me = const FamilyMember(id: 'm1', username: 'mama', displayName: 'Mama')
      ..engine = engine;
    await tester.pumpWidget(FamioApp(state: state));
    await tester.pumpAndSettle();
    return engine;
  }

  BuildContext page(WidgetTester tester) =>
      tester.element(find.byType(Scaffold).first);

  testWidgets('a note too long to sync is not saved', (tester) async {
    final engine = await app(tester);
    showNoteEditor(page(tester));
    await tester.pumpAndSettle();
    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), 'Rezepte');
    await tester.enterText(fields.at(1), _tooLong);
    await tester.tap(find.text(tr.commonSave));
    await tester.pumpAndSettle();
    expect(find.text(tr.syncTooLongBody), findsOneWidget);
    await tester.tap(find.text(tr.commonOk));
    await tester.pumpAndSettle();
    expect(engine.notes, isEmpty);
    // Still open, to be shortened.
    await tester.enterText(find.byType(TextField).at(1), 'kurz');
    await tester.tap(find.text(tr.commonSave));
    await tester.pumpAndSettle();
    expect(engine.notes.single.text, 'kurz');
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('a chat message too long to sync is not sent', (tester) async {
    final engine = await app(tester);
    Navigator.of(page(tester)).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            const ChatScreen(chatId: ChatIds.family, title: 'Familie'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, _tooLong);
    await tester.tap(find.byTooltip(tr.commonSend));
    await tester.pumpAndSettle();
    expect(find.text(tr.syncTooLongBody), findsOneWidget);
    await tester.tap(find.text(tr.commonOk));
    await tester.pumpAndSettle();
    expect(engine.chatMessages(ChatIds.family), isEmpty);
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('a change waiting for its size is explained', (tester) async {
    final store = LocalStore.open(':memory:');
    final api = FamioApiClient(
      'http://localhost',
      httpClient: MockClient(
        (request) async => http.Response(
          jsonEncode(
            SyncResponse(
              rev: 1,
              serverTime: DateTime.now().millisecondsSinceEpoch,
            ).toJson(),
          ),
          200,
          headers: {'content-type': 'application/json'},
        ),
      ),
    );
    final engine = SyncEngine(store: store, api: api, memberId: 'member');
    engine.put(Collections.notes, 'big', {
      'title': 'Langer Text',
      'text': _tooLong,
    });
    await engine.sync();
    expect(engine.status.state, SyncState.attention);
    await tester.pumpWidget(
      MaterialApp(
        theme: famioTheme(Brightness.light),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showSyncIssues(context, engine),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.text(tr.syncBlockedTooLargeBody), findsOneWidget);
    expect(find.text(tr.syncBlockedFileBody), findsNothing);
    expect(find.text('Langer Text'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await engine.dispose();
    store.close();
    api.close();
  });
}
