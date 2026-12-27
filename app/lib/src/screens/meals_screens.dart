import 'package:famio_client/famio_client.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../data/family_extras.dart';
import '../data/pantry_match.dart';
import '../app_state.dart';
import '../data/family_data.dart';
import '../data/meal_shopping.dart';
import '../data/recipe_import.dart';
import '../data/web_link.dart';
import '../design/app_icons.dart';
import '../design/components.dart';
import '../design/palette.dart';
import '../widgets/data_builder.dart';
import '../widgets/dispose_with.dart';
import '../widgets/files.dart';
import '../widgets/sync_status_icon.dart';
import '../widgets/undo_delete.dart';
import '../widgets/unsaved_input.dart';
import '../l10n.dart';
import 'cooking_mode.dart';
import 'meal_suggest_screen.dart';
import 'nutrition_screens.dart';

const _collections = {
  Collections.recipes,
  Collections.mealPlan,
  Collections.pantryItems,
  Collections.shoppingLists,
  Collections.shoppingItems,
};

DateTime _monday(DateTime d) {
  final day = DateTime(d.year, d.month, d.day);
  return DateTime(day.year, day.month, day.day - (day.weekday - 1));
}

enum _Tab {
  week,
  recipes;

  String get label => switch (this) {
    week => tr.mealsWeekPlan,
    recipes => tr.mealsRecipes,
  };
}

/// Recipes and the weekly meal plan.
class MealsScreen extends StatefulWidget {
  const MealsScreen({super.key});

  @override
  State<MealsScreen> createState() => _MealsScreenState();
}

