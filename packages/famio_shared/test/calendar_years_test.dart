import 'package:famio_shared/famio_shared.dart';
import 'package:test/test.dart';

/// Appointments and tasks only take years a calendar knows (#717).
void main() {
  bool valid(String collection, Map<String, Object?> data) => recordDataIsValid(
    SyncRecord(collection: collection, id: 'x', data: data, updatedAt: 1),
  );

  final event = {
    'title': 'Training',
    'start': '2027-01-05T16:00:00.000Z',
    'end': '2027-01-05T17:00:00.000Z',
  };
  bool start(String v) => valid(Collections.events, {...event, 'start': v});
  bool end(String v) => valid(Collections.events, {...event, 'end': v});
  bool until(String v) => valid(Collections.events, {
    ...event,
    'recurrence': {'frequency': 'weekly', 'interval': 1, 'until': v},
  });

  test('an appointment from 1600 to 2200', () {
    expect(start('1600-01-01'), isTrue);
    expect(start('1599-12-31'), isFalse);
    expect(start('-271821-04-21T00:00:00.000Z'), isFalse);
    expect(end('2200-12-31T23:59:59.000Z'), isTrue);
    expect(end('2201-01-01T00:00:00.000Z'), isFalse);
    expect(end('+275760-09-12T00:00:00.000Z'), isFalse);
  });

  test('a birthday without a year, as Apple writes it', () {
    expect(start('1604-02-29'), isTrue);
    // The one of 31 December ends in the year after.
    expect(start('1604-12-31'), isTrue);
    expect(end('1605-01-01'), isTrue);
  });

  test('a series may be meant to go on forever', () {
    expect(until('2030-06-30'), isTrue);
    expect(until('9999-12-31'), isTrue);
    expect(until('+10000-01-01'), isFalse);
    expect(until('1599-12-31'), isFalse);
    expect(
      valid(Collections.events, {
        ...event,
        'exceptions': ['2027-01-12', '0001-01-01'],
      }),
      isFalse,
    );
  });

  test('a task with each of its dates', () {
    for (final field in ['due', 'remindAt', 'completedAt', 'createdAt']) {
      bool at(String v) =>
          valid(Collections.tasks, {'title': 'Müll', field: v});
      expect(at('1900-01-01T00:00:00.000'), isTrue, reason: field);
      expect(at('2200-12-31T00:00:00.000'), isTrue, reason: field);
      expect(at('0001-01-01T00:00:00.000'), isFalse, reason: field);
      expect(at('2201-01-01T00:00:00.000'), isFalse, reason: field);
    }
  });

  test('what has no date, or no readable one, stays as it was', () {
    expect(valid(Collections.events, {'title': 'x'}), isTrue);
    expect(start('irgendwann'), isTrue);
    expect(valid(Collections.tasks, {'title': 'x', 'due': null}), isTrue);
    // Everybody's history may be older.
    expect(
      valid(Collections.children, {'name': 'Oma', 'birthday': '1899-05-01'}),
      isTrue,
    );
  });
}
