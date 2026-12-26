import 'package:famio_client/famio_client.dart';

import '../l10n.dart';
import 'family_data.dart';
import 'family_extras.dart';
import 'holidays.dart';

/// What a child needs at school on one day: the subjects, what to bring
/// for them and the family's appointments that name the child
/// ("Wandertag Mia").
class SchoolBag {
  const SchoolBag({
    required this.subjects,
    this.missing = const [],
    this.bring = const [],
    this.events = const [],
  });

  final List<String> subjects;

  /// Subjects that are cancelled that day.
  final List<String> missing;
  final List<String> bring;
  final List<String> events;

  /// "Mathe, Deutsch, Sport · Mitnehmen: Sportzeug · Wandertag Mia".
  String get summary => [
    subjects.join(', '),
    if (missing.isNotEmpty) tr.schoolBagMissing(missing.join(', ')),
    if (bring.isNotEmpty) tr.schoolBagBring(bring.join(', ')),
    ...events,
  ].join(' · ');
}

/// Why there is no school for the whole family on [day] (local midnight):
/// its own holidays, public ones and the school holidays Famio knows (the
/// state's own and subscribed ones, #421); null on an ordinary day.
String? schoolFree(SyncEngine engine, DateTime day) {
  if (engine.holidayOn(day) case final own?) {
    return own.title.isEmpty ? tr.timetableFree : own.title;
  }
  final end = DateTime(day.year, day.month, day.day + 1);
  if (holidayEvents(day, end).firstOrNull case final public?) {
    return public.title;
  }
  final date = DateTime.utc(day.year, day.month, day.day);
  if (familyHolidayRegion case final GermanState state) {
    for (final h in [
      ...?officialSchoolHolidays[state],
      ...?schoolHolidayAdditions[state],
    ]) {
      if (!date.isBefore(h.first) && date.isBefore(h.end)) {
        return tr.timetableHolidays;
      }
    }
  }
  return engine.subscribedSchoolHolidays.any(
        (h) => !date.isBefore(h.$1) && date.isBefore(h.$2),
      )
      ? tr.timetableHolidays
      : null;
}

/// The next day from [from] on (local midnight) with lessons for [child],
/// also after the summer holidays.
(DateTime, SchoolBag)? nextSchoolDay(
  SyncEngine engine,
  Child child,
  DateTime from,
) {
  for (var d = 0; d < 60; d++) {
    final day = DateTime(from.year, from.month, from.day + d);
    if (schoolBag(engine, child, day) case final bag?) return (day, bag);
  }
  return null;
}

/// [child]'s school bag for [day] (local midnight); null without lessons
/// that day and on days without school ([schoolFree]).
SchoolBag? schoolBag(SyncEngine engine, Child child, DateTime day) {
  final t = engine.timetable(child.id);
  if (t == null || day.weekday > DateTime.friday) return null;
  final subjects = {for (final l in t.lessonsOn(day)) l.subject}.toList();
  final end = DateTime(day.year, day.month, day.day + 1);
  if (subjects.isEmpty || schoolFree(engine, day) != null) return null;
  final name = child.name.trim();
  final named = RegExp(
    '(^|[^\\p{L}])${RegExp.escape(name)}(\$|[^\\p{L}])',
    caseSensitive: false,
    unicode: true,
  );
  return SchoolBag(
    subjects: subjects,
    missing: t.missingOn(day),
    bring: t.bringOnDay(day),
    events: [
      for (final o in engine.occurrencesForDays(day, end))
        if (name.isNotEmpty &&
            !o.event.confidential &&
            !o.start.isBefore(engine.calendar.day(day)) &&
            named.hasMatch(o.event.title))
          o.event.title,
    ],
  );
}

/// "18:30" as hour and minute; null if it is none.
(int, int)? parseClock(String? time) {
  final m = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch(time ?? '');
  if (m == null) return null;
  final h = int.parse(m[1]!), min = int.parse(m[2]!);
  return h < 24 && min < 60 ? (h, min) : null;
}
