import 'package:timezone/timezone.dart' as tz;

import '../sync_record.dart';
import '../texts.dart';
import 'chat.dart' show FileRef;
import 'assignment.dart';

/// A family task (Aufgabe), stored in `Collections.tasks`.
class Task {
  const Task({
    required this.id,
    required this.title,
    this.notes = '',
    this.done = false,
    this.due,
    this.assigneeIds = const [],
    this.visibleTo,
    this.completedAt,
    this.createdAt,
    this.remindAt,
    this.repeat,
    this.repeatEvery = 1,
    this.monthDay,
    this.doneCounts = const {},
    this.checklist = const [],
    this.photos = const [],
    this.assignmentConfirmation = const AssignmentSettings(),
  });

  factory Task.fromRecord(SyncRecord r) => Task(
    id: r.id,
    title: r.data['title'] as String? ?? '',
    assignmentConfirmation: AssignmentSettings.fromData(r.data),
    notes: r.data['notes'] as String? ?? '',
    done: r.data['done'] as bool? ?? false,
    due: _date(r.data['due']),
    assigneeIds: assigneesIn(r.data),
    visibleTo: r.visibleTo,
    completedAt: _date(r.data['completedAt']),
    createdAt: _date(r.data['createdAt']),
    remindAt: _date(r.data['remindAt'])?.toLocal(),
    repeat: TaskRepeat.parse(r.data['repeat']),
    repeatEvery: (r.data['repeatEvery'] as num?)?.toInt().clamp(1, 99) ?? 1,
    monthDay: monthDayIn(r.data),
    doneCounts: doneCountsIn(r.data),
    checklist: [
      for (final i in r.data['checklist'] as List? ?? const [])
        if (i is Map) TaskStep.fromJson(i.cast()),
    ],
    photos: [
      for (final p in r.data['photos'] as List? ?? const [])
        ?FileRef.fromJson(p),
    ],
  );

  final String id;
  final String title;
  final AssignmentSettings assignmentConfirmation;
  final String notes;
  final bool done;
  final DateTime? due;

  /// Who takes care of it; empty: everyone.
  final List<String> assigneeIds;

  /// Who may see it (see [SyncRecord.visibleTo]); null: the whole family
  /// apart from guests, who only see tasks assigned or shown to them.
  final List<String>? visibleTo;

  final DateTime? completedAt;
  final DateTime? createdAt;

  /// When to notify the assignee (everyone if unassigned).
  final DateTime? remindAt;

  /// How often it comes back; null: once.
  final TaskRepeat? repeat;

  /// Every how many [repeat] periods (2: every other week).
  final int repeatEvery;

  /// The day of the month a monthly or yearly task is meant for while [due]
  /// is an earlier one: due on 28 February, but on the 31st again in March
  /// (#358). Null otherwise.
  final int? monthDay;

  /// [monthDay] of the task stored as [data]. Only on the last day of a
  /// month shorter than that: an app that does not know it may have moved
  /// the task since.
  static int? monthDayIn(Map<String, Object?> data) {
    final day = (data['monthDay'] as num?)?.toInt();
    final due = _date(data['due']);
    final repeat = TaskRepeat.parse(data['repeat']);
    if (day == null ||
        day > 31 ||
        due == null ||
        (repeat != TaskRepeat.monthly && repeat != TaskRepeat.yearly)) {
      return null;
    }
    final last = DateTime(due.year, due.month + 1, 0).day;
    return due.day == last && day > last ? day : null;
  }

  /// How often a repeating task was ticked off, by year: that only moves it
  /// on, and the year in review counts it here (#735). The years up to the
  /// last one before the newest; empty for one-off tasks.
  ///
  /// Apps before 2.0.81 do not know it: the server keeps it then, and counts
  /// their ticks.
  final Map<int, int> doneCounts;

  /// Key of [doneCounts] in a task's data. Written for every repeating task,
  /// also when empty: left out, it was an app that does not know it.
  static const doneCountsKey = 'doneCounts';

  /// [doneCounts] of the task stored as [data].
  static Map<int, int> doneCountsIn(Map<String, Object?> data) {
    final stored = data[doneCountsKey];
    if (stored is! Map) return const {};
    return {
      for (final MapEntry(:key, :value) in stored.entries)
        if (int.tryParse('$key') case final year? when year > 0 && year < 10000)
          if (value is num && value.isFinite && value >= 1)
            year: value.clamp(1, 99999).toInt(),
    };
  }

  /// [counts] as stored.
  static Map<String, Object?> doneCountsToJson(Map<int, int> counts) => {
    for (final year in counts.keys.toList()..sort()) '$year': counts[year],
  };

  /// [counts] after a task was ticked off in [year], or after that was taken
  /// back ([by] -1).
  static Map<int, int> countDone(
    Map<int, int> counts,
    int year, {
    int by = 1,
  }) => recentCounts({...counts, year: (counts[year] ?? 0) + by});

  /// Of [counts] the newest year and the one before.
  static Map<int, int> recentCounts(Map<int, int> counts) {
    final newest = counts.keys.fold(0, (a, b) => a > b ? a : b);
    return {
      for (final MapEntry(key: year, value: n) in counts.entries)
        if (year >= newest - 1 && n > 0) year: n,
    };
  }

