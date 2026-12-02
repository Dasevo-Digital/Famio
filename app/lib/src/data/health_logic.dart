import 'package:famio_client/famio_client.dart';
import '../format.dart';
import '../l10n.dart';
import 'country.dart';

/// What was drunk of one kind: how often, and how much where an amount
/// was noted.
class DrinkTotal {
  var count = 0;
  var ml = 0;
}

void _addDrink(
  Map<DrinkKind, DrinkTotal> totals,
  DrinkKind kind,
  int count,
  int ml,
) {
  (totals[kind] ??= DrinkTotal())
    ..count += count
    ..ml += ml;
}

/// Totals of one day of a child's log.
class DaySummary {
  DaySummary(this.day);

  final DateTime day;
  var milkMl = 0;
  var feedings = 0;
  var breast = Duration.zero;
  var sleep = Duration.zero;
  var wet = 0;
  var dirty = 0;

  /// Diapers changed: one with pee and poo is in [wet] and [dirty], here
  /// it counts once.
  var diapers = 0;

  /// Diapers with watery stool (diarrhoea), part of [dirty].
  var diarrhea = 0;

  /// Of [feedings]: nursings, bottles and meals of solid food.
  var breastFeeds = 0;
  var bottles = 0;
  var solids = 0;

  /// Sleeps with a part inside the day (a night counts on both days).
  var sleeps = 0;

  /// Water, tea and other drinks; milk from the bottle is in [milkMl].
  var drinkMl = 0;

  /// Every drink, also those written down without an amount.
  var drinks = 0;

  /// [drinks] by kind; a drink without a kind counts as [DrinkKind.other].
  final drinksByKind = <DrinkKind, DrinkTotal>{};

  /// Walks, cut at midnight like [sleep].
  var outdoors = Duration.zero;
  double? maxTemperature;
  var medications = 0;

  bool get isEmpty =>
      feedings == 0 &&
      sleep == Duration.zero &&
      wet == 0 &&
      dirty == 0 &&
      drinks == 0 &&
      outdoors == Duration.zero &&
      maxTemperature == null &&
      medications == 0;
}

DateTime _dayOf(DateTime t) => DateTime(t.year, t.month, t.day);

/// A timer of the log (sleep, nursing, walk) still running after this long
/// is one nobody stopped.
const forgottenTimerAfter = Duration(hours: 12);

/// Whether [log] is a timer nobody stopped: running for [forgottenTimerAfter]
/// or longer at [now]. The lock screen no longer shows it (#629), the report
/// for the doctor counts no time for it and marks it as not ended (#342).
bool timerForgotten(ChildLog log, DateTime now) =>
    log.kind.timed &&
    log.end == null &&
    now.difference(log.start) >= forgottenTimerAfter;

/// Totals for [day]; sleep and nursing count only the part inside the day
/// (a night's sleep is split at midnight). The day runs from midnight to
/// midnight of [calendar]: the device's by default, the family's for the
/// report to the doctor.
DaySummary summarize(
  List<ChildLog> logs,
  DateTime day, [
  DateTime? now,
  FamilyCalendar calendar = const FamilyCalendar(null),
]) {
  final start = calendar.day(day);
  final end = calendar.addDays(day, 1);
  final at = now ?? DateTime.now();
  final s = DaySummary(_dayOf(day));
  Duration overlap(ChildLog l) {
    final from = l.start.isBefore(start) ? start : l.start;
    final stop = l.end ?? at;
    final to = stop.isAfter(end) ? end : stop;
    return to.isAfter(from) ? to.difference(from) : Duration.zero;
  }

  for (final l in logs) {
    final inDay = !l.start.isBefore(start) && l.start.isBefore(end);
    switch (l.kind) {
      case LogKind.sleep:
        final slept = overlap(l);
        s.sleep += slept;
        if (slept > Duration.zero) s.sleeps++;
      case LogKind.breast:
        s.breast += overlap(l);
        if (inDay) {
          s.feedings++;
          s.breastFeeds++;
        }
      case LogKind.bottle:
        if (inDay) {
          s.feedings++;
          s.bottles++;
          s.milkMl += l.amountMl ?? 0;
        }
      case LogKind.solids:
        if (inDay) {
          s.feedings++;
          s.solids++;
        }
      case LogKind.diaper:
        if (inDay) {
          s.diapers++;
          if (l.diaper != DiaperKind.dirty) s.wet++;
          if (l.diaper?.poo ?? true) {
            s.dirty++;
            if (l.stool == StoolKind.watery) s.diarrhea++;
          }
        }
      case LogKind.temperature:
        final t = l.temperatureC;
        if (inDay && t != null) {
          s.maxTemperature = s.maxTemperature == null || t > s.maxTemperature!
              ? t
              : s.maxTemperature;
        }
      case LogKind.medication:
        if (inDay) s.medications++;
      case LogKind.drink:
        if (inDay) {
          final ml = l.amountMl ?? 0;
          s.drinks++;
          s.drinkMl += ml;
          _addDrink(s.drinksByKind, l.drink ?? DrinkKind.other, 1, ml);
        }
      case LogKind.walk:
        s.outdoors += overlap(l);
      case LogKind.pumping || LogKind.symptom || LogKind.bath:
        break;
    }
  }
  return s;
}

