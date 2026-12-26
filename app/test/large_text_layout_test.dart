import 'dart:convert';

import 'package:famio/src/app.dart';
import 'package:famio/src/app_state.dart';
import 'package:famio/src/data/deadlines.dart';
import 'package:famio/src/data/family_data.dart';
import 'package:famio/src/data/family_extras.dart';
import 'package:famio/src/l10n.dart';
import 'package:famio/src/screens/admin_screens.dart';
import 'package:famio/src/screens/budget_screens.dart';
import 'package:famio/src/screens/deadlines_screen.dart';
import 'package:famio/src/screens/doctor_report_screen.dart';
import 'package:famio/src/screens/kids_screens.dart';
import 'package:famio/src/screens/loans_screen.dart';
import 'package:famio/src/screens/meals_screens.dart';
import 'package:famio/src/screens/medication_screens.dart';
import 'package:famio/src/screens/notes_screen.dart';
import 'package:famio/src/screens/pantry_screens.dart';
import 'package:famio/src/screens/settings_screen.dart';
import 'package:famio/src/screens/sos_screens.dart';
import 'package:famio/src/sos/sos_controller.dart';
import 'package:famio/src/screens/tasks_screen.dart';
import 'package:famio/src/screens/timetable_screen.dart';
import 'package:famio_client/famio_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The app's own fonts: what phones show, not the test font.
Future<void> _loadFonts() async {
  Future<void> load(String family, List<String> assets) async {
    final loader = FontLoader(family);
    for (final a in assets) {
      loader.addFont(rootBundle.load(a));
    }
    await loader.load();
  }

  await load('Nunito', [
    for (final w in [400, 600, 700, 800]) 'assets/fonts/Nunito-$w.ttf',
  ]);
  await load('Fredoka', [
    'assets/fonts/Fredoka-500.ttf',
    'assets/fonts/Fredoka-600.ttf',
  ]);
  await load('Lucide', ['assets/fonts/Lucide.ttf']);
  await load('MaterialIcons', ['fonts/MaterialIcons-Regular.otf']);
}

const _members =
    '[{"id":"m1","username":"mama","displayName":"Mama","isAdmin":true},'
    '{"id":"m2","username":"papa","displayName":"Papa"},'
    '{"id":"k1","username":"mia","displayName":"Mia","role":"child"}]';

const _phone = Size(390, 844);

/// The admin pages' requests: the members.
http.Client _adminApi() => MockClient((request) async {
  final now = DateTime(2026, 11, 1);
  if (request.url.path == '/api/admin/overview') {
    return http.Response(
      jsonEncode(
        ServerOverview(
          version: '2.0.67',
          startedAt: now,
          settings: const ServerSettings(),
          defaults: const ServerSettings(timeZone: 'Europe/Berlin'),
          effective: const ServerSettings(timeZone: 'Europe/Berlin'),
        ).toJson(),
      ),
      200,
      headers: {'content-type': 'application/json'},
    );
  }
  if (request.url.path != '/api/admin/users') {
    return http.Response('{"error":"offline"}', 503);
  }
  final users = [
    AdminUser(
      member: const FamilyMember(
        id: 'm1',
        username: 'mama',
        displayName: 'Mama',
        isAdmin: true,
      ),
      createdAt: now,
      twoFactor: true,
      homeAssistant: true,
      singleSignOn: true,
    ),
  ];
  return http.Response(
    jsonEncode({
      'users': [for (final u in users) u.toJson()],
    }),
    200,
    headers: {'content-type': 'application/json'},
  );
});