  /// Steps to tick off (a packing list …); the task itself is ticked off
  /// separately.
  final List<TaskStep> checklist;

  /// Photos and other files for the task (what to buy, how it should look,
  /// the form to fill in). Stored as `photos`, the name from 2.0.1, when
  /// only images were possible: apps before 2.0.4 keep the other files when
  /// they save the task.
  final List<FileRef> photos;

  /// Key of a task's data: the member who created it. The server sets it
  /// when the task is created and keeps it on every change (whatever an app
  /// sends); older tasks have none. Guests change and delete only tasks
  /// they created themselves (#365).
  static const createdByKey = 'createdBy';

  /// Whether [memberId] created the task stored as [data] (see
  /// [createdByKey]); never for tasks from before the key.
  static bool createdBy(Map<String, Object?> data, String memberId) =>
      data[createdByKey] == memberId;

  /// The first of [assigneeIds], all that apps before 2.0.3 know.
  String? get assigneeId => assigneeIds.firstOrNull;

  bool isAssignedTo(String memberId) => assigneeIds.contains(memberId);

  /// Who takes care of the task stored as [data]: `assigneeIds`, or the
  /// single `assigneeId` of apps before 2.0.3. When such an app changed
  /// the person, its `assigneeId` no longer leads the list and wins.
  static List<String> assigneesIn(Map<String, Object?> data) {
    final first = data['assigneeId'];
    final ids = [
      for (final id in data['assigneeIds'] as List? ?? const [])
        if (id is String) id,
    ];
    if (ids.isNotEmpty && ids.first == first) return ids;
    return [if (first is String) first];
  }

  /// "2/5" for the list.
  String? get checklistProgress => checklist.isEmpty
      ? null
      : '${checklist.where((i) => i.done).length}/${checklist.length}';

  /// Nullable fields are cleared by passing `null` explicitly.
  Task copyWith({
    String? title,
    String? notes,
    bool? done,
    Object? due = _keep,
    List<String>? assigneeIds,
    Object? visibleTo = _keep,
    Object? completedAt = _keep,
    Object? remindAt = _keep,
    Object? repeat = _keep,
    int? repeatEvery,
    Object? monthDay = _keep,
    Map<int, int>? doneCounts,
    List<TaskStep>? checklist,
    List<FileRef>? photos,
    AssignmentSettings? assignmentConfirmation,
  }) => Task(
    id: id,
    title: title ?? this.title,
    notes: notes ?? this.notes,
    done: done ?? this.done,
    due: due == _keep ? this.due : due as DateTime?,
    assigneeIds: assigneeIds ?? this.assigneeIds,
    visibleTo: visibleTo == _keep ? this.visibleTo : visibleTo as List<String>?,
    completedAt: completedAt == _keep
        ? this.completedAt
        : completedAt as DateTime?,
    createdAt: createdAt,
    remindAt: remindAt == _keep ? this.remindAt : remindAt as DateTime?,
    repeat: repeat == _keep ? this.repeat : repeat as TaskRepeat?,
    repeatEvery: repeatEvery ?? this.repeatEvery,
    // Belongs to the due date: another one is meant as it is.
    monthDay: monthDay != _keep
        ? monthDay as int?
        : due == _keep || _onSameDay(due as DateTime?, this.due)
        ? this.monthDay
        : null,
    doneCounts: doneCounts ?? this.doneCounts,
    checklist: checklist ?? this.checklist,
    photos: photos ?? this.photos,
    assignmentConfirmation:
        assignmentConfirmation ?? this.assignmentConfirmation,
  );

  /// Ticked off: a repeating task comes back open with its next due date
  /// (and reminder), the next one from [today] on; others are done.
  /// The reminder keeps its time of day in [location] (the family's zone;
  /// the device's without), also across a change of the clocks (#581).
  Task completed({DateTime? today, tz.Location? location}) {
    final now = today ?? DateTime.now();
    final r = repeat;
    if (r == null) return copyWith(done: true, completedAt: now);
    final day = DateTime(now.year, now.month, now.day);
    final from = due ?? day;
    final meant = monthDay ?? from.day;
    final next = r.next(from, repeatEvery, notBefore: day, day: meant);
    final days = DateTime.utc(
      next.year,
      next.month,
      next.day,
    ).difference(DateTime.utc(from.year, from.month, from.day)).inDays;
    DateTime? later(DateTime? at) {
      if (at == null) return null;
      final zone = location;
      if (zone == null) {
        final w = at.toLocal();
        return DateTime(
          w.year,
          w.month,
          w.day + days,
          w.hour,
          w.minute,
          w.second,
          w.millisecond,
        );
      }
      final w = tz.TZDateTime.from(at, zone);
      return tz.TZDateTime(
        zone,
        w.year,
        w.month,
        w.day + days,
        w.hour,
        w.minute,
        w.second,
        w.millisecond,
      );
    }

    return copyWith(
      due: next,
      monthDay: switch (r) {
        TaskRepeat.monthly || TaskRepeat.yearly when next.day < meant => meant,
        _ => null,
      },
      doneCounts: countDone(doneCounts, now.year),
      remindAt: later(remindAt),
      done: false,
      completedAt: null,
      // Next time the list starts over.
      checklist: [for (final i in checklist) i.copyWith(done: false)],
    );
  }

