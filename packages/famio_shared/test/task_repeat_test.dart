import 'package:famio_shared/famio_shared.dart';
import 'package:test/test.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

void main() {
  final today = DateTime(2026, 10, 4);

  test('a one-off task is simply done', () {
    final t = const Task(
      id: 't',
      title: 'Pass verlängern',
    ).completed(today: today);
    expect(t.done, isTrue);
    expect(t.completedAt, today);
  });

  test('every other week, with the reminder moving along', () {
    final t = Task(
      id: 't',
      title: 'Gelbe Tonne',
      due: DateTime(2026, 10, 6),
      remindAt: DateTime(2026, 10, 5, 19),
      repeat: TaskRepeat.weekly,
      repeatEvery: 2,
    ).completed(today: today);
    expect(t.done, isFalse);
    expect(t.due, DateTime(2026, 10, 20));
    expect(t.remindAt, DateTime(2026, 10, 19, 19));
  });

  test('ticked off late: the next date from today on', () {
    final t = Task(
      id: 't',
      title: 'Blumen gießen',
      due: DateTime(2026, 9, 20),
      repeat: TaskRepeat.weekly,
    ).completed(today: today);
    expect(t.due, DateTime(2026, 10, 4));
  });

  test('month ends stay month ends, years keep the day', () {
    expect(
      TaskRepeat.monthly.after(DateTime(2026, 1, 31), 1),
      DateTime(2026, 2, 28),
    );
    expect(
      TaskRepeat.monthly.after(DateTime(2026, 11, 15), 3),
      DateTime(2027, 2, 15),
    );
    expect(
      TaskRepeat.yearly.after(DateTime(2028, 2, 29), 1),
      DateTime(2029, 2, 28),
    );
    expect(
      TaskRepeat.daily.after(DateTime(2026, 10, 25), 1),
      DateTime(2026, 10, 26),
    );
  });

  group('due on the last days of a month (#358)', () {
    Task rent(DateTime due, TaskRepeat repeat, {int every = 1}) => Task(
      id: 't',
      title: 'Miete',
      due: due,
      repeat: repeat,
      repeatEvery: every,
    );
    // As it is stored and read again in between.
    Task stored(Task t) => Task.fromRecord(
      SyncRecord(
        collection: Collections.tasks,
        id: t.id,
        data: t.toData(),
        updatedAt: 0,
      ),
    );
    List<DateTime> ticked(Task t, int times) {
      final due = <DateTime>[];
      for (var i = 0; i < times; i++) {
        t = stored(t.completed(today: t.due));
        due.add(t.due!);
      }
      return due;
    }

    test('a shorter month in between does not move it', () {
      expect(ticked(rent(DateTime(2027, 1, 31), TaskRepeat.monthly), 4), [
        DateTime(2027, 2, 28),
        DateTime(2027, 3, 31),
        DateTime(2027, 4, 30),
        DateTime(2027, 5, 31),
      ]);
      expect(ticked(rent(DateTime(2027, 1, 30), TaskRepeat.monthly), 2), [
        DateTime(2027, 2, 28),
        DateTime(2027, 3, 30),
      ]);
      expect(
        ticked(rent(DateTime(2028, 2, 29), TaskRepeat.yearly, every: 2), 2),
        [DateTime(2030, 2, 28), DateTime(2032, 2, 29)],
      );
      // Ticked off months late.
      expect(
        rent(
          DateTime(2027, 1, 31),
          TaskRepeat.monthly,
        ).completed(today: DateTime(2027, 5, 10)).due,
        DateTime(2027, 5, 31),
      );
    });

    test('another due date is meant as it is', () {
      final february = stored(
        rent(
          DateTime(2027, 1, 31),
          TaskRepeat.monthly,
        ).completed(today: DateTime(2027, 1, 31)),
      );
      expect(february.monthDay, 31);
      final moved = february.copyWith(due: DateTime(2027, 4, 30));
      expect(moved.monthDay, isNull);
      expect(ticked(moved, 1), [DateTime(2027, 5, 30)]);
      // The same day again, as an editor or a calendar app sends it.
      expect(february.copyWith(due: DateTime(2027, 2, 28)).monthDay, 31);
      // Moved by an app that does not know it.
      expect(
        stored(
          Task.fromRecord(
            SyncRecord(
              collection: Collections.tasks,
              id: 't',
              data: {
                ...february.toData(),
                'due': DateTime(2027, 3, 15).toIso8601String(),
              },
              updatedAt: 0,
            ),
          ),
        ).monthDay,
        isNull,
      );
    });
  });

  test('without a due date it starts from today', () {
    final t = const Task(
      id: 't',
      title: 'Zähne',
      repeat: TaskRepeat.daily,
    ).completed(today: today);
    expect(t.due, DateTime(2026, 10, 5));
  });

  test('the repetition survives a round trip', () {
    final t = Task(
      id: 't',
      title: 'Miete',
      due: DateTime(2026, 11, 1),
      repeat: TaskRepeat.monthly,
      repeatEvery: 1,
    );
    final back = Task.fromRecord(
      SyncRecord(
        collection: Collections.tasks,
        id: 't',
        data: t.toData(),
        updatedAt: 0,
      ),
    );
    expect(back.repeat, TaskRepeat.monthly);
    expect(back.repeatEvery, 1);
    expect(TaskRepeat.weekly.label(2), 'alle 2 Wochen');
    expect(const Task(id: 'x', title: 'x').toData()['repeat'], isNull);
  });

  test('checklists survive the round trip and restart when repeating', () {
    const items = [
      TaskStep(id: 'a', text: 'Badesachen', done: true),
      TaskStep(id: 'b', text: 'Sonnencreme'),
    ];
    final task = Task(
      id: 't',
      title: 'Freibad',
      checklist: items,
      repeat: TaskRepeat.weekly,
      due: DateTime(2026, 10, 6),
    );
    expect(task.checklistProgress, '1/2');
    final back = Task.fromRecord(
      SyncRecord(
        collection: 'tasks',
        id: 't',
        data: task.toData(),
        updatedAt: 1,
      ),
    );
    expect(
      [for (final i in back.checklist) (i.text, i.done)],
      [('Badesachen', true), ('Sonnencreme', false)],
    );
    final next = task.completed(today: DateTime(2026, 10, 6));
    expect(next.checklistProgress, '0/2');
    expect(
      const Task(id: 'x', title: 'y').toData().containsKey('checklist'),
      isFalse,
    );
  });

  test('photos survive the round trip and edits', () {
    const photo = FileRef(
      id: 'f1',
      name: 'regal.jpg',
      mime: 'image/jpeg',
      size: 1200,
    );
    const task = Task(id: 't', title: 'Regal aufbauen', photos: [photo]);
    final back = Task.fromRecord(
      SyncRecord(
        collection: 'tasks',
        id: 't',
        data: task.toData(),
        updatedAt: 1,
      ),
    );
    expect(back.photos.single.id, 'f1');
    expect(back.photos.single.isImage, isTrue);
    expect(back.copyWith(title: 'Regal').photos, hasLength(1));
    expect(back.completed().photos, hasLength(1));
    expect(
      back.copyWith(photos: const []).toData().containsKey('photos'),
      isFalse,
    );
  });

  // The family's zone may not be the server's (often UTC): the reminder
  // keeps its time of day there, also across a change of the clocks (#581).
  for (final (zone, before, after) in [
    // Saturday before the clocks change, the Saturday after.
    ('Europe/Berlin', DateTime(2027, 3, 27), DateTime(2027, 4, 3)),
    ('America/New_York', DateTime(2027, 3, 13), DateTime(2027, 3, 20)),
    ('Europe/Berlin', DateTime(2026, 10, 24), DateTime(2026, 10, 31)),
  ]) {
    test('the reminder stays at 18:00 in $zone (${dayKey(before)})', () {
      tzdata.initializeTimeZones();
      final location = tz.getLocation(zone);
      final remind = tz.TZDateTime(
        location,
        before.year,
        before.month,
        before.day,
        18,
      );
      final next = Task(
        id: 't',
        title: 'Müll rausbringen',
        due: before,
        remindAt: remind,
        repeat: TaskRepeat.weekly,
      ).completed(today: before, location: location);
      expect(next.due, after);
      final local = tz.TZDateTime.from(next.remindAt!, location);
      expect(
        (local.year, local.month, local.day, local.hour, local.minute),
        (after.year, after.month, after.day, 18, 0),
      );
    });
  }

  group('the next date is worked out, not counted up (#716)', () {
    /// As it was until 2.0.80: one period after the other.
    DateTime counted(
      TaskRepeat r,
      DateTime from,
      int every,
      DateTime today, {
      int? day,
    }) {
      final meant = day ?? from.day;
      var next = r.after(from, every, day: meant);
      while (next.isBefore(today)) {
        next = r.after(next, every, day: meant);
      }
      return next;
    }

    test('and is the same one', () {
      var compared = 0;
      // Over two leap years, both changes of the clocks and a year before
      // and after the day it is ticked off.
      for (final r in TaskRepeat.values) {
        for (final every in const [1, 2, 3, 5, 7, 12, 13, 99]) {
          for (var i = 0; i < 1900; i += 7) {
            final due = DateTime(2023, 12, 25 + i);
            for (final today in [
              DateTime(2024, 2, 29),
              DateTime(2026, 3, 29),
              DateTime(2026, 10, 25),
              DateTime(2027, 1, 31),
              DateTime(due.year, due.month, due.day + every),
              DateTime(due.year, due.month, due.day + 400),
            ]) {
              final last = DateTime(due.year, due.month + 1, 0).day;
              for (final day in [
                null,
                // Meant for a later day than its month has.
                if (due.day == last)
                  for (var d = last + 1; d <= 31; d++) d,
              ]) {
                compared++;
                expect(
                  r.next(due, every, notBefore: today, day: day),
                  counted(r, due, every, today, day: day),
                  reason: '$r every $every from $due on $today, meant $day',
                );
              }
            }
          }
        }
      }
      expect(compared, greaterThan(50000));
    });

    test('also from every day of four years, monthly and yearly', () {
      for (final r in const [TaskRepeat.monthly, TaskRepeat.yearly]) {
        for (var i = 0; i < 1461; i++) {
          final due = DateTime(2024, 1, 1 + i);
          for (final today in [DateTime(2028, 2, 29), DateTime(2028, 3, 1)]) {
            expect(
              r.next(due, 1, notBefore: today),
              counted(r, due, 1, today),
              reason: '$r from $due on $today',
            );
          }
        }
      }
    });

    test('a date from long ago takes no longer', () {
      final watch = Stopwatch()..start();
      for (final repeat in TaskRepeat.values) {
        for (final due in [DateTime(1), DateTime(-200000, 5, 31)]) {
          final next = Task(
            id: 't',
            title: 'Müll',
            due: due,
            repeat: repeat,
          ).completed(today: today).due!;
          expect(next.isBefore(today), isFalse);
          expect(
            next.isAfter(DateTime(today.year + 1, today.month, today.day)),
            isFalse,
          );
        }
      }
      expect(watch.elapsed, lessThan(const Duration(seconds: 1)));
    });
  });

  group('how often a repeating task was ticked off (#735)', () {
    final bins = Task(
      id: 't',
      title: 'Müll',
      due: DateTime(2026, 12, 28),
      repeat: TaskRepeat.weekly,
    );

    test('by the year of the tick, this one and the last', () {
      var t = bins.completed(today: DateTime(2026, 12, 28));
      t = t.completed(today: DateTime(2027, 1, 4));
      t = t.completed(today: DateTime(2027, 1, 11));
      expect(t.doneCounts, {2026: 1, 2027: 2});
      // Taking it back is the task as it was.
      expect(t.completed(today: DateTime(2028, 1, 3)).doneCounts, {
        2027: 2,
        2028: 1,
      });
      // A one-off task says itself when it was done.
      final once = bins.copyWith(repeat: null).completed(today: DateTime(2027));
      expect(once.doneCounts, isEmpty);
      expect(once.toData().containsKey(Task.doneCountsKey), isFalse);
    });

    test('kept with the task, and there also while nothing is counted', () {
      expect(bins.toData()[Task.doneCountsKey], isEmpty);
      final ticked = bins.completed(today: DateTime(2027, 1, 4));
      SyncRecord stored(Map<String, Object?> data) => SyncRecord(
        collection: Collections.tasks,
        id: 't',
        data: data,
        updatedAt: 1,
      );
      expect(ticked.toData()[Task.doneCountsKey], {'2027': 1});
      final read = Task.fromRecord(stored(ticked.toData()));
      expect(read.doneCounts, {2027: 1});
      expect(read.copyWith(title: 'Altpapier').doneCounts, {2027: 1});
      // No longer repeating: what was done stays counted.
      expect(read.copyWith(repeat: null).toData()[Task.doneCountsKey], {
        '2027': 1,
      });
      for (final junk in [
        null,
        'viele',
        [1],
        {'2027': 'x', 'bald': 3, '2026': -1, '-5': 2, '2025': double.infinity},
      ]) {
        expect(Task.doneCountsIn({Task.doneCountsKey: junk}), isEmpty);
      }
    });

    test('an answer to who takes care of it does not depend on it', () {
      SyncRecord stored(Map<int, int> counts) => SyncRecord(
        collection: Collections.tasks,
        id: 't',
        data: Task(
          id: 't',
          title: 'Müll',
          due: DateTime(2027, 1, 4),
          repeat: TaskRepeat.weekly,
          assigneeIds: const ['papa'],
          assignmentConfirmation: const AssignmentSettings(required: true),
          doneCounts: counts,
        ).toData(),
        updatedAt: 1,
      );
      expect(
        assignmentRequests(stored({2027: 7})).single.fingerprint,
        assignmentRequests(stored({})).single.fingerprint,
      );
    });
  });
}
