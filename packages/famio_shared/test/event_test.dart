import 'package:famio_shared/famio_shared.dart';
import 'package:test/test.dart';
import 'package:timezone/data/latest_all.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

CalendarEvent event({
  required DateTime start,
  Duration length = const Duration(hours: 1),
  bool allDay = false,
  Recurrence? recurrence,
  Set<DateTime> exceptions = const {},
}) => CalendarEvent(
  id: 'e',
  title: 'Test',
  start: start,
  end: start.add(length),
  allDay: allDay,
  recurrence: recurrence,
  exceptions: exceptions,
);

List<DateTime> starts(CalendarEvent e, DateTime from, DateTime to) => [
  for (final o in e.occurrencesBetween(from, to)) o.start,
];

void main() {
  test('single event overlaps window', () {
    final e = event(
      start: DateTime(2026, 10, 1, 23),
      length: const Duration(hours: 2),
    );
    expect(starts(e, DateTime(2026, 10, 2), DateTime(2026, 10, 3)), [
      DateTime(2026, 10, 1, 23),
    ]);
    expect(starts(e, DateTime(2026, 10, 3), DateTime(2026, 10, 4)), isEmpty);
  });

  test('weekly series keeps local wall time across DST', () {
    // Europe switches to winter time on 25 Oct 2026.
    final e = event(
      start: DateTime(2026, 10, 20, 19),
      recurrence: const Recurrence(RecurrenceFrequency.weekly),
    );
    final result = starts(e, DateTime(2026, 10, 1), DateTime(2026, 11, 5));
    expect(result, [
      DateTime(2026, 10, 20, 19),
      DateTime(2026, 10, 27, 19),
      DateTime(2026, 11, 3, 19),
    ]);
  });

  test('every second week with until and exceptions', () {
    final e = event(
      start: DateTime(2026, 1, 5, 8),
      recurrence: Recurrence(
        RecurrenceFrequency.weekly,
        interval: 2,
        until: DateTime(2026, 2, 16),
      ),
      exceptions: {DateTime(2026, 2, 2)},
    );
    expect(starts(e, DateTime(2026, 1, 1), DateTime(2026, 12, 31)), [
      DateTime(2026, 1, 5, 8),
      DateTime(2026, 1, 19, 8),
      DateTime(2026, 2, 16, 8), // until is inclusive, 2 Feb is skipped
    ]);
  });

  test('monthly on the 31st skips short months', () {
    final e = event(
      start: DateTime(2026, 1, 31, 10),
      recurrence: const Recurrence(RecurrenceFrequency.monthly),
    );
    expect(starts(e, DateTime(2026, 1, 1), DateTime(2026, 6, 1)), [
      DateTime(2026, 1, 31, 10),
      DateTime(2026, 3, 31, 10),
      DateTime(2026, 5, 31, 10),
    ]);
  });

  test('yearly birthday on 29 Feb only in leap years', () {
    final e = event(
      start: DateTime(2024, 2, 29),
      length: const Duration(days: 1),
      allDay: true,
      recurrence: const Recurrence(RecurrenceFrequency.yearly),
    );
    expect(starts(e, DateTime(2025, 1, 1), DateTime(2029, 1, 1)), [
      DateTime(2028, 2, 29),
    ]);
  });

  test('a series that takes the last day where its day is missing', () {
    // Birthdays (#404): on the 28th when there is no 29 February.
    final birthday = event(
      start: DateTime(2000, 2, 29),
      length: const Duration(days: 1),
      allDay: true,
      recurrence: const Recurrence(
        RecurrenceFrequency.yearly,
        lastDayIfMissing: true,
      ),
    );
    expect(starts(birthday, DateTime(2026, 1, 1), DateTime(2029, 1, 1)), [
      DateTime(2026, 2, 28),
      DateTime(2027, 2, 28),
      DateTime(2028, 2, 29),
    ]);
    final monthly = event(
      start: DateTime(2026, 1, 31, 10),
      recurrence: const Recurrence(
        RecurrenceFrequency.monthly,
        lastDayIfMissing: true,
      ),
    );
    expect(starts(monthly, DateTime(2026, 1, 1), DateTime(2026, 5, 1)), [
      DateTime(2026, 1, 31, 10),
      DateTime(2026, 2, 28, 10),
      DateTime(2026, 3, 31, 10),
      DateTime(2026, 4, 30, 10),
    ]);
    // Not stored: synced events keep the iCalendar behavior.
    expect(
      const Recurrence(
        RecurrenceFrequency.yearly,
        lastDayIfMissing: true,
      ).toJson(),
      const Recurrence(RecurrenceFrequency.yearly).toJson(),
    );
  });

  test('old daily series is expanded quickly and correctly', () {
    final e = event(
      start: DateTime(2000, 1, 1, 7),
      recurrence: const Recurrence(RecurrenceFrequency.daily),
    );
    final result = starts(e, DateTime(2026, 10, 1), DateTime(2026, 10, 4));
    expect(result, [
      DateTime(2026, 10, 1, 7),
      DateTime(2026, 10, 2, 7),
      DateTime(2026, 10, 3, 7),
    ]);
  });

  test('multi-day all-day event keeps its length per occurrence', () {
    final e = event(
      start: DateTime(2026, 7, 1),
      length: const Duration(days: 3),
      allDay: true,
      recurrence: const Recurrence(RecurrenceFrequency.yearly),
    );
    final o = e
        .occurrencesBetween(DateTime(2027, 7, 3), DateTime(2027, 7, 4))
        .single;
    expect(o.start, DateTime(2027, 7, 1));
    expect(o.end, DateTime(2027, 7, 4));
  });

  test('record roundtrip for timed and all-day events', () {
    final timed = CalendarEvent(
      id: 'a',
      title: 'Elternabend',
      start: DateTime(2026, 11, 3, 19, 30),
      end: DateTime(2026, 11, 3, 21),
      memberIds: const ['m1'],
      recurrence: Recurrence(
        RecurrenceFrequency.monthly,
        until: DateTime(2027, 6, 30),
      ),
      exceptions: {DateTime(2026, 12, 3)},
      reminderMinutes: 30,
    );
    SyncRecord rec(CalendarEvent e) => SyncRecord.fromJson(
      SyncRecord(
        collection: Collections.events,
        id: e.id,
        data: e.toData(),
        updatedAt: 1,
      ).toJson(),
    );
    final back = CalendarEvent.fromRecord(rec(timed));
    expect(back.start, timed.start);
    expect(back.end, timed.end);
    expect(back.recurrence, timed.recurrence);
    expect(back.exceptions, timed.exceptions);
    expect(back.reminderMinutes, 30);
    expect(back.involves('m1'), isTrue);
    expect(back.involves('m2'), isFalse);

    final allDay = CalendarEvent(
      id: 'b',
      title: 'Urlaub',
      start: DateTime(2026, 8, 1),
      end: DateTime(2026, 8, 15),
      allDay: true,
    );
    expect(allDay.toData()['start'], '2026-08-01');
    expect(CalendarEvent.fromRecord(rec(allDay)).end, DateTime(2026, 8, 15));
  });

  test('weekly series on several weekdays', () {
    // Tuesday 1 Sep 2026, 17:00; Tuesdays and Thursdays every other week.
    final e = event(
      start: DateTime(2026, 9, 1, 17),
      recurrence: const Recurrence(
        RecurrenceFrequency.weekly,
        interval: 2,
        weekdays: [2, 4],
      ),
      exceptions: {DateTime(2026, 9, 17)},
    );
    expect(starts(e, DateTime(2026, 9, 1), DateTime(2026, 10, 1)), [
      DateTime(2026, 9, 1, 17),
      DateTime(2026, 9, 3, 17),
      DateTime(2026, 9, 15, 17),
      DateTime(2026, 9, 29, 17),
    ]);
    // Far in the future the skip-ahead still lands on the right weeks.
    expect(starts(e, DateTime(2027, 9, 6), DateTime(2027, 9, 20)), [
      DateTime(2027, 9, 14, 17),
      DateTime(2027, 9, 16, 17),
    ]);
    expect(e.nthStart(3), DateTime(2026, 9, 15, 17));
  });

  test('weekdays before the first start are skipped', () {
    // Wednesday start with Monday and Wednesday: first week only Wednesday.
    final e = event(
      start: DateTime(2026, 9, 2, 8),
      recurrence: const Recurrence(
        RecurrenceFrequency.weekly,
        weekdays: [1, 3],
      ),
    );
    expect(starts(e, DateTime(2026, 8, 30), DateTime(2026, 9, 10)), [
      DateTime(2026, 9, 2, 8),
      DateTime(2026, 9, 7, 8),
      DateTime(2026, 9, 9, 8),
    ]);
  });

  test('weekdays and ical uid survive a round trip', () {
    final e = CalendarEvent(
      id: 'x',
      title: 'Training',
      start: DateTime(2026, 9, 1, 17),
      end: DateTime(2026, 9, 1, 18),
      recurrence: const Recurrence(
        RecurrenceFrequency.weekly,
        weekdays: [4, 2, 2],
      ),
      icalUid: 'ABC-123',
    );
    final back = CalendarEvent.fromRecord(
      SyncRecord(collection: 'events', id: 'x', data: e.toData(), updatedAt: 1),
    );
    expect(back.recurrence!.weekdays, [2, 4]);
    expect(back.uid, 'ABC-123');
    expect(back.withId('y').uid, 'y@famio');
  });

  group('a series moved as a whole (#656)', () {
    // Thursdays at 16:00, without Christmas Eve.
    final thursdays = event(
      start: DateTime(2026, 12, 3, 16),
      recurrence: const Recurrence(RecurrenceFrequency.weekly),
      exceptions: {DateTime(2026, 12, 24)},
    );
    CalendarEvent at(CalendarEvent e, DateTime start, {Recurrence? rule}) =>
        e.copyWith(
          start: start,
          end: start.add(const Duration(hours: 1)),
          recurrence: rule ?? e.recurrence,
        );

    test('to another weekday: weeks left out stay out', () {
      final moved = thursdays.movedSeries(
        at(thursdays, DateTime(2026, 12, 7, 17, 30)),
        DateTime(2026, 12, 10, 16),
      );
      expect(starts(moved, DateTime(2026, 11, 29), DateTime(2027, 1, 5)), [
        DateTime(2026, 11, 30, 17, 30),
        DateTime(2026, 12, 7, 17, 30),
        DateTime(2026, 12, 14, 17, 30),
        // Not the 21st, the week of Christmas Eve.
        DateTime(2026, 12, 28, 17, 30),
        DateTime(2027, 1, 4, 17, 30),
      ]);
    });

    test('only to another time: the same days', () {
      final moved = thursdays.movedSeries(
        at(thursdays, DateTime(2026, 12, 10, 15)),
        DateTime(2026, 12, 10, 16),
      );
      expect(moved.start, DateTime(2026, 12, 3, 15));
      expect(moved.exceptions, thursdays.exceptions);
    });

    test('chosen weekdays and daily series keep the days left out', () {
      final twice = event(
        start: DateTime(2026, 12, 7, 16),
        recurrence: const Recurrence(
          RecurrenceFrequency.weekly,
          weekdays: [1, 3],
        ),
        exceptions: {DateTime(2026, 12, 21)},
      );
      expect(
        twice
            .movedSeries(
              at(twice, DateTime(2026, 12, 9, 16)),
              DateTime(2026, 12, 7, 16),
            )
            .exceptions,
        twice.exceptions,
      );
      final daily = event(
        start: DateTime(2026, 12, 1, 8),
        recurrence: const Recurrence(RecurrenceFrequency.daily),
        exceptions: {DateTime(2026, 12, 24)},
      );
      expect(
        daily
            .movedSeries(
              at(daily, DateTime(2026, 12, 11, 8)),
              DateTime(2026, 12, 10, 8),
            )
            .exceptions,
        daily.exceptions,
      );
    });

    test('by whole weeks: the days left out stay as they are (#677)', () {
      final moved = thursdays.movedSeries(
        at(thursdays, DateTime(2026, 12, 10, 16)),
        DateTime(2026, 12, 3, 16),
      );
      expect(starts(moved, DateTime(2026, 12, 1), DateTime(2027, 1, 2)), [
        DateTime(2026, 12, 10, 16),
        DateTime(2026, 12, 17, 16),
        DateTime(2026, 12, 31, 16),
      ]);
      // Every other week, one week later: other days, they move along.
      const biweekly = Recurrence(RecurrenceFrequency.weekly, interval: 2);
      final other = event(
        start: DateTime(2026, 12, 10, 16),
        recurrence: biweekly,
        exceptions: {DateTime(2026, 12, 24)},
      );
      expect(
        other
            .movedSeries(
              at(other, DateTime(2026, 12, 17, 16)),
              DateTime(2026, 12, 10, 16),
            )
            .exceptions,
        {DateTime(2026, 12, 31)},
      );
    });

    test('an end date moves along unless it was changed (#677)', () {
      Recurrence until(int day) => Recurrence(
        RecurrenceFrequency.weekly,
        until: DateTime(2026, 12, day),
      );
      final series = event(
        start: DateTime(2026, 12, 3, 16),
        recurrence: until(17),
      );
      List<DateTime> to(int day, {Recurrence? rule}) => starts(
        series.movedSeries(
          at(series, DateTime(2026, 12, day, 16), rule: rule),
          DateTime(2026, 12, 3, 16),
        ),
        DateTime(2026, 11, 20),
        DateTime(2027, 2, 1),
      );
      // Fridays: still three of them.
      expect([for (final d in to(4)) d.day], [4, 11, 18]);
      expect([for (final d in to(1)) d.day], [1, 8, 15]);
      // Begins a week later, ends as said.
      expect([for (final d in to(10)) d.day], [10, 17]);
      expect([for (final d in to(4, rule: until(13))) d.day], [4, 11]);
    });

    test('a series with an end does not vanish when it moves (#696)', () {
      List<int> days(
        RecurrenceFrequency every,
        DateTime from,
        DateTime until,
        DateTime opened,
        DateTime to,
      ) {
        final series = event(
          start: from,
          recurrence: Recurrence(every, until: until),
        );
        return [
          for (final d in starts(
            series.movedSeries(at(series, to), opened),
            DateTime(2027),
            DateTime(2028),
          ))
            d.day,
        ];
      }

      const daily = RecurrenceFrequency.daily;
      const weekly = RecurrenceFrequency.weekly;
      final monday = DateTime(2027, 3, 29, 8), friday = DateTime(2027, 4, 2);
      // The holiday camp a week later, a day later, a day earlier.
      expect(days(daily, monday, friday, monday, DateTime(2027, 4, 5, 8)), [
        5, 6, 7, 8, 9, //
      ]);
      expect(days(daily, monday, friday, monday, DateTime(2027, 3, 30, 8)), [
        30, 31, 1, 2, 3, //
      ]);
      expect(days(daily, monday, friday, monday, DateTime(2027, 3, 28, 8)), [
        28, 29, 30, 31, 1, //
      ]);
      // Three Thursdays, three weeks later; and the last one a week later.
      final first = DateTime(2027, 1, 7, 16), end = DateTime(2027, 1, 21);
      expect(days(weekly, first, end, first, DateTime(2027, 1, 28, 16)), [
        28, 4, 11, //
      ]);
      expect(
        days(
          weekly,
          first,
          end,
          DateTime(2027, 1, 21, 16),
          DateTime(2027, 1, 28, 16),
        ),
        [14, 21, 28],
      );
      // Still before the end: that stays as said (#677).
      expect(days(weekly, first, end, first, DateTime(2027, 1, 14, 16)), [
        14, 21, //
      ]);
    });

    test('monthly: to a day of the month, also the 31st (#677)', () {
      const monthly = Recurrence(RecurrenceFrequency.monthly);
      final series = event(
        start: DateTime(2026, 9, 30, 16),
        recurrence: monthly,
        exceptions: {DateTime(2026, 11, 30), DateTime(2027, 1, 30)},
      );
      final last = series.movedSeries(
        at(series, DateTime(2026, 12, 31, 16)),
        DateTime(2026, 12, 30, 16),
      );
      expect(starts(last, DateTime(2026, 9, 1), DateTime(2027, 6, 1)), [
        DateTime(2026, 10, 31, 16),
        DateTime(2026, 12, 31, 16),
        // Not January: that one was left out.
        DateTime(2027, 3, 31, 16),
        DateTime(2027, 5, 31, 16),
      ]);
      // Into the next month.
      final second = series.movedSeries(
        at(series, DateTime(2027, 1, 2, 16)),
        DateTime(2026, 12, 30, 16),
      );
      expect(starts(second, DateTime(2026, 9, 1), DateTime(2027, 4, 1)), [
        for (final (y, m) in [(2026, 10), (2026, 11), (2027, 1), (2027, 3)])
          DateTime(y, m, 2, 16),
      ]);
      // By a whole month: what was left out stays.
      expect(
        series
            .movedSeries(
              at(series, DateTime(2026, 10, 30, 16)),
              DateTime(2026, 9, 30, 16),
            )
            .exceptions,
        series.exceptions,
      );
      // 29 February: begins in the next leap year.
      final yearly = event(
        start: DateTime(2026, 2, 28, 16),
        recurrence: const Recurrence(RecurrenceFrequency.yearly),
      );
      expect(
        yearly
            .movedSeries(
              at(yearly, DateTime(2028, 2, 29, 16)),
              DateTime(2028, 2, 28, 16),
            )
            .start,
        DateTime(2028, 2, 29, 16),
      );
    });

    group('with another repetition, the date that was open stays (#684)', () {
      final open = DateTime(2026, 12, 31, 16);
      final since2024 = event(
        start: DateTime(2024, 9, 5, 16),
        recurrence: const Recurrence(RecurrenceFrequency.weekly),
        exceptions: {DateTime(2026, 12, 24)},
      );
      CalendarEvent changed(Recurrence? rule, {DateTime? to}) =>
          since2024.movedSeries(
            since2024.copyWith(
              start: to ?? open,
              end: (to ?? open).add(const Duration(hours: 1)),
              recurrence: rule,
            ),
            open,
          );
      List<DateTime> around(CalendarEvent e) =>
          starts(e, DateTime(2026, 12, 14), DateTime(2027, 2, 1));

      test('none: it is a single appointment', () {
        final single = changed(null);
        expect(single.start, open);
        expect(single.end, open.add(const Duration(hours: 1)));
        expect(single.recurrence, isNull);
        expect(single.exceptions, isEmpty);
        // Moved at the same time.
        final friday = DateTime(2027, 1, 1, 15);
        expect(changed(null, to: friday).start, friday);
      });

      test('every other week: counted from it, also back', () {
        final e = changed(
          const Recurrence(RecurrenceFrequency.weekly, interval: 2),
        );
        expect(around(e), [
          DateTime(2026, 12, 17, 16),
          open,
          DateTime(2027, 1, 14, 16),
          DateTime(2027, 1, 28, 16),
        ]);
        expect(e.start.isBefore(DateTime(2024, 9, 20)), isTrue);
      });

      test('other weekdays, every other week', () {
        final e = changed(
          const Recurrence(
            RecurrenceFrequency.weekly,
            interval: 2,
            weekdays: [DateTime.tuesday, DateTime.thursday],
          ),
        );
        expect(around(e), [
          DateTime(2026, 12, 15, 16),
          DateTime(2026, 12, 17, 16),
          DateTime(2026, 12, 29, 16),
          open,
          DateTime(2027, 1, 12, 16),
          DateTime(2027, 1, 14, 16),
          DateTime(2027, 1, 26, 16),
          DateTime(2027, 1, 28, 16),
        ]);
        // Without the weekday it was opened on: the rule as it was chosen.
        final tuesdays = changed(
          const Recurrence(
            RecurrenceFrequency.weekly,
            weekdays: [DateTime.tuesday],
          ),
        );
        expect(tuesdays.start, DateTime(2024, 9, 10, 16));
      });

      test('monthly, yearly and every third day', () {
        final monthly = changed(const Recurrence(RecurrenceFrequency.monthly));
        expect(monthly.start, DateTime(2024, 10, 31, 16));
        expect(around(monthly), [open, DateTime(2027, 1, 31, 16)]);
        final yearly = changed(
          const Recurrence(RecurrenceFrequency.yearly, interval: 2),
        );
        expect(yearly.start, DateTime(2024, 12, 31, 16));
        expect(around(yearly), [open]);
        final third = changed(
          const Recurrence(RecurrenceFrequency.daily, interval: 3),
        );
        expect(around(third), contains(open));
        // Christmas Eve is still left out.
        final daily = changed(const Recurrence(RecurrenceFrequency.daily));
        expect(around(daily), isNot(contains(DateTime(2026, 12, 24, 16))));
        expect(daily.start, since2024.start);
      });
    });

    test('across a clock change the time of day stays', () {
      // In the family's zone, whatever the machine's is.
      tz_data.initializeTimeZones();
      final berlin = tz.getLocation('Europe/Berlin');
      final series = event(
        start: tz.TZDateTime(berlin, 2026, 10, 1, 16),
        recurrence: const Recurrence(RecurrenceFrequency.weekly),
      );
      final moved = series.movedSeries(
        at(series, tz.TZDateTime(berlin, 2026, 10, 26, 16)),
        tz.TZDateTime(berlin, 2026, 10, 22, 16),
      );
      expect(moved.start, tz.TZDateTime(berlin, 2026, 10, 5, 16));
      expect(moved.end, tz.TZDateTime(berlin, 2026, 10, 5, 17));
    });

    test('a trip of several days keeps its length', () {
      final trip = CalendarEvent(
        id: 'e',
        title: 'Oma',
        start: DateTime(2026, 10, 9),
        end: DateTime(2026, 10, 12),
        allDay: true,
        recurrence: const Recurrence(RecurrenceFrequency.monthly),
      );
      final moved = trip.movedSeries(
        trip.copyWith(
          start: DateTime(2026, 10, 24),
          end: DateTime(2026, 10, 27),
        ),
        DateTime(2026, 10, 9),
      );
      expect(moved.start, DateTime(2026, 10, 24));
      expect(moved.end, DateTime(2026, 10, 27));
    });
  });
}