/// How much of a child's log the summary covers.
enum LogPeriod { day, week, month }

/// The days of the [period] around [anchor]: the day itself, Monday to
/// Sunday, or the calendar month.
List<DateTime> periodDays(LogPeriod period, DateTime anchor) {
  final day = _dayOf(anchor);
  final (first, count) = switch (period) {
    LogPeriod.day => (day, 1),
    LogPeriod.week => (
      DateTime(day.year, day.month, day.day - (day.weekday - 1)),
      7,
    ),
    LogPeriod.month => (
      DateTime(day.year, day.month),
      DateTime(day.year, day.month + 1, 0).day,
    ),
  };
  return [
    for (var i = 0; i < count; i++)
      DateTime(first.year, first.month, first.day + i),
  ];
}

/// [anchor] moved by [steps] periods (negative: back in time).
DateTime shiftPeriod(LogPeriod period, DateTime anchor, int steps) =>
    switch (period) {
      LogPeriod.day => DateTime(anchor.year, anchor.month, anchor.day + steps),
      LogPeriod.week => DateTime(
        anchor.year,
        anchor.month,
        anchor.day + 7 * steps,
      ),
      // The 1st, so that 31 January does not jump over February.
      LogPeriod.month => DateTime(anchor.year, anchor.month + steps),
    };

/// Averages per day over [days], counting only days from the first entry
/// up to [now]: a week that has just begun, or a month in which the log
/// was started, is not diluted by days nobody wrote anything down.
class PeriodSummary {
  PeriodSummary(List<ChildLog> logs, List<DateTime> days, DateTime now) {
    final today = _dayOf(now);
    final first = logs.isEmpty
        ? today
        : _dayOf(
            logs.map((l) => l.start).reduce((a, b) => a.isBefore(b) ? a : b),
          );
    final counted = [
      for (final d in days)
        if (!d.isAfter(today) && !d.isBefore(first)) d,
    ];
    this.days = counted.length;
    for (final d in counted) {
      final s = summarize(logs, d, now);
      feedings += s.feedings;
      milkMl += s.milkMl;
      breast += s.breast;
      sleep += s.sleep;
      wet += s.wet;
      dirty += s.dirty;
      diarrhea += s.diarrhea;
      drinkMl += s.drinkMl;
      drinks += s.drinks;
      if (s.drinks > 0) drinkDays++;
      for (final MapEntry(key: kind, value: total) in s.drinksByKind.entries) {
        _addDrink(drinksByKind, kind, total.count, total.ml);
      }
      outdoors += s.outdoors;
      if (s.maxTemperature case final t?
          when maxTemperature == null || t > maxTemperature!) {
        maxTemperature = t;
      }
    }
  }

  late final int days;
  var feedings = 0;
  var milkMl = 0;
  var breast = Duration.zero;
  var sleep = Duration.zero;
  var wet = 0;
  var dirty = 0;
  var diarrhea = 0;
  var drinkMl = 0;
  var drinks = 0;

  /// Days with at least one drink, out of [days].
  var drinkDays = 0;
  final drinksByKind = <DrinkKind, DrinkTotal>{};
  var outdoors = Duration.zero;
  double? maxTemperature;

  /// [drinksByKind], the most drunk first.
  List<MapEntry<DrinkKind, DrinkTotal>> get drinksRanked =>
      drinksByKind.entries.toList()..sort((a, b) {
        final byMl = b.value.ml.compareTo(a.value.ml);
        if (byMl != 0) return byMl;
        final byCount = b.value.count.compareTo(a.value.count);
        return byCount != 0 ? byCount : a.key.index.compareTo(b.key.index);
      });

  double perDay(num total) => days == 0 ? 0 : total / days;
  Duration durationPerDay(Duration total) =>
      days == 0 ? Duration.zero : total ~/ days;
}

/// The latest entry of [kind] (logs are newest first).
ChildLog? lastOf(List<ChildLog> logs, LogKind kind) =>
    logs.where((l) => l.kind == kind).firstOrNull;

/// The latest feeding of any kind.
ChildLog? lastFeeding(List<ChildLog> logs) => logs
    .where(
      (l) =>
          l.kind == LogKind.breast ||
          l.kind == LogKind.bottle ||
          l.kind == LogKind.solids,
    )
    .firstOrNull;

