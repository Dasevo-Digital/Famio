import 'package:famio/src/app.dart';
import 'package:famio/src/app_state.dart';
import 'package:famio/src/data/family_data.dart';
import 'package:famio/src/data/shopping_history.dart';
import 'package:famio/src/screens/shopping_screens.dart';
import 'package:famio_client/famio_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Amounts typed with their unit (#697), and an item changed here while
/// somebody else ticks it off in the shop (#698).
void main() {
  setUpAll(() => initializeDateFormatting('de'));

  SyncEngine family() => SyncEngine(
    store: LocalStore.open(':memory:')
      ..setMeta(
        'members',
        '[{"id":"m1","username":"mama","displayName":"Mama"}]',
      ),
    api: FamioApiClient('localhost:1'),
    memberId: 'm1',
  )..saveShoppingList(const ShoppingList(id: 'l', name: 'Einkauf'));

  List<(String, String)> items(SyncEngine e) => [
    for (final i in e.shoppingItems('l')) (i.quantity, i.name),
  ];

  group('typed', () {
    test('the article goes without its amount, into its aisle', () {
      final e = family();
      final flour = newShoppingItem(e, 'l', '500 g Mehl');
      expect((flour.quantity, flour.name), ('500 g', 'Mehl'));
      expect(flour.category, 'baking');
    });

    test('on the list already: one entry, with the amount if it has '
        'none', () {
      final e = family();
      void type(String text) =>
          e.putOnList(newShoppingItem(e, 'l', text), amount: true);
      type('Mehl');
      type('500 g Mehl');
      expect(items(e), [('500 g', 'Mehl')]);
      type('2 kg Mehl');
      expect(items(e), [('500 g', 'Mehl')]);
    });

    test('a staple that is due does not touch what is there', () {
      final e = family()
        ..saveShoppingItem(
          const ShoppingItem(id: 'i', listId: 'l', name: 'Milch'),
        )
        ..saveBoughtItem(
          BoughtItem(
            key: 'milch',
            name: 'Milch',
            quantity: '6 l',
            count: 1,
            everyDays: 7,
            lastBought: DateTime(2026, 12, 1),
          ),
        );
      expect(e.addDueStaples(now: DateTime(2026, 12, 27)), 0);
      expect(items(e), [('', 'Milch')]);
    });

    test('suggestions: once each, also for what was remembered wrong', () {
      final e = family();
      void bought(String key, String name, String quantity) => e.saveBoughtItem(
        BoughtItem(
          key: key,
          name: name,
          quantity: quantity,
          count: 2,
          lastBought: DateTime(2026, 12, 20),
        ),
      );
      bought('g mehl', 'g Mehl', '500');
      bought('mehl', 'Mehl', '1 kg');
      List<String> names([String typed = '']) => [
        for (final b in e.shoppingSuggestions('l', typed: typed)) b.name,
      ];
      expect(names(), ['Mehl']);
      expect(names('meh'), ['Mehl']);
      expect(names('500 g Me'), ['Mehl']);
      e.putOnList(newShoppingItem(e, 'l', '500 g Mehl'));
      expect(names(), isEmpty);
    });
  });

  Future<void> open(WidgetTester tester, SyncEngine engine) async {
    tester.view.physicalSize = const Size(1200, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({'tour.offered': true});
    FlutterSecureStorage.setMockInitialValues({});
    final state = AppState();
    await state.init();
    state
      ..me = const FamilyMember(id: 'm1', username: 'mama', displayName: 'Mama')
      ..engine = engine;
    await tester.pumpWidget(FamioApp(state: state));
    await tester.pumpAndSettle();
    tester
        .state<NavigatorState>(find.byType(Navigator).first)
        .push(
          MaterialPageRoute<void>(
            builder: (_) => const ShoppingListScreen(listId: 'l'),
          ),
        );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Bearbeiten').first);
    await tester.pumpAndSettle();
  }

  Finder field(int n) => find
      .descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      )
      .at(n);

  testWidgets('ticked off meanwhile stays ticked off', (tester) async {
    final e = family()
      ..saveShoppingItem(
        const ShoppingItem(id: 'i', listId: 'l', name: 'Milch'),
      );
    await open(tester, e);
    await tester.enterText(field(1), '2 l');
    e.saveShoppingItem(e.shoppingItems('l').single.copyWith(checked: true));
    await tester.pump();
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();
    final milk = e.shoppingItems('l').single;
    expect((milk.checked, milk.quantity), (true, '2 l'));
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('a corrected name gets its aisle, a chosen one stays', (
    tester,
  ) async {
    final e = family();
    e.saveShoppingItem(newShoppingItem(e, 'l', 'Mlch'));
    expect(e.shoppingItems('l').single.category, 'other');
    await open(tester, e);
    await tester.enterText(field(0), 'Milch');
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();
    expect(e.shoppingItems('l').single.category, 'dairy');
    expect(newShoppingItem(e, 'l', 'Milch').category, 'dairy');

    // Picked by hand: kept, also with another name.
    await tester.tap(find.byTooltip('Bearbeiten').first);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text(shoppingCategory('drinks')!.label).last);
    await tester.pumpAndSettle();
    await tester.enterText(field(0), 'Hafermilch');
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();
    expect(e.shoppingItems('l').single.category, 'drinks');
    expect(newShoppingItem(e, 'l', 'Hafermilch').category, 'drinks');
    await tester.pump(const Duration(seconds: 5));
  });
}
