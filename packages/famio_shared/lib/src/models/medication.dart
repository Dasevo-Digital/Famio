import '../sync_record.dart';
import 'chores.dart' show daysBetween;

/// A medication plan (`Collections.medications`): what, when, for whom and
/// how much is left. Famio never suggests doses – [dose] is whatever the
/// doctor or package insert says, typed in by the family.
///
/// Health data: only [careIds] see it (enforced by the server via
/// `visibleTo`) and get its reminders.
class Medication {
  const Medication({
    required this.id,
    required this.name,
    this.personName = '',
    this.dose = '',
    this.perDose = 1,
    this.times = const [],
    this.weekdays = const {},
    required this.start,
    this.end,
    this.stock,
    this.stockAt,
    this.refillDays = 7,
    this.notes = '',
    this.careIds = const [],
    this.asNeeded = false,
    this.childId,
  });

  factory Medication.fromRecord(SyncRecord r) => Medication(
    id: r.id,
    name: r.data['name'] as String? ?? '',
    personName: r.data['personName'] as String? ?? '',
    dose: r.data['dose'] as String? ?? '',
    perDose: (r.data['perDose'] as num?)?.toDouble() ?? 1,
    times: [for (final t in r.data['times'] as List? ?? []) t as String],
    weekdays: {
      for (final d in r.data['weekdays'] as List? ?? []) (d as num).toInt(),
    },
    start: _day(r.data['start']) ?? DateTime(2026),
    end: _day(r.data['end']),
    stock: (r.data['stock'] as num?)?.toDouble(),
    stockAt: DateTime.tryParse(r.data['stockAt'] as String? ?? '')?.toLocal(),
    refillDays: (r.data['refillDays'] as num?)?.toInt() ?? 7,
    notes: r.data['notes'] as String? ?? '',
    careIds: [for (final m in r.data['careIds'] as List? ?? []) m as String],
    asNeeded: r.data['asNeeded'] as bool? ?? false,
    childId: r.data['childId'] as String?,
  );

  final String id;
  final String name;

  /// Who takes it ("Mia", "Oma").
  final String personName;

  /// The child it is for, when chosen as one of the family's children in
  /// the editor (#342): its report for the doctor lists the plan. Plans
  /// written before, or for anyone else, have none. Older apps keep it as
  /// a field they do not know.
  final String? childId;

  /// As prescribed, e.g. "1 Tablette" – free text.
  final String dose;

  /// Units taken from [stock] per intake.
  final double perDose;

  /// `HH:mm` of the intakes; empty with [asNeeded].
  final List<String> times;

  /// 1 = Monday; empty means every day.
  final Set<int> weekdays;
  final DateTime start;

  /// Last day, inclusive; null while ongoing.
  final DateTime? end;

  /// Units in stock when counted at [stockAt]; null = not tracked.
  final double? stock;
  final DateTime? stockAt;

  /// Warn this many days before the stock runs out.
  final int refillDays;
  final String notes;

  /// Members who see the plan and are reminded.
  final List<String> careIds;

  Medication withCare(List<String> ids) => Medication(
    id: id,
    name: name,
    personName: personName,
    dose: dose,
    perDose: perDose,
    times: times,
    weekdays: weekdays,
    start: start,
    end: end,
    stock: stock,
    stockAt: stockAt,
    refillDays: refillDays,
    notes: notes,
    careIds: ids,
    asNeeded: asNeeded,
    childId: childId,
  );

  /// Only when needed (no schedule, no reminders).
  final bool asNeeded;

  bool activeOn(DateTime day) {
    final d = DateTime(day.year, day.month, day.day);
    if (d.isBefore(start)) return false;
    if (end != null && d.isAfter(end!)) return false;
    return weekdays.isEmpty || weekdays.contains(day.weekday);
  }

  /// Scheduled intakes on [day], in time order.
  List<DateTime> dosesOn(DateTime day) {
    if (asNeeded || !activeOn(day)) return const [];
    return [for (final t in times) ?_time(day, t)]..sort();
  }

  /// Units left after [taken] intakes since [stockAt]; null if untracked.
  double? left(int taken) => stock == null ? null : stock! - taken * perDose;

