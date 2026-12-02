import 'package:famio_shared/famio_shared.dart';
import 'package:test/test.dart';

CalendarEvent _read(Map<String, Object?> data) => CalendarEvent.fromRecord(
  SyncRecord(
    collection: Collections.events,
    id: 'e',
    data: {
      'title': 'Elternabend',
      'start': '2026-12-10T18:00:00.000Z',
      'end': '2026-12-10T19:00:00.000Z',
      ...data,
    },
    updatedAt: 1,
  ),
);

/// Several reminders per appointment (#345); older apps know only the
/// single `reminderMinutes`.
void main() {
  test('kept earliest first, each once, at most five: the five closest '
      'to the start', () {
    final e = CalendarEvent(
      id: 'e',
      title: 'Zahnarzt',
      start: DateTime(2026, 12, 10, 9),
      end: DateTime(2026, 12, 10, 10),
      reminders: const [60, 1440, 60, 15, 0, 5, 120],
    );
    expect(e.reminders, [120, 60, 15, 5, 0]);
    expect(e.reminderMinutes, 120);
    expect(CalendarEvent.maxReminders, 5);
    // After the start counts as close as before it; of two as close, the
    // one before it.
    expect(
      CalendarEvent.normalizeReminders(const [10080, 2880, 1440, -60, 60, -30]),
      [2880, 1440, 60, -30, -60],
    );
    expect(
      CalendarEvent.normalizeReminders(const [-60, 60, 30, -30, 10, -10]),
      [60, 30, 10, -10, -30],
    );
  });

  test('reminders more than a year before or after the start are left '
      'out', () {
    // CalendarEvent.maxReminderMinutes.
    const year = 366 * 24 * 60;
    final e = CalendarEvent(
      id: 'e',
      title: 'Zahnarzt',
      start: DateTime(2026, 12, 10, 9),
      end: DateTime(2026, 12, 10, 10),
      reminders: const [150000000000, year, year + 1, -year, -year - 1, 60],
    );
    expect(e.reminders, [year, 60, -year]);
    // Also the extremes of an int, and as the single field.
    expect(
      CalendarEvent.normalizeReminders(const [
        -9223372036854775807 - 1,
        9223372036854775807,
      ]),
      isEmpty,
    );
    expect(
      CalendarEvent(
        id: 'e',
        title: 'x',
        start: DateTime(2026, 12, 10, 9),
        end: DateTime(2026, 12, 10, 10),
        reminderMinutes: -150000000000,
      ).reminders,
      isEmpty,
    );
    // Read from a record: the list without them, its earliest named.
    expect(
      _read({
        'reminderMinutes': 150000000000,
        'reminders': [150000000000, 60, -600000],
      }).reminders,
      [60],
    );
    expect(_read({'reminderMinutes': 1e12}).reminders, isEmpty);
    expect(_read({'reminderMinutes': double.infinity}).reminders, isEmpty);
    expect(
      _read({
        'reminderMinutes': 60,
        'reminders': [double.infinity, 60, double.nan],
      }).reminders,
      [60],
    );
  });

  test('a round trip keeps the list and writes the earliest for older '
      'apps', () {
    final e = CalendarEvent(
      id: 'e',
      title: 'Zahnarzt',
      start: DateTime(2026, 12, 10, 9),
      end: DateTime(2026, 12, 10, 10),
      reminders: const [60, 1440],
    );
    final data = e.toData();
    expect(data['reminders'], [1440, 60]);
    expect(data['reminderMinutes'], 1440);
    final back = CalendarEvent.fromRecord(
      SyncRecord.fromJson(
        SyncRecord(
          collection: Collections.events,
          id: 'e',
          data: data,
          updatedAt: 1,
        ).toJson(),
      ),
    );
    expect(back.reminders, [1440, 60]);
    // No reminder at all: an empty list and no single one.
    final none = e.copyWith(reminders: const []).toData();
    expect(none['reminders'], isEmpty);
    expect(none['reminderMinutes'], isNull);
  });

  test('an appointment of an older app has its single reminder', () {
    expect(_read({'reminderMinutes': 30}).reminders, [30]);
    expect(_read({'reminderMinutes': null}).reminders, isEmpty);
    expect(_read({}).reminders, isEmpty);
  });

  test('an older app that changed or removed the reminder wins', () {
    // Unchanged: the list counts.
    expect(
      _read({
        'reminderMinutes': 1440,
        'reminders': [1440, 60],
      }).reminders,
      [1440, 60],
    );
    // The single reminder changed to 15 minutes: only that one.
    expect(
      _read({
        'reminderMinutes': 15,
        'reminders': [1440, 60],
      }).reminders,
      [15],
    );
    // Removed: none.
    expect(
      _read({
        'reminderMinutes': null,
        'reminders': [1440, 60],
      }).reminders,
      isEmpty,
    );
  });

  test('the old constructor argument and copyWith still work', () {
    final e = CalendarEvent(
      id: 'e',
      title: 'x',
      start: DateTime(2026, 12, 10, 9),
      end: DateTime(2026, 12, 10, 10),
      reminderMinutes: 30,
    );
    expect(e.reminders, [30]);
    expect(e.copyWith(reminderMinutes: null).reminders, isEmpty);
    expect(e.copyWith(title: 'y').reminders, [30]);
    expect(e.withId('f').reminders, [30]);
  });

  test('values that are no numbers are left out', () {
    expect(
      _read({
        'reminderMinutes': 60,
        'reminders': [60, 'x', null, 15.0],
      }).reminders,
      [60, 15],
    );
  });
}
