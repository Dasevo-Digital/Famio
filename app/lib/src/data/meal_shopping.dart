import 'package:famio_client/famio_client.dart';

import 'family_data.dart';
import 'family_extras.dart';
import 'pantry_match.dart';

/// What still has to be bought for planned meals.
class MealNeeds {
  const MealNeeds(this.items, this.meals, this.inPantry);

  /// For the shopping list.
  final List<Ingredient> items;

  /// The meals they are for, marked as shopped for once [items] are on the
  /// list.
  final List<PlannedMeal> meals;

  /// Ingredients left out because they are in the pantry.
  final int inPantry;
}

extension MealShopping on SyncEngine {
  /// What [meals] need that is neither in the pantry nor was put on a list
  /// for them before; with more servings than then, the rest. [again]: as if
  /// nothing had been.
  ///
  /// Tapping "Zutaten der Woche" twice doubled every amount, unnoticed
  /// (#685).
  MealNeeds mealNeeds(Iterable<PlannedMeal> meals, {bool again = false}) {
    final pantry = pantryItems;
    final items = <Ingredient>[];
    final needy = <PlannedMeal>[];
    var inStock = 0;
    for (final meal in meals) {
      final recipe = this.recipe(meal.recipeId);
      if (recipe == null) continue;
      final serves = recipe.servings < 1 ? 1 : recipe.servings;
      final wanted = meal.servings ?? serves;
      final shopped = again || meal.shoppedRecipeId != recipe.id
          ? 0
          : meal.shoppedServings ?? 0;
      if (wanted <= shopped) continue;
      needy.add(meal.shoppedFor(recipe.id, wanted));
      for (final i in recipe.ingredients) {
        if (inPantry(i, pantry)) {
          inStock++;
        } else {
          items.add(i.scaled((wanted - shopped) / serves));
        }
      }
    }
    return MealNeeds(items, needy, inStock);
  }
}
