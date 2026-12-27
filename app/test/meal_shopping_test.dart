import 'package:famio/src/data/family_data.dart';
import 'package:famio/src/data/family_extras.dart';
import 'package:famio/src/data/meal_shopping.dart';
import 'package:famio_client/famio_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

/// "Zutaten der Woche" tapped twice doubled every amount (#685).
void main() {
  setUpAll(() => initializeDateFormatting('de'));

  late SyncEngine e;
  final day = DateTime(2026, 12, 28);

  setUp(() {
    e =
        SyncEngine(
            store: LocalStore.open(':memory:'),
            api: FamioApiClient('localhost:1'),
            memberId: 'm1',
          )
          ..saveShoppingList(const ShoppingList(id: 'l', name: 'Einkauf'))
          ..saveRecipe(
            const Recipe(
              id: 'r1',
              title: 'Chili',
              servings: 4,
              ingredients: [
                Ingredient(name: 'Hackfleisch', amount: 500, unit: 'g'),
                Ingredient(name: 'Reis', amount: 200, unit: 'g'),
              ],
            ),
          )
          ..saveRecipe(
            const Recipe(
              id: 'r2',
              title: 'Suppe',
              servings: 2,
              ingredients: [Ingredient(name: 'Karotten', amount: 3)],
            ),
          )
          ..saveMeal(
            PlannedMeal(
              id: 'a',
              date: day,
              slot: MealSlot.dinner,
              recipeId: 'r1',
            ),
          );
  });

  List<PlannedMeal> meals() =>
      e.plannedMeals(day, day.add(const Duration(days: 7)));

  Map<String, String> shop({bool again = false}) {
    final needs = e.mealNeeds(meals(), again: again);
    e.addToShoppingList('l', needs.items);
    needs.meals.forEach(e.saveMeal);
    return {for (final i in e.shoppingItems('l')) i.name: i.quantity};
  }

  test('a second time adds nothing', () {
    expect(shop(), {'Hackfleisch': '500 g', 'Reis': '200 g'});
    expect(e.mealNeeds(meals()).items, isEmpty);
    expect(shop(), {'Hackfleisch': '500 g', 'Reis': '200 g'});
    expect(shop(again: true), {'Hackfleisch': '1000 g', 'Reis': '400 g'});
  });

  test('a meal planned since brings only its own', () {
    shop();
    e.saveMeal(
      PlannedMeal(id: 'b', date: day, slot: MealSlot.lunch, recipeId: 'r2'),
    );
    expect(e.mealNeeds(meals()).items.map((i) => i.name), ['Karotten']);
  });

  test('more servings than then: the rest; fewer: nothing', () {
    shop();
    void serve(int n) {
      final m = meals().single;
      e.saveMeal(
        PlannedMeal(
          id: m.id,
          date: m.date,
          slot: m.slot,
          recipeId: m.recipeId,
          servings: n,
          shoppedRecipeId: m.shoppedRecipeId,
          shoppedServings: m.shoppedServings,
        ),
      );
    }

    serve(6);
    expect(
      {for (final i in e.mealNeeds(meals()).items) i.name: i.quantity()},
      {'Hackfleisch': '250 g', 'Reis': '100 g'},
    );
    serve(2);
    expect(e.mealNeeds(meals()).items, isEmpty);
  });

  test('another recipe on that day is new', () {
    shop();
    final m = meals().single;
    e.saveMeal(
      PlannedMeal(
        id: m.id,
        date: m.date,
        slot: m.slot,
        recipeId: 'r2',
        shoppedRecipeId: m.shoppedRecipeId,
        shoppedServings: m.shoppedServings,
      ),
    );
    expect(e.mealNeeds(meals()).items.map((i) => i.name), ['Karotten']);
  });

  test('what is in the pantry stays there', () {
    e.savePantryItem(const PantryItem(id: 'p', name: 'Reis', amount: 1));
    final needs = e.mealNeeds(meals());
    expect(needs.items.map((i) => i.name), ['Hackfleisch']);
    expect(needs.inPantry, 1);
  });
}
