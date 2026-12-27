import 'package:famio_shared/famio_shared.dart';

import 'client_texts.dart';

/// A notification this device should show at [at].
class DueReminder {
  const DueReminder({
    required this.key,
    required this.at,
    required this.title,
    this.occurrence,
    this.task,
    this.body,
    this.forWhom,
  });

  /// Stable identity, so rescheduling does not duplicate notifications.
  final String key;
  final DateTime at;
  final String title;

  /// Set for calendar reminders.
  final Occurrence? occurrence;

  /// Set for task reminders.
  final Task? task;

  /// Ready-made text for other reminders (check-ups, documents, …).
  final String? body;

  /// Who it is for when that is not the person reminded: "Ben" in front of
  /// the title. Only on a device that reminds of the others' too.
  final String? forWhom;

  /// Positive 31-bit id derived from [key] (FNV-1a), as notification APIs
  /// want an int.
  int get notificationId {
    var hash = 0x811c9dc5;
    for (final unit in key.codeUnits) {
      hash = ((hash ^ unit) * 0x01000193) & 0xffffffff;
    }
    return hash & 0x7fffffff;
  }
}

/// The stable key of the reminder [minutes] before the occurrence [o]:
/// `event:<occurrence key>~<minutes>` (see [eventOfReminderKey]).
String eventReminderKey(Occurrence o, int minutes) => 'event:${o.key}~$minutes';

/// The occurrence key (`<event id>@<start>`) in the rest of an event
/// reminder's key after `event:`; also of keys without the minutes, as
/// Famio wrote them before an appointment had several reminders.
String eventOfReminderKey(String rest) =>
    rest.replaceFirst(RegExp(r'~-?\d+$'), '');

/// Reminders for [memberId] that fire within `[from, to)`, earliest first.
///
/// Events remind their participants (everyone if nobody is picked); tasks
/// remind their assignee (everyone if unassigned) unless already done.
/// [concerns] decides instead of [memberId] whether what is assigned to
/// somebody is to be reminded of here, and [forWhom] names them (see
/// [DueReminder.forWhom]).
List<DueReminder> upcomingReminders({
  required Iterable<CalendarEvent> events,
  required Iterable<Task> tasks,
  required String memberId,
  required DateTime from,
  required DateTime to,
  int limit = 64,
  bool Function(List<String> ids)? concerns,
  String? Function(List<String> ids)? forWhom,
}) {
  bool mine(List<String> ids) =>
      concerns?.call(ids) ?? (ids.isEmpty || ids.contains(memberId));
  final result = <DueReminder>[];
  for (final event in events) {
    if (!mine(event.memberIds)) continue;
    // One notification per reminder (#345); the minutes are part of the
    // key, so taking one reminder away cancels only its notifications.
    for (final minutes in event.reminders) {
      final offset = Duration(minutes: minutes);
      for (final o in event.occurrencesBetween(
        from.add(offset),
        to.add(offset),
      )) {
        final at = o.start.subtract(offset);
        // occurrencesBetween also returns events already running at `from`.
        if (at.isBefore(from) || !at.isBefore(to)) continue;
        result.add(
          DueReminder(
            key: eventReminderKey(o, minutes),
            at: at,
            title: event.title,
            occurrence: o,
            forWhom: forWhom?.call(event.memberIds),
          ),
        );
      }
    }
  }
  // Lifts: the one who brings and the one who picks up, whatever the
  // event's own reminder. [verb] is part of the stable key, the title is in
  // the app's language.
  for (final event in events) {
    for (final (who, lead, verb, title, fromEnd) in [
      (
        event.bringerId,
        CalendarEvent.bringLead,
        'Bringen',
        ClientTexts.liftDropOff,
        false,
      ),
      (
        event.pickerId,
        CalendarEvent.pickLead,
        'Abholen',
        ClientTexts.liftPickUp,
        true,
      ),
    ]) {
      if (who == null || event.allDay || !mine([who])) continue;
      for (final o in event.occurrencesBetween(
        from.subtract(const Duration(days: 1)),
        to.add(const Duration(days: 1)),
      )) {
        final at = (fromEnd ? o.end : o.start).subtract(lead);
        if (at.isBefore(from) || !at.isBefore(to)) continue;
        result.add(
          DueReminder(
            key: 'lift:$verb:${o.key}',
            at: at,
            title: title(event.title),
            occurrence: o,
            forWhom: forWhom?.call([who]),
          ),
        );
      }
    }
  }
  for (final task in tasks) {
    final at = task.remindAt;
    if (at == null || task.done) continue;
    if (!mine(task.assigneeIds)) continue;
    if (at.isBefore(from) || !at.isBefore(to)) continue;
    result.add(
      DueReminder(
        key: 'task:${task.id}@${at.toIso8601String()}',
        at: at,
        title: task.title,
        task: task,
        forWhom: forWhom?.call(task.assigneeIds),
      ),
    );
  }
  result.sort((a, b) => a.at.compareTo(b.at));
  return result.take(limit).toList();
}