/// Pages with large text (200 %) and on narrow screens (#485, #381):
/// nothing may overflow – any overflow fails the test – and labels keep
/// room beside their choices.
void main() {
  setUpAll(() async {
    await initializeDateFormatting('de');
    await _loadFonts();
  });

  late SyncEngine engine;

  Future<void> open(
    WidgetTester tester, {
    Size size = _phone,
    double text = 2,
    String me = 'm1',
    http.Client? api,
  }) async {
    tester.view.physicalSize = size * 2;
    tester.view.devicePixelRatio = 2;
    tester.platformDispatcher.textScaleFactorTestValue = text;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    SharedPreferences.setMockInitialValues({
      'tour.offered': true,
      'tips.off': true,
    });
    FlutterSecureStorage.setMockInitialValues({});
    final state = AppState();
    await state.init();
    engine = SyncEngine(
      store: LocalStore.open(':memory:')..setMeta('members', _members),
      api: FamioApiClient('localhost:1', httpClient: api),
      memberId: me,
    );
    state
      ..me = engine.members.firstWhere((m) => m.id == me)
      ..engine = engine;
    await tester.pumpWidget(FamioApp(state: state));
    await tester.pumpAndSettle();
  }

  BuildContext top(WidgetTester tester) =>
      tester.element(find.byType(Scaffold).last);

  Future<void> push(WidgetTester tester, Widget page) async {
    Navigator.of(
      tester.element(find.byType(Scaffold).first),
    ).push(MaterialPageRoute<void>(builder: (_) => page));
    await tester.pumpAndSettle();
  }

  Future<void> scroll(WidgetTester tester, [int times = 4]) async {
    for (var i = 0; i < times; i++) {
      await tester.drag(
        find.byType(Scrollable).last,
        const Offset(0, -400),
        warnIfMissed: false,
      );
      await tester.pumpAndSettle();
    }
  }

  testWidgets('task editor: delete and save', (tester) async {
    await open(tester);
    engine.saveTask(
      Task(id: 't', title: 'Fahrrad', createdAt: DateTime(2026, 11, 1)),
    );
    await push(tester, const TasksScreen());
    await tester.tap(find.text('Fahrrad'));
    await tester.pumpAndSettle();
    await scroll(tester);
    expect(find.text('Speichern'), findsOneWidget);
  });

  testWidgets('deadline editor: choices and buttons', (tester) async {
    await open(tester);
    engine.saveDeadlineWithBudget(
      Deadline(
        id: 'dl',
        title: 'Handyvertrag',
        due: DateTime.now().add(const Duration(days: 40)),
        area: DeadlineArea.contract,
        noticeMonths: 3,
        monthlyCents: 3999,
        leadDays: 60,
      ),
    );
    await push(tester, const DeadlinesScreen());
    showDeadlineEditor(top(tester), existing: engine.deadlines.single);
    await tester.pumpAndSettle();
    await scroll(tester, 6);
    // The label keeps a line of its own above its choice.
    final label = tester.getRect(find.text('Erinnern'));
    expect(label.width, greaterThan(100));
  });

  testWidgets('budget: categories with their amounts', (tester) async {
    await open(tester);
    engine.saveBudgetSettings(
      const BudgetSettings(
        limits: {'Lebensmittel': 60000, 'Versicherungen': 25000},
      ),
    );
    engine.saveBudgetEntry(
      BudgetEntry(
        id: 'b1',
        date: DateTime.now(),
        cents: 123456,
        category: 'Lebensmittel',
        note: 'Wocheneinkauf',
      ),
    );
    await push(tester, const BudgetScreen());
    await scroll(tester, 2);
    // A booking keeps its note on one line, not a letter column beside
    // its amount.
    expect(tester.getRect(find.text('Wocheneinkauf')).width, greaterThan(150));
  });

  testWidgets('meal editor: servings and buttons', (tester) async {
    await open(tester);
    engine.saveRecipe(
      const Recipe(
        id: 'r',
        title: 'Gemüselasagne',
        servings: 4,
        ingredients: [Ingredient(name: 'Zucchini', amount: 2)],
        steps: 'Schichten und backen.',
      ),
    );
    final today = DateUtils.dateOnly(DateTime.now());
    engine.saveMeal(
      PlannedMeal(
        id: 'p',
        date: today,
        slot: MealSlot.breakfast,
        recipeId: 'r',
      ),
    );
    await push(tester, const MealsScreen());
    showMealEditor(
      top(tester),
      day: today,
      existing: engine
          .plannedMeals(today, today.add(const Duration(days: 1)))
          .single,
    );
    await tester.pumpAndSettle();
  });

  for (final (size, text) in [(_phone, 2.0), (const Size(320, 700), 1.0)]) {
    testWidgets('medication: history and what is missing at ${size.width}, '
        'text $text', (tester) async {
      await open(tester, size: size, text: text);
      final plan = Medication(
        id: 'med',
        name: 'Ibuprofen',
        start: DateTime(2026),
        asNeeded: true,
        stock: 12,
        careIds: const ['m1', 'm2'],
      );
      engine
        ..saveMedication(plan)
        ..recordIntake(plan)
        ..recordIntake(
          plan,
          scheduled: DateTime(2026, 11, 1, 8),
          skipped: true,
        );
      await push(tester, const MedicationScreen());
      await tester.tap(find.text('Ibuprofen'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, tr.medsPiecesStock),
        'zwanzig',
      );
      await tester.enterText(
        find.widgetWithText(TextField, tr.medsPiecesPerDose),
        'eine',
      );
      await tester.tap(find.byTooltip(tr.commonSave));
      await tester.pumpAndSettle();
      expect(find.text(tr.commonNumberNeeded), findsNWidgets(2));
      await tester.ensureVisible(find.byTooltip(tr.medsIntakeDelete).last);
      await tester.pumpAndSettle();
      expect(find.byTooltip(tr.medsIntakeDelete), findsNWidgets(2));
      // The time keeps room beside the two buttons.
      expect(
        tester.getSize(find.textContaining('Genommen ')).width,
        greaterThan(120),
      );
    });
  }

  testWidgets('recipe on a narrow screen: servings', (tester) async {
    await open(tester, size: const Size(320, 700));
    engine.saveRecipe(
      const Recipe(
        id: 'r',
        title: 'Gemüselasagne',
        servings: 4,
        ingredients: [Ingredient(name: 'Zucchini', amount: 2)],
        steps: 'Schichten und backen.',
      ),
    );
    await push(tester, const RecipeScreen(recipeId: 'r'));
  });

  testWidgets('report for the doctor: period, parts and button', (
    tester,
  ) async {
    await open(tester);
    final today = DateUtils.dateOnly(DateTime.now());
    engine
      ..saveChild(
        Child(
          id: 'c1',
          name: 'Emil',
          birthDate: DateUtils.addDaysToDate(today, -150),
        ),
      )
      ..saveChildLog(
        ChildLog(
          id: 'l1',
          childId: 'c1',
          kind: LogKind.temperature,
          start: today.add(const Duration(hours: 8)),
          temperatureC: 38.6,
        ),
      );
    // The log offers it in a card.
    await push(tester, const ChildScreen(childId: 'c1'));
    final card = find.text('Bericht für den Arzt');
    await tester.dragUntilVisible(
      card,
      find.byType(Scrollable).last,
      const Offset(0, -300),
    );
    await tester.pumpAndSettle();
    await tester.tap(card);
    await tester.pumpAndSettle();
    expect(find.byType(DoctorReportScreen), findsOneWidget);
    // A part keeps the width of a line beside its box.
    final fever = find.text('Fieber und Temperatur');
    await tester.dragUntilVisible(
      fever,
      find.byType(Scrollable).last,
      const Offset(0, -300),
    );
    await tester.pumpAndSettle();
    expect(tester.getRect(fever).width, greaterThan(150));
    await scroll(tester, 6);
    expect(find.text('PDF erstellen'), findsOneWidget);
  });

  for (final size in [_phone, const Size(320, 700)]) {
    testWidgets('timetable at ${size.width}: children, week, one lesson, a day '
        'off', (tester) async {
      await open(tester, size: size);
      final now = DateTime.now();
      for (final (id, name) in [('c1', 'Johanna-Sophie'), ('c2', 'Ben')]) {
        engine.saveChild(
          Child(id: id, name: name, birthDate: DateTime(now.year - 9, 3, 1)),
        );
      }
      final monday = DateTime(now.year, now.month, now.day - now.weekday + 8);
      var t = const Timetable(childId: 'c1', school: 'Grundschule am Park, 3b');
      for (var day = 1; day <= 5; day++) {
        t = t.withLesson(day, 0, 'Naturwissenschaften', 'Raum 204');
      }
      engine.saveTimetable(
        t
            .withBring('Naturwissenschaften', 'Lupe, Heft und Schutzbrille')
            .withChange(
              LessonChange(date: Timetable.dateKey(monday), period: 0),
            ),
      );
      await push(tester, const TimetableScreen());
      await scroll(tester, 2);
      await tester.ensureVisible(find.text('Johanna-Sophie').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Johanna-Sophie').first);
      await tester.pumpAndSettle();
      final head = find.descendant(
        of: find.byType(Table),
        matching: find.text('${monday.day}.${monday.month}.'),
      );
      // On weekends the coming week is there already.
      if (head.evaluate().isEmpty) {
        await tester.tap(find.byTooltip(tr.timetableNextWeek));
        await tester.pumpAndSettle();
      }
      final cells = find.descendant(
        of: find.byType(Table),
        matching: find.text('Naturwissenschaften'),
      );
      await tester.ensureVisible(cells.first);
      await tester.pumpAndSettle();
      await tester.tap(cells.first);
      await tester.pumpAndSettle();
      // Once and every week.
      for (final label in [
        tr.timetableOnlyOn('${monday.day}.${monday.month}.'),
        tr.timetableEveryWeek,
      ]) {
        await tester.ensureVisible(find.text(label));
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
      }
      await tester.ensureVisible(find.text(tr.commonCancel));
      await tester.tap(find.text(tr.commonCancel));
      await tester.pumpAndSettle();
      await tester.ensureVisible(head);
      await tester.pumpAndSettle();
      await tester.tap(head);
      await tester.pumpAndSettle();
      await tester.tap(find.text(tr.commonCancel));
      await tester.pumpAndSettle();
      await scroll(tester);
      await tester.pump(const Duration(seconds: 1));
    });
  }

  testWidgets('loan editor, normal text: who of us', (tester) async {
    await open(tester, text: 1);
    await push(tester, const LoansScreen());
    showLoanEditor(top(tester), engine);
    await tester.pumpAndSettle();
  });

  testWidgets('admin: member badges', (tester) async {
    await open(tester, api: _adminApi());
    await push(tester, const AdminScreen());
    expect(find.text('Zwei-Faktor'), findsOneWidget);
  });

  testWidgets('pantry: heading with its action', (tester) async {
    await open(tester);
    engine.savePantryItem(
      const PantryItem(id: 'p1', name: 'Spaghetti', amount: 0, minAmount: 1),
    );
    await push(tester, const PantryScreen());
  });

  testWidgets('a running emergency: all buttons within reach', (tester) async {
    await open(tester);
    final sos = SosController(engine, device: 'Telefon')
      ..step = SosStep.local
      ..callNumber = '0152 222';
    addTearDown(sos.dispose);
    await push(tester, SosActiveScreen(controller: sos));
    await tester.scrollUntilVisible(
      find.text(tr.sosBackFamioAlarmKeeps),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text(tr.sosIAmSafeEnd).hitTestable(), findsOneWidget);
  });

  testWidgets('emergency setup: whom the button calls', (tester) async {
    await open(tester);
    await push(tester, const SosSettingsScreen());
    await scroll(tester, 4);
    // Each name keeps the width of a line (not a letter per line).
    expect(tester.getRect(find.text('Papa').last).width, greaterThan(40));
  });

  testWidgets('settings on an iPad split view (320 pt)', (tester) async {
    await open(tester, size: const Size(320, 1032));
    await push(tester, const SettingsScreen());
    await scroll(tester, 8);
  });

  for (final (role, me) in [('admin', 'm1'), ('child', 'k1')]) {
    testWidgets(
      'start page on an iPad split view (320 pt), $role',
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
      (tester) async {
        await open(tester, size: const Size(320, 1032), text: 1, me: me);
        expect(find.byType(Scaffold), findsWidgets);
      },
    );
  }

  testWidgets('color choices: 48 to tap and named', (tester) async {
    await open(tester, text: 1);
    await push(tester, const NotesScreen());
    showNoteEditor(top(tester));
    await tester.pumpAndSettle();
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    expect(find.bySemanticsLabel(RegExp(r'^Farbe 1 von \d+$')), findsOne);
  });

  testWidgets('profile colors: 48 to tap and named', (tester) async {
    await open(tester, text: 1);
    await push(tester, const SettingsScreen());
    showProfileEditor(top(tester));
    await tester.pumpAndSettle();
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
  });
}
