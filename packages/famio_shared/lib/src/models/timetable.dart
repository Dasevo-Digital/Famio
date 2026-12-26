import '../sync_record.dart';

/// A lesson in a [Timetable].
class Lesson {
  const Lesson({
    required this.weekday,
    required this.period,
    required this.subject,
    this.room = '',
  });

  factory Lesson.fromJson(Map<String, Object?> json) => Lesson(
    weekday: (json['day'] as num).toInt(),
    period: (json['p'] as num).toInt(),
    subject: json['subject'] as String? ?? '',
    room: json['room'] as String? ?? '',
  );

  /// 1 = Monday … 5 = Friday.
  final int weekday;

  /// Index into [Timetable.periods].
  final int period;
  final String subject;
  final String room;

  Map<String, Object?> toJson() => {
    'day': weekday,
    'p': period,
    'subject': subject,
    if (room.isNotEmpty) 'room': room,
  };
}

/// School times: start and end of each lesson ("08:00").
class Period {
  const Period(this.start, this.end);

  final String start;
  final String end;
}

/// What is different on one day: a lesson is cancelled, replaced or added,
/// or there is no school at all.
class LessonChange {
  const LessonChange({
    required this.date,
    this.period,
    this.subject = '',
    this.room = '',
    this.note = '',
  });

  factory LessonChange.fromJson(Map<String, Object?> json) => LessonChange(
    date: json['date'] as String,
    period: (json['p'] as num?)?.toInt(),
    subject: json['subject'] as String? ?? '',
    room: json['room'] as String? ?? '',
    note: json['note'] as String? ?? '',
  );

  /// The day, "2027-01-04".
  final String date;

  /// Index into [Timetable.periods]; null: no school that day.
  final int? period;

  /// What takes place instead; empty: the lesson is cancelled.
  final String subject;
  final String room;

  /// Such as who stands in.
  final String note;

  bool get cancelled => subject.isEmpty;

  Map<String, Object?> toJson() => {
    'date': date,
    if (period != null) 'p': period,
    if (subject.isNotEmpty) 'subject': subject,
    if (room.isNotEmpty) 'room': room,
    if (note.isNotEmpty) 'note': note,
  };
}

/// A child's school timetable, stored in `Collections.timetables` (record
/// id = child id).
class Timetable {
  const Timetable({
    required this.childId,
    this.periods = defaultPeriods,
    this.lessons = const [],
    this.school = '',
    this.bring = const {},
    this.teachers = const {},
    this.changes = const [],
    this.bagCheck,
  });

  /// When the school bag check reminds, unless set otherwise.
  static const defaultBagCheck = '18:30';

  static const defaultPeriods = [
    Period('08:00', '08:45'),
    Period('08:50', '09:35'),
    Period('09:55', '10:40'),
    Period('10:45', '11:30'),
    Period('11:45', '12:30'),
    Period('12:35', '13:20'),
    Period('13:30', '14:15'),
    Period('14:20', '15:05'),
  ];

  factory Timetable.fromRecord(SyncRecord r) => Timetable(
    childId: r.id,
    periods: (r.data['periods'] as List?)?.isNotEmpty == true
        ? [
            for (final p in r.data['periods'] as List)
              Period((p as Map)['start'] as String, p['end'] as String),
          ]
        : defaultPeriods,
    lessons: [
      for (final l in r.data['lessons'] as List? ?? const [])
        Lesson.fromJson((l as Map).cast()),
    ],
    school: r.data['school'] as String? ?? '',
    bring: _texts(r.data['bring']),
    teachers: _texts(r.data['teachers']),
    changes: [
      for (final c in r.data['changes'] as List? ?? const [])
        LessonChange.fromJson((c as Map).cast()),
    ],
    bagCheck: r.data['bagCheck'] as String?,
  );

  static Map<String, String> _texts(Object? value) => {
    for (final e in (value as Map? ?? const {}).entries)
      if ('${e.value}'.trim().isNotEmpty) '${e.key}': '${e.value}',
  };

  final String childId;
  final List<Period> periods;
  final List<Lesson> lessons;
  final String school;

  /// What to bring for a subject ("Sport" → "Sportzeug").
  final Map<String, String> bring;

  /// Who teaches a subject ("Mathe" → "Frau Meier").
  final Map<String, String> teachers;

  /// What is different on single days.
  final List<LessonChange> changes;

  /// The evening before a school day at this time ("18:30") the child's
  /// people are reminded of the subjects and what to bring; null: off.
  final String? bagCheck;

  Lesson? lesson(int weekday, int period) => lessons
      .where((l) => l.weekday == weekday && l.period == period)
      .firstOrNull;

  /// Lessons of [weekday] in order.
  List<Lesson> day(int weekday) =>
      lessons.where((l) => l.weekday == weekday).toList()
        ..sort((a, b) => a.period.compareTo(b.period));

  /// What to bring on [weekday], in the order of its lessons.
  List<String> bringOn(int weekday) =>
      {for (final l in day(weekday)) ?bring[l.subject]}.toList();

  /// End of the last lesson on [weekday] ("12:30"), if any.
  String? endOf(int weekday) => _end(day(weekday));

  String? _end(List<Lesson> lessons) =>
      lessons.isEmpty || lessons.last.period >= periods.length
      ? null
      : periods[lessons.last.period].end;

  /// [day] as [LessonChange.date].
  static String dateKey(DateTime day) =>
      '${day.year.toString().padLeft(4, '0')}-'
      '${day.month.toString().padLeft(2, '0')}-'
      '${day.day.toString().padLeft(2, '0')}';