class _MealsScreenState extends State<MealsScreen> {
  var _tab = _Tab.week;
  var _week = _monday(DateTime.now());
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = FamioColors.of(context).strong(FamioSection.meals);
    // Guests read along; plans and recipes are for the family (HAU-151).
    final mayAdd = AppScope.engineOf(
      context,
    ).mayWrite(_tab == _Tab.week ? Collections.mealPlan : Collections.recipes);
    return SectionPage(
      section: FamioSection.meals,
      title: tr.sectionMeals,
      subtitle: tr.mealsWeekPlanFamilyRecipes,
      actions: const [SyncStatusIcon()],
      floating: mayAdd
          ? AddButton(
              color: color,
              tooltip: _tab == _Tab.week ? tr.mealsPlanMeal : tr.mealsAddRecipe,
              onPressed: () => _tab == _Tab.week
                  ? showMealEditor(
                      context,
                      day: DateUtils.dateOnly(DateTime.now()),
                    )
                  : showRecipeEditor(context),
            )
          : null,
      body: Column(
        children: [
          PillTabs<_Tab>(
            values: _Tab.values,
            selected: _tab,
            label: (t) => t.label,
            color: color,
            onChanged: (t) => setState(() => _tab = t),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: DataBuilder(
              collections: _collections,
              builder: (context, engine) => switch (_tab) {
                _Tab.week => _WeekPlan(
                  engine: engine,
                  week: _week,
                  onWeek: (w) => setState(() => _week = w),
                ),
                _Tab.recipes => _RecipeList(engine: engine, search: _search),
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _WeekPlan extends StatelessWidget {
  const _WeekPlan({
    required this.engine,
    required this.week,
    required this.onWeek,
  });

  final SyncEngine engine;
  final DateTime week;
  final ValueChanged<DateTime> onWeek;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = FamioColors.of(context);
    final end = DateTime(week.year, week.month, week.day + 7);
    final meals = engine.plannedMeals(week, end);
    final today = DateUtils.dateOnly(DateTime.now());
    // What there was on Monday needs no shopping on Thursday.
    final toCook = [
      for (final m in meals)
        if (!m.date.isBefore(today) && engine.recipe(m.recipeId) != null) m,
    ];
    final mayPlan = engine.mayWrite(Collections.mealPlan);
    return ListView(
      padding: EdgeInsets.only(top: 4, bottom: listBottomPadding(context)),
      children: [
        Row(
          children: [
            IconButton(
              icon: const Icon(AppIcons.caretLeft),
              tooltip: tr.mealsPreviousWeek,
              onPressed: () =>
                  onWeek(DateTime(week.year, week.month, week.day - 7)),
            ),
            Expanded(
              child: Text(
                '${DateFormat.MMMd(appLanguage).format(week)} – '
                '${DateFormat.MMMd(appLanguage).format(DateUtils.addDaysToDate(end, -1))}',
                textAlign: TextAlign.center,
                style: theme.textTheme.titleMedium,
              ),
            ),
            IconButton(
              icon: const Icon(AppIcons.caretRight),
              tooltip: tr.mealsNextWeek,
              onPressed: () =>
                  onWeek(DateTime(week.year, week.month, week.day + 7)),
            ),
          ],
        ),
        Wrap(
          spacing: 4,
          children: [
            // Not for weeks that are over.
            if (mayPlan && end.isAfter(today))
              TextButton.icon(
                icon: const Icon(AppIcons.magicWand, size: 18),
                label: Text(tr.mealsSuggestWeek),
                onPressed: () => _suggestWeek(context),
              ),
            if (toCook.isNotEmpty)
              TextButton.icon(
                icon: const Icon(AppIcons.basket, size: 18),
                label: Text(tr.mealsPutWeekSIngredients),
                onPressed: () => _shopForMeals(context, engine, toCook),
              ),
          ],
        ),
        for (var i = 0; i < 7; i++)
          () {
            final day = DateTime(week.year, week.month, week.day + i);
            final ofDay = meals.where((m) => m.date == day).toList();
            final isToday = day == today;
            return Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: SoftCard(
                color: isToday ? c.tint(FamioSection.meals) : null,
                padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            DateFormat.MMMMEEEEd(appLanguage).format(day),
                            style: theme.textTheme.titleMedium,
                          ),
                        ),
                        if (mayPlan)
                          IconButton(
                            icon: const Icon(AppIcons.plus),
                            tooltip: tr.mealsPlanMeal,
                            onPressed: () => showMealEditor(context, day: day),
                          ),
                      ],
                    ),
                    if (ofDay.isEmpty)
                      Text('–', style: theme.textTheme.bodySmall),
                    for (final m in ofDay)
                      InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: engine.recipe(m.recipeId) != null
                            ? () => Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) => RecipeScreen(
                                    recipeId: m.recipeId!,
                                    servings: m.servings,
                                  ),
                                ),
                              )
                            : mayPlan
                            ? () =>
                                  showMealEditor(context, day: day, existing: m)
                            : null,
                        onLongPress: mayPlan
                            ? () =>
                                  showMealEditor(context, day: day, existing: m)
                            : null,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Row(
                            children: [
                              SizedBox(
                                width: 96,
                                child: Text(
                                  m.slot.label,
                                  style: theme.textTheme.labelMedium?.copyWith(
                                    color: c.inkSoft,
                                  ),
                                ),
                              ),
                              Expanded(
                                child: Text(
                                  engine.mealTitle(m),
                                  style: theme.textTheme.bodyLarge,
                                ),
                              ),
                              if (mayPlan)
                                IconButton(
                                  icon: const Icon(
                                    AppIcons.pencilSimple,
                                    size: 18,
                                  ),
                                  tooltip: tr.commonChange,
                                  onPressed: () => showMealEditor(
                                    context,
                                    day: day,
                                    existing: m,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            );
          }(),
      ],
    );
  }

  /// Plans the free days from the suggestions; then offers to put what
  /// the pantry lacks on the shopping list.
  Future<void> _suggestWeek(BuildContext context) async {
    final planned = await showMealSuggestions(context, week);
    if (planned == null || planned.isEmpty || !context.mounted) return;
    final missing = engine.mealNeeds(planned).items;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(tr.mealsSuggestPlanned(planned.length)),
        action: missing.isEmpty
            ? null
            : SnackBarAction(
                label: tr.mealsSuggestShopMissing,
                onPressed: () {
                  if (context.mounted) _shopForMeals(context, engine, planned);
                },
              ),
      ),
    );
  }
}

List<Ingredient> _scaled(Recipe r, int? servings) {
  final factor = (servings ?? r.servings) / r.servings;
  return [for (final i in r.ingredients) i.scaled(factor)];
}

/// Puts what [meals] still need on the shopping list (see
/// [MealShopping.mealNeeds]); says so if that is nothing.
Future<void> _shopForMeals(
  BuildContext context,
  SyncEngine engine,
  List<PlannedMeal> meals, {
  bool again = false,
}) async {
  final needs = engine.mealNeeds(meals, again: again);
  if (needs.items.isEmpty) {
    final done = needs.meals.isEmpty;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        persist: false,
        content: Text(done ? tr.mealsWeekOnList : tr.mealsWeekInPantry),
        action: !done
            ? null
            : SnackBarAction(
                label: tr.mealsAddAnyway,
                onPressed: () {
                  if (context.mounted) {
                    _shopForMeals(context, engine, meals, again: true);
                  }
                },
              ),
      ),
    );
    return;
  }
  await _toShopping(
    context,
    engine,
    needs.items,
    inPantry: needs.inPantry,
    also: () {
      if (!engine.mayWrite(Collections.mealPlan)) return;
      needs.meals.forEach(engine.saveMeal);
    },
  );
}

