import '../sync_record.dart';
import '../calendar_clock.dart';
import 'assignment.dart';
import 'chat.dart' show FileRef;
import 'chores.dart' show daysBetween;

enum RecurrenceFrequency { daily, weekly, monthly, yearly }

/// Repetition rule of a series. Occurrences are computed in local time, so a
/// weekly 19:00 appointment stays at 19:00 across daylight saving changes.
class Recurrence {
  const Recurrence(
    this.frequency, {
    this.interval = 1,
    this.until,
    this.weekdays = const [],
    this.lastDayIfMissing = false,
  });

  static Recurrence? fromJson(Object? json) {
    if (json is! Map) return null;
    final frequency = RecurrenceFrequency.values
        .where((f) => f.name == json['frequency'])
        .firstOrNull;
    if (frequency == null) return null;
    return Recurrence(
      frequency,
      interval: (json['interval'] as int? ?? 1).clamp(1, 999),
      until: _parseDate(json['until']),
      weekdays: frequency == RecurrenceFrequency.weekly
          ? normalizeWeekdays([
              for (final d in json['weekdays'] as List? ?? const [])
                if (d is int) d,
            ])
          : const [],
    );
  }

  /// Sorted, distinct weekdays (1 = Monday … 7 = Sunday).
  static List<int> normalizeWeekdays(Iterable<int> days) => ({
    for (final d in days)
      if (d >= 1 && d <= 7) d,
  }.toList()..sort());

  final RecurrenceFrequency frequency;
  final int interval;

  /// Last day (inclusive) on which an occurrence may start.
  final DateTime? until;

  /// Weekly series only: the days of the week (1 = Monday … 7 = Sunday) on
  /// which it repeats, e.g. Tuesday and Thursday. Empty means the weekday of
  /// the first occurrence.
  final List<int> weekdays;

  /// Monthly and yearly series: in a month without the start's day (the 31st,
  /// 29 February) the series falls on that month's last day instead of
  /// skipping it, as a birthday on 29 February does on the 28th. Only for
  /// series Famio builds itself and does not store (see `birthdayEvents`):
  /// iCalendar skips such dates, and the flag is not written to JSON.
  final bool lastDayIfMissing;

  Map<String, Object?> toJson() => {
    'frequency': frequency.name,
    'interval': interval,
    'until': until == null ? null : _formatDate(until!),
    if (weekdays.isNotEmpty) 'weekdays': weekdays,
  };

  @override
  bool operator ==(Object other) =>
      other is Recurrence &&
      other.frequency == frequency &&
      other.interval == interval &&
      other.until == until &&
      other.lastDayIfMissing == lastDayIfMissing &&
      _sameList(other.weekdays, weekdays);

  @override
  int get hashCode => Object.hash(
    frequency,
    interval,
    until,
    lastDayIfMissing,
    Object.hashAll(weekdays),
  );
}

