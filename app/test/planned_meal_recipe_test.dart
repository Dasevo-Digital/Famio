// A planned meal outlives its recipe: deleting the recipe leaves the name,
// and a meal whose recipe is gone can still be opened (#482).
import 'dart:async';
import 'dart:convert';

import 'package:famio/src/app.dart';
import 'package:famio/src/app_state.dart';
import 'package:famio/src/data/family_data.dart';
import 'package:famio/src/l10n.dart';
import 'package:famio/src/screens/meals_screens.dart';
import 'package:famio/src/widgets/undo_delete.dart';
import 'package:famio_client/famio_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

const mama = FamilyMember(id: 'm1', username: 'mama', displayName: 'Mama');

DateTime get today => DateUtils.dateOnly(DateTime.now());

void main() {
  setUpAll(() => initializeDateFormatting('de'));

  late SyncEngine engine;

  setUp(() {
    engine = SyncEngine(
      store: LocalStore.open(':memory:')
        ..setMeta('members', jsonEncode([mama.toJson()])),
      api: FamioApiClient('localhost:1'),
      memberId: mama.id,
    );
    engine
      ..saveRecipe(const Recipe(id: 'r1', title: 'Linsensuppe'))
      ..saveRecipe(const Recipe(id: 'r2', title: 'Pfannkuchen'))
      ..saveMeal(
        PlannedMeal(
          id: 'a',
          date: today,
          slot: MealSlot.dinner,
          recipeId: 'r1',
          servings: 3,
          note: 'mit Brot',
        ),
      )
      ..saveMeal(
        PlannedMeal(id: 'b', date: today, slot: MealSlot.lunch, recipeId: 'r2'),
      );
  });

  PlannedMeal meal(String id) =>
      PlannedMeal.fromRecord(engine.record(Collections.mealPlan, id)!);

  test('a deleted recipe leaves its name in the plan', () {
    engine.deleteRecipe('r1');
    expect(engine.recipe('r1'), isNull);
    expect(meal('a').recipeId, isNull);
    expect(meal('a').title, 'Linsensuppe');
    expect(meal('a').note, 'mit Brot');
    expect(engine.mealTitle(meal('a')), 'Linsensuppe');
    // Others stay with theirs.
    expect(meal('b').recipeId, 'r2');
    expect(engine.mealTitle(meal('b')), 'Pfannkuchen');
  });

  Future<BuildContext> boot(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final state = AppState();
    await state.init();
    state
      ..me = mama
      ..engine = engine;
    await tester.pumpWidget(FamioApp(state: state));
    await tester.pump();
    late BuildContext page;
    unawaited(
      tester
          .state<NavigatorState>(find.byType(Navigator).first)
          .push(
            MaterialPageRoute<void>(
              builder: (_) => Scaffold(
                body: Builder(
                  builder: (context) {
                    page = context;
                    return const SizedBox.expand();
                  },
                ),
              ),
            ),
          ),
    );
    await tester.pumpAndSettle();
    return page;
  }

  testWidgets('taking the deletion back links the meal again', (tester) async {
    final page = await boot(tester);
    deleteWithUndo(
      page,
      what: 'Linsensuppe',
      collections: const {Collections.recipes, Collections.mealPlan},
      delete: () => engine.deleteRecipe('r1'),
    );
    await tester.pumpAndSettle();
    expect(meal('a').recipeId, isNull);
    await tester.tap(find.text(tr.commonUndo));
    await tester.pumpAndSettle();
    expect(engine.recipe('r1')?.title, 'Linsensuppe');
    expect(meal('a').recipeId, 'r1');
    expect(meal('a').servings, 3);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('a meal whose recipe is gone opens as just text', (tester) async {
    // As apps before this left it: the recipe deleted, the meal not.
    engine.delete(Collections.recipes, 'r1');
    expect(engine.mealTitle(meal('a')), tr.mealsRecipeMissing);
    final page = await boot(tester);
    unawaited(showMealEditor(page, day: today, existing: meal('a')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text(tr.mealsNoRecipeJustText), findsOneWidget);

    // Without a name it says so instead of doing nothing.
    await tester.tap(find.text(tr.commonSave));
    await tester.pumpAndSettle();
    expect(find.text(tr.commonEnterTitle), findsOneWidget);

    await tester.enterText(
      find.widgetWithText(TextField, tr.mealsWhatSDinner),
      'Suppe',
    );
    await tester.tap(find.text(tr.commonSave));
    await tester.pumpAndSettle();
    expect(meal('a').recipeId, isNull);
    expect(meal('a').title, 'Suppe');
    expect(meal('a').note, 'mit Brot');
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('the recipe goes while the meal is being edited', (tester) async {
    final page = await boot(tester);
    unawaited(showMealEditor(page, day: today, existing: meal('a')));
    await tester.pumpAndSettle();
    expect(find.text('Linsensuppe'), findsOneWidget);
    engine.delete(Collections.recipes, 'r1');
    await tester.tap(find.text(MealSlot.lunch.label));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text(tr.mealsNoRecipeJustText), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
  });
}
