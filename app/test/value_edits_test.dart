// Opening an editor and saving something else leaves the numbers in it as
// they are; what is no number is told (#653, #654).
import 'dart:async';
import 'dart:convert';

import 'package:famio/src/app.dart';
import 'package:famio/src/app_state.dart';
import 'package:famio/src/data/deadlines.dart';
import 'package:famio/src/data/family_data.dart';
import 'package:famio/src/data/family_extras.dart';
import 'package:famio/src/format.dart';
import 'package:famio/src/l10n.dart';
import 'package:famio/src/screens/deadlines_screen.dart';
import 'package:famio/src/screens/kids_log_screens.dart';
import 'package:famio/src/screens/kids_screens.dart';
import 'package:famio/src/screens/medication_screens.dart';
import 'package:famio_client/famio_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

const mama = FamilyMember(id: 'm1', username: 'mama', displayName: 'Mama');

DateTime get today => DateUtils.dateOnly(DateTime.now());

void main() {
  setUpAll(() async {
    await initializeDateFormatting('de');
    await initializeDateFormatting('en');
  });

  SyncEngine newEngine() => SyncEngine(
    store: LocalStore.open(':memory:')
      ..setMeta('members', jsonEncode([mama.toJson()])),
    api: FamioApiClient('localhost:1'),
    memberId: mama.id,
  );

  test('numbers for fields', () {
    addTearDown(() => useLanguage('de'));
    useLanguage('de');
    expect(exact(3.45), '3,45');
    expect(exact(20), '20');
    expect(exact(100.0), '100');
    expect(exact(0.25), '0,25');
    expect(exact(20 - 3 * 0.1), '19,7');
    expect(exact(51.256, 2), '51,26');
    useLanguage('en');
    expect(exact(3.45), '3.45');
    expect(plainNumber(' 0,5 '), 0.5);
    expect(plainNumber('2.5'), 2.5);
    for (final text in ['', '20 Stück', '-3', 'NaN', '1e5', '1,2,3']) {
      expect(plainNumber(text), isNull, reason: text);
    }
  });

  group('editors', () {
    late SyncEngine engine;
    late BuildContext page;

    Future<void> boot(WidgetTester tester) async {
      tester.view.physicalSize = const Size(1200, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      engine = newEngine();
      final state = AppState();
      await state.init();
      state
        ..me = mama
        ..engine = engine;
      await tester.pumpWidget(FamioApp(state: state));
      await tester.pump();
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
    }

    Finder field(String label) => find.widgetWithText(TextField, label);
    Future<void> done(WidgetTester tester) =>
        tester.pump(const Duration(seconds: 5));

    final baby = Child(
      id: 'c1',
      name: 'Emil',
      birthDate: DateUtils.addDaysToDate(today, -150),
    );

    Medication plan({double perDose = 1, double? stock}) => Medication(
      id: 'med',
      name: 'Ibuprofen',
      start: DateTime(2026),
      times: const ['08:00'],
      perDose: perDose,
      stock: stock,
      stockAt: stock == null ? null : DateTime(2026),
      careIds: const ['m1'],
    );

    testWidgets('another number per dose holds from now on', (tester) async {
      await boot(tester);
      final before = plan(perDose: 2, stock: 60);
      engine.saveMedication(before);
      for (var day = 1; day <= 20; day++) {
        engine.recordIntake(before, scheduled: DateTime(2026, 2, day, 8));
      }
      double left() {
        final m = engine.medication('med')!;
        return m.left(engine.takenSinceCount(m))!;
      }

      expect(left(), 20);
      unawaited(showMedicationEditor(page, medication: before));
      await tester.pumpAndSettle();
      await tester.enterText(field(tr.medsPiecesPerDose), '1');
      await tester.tap(find.byTooltip(tr.commonSave));
      await tester.pumpAndSettle();
      expect(engine.medication('med')!.perDose, 1);
      expect(left(), 20, reason: 'what was taken before does not change');
      await done(tester);
    });

    testWidgets('a quarter tablet stays one', (tester) async {
      await boot(tester);
      engine.saveMedication(plan(perDose: 0.25));
      unawaited(
        showMedicationEditor(page, medication: engine.medication('med')),
      );
      await tester.pumpAndSettle();
      expect(find.text('0,25'), findsOneWidget);
      await tester.enterText(field(tr.commonNotes), 'zum Essen');
      await tester.tap(find.byTooltip(tr.commonSave));
      await tester.pumpAndSettle();
      expect(engine.medication('med')!.notes, 'zum Essen');
      expect(engine.medication('med')!.perDose, 0.25);
      await done(tester);
    });

    testWidgets('measurements of a check-up stay as entered', (tester) async {
      await boot(tester);
      engine
        ..saveChild(baby)
        ..saveChildEntry(
          ChildEntry(
            id: 'u1',
            childId: 'c1',
            kind: ChildEntryKind.checkup,
            refId: 'u1',
            date: baby.birthDate,
            weightKg: 3.45,
            heightCm: 51.25,
          ),
        );
      Future<void> edit() async {
        unawaited(
          showEntryEditor(
            page,
            child: baby,
            kind: ChildEntryKind.checkup,
            refId: 'u1',
            existing: engine.childEntries('c1').single,
          ),
        );
        await tester.pumpAndSettle();
      }

      await edit();
      await tester.tap(find.text(tr.commonSave).last);
      await tester.pumpAndSettle();
      var entry = engine.childEntries('c1').single;
      expect(entry.weightKg, 3.45);
      expect(entry.heightCm, 51.25);

      // No number: told, and nothing of it is lost.
      await edit();
      await tester.enterText(field(tr.kidsWeightKg), '3,5 kg');
      await tester.tap(find.text(tr.commonSave).last);
      await tester.pumpAndSettle();
      expect(find.text(tr.commonNumberNeeded), findsOneWidget);
      expect(engine.childEntries('c1').single.weightKg, 3.45);
      await tester.enterText(field(tr.kidsWeightKg), '3,5');
      await tester.pump();
      expect(find.text(tr.commonNumberNeeded), findsNothing);
      await tester.tap(find.text(tr.commonSave).last);
      await tester.pumpAndSettle();
      entry = engine.childEntries('c1').single;
      expect(entry.weightKg, 3.5);
      expect(entry.heightCm, 51.25);
      await done(tester);
    });

    testWidgets('a log entry keeps its temperature and interval', (
      tester,
    ) async {
      await boot(tester);
      engine
        ..saveChild(baby)
        ..saveChildLog(
          ChildLog(
            id: 't',
            childId: 'c1',
            kind: LogKind.temperature,
            start: DateTime(2026, 11, 2, 8),
            temperatureC: 38.45,
          ),
        )
        ..saveChildLog(
          ChildLog(
            id: 'm',
            childId: 'c1',
            kind: LogKind.medication,
            start: DateTime(2026, 11, 2, 9),
            medication: 'Saft',
            minIntervalHours: 4.25,
          ),
        );
      ChildLog log(String id) =>
          engine.childLogs('c1').firstWhere((l) => l.id == id);
      for (final id in ['t', 'm']) {
        unawaited(
          showLogEditor(
            page,
            child: baby,
            kind: log(id).kind,
            existing: log(id),
          ),
        );
        await tester.pumpAndSettle();
        if (id == 'm') {
          await tester.enterText(field(tr.kidsLogMinIntervalHours), '4 bis 6');
          await tester.tap(find.text(tr.commonSave).last);
          await tester.pumpAndSettle();
          expect(find.text(tr.commonNumberNeeded), findsOneWidget);
          await tester.enterText(field(tr.kidsLogMinIntervalHours), '4,25');
        }
        await tester.tap(find.text(tr.commonSave).last);
        await tester.pumpAndSettle();
      }
      expect(log('t').temperatureC, 38.45);
      expect(log('m').minIntervalHours, 4.25);
      await done(tester);
    });

    testWidgets('a contract: no amount is told, another price asks', (
      tester,
    ) async {
      await boot(tester);
      final now = DateTime.now();
      Deadline contract(int cents) => Deadline(
        id: 'phone',
        title: 'Handy',
        due: DateTime(now.year + 1, 6, 30),
        area: DeadlineArea.contract,
        monthlyCents: cents,
        inBudget: true,
      );
      final since = DateTime(now.year, now.month - 3);
      engine.saveDeadlineWithBudget(contract(3990), now: since);
      int booked(DateTime month) => engine.budgetEntries
          .where((e) => e.inMonth(month))
          .fold(0, (sum, e) => sum + e.cents);
      expect(booked(since), 3990);

      unawaited(showDeadlineEditor(page, existing: engine.deadlines.single));
      await tester.pumpAndSettle();
      await tester.enterText(field(tr.contractMonthly), 'vierzig');
      await tester.tap(find.text(tr.commonSave).last);
      await tester.pumpAndSettle();
      expect(find.text(tr.budgetPleaseEnterAmount), findsOneWidget);
      expect(booked(since), 3990);

      await tester.enterText(field(tr.contractMonthly), '44,90');
      await tester.tap(find.text(tr.commonSave).last);
      await tester.pumpAndSettle();
      expect(find.text(tr.budgetNewAmountFromWhen), findsOneWidget);
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(FilledButton),
        ),
      );
      await tester.pumpAndSettle();
      expect(booked(since), 3990);
      expect(booked(now), 4490);
      await done(tester);
    });
  });
}