bool _sameList(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// One concrete appearance of an event (a series expands into many).
class Occurrence {
  const Occurrence(this.event, this.start, this.end);

  final CalendarEvent event;
  final DateTime start;
  final DateTime end;

  /// Stable key of this occurrence, e.g. for notification ids.
  String get key => '${event.id}@${start.toIso8601String()}';
}

/// A calendar entry, stored in `Collections.events`.
///
/// Timed events are stored as UTC instants, all-day events as plain dates
/// (`yyyy-MM-dd`, [end] exclusive), so they show on the same day everywhere.
class CalendarEvent {
  CalendarEvent({
    required this.id,
    required this.title,
    required this.start,
    required this.end,
    this.allDay = false,
    this.location = '',
    this.notes = '',
    this.memberIds = const [],
    this.recurrence,
    this.exceptions = const {},
    int? reminderMinutes,
    List<int>? reminders,
    this.sourceId,
    this.confidential = false,
    this.icalUid,
    this.bringerId,
    this.pickerId,
    this.countdown = false,
    this.assignmentConfirmation = const AssignmentSettings(),
    this.files = const [],
  }) : reminders = normalizeReminders(reminders ?? [?reminderMinutes]);

  factory CalendarEvent.fromRecord(SyncRecord r) {
    final allDay = r.data['allDay'] as bool? ?? false;
    final start = _parseInstant(r.data['start']) ?? DateTime(2000);
    var end = _parseInstant(r.data['end']) ?? start;
    if (end.isBefore(start)) end = start;
    return CalendarEvent(
      id: r.id,
      title: r.data['title'] as String? ?? '',
      assignmentConfirmation: AssignmentSettings.fromData(r.data),
      start: start,
      end: end,
      allDay: allDay,
      location: r.data['location'] as String? ?? '',
      notes: r.data['notes'] as String? ?? '',
      memberIds: [
        for (final m in r.data['memberIds'] as List? ?? const []) m as String,
      ],
      recurrence: Recurrence.fromJson(r.data['recurrence']),
      exceptions: {
        for (final d in r.data['exceptions'] as List? ?? const [])
          ?_parseDate(d),
      },
      reminders: remindersIn(r.data),
      sourceId: r.data['sourceId'] as String?,
      confidential: r.data['confidential'] as bool? ?? false,
      icalUid: r.data['icalUid'] as String?,
      bringerId: r.data['bringerId'] as String?,
      pickerId: r.data['pickerId'] as String?,
      countdown: r.data['countdown'] as bool? ?? false,
      files: [
        for (final f in r.data['files'] as List? ?? const [])
          ?FileRef.fromJson(f),
      ],
    );
  }

  /// Attachments, e.g. the photo of the letter it was read from. Other
  /// calendar apps do not see them; an edit there keeps them.
  final List<FileRef> files;

  /// Counted down to on the start page and the wall display ("noch 12
  /// Tage"), e.g. holidays, a birthday party or the first day at school.
  final bool countdown;

  /// Who takes the children there and who picks them up (member ids);
  /// they get their own reminders.
  final String? bringerId;
  final String? pickerId;
  final AssignmentSettings assignmentConfirmation;

  /// Reminder for the one who brings: this long before the start.
  static const bringLead = Duration(minutes: 30);

  /// Reminder for the one who picks up: this long before the end.
  static const pickLead = Duration(minutes: 15);

  /// Key of an appointment's data: the member who entered it. The server
  /// sets it when the appointment is created and keeps it on every change
  /// (whatever an app sends); older appointments have none. Children mark
  /// only appointments they entered themselves as confidential (#416).
  static const createdByKey = 'createdBy';

  /// Key of an appointment's data: the member who made it confidential.
  /// Kept by the server like [createdByKey]; appointments made confidential
  /// before it have none.
  static const confidentialByKey = 'confidentialBy';

  /// Whether the child [userId] decides about the appointment [data] like
  /// its owner (who takes part, single dates): it entered it, and if it is
  /// confidential, the child made it so. An adult who made it confidential
  /// keeps that say, also in an appointment the child entered (#416). From
  /// before [confidentialByKey], only while nobody else takes part.
  static bool childEntered(Map<String, Object?> data, String userId) {
    if (data[createdByKey] != userId) return false;
    if (data['confidential'] != true) return true;
    final by = data[confidentialByKey];
    return by == null ? _onlyChild(data, userId) : by == userId;
  }

  /// Whether the child [userId] may switch "Privat" for [data]: one it
  /// decides about ([childEntered]) with nobody else taking part.
  static bool childOwns(Map<String, Object?> data, String userId) =>
      childEntered(data, userId) && _onlyChild(data, userId);

  static bool _onlyChild(Map<String, Object?> data, String userId) =>
      [...?(data['memberIds'] as List?)].every((id) => id == userId);

  final String id;
  final String title;

  /// Local time. For all-day events midnight of the first day.
  final DateTime start;

  /// Local time, exclusive. For all-day events midnight after the last day.
  final DateTime end;
  final bool allDay;
  final String location;
  final String notes;

  /// Participants; empty means the whole family.
  final List<String> memberIds;
  final Recurrence? recurrence;

  /// Dates (midnight) of skipped occurrences of a series.
  final Set<DateTime> exceptions;

  /// Remind this many minutes before the start, for each value (#345):
  /// earliest first, without repeats, at most [maxReminders]; empty for no
  /// reminder. Negative values remind after the start, e.g. -480 is 8:00 on
  /// the day of an all-day event. None lies more than [maxReminderMinutes]
  /// before or after the start.
  final List<int> reminders;

  /// The earliest of [reminders]: the single reminder of older apps, which
  /// know only this field (`reminderMinutes`).
  int? get reminderMinutes => reminders.firstOrNull;

  /// Reminders one appointment has at most.
  static const maxReminders = 5;

  /// How far before or after the start a reminder may lie: a year (366
  /// days). Further ones are left out wherever they come from (an app, a
  /// calendar app over CalDAV, a subscribed calendar): they would remind
  /// of nothing useful, and far beyond the dates a device can plan with
  /// they broke the planning of all of its reminders.
  static const maxReminderMinutes = 366 * 24 * 60;

  /// Whether [minutes] is a reminder an appointment may have (see
  /// [maxReminderMinutes]).
  static bool reminderInRange(int minutes) =>
      minutes >= -maxReminderMinutes && minutes <= maxReminderMinutes;

  /// [values] as [reminders] keeps them: each once and within
  /// [maxReminderMinutes]; of more than [maxReminders] the ones closest to
  /// the start; earliest first (the most minutes before the start).
  static List<int> normalizeReminders(Iterable<int> values) {
    final kept = {
      for (final v in values)
        if (reminderInRange(v)) v,
    }.toList();
    // Closest to the start first; of two as close, the one before it.
    kept.sort((a, b) {
      final distance = a.abs().compareTo(b.abs());
      return distance != 0 ? distance : b.compareTo(a);
    });
    return List.unmodifiable(
      kept.take(maxReminders).toList()..sort((a, b) => b.compareTo(a)),
    );
  }

  /// The reminders an appointment's [data] asks for. The list
  /// (`reminders`) counts while its earliest is the single field
  /// (`reminderMinutes`) beside it: an older app knows only that field and
  /// keeps the list it does not know when it changes or removes the
  /// reminder. Then (and without a list) the single field counts. Values
  /// out of range ([maxReminderMinutes]) count as none.
  static List<int> remindersIn(Map<String, Object?> data) {
    final number = data['reminderMinutes'] as num?;
    final raw = number != null && number.isFinite ? number.toInt() : null;
    final single = raw != null && reminderInRange(raw) ? raw : null;
    if (data['reminders'] case final List<Object?> list) {
      final written = [
        for (final v in list)
          if (v is num && v.isFinite) v.toInt(),
      ];
      final values = normalizeReminders(written);
      // The single field names the list's earliest as it was written, also
      // one out of range that is left out now.
      final earliest = written.isEmpty
          ? null
          : written.reduce((a, b) => a > b ? a : b);
      if (values.firstOrNull == single || (raw != null && raw == earliest)) {
        return values;
      }
    }
    return [?single];
  }

  /// Id of the calendar subscription this event was imported from; null for
  /// Famio's own events. Imported events are read-only.
  final String? sourceId;

  /// Kept out of calendar subscriptions (Google, Apple …), e.g. doctor's
  /// appointments: those services store what they fetch.
  final bool confidential;

  /// UID given by another calendar app (CalDAV) when it created the event;
  /// kept so that app recognises it. Null for events created in Famio.
  final String? icalUid;

  /// The iCalendar UID other calendar apps know this event by.
  String get uid => icalUid ?? '$id@famio';

  Duration get duration => end.difference(start);

  bool involves(String memberId) =>
      memberIds.isEmpty || memberIds.contains(memberId);

  CalendarEvent inTimeZone(String? name) => name == null
      ? this
      : copyWith(
          start: inCalendarZone(start, name, dateOnly: allDay),
          end: inCalendarZone(end, name, dateOnly: allDay),
        );

  DateTime _date(
    int year,
    int month,
    int day, [
    int hour = 0,
    int minute = 0,
    int second = 0,
    int millisecond = 0,
    int microsecond = 0,
  ]) => calendarDate(
    start,
    year,
    month,
    day,
    hour,
    minute,
    second,
    millisecond,
    microsecond,
  );

  /// Occurrences overlapping `[from, to)`, in chronological order.
  List<Occurrence> occurrencesBetween(DateTime from, DateTime to) {
    final rule = recurrence;
    if (rule == null) {
      return _overlaps(start, from, to) ? [Occurrence(this, start, end)] : [];
    }

    if (rule.interval < 1) return [];
    final result = <Occurrence>[];
    final until = rule.until == null
        ? null
        : _date(rule.until!.year, rule.until!.month, rule.until!.day + 1);
    // Skip ahead to shortly before the window instead of walking the whole
    // history of a long-running series.
    var guard = 0;
    for (final s in _starts(rule, _firstCandidate(rule, from))) {
      if (++guard > 5000) break;
      if (s == null) continue; // e.g. the 31st in a 30-day month
      if (!s.isBefore(to) || (until != null && !s.isBefore(until))) break;
      if (exceptions.any(
        (e) => e.year == s.year && e.month == s.month && e.day == s.day,
      )) {
        continue;
      }
      if (_overlaps(s, from, to)) result.add(Occurrence(this, s, _endFor(s)));
    }
    return result;
  }

  /// Starts of the series from its [n]th period on, in order; null for
  /// periods without an occurrence.
  Iterable<DateTime?> _starts(Recurrence rule, int n) sync* {
    final days = rule.weekdays;
    if (rule.frequency != RecurrenceFrequency.weekly || days.isEmpty) {
      for (; ; n++) {
        yield _nth(rule, n);
      }
    }
    final s = start;
    // Weeks run Monday to Sunday.
    final monday = _date(s.year, s.month, s.day - (s.weekday - 1));
    for (; ; n++) {
      final week = 7 * n * rule.interval;
      for (final d in days) {
        final t = _date(
          monday.year,
          monday.month,
          monday.day + week + d - 1,
          s.hour,
          s.minute,
          s.second,
          s.millisecond,
          s.microsecond,
        );
        if (!t.isBefore(s)) yield t;
      }
      yield null;
    }
  }

  /// Start of the [count]th occurrence of the series ignoring [exceptions]
  /// (as iCalendar's COUNT counts), or null if it has fewer.
  DateTime? nthStart(int count) {
    final rule = recurrence;
    if (rule == null || count < 1) return count == 1 ? start : null;
    if (rule.interval < 1) return null;
    var seen = 0;
    var guard = 0;
    for (final s in _starts(rule, 0)) {
      if (++guard > 100000) return null;
      if (s == null) continue;
      if (rule.until != null &&
          !s.isBefore(
            _date(rule.until!.year, rule.until!.month, rule.until!.day + 1),
          )) {
        return null;
      }
      if (++seen == count) return s;
    }
    return null;
  }

  bool _overlaps(DateTime s, DateTime from, DateTime to) {
    final e = _endFor(s);
    // Zero-length events are shown at their start.
    return s.isBefore(to) && (e.isAfter(from) || (e == s && !s.isBefore(from)));
  }

  /// End of an occurrence starting at [s]. All-day events keep their length
  /// in days; timed events keep their duration.
  DateTime _endFor(DateTime s) {
    if (!allDay) return s.add(duration);
    final days = DateTime.utc(
      end.year,
      end.month,
      end.day,
    ).difference(DateTime.utc(start.year, start.month, start.day)).inDays;
    return _date(s.year, s.month, s.day + days);
  }

  DateTime? _nth(Recurrence rule, int n) {
    final k = n * rule.interval;
    final s = start;
    DateTime at(int y, int m, int d) => _date(
      y,
      m,
      d,
      s.hour,
      s.minute,
      s.second,
      s.millisecond,
      s.microsecond,
    );
    switch (rule.frequency) {
      case RecurrenceFrequency.daily:
        return at(s.year, s.month, s.day + k);
      case RecurrenceFrequency.weekly:
        return at(s.year, s.month, s.day + 7 * k);
      case RecurrenceFrequency.monthly:
        final d = at(s.year, s.month + k, s.day);
        if (d.day == s.day) return d;
        return rule.lastDayIfMissing ? at(s.year, s.month + k + 1, 0) : null;
      case RecurrenceFrequency.yearly:
        final d = at(s.year + k, s.month, s.day);
        if (d.day == s.day) return d;
        return rule.lastDayIfMissing ? at(s.year + k, s.month + 1, 0) : null;
    }
  }

  int _firstCandidate(Recurrence rule, DateTime from) {
    final lookBack = inCalendarZone(
      from,
      calendarZoneName(start),
    ).subtract(duration).subtract(const Duration(days: 1));
    if (!lookBack.isAfter(start)) return 0;
    final int periods = switch (rule.frequency) {
      RecurrenceFrequency.daily => _days(start, lookBack),
      RecurrenceFrequency.weekly => _days(start, lookBack) ~/ 7,
      RecurrenceFrequency.monthly =>
        (lookBack.year - start.year) * 12 + lookBack.month - start.month,
      RecurrenceFrequency.yearly => lookBack.year - start.year,
    };
    return (periods ~/ rule.interval - 1).clamp(0, 1 << 30);
  }

  static int _days(DateTime a, DateTime b) => DateTime.utc(
    b.year,
    b.month,
    b.day,
  ).difference(DateTime.utc(a.year, a.month, a.day)).inDays;

  CalendarEvent copyWith({
    String? title,
    DateTime? start,
    DateTime? end,
    bool? allDay,
    String? location,
    String? notes,
    List<String>? memberIds,
    Object? recurrence = _keep,
    Set<DateTime>? exceptions,
    Object? reminderMinutes = _keep,
    List<int>? reminders,
    bool? confidential,
    Object? bringerId = _keep,
    Object? pickerId = _keep,
    bool? countdown,
    AssignmentSettings? assignmentConfirmation,
    List<FileRef>? files,
  }) => CalendarEvent(
    id: id,
    title: title ?? this.title,
    start: start ?? this.start,
    end: end ?? this.end,
    allDay: allDay ?? this.allDay,
    location: location ?? this.location,
    notes: notes ?? this.notes,
    memberIds: memberIds ?? this.memberIds,
    recurrence: recurrence == _keep
        ? this.recurrence
        : recurrence as Recurrence?,
    exceptions: exceptions ?? this.exceptions,
    reminders:
        reminders ??
        (reminderMinutes == _keep
            ? this.reminders
            : [?reminderMinutes as int?]),
    sourceId: sourceId,
    confidential: confidential ?? this.confidential,
    icalUid: icalUid,
    bringerId: bringerId == _keep ? this.bringerId : bringerId as String?,
    pickerId: pickerId == _keep ? this.pickerId : pickerId as String?,
    countdown: countdown ?? this.countdown,
    assignmentConfirmation:
        assignmentConfirmation ?? this.assignmentConfirmation,
    files: files ?? this.files,
  );

  /// This series as [edited] by an editor opened at its occurrence that
  /// began at [occurrence]: the series moves by as many calendar days as
  /// that one did (a duration would be an hour off across a clock change),
  /// a monthly or yearly one to the same day of its months, and takes its
  /// time of day.
  ///
  /// Days left out move along, or they would come back on the new weekday
  /// (#656); those the moved series still falls on stay (#677): a series
  /// that begins a week later keeps Christmas Eve free. An end date that was
  /// not changed moves with the days, too, or the last date would be lost;
  /// that of a daily series always (the holiday camp is a week later as a
  /// whole), and any that would lie before the date that was moved: nothing
  /// was left of the series then (#696).
  ///
  /// The date that was open always stays: with another repetition the series
  /// is counted so that it falls on it, without one it is what is left
  /// (#684), not the first date of the series years ago.
  CalendarEvent movedSeries(CalendarEvent edited, DateTime occurrence) {
    final days = daysBetween(occurrence, edited.start);
    final rule = edited.recurrence;
    if (rule == null) return edited.copyWith(exceptions: const {});
    final sameKind = rule.frequency == recurrence?.frequency;
    // Months the occurrence moved by, for series that count in months.
    final months = switch (rule.frequency) {
      RecurrenceFrequency.monthly || RecurrenceFrequency.yearly =>
        (edited.start.year - occurrence.year) * 12 +
            edited.start.month -
            occurrence.month,
      _ => null,
    };
    final first = edited._seriesDayFrom(
      months == null || !sameKind
          ? DateTime(this.start.year, this.start.month, this.start.day + days)
          : _firstInMonths(rule, months, edited.start.day),
    );
    final start = calendarDate(
      this.start,
      first.year,
      first.month,
      first.day,
      edited.start.hour,
      edited.start.minute,
    );
    final moved = edited.copyWith(
      start: start,
      end: edited.allDay
          ? calendarDate(
              start,
              start.year,
              start.month,
              start.day + daysBetween(edited.start, edited.end),
            )
          : start.add(edited.end.difference(edited.start)),
      exceptions: exceptions,
    );
    if (days == 0 || !sameKind) return moved;
    final until = rule.until;
    final sameUntil = until != null && until == recurrence?.until;
    return moved.copyWith(
      exceptions: {
        for (final e in exceptions)
          if (moved._isSeriesDay(e))
            e
          else if (months == null)
            DateTime(e.year, e.month, e.day + days)
          else
            ?_dayInMonth(e.year, e.month + months, edited.start.day),
      },
      recurrence:
          !sameUntil ||
              (moved._isSeriesDay(this.start) &&
                  rule.frequency != RecurrenceFrequency.daily &&
                  daysBetween(edited.start, until) >= 0)
          ? rule
          : Recurrence(
              rule.frequency,
              interval: rule.interval,
              until: DateTime(until.year, until.month, until.day + days),
              weekdays: rule.weekdays,
            ),
    );
  }

  /// The first [day] of a month this series has [months] later than now.
  /// From the 30th to the 31st: not every month has one.
  DateTime _firstInMonths(Recurrence rule, int months, int day) {
    final step =
        rule.interval * (rule.frequency == RecurrenceFrequency.yearly ? 12 : 1);
    // 29 February comes every four, once every eight years.
    for (var n = 0; n < 100; n++) {
      final found = _dayInMonth(
        start.year,
        start.month + months + n * step,
        day,
      );
      if (found != null) return found;
    }
    return DateTime(start.year, start.month + months, day);
  }

  /// The first day from [from] on that the rule of this series falls on.
  DateTime _seriesDayFrom(DateTime from) {
    // Found at [start] at the latest, unless its weekday was not chosen: then
    // within one more round.
    for (var day = from; daysBetween(day, start) >= -7 * 999;) {
      if (_isSeriesDay(day)) return day;
      day = DateTime(day.year, day.month, day.day + 1);
    }
    return from;
  }

  /// Null if the month has no such day.
  static DateTime? _dayInMonth(int year, int month, int day) {
    final date = DateTime(year, month, day);
    return date.day == day ? date : null;
  }

  /// Whether the rule of this series falls on [day], also before its start
  /// and after its end.
  bool _isSeriesDay(DateTime day) {
    final rule = recurrence;
    if (rule == null) return false;
    final days = daysBetween(start, day);
    final months = (day.year - start.year) * 12 + day.month - start.month;
    return switch (rule.frequency) {
      RecurrenceFrequency.daily => days % rule.interval == 0,
      RecurrenceFrequency.weekly when rule.weekdays.isEmpty =>
        days % (7 * rule.interval) == 0,
      // Weeks run Monday to Sunday.
      RecurrenceFrequency.weekly =>
        rule.weekdays.contains(day.weekday) &&
            (days + start.weekday - day.weekday) % (7 * rule.interval) == 0,
      RecurrenceFrequency.monthly =>
        day.day == start.day && months % rule.interval == 0,
      RecurrenceFrequency.yearly =>
        day.day == start.day && months % (12 * rule.interval) == 0,
    };
  }

  /// A copy with a new [id], e.g. to detach one occurrence from a series.
  CalendarEvent withId(String id) => CalendarEvent(
    id: id,
    assignmentConfirmation: assignmentConfirmation,
    title: title,
    start: start,
    end: end,
    allDay: allDay,
    location: location,
    notes: notes,
    memberIds: memberIds,
    recurrence: recurrence,
    exceptions: exceptions,
    reminders: reminders,
    sourceId: sourceId,
    confidential: confidential,
    countdown: countdown,
    files: files,
  );

  Map<String, Object?> toData() => {
    'title': title,
    'assignmentConfirmation': assignmentConfirmation.toJson(),
    'start': allDay ? _formatDate(start) : start.toUtc().toIso8601String(),
    'end': allDay ? _formatDate(end) : end.toUtc().toIso8601String(),
    'allDay': allDay,
    'location': location,
    'notes': notes,
    'memberIds': memberIds,
    'recurrence': recurrence?.toJson(),
    // An explicit empty list removes the last attachment. Older apps
    // omitted this field even when the stored event had attachments.
    'files': [for (final f in files) f.toJson()],
    'exceptions': [for (final d in exceptions) _formatDate(d)]..sort(),
    // Older apps read only the earliest (see [remindersIn]).
    'reminderMinutes': reminderMinutes,
    'reminders': reminders,
    'sourceId': ?sourceId,
    if (confidential) 'confidential': true,
    'icalUid': ?icalUid,
    'bringerId': ?bringerId,
    'pickerId': ?pickerId,
    if (countdown) 'countdown': true,
  };
}

const _keep = Object();

/// Parses a UTC instant to local time, or a plain date to local midnight.
DateTime? _parseInstant(Object? v) {
  if (v is! String) return null;
  final parsed = DateTime.tryParse(v);
  if (parsed == null) return null;
  return parsed.isUtc ? parsed.toLocal() : parsed;
}

DateTime? _parseDate(Object? v) {
  if (v is! String) return null;
  final d = DateTime.tryParse(v);
  return d == null ? null : DateTime(d.year, d.month, d.day);
}

String _formatDate(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-'
    '${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';