  /// How long the rest after [taken] intakes lasts from [now] on; null if
  /// untracked. [open]: whether a planned dose is still to be taken. Those
  /// planned before the stock was counted are not waited for.
  MedicationSupply? supply({
    required int taken,
    required DateTime now,
    required bool Function(DateTime dose) open,
  }) {
    final rest = left(taken);
    if (rest == null) return null;
    final today = DateTime(now.year, now.month, now.day);
    final ended = end != null && end!.isBefore(today);
    final planned = !asNeeded && times.any((t) => _time(today, t) != null);
    if (!planned) {
      // No plan says how long it lasts: until there is no dose left.
      return MedicationSupply._(
        left: rest,
        low: !ended && (rest <= 0 || rest < perDose),
      );
    }
    DateTime? missing;
    var openToday = false;
    var covered = rest;
    // Three years are as good as for ever.
    for (var d = 0; missing == null && d < 3 * 366; d++) {
      final day = DateTime(today.year, today.month, today.day + d);
      if (end != null && day.isAfter(end!)) break;
      for (final dose in dosesOn(day)) {
        if (d == 0) {
          if (!open(dose) || (stockAt?.isAfter(dose) ?? false)) continue;
          openToday = true;
        }
        covered -= perDose;
        // Not for the rounding of 0.1 + 0.2.
        if (covered < -1e-6) {
          missing = day;
          break;
        }
      }
    }
    final lowFrom = missing == null
        ? null
        : DateTime(missing.year, missing.month, missing.day - refillDays - 1);
    return MedicationSupply._(
      left: rest,
      missingOn: missing,
      lowFrom: lowFrom,
      low: lowFrom != null && !today.isBefore(lowFrom),
      untilEnd: missing == null && end != null && !ended,
      days: missing == null
          ? null
          : daysBetween(today, missing) - (openToday ? 0 : 1),
    );
  }

  /// Id of the intake record of the dose at [at].
  String intakeId(DateTime at) =>
      'mi-$id-${at.year}${_two(at.month)}${_two(at.day)}${_two(at.hour)}${_two(at.minute)}';

  Map<String, Object?> toData() => {
    'name': name,
    'personName': personName,
    'dose': dose,
    'perDose': perDose,
    'times': times,
    'weekdays': weekdays.toList()..sort(),
    'start': _key(start),
    'end': end == null ? null : _key(end!),
    'stock': stock,
    'stockAt': stockAt?.toUtc().toIso8601String(),
    'refillDays': refillDays,
    'notes': notes,
    'careIds': careIds,
    'asNeeded': asNeeded,
    'childId': ?childId,
    SyncRecord.visibilityKey: careIds.isEmpty ? null : careIds,
  };
}

/// How long the stock of a [Medication] lasts by its plan (#725): what the
/// reminder, the start page and the medication page go by.
class MedicationSupply {
  const MedicationSupply._({
    required this.left,
    this.missingOn,
    this.lowFrom,
    required this.low,
    this.untilEnd = false,
    this.days,
  });

  /// Units left.
  final double left;

  /// The day of the first dose it does not cover; null when it lasts until
  /// the plan ends, or nothing is planned.
  final DateTime? missingOn;

  /// The first day it lasts no longer than [Medication.refillDays] beyond.
  /// The same whether the doses of today are ticked off yet or not.
  final DateTime? lowFrom;

  /// Time to buy more.
  final bool low;

  /// Enough for all doses of a plan that ends.
  final bool untilEnd;

  /// Days it lasts, with today while a dose of today is open.
  final int? days;

  /// Whole days it lasts after [day]: 0 when it runs out that day, less
  /// when it does not even cover that one.
  int? daysAfter(DateTime day) =>
      missingOn == null ? null : daysBetween(day, missingOn!) - 1;
}

/// A dose taken (or skipped), in `Collections.medicationIntakes`, with the
/// plan's audience.
class MedicationIntake {
  const MedicationIntake({
    required this.id,
    required this.medicationId,
    required this.at,
    required this.byId,
    this.scheduled,
    this.skipped = false,
  });

  factory MedicationIntake.fromRecord(SyncRecord r) => MedicationIntake(
    id: r.id,
    medicationId: r.data['medicationId'] as String? ?? '',
    at:
        DateTime.tryParse(r.data['at'] as String? ?? '')?.toLocal() ??
        DateTime.fromMillisecondsSinceEpoch(r.updatedAt),
    byId: r.data['byId'] as String? ?? r.updatedBy ?? '',
    scheduled: DateTime.tryParse(
      r.data['scheduled'] as String? ?? '',
    )?.toLocal(),
    skipped: r.data['skipped'] as bool? ?? false,
  );

  final String id;
  final String medicationId;

  /// When it was taken (or marked skipped).
  final DateTime at;
  final String byId;

  /// The planned time; null for as-needed doses.
  final DateTime? scheduled;
  final bool skipped;

  Map<String, Object?> toData({List<String>? visibleTo}) => {
    'medicationId': medicationId,
    'at': at.toUtc().toIso8601String(),
    'byId': byId,
    'scheduled': scheduled?.toUtc().toIso8601String(),
    'skipped': skipped,
    SyncRecord.visibilityKey: visibleTo,
  };
}

String _two(int n) => n.toString().padLeft(2, '0');

String _key(DateTime d) => '${d.year}-${_two(d.month)}-${_two(d.day)}';

DateTime? _time(DateTime day, String hhmm) {
  final parts = hhmm.split(':');
  if (parts.length != 2) return null;
  final h = int.tryParse(parts[0]), m = int.tryParse(parts[1]);
  if (h == null || m == null || h > 23 || m > 59) return null;
  return DateTime(day.year, day.month, day.day, h, m);
}

DateTime? _day(Object? v) {
  if (v is! String) return null;
  final d = DateTime.tryParse(v);
  return d == null ? null : DateTime(d.year, d.month, d.day);
}
