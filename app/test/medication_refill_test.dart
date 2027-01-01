// "Bald nachkaufen": on a fixed day, then once a day, and only while the
// plan needs more than there is (#725).
import 'package:clock/clock.dart';
import 'package:famio/src/app.dart';
import 'package:famio/src/app_state.dart';
import 'package:famio/src/data/family_extras.dart';
import 'package:famio/src/reminders/reminder_service.dart';
import 'package:famio/src/screens/medication_screens.dart';
import 'package:famio_client/famio_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUpAll(() => initializeDateFormatting('de'));

  SyncEngine newEngine() => SyncEngine(
    store: LocalStore.open(':memory:'),
    api: FamioApiClient('localhost:1'),
    memberId: 'm',
  );

  /// The dose of [at], ticked off then.
  void taken(SyncEngine e, Medication m, DateTime at) => e.put(
    Collections.medicationIntakes,
    m.intakeId(at),
    MedicationIntake(
      id: m.intakeId(at),
      medicationId: m.id,
      at: at,
      byId: 'm',
      scheduled: at,
    ).toData(visibleTo: const ['m']),
  );

  /// As planned whenever Famio is opened.
  List<DueReminder> refills(SyncEngine e, DateTime now) => [
    for (final r in familyReminders(
      e,
      from: now,
      to: now.add(const Duration(days: 14)),
    ))
      if (r.key.startsWith('med-refill:')) r,
  ];

  // One tablet a day, 20 from 1 January on: the last one on the 20th.
  final daily = Medication(
    id: 'med',
    name: 'Blutdrucktablette',
    times: const ['07:30'],
    start: DateTime(2027, 1, 1),
    stock: 20,
    stockAt: DateTime(2026, 12, 31, 20),
    careIds: const ['m'],
  );

  // Ten days of two a day, and just enough of them.
  final course = Medication(
    id: 'ab',
    name: 'Antibiotikum',
    times: const ['08:00', '20:00'],
    start: DateTime(2026, 12, 20),
    end: DateTime(2026, 12, 29),
    stock: 20,
    stockAt: DateTime(2026, 12, 19, 20),
    careIds: const ['m'],
  );

  for (final (hour, minute) in [(7, 30), (8, 55), (9, 5), (12, 0), (22, 0)]) {
    test('opened every day at $hour:$minute', () {
      final e = newEngine()..saveMedication(daily);
      final fired = <DateTime, String?>{};
      for (var d = 1; d <= 23; d++) {
        final now = DateTime(2027, 1, d, hour, minute);
        if (d <= 20) taken(e, daily, DateTime(2027, 1, d, 7, 30));
        final next = DateTime(2027, 1, d + 1, hour, minute);
        for (final r in refills(e, now)) {
          if (!r.at.isBefore(next)) continue;
          expect(fired, isNot(contains(r.at)));
          fired[r.at] = r.body;
        }
      }
      // From the day on which it lasts another week, each morning.
      expect(fired.keys, [
        for (var d = 13; d <= (hour < 9 ? 23 : 24); d++)
          DateTime(2027, 1, d, 9),
      ]);
      expect(
        fired[DateTime(2027, 1, 13, 9)],
        'Der Vorrat reicht noch etwa 7 Tage.',
      );
      expect(
        fired[DateTime(2027, 1, 19, 9)],
        'Der Vorrat reicht noch etwa 1 Tag.',
      );
      expect(fired[DateTime(2027, 1, 20, 9)], 'Der Vorrat geht heute zu Ende.');
      expect(fired[DateTime(2027, 1, 21, 9)], 'Der Vorrat reicht nicht mehr.');
    });
  }

  test('opened again and again before nine: that morning all the same', () {
    final e = newEngine()..saveMedication(daily);
    for (var d = 1; d <= 14; d++) {
      taken(e, daily, DateTime(2027, 1, d, 7, 30));
    }
    for (final minute in [31, 45, 59]) {
      expect(refills(e, DateTime(2027, 1, 14, 8, minute)).map((r) => r.at), [
        DateTime(2027, 1, 14, 9),
        DateTime(2027, 1, 15, 9),
      ]);
    }
    // And no second one later that day.
    expect(
      refills(e, DateTime(2027, 1, 14, 9, 1)).first.at,
      DateTime(2027, 1, 15, 9),
    );
  });

  test('not opened for a while: planned for the day it gets low', () {
    final e = newEngine()..saveMedication(daily);
    expect(refills(e, DateTime(2027, 1, 1, 12)).map((r) => r.at), [
      DateTime(2027, 1, 13, 9),
      DateTime(2027, 1, 14, 9),
    ]);
  });

  test('a course with just enough, during it and after it', () {
    final e = newEngine()..saveMedication(course);
    for (var d = 0; d < 10; d++) {
      final day = DateTime(2026, 12, 20 + d);
      for (final at in course.dosesOn(day)) {
        taken(e, course, at);
      }
      expect(refills(e, DateTime(2026, 12, 20 + d, 21)), isEmpty, reason: '$d');
    }
    expect(refills(e, DateTime(2027, 1, 20, 21)), isEmpty);
  });

  test('a course with too few, until its last day', () {
    final e = newEngine()
      ..saveMedication(
        Medication(
          id: 'ab',
          name: 'Antibiotikum',
          times: course.times,
          start: course.start,
          end: course.end,
          stock: 18,
          stockAt: course.stockAt,
          refillDays: 3,
          careIds: const ['m'],
        ),
      );
    // The two doses of the last day are missing.
    final all = refills(e, DateTime(2026, 12, 20, 7));
    expect(all.map((r) => r.at), [
      DateTime(2026, 12, 25, 9),
      DateTime(2026, 12, 26, 9),
    ]);
    for (var d = 0; d < 9; d++) {
      for (final at in course.dosesOn(DateTime(2026, 12, 20 + d))) {
        taken(e, course, at);
      }
    }
    final last = refills(e, DateTime(2026, 12, 28, 21));
    expect(last.map((r) => (r.at, r.body)), [
      (DateTime(2026, 12, 29, 9), 'Der Vorrat reicht nicht mehr.'),
    ]);
    expect(refills(e, DateTime(2026, 12, 30, 7)), isEmpty);
  });

  test('a new pack or a deleted plan ends it', () {
    final e = newEngine()..saveMedication(daily);
    for (var d = 1; d <= 15; d++) {
      taken(e, daily, DateTime(2027, 1, d, 7, 30));
    }
    final now = DateTime(2027, 1, 15, 8);
    expect(refills(e, now), hasLength(2));
    e.saveMedication(
      Medication(
        id: 'med',
        name: daily.name,
        times: daily.times,
        start: daily.start,
        stock: 100,
        stockAt: now,
        careIds: const ['m'],
      ),
    );
    expect(refills(e, now), isEmpty);
    e
      ..saveMedication(daily)
      ..deleteMedication('med');
    expect(refills(e, now), isEmpty);
  });

  testWidgets('the start page and the medication page go by the same rule', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 3200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({'tour.offered': true});
    FlutterSecureStorage.setMockInitialValues({});
    const me = FamilyMember(id: 'm', username: 'mama', displayName: 'Mama');
    final engine = newEngine()
      ..saveMedication(daily)
      ..saveMedication(course)
      ..put(
        Collections.shoppingLists,
        'l',
        const ShoppingList(id: 'l', name: 'Einkauf').toData(),
      )
      // Only when needed: once there is no dose left.
      ..saveMedication(
        Medication(
          id: 'spray',
          name: 'Nasenspray',
          start: DateTime(2026, 12, 1),
          asNeeded: true,
          stock: 0,
          stockAt: DateTime(2026, 12, 1),
          careIds: const ['m'],
        ),
      );
    final state = AppState();
    await state.init();
    state
      ..me = me
      ..engine = engine;
    for (final day in [26, 27, 28]) {
      for (final at in course.dosesOn(DateTime(2026, 12, day))) {
        taken(engine, course, at);
      }
    }
    var now = DateTime(2026, 12, 28, 21);
    await withClock(Clock(() => now), () async {
      await tester.pumpWidget(FamioApp(state: state));
      await tester.pumpAndSettle();
      expect(find.text('Nasenspray: bald nachkaufen'), findsOneWidget);
      expect(find.textContaining('tikum: bald nachkaufen'), findsNothing);
      expect(find.textContaining('tablette: bald nachkaufen'), findsNothing);

      // On the 13th of January the tablets are down to a week.
      now = DateTime(2027, 1, 13, 7);
      for (var d = 1; d <= 12; d++) {
        taken(engine, daily, DateTime(2027, 1, d, 7, 30));
      }
      await tester.pumpAndSettle(const Duration(seconds: 1));
      expect(find.text('Blutdrucktablette: bald nachkaufen'), findsOneWidget);

      tester
          .state<NavigatorState>(find.byType(Navigator).first)
          .push(
            MaterialPageRoute<void>(builder: (_) => const MedicationScreen()),
          );
      await tester.pumpAndSettle();
      expect(find.text('Noch 8 Stück · reicht ca. 8 Tage'), findsOneWidget);
      // The tablets and the spray, not the course that is over.
      expect(find.text('Nachkaufen'), findsNWidgets(2));
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    });
  });
}
