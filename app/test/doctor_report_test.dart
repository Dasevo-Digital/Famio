import 'package:famio/src/data/doctor_report.dart';
import 'package:famio/src/l10n.dart';
import 'package:famio_client/famio_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:timezone/data/latest_all.dart' as zones;

/// The report for the doctor (#342): what it takes from the log, the
/// medication plans and the entries of a period, counted by the family's
/// days.
void main() {
  setUpAll(() async {
    await initializeDateFormatting();
    zones.initializeTimeZones();
  });

  final mia = Child(
    id: 'c1',
    name: 'Mia',
    birthDate: DateTime(2026, 3, 1),
    emergency: const EmergencyInfo(allergies: 'Erdnüsse', bloodType: 'A+'),
  );
  final emil = Child(id: 'c2', name: 'Emil', birthDate: DateTime(2024, 5, 1));
  var n = 0;
  ChildLog log(
    LogKind kind,
    DateTime start, {
    String child = 'c1',
    DateTime? end,
    double? temp,
    String medication = '',
    String dose = '',
    String symptom = '',
    String note = '',
    DiaperKind? diaper,
    StoolKind? stool,
    StoolColor? color,
    StoolAmount? amount,
    int? ml,
    DrinkKind? drink,
  }) => ChildLog(
    id: 'l${n++}',
    childId: child,
    kind: kind,
    start: start,
    end: end,
    temperatureC: temp,
    medication: medication,
    dose: dose,
    symptom: symptom,
    note: note,
    diaper: diaper,
    stool: stool,
    stoolColor: color,
    stoolAmount: amount,
    amountMl: ml,
    drink: drink,
  );

  // Monday 23 to Sunday 29 November 2026.
  final week = ReportPeriod(DateTime(2026, 11, 23), DateTime(2026, 11, 29));
  final now = DateTime(2026, 11, 30, 9);

  group('the period', () {
    test('the last days end today; the days are counted inclusively', () {
      final p = ReportPeriod.lastDays(7, DateTime(2026, 11, 30, 15, 20));
      expect(p.first, DateTime(2026, 11, 24));
      expect(p.last, DateTime(2026, 11, 30));
      expect(p.days, 7);
      expect(p.dates, hasLength(7));
      expect(ReportPeriod.lastDays(1, DateTime(2026, 3, 29)).days, 1);
      // Across the change to summer time still whole days.
      final spring = ReportPeriod.lastDays(3, DateTime(2026, 3, 30));
      expect(spring.dates, [
        DateTime(2026, 3, 28),
        DateTime(2026, 3, 29),
        DateTime(2026, 3, 30),
      ]);
      // Given the wrong way round, the dates are swapped.
      expect(
        ReportPeriod(DateTime(2026, 11, 29), DateTime(2026, 11, 23)),
        week,
      );
    });

    test('from the first day at 0:00 up to the end of the last day', () {
      final r = buildDoctorReport(
        child: mia,
        logs: [
          log(LogKind.temperature, DateTime(2026, 11, 22, 23, 59), temp: 37),
          log(LogKind.temperature, DateTime(2026, 11, 23), temp: 38),
          log(LogKind.temperature, DateTime(2026, 11, 29, 23, 59), temp: 39),
          log(LogKind.temperature, DateTime(2026, 11, 30), temp: 40),
        ],
        period: week,
        now: now,
      );
      expect(
        [
          for (final d in r.fever)
            for (final x in d.readings) x.celsius,
        ],
        [38, 39],
      );
    });

    test('only the period is looked at, however long the log', () {
      final logs = [
        for (var d = 0; d < 3 * 365; d++)
          log(
            LogKind.temperature,
            DateTime(2024, 1, 1 + d, 8),
            temp: 36.5 + (d % 10) / 10,
          ),
      ];
      final r = buildDoctorReport(
        child: mia,
        logs: logs,
        period: week,
        now: now,
      );
      expect(r.fever, hasLength(7));
      expect(r.count(ReportSection.fever), 7);
    });
  });

  test('fever: the highest of each day with its time', () {
    final r = buildDoctorReport(
      child: mia,
      logs: [
        log(LogKind.temperature, DateTime(2026, 11, 24, 20), temp: 38.2),
        log(LogKind.temperature, DateTime(2026, 11, 24, 8, 10), temp: 38.9),
        log(LogKind.temperature, DateTime(2026, 11, 24, 14), temp: 38.9),
        log(LogKind.temperature, DateTime(2026, 11, 26, 7), temp: 37.4),
        // Another child's, and a temperature without a value.
        log(
          LogKind.temperature,
          DateTime(2026, 11, 24, 9),
          temp: 40,
          child: 'c2',
        ),
        log(LogKind.temperature, DateTime(2026, 11, 25, 9)),
      ],
      period: week,
      now: now,
    );
    expect(
      [for (final d in r.fever) d.date],
      [DateTime(2026, 11, 24), DateTime(2026, 11, 26)],
    );
    final first = r.fever.first;
    expect([for (final x in first.readings) x.at.hour], [8, 14, 20]);
    // Of two equal ones the first.
    expect(first.highest.celsius, 38.9);
    expect(first.highest.at, DateTime(2026, 11, 24, 8, 10));
    expect(r.fever.last.highest.celsius, 37.4);
    expect(r.count(ReportSection.fever), 4);
  });

  group('medication', () {
    final ibuprofen = Medication(
      id: 'm1',
      name: 'Ibuprofen',
      personName: 'mia ',
      dose: '2,5 ml',
      asNeeded: true,
      start: DateTime(2026),
    );
    final drops = Medication(
      id: 'm2',
      name: 'Vitamin D',
      personName: 'Mia',
      dose: '1 Tablette',
      times: ['08:00'],
      start: DateTime(2026),
    );
    final emils = Medication(
      id: 'm3',
      name: 'Ibuprofen',
      personName: 'Emil',
      dose: '5 ml',
      asNeeded: true,
      start: DateTime(2026),
    );
    MedicationIntake intake(
      Medication m,
      DateTime at, {
      bool skipped = false,
    }) => MedicationIntake(
      id: 'i${n++}',
      medicationId: m.id,
      at: at,
      byId: 'mama',
      skipped: skipped,
    );

    test('plans of the child by name, not of another child', () {
      expect(medicationIsFor(ibuprofen, mia), isTrue);
      expect(medicationIsFor(drops, mia), isTrue);
      expect(medicationIsFor(emils, mia), isFalse);
      expect(medicationIsFor(emils, emil), isTrue);
      final noOne = Medication(id: 'x', name: 'Salbe', start: DateTime(2026));
      expect(medicationIsFor(noOne, mia), isFalse);
      // A first name alone is no proof: Papa "Max" is not his son.
      final son = Child(
        id: 'c3',
        name: 'Max Müller',
        birthDate: DateTime(2026),
      );
      final papas = Medication(
        id: 'm4',
        name: 'Blutdrucktabletten',
        personName: 'Max',
        times: ['08:00'],
        start: DateTime(2026),
      );
      expect(medicationIsFor(papas, son), isFalse);
      // The son's full name still counts for a plan without a link.
      expect(
        medicationIsFor(
          Medication(
            id: 'm5',
            name: 'Fiebersaft',
            personName: 'max  müller',
            start: DateTime(2026),
          ),
          son,
        ),
        isTrue,
      );
    });

    test('a plan linked to the child in the editor (#342)', () {
      final son = Child(
        id: 'c3',
        name: 'Max Müller',
        birthDate: DateTime(2026),
      );
      final linked = Medication(
        id: 'm6',
        name: 'Fiebersaft',
        personName: 'Max Müller',
        childId: 'c3',
        start: DateTime(2026),
      );
      expect(medicationIsFor(linked, son), isTrue);
      // Kept through the record, also by an app that does not know it.
      final back = Medication.fromRecord(
        SyncRecord(
          collection: Collections.medications,
          id: 'm6',
          data: linked.toData(),
          updatedAt: 1,
        ),
      );
      expect(back.childId, 'c3');
      expect(medicationIsFor(back, son), isTrue);
      // Not for another child of the same name.
      expect(
        medicationIsFor(
          linked,
          Child(id: 'c4', name: 'Max Müller', birthDate: DateTime(2020)),
        ),
        isFalse,
      );
      // The child's surname changed: still the child.
      expect(
        medicationIsFor(
          linked,
          Child(id: 'c3', name: 'Max Schmidt', birthDate: DateTime(2026)),
        ),
        isTrue,
      );
      // An older app changed the person, keeping the link it does not
      // know: no longer the child's.
      final papas = Medication.fromRecord(
        SyncRecord(
          collection: Collections.medications,
          id: 'm6',
          data: {...linked.toData(), 'personName': 'Papa'},
          updatedAt: 2,
        ),
      );
      expect(medicationIsFor(papas, son), isFalse);
      // Without a link, the data has no such field.
      expect(
        Medication(id: 'x', name: 'Salbe', start: DateTime(2026)).toData(),
        isNot(contains('childId')),
      );
    });

    test('doses from the log and the plans, each once, in time order', () {
      final r = buildDoctorReport(
        child: mia,
        logs: [
          // Written into the log and ticked off in the plan: one dose,
          // the log's, with the plan's dose where the log has none.
          log(
            LogKind.medication,
            DateTime(2026, 11, 24, 8, 5),
            medication: 'Ibuprofen',
            note: 'vor dem Frühstück',
          ),
          // Twice in the log at the same time: both stay (two people may
          // have given it).
          log(
            LogKind.medication,
            DateTime(2026, 11, 25, 20),
            medication: 'Paracetamol',
            dose: '125 mg',
          ),
          log(
            LogKind.medication,
            DateTime(2026, 11, 25, 20),
            medication: 'Paracetamol',
            dose: '125 mg',
          ),
          // Before the period.
          log(
            LogKind.medication,
            DateTime(2026, 11, 20, 8),
            medication: 'Ibuprofen',
          ),
        ],
        plans: [
          (
            plan: ibuprofen,
            intakes: [
              intake(ibuprofen, DateTime(2026, 11, 24, 8, 20)),
              // Only in the plan.
              intake(ibuprofen, DateTime(2026, 11, 24, 16)),
            ],
          ),
          (
            plan: drops,
            intakes: [
              intake(drops, DateTime(2026, 11, 26, 8)),
              // Skipped: not given.
              intake(drops, DateTime(2026, 11, 27, 8), skipped: true),
            ],
          ),
          // Emil's plan: not Mia's medicine.
          (plan: emils, intakes: [intake(emils, DateTime(2026, 11, 24, 9))]),
        ],
        period: week,
        now: now,
      );
      expect(
        [
          for (final d in r.doses)
            '${d.at.day}. ${d.at.hour}:${d.at.minute} ${d.name} ${d.dose}'
                '${d.fromPlan ? ' (Plan)' : ''}',
        ],
        [
          '24. 8:5 Ibuprofen 2,5 ml',
          '24. 16:0 Ibuprofen 2,5 ml (Plan)',
          '25. 20:0 Paracetamol 125 mg',
          '25. 20:0 Paracetamol 125 mg',
          '26. 8:0 Vitamin D 1 Tablette (Plan)',
        ],
      );
      expect(r.doses.first.note, 'vor dem Frühstück');
      expect(r.count(ReportSection.medication), 5);
    });

    test('an intake far from the logged dose is a dose of its own', () {
      final r = buildDoctorReport(
        child: mia,
        logs: [
          log(
            LogKind.medication,
            DateTime(2026, 11, 24, 8),
            medication: 'Ibuprofen',
            dose: '2,5 ml',
          ),
        ],
        plans: [
          (
            plan: ibuprofen,
            intakes: [
              intake(ibuprofen, DateTime(2026, 11, 24, 8, 31)),
              intake(ibuprofen, DateTime(2026, 11, 24, 7, 50)),
            ],
          ),
        ],
        period: week,
        now: now,
      );
      // 7:50 is the logged dose (10 minutes apart); 8:31 is another one.
      expect([for (final d in r.doses) d.fromPlan], [false, true]);
      expect(r.doses.last.at, DateTime(2026, 11, 24, 8, 31));
    });
  });

  test('diapers: counts per day, how the stool looked, what stands out', () {
    final r = buildDoctorReport(
      child: mia,
      logs: [
        log(LogKind.diaper, DateTime(2026, 11, 24, 7), diaper: DiaperKind.wet),
        log(
          LogKind.diaper,
          DateTime(2026, 11, 24, 10),
          diaper: DiaperKind.both,
          stool: StoolKind.soft,
          color: StoolColor.yellow,
        ),
        log(
          LogKind.diaper,
          DateTime(2026, 11, 24, 15),
          diaper: DiaperKind.dirty,
          stool: StoolKind.watery,
          color: StoolColor.yellow,
          amount: StoolAmount.much,
        ),
        log(
          LogKind.diaper,
          DateTime(2026, 11, 26, 9),
          diaper: DiaperKind.dirty,
          color: StoolColor.pale,
        ),
        log(LogKind.diaper, DateTime(2026, 11, 27, 9), diaper: DiaperKind.wet),
      ],
      period: week,
      now: now,
    );
    expect([for (final d in r.diapers) d.date.day], [24, 26, 27]);
    final monday = r.diapers.first;
    expect(
      (monday.summary.diapers, monday.summary.wet, monday.summary.dirty),
      (3, 2, 2),
    );
    expect(monday.stools, {StoolKind.soft: 1, StoolKind.watery: 1});
    expect(monday.colors, {StoolColor.yellow: 2});
    expect(monday.amounts, {StoolAmount.much: 1});
    expect(monday.summary.diarrhea, 1);
    expect([for (final d in r.diapers) d.marked], [true, true, false]);
    expect(r.count(ReportSection.diapers), 5);
  });

  test('sleep: a night is split at midnight, a running one up to now', () {
    final r = buildDoctorReport(
      child: mia,
      logs: [
        // From Sunday evening before the period into Monday.
        log(
          LogKind.sleep,
          DateTime(2026, 11, 22, 19),
          end: DateTime(2026, 11, 23, 6, 30),
        ),
        log(
          LogKind.sleep,
          DateTime(2026, 11, 23, 13),
          end: DateTime(2026, 11, 23, 14, 30),
        ),
        log(
          LogKind.sleep,
          DateTime(2026, 11, 23, 20),
          end: DateTime(2026, 11, 24, 6),
        ),
        // Still asleep on the last day.
        log(LogKind.sleep, DateTime(2026, 11, 29, 21)),
      ],
      period: week,
      now: DateTime(2026, 11, 29, 23),
    );
    expect(
      {for (final s in r.sleep) s.day.day: (s.sleep.inMinutes, s.sleeps)},
      {23: (6 * 60 + 30 + 90 + 4 * 60, 3), 24: (6 * 60, 1), 29: (120, 1)},
    );
    expect(r.count(ReportSection.sleep), 4);
  });

  test('a timer nobody stopped counts no time and is marked (#342)', () {
    // Asleep on Friday evening, and nobody stopped it: "running" for two
    // days by now.
    final forgotten = log(LogKind.sleep, DateTime(2026, 11, 27, 20, 5));
    final nursing = log(LogKind.breast, DateTime(2026, 11, 28, 6));
    final r = buildDoctorReport(
      child: mia,
      logs: [
        forgotten,
        nursing,
        log(
          LogKind.sleep,
          DateTime(2026, 11, 28, 13),
          end: DateTime(2026, 11, 28, 14),
        ),
        // Running for an hour: counts up to now as before.
        log(LogKind.sleep, DateTime(2026, 11, 29, 22)),
      ],
      period: week,
      now: DateTime(2026, 11, 29, 23),
    );
    expect(
      {for (final s in r.sleep) s.day.day: s.sleep.inMinutes},
      {27: 0, 28: 60, 29: 60},
    );
    expect(r.food.single.breast, Duration.zero);
    expect(r.food.single.breastFeeds, 1);
    expect(r.unfinishedOn(DateTime(2026, 11, 27), LogKind.sleep), [
      DateTime(2026, 11, 27, 20, 5),
    ]);
    useLanguage('de');
    final text = reportText(r, {ReportSection.sleep, ReportSection.food});
    final sleep = text.tables.first.rows;
    expect(sleep.first[1].text, '–');
    expect(sleep.first[1].note, 'nicht beendet (Beginn 20:05)');
    expect(sleep[1][1].note, isEmpty);
    expect(
      text.tables.last.rows.single[1].note,
      'nicht beendet (Beginn 06:00)',
    );
    // In the other languages too.
    for (final (language, said) in [
      ('en', 'not ended (started'),
      ('es', 'sin terminar (inicio'),
    ]) {
      useLanguage(language);
      expect(
        reportText(r, {ReportSection.sleep}).plain,
        contains(said),
        reason: language,
      );
    }
    useLanguage('de');
  });

  test('food and drink per day', () {
    final r = buildDoctorReport(
      child: mia,
      logs: [
        log(LogKind.bottle, DateTime(2026, 11, 24, 7), ml: 120),
        log(LogKind.bottle, DateTime(2026, 11, 24, 11), ml: 100),
        log(
          LogKind.breast,
          DateTime(2026, 11, 24, 15),
          end: DateTime(2026, 11, 24, 15, 20),
        ),
        log(LogKind.solids, DateTime(2026, 11, 24, 12), note: 'Karotte'),
        log(
          LogKind.drink,
          DateTime(2026, 11, 24, 16),
          ml: 50,
          drink: DrinkKind.water,
        ),
      ],
      period: week,
      now: now,
    );
    final s = r.food.single;
    expect((s.bottles, s.milkMl, s.breastFeeds, s.solids), (2, 220, 1, 1));
    expect(s.breast, const Duration(minutes: 20));
    expect((s.drinks, s.drinkMl), (1, 50));
    expect(r.count(ReportSection.food), 5);
    // The solid food's note is among the notes.
    expect([for (final e in r.notes) e.log.note], ['Karotte']);
  });

  test('symptoms and notes; doses and symptoms keep their notes', () {
    final r = buildDoctorReport(
      child: mia,
      logs: [
        log(
          LogKind.symptom,
          DateTime(2026, 11, 25, 10),
          symptom: 'Husten',
          note: 'nachts',
        ),
        log(
          LogKind.medication,
          DateTime(2026, 11, 25, 11),
          medication: 'Saft',
          note: 'gut genommen',
        ),
        log(
          LogKind.temperature,
          DateTime(2026, 11, 25, 9),
          temp: 38,
          note: 'unter dem Arm',
        ),
        log(LogKind.diaper, DateTime(2026, 11, 25, 8), note: '  '),
      ],
      period: week,
      now: now,
    );
    expect([for (final e in r.symptoms) e.log.symptom], ['Husten']);
    expect([for (final e in r.notes) e.log.note], ['unter dem Arm']);
  });

  test('growth: the period\'s measurements and the one before', () {
    ChildEntry measured(DateTime date, {double? kg, double? cm}) => ChildEntry(
      id: 'e${n++}',
      childId: 'c1',
      kind: ChildEntryKind.measurement,
      date: date,
      weightKg: kg,
      heightCm: cm,
    );
    final entries = [
      measured(DateTime(2026, 10, 1), kg: 6.9, cm: 64),
      measured(DateTime(2026, 11, 1), kg: 7.4, cm: 66),
      measured(DateTime(2026, 11, 24), kg: 7.6),
      measured(DateTime(2026, 11, 28), kg: 7.65),
      // Planned check-up, not a measurement taken.
      ChildEntry(
        id: 'plan',
        childId: 'c1',
        kind: ChildEntryKind.checkup,
        date: DateTime(2026, 11, 26),
        refId: 'u5',
        planned: true,
        weightKg: 9,
      ),
    ];
    final r = buildDoctorReport(
      child: mia,
      logs: const [],
      entries: entries,
      period: week,
      now: now,
    );
    expect(
      [for (final m in r.growth) (m.entry.weightKg, m.before)],
      [(7.65, false), (7.6, false), (7.4, true)],
    );
    expect(r.count(ReportSection.growth), 2);
    // Nothing measured in the period: no growth part, however old.
    final later = buildDoctorReport(
      child: mia,
      logs: const [],
      entries: entries,
      period: ReportPeriod(DateTime(2026, 12, 1), DateTime(2026, 12, 7)),
      now: now,
    );
    expect(later.growth, isEmpty);
  });

  test('check-ups and vaccinations done in the period', () {
    final r = buildDoctorReport(
      child: mia,
      logs: const [],
      entries: [
        ChildEntry(
          id: 'u',
          childId: 'c1',
          kind: ChildEntryKind.checkup,
          date: DateTime(2026, 11, 25),
          refId: 'u5',
        ),
        ChildEntry(
          id: 'v',
          childId: 'c1',
          kind: ChildEntryKind.vaccination,
          date: DateTime(2026, 11, 23),
          refId: 'six_1',
        ),
        ChildEntry(
          id: 'old',
          childId: 'c1',
          kind: ChildEntryKind.vaccination,
          date: DateTime(2026, 5, 1),
          refId: 'six_1',
        ),
      ],
      period: week,
      now: now,
    );
    expect([for (final e in r.checkups) e.id], ['v', 'u']);
  });

  test('empty parts are left out', () {
    final r = buildDoctorReport(
      child: emil,
      logs: [
        log(LogKind.temperature, DateTime(2026, 11, 24), temp: 37, child: 'c2'),
      ],
      period: week,
      now: now,
    );
    expect(r.shown(ReportSection.values.toSet()), [ReportSection.fever]);
    expect(r.isEmptyFor({ReportSection.fever}), isFalse);
    expect(r.isEmptyFor({ReportSection.sleep, ReportSection.notes}), isTrue);
    // Mia has allergies on her emergency page.
    final withInfo = buildDoctorReport(
      child: mia,
      logs: const [],
      period: week,
      now: now,
    );
    expect(withInfo.shown(ReportSection.values.toSet()), [ReportSection.info]);
    expect(withInfo.count(ReportSection.info), 2);
  });

  group('days of the family, not of the device', () {
    // 30 Nov 2026 11:00 UTC is 1 Dec 1:00 on Kiritimati (UTC+14), still
    // 30 Nov in the zones of Europe and America.
    final instant = DateTime.utc(2026, 11, 30, 11);
    const family = FamilyCalendar('Pacific/Kiritimati');
    final december = ReportPeriod(DateTime(2026, 12, 1), DateTime(2026, 12, 1));

    test('an entry counts on the family\'s day, at its time of day', () {
      final r = buildDoctorReport(
        child: mia,
        logs: [log(LogKind.temperature, instant, temp: 38.4)],
        period: december,
        now: DateTime.utc(2026, 12, 2),
        calendar: family,
      );
      final day = r.fever.single;
      expect(day.date, DateTime(2026, 12, 1));
      expect((day.highest.at.hour, day.highest.at.minute), (1, 0));
      // With the device's days the same reading is on 30 November.
      final device = instant.toLocal();
      if (device.day == 30) {
        final onDevice = buildDoctorReport(
          child: mia,
          logs: [log(LogKind.temperature, instant, temp: 38.4)],
          period: december,
          now: DateTime.utc(2026, 12, 2),
        );
        expect(onDevice.fever, isEmpty);
      }
    });

    test('a night is split at the family\'s midnight', () {
      final r = buildDoctorReport(
        child: mia,
        logs: [
          // 22:00 to 6:00 on Kiritimati.
          log(
            LogKind.sleep,
            DateTime.utc(2026, 11, 30, 8),
            end: DateTime.utc(2026, 11, 30, 16),
          ),
        ],
        period: ReportPeriod(DateTime(2026, 11, 30), DateTime(2026, 12, 1)),
        now: DateTime.utc(2026, 12, 2),
        calendar: family,
      );
      expect(
        {for (final s in r.sleep) s.day: s.sleep.inHours},
        {DateTime(2026, 11, 30): 2, DateTime(2026, 12, 1): 6},
      );
    });
  });

  group('as text', () {
    DoctorReport sample() => buildDoctorReport(
      child: mia,
      logs: [
        log(LogKind.temperature, DateTime(2026, 11, 24, 8, 10), temp: 38.9),
        log(
          LogKind.medication,
          DateTime(2026, 11, 24, 8, 30),
          medication: 'Ibuprofen',
          dose: '2,5 ml',
        ),
        log(
          LogKind.diaper,
          DateTime(2026, 11, 24, 9),
          diaper: DiaperKind.dirty,
          stool: StoolKind.watery,
          color: StoolColor.pale,
        ),
        log(LogKind.symptom, DateTime(2026, 11, 24, 9), symptom: '🤧 Husten'),
      ],
      period: week,
      now: now,
    );

    tearDown(() => useLanguage('de'));

    test('German: headings, values, what stands out in bold', () {
      useLanguage('de');
      final text = reportText(sample(), ReportSection.values.toSet());
      expect(text.title, 'Bericht für den Arzt');
      expect(text.child, 'Mia');
      expect(text.about[1], 'Zeitraum: 23.11.2026 – 29.11.2026 (7 Tage)');
      expect(text.footer, contains('Keine ärztliche Bewertung'));
      expect(
        [for (final t in text.tables) t.section],
        [
          ReportSection.info,
          ReportSection.fever,
          ReportSection.medication,
          ReportSection.symptoms,
          ReportSection.diapers,
        ],
      );
      final plain = text.plain;
      expect(plain, contains('Erdnüsse'));
      expect(plain, contains('38,9 °C (08:10)'));
      expect(plain, contains('Ibuprofen | 2,5 ml'));
      // Emoji are left out: the PDF fonts have none.
      expect(plain, contains('| Husten |'));
      expect(plain, isNot(contains('🤧')));
      final stool = text.tables
          .firstWhere((t) => t.section == ReportSection.diapers)
          .rows
          .single
          .last;
      expect(stool.text, 'Durchfall 1× · weißlich/grau 1×');
      expect(
        [
          for (final s in stool.spans)
            if (s.strong) s.text,
        ],
        ['Durchfall 1×', 'weißlich/grau 1×'],
      );
      // Unticked parts are left out.
      final some = reportText(sample(), {ReportSection.fever});
      expect([for (final t in some.tables) t.section], [ReportSection.fever]);
    });

    for (final (language, title, footer, fever) in [
      ('en', 'Report for the doctor', 'Not a medical assessment', '38.9 °C'),
      ('es', 'Informe para el médico', 'Sin valoración médica', '38,9 °C'),
    ]) {
      test('in $language', () {
        useLanguage(language);
        final text = reportText(sample(), ReportSection.values.toSet());
        expect(text.title, title);
        expect(text.footer, contains(footer));
        expect(text.plain, contains(fever));
        expect(text.plain, isNot(contains('Zeitraum')));
        expect(text.plain, isNot(contains('Durchfall')));
      });
    }

    test('the file name: the first name and the day', () {
      useLanguage('de');
      expect(
        reportFileName(mia, DateTime(2026, 12, 2, 10)),
        'Famio-Bericht-Mia-2026-12-02.pdf',
      );
      expect(
        reportFileName(
          Child(id: 'x', name: '🦊 Lu/ka Maria', birthDate: DateTime(2026)),
          DateTime(2026, 12, 2),
        ),
        'Famio-Bericht-Luka-2026-12-02.pdf',
      );
      useLanguage('en');
      expect(
        reportFileName(mia, DateTime(2026, 12, 2)),
        'Famio-Report-Mia-2026-12-02.pdf',
      );
    });
  });
}
