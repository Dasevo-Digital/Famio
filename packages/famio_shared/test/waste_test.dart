import 'package:famio_shared/famio_shared.dart';
import 'package:test/test.dart';

void main() {
  test('recognises the bins in municipal wording', () {
    expect(WasteKind.of('Gelber Sack'), WasteKind.packaging);
    expect(WasteKind.of('Wertstofftonne'), WasteKind.packaging);
    expect(WasteKind.of('Altpapier (4-wöchentlich)'), WasteKind.paper);
    expect(WasteKind.of('Bioabfall'), WasteKind.organic);
    expect(WasteKind.of('Restabfall 120 l'), WasteKind.residual);
    expect(WasteKind.of('Restmüll'), WasteKind.residual);
    expect(WasteKind.of('Altglas'), WasteKind.glass);
    expect(WasteKind.of('Weihnachtsbaum-Abholung'), WasteKind.garden);
    expect(WasteKind.of('Sperrmüll'), WasteKind.bulky);
    expect(WasteKind.of('Schadstoffmobil'), WasteKind.hazardous);
    expect(WasteKind.of('Müllabfuhr'), WasteKind.other);
    // Not bins.
    expect(WasteKind.of('Forest Gump schauen'), isNull);
    expect(WasteKind.of('Elternabend'), isNull);
  });

  test('only whole words name a bin', () {
    for (final title in [
      'Kindergarten geschlossen',
      'Biologie-Klausur',
      'Gartenparty bei Schmidts',
      'Restaurant: Hochzeitstag',
      'Glaserei kommt',
      'Gelbe Karte abholen (Impfpass)',
      '🎂 Lisa Müller',
      'Bio-Markt',
      'Sperrung Hauptstraße',
      'Weihnachtsbaum schmücken',
      'Restgutschein einlösen',
      'Papierflieger basteln',
      'Bin beim Arzt',
    ]) {
      expect(WasteKind.of(title), isNull, reason: title);
    }
    for (final (title, kind) in [
      ('Gelbe Tonne', WasteKind.packaging),
      ('Gelbe Säcke', WasteKind.packaging),
      ('Bio-Tonne', WasteKind.organic),
      ('Biogut', WasteKind.organic),
      ('Biotonne', WasteKind.organic),
      ('Papier', WasteKind.paper),
      ('Papiertonne', WasteKind.paper),
      ('Blaue Tonne', WasteKind.paper),
      ('Glas', WasteKind.glass),
      ('Glascontainer', WasteKind.glass),
      ('Gartenabfälle', WasteKind.garden),
      ('Sperrmüllabholung', WasteKind.bulky),
      ('Restmülltonne (14-tägl.)', WasteKind.residual),
      ('Graue Tonne', WasteKind.residual),
      ('Mülltonne', WasteKind.other),
      ('Abfuhr Tour 3', WasteKind.other),
      ('Trash pickup', WasteKind.residual),
      ('Residuos peligrosos', WasteKind.hazardous),
    ]) {
      expect(WasteKind.of(title), kind, reason: title);
    }
  });

  CalendarEvent day(String id, String title, DateTime d, {String? source}) =>
      CalendarEvent(
        id: id,
        title: title,
        start: d,
        end: DateTime(d.year, d.month, d.day + 1),
        allDay: true,
        sourceId: source,
      );

  List<Occurrence> occ(List<CalendarEvent> events) => [
    for (final e in events)
      ...e.occurrencesBetween(DateTime(2026, 10, 1), DateTime(2027, 2, 1)),
  ];

  test('groups a day\'s bins; keyword mode wants all-day events', () {
    final pickups = const WasteSettings().pickups(
      occ([
        day('a', 'Gelber Sack', DateTime(2026, 10, 13)),
        day('b', 'Altpapier', DateTime(2026, 10, 13)),
        day('c', 'Restmüll', DateTime(2026, 10, 20)),
        CalendarEvent(
          id: 'd',
          title: 'Bio-Markt einkaufen',
          start: DateTime(2026, 10, 14, 10),
          end: DateTime(2026, 10, 14, 11),
        ),
      ]),
    );
    expect(
      [for (final p in pickups) (p.day, p.label)],
      [
        (DateTime(2026, 10, 13), '🔵 Papier, 🟡 Gelbe Tonne'),
        (DateTime(2026, 10, 20), '⚫ Restmüll'),
      ],
    );
  });

  test('with a chosen calendar only its events count, whatever the title', () {
    final pickups = const WasteSettings(sourceId: 'abfall').pickups(
      occ([
        day('a', 'Tour 3', DateTime(2026, 10, 13), source: 'abfall'),
        day('b', 'Gelber Sack', DateTime(2026, 10, 14), source: 'schule'),
      ]),
    );
    expect(pickups.single.kinds, [WasteKind.other]);
    expect(pickups.single.titles, ['Tour 3']);
  });

  test('after the chosen calendar ends, titles count as well (#728)', () {
    final s = const WasteSettings(
      sourceId: 'abfall',
      memberIds: ['papa'],
    ).endingOn(DateTime(2026, 12, 30));
    final pickups = s.pickups(
      occ([
        day('a', 'Tour 3', DateTime(2026, 12, 30), source: 'abfall'),
        // Before its end only the calendar itself counts.
        day('b', 'Gelber Sack', DateTime(2026, 12, 29)),
        day('c', 'Restmüll', DateTime(2027, 1, 7)),
        day('d', 'Zahnarzt', DateTime(2027, 1, 8)),
      ]),
    );
    expect(pickups.map((p) => p.day), [
      DateTime(2026, 12, 30),
      DateTime(2027, 1, 7),
    ]);
    // Not stored: it is worked out from the calendar.
    expect(s.toData().keys, const WasteSettings().toData().keys);
    expect(s.memberIds, ['papa']);
  });

  test('when a calendar needs a successor', () {
    bool due(DateTime ends, DateTime today) =>
        WasteSettings.runsOut(ends, today);
    final end = DateTime(2026, 12, 30);
    expect(due(end, DateTime(2026, 12, 9)), isFalse);
    expect(due(end, DateTime(2026, 12, 10)), isTrue);
    expect(due(DateTime(2027, 1, 13), DateTime(2026, 12, 10)), isFalse);
    expect(due(DateTime(2026, 6, 30), DateTime(2026, 6, 30)), isFalse);
    expect(due(DateTime(2026, 6, 30), DateTime(2026, 7, 1)), isTrue);
  });

  test('how far a calendar reaches', () {
    final today = DateTime(2026, 12, 1);
    expect(WasteSettings.lastDayOf(const [], today), DateTime(1970));
    final events = [
      day('a', 'Tour 3', DateTime(2026, 12, 16)),
      day('b', 'Tour 3', DateTime(2026, 12, 2)),
    ];
    expect(WasteSettings.lastDayOf(events, today), DateTime(2026, 12, 16));
    // A series goes on.
    final weekly = CalendarEvent(
      id: 'w',
      title: 'Tour 3',
      start: DateTime(2026, 1, 7),
      end: DateTime(2026, 1, 8),
      allDay: true,
      recurrence: const Recurrence(RecurrenceFrequency.weekly),
    );
    expect(
      WasteSettings.lastDayOf([weekly], today).isAfter(DateTime(2027, 12)),
      isTrue,
    );
  });

  test('birthdays and holidays are never pickups', () {
    final pickups = const WasteSettings().pickups(
      occ([
        day(
          'a',
          '🎂 Lisa Müller',
          DateTime(2026, 10, 13),
          source: 'birthday:members:lisa',
        ),
        day(
          'b',
          'Tag der Restmüllfahrer',
          DateTime(2026, 10, 14),
          source: 'holiday:BE',
        ),
        day('c', 'Restmüll', DateTime(2026, 10, 15)),
      ]),
    );
    expect(pickups.single.titles, ['Restmüll']);
  });

  test('takes turns week by week', () {
    const s = WasteSettings(memberIds: ['papa', 'mama'], rotate: true);
    final a = s.responsibleFor(DateTime(2026, 10, 13));
    final sameWeek = s.responsibleFor(DateTime(2026, 10, 18));
    final next = s.responsibleFor(DateTime(2026, 10, 20));
    expect(a, sameWeek);
    expect(next, isNot(a));
    expect(
      const WasteSettings(
        memberIds: ['papa', 'mama'],
      ).responsibleFor(DateTime(2026, 10, 13)),
      ['papa', 'mama'],
    );
    final back = WasteSettings.fromRecord(
      SyncRecord(
        collection: Collections.wasteSettings,
        id: WasteSettings.recordId,
        data: s.toData(),
        updatedAt: 1,
      ),
    );
    expect(back.memberIds, ['papa', 'mama']);
    expect((back.rotate, back.remindHour), (true, 18));
  });

  test('pickups every two weeks take turns pickup by pickup', () {
    const s = WasteSettings(memberIds: ['papa', 'mama'], rotate: true);
    final days = [for (var n = 0; n < 6; n++) DateTime(2026, 11, 24 + 14 * n)];
    expect(WasteSettings.turnWeeks(days), 2);
    final who = [
      for (final d in days) s.responsibleFor(d, everyWeeks: 2).single,
    ];
    expect(who, ['papa', 'mama', 'papa', 'mama', 'papa', 'mama']);
    // Also when the pickups fall on the other weeks.
    final odd = [for (final d in days) d.add(const Duration(days: 7))];
    expect(
      {
        for (var i = 1; i < odd.length; i++)
          s.responsibleFor(odd[i], everyWeeks: 2) ==
              s.responsibleFor(odd[i - 1], everyWeeks: 2),
      },
      {false},
    );
  });

  test('weekly pickups take turns week by week as before', () {
    const s = WasteSettings(memberIds: ['papa', 'mama'], rotate: true);
    final days = [for (var n = 0; n < 6; n++) DateTime(2026, 11, 24 + 7 * n)];
    expect(WasteSettings.turnWeeks(days), 1);
    for (final d in days) {
      expect(s.responsibleFor(d, everyWeeks: 1), s.responsibleFor(d));
    }
    // Paper every two weeks besides: still a pickup every week.
    expect(
      WasteSettings.turnWeeks([
        ...days,
        for (var n = 0; n < 3; n++) DateTime(2026, 11, 26 + 14 * n),
      ]),
      1,
    );
  });

  test('a pickup moved by a holiday keeps the rhythm', () {
    final days = [for (var n = 0; n < 8; n++) DateTime(2026, 11, 24 + 14 * n)]
      ..[3] = DateTime(2027, 1, 11); // into the following week
    expect(WasteSettings.turnWeeks(days), 2);
    expect(WasteSettings.turnWeeks(const []), 1);
    expect(WasteSettings.turnWeeks([DateTime(2026, 11, 24)]), 1);
  });

  test('someone no longer in the family is skipped', () {
    const s = WasteSettings(memberIds: ['papa', 'mama', 'oma'], rotate: true);
    final family = {'mama', 'oma'};
    for (var n = 0; n < 6; n++) {
      final day = DateTime(2026, 11, 23 + 7 * n);
      expect(s.responsibleFor(day, members: family), hasLength(1));
      expect(family, contains(s.responsibleFor(day, members: family).single));
    }
    // Without taking turns, only who is left.
    expect(
      const WasteSettings(
        memberIds: ['papa', 'mama'],
      ).responsibleFor(DateTime(2026, 11, 23), members: {'mama'}),
      ['mama'],
    );
  });
}
