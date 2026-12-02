import 'package:famio_client/famio_client.dart';
import 'package:test/test.dart';

void main() {
  final from = DateTime(2026, 10, 1, 12);
  final to = DateTime(2026, 10, 8, 12);

  test('event reminders respect participants and offsets', () {
    final events = [
      CalendarEvent(
        id: 'sport',
        title: 'Fußball',
        start: DateTime(2026, 9, 1, 17),
        end: DateTime(2026, 9, 1, 18),
        memberIds: const ['kid'],
        recurrence: const Recurrence(RecurrenceFrequency.weekly),
        reminderMinutes: 60,
      ),
      CalendarEvent(
        id: 'family',
        title: 'Oma Geburtstag',
        start: DateTime(2026, 10, 3),
        end: DateTime(2026, 10, 4),
        allDay: true,
        reminderMinutes: 0,
      ),
      CalendarEvent(
        id: 'none',
        title: 'Ohne Erinnerung',
        start: DateTime(2026, 10, 2, 9),
        end: DateTime(2026, 10, 2, 10),
      ),
    ];

    final forKid = upcomingReminders(
      events: events,
      tasks: const [],
      memberId: 'kid',
      from: from,
      to: to,
    );
    // 1 Sep is a Tuesday: 6 Oct 16:00, plus the birthday on 3 Oct.
    expect(
      [for (final r in forKid) r.at],
      [DateTime(2026, 10, 3), DateTime(2026, 10, 6, 16)],
    );

    final forMum = upcomingReminders(
      events: events,
      tasks: const [],
      memberId: 'mum',
      from: from,
      to: to,
    );
    expect([for (final r in forMum) r.title], ['Oma Geburtstag']);
  });

  test('several reminders of one appointment: one notification each, '
      'with stable ids (#345)', () {
    CalendarEvent dentist(List<int> reminders) => CalendarEvent(
      id: 'dentist',
      title: 'Zahnarzt',
      start: DateTime(2026, 10, 5, 10),
      end: DateTime(2026, 10, 5, 11),
      reminders: reminders,
    );
    List<DueReminder> due(CalendarEvent e) => upcomingReminders(
      events: [e],
      tasks: const [],
      memberId: 'mum',
      from: from,
      to: to,
    );

    final both = due(dentist(const [60, 1440]));
    expect(
      [for (final r in both) r.at],
      [DateTime(2026, 10, 4, 10), DateTime(2026, 10, 5, 9)],
    );
    expect({for (final r in both) r.notificationId}, hasLength(2));
    expect(both.every((r) => r.occurrence?.event.id == 'dentist'), isTrue);

    // Taking one away keeps the other one's id: only one is cancelled.
    final one = due(dentist(const [60]));
    expect(one.single.notificationId, both.last.notificationId);
    expect(one.single.key, both.last.key);
    // The occurrence is still found in the key.
    expect(
      eventOfReminderKey(one.single.key.substring('event:'.length)),
      both.last.occurrence!.key,
    );
    // Keys of older versions (without the minutes) read the same.
    expect(eventOfReminderKey('dentist@x'), 'dentist@x');
  });

  test('reminder just before a running event is not in the past', () {
    final events = [
      CalendarEvent(
        id: 'now',
        title: 'Läuft schon',
        start: from.subtract(const Duration(minutes: 10)),
        end: from.add(const Duration(hours: 1)),
        reminderMinutes: 5,
      ),
    ];
    expect(
      upcomingReminders(
        events: events,
        tasks: const [],
        memberId: 'x',
        from: from,
        to: to,
      ),
      isEmpty,
    );
  });

  test('task reminders go to the assignee and skip done tasks', () {
    final at = DateTime(2026, 10, 2, 18);
    final tasks = [
      Task(id: '1', title: 'Müll', remindAt: at, assigneeIds: ['kid']),
      Task(id: '2', title: 'Alle', remindAt: at),
      Task(id: '3', title: 'Erledigt', remindAt: at, done: true),
      Task(id: '4', title: 'Vergangen', remindAt: DateTime(2026, 9, 1)),
    ];
    final titles = [
      for (final r in upcomingReminders(
        events: const [],
        tasks: tasks,
        memberId: 'mum',
        from: from,
        to: to,
      ))
        r.title,
    ];
    expect(titles, ['Alle']);
  });

  test('notification ids are stable and positive', () {
    final r = DueReminder(key: 'event:abc', at: from, title: 't');
    expect(
      r.notificationId,
      DueReminder(key: 'event:abc', at: to, title: 'x').notificationId,
    );
    expect(r.notificationId, isNonNegative);
    expect(
      r.notificationId,
      isNot(DueReminder(key: 'event:abd', at: from, title: 't').notificationId),
    );
  });

  test('lifts remind the one who brings and the one who picks up', () {
    final training = CalendarEvent(
      id: 'e',
      title: 'Training',
      start: DateTime(2026, 10, 8, 17),
      end: DateTime(2026, 10, 8, 18, 30),
      bringerId: 'papa',
      pickerId: 'mama',
    );
    List<(String, DateTime)> forMember(String id) => [
      for (final r in upcomingReminders(
        events: [training],
        tasks: const [],
        memberId: id,
        from: DateTime(2026, 10, 8),
        to: DateTime(2026, 10, 9),
      ))
        (r.title, r.at),
    ];
    expect(forMember('papa'), [
      ('🚗 Bringen: Training', DateTime(2026, 10, 8, 16, 30)),
    ]);
    expect(forMember('mama'), [
      ('🚗 Abholen: Training', DateTime(2026, 10, 8, 18, 15)),
    ]);
    expect(forMember('mia'), isEmpty);
    final back = CalendarEvent.fromRecord(
      SyncRecord(
        collection: 'events',
        id: 'e',
        data: training.toData(),
        updatedAt: 1,
      ),
    );
    expect((back.bringerId, back.pickerId), ('papa', 'mama'));
    expect(back.copyWith(pickerId: null).pickerId, isNull);
  });

  test('lift reminders speak the app\'s language, with the same key', () {
    final lift = CalendarEvent(
      id: 'e',
      title: 'Training',
      start: DateTime(2026, 10, 8, 17),
      end: DateTime(2026, 10, 8, 18, 30),
      bringerId: 'papa',
      pickerId: 'papa',
    );
    List<(String, String)> reminders() => [
      for (final r in upcomingReminders(
        events: [lift],
        tasks: const [],
        memberId: 'papa',
        from: DateTime(2026, 10, 8),
        to: DateTime(2026, 10, 9),
      ))
        (r.key, r.title),
    ];
    final german = reminders();
    final before = sharedTexts;
    addTearDown(() => sharedTexts = before);
    for (final (language, bring, pick) in [
      ('en', '🚗 Drop off: Training', '🚗 Pick up: Training'),
      ('es', '🚗 Llevar: Training', '🚗 Recoger: Training'),
    ]) {
      sharedTexts = (key, german) => sharedTranslation(language, key) ?? german;
      final shown = reminders();
      expect([for (final (_, title) in shown) title], [bring, pick]);
      // Rescheduling in another language replaces no notification.
      expect(
        [for (final (key, _) in shown) key],
        [for (final (key, _) in german) key],
      );
    }
  });

  test('a reminder far beyond any date a device plans with is left out; '
      'the others still come (#345)', () {
    final events = [
      // As a child's app, CalDAV or a subscribed calendar could send it.
      CalendarEvent.fromRecord(
        SyncRecord(
          collection: Collections.events,
          id: 'far',
          data: {
            'title': 'Zahnarzt',
            'start': DateTime(2026, 10, 3, 9).toUtc().toIso8601String(),
            'end': DateTime(2026, 10, 3, 10).toUtc().toIso8601String(),
            'reminders': [150000000000, 60],
            'reminderMinutes': 150000000000,
          },
          updatedAt: 1,
        ),
      ),
      CalendarEvent(
        id: 'near',
        title: 'Elternabend',
        start: DateTime(2026, 10, 4, 19),
        end: DateTime(2026, 10, 4, 20),
        reminderMinutes: 30,
      ),
    ];
    final due = upcomingReminders(
      events: events,
      tasks: const [],
      memberId: 'mama',
      from: from,
      to: to,
    );
    expect(due.map((r) => r.key), [
      'event:far@${DateTime(2026, 10, 3, 9).toIso8601String()}~60',
      'event:near@${DateTime(2026, 10, 4, 19).toIso8601String()}~30',
    ]);
  });
}