  /// What is different in lesson [period] on [day], if anything.
  LessonChange? changeOn(DateTime day, int period) {
    final date = dateKey(day);
    return changes
        .where((c) => c.date == date && c.period == period)
        .lastOrNull;
  }

  /// Whether the family marked [day] as free of school.
  bool isOff(DateTime day) {
    final date = dateKey(day);
    return changes.any((c) => c.date == date && c.period == null);
  }

  /// The lessons that take place on [day], in order: the usual ones without
  /// what is cancelled, with what replaces them or comes on top.
  List<Lesson> lessonsOn(DateTime day) {
    if (isOff(day)) return const [];
    final date = dateKey(day);
    final changed = {
      for (final c in changes)
        if (c.date == date && c.period != null) c.period!: c,
    };
    return [
      for (final l in this.day(day.weekday))
        if (!changed.containsKey(l.period)) l,
      for (final c in changed.values)
        if (!c.cancelled)
          Lesson(
            weekday: day.weekday,
            period: c.period!,
            subject: c.subject,
            room: c.room,
          ),
    ]..sort((a, b) => a.period.compareTo(b.period));
  }

  /// The subjects that do not take place on [day] although they usually do,
  /// each once: cancelled, or replaced by another one.
  List<String> missingOn(DateTime day) {
    if (isOff(day)) return const [];
    final there = {for (final l in lessonsOn(day)) l.subject};
    return {
      for (final l in this.day(day.weekday))
        if (!there.contains(l.subject)) l.subject,
    }.toList();
  }

  /// Start of the first lesson on [day] ("08:00"), if any.
  String? startOn(DateTime day) {
    final d = lessonsOn(day);
    return d.isEmpty || d.first.period >= periods.length
        ? null
        : periods[d.first.period].start;
  }

  /// End of the last lesson on [day] ("12:30"), if any.
  String? endOn(DateTime day) => _end(lessonsOn(day));

  /// What to bring on [day], in the order of its lessons.
  List<String> bringOnDay(DateTime day) =>
      {for (final l in lessonsOn(day)) ?bring[l.subject]}.toList();

  Timetable copyWith({
    List<Period>? periods,
    List<Lesson>? lessons,
    String? school,
    Map<String, String>? bring,
    Map<String, String>? teachers,
    List<LessonChange>? changes,
  }) => Timetable(
    childId: childId,
    periods: periods ?? this.periods,
    lessons: lessons ?? this.lessons,
    school: school ?? this.school,
    bring: bring ?? this.bring,
    teachers: teachers ?? this.teachers,
    changes: changes ?? this.changes,
    bagCheck: bagCheck,
  );

  /// Puts [change] in place of what is noted for the same lesson; a day
  /// without school takes the changes of its lessons along.
  Timetable withChange(LessonChange change) => copyWith(
    changes: [
      for (final c in changes)
        if (c.date != change.date ||
            (change.period != null && c.period != change.period))
          c,
      change,
    ],
  );

  /// [day] is as usual again: in lesson [period], or (null) no longer free.
  Timetable withoutChange(DateTime day, int? period) {
    final date = dateKey(day);
    return copyWith(
      changes: [
        for (final c in changes)
          if (c.date != date || c.period != period) c,
      ],
    );
  }

  /// Without the changes of days before [day]: they are of no use any more.
  Timetable withoutChangesBefore(DateTime day) {
    final date = dateKey(day);
    return copyWith(
      changes: [
        for (final c in changes)
          if (c.date.compareTo(date) >= 0) c,
      ],
    );
  }

  /// For a new school year: the lessons, their teachers and changes are
  /// gone, the school's times and what to bring for a subject stay.
  Timetable cleared() =>
      copyWith(lessons: const [], teachers: const {}, changes: const []);

  /// Switches the school bag check on at [time] or off (null).
  Timetable withBagCheck(String? time) => Timetable(
    childId: childId,
    periods: periods,
    lessons: lessons,
    school: school,
    bring: bring,
    teachers: teachers,
    changes: changes,
    bagCheck: time,
  );

  /// Sets or clears (empty) what to bring for [subject].
  Timetable withBring(String subject, String what) => copyWith(
    bring: {
      for (final e in bring.entries)
        if (e.key != subject) e.key: e.value,
      if (what.trim().isNotEmpty) subject: what.trim(),
    },
  );

  /// Sets or clears (empty) who teaches [subject].
  Timetable withTeacher(String subject, String name) => copyWith(
    teachers: {
      for (final e in teachers.entries)
        if (e.key != subject) e.key: e.value,
      if (name.trim().isNotEmpty) subject: name.trim(),
    },
  );

  /// Sets or clears (empty subject) one lesson.
  Timetable withLesson(
    int weekday,
    int period,
    String subject, [
    String room = '',
  ]) => copyWith(
    lessons: [
      for (final l in lessons)
        if (l.weekday != weekday || l.period != period) l,
      if (subject.trim().isNotEmpty)
        Lesson(
          weekday: weekday,
          period: period,
          subject: subject.trim(),
          room: room.trim(),
        ),
    ],
  );

  Map<String, Object?> toData() => {
    'periods': [
      for (final p in periods) {'start': p.start, 'end': p.end},
    ],
    'lessons': [for (final l in lessons) l.toJson()],
    'school': school,
    'bring': bring,
    'teachers': teachers,
    'changes': [for (final c in changes) c.toJson()],
    'bagCheck': bagCheck,
  };
}
