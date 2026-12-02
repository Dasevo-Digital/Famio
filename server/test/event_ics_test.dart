import 'package:famio_server/famio_server.dart';
import 'package:famio_server/src/calendar/event_ics.dart';
import 'package:famio_shared/famio_shared.dart';
import 'package:test/test.dart';
import 'package:timezone/timezone.dart' as tz;

String wrap(String body) =>
    'BEGIN:VCALENDAR\r\nVERSION:2.0\r\nBEGIN:VEVENT\r\nUID:x\r\n'
    '$body\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n';

void main() {
  late tz.Location berlin;
  setUpAll(() {
    FamioServerApp.initTimeZones();
    berlin = tz.getLocation('Europe/Berlin');
  });

  ParsedEvent parse(String body) =>
      parseEventIcs(wrap(body), id: 'x', location: berlin);

  test('UNTIL at midnight keeps the last day of the series', () {
    final e = parse(
      'DTSTART;TZID=Europe/Berlin:20261006T170000\r\n'
      'DTEND;TZID=Europe/Berlin:20261006T180000\r\n'
      'RRULE:FREQ=WEEKLY;BYDAY=TU,TH;UNTIL=20261231T230000Z',
    ).event!;
    expect(e.recurrence!.until, DateTime(2026, 12, 31));
    // Written back, the series ends on the same day.
    final ics = eventToIcs(e, location: berlin, updatedAt: 0);
    expect(ics, contains('UNTIL=20261231T225959Z'));
  });

  test('every weekday becomes a weekly series on five days', () {
    final e = parse(
      'DTSTART:20261005T060000Z\r\nDTEND:20261005T063000Z\r\n'
      'RRULE:FREQ=DAILY;BYDAY=MO,TU,WE,TH,FR;COUNT=7',
    ).event!;
    expect(e.recurrence!.frequency, RecurrenceFrequency.weekly);
    expect(e.recurrence!.weekdays, [1, 2, 3, 4, 5]);
    // Seven workdays from Monday 5 October: until Tuesday 13 October.
    expect(e.recurrence!.until, DateTime(2026, 10, 13));
  });

  test('rules without an equivalent are reported', () {
    for (final rule in [
      'FREQ=MONTHLY;BYDAY=2TU',
      'FREQ=YEARLY;BYMONTH=3,9',
      'FREQ=WEEKLY;BYHOUR=9,17',
      'FREQ=MONTHLY;BYSETPOS=-1;BYDAY=FR',
    ]) {
      final parsed = parse(
        'DTSTART:20261013T170000Z\r\nDTEND:20261013T180000Z\r\nRRULE:$rule',
      );
      expect(parsed.event, isNull, reason: rule);
      expect(parsed.unsupported, contains('Wiederholungsregel'));
    }
  });

  test('all-day events and reminders', () {
    final e = parse(
      'DTSTART;VALUE=DATE:20261224\r\nDTEND;VALUE=DATE:20261227\r\n'
      'SUMMARY:Weihnachten bei Oma\r\nBEGIN:VALARM\r\nACTION:DISPLAY\r\n'
      'TRIGGER:-PT15H\r\nEND:VALARM',
    ).event!;
    expect(e.allDay, isTrue);
    expect(e.start, DateTime(2026, 12, 24));
    expect(e.end, DateTime(2026, 12, 27));
    // 9:00 on the day before.
    expect(e.reminderMinutes, 900);
    final ics = eventToIcs(e, location: berlin, updatedAt: 0);
    expect(ics, contains('DTSTART;VALUE=DATE:20261224'));
    expect(ics, contains('TRIGGER:-PT15H'));
  });

  test('several reminders: one alarm each, read back as they were '
      '(#345)', () {
    final e = CalendarEvent(
      id: 'x',
      title: 'Zahnarzt',
      start: DateTime.utc(2026, 12, 10, 9).toLocal(),
      end: DateTime.utc(2026, 12, 10, 10).toLocal(),
      reminders: const [60, 1440, 0],
    );
    final ics = eventToIcs(e, location: berlin, updatedAt: 0);
    expect('BEGIN:VALARM'.allMatches(ics), hasLength(3));
    expect(ics, contains('TRIGGER:-P1D'));
    expect(ics, contains('TRIGGER:-PT1H'));
    expect(ics, contains('TRIGGER:PT0M'));
    final back = parseEventIcs(ics, id: 'x', location: berlin).event!;
    expect(back.reminders, [1440, 60, 0]);
    expect(back.reminderMinutes, 1440);

    // None: no alarm at all.
    final none = eventToIcs(
      e.copyWith(reminders: const []),
      location: berlin,
      updatedAt: 0,
    );
    expect(none, isNot(contains('VALARM')));
  });

  test('alarms of another app: all before or after the start count, '
      'those at a fixed time or the end do not', () {
    String alarm(String trigger) =>
        'BEGIN:VALARM\r\nACTION:DISPLAY\r\n$trigger\r\nEND:VALARM';
    final e = parse(
      'DTSTART:20261210T090000Z\r\nDTEND:20261210T100000Z\r\n'
      '${alarm('TRIGGER:-PT15M')}\r\n'
      '${alarm('TRIGGER:-P2D')}\r\n'
      '${alarm('TRIGGER;VALUE=DATE-TIME:19760401T005545Z')}\r\n'
      '${alarm('TRIGGER;RELATED=END:PT0M')}\r\n'
      '${alarm('TRIGGER:-PT15M')}\r\n'
      '${alarm('TRIGGER:PT10M')}',
    ).event!;
    expect(e.reminders, [2880, 15, -10]);
  });

  test('more than five alarms: the five closest to the start (#345)', () {
    final alarms = [
      for (final m in [5, 10, 15, 30, 60, 120, 1440])
        'BEGIN:VALARM\r\nACTION:DISPLAY\r\nTRIGGER:-PT${m}M\r\nEND:VALARM',
    ].join('\r\n');
    final e = parse(
      'DTSTART:20261210T090000Z\r\nDTEND:20261210T100000Z\r\n$alarms',
    ).event!;
    expect(e.reminders, [60, 30, 15, 10, 5]);
  });

  test('alarms more than a year before or after the start are left out', () {
    String alarm(String trigger) =>
        'BEGIN:VALARM\r\nACTION:DISPLAY\r\n$trigger\r\nEND:VALARM';
    final e = parse(
      'DTSTART:20261210T090000Z\r\nDTEND:20261210T100000Z\r\n'
      '${alarm('TRIGGER:-P20000000W')}\r\n'
      '${alarm('TRIGGER:-P99999999999999999999D')}\r\n'
      '${alarm('TRIGGER:-P367D')}\r\n'
      '${alarm('TRIGGER:P400D')}\r\n'
      '${alarm('TRIGGER:-P366D')}\r\n'
      '${alarm('TRIGGER:-PT30M')}',
    ).event!;
    expect(e.reminders, [366 * 1440, 30]);
    // The event's own data has no other values either.
    expect(e.toData()['reminders'], [366 * 1440, 30]);
  });

  test('private events are only marked confidential when allowed', () {
    const body =
        'DTSTART:20261013T170000Z\r\nDTEND:20261013T180000Z\r\nCLASS:PRIVATE';
    expect(parse(body).event!.confidential, isTrue);
    expect(
      parseEventIcs(
        wrap(body),
        id: 'x',
        location: berlin,
        allowConfidential: false,
      ).event!.confidential,
      isFalse,
    );
  });

  test('a change from another app keeps who brings and picks up', () {
    final existing = CalendarEvent(
      id: 'x',
      title: 'Training',
      start: DateTime(2026, 10, 8, 17),
      end: DateTime(2026, 10, 8, 18),
      bringerId: 'papa',
      pickerId: 'mama',
      countdown: true,
    );
    final changed = parseEventIcs(
      eventToIcs(
        existing.copyWith(title: 'Training (Halle 2)'),
        location: berlin,
        updatedAt: 0,
      ),
      id: 'x',
      location: berlin,
      existing: existing,
    ).event!;
    expect(changed.title, 'Training (Halle 2)');
    expect((changed.bringerId, changed.pickerId), ('papa', 'mama'));
    expect(changed.countdown, isTrue);
  });

  test('an edit in another calendar app keeps the attachments', () {
    const photo = FileRef(id: 'f1', name: 'a.jpg', mime: 'image/jpeg', size: 3);
    final existing = CalendarEvent(
      id: 'x',
      title: 'Training',
      start: DateTime(2026, 10, 8, 17),
      end: DateTime(2026, 10, 8, 18),
      files: const [photo],
    );
    final changed = parseEventIcs(
      eventToIcs(
        existing.copyWith(title: 'Training (Halle 2)'),
        location: berlin,
        updatedAt: 0,
      ),
      id: 'x',
      location: berlin,
      existing: existing,
    ).event!;
    expect(changed.title, 'Training (Halle 2)');
    expect(changed.files.single.id, 'f1');
  });
}