/// The side to offer next: the other one than last time.
BreastSide? nextBreastSide(List<ChildLog> logs) {
  final last = lastOf(logs, LogKind.breast)?.side;
  return switch (last) {
    BreastSide.left => BreastSide.right,
    BreastSide.right => BreastSide.left,
    null => null,
  };
}

/// When [medication] may be given again, from the latest dose and the
/// interval entered with it; null without an interval.
DateTime? nextDoseAt(List<ChildLog> logs, String medication) {
  final name = medication.trim().toLowerCase();
  final last = logs
      .where(
        (l) =>
            l.kind == LogKind.medication &&
            l.medication.trim().toLowerCase() == name,
      )
      .firstOrNull;
  final hours = last?.minIntervalHours;
  if (last == null || hours == null || hours <= 0) return null;
  return last.start.add(Duration(minutes: (hours * 60).round()));
}

/// Medicines given before, most recent first (for quick re-entry).
List<ChildLog> recentMedications(List<ChildLog> logs) {
  final seen = <String>{};
  return [
    for (final l in logs)
      if (l.kind == LogKind.medication &&
          l.medication.isNotEmpty &&
          seen.add(l.medication.trim().toLowerCase()))
        l,
  ];
}

enum FeverLevel { normal, low, raised, fever, doctor, urgent }

/// A cautious hint for a measured temperature. Famio does not diagnose;
/// the texts point to the pediatrician and the numbers of the family's
/// country (116 117 in Germany, 1450/141 in Austria, the cantonal service
/// in Switzerland) or 112.
({FeverLevel level, String text}) feverAdvice(
  Child child,
  double celsius, {
  DateTime? at,
  List<ChildLog> logs = const [],
}) {
  final now = at ?? DateTime.now();
  bool youngerThanMonths(int months) {
    final month = DateTime(
      child.birthDate.year,
      child.birthDate.month + months,
    );
    final days = DateTime(month.year, month.month + 1, 0).day;
    return now.isBefore(
      DateTime(month.year, month.month, child.birthDate.day.clamp(1, days)),
    );
  }

  final warnings = tr.healthCall112RightAway;
  if (celsius >= 41) {
    return (
      level: FeverLevel.urgent,
      text: switch (familyCountry) {
        FamilyCountry.de => tr.healthVeryHighFeverGet(warnings),
        FamilyCountry.at => tr.healthVeryHighFeverGetAt(warnings),
        FamilyCountry.ch => tr.healthVeryHighFeverGetCh(warnings),
      },
    );
  }
  if (celsius >= 38 && youngerThanMonths(3)) {
    return (
      level: FeverLevel.urgent,
      text: switch (familyCountry) {
        FamilyCountry.de => tr.healthBabiesUnder3Months(warnings),
        FamilyCountry.at => tr.healthBabiesUnder3MonthsAt(warnings),
        FamilyCountry.ch => tr.healthBabiesUnder3MonthsCh(warnings),
      },
    );
  }
  if ((celsius >= 39 && youngerThanMonths(6)) || celsius >= 40) {
    return (
      level: FeverLevel.doctor,
      text: switch (familyCountry) {
        FamilyCountry.de => tr.healthHighFeverContactPediatrician(warnings),
        FamilyCountry.at => tr.healthHighFeverContactPediatricianAt(warnings),
        FamilyCountry.ch => tr.healthHighFeverContactPediatricianCh(warnings),
      },
    );
  }
  if (celsius >= 38.5) {
    final temperatures = [
      for (final l in logs)
        if (l.childId == child.id &&
            l.kind == LogKind.temperature &&
            l.temperatureC != null &&
            !l.start.isAfter(now) &&
            now.difference(l.start) <= const Duration(days: 7))
          l,
    ]..sort((a, b) => b.start.compareTo(a.start));
    // The fever lasts until a normal temperature is recorded: a value in
    // between (37.6–38.4, say after a fever remedy) does not end it. What
    // counts is the time since its first reading, not calendar days.
    DateTime? since;
    for (final l in temperatures) {
      final t = l.temperatureC!;
      if (t < 37.6) break;
      if (t >= 38.5) since = l.start;
    }
    final lasted = since == null ? Duration.zero : now.difference(since);
    // https://www.kindergesundheit-info.de/themen/krankes-kind/krankheitszeichen/fieber/
    if (youngerThanMonths(24) && lasted > const Duration(days: 1)) {
      return (
        level: FeverLevel.doctor,
        text: tr.healthFeverUnderTwoDay(warnings),
      );
    }
    if (lasted > const Duration(days: 3)) {
      return (
        level: FeverLevel.doctor,
        text: tr.healthFeverDaysDaysPlease(lasted.inDays, warnings),
      );
    }
    return (
      level: FeverLevel.fever,
      text: tr.healthFeverLetChildDrink(warnings),
    );
  }
  // Young babies can be seriously ill without fever, and get cold rather
  // than hot (kindergesundheit-info.de "Fieber", 04.05.2026, #522).
  final baby = youngerThanMonths(3) ? ' ${tr.healthBabySignsWithoutFever}' : '';
  if (celsius >= 37.6) {
    return (
      level: FeverLevel.raised,
      text: baby.isEmpty
          ? tr.healthRaisedTemperatureMeasureAgain
          : '${tr.healthRaisedTemperatureMeasureAgain}$baby $warnings',
    );
  }
  if (celsius < 35) {
    return (
      level: FeverLevel.doctor,
      text: switch (familyCountry) {
        FamilyCountry.de => tr.healthVeryLowTemperature(warnings),
        FamilyCountry.at => tr.healthVeryLowTemperatureAt(warnings),
        FamilyCountry.ch => tr.healthVeryLowTemperatureCh(warnings),
      },
    );
  }
  if (celsius < 36) {
    return (
      level: FeverLevel.low,
      text: baby.isEmpty
          ? tr.healthLowTemperatureMeasureAgain
          : '${tr.healthLowTemperatureMeasureAgain}$baby $warnings',
    );
  }
  return (level: FeverLevel.normal, text: tr.healthNormalTemperature);
}