  Map<String, Object?> toData() => {
    'assignmentConfirmation': assignmentConfirmation.toJson(),
    'title': title,
    'notes': notes,
    'done': done,
    'due': due?.toIso8601String(),
    'assigneeId': assigneeId,
    if (assigneeIds.length > 1) 'assigneeIds': assigneeIds,
    // Always written, also as null: the server keeps the audience only
    // when older apps, which do not know it, leave it out.
    SyncRecord.visibilityKey: visibleTo,
    'completedAt': completedAt?.toIso8601String(),
    'createdAt': createdAt?.toIso8601String(),
    'remindAt': remindAt?.toUtc().toIso8601String(),
    'repeat': repeat?.name,
    'repeatEvery': repeat == null ? null : repeatEvery,
    'monthDay': ?monthDay,
    if (repeat != null || doneCounts.isNotEmpty)
      doneCountsKey: doneCountsToJson(doneCounts),
    if (checklist.isNotEmpty)
      'checklist': [for (final i in checklist) i.toJson()],
    if (photos.isNotEmpty) 'photos': [for (final p in photos) p.toJson()],
  };
}

/// One step of a task's checklist.
class TaskStep {
  const TaskStep({required this.id, required this.text, this.done = false});

  factory TaskStep.fromJson(Map<String, Object?> json) => TaskStep(
    id: json['id'] as String? ?? '',
    text: json['text'] as String? ?? '',
    done: json['done'] as bool? ?? false,
  );

  final String id;
  final String text;
  final bool done;

  TaskStep copyWith({String? text, bool? done}) =>
      TaskStep(id: id, text: text ?? this.text, done: done ?? this.done);

  Map<String, Object?> toJson() => {'id': id, 'text': text, 'done': done};
}

/// How often a task comes back.
enum TaskRepeat {
  daily,
  weekly,
  monthly,
  yearly;

  static TaskRepeat? parse(Object? v) =>
      values.where((r) => r.name == v).firstOrNull;

  /// [every] periods after [from]; month ends stay month ends (31.1. →
  /// 28.2.). [day]: the day of the month it is meant for, if [from] is an
  /// earlier one (see [Task.monthDay]).
  DateTime after(DateTime from, int every, {int? day}) => switch (this) {
    daily => DateTime(from.year, from.month, from.day + every),
    weekly => DateTime(from.year, from.month, from.day + 7 * every),
    monthly => _addMonths(from, every, day ?? from.day),
    yearly => _addMonths(from, 12 * every, day ?? from.day),
  };

  /// The first [every] periods apart after [from] that is not before
  /// [notBefore] (a day), worked out instead of counted up: a due date from
  /// centuries ago takes no longer than yesterday's (#716). [day]: see
  /// [after].
  DateTime next(
    DateTime from,
    int every, {
    required DateTime notBefore,
    int? day,
  }) {
    final first = after(from, every, day: day);
    if (!first.isBefore(notBefore)) return first;
    DateTime then(int steps) => after(from, (1 + steps) * every, day: day);
    switch (this) {
      case daily || weekly:
        final days = DateTime.utc(
          notBefore.year,
          notBefore.month,
          notBefore.day,
        ).difference(DateTime.utc(first.year, first.month, first.day)).inDays;
        final step = this == daily ? every : 7 * every;
        return then((days + step - 1) ~/ step);
      case monthly || yearly:
        final months =
            12 * (notBefore.year - first.year) + notBefore.month - first.month;
        final step = this == monthly ? every : 12 * every;
        // The one in that month may lie before the day.
        final near = then(months ~/ step);
        return near.isBefore(notBefore) ? then(months ~/ step + 1) : near;
    }
  }

  static DateTime _addMonths(DateTime from, int months, int day) {
    final first = DateTime(from.year, from.month + months);
    final last = DateTime(first.year, first.month + 1, 0).day;
    return DateTime(first.year, first.month, day > last ? last : day);
  }

  /// "täglich", "alle 2 Wochen" …
  String label(int every) {
    String t(String german) =>
        sharedText('Recurrence|$german', german, {'every': every});
    return switch (this) {
      daily => every == 1 ? t('täglich') : t('alle {every} Tage'),
      weekly => every == 1 ? t('wöchentlich') : t('alle {every} Wochen'),
      monthly => every == 1 ? t('monatlich') : t('alle {every} Monate'),
      yearly => every == 1 ? t('jährlich') : t('alle {every} Jahre'),
    };
  }
}

const _keep = Object();

bool _onSameDay(DateTime? a, DateTime? b) => a == null || b == null
    ? a == b
    : a.year == b.year && a.month == b.month && a.day == b.day;

DateTime? _date(Object? v) => v is String ? DateTime.tryParse(v) : null;
