// Doses entered by mistake can be taken back or corrected, what is typed is
// not dropped silently, and a changed time does not open today's dose again
// (#481).
import 'dart:async';
import 'dart:convert';

import 'package:famio/src/app.dart';
import 'package:famio/src/app_state.dart';
import 'package:famio/src/data/family_extras.dart';
import 'package:famio/src/l10n.dart';
import 'package:famio/src/screens/medication_screens.dart';
import 'package:famio_client/famio_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

const mama = FamilyMember(id: 'm1', username: 'mama', displayName: 'Mama');
const papa = FamilyMember(id: 'm2', username: 'papa', displayName: 'Papa');

DateTime get today => DateUtils.dateOnly(DateTime.now());

Medication plan({
  List<String> times = const [],
  double? stock,
  DateTime? stockAt,
}) => Medication(
  id: 'med',
  name: 'Ibuprofen',
  start: DateTime(2026),
  times: times,
  asNeeded: times.isEmpty,
  stock: stock,
  stockAt: stockAt,
  careIds: const ['m1', 'm2'],
);

void main() {
  setUpAll(() => initializeDateFormatting('de'));

  SyncEngine newEngine() => SyncEngine(
    store: LocalStore.open(':memory:')
      ..setMeta(
        'members',
        jsonEncode([
          for (final m in [mama, papa]) m.toJson(),
        ]),
      ),
    api: FamioApiClient('localhost:1'),
    memberId: mama.id,
  );

  group('a changed time', () {
    late SyncEngine engine;
    setUp(() => engine = newEngine());
    tearDown(() => engine.dispose());

    DateTime at(int hour) => DateTime(today.year, today.month, today.day, hour);

    test('keeps a dose taken today taken', () {
      final before = plan(times: ['08:00', '20:00'], stock: 10);
      engine
        ..saveMedication(before)
        ..recordIntake(before, scheduled: at(8));
      final taken = engine.intakeAt(before, at(8))!;

      final after = plan(times: ['09:00', '20:00'], stock: 10);
      engine.saveMedication(after, opened: before);
      final moved = engine.intakeAt(after, at(9));
      expect(moved, isNotNull, reason: 'the dose would be open again');
      expect(moved!.at, taken.at);
      expect(moved.scheduled, at(9));
      expect(moved.skipped, isFalse);
      expect(engine.intakeAt(after, at(20)), isNull);
      // Still one dose, for everyone who cares for the plan.
      expect(engine.intakes('med'), hasLength(1));
      expect(engine.takenSinceCount(after), 1);
      expect(
        engine.record(Collections.medicationIntakes, moved.id)!.visibleTo,
        unorderedEquals(['m1', 'm2']),
      );

      // And back again.
      engine.saveMedication(before, opened: after);
      expect(engine.intakeAt(before, at(8)), isNotNull);
      expect(engine.intakes('med'), hasLength(1));
    });

    test('goes to the nearest new time; open doses stay open', () {
      final before = plan(times: ['08:00', '14:00']);
      engine
        ..saveMedication(before)
        ..recordIntake(before, scheduled: at(14), skipped: true);
      final after = plan(times: ['07:00', '15:00', '21:00']);
      engine.saveMedication(after, opened: before);
      expect(engine.intakeAt(after, at(7)), isNull);
      expect(engine.intakeAt(after, at(15))?.skipped, isTrue);
      expect(engine.intakeAt(after, at(21)), isNull);
    });

    test('leaves the days before and removed times alone', () {
      final before = plan(times: ['08:00', '20:00']);
      final yesterday = DateTime(today.year, today.month, today.day - 1, 8);
      engine
        ..saveMedication(before)
        ..recordIntake(before, scheduled: yesterday)
        ..recordIntake(before, scheduled: at(8));
      // One time less, none new: the entry stays in the history.
      final fewer = plan(times: ['20:00']);
      engine.saveMedication(fewer, opened: before);
      expect(engine.intakeAt(before, yesterday), isNotNull);
      expect(engine.intakeAt(before, at(8)), isNotNull);
      expect(engine.intakeAt(fewer, at(20)), isNull);
    });
  });

  group('on screen', () {
    late SyncEngine engine;

    Future<void> open(WidgetTester tester, Medication m) async {
      tester.view.physicalSize = const Size(1200, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      engine = newEngine()..saveMedication(m);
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
              MaterialPageRoute<void>(builder: (_) => const MedicationScreen()),
            ),
      );
      await tester.pumpAndSettle();
    }

    Future<void> openEditor(WidgetTester tester) async {
      // Today's doses come first, the plans below.
      await tester.tap(find.text('Ibuprofen').last);
      await tester.pumpAndSettle();
    }

    Finder field(String label) => find.widgetWithText(TextField, label);

    Future<void> save(WidgetTester tester) async {
      await tester.tap(find.byTooltip(tr.commonSave));
      await tester.pumpAndSettle();
    }

    testWidgets('an as-needed dose is taken back at once', (tester) async {
      await open(tester, plan());
      await tester.tap(find.text(tr.medsTakenNow));
      await tester.pumpAndSettle();
      expect(engine.intakes('med'), hasLength(1));
      expect(find.textContaining('Ibuprofen: um '), findsOneWidget);

      await tester.tap(find.text(tr.commonUndo));
      await tester.pumpAndSettle();
      expect(engine.intakes('med'), isEmpty);
      expect(find.text(tr.medsNotTakenYet), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('the history corrects the time and deletes', (tester) async {
      await open(tester, plan());
      final id = engine.recordIntake(plan());
      engine.moveIntake(id, today);
      await tester.pumpAndSettle();
      await openEditor(tester);

      // 23:59 is still to come: it was last night.
      await tester.tap(find.byTooltip(tr.medsIntakeChangeTime));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.keyboard_outlined));
      await tester.pumpAndSettle();
      final fields = find.descendant(
        of: find.byType(Dialog),
        matching: find.byType(TextField),
      );
      await tester.enterText(fields.at(0), '23');
      await tester.pump();
      await tester.enterText(fields.at(1), '59');
      await tester.pump();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      final corrected = engine.intakes('med').single;
      expect(corrected.id, id);
      expect(corrected.byId, 'm1');
      expect(
        corrected.at,
        DateTime(today.year, today.month, today.day - 1, 23, 59),
      );

      await tester.tap(find.byTooltip(tr.medsIntakeDelete));
      await tester.pumpAndSettle();
      expect(engine.intakes('med'), isEmpty);
      expect(find.byTooltip(tr.medsIntakeDelete), findsNothing);
      await tester.tap(find.text(tr.commonUndo));
      await tester.pumpAndSettle();
      expect(engine.intakes('med').single.at, corrected.at);
      expect(find.byTooltip(tr.medsIntakeDelete), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('a stock with words is told, not dropped', (tester) async {
      await open(
        tester,
        plan(times: ['08:00'], stock: 12, stockAt: DateTime(2026, 6)),
      );
      await openEditor(tester);
      for (final text in ['20 Stück', '-3', 'NaN']) {
        await tester.enterText(field(tr.medsPiecesStock), text);
        await save(tester);
        expect(find.text(tr.commonNumberNeeded), findsOneWidget, reason: text);
        expect(engine.medication('med')!.stock, 12, reason: text);
      }
      // Half a tablet is fine, none is not.
      await tester.enterText(field(tr.medsPiecesStock), '20');
      await tester.enterText(field(tr.medsPiecesPerDose), '0');
      await save(tester);
      expect(find.text(tr.commonNumberNeeded), findsOneWidget);
      await tester.enterText(field(tr.medsPiecesPerDose), '0,5');
      await save(tester);
      expect(find.byTooltip(tr.commonSave), findsNothing, reason: 'closed');
      expect(engine.medication('med')!.stock, 20);
      expect(engine.medication('med')!.perDose, 0.5);
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('an emptied stock is no longer counted', (tester) async {
      await open(tester, plan(times: ['08:00'], stock: 12));
      await openEditor(tester);
      await tester.enterText(field(tr.medsPiecesStock), '');
      await save(tester);
      expect(engine.medication('med')!.stock, isNull);
      await tester.pump(const Duration(seconds: 5));
    });
  });
}