/// "38,5 °C" in the app's language.
String celsiusLabel(double t) => '${decimal(t)} °C';

/// One line describing [l], e.g. "Fläschchen · 120 ml Pre-/Folgemilch".
String logText(ChildLog l, [DateTime? now]) => switch (l.kind) {
  LogKind.breast => tr.kidsLogBreastfeedingSideState(
    l.side?.label ?? '',
    l.running
        ? tr.kidsLogRunningDuration(durationLabel(l.duration(now)))
        : durationLabel(l.duration()),
  ),
  LogKind.sleep =>
    l.running
        ? tr.kidsLogAsleepDuration(durationLabel(l.duration(now)))
        : tr.kidsLogSleepDuration(durationLabel(l.duration())),
  LogKind.bottle => [
    tr.kidsLogBottle,
    if (l.amountMl != null) '${l.amountMl} ml',
    ?l.milk?.label,
  ].join(' · '),
  LogKind.solids =>
    l.note.isEmpty ? tr.kidsLogSolids : tr.kidsLogSolidsNote(l.note),
  LogKind.pumping => [
    tr.kidsLogPumped,
    if (l.amountMl != null) '${l.amountMl} ml',
    ?l.side?.label,
  ].join(' · '),
  LogKind.diaper => [
    tr.kidsLogDiaperKind(l.diaper?.label ?? '').trim(),
    ?l.stool?.label,
    ?l.stoolColor?.label,
    // "normal" alone would read like the consistency.
    if (l.stoolAmount != StoolAmount.normal) ?l.stoolAmount?.label,
  ].join(' · '),
  LogKind.temperature =>
    l.temperatureC == null
        ? tr.kidsLogTemperature
        : celsiusLabel(l.temperatureC!),
  LogKind.medication => [
    l.medication.isEmpty ? tr.kidsLogMedication : l.medication,
    if (l.dose.isNotEmpty) l.dose,
  ].join(' · '),
  LogKind.symptom => l.symptom.isEmpty ? tr.kidsLogSymptom : l.symptom,
  LogKind.bath => tr.kidsLogBathed,
  LogKind.drink => [
    LogKind.drink.label,
    if (l.amountMl != null) '${l.amountMl} ml',
    ?l.drink?.label,
  ].join(' · '),
  LogKind.walk => [
    LogKind.walk.label,
    if (l.running)
      tr.kidsLogRunningDuration(durationLabel(l.duration(now)))
    else
      durationLabel(l.duration()),
  ].join(' · '),
};

/// "2 h 5 min", "12 min", "40 s".
String durationLabel(Duration d) {
  if (d.inMinutes < 1) return '${d.inSeconds} s';
  final h = d.inHours;
  final m = d.inMinutes % 60;
  return h == 0 ? '$m min' : '$h h${m == 0 ? '' : ' $m min'}';
}

/// "gerade eben", "vor 25 min", "vor 2 h 40 min", "vor 3 Tagen".
String sinceLabel(DateTime t, [DateTime? now]) {
  final d = (now ?? DateTime.now()).difference(t);
  if (d.inMinutes < 1) return tr.agoJustNow;
  if (d.inHours < 24) return tr.agoAgo(durationLabel(d));
  return tr.agoDaysAgo(d.inDays);
}