/// Asks for the shopping list and adds [items]; [also] is done, and undone,
/// with it. [inPantry] were left out.
Future<void> _toShopping(
  BuildContext context,
  SyncEngine engine,
  List<Ingredient> items, {
  int inPantry = 0,
  void Function()? also,
}) async {
  // Not on what is packed for a trip.
  final lists = [
    for (final l in engine.shoppingLists)
      if (!l.packing) l,
  ];
  final messenger = ScaffoldMessenger.of(context);
  ShoppingList? list;
  if (lists.length == 1) {
    list = lists.single;
  } else if (lists.isEmpty) {
    list = ShoppingList(id: newId(), name: tr.sectionShopping);
    engine.saveShoppingList(list);
  } else {
    list = await showModalBottomSheet<ShoppingList>(
      context: context,
      useRootNavigator: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(title: Text(tr.commonWhichList)),
            for (final l in lists)
              ListTile(
                leading: const Icon(AppIcons.basket),
                title: Text(l.name),
                onTap: () => Navigator.pop(context, l),
              ),
          ],
        ),
      ),
    );
  }
  if (list == null) return;
  final target = list;
  var added = 0;
  final undo = undoable(
    engine,
    const {Collections.shoppingItems, Collections.mealPlan},
    () {
      added = engine.addToShoppingList(target.id, items);
      also?.call();
    },
  );
  final changed = items.length - added;
  messenger.showSnackBar(
    SnackBar(
      persist: false,
      content: Text(
        tr.mealsCountIngredientsListAdded(
          items.length,
          target.name,
          [
            if (changed > 0) tr.mealsCountAdded(changed),
            if (inPantry > 0) tr.mealsLeftOutPantry(inPantry),
          ].join(),
        ),
      ),
      action: SnackBarAction(label: tr.commonUndo, onPressed: undo),
    ),
  );
}

class _RecipeList extends StatelessWidget {
  const _RecipeList({required this.engine, required this.search});

  final SyncEngine engine;
  final TextEditingController search;

