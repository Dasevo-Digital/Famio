import 'package:famio_shared/famio_shared.dart';
import 'package:test/test.dart';

void main() {
  // Monday, 11 January 2027.
  final monday = DateTime(2027, 1, 11);
  final next = DateTime(2027, 1, 18);
  final table = Timetable(childId: 'c1', bring: const {'Sport': 'Sportzeug'})
      .withLesson(1, 0, 'Mathe', '204')
      .withLesson(1, 1, 'Deutsch')
      .withLesson(1, 2, 'Sport')
      .withTeacher('Mathe', 'Frau A');

  List<String> on(Timetable t, DateTime day) => [
    for (final l in t.lessonsOn(day)) l.subject,
  ];

  test('a cancelled lesson counts for its day only', () {
    final t = table.withChange(
      LessonChange(date: Timetable.dateKey(monday), period: 2),
    );
    expect(on(t, monday), ['Mathe', 'Deutsch']);
    expect(t.missingOn(monday), ['Sport']);
    expect(t.endOn(monday), '09:35');
    expect(t.bringOnDay(monday), isEmpty);
    expect(on(t, next), ['Mathe', 'Deutsch', 'Sport']);
    expect(t.endOn(next), '10:40');
    expect(t.bringOnDay(next), ['Sportzeug']);
    expect(on(t.withoutChange(monday, 2), monday), hasLength(3));
  });

  test('another subject takes the place, or comes on top', () {
    final date = Timetable.dateKey(monday);
    final t = table
        .withChange(
          LessonChange(date: date, period: 0, subject: 'Musik', room: 'Aula'),
        )
        .withChange(LessonChange(date: date, period: 4, subject: 'Mathe'));
    expect(on(t, monday), ['Musik', 'Deutsch', 'Sport', 'Mathe']);
    expect(t.lessonsOn(monday).first.room, 'Aula');
    // Mathe only moved to a later lesson.
    expect(t.missingOn(monday), isEmpty);
    expect(t.startOn(monday), '08:00');
    // The last one entered for a lesson counts.
    final again = t.withChange(LessonChange(date: date, period: 0));
    expect(on(again, monday), ['Deutsch', 'Sport', 'Mathe']);
  });

  test('a day without school', () {
    final date = Timetable.dateKey(monday);
    final t = table
        .withChange(LessonChange(date: date, period: 1))
        .withChange(LessonChange(date: date));
    expect(t.isOff(monday), isTrue);
    expect(t.isOff(next), isFalse);
    expect(on(t, monday), isEmpty);
    expect(t.missingOn(monday), isEmpty);
    expect(t.startOn(monday), isNull);
    expect(t.endOn(monday), isNull);
    // As usual again, without the single change from before.
    expect(on(t.withoutChange(monday, null), monday), hasLength(3));
  });

  test('stored and read back, with room for what came before', () {
    final t = table.withChange(
      LessonChange(
        date: Timetable.dateKey(monday),
        period: 0,
        subject: 'Musik',
        note: 'Aufgaben im Heft',
      ),
    );
    SyncRecord record(Map<String, Object?> data) => SyncRecord(
      collection: Collections.timetables,
      id: 'c1',
      data: data,
      updatedAt: 1,
    );
    final back = Timetable.fromRecord(record(t.toData()));
    expect(back.toData(), t.toData());
    expect(back.teachers, {'Mathe': 'Frau A'});
    expect(back.changeOn(monday, 0)!.note, 'Aufgaben im Heft');
    expect(recordDataIsValid(record(t.toData())), isTrue);
    // From an app that does not know changes and teachers.
    final old = Timetable.fromRecord(
      record({...t.toData()}..removeWhere((k, _) => k == 'changes')),
    );
    expect(old.changes, isEmpty);
    expect(
      recordDataIsValid(
        record({
          ...t.toData(),
          'changes': [
            {'date': 5},
          ],
        }),
      ),
      isFalse,
    );
  });

  test('a new school year keeps the times and what to bring', () {
    final t = table
        .copyWith(
          periods: const [Period('07:45', '08:30')],
          school: 'Grundschule, 2b',
        )
        .withChange(LessonChange(date: Timetable.dateKey(monday)))
        .cleared();
    expect(t.lessons, isEmpty);
    expect(t.teachers, isEmpty);
    expect(t.changes, isEmpty);
    expect(t.periods.single.start, '07:45');
    expect(t.bring, {'Sport': 'Sportzeug'});
    expect(t.school, 'Grundschule, 2b');
  });

  test('old changes go', () {
    final t = table
        .withChange(LessonChange(date: Timetable.dateKey(monday)))
        .withChange(LessonChange(date: Timetable.dateKey(next)))
        .withoutChangesBefore(DateTime(2027, 1, 12));
    expect(t.isOff(monday), isFalse);
    expect(t.isOff(next), isTrue);
  });

  test('the bag check keeps everything else', () {
    final t = table
        .withChange(LessonChange(date: Timetable.dateKey(monday)))
        .withBagCheck('19:00');
    expect(t.teachers, isNotEmpty);
    expect(t.changes, hasLength(1));
  });
}
