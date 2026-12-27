import 'package:famio/src/app.dart';
import 'package:famio/src/app_state.dart';
import 'package:famio/src/data/family_data.dart';
import 'package:famio/src/data/family_extras.dart';
import 'package:famio/src/data/shopping_history.dart';
import 'package:famio/src/screens/shopping_screens.dart';
import 'package:famio_client/famio_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// List templates (#704): deleted with a way back, packing templates make
/// packing lists, one of the same name is replaced.
void main() {
  setUpAll(() => initializeDateFormatting('de'));

  SyncEngine newEngine() => SyncEngine(
    store: LocalStore.open(':memory:')
      ..setMeta(
        'members',
        '[{"id":"m1","username":"mama","displayName":"Mama"}]',
      ),
    api: FamioApiClient('localhost:1'),
    memberId: 'm1',
  );

  Future<SyncEngine> open(WidgetTester tester, Widget page) async {
    tester.view.physicalSize = const Size(1200, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({'tour.offered': true});
    FlutterSecureStorage.setMockInitialValues({});
    final state = AppState();
    await state.init();
    final engine = newEngine();
    state
      ..me = const FamilyMember(id: 'm1', username: 'mama', displayName: 'Mama')
      ..engine = engine;
    await tester.pumpWidget(FamioApp(state: state));
    await tester.pumpAndSettle();
    Navigator.of(
      tester.element(find.byType(Scaffold).first),
    ).push(MaterialPageRoute<void>(builder: (_) => page));
    await tester.pumpAndSettle();
    return engine;
  }

  const camp = ListTemplate(
    id: 't1',
    name: 'Zeltlager Pfadfinder',
    emoji: '⛺',
    packing: true,
    items: [TemplateItem('Schlafsack', category: 'Kleidung')],
  );

  testWidgets('a deleted template can be taken back', (tester) async {
    final e = await open(tester, const ShoppingListsScreen());
    e.saveListTemplate(camp);
    await tester.tap(find.byTooltip('Liste aus Vorlage').first);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Vorlage löschen'));
    await tester.pumpAndSettle();
    expect(e.listTemplates, isEmpty);
    expect(find.text('Zeltlager Pfadfinder'), findsNothing);
    await tester.tap(find.text('Rückgängig'));
    await tester.pumpAndSettle();
    expect(find.text('Zeltlager Pfadfinder'), findsOneWidget);
    final back = e.listTemplates.single;
    expect((back.id, back.emoji, back.packing), ('t1', '⛺', true));
    expect(back.items.single.name, 'Schlafsack');
  });

  testWidgets('saving a list again changes its template, and says so', (
    tester,
  ) async {
    final e = await open(tester, const ShoppingListScreen(listId: 'l1'));
    e
      ..saveListTemplate(camp)
      ..saveShoppingList(
        const ShoppingList(id: 'l1', name: '⛺ Zeltlager Pfadfinder'),
      )
      ..saveShoppingItem(
        const ShoppingItem(id: 'i1', listId: 'l1', name: 'Taschenlampe'),
      );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Mehr').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Als Vorlage speichern'));
    await tester.pumpAndSettle();
    expect(
      find.text('Vorlage „Zeltlager Pfadfinder“ aktualisiert'),
      findsOneWidget,
    );
    expect(e.listTemplates.single.items.single.name, 'Taschenlampe');
    await tester.tap(find.text('Rückgängig'));
    await tester.pumpAndSettle();
    expect(e.listTemplates.single.items.single.name, 'Schlafsack');
  });

  test('a holiday list is for packing, not for the shop', () {
    final e = newEngine();
    for (final t in builtInTemplates) {
      expect(t.packing, isTrue, reason: t.name);
    }
    final id = e.listFromTemplate(builtInTemplates.first);
    expect(e.shoppingList(id)!.packing, isTrue);
    for (final i in e.shoppingItems(id)) {
      e.saveShoppingItem(i.copyWith(checked: true));
    }
    e.saveShoppingList(const ShoppingList(id: 'w', name: 'Wocheneinkauf'));
    expect(e.shoppingSuggestions('w'), isEmpty);

    // Saved up to 2.0.78, the template does not say so itself.
    bool packing(String category) => ListTemplate.fromRecord(
      SyncRecord(
        collection: Collections.listTemplates,
        id: 't',
        updatedAt: 1,
        data: {
          'name': 'Alt',
          'items': [TemplateItem('Ding', category: category).toJson()],
        },
      ),
    ).packing;
    expect(packing('Dokumente'), isTrue);
    expect(packing('produce'), isFalse);
    expect(packing(''), isFalse);
  });

  test('saved again and again it stays one, with one emoji', () {
    final e = newEngine();
    var t = builtInTemplates.first;
    for (var i = 0; i < 3; i++) {
      final list = e.shoppingList(e.listFromTemplate(t))!;
      expect(list.name, '🏖️ Urlaub');
      t = e.templateFromList(list);
    }
    final only = e.listTemplates.single;
    expect((only.name, only.emoji, only.packing), ('Urlaub', '🏖️', true));

    // One without an emoji gets the usual one, and another name its own.
    e.templateFromList(const ShoppingList(id: 'x', name: 'Wocheneinkauf'));
    expect(
      {for (final t in e.listTemplates) t.name: (t.emoji, t.packing)},
      {'Urlaub': ('🏖️', true), 'Wocheneinkauf': ('📋', false)},
    );
    expect(e.templateNamed('📋 wocheneinkauf')?.listName, '📋 Wocheneinkauf');
  });

  test('the emoji at the start of a name', () {
    expect(ListTemplate.splitEmoji('🏖️ Urlaub'), ('🏖️', 'Urlaub'));
    expect(ListTemplate.splitEmoji('📋 📋 🏖️ Urlaub am Meer'), (
      '🏖️',
      'Urlaub am Meer',
    ));
    expect(ListTemplate.splitEmoji('👨‍👩‍👧 Familie'), (
      '👨‍👩‍👧',
      'Familie',
    ));
    expect(ListTemplate.splitEmoji('👍🏽 Fertig'), ('👍🏽', 'Fertig'));
    for (final plain in ['Urlaub', '2 Wochen Meer', '🏖️', '# Liste', '']) {
      expect(ListTemplate.splitEmoji(plain), (null, plain));
    }
  });
}