  @override
  Widget build(BuildContext context) {
    final color = FamioColors.of(context).strong(FamioSection.meals);
    return ListenableBuilder(
      listenable: search,
      builder: (context, _) {
        final q = search.text.trim().toLowerCase();
        final pantry = engine.pantryItems;
        final stock = {
          for (final r in engine.recipes) r.id: engine.stockOf(r, pantry),
        };
        final recipes = engine.recipes
            .where(
              (r) =>
                  q.isEmpty ||
                  r.title.toLowerCase().contains(q) ||
                  r.tags.any((t) => t.toLowerCase().contains(q)) ||
                  r.ingredients.any((i) => i.name.toLowerCase().contains(q)),
            )
            .toList();
        // With a stocked pantry: what can be cooked with it comes first.
        if (pantry.isNotEmpty && q.isEmpty) {
          recipes.sort(
            (a, b) => stock[b.id]!.share.compareTo(stock[a.id]!.share),
          );
        }
        if (engine.recipes.isEmpty) {
          return EmptyHint(
            icon: AppIcons.cookingPot,
            color: color,
            text: tr.mealsCollectFavoriteRecipesWritten,
            action: engine.mayWrite(Collections.recipes)
                ? ColorButton(
                    label: tr.mealsAddRecipe,
                    color: color,
                    onPressed: () => showRecipeEditor(context),
                  )
                : null,
          );
        }
        return ListView(
          padding: EdgeInsets.only(top: 4, bottom: listBottomPadding(context)),
          children: [
            TextField(
              controller: search,
              decoration: InputDecoration(
                prefixIcon: Icon(AppIcons.magnifyingGlass),
                hintText: tr.mealsSearchRecipeIngredient,
              ),
            ),
            const SizedBox(height: 12),
            for (final r in recipes)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: SoftCard(
                  padding: const EdgeInsets.all(12),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => RecipeScreen(recipeId: r.id),
                    ),
                  ),
                  child: Row(
                    children: [
                      SizedBox.square(
                        dimension: 56,
                        child: r.photo == null
                            ? IconBlob(
                                AppIcons.cookingPot,
                                color: color,
                                size: 56,
                              )
                            : CachedImage(r.photo!, thumb: 160, radius: 16),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              r.title,
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            Text(
                              [
                                if (pantry.isNotEmpty && stock[r.id]!.total > 0)
                                  stock[r.id]!.missing.isEmpty
                                      ? tr.mealsEverythingPantry
                                      : tr.mealsHaveTotalPantry(
                                          stock[r.id]!.have.length,
                                          stock[r.id]!.total,
                                        )
                                else
                                  tr.mealsCountIngredients(
                                    r.ingredients.length,
                                  ),
                                if (r.minutes != null) '${r.minutes} min',
                                ...r.tags,
                              ].join(' · '),
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                      if (r.favorite)
                        const Icon(AppIcons.heart, color: Color(0xFFDB4A7E)),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// One recipe with a servings calculator.
class RecipeScreen extends StatefulWidget {
  const RecipeScreen({super.key, required this.recipeId, this.servings});

  final String recipeId;
  final int? servings;

  @override
  State<RecipeScreen> createState() => _RecipeScreenState();
}

class _RecipeScreenState extends State<RecipeScreen> {
  int? _servings;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = FamioColors.of(context).strong(FamioSection.meals);
    return DataBuilder(
      collections: _collections,
      builder: (context, engine) {
        final r = engine.recipe(widget.recipeId);
        if (r == null) {
          return SectionPage(
            section: FamioSection.meals,
            title: tr.commonRecipe,
            body: SizedBox.shrink(),
          );
        }
        final servings = _servings ?? widget.servings ?? r.servings;
        final factor = servings / r.servings;
        final pantry = engine.pantryItems;
        final steps = r.steps
            .split('\n')
            .where((s) => s.trim().isNotEmpty)
            .toList();
        return SectionPage(
          section: FamioSection.meals,
          title: r.title,
          subtitle: [
            if (r.minutes != null) '${r.minutes} min',
            if (r.source.isNotEmpty) r.source,
          ].join(' · '),
          actions: [
            if (engine.mayWrite(Collections.recipes)) ...[
              BubbleButton(
                icon: AppIcons.heart,
                color: r.favorite ? const Color(0xFFDB4A7E) : null,
                tooltip: r.favorite
                    ? tr.mealsNoLongerFavorite
                    : tr.mealsFavorite,
                onPressed: () =>
                    engine.saveRecipe(r.copyWith(favorite: !r.favorite)),
              ),
              const SizedBox(width: 8),
              BubbleButton(
                icon: AppIcons.pencilSimple,
                tooltip: tr.commonEdit,
                onPressed: () => showRecipeEditor(context, existing: r),
              ),
            ],
          ],
          body: ListView(
            padding: EdgeInsets.only(
              top: 4,
              bottom: listBottomPadding(context),
            ),
            children: [
              if (r.photo != null)
                SizedBox(
                  height: 200,
                  child: CachedImage(r.photo!, thumb: 960, radius: 24),
                ),
              const SizedBox(height: 12),
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(tr.mealsServings, style: theme.textTheme.titleMedium),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton.filledTonal(
                        icon: const Text('−', style: TextStyle(fontSize: 20)),
                        tooltip: tr.mealsFewer,
                        onPressed: servings <= 1
                            ? null
                            : () => setState(() => _servings = servings - 1),
                      ),
                      SizedBox(
                        width: 40,
                        child: Text(
                          '$servings',
                          textAlign: TextAlign.center,
                          style: theme.textTheme.titleLarge,
                        ),
                      ),
                      IconButton.filledTonal(
                        icon: const Icon(AppIcons.plus),
                        tooltip: tr.navMore,
                        onPressed: () =>
                            setState(() => _servings = servings + 1),
                      ),
                    ],
                  ),
                ],
              ),
              ListHeading(tr.mealsIngredients),
              SoftCard(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 10,
                ),
                child: Column(
                  children: [
                    for (final i in r.ingredients)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 3),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SizedBox(
                              width: 90,
                              child: Text(
                                i.quantity(factor),
                                style: theme.textTheme.bodyLarge?.copyWith(
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                            Expanded(child: Text(i.name)),
                            if (pantry.isNotEmpty && inPantry(i, pantry))
                              Tooltip(
                                message: tr.mealsPantry,
                                child: Icon(
                                  AppIcons.check,
                                  size: 18,
                                  color: color,
                                ),
                              ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (steps.isNotEmpty)
                    Tooltip(
                      message: tr.mealsCookingModeHint,
                      child: ColorButton(
                        label: tr.mealsCookingMode,
                        icon: AppIcons.chefHat,
                        color: color,
                        onPressed: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => CookingModeScreen(
                              recipe: r,
                              servings: servings,
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (pantry.isNotEmpty &&
                      engine.stockOf(r, pantry).have.isNotEmpty &&
                      engine.stockOf(r, pantry).missing.isNotEmpty)
                    ColorButton(
                      label: tr.mealsMissingItemsShoppingList,
                      icon: AppIcons.basket,
                      color: color,
                      onPressed: () => _toShopping(context, engine, [
                        for (final i in _scaled(r, servings))
                          if (!inPantry(i, pantry)) i,
                      ]),
                    ),
                  ColorButton(
                    label: pantry.isEmpty
                        ? tr.mealsShoppingList
                        : tr.mealsEverythingShoppingList,
                    icon: AppIcons.basket,
                    color: color,
                    onPressed: () =>
                        _toShopping(context, engine, _scaled(r, servings)),
                  ),
                  if (engine.mayWrite(Collections.mealPlan))
                    OutlinedButton.icon(
                      icon: const Icon(AppIcons.calendarBlank),
                      label: Text(tr.mealsSchedule),
                      onPressed: () => showMealEditor(
                        context,
                        day: DateUtils.dateOnly(DateTime.now()),
                        recipe: r,
                        servings: servings,
                      ),
                    ),
                ],
              ),
              RecipeNutrition(recipe: r),
              if (steps.isNotEmpty) ...[
                ListHeading(tr.mealsPreparation),
                for (final (n, step) in steps.indexed)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        CircleAvatar(
                          radius: 13,
                          backgroundColor: color.withValues(alpha: 0.15),
                          child: Text(
                            '${n + 1}',
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: FamioColors.of(context).text(color),
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(child: Text(step.trim())),
                      ],
                    ),
                  ),
              ],
            ],
          ),
        );
      },
    );
  }
}

/// Plans a meal on [day] (a recipe or free text).
Future<void> showMealEditor(
  BuildContext context, {
  required DateTime day,
  PlannedMeal? existing,
  Recipe? recipe,
  int? servings,
}) => showModalBottomSheet<void>(
  context: context,
  useRootNavigator: true,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (_) => _MealEditor(
    day: day,
    existing: existing,
    recipe: recipe,
    servings: servings,
  ),
);

class _MealEditor extends StatefulWidget {
  const _MealEditor({
    required this.day,
    this.existing,
    this.recipe,
    this.servings,
  });

  final DateTime day;
  final PlannedMeal? existing;
  final Recipe? recipe;
  final int? servings;

  @override
  State<_MealEditor> createState() => _MealEditorState();
}

class _MealEditorState extends State<_MealEditor> {
  late DateTime _day = widget.existing?.date ?? widget.day;
  late MealSlot _slot = widget.existing?.slot ?? MealSlot.dinner;

  /// Null for just text; also when the recipe is gone (#482).
  late String? _recipeId = AppScope.engineOf(
    context,
  ).recipe(widget.existing?.recipeId ?? widget.recipe?.id)?.id;
  late final _title = TextEditingController(text: widget.existing?.title);
  late int? _servings = widget.existing?.servings ?? widget.servings;
  String? _titleError;

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  void _save() {
    if (_recipeId == null && _title.text.trim().isEmpty) {
      setState(() => _titleError = tr.commonEnterTitle);
      return;
    }
    AppScope.engineOf(context).saveMeal(
      PlannedMeal(
        id: widget.existing?.id ?? newId(),
        date: _day,
        slot: _slot,
        recipeId: _recipeId,
        title: _recipeId == null ? _title.text.trim() : '',
        servings: _servings,
        note: widget.existing?.note ?? '',
        shoppedRecipeId: widget.existing?.shoppedRecipeId,
        shoppedServings: widget.existing?.shoppedServings,
      ),
    );
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final engine = AppScope.engineOf(context);
    final theme = Theme.of(context);
    final color = FamioColors.of(context).strong(FamioSection.meals);
    final recipes = engine.recipes;
    // Deleted on another device while the editor is open: just text.
    if (engine.recipe(_recipeId) == null) _recipeId = null;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        24,
        16,
        24,
        24 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(tr.mealsPlanMeal, style: theme.textTheme.titleLarge),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                InputChip(
                  avatar: const Icon(AppIcons.calendarBlank, size: 18),
                  label: Text(DateFormat.MMMMEEEEd(appLanguage).format(_day)),
                  onPressed: () async {
                    final picked = await showFamioDatePicker(
                      context: context,
                      initialDate: _day,
                      firstDate: DateTime(2020),
                      lastDate: DateUtils.addDaysToDate(DateTime.now(), 365),
                    );
                    if (picked != null) setState(() => _day = picked);
                  },
                ),
                for (final s in MealSlot.values)
                  ChoiceChip(
                    label: Text(s.label),
                    selected: _slot == s,
                    onSelected: (_) => setState(() => _slot = s),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String?>(
              // The field keeps its value; it must be one of the recipes.
              key: ValueKey(recipes.any((r) => r.id == _recipeId)),
              initialValue: _recipeId,
              isExpanded: true,
              decoration: InputDecoration(labelText: tr.commonRecipe),
              items: [
                DropdownMenuItem(
                  value: null,
                  child: Text(tr.mealsNoRecipeJustText),
                ),
                for (final r in recipes)
                  DropdownMenuItem(value: r.id, child: Text(r.title)),
              ],
              onChanged: (v) => setState(() => _recipeId = v),
            ),
            if (_recipeId == null) ...[
              const SizedBox(height: 12),
              TextField(
                controller: _title,
                autofocus: widget.existing == null && widget.recipe == null,
                textCapitalization: TextCapitalization.sentences,
                onChanged: (_) {
                  if (_titleError != null) setState(() => _titleError = null);
                },
                decoration: InputDecoration(
                  labelText: tr.mealsWhatSDinner,
                  hintText: tr.mealsEGLeftoversOrder,
                  errorText: _titleError,
                ),
              ),
            ] else ...[
              const SizedBox(height: 12),
              // The choices go under the label when they do not fit beside
              // it (large text, #485).
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                runSpacing: 4,
                children: [
                  Text(tr.mealsServings),
                  Wrap(
                    spacing: 4,
                    runSpacing: 4,
                    children: [
                      for (final n in [2, 3, 4, 5, 6])
                        ChoiceChip(
                          label: Text('$n'),
                          selected:
                              (_servings ??
                                  engine.recipe(_recipeId)?.servings) ==
                              n,
                          onSelected: (_) => setState(() => _servings = n),
                        ),
                    ],
                  ),
                ],
              ),
            ],
            const SizedBox(height: 20),
            EditorActions(
              delete: widget.existing != null
                  ? TextButton.icon(
                      icon: const Icon(AppIcons.trash, size: 18),
                      label: Text(tr.commonRemove),
                      style: TextButton.styleFrom(
                        foregroundColor: theme.colorScheme.error,
                      ),
                      onPressed: () {
                        deleteWithUndo(
                          context,
                          what: engine.mealTitle(widget.existing!),
                          collections: const {Collections.mealPlan},
                          delete: () => engine.deleteMeal(widget.existing!.id),
                        );
                        Navigator.pop(context);
                      },
                    )
                  : null,
              save: ColorButton(
                label: tr.commonSave,
                color: color,
                onPressed: _save,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Adds or edits a recipe; can take one from a web page, [importFrom] right
/// away. True once it was saved.
Future<bool> showRecipeEditor(
  BuildContext context, {
  Recipe? existing,
  Uri? importFrom,
}) async =>
    await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) =>
            _RecipeEditor(existing: existing, importFrom: importFrom),
      ),
    ) ??
    false;

class _RecipeEditor extends StatefulWidget {
  const _RecipeEditor({this.existing, this.importFrom});

  final Recipe? existing;
  final Uri? importFrom;

  @override
  State<_RecipeEditor> createState() => _RecipeEditorState();
}

class _RecipeEditorState extends State<_RecipeEditor> with UnsavedInput {
  late final _id = widget.existing?.id ?? newId();
  late final _title = TextEditingController(text: widget.existing?.title);
  late final _servings = TextEditingController(
    text: '${widget.existing?.servings ?? 4}',
  );
  late final _minutes = TextEditingController(
    text: widget.existing?.minutes?.toString() ?? '',
  );
  late final _ingredients = TextEditingController(
    text: widget.existing?.ingredients.map((i) => i.editText).join('\n'),
  );

  /// Ingredients whose line is unchanged keep everything they had: the
  /// exact amount, range and linked product (#401).
  late var _known = [...?widget.existing?.ingredients];
  late final _steps = TextEditingController(text: widget.existing?.steps);
  late final _source = TextEditingController(text: widget.existing?.source);
  late final _tags = TextEditingController(
    text: widget.existing?.tags.join(', '),
  );
  late FileRef? _photo = widget.existing?.photo;
  var _busy = false;

  @override
  Object? get input => [
    _title,
    _servings,
    _minutes,
    _ingredients,
    _steps,
    _source,
    _tags,
    _photo,
    _busy,
  ];

  @override
  bool get prefilled => widget.importFrom != null;

  @override
  void initState() {
    super.initState();
    if (widget.importFrom case final link?) {
      // Without a recipe on the page the address at least stays.
      _source.text = '$link';
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _fetch(link);
      });
    }
  }

  @override
  void dispose() {
    for (final c in [
      _title,
      _servings,
      _minutes,
      _ingredients,
      _steps,
      _source,
      _tags,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _import() async {
    final url = TextEditingController(text: _source.text);
    final address = await showDialog<String>(
      context: context,
      builder: (context) => DisposeWith(
        controllers: [url],
        child: AlertDialog(
          scrollable: true,
          title: Text(tr.mealsRecipeWebsite),
          content: TextField(
            controller: url,
            autofocus: true,
            keyboardType: TextInputType.url,
            decoration: InputDecoration(
              labelText: tr.commonAddress,
              hintText: 'https://www.chefkoch.de/rezepte/…',
              // Asked for, not read on its own: iPhones ask to allow it, and
              // it is no business of Famio what was copied.
              suffixIcon: IconButton(
                icon: const Icon(AppIcons.clipboardList),
                tooltip: tr.mealsPasteLink,
                onPressed: () async {
                  final copied = await Clipboard.getData(Clipboard.kTextPlain);
                  final link = linkIn(copied?.text ?? '');
                  if (link != null) url.text = '$link';
                },
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(tr.commonCancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, url.text.trim()),
              child: Text(tr.commonApply),
            ),
          ],
        ),
      ),
    );
    if (address == null || address.isEmpty || !mounted) return;
    // "www.chefkoch.de/…" without https:// is a web address too (HAU-015).
    final uri = webLink(address);
    if (uri == null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(tr.mealsWebAddressNeeded)));
      return;
    }
    // Without a recipe on the page the address at least stays (HAU-013).
    _source.text = '$uri';
    await _fetch(uri);
  }

  /// Fills the form from the recipe at [uri].
  Future<void> _fetch(Uri uri) async {
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    final api = AppScope.read(context).engine!.api;
    try {
      final r = await importRecipe(uri, id: _id, api: api, direct: !kIsWeb);
      if (!mounted) return;
      final recipe = r.recipe;
      setState(() {
        _title.text = recipe.title;
        _servings.text = '${recipe.servings}';
        _minutes.text = recipe.minutes?.toString() ?? '';
        _ingredients.text = recipe.ingredients
            .map((i) => i.editText)
            .join('\n');
        _known = [..._known, ...recipe.ingredients];
        _steps.text = recipe.steps;
        _source.text = recipe.source;
      });
      // A photo chosen by hand stays. Without the page's photo the recipe is
      // still imported.
      if (r.image case final image? when _photo == null) {
        await _takePhoto(image, api, messenger);
      }
    } on RecipeImportError catch (e) {
      _importFailed(messenger, e, () => _fetch(uri));
    } catch (_) {
      messenger.showSnackBar(SnackBar(content: Text(tr.mealsPageNotReachable)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Says why the page gave no recipe (#570), with another try where one
  /// may help.
  void _importFailed(
    ScaffoldMessengerState messenger,
    RecipeImportError e,
    VoidCallback retry,
  ) {
    final text = switch (e.problem) {
      _ when e.gone => tr.mealsRecipePageGone,
      RecipeImportProblem.refused => switch (e.status) {
        final status? => tr.mealsRecipePageRefused(status),
        null => tr.mealsRecipePageTurnedDown,
      },
      RecipeImportProblem.noRecipe => tr.mealsNoRecipeWasFound,
      RecipeImportProblem.unreachable => tr.mealsPageNotReachable,
    };
    messenger.showSnackBar(
      SnackBar(
        content: Text(text),
        // Goes like any message; another try only on request.
        persist: false,
        action: e.gone
            ? null
            : SnackBarAction(
                label: tr.commonRetry,
                onPressed: () {
                  if (mounted && !_busy) retry();
                },
              ),
      ),
    );
  }

  Future<void> _takePhoto(
    Uri image,
    FamioApiClient api,
    ScaffoldMessengerState messenger,
  ) async {
    final state = AppScope.read(context);
    try {
      final FileRef? photo;
      if (api.isLocal) {
        final loaded = await fetchRecipePhoto(image);
        photo = loaded == null
            ? null
            : await uploadPickedState(
                state,
                PickedFile(loaded.bytes, loaded.name, loaded.mime),
              );
      } else {
        photo = await api.importWebImage(image);
      }
      if (photo == null) {
        messenger.showSnackBar(
          SnackBar(content: Text(tr.mealsPhotoNotImported)),
        );
      } else if (mounted) {
        setState(() => _photo = photo);
      }
    } on ApiError {
      messenger.showSnackBar(SnackBar(content: Text(tr.mealsPhotoNotImported)));
    }
  }

  /// For a recipe imported before Famio took the photo along. Only the photo:
  /// a new import would overwrite what was changed since.
  Future<void> _photoFromSource() async {
    final link = linkIn(_source.text);
    if (link == null) return;
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    final api = AppScope.read(context).engine!.api;
    try {
      final page = await importRecipe(link, id: _id, api: api, direct: !kIsWeb);
      if (page.image case final image?) {
        await _takePhoto(image, api, messenger);
      } else {
        messenger.showSnackBar(
          SnackBar(content: Text(tr.mealsPhotoNotImported)),
        );
      }
    } on RecipeImportError catch (e) {
      _importFailed(messenger, e, _photoFromSource);
    } catch (_) {
      messenger.showSnackBar(SnackBar(content: Text(tr.mealsPageNotReachable)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickPhoto() async {
    final picked = await pickFile(context, imagesOnly: true);
    if (picked == null || !mounted) return;
    setState(() => _busy = true);
    try {
      final ref = await uploadPicked(context, picked);
      setState(() => _photo = ref);
    } on ApiError catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(e.message)));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// An ingredient keeps its product (nutrients) while its name stays.
  Ingredient _keepLink(Ingredient i) {
    final name = i.name.trim().toLowerCase();
    final before = widget.existing?.ingredients
        .where(
          (o) => o.nutrition != null && o.name.trim().toLowerCase() == name,
        )
        .firstOrNull;
    return before == null ? i : i.withNutrition(before.nutrition);
  }

  void _save() {
    if (_title.text.trim().isEmpty) return;
    AppScope.engineOf(context).saveRecipe(
      Recipe(
        id: _id,
        title: _title.text.trim(),
        servings: int.tryParse(_servings.text.trim())?.clamp(1, 50) ?? 4,
        minutes: int.tryParse(_minutes.text.trim()),
        ingredients: [
          for (final line in _ingredients.text.split('\n'))
            if (line.trim().isNotEmpty)
              _known.where((i) => i.editText == line.trim()).firstOrNull ??
                  _keepLink(Ingredient.parse(line)),
        ],
        steps: _steps.text.trim(),
        source: _source.text.trim(),
        photo: _photo,
        tags: [
          for (final t in _tags.text.split(','))
            if (t.trim().isNotEmpty) t.trim(),
        ],
        favorite: widget.existing?.favorite ?? false,
      ),
    );
    Navigator.pop(context, true);
  }

  Future<void> _delete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(tr.commonDeleteName(widget.existing!.title)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(d, false),
            child: Text(tr.commonCancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(d, true),
            child: Text(tr.commonDelete),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final engine = AppScope.engineOf(context);
    deleteWithUndo(
      context,
      what: widget.existing!.title,
      collections: const {Collections.recipes, Collections.mealPlan},
      delete: () => engine.deleteRecipe(widget.existing!.id),
    );
    Navigator.of(context).popUntil((r) => r.isFirst);
  }

  @override
  Widget build(BuildContext context) {
    final color = FamioColors.of(context).strong(FamioSection.meals);
    return SectionPage(
      section: FamioSection.meals,
      title: widget.existing == null ? tr.mealsNewRecipe : tr.mealsEditRecipe,
      actions: [
        ColorButton(
          label: tr.commonSave,
          color: color,
          onPressed: _busy ? null : _save,
        ),
      ],
      body: ListView(
        padding: EdgeInsets.only(top: 8, bottom: listBottomPadding(context)),
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                icon: const Icon(AppIcons.globe),
                label: Text(tr.mealsTakeWebsite),
                onPressed: _busy ? null : _import,
              ),
              OutlinedButton.icon(
                icon: const Icon(AppIcons.camera),
                label: Text(
                  _photo == null ? tr.commonPhoto : tr.mealsChangePhoto,
                ),
                onPressed: _busy ? null : _pickPhoto,
              ),
              ValueListenableBuilder(
                valueListenable: _source,
                builder: (context, source, _) =>
                    _photo != null || linkIn(source.text) == null
                    ? const SizedBox.shrink()
                    : OutlinedButton.icon(
                        icon: const Icon(AppIcons.images),
                        label: Text(tr.mealsPhotoFromSource),
                        onPressed: _busy ? null : _photoFromSource,
                      ),
              ),
              if (_photo != null)
                OutlinedButton.icon(
                  icon: const Icon(AppIcons.trash),
                  label: Text(tr.mealsRemovePhoto),
                  onPressed: _busy ? null : () => setState(() => _photo = null),
                ),
              if (_busy)
                const SizedBox.square(
                  dimension: 24,
                  child: CircularProgressIndicator(strokeWidth: 3),
                ),
            ],
          ),
          if (_photo case final photo?) ...[
            const SizedBox(height: 12),
            SizedBox(
              height: 160,
              child: CachedImage(photo, thumb: 480, radius: 16),
            ),
          ],
          const SizedBox(height: 12),
          TextField(
            controller: _title,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(labelText: tr.commonTitle),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _servings,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(labelText: tr.mealsServings),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TextField(
                  controller: _minutes,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(labelText: tr.mealsMinutes),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _ingredients,
            minLines: 4,
            maxLines: 14,
            decoration: InputDecoration(
              labelText: tr.mealsIngredientsOnePerLine,
              hintText: tr.meals250GFlour500,
              alignLabelWithHint: true,
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _steps,
            minLines: 4,
            maxLines: 20,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(
              labelText: tr.mealsPreparationOneStepPer,
              alignLabelWithHint: true,
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _tags,
            decoration: InputDecoration(
              labelText: tr.mealsTagsOptional,
              hintText: tr.mealsQuickVegetarianKidsFavorite,
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _source,
            decoration: InputDecoration(
              labelText: tr.mealsSourceOptional,
              hintText: tr.mealsWebsiteGrandmaInge,
            ),
          ),
          if (widget.existing != null) ...[
            const SizedBox(height: 28),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                icon: const Icon(AppIcons.trash, size: 18),
                label: Text(tr.mealsDeleteRecipe),
                style: TextButton.styleFrom(
                  foregroundColor: Theme.of(context).colorScheme.error,
                ),
                onPressed: _delete,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
