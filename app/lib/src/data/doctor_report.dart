import 'package:famio_client/famio_client.dart';
import 'package:intl/intl.dart';

import '../l10n.dart';
import 'family_extras.dart';
import 'family_data.dart';
import 'health_logic.dart';
import 'kids_logic.dart';
import 'plain_text.dart';

// The report for the doctor (#342): what a child's log, medication plans and
// entries hold for a chosen period, counted by the family's days, and the
// same as text for the PDF. Famio lists and counts; it does not judge.

/// The parts a report may have, in their order.
enum ReportSection {
  info,
  fever,
  medication,
  symptoms,
  diapers,
  sleep,
  food,
  growth,
  checkups,
  notes;

  String get label => switch (this) {
    info => tr.reportSectionInfo,
    fever => tr.reportSectionFever,
    medication => tr.reportSectionMedication,
    symptoms => tr.reportSectionSymptoms,
    diapers => tr.reportSectionDiapers,
    sleep => tr.reportSectionSleep,
    food => tr.reportSectionFood,
    growth => tr.reportSectionGrowth,
    checkups => tr.reportSectionCheckups,
    notes => tr.reportSectionNotes,
  };
}

DateTime _date(DateTime t) => DateTime(t.year, t.month, t.day);

/// The days of a report: [first] to [last], both included, as dates of the
/// family's calendar (without a time of day). An entry belongs to the day
/// on which it starts in the family's time zone; a sleep or a walk counts
/// on every day with the part inside that day. The report thus starts at
/// the family's midnight before [first] and ends, excluded, at the one
/// after [last].
class ReportPeriod {
  ReportPeriod(DateTime first, DateTime last)
    : first = _date(last.isBefore(first) ? last : first),
      last = _date(last.isBefore(first) ? first : last);

  /// [days] days up to and including [today].
  ReportPeriod.lastDays(int days, DateTime today)
    : this(DateTime(today.year, today.month, today.day - (days - 1)), today);

  final DateTime first;
  final DateTime last;

  int get days => daysBetween(first, last) + 1;

  /// Every day, the first first.
  List<DateTime> get dates => [
    for (var i = 0; i < days; i++)
      DateTime(first.year, first.month, first.day + i),
  ];

  bool contains(DateTime date) =>
      !_date(date).isBefore(first) && !_date(date).isAfter(last);

  @override
  bool operator ==(Object other) =>
      other is ReportPeriod && other.first == first && other.last == last;

  @override
  int get hashCode => Object.hash(first, last);

  @override
  String toString() => 'ReportPeriod($first – $last)';
}

/// A temperature taken, at the family's time of day.
class ReportReading {
  const ReportReading(this.at, this.celsius);

  final DateTime at;
  final double celsius;
}

/// The temperatures of one day, in time order.
class FeverDay {
  const FeverDay(this.date, this.readings);

  final DateTime date;
  final List<ReportReading> readings;

  /// The highest of the day; of equal ones the first.
  ReportReading get highest =>
      readings.reduce((a, b) => b.celsius > a.celsius ? b : a);
}

/// A dose given: written into the log, or ticked off in a medication plan
/// of the child ([fromPlan]).
class ReportDose {
  const ReportDose({
    required this.at,
    required this.name,
    this.dose = '',
    this.note = '',
    this.fromPlan = false,
  });

  /// At the family's time of day.
  final DateTime at;
  final String name;
  final String dose;
  final String note;
  final bool fromPlan;
}

/// An entry of the log at the family's time of day ([at]).
class ReportEntry {
  const ReportEntry(this.at, this.log);

  final DateTime at;
  final ChildLog log;
}

/// The diapers of one day: [summary] counts them, the maps how the stool
/// looked (only where somebody said).
class DiaperDay {
  DiaperDay(this.summary);

  final DaySummary summary;
  final stools = <StoolKind, int>{};
  final colors = <StoolColor, int>{};
  final amounts = <StoolAmount, int>{};

  DateTime get date => summary.day;

  /// Watery stool (diarrhoea) or pale stool: set in bold, as the app counts
  /// the one and points to the stool colour card for the other.
  bool get marked => summary.diarrhea > 0 || (colors[StoolColor.pale] ?? 0) > 0;
}

/// A measurement; [before] for the latest one before the period, to
/// compare with.
class ReportMeasurement {
  const ReportMeasurement(this.entry, {this.before = false});

  final ChildEntry entry;
  final bool before;
}

/// Everything a report can show for [child] in [period]. Which parts the
/// PDF has is chosen when it is made ([shown]); [count] tells the sheet
/// how much each part holds.
class DoctorReport {
  const DoctorReport({
    required this.child,
    required this.period,
    required this.made,
    required this.counts,
    this.info,
    this.fever = const [],
    this.doses = const [],
    this.symptoms = const [],
    this.diapers = const [],
    this.sleep = const [],
    this.food = const [],
    this.growth = const [],
    this.checkups = const [],
    this.notes = const [],
    this.unfinished = const {},
  });

  final Child child;
  final ReportPeriod period;

  /// When the report was made, at the family's time of day.
  final DateTime made;

  /// How many entries each part has.
  final Map<ReportSection, int> counts;

  /// Allergies, conditions, regular medicines and blood group from the
  /// emergency page; null when none is filled in.
  final EmergencyInfo? info;

  /// Days with a temperature taken, the first first.
  final List<FeverDay> fever;

  /// In time order.
  final List<ReportDose> doses;
  final List<ReportEntry> symptoms;

  /// Days with diapers.
  final List<DiaperDay> diapers;

  /// Days with sleep.
  final List<DaySummary> sleep;

  /// Days with feedings or drinks.
  final List<DaySummary> food;

  /// The measurements of the period, the newest first, and then the one
  /// before it; empty without one in the period.
  final List<ReportMeasurement> growth;

  /// Check-ups and vaccinations done in the period, the first first.
  final List<ChildEntry> checkups;

  /// Entries with a note, except symptoms and doses (their tables show
  /// their notes), in time order.
  final List<ReportEntry> notes;

  /// Timers nobody stopped ([timerForgotten]) by the day they started on:
  /// they count no time, the tables say they did not end.
  final Map<DateTime, List<ReportEntry>> unfinished;

  /// The start times of the timers of [kind] that did not end on [day].
  List<DateTime> unfinishedOn(DateTime day, LogKind kind) => [
    for (final e in unfinished[day] ?? const <ReportEntry>[])
      if (e.log.kind == kind) e.at,
  ];

  int count(ReportSection section) => counts[section] ?? 0;

  /// The parts of [chosen] that have something, in the report's order.
  List<ReportSection> shown(Set<ReportSection> chosen) => [
    for (final s in ReportSection.values)
      if (chosen.contains(s) && count(s) > 0) s,
  ];

  bool isEmptyFor(Set<ReportSection> chosen) => shown(chosen).isEmpty;
}

/// Names written differently by different people: compared without case,
/// emoji and extra spaces.
String _key(String name) =>
    withoutEmoji(name).toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim();

/// Whether [plan] is for [child]: linked to it in the plan editor
/// ([Medication.childId]), or, written before the link (or by an older
/// app), for a person with exactly the child's full name. A first name
/// alone is no proof: a father "Max" is no son "Max Müller".
///
/// An older app keeps the link it does not know when it changes the
/// person: a link counts while the person still has the child's first
/// name (a changed surname of the child keeps it) or none.
bool medicationIsFor(Medication plan, Child child) {
  final person = _key(plan.personName);
  final name = _key(child.name);
  if (plan.childId case final id?) {
    return id == child.id &&
        (person.isEmpty || person.split(' ').first == name.split(' ').first);
  }
  return person.isNotEmpty && person == name;
}

/// A dose in the log and one ticked off in a plan within this time of each
/// other, of the same medicine, are one dose written down twice.
const sameDoseWithin = Duration(minutes: 30);

/// The report for [child] over [period] from its [logs], [entries]
/// (measurements, check-ups, vaccinations) and the medication [plans]
/// (only those for the child count, see [medicationIsFor]), with
/// [calendar] deciding where a day begins. Running sleeps count up to
/// [now]; a timer nobody stopped ([timerForgotten]) counts no time and is
/// marked as not ended (else a forgotten sleep counted 24 hours a day).
/// Only entries in the period are looked at, however long the log.
DoctorReport buildDoctorReport({
  required Child child,
  required List<ChildLog> logs,
  List<ChildEntry> entries = const [],
  List<({Medication plan, List<MedicationIntake> intakes})> plans = const [],
  required ReportPeriod period,
  required DateTime now,
  FamilyCalendar calendar = const FamilyCalendar(null),
}) {
  final from = calendar.day(period.first);
  final until = calendar.addDays(period.last, 1);
  DateTime local(DateTime t) => calendar.local(t);
  DateTime dayOf(DateTime t) => _date(local(t));
  bool inPeriod(DateTime t) => !t.isBefore(from) && t.isBefore(until);

  // The logs of the period: those starting in it, oldest first, and per day
  // all that reach into it (a night's sleep on both days).
  final starting = <ChildLog>[];
  final byDay = <DateTime, List<ChildLog>>{};
  // Forgotten timers by the day they started on.
  final unfinished = <DateTime, List<ReportEntry>>{};
  var sleeps = 0;
  for (final original in logs) {
    if (original.childId != child.id || !original.start.isBefore(until)) {
      continue;
    }
    // Counted as ended at its start: no time, on its first day only.
    final forgotten = timerForgotten(original, now);
    final l = forgotten ? original.copyWith(end: original.start) : original;
    var end = l.kind.timed ? (l.end ?? now) : l.start;
    if (end.isBefore(l.start)) end = l.start;
    final reaches = l.kind.timed && l.start != end
        ? end.isAfter(from)
        : !l.start.isBefore(from);
    if (!reaches) continue;
    if (inPeriod(l.start)) starting.add(l);
    if (forgotten && inPeriod(l.start)) {
      (unfinished[dayOf(l.start)] ??= []).add(
        ReportEntry(local(l.start), original),
      );
    }
    if (l.kind == LogKind.sleep) sleeps++;
    var day = dayOf(l.start.isBefore(from) ? from : l.start);
    // The last day it reaches, the end itself excluded.
    final lastDay = end.isAfter(until)
        ? period.last
        : dayOf(
            end == l.start
                ? end
                : end.subtract(const Duration(microseconds: 1)),
          );
    while (!day.isAfter(lastDay)) {
      (byDay[day] ??= []).add(l);
      day = DateTime(day.year, day.month, day.day + 1);
    }
  }
  starting.sort((a, b) => a.start.compareTo(b.start));

  // Fever: the readings by day.
  final readings = <DateTime, List<ReportReading>>{};
  for (final l in starting) {
    final t = l.temperatureC;
    if (l.kind != LogKind.temperature || t == null) continue;
    (readings[dayOf(l.start)] ??= []).add(ReportReading(local(l.start), t));
  }
  final fever = [
    for (final day in readings.keys.toList()..sort())
      FeverDay(day, readings[day]!),
  ];

  // Doses from the log, then those ticked off in the child's plans that
  // were not also written into the log.
  final logged = [
    for (final l in starting)
      if (l.kind == LogKind.medication) l,
  ];
  final fromLog = [
    for (final l in logged)
      ReportDose(
        at: local(l.start),
        name: l.medication.isEmpty ? tr.kidsLogMedication : l.medication,
        dose: l.dose,
        note: l.note,
      ),
  ];
  final matched = <int>{};
  final fromPlans = <(DateTime, ReportDose)>[];
  final intakes = [
    for (final p in plans)
      if (medicationIsFor(p.plan, child))
        for (final i in p.intakes)
          if (!i.skipped && i.medicationId == p.plan.id && inPeriod(i.at))
            (plan: p.plan, intake: i),
  ]..sort((a, b) => a.intake.at.compareTo(b.intake.at));
  for (final (:plan, :intake) in intakes) {
    int? same;
    Duration? closest;
    for (var i = 0; i < logged.length; i++) {
      if (matched.contains(i) ||
          _key(logged[i].medication) != _key(plan.name)) {
        continue;
      }
      final apart = logged[i].start.difference(intake.at).abs();
      if (apart <= sameDoseWithin && (closest == null || apart < closest)) {
        same = i;
        closest = apart;
      }
    }
    if (same != null) {
      matched.add(same);
      // The log's entry stays; without a dose it takes the plan's.
      final d = fromLog[same];
      if (d.dose.isEmpty && plan.dose.isNotEmpty) {
        fromLog[same] = ReportDose(
          at: d.at,
          name: d.name,
          dose: plan.dose,
          note: d.note,
        );
      }
      continue;
    }
    fromPlans.add((
      intake.at,
      ReportDose(
        at: local(intake.at),
        name: plan.name,
        dose: plan.dose,
        fromPlan: true,
      ),
    ));
  }
  final doses = [
    for (var i = 0; i < logged.length; i++) (logged[i].start, fromLog[i]),
    ...fromPlans,
  ]..sort((a, b) => a.$1.compareTo(b.$1));

  // Diapers, sleep, food: the day's totals as the log shows them, by the
  // family's days.
  final diapers = <DiaperDay>[];
  final sleep = <DaySummary>[];
  final food = <DaySummary>[];
  var feedings = 0;
  for (final day in period.dates) {
    final logsOfDay = byDay[day];
    if (logsOfDay == null) continue;
    final s = summarize(logsOfDay, day, now, calendar);
    final open = unfinished[day] ?? const <ReportEntry>[];
    if (s.diapers > 0) {
      final d = DiaperDay(s);
      for (final l in logsOfDay) {
        if (l.kind != LogKind.diaper || dayOf(l.start) != day) continue;
        if (l.stool case final k?) d.stools[k] = (d.stools[k] ?? 0) + 1;
        if (l.stoolColor case final c?) d.colors[c] = (d.colors[c] ?? 0) + 1;
        if (l.stoolAmount case final a?) {
          d.amounts[a] = (d.amounts[a] ?? 0) + 1;
        }
      }
      diapers.add(d);
    }
    if (s.sleep > Duration.zero ||
        open.any((e) => e.log.kind == LogKind.sleep)) {
      sleep.add(s);
    }
    if (s.feedings > 0 || s.drinks > 0) {
      food.add(s);
      feedings += s.feedings + s.drinks;
    }
  }

  // Growth: the period's measurements and the latest before it.
  final measured = [
    for (final e in entries)
      if (e.childId == child.id &&
          !e.planned &&
          !e.dateUnknown &&
          (e.heightCm != null ||
              e.weightKg != null ||
              e.headCm != null ||
              e.footCm != null))
        e,
  ]..sort((a, b) => b.date.compareTo(a.date));
  final inside = [
    for (final e in measured)
      if (period.contains(e.date)) e,
  ];
  final before = measured
      .where((e) => _date(e.date).isBefore(period.first))
      .firstOrNull;
  final growth = [
    for (final e in inside) ReportMeasurement(e),
    if (inside.isNotEmpty && before != null)
      ReportMeasurement(before, before: true),
  ];

  final checkups = [
    for (final e in entries)
      if (e.childId == child.id &&
          (e.kind == ChildEntryKind.checkup ||
              e.kind == ChildEntryKind.vaccination) &&
          !e.planned &&
          !e.dateUnknown &&
          period.contains(e.date))
        e,
  ]..sort((a, b) => a.date.compareTo(b.date));

  final symptoms = [
    for (final l in starting)
      if (l.kind == LogKind.symptom) ReportEntry(local(l.start), l),
  ];
  final notes = [
    for (final l in starting)
      if (l.note.trim().isNotEmpty &&
          l.kind != LogKind.symptom &&
          l.kind != LogKind.medication)
        ReportEntry(local(l.start), l),
  ];

  final e = child.emergency;
  final infoFields = [
    e.allergies,
    e.conditions,
    e.medications,
    e.bloodType,
  ].where((t) => t.trim().isNotEmpty).length;

  return DoctorReport(
    child: child,
    period: period,
    made: local(now),
    info: infoFields == 0 ? null : e,
    fever: fever,
    doses: [for (final (_, d) in doses) d],
    symptoms: symptoms,
    diapers: diapers,
    sleep: sleep,
    food: food,
    growth: growth,
    checkups: checkups,
    notes: notes,
    unfinished: unfinished,
    counts: {
      ReportSection.info: infoFields,
      ReportSection.fever: fever.fold(0, (n, d) => n + d.readings.length),
      ReportSection.medication: doses.length,
      ReportSection.symptoms: symptoms.length,
      ReportSection.diapers: diapers.fold(0, (n, d) => n + d.summary.diapers),
      ReportSection.sleep: sleeps,
      ReportSection.food: feedings,
      ReportSection.growth: inside.length,
      ReportSection.checkups: checkups.length,
      ReportSection.notes: notes.length,
    },
  );
}

/// The report for [child] from what [engine] holds: its log and entries,
/// and the plans for it with what was ticked off (only plans this member
/// sees, as everywhere).
DoctorReport doctorReportOf(
  SyncEngine engine,
  Child child,
  ReportPeriod period, {
  DateTime? now,
}) => buildDoctorReport(
  child: child,
  logs: engine.childLogs(child.id),
  entries: engine.childEntries(child.id),
  plans: [
    for (final m in engine.medications)
      if (medicationIsFor(m, child)) (plan: m, intakes: engine.intakes(m.id)),
  ],
  period: period,
  now: now ?? DateTime.now(),
  calendar: engine.calendar,
);

// --- as text ---------------------------------------------------------------

/// A piece of a cell's text; [strong] ones are set in bold.
typedef ReportSpan = ({String text, bool strong});

/// One cell of a table: its text, and maybe a [note] in small print under
/// it.
class ReportCell {
  ReportCell(String text, {bool strong = false, this.note = ''})
    : spans = [(text: text, strong: strong)];

  ReportCell.spans(this.spans, {this.note = ''});

  final List<ReportSpan> spans;
  final String note;

  String get text => spans.map((s) => s.text).join();
}

/// A part of the report: its heading, the titles of the columns (none for
/// a list of labels and values), their relative widths and the rows.
class ReportTable {
  const ReportTable({
    required this.section,
    required this.columns,
    required this.widths,
    required this.rows,
  });

  final ReportSection section;
  final List<String> columns;
  final List<double> widths;
  final List<List<ReportCell>> rows;

  String get title => section.label;
}

/// The report's texts in the app's language, ready for the PDF.
class ReportText {
  const ReportText({
    required this.title,
    required this.child,
    required this.about,
    required this.tables,
    required this.footer,
    required this.running,
  });

  /// "Bericht für den Arzt".
  final String title;

  /// The child's name.
  final String child;

  /// Age and birthday, the period, when it was made.
  final List<String> about;
  final List<ReportTable> tables;

  /// Under every page: made with Famio, no medical assessment.
  final String footer;

  /// At the top of the pages after the first: whose report and when.
  final String running;

  /// All texts, line by line (tests, a preview).
  String get plain => [
    title,
    child,
    ...about,
    for (final t in tables) ...[
      t.title,
      if (t.columns.isNotEmpty) t.columns.join(' | '),
      for (final row in t.rows)
        row
            .map((c) => c.note.isEmpty ? c.text : '${c.text} (${c.note})')
            .join(' | '),
    ],
    footer,
  ].join('\n');
}

/// Longer texts are cut: a table row must fit on a page.
String _cut(String text, [int max = 600]) {
  final plain = withoutEmoji(text).replaceAll(RegExp(r'\s+'), ' ').trim();
  return plain.length <= max ? plain : '${plain.substring(0, max).trim()} …';
}

String _times(int n) => '$n×';

/// "pee" as a column title: "Pee".
String _capital(String text) =>
    text.isEmpty ? text : text[0].toUpperCase() + text.substring(1);

/// The parts of [chosen] that [report] has, as text in the app's language.
ReportText reportText(DoctorReport report, Set<ReportSection> chosen) {
  final day = DateFormat.MEd(appLanguage);
  final date = DateFormat.yMd(appLanguage);
  final time = DateFormat.jm(appLanguage);
  String when(DateTime t) => '${day.format(t)}, ${time.format(t)}';
  final oneDecimal = NumberFormat('0.#', appLanguage);
  final twoDecimals = NumberFormat('0.##', appLanguage);
  String cm(double? v) => v == null ? '–' : '${oneDecimal.format(v)} cm';
  String kg(double? v) => v == null ? '–' : '${twoDecimals.format(v)} kg';
  String ml(int v) => '$v ml';
  String withAmount(int count, String? amount) {
    final text = [if (count > 0) _times(count), ?amount].join(' · ');
    return text.isEmpty ? '–' : text;
  }

  // Timers nobody stopped: "nicht beendet (Beginn 21:05)".
  String notEnded(List<DateTime> starts) => starts.isEmpty
      ? ''
      : tr.reportTimerNotEnded(starts.map(time.format).join(', '));

  final child = withoutEmoji(report.child.name);
  final period = report.period;
  final range = '${date.format(period.first)} – ${date.format(period.last)}';
  final tables = <ReportTable>[];
  for (final section in report.shown(chosen)) {
    tables.add(switch (section) {
      ReportSection.info => ReportTable(
        section: section,
        columns: const [],
        widths: const [1, 2.6],
        rows: [
          for (final (label, value) in [
            (tr.kidsAllergies, report.info!.allergies),
            (tr.kidsPreexisting, report.info!.conditions),
            (tr.kidsLongTermMedication, report.info!.medications),
            (tr.kidsBloodType, report.info!.bloodType),
          ])
            if (value.trim().isNotEmpty)
              [ReportCell(label, strong: true), ReportCell(_cut(value, 1000))],
        ],
      ),
      ReportSection.fever => ReportTable(
        section: section,
        columns: [tr.reportColDay, tr.reportColHighest, tr.reportColReadings],
        widths: const [1, 1.1, 3.4],
        rows: [
          for (final d in report.fever)
            [
              ReportCell(day.format(d.date)),
              ReportCell(
                '${celsiusLabel(d.highest.celsius)} '
                '(${time.format(d.highest.at)})',
              ),
              ReportCell(
                _cut(
                  d.readings
                      .map(
                        (r) =>
                            '${time.format(r.at)} ${celsiusLabel(r.celsius)}',
                      )
                      .join(' · '),
                  900,
                ),
              ),
            ],
        ],
      ),
      ReportSection.medication => ReportTable(
        section: section,
        columns: [
          tr.reportColTime,
          tr.kidsLogMedication,
          tr.reportColDose,
          tr.reportColNote,
        ],
        widths: const [1.3, 1.7, 1.2, 2],
        rows: [
          for (final d in report.doses)
            [
              ReportCell(when(d.at)),
              ReportCell(
                _cut(d.name, 120),
                note: d.fromPlan ? tr.reportFromPlan : '',
              ),
              ReportCell(_cut(d.dose, 120)),
              ReportCell(_cut(d.note)),
            ],
        ],
      ),
      ReportSection.symptoms => ReportTable(
        section: section,
        columns: [tr.reportColTime, tr.kidsLogSymptom, tr.reportColNote],
        widths: const [1.3, 2, 2.9],
        rows: [
          for (final e in report.symptoms)
            [
              ReportCell(when(e.at)),
              ReportCell(
                _cut(
                  e.log.symptom.isEmpty ? tr.kidsLogSymptom : e.log.symptom,
                  200,
                ),
              ),
              ReportCell(_cut(e.log.note)),
            ],
        ],
      ),
      ReportSection.diapers => ReportTable(
        section: section,
        columns: [
          tr.reportColDay,
          tr.reportColDiapers,
          _capital(DiaperKind.wet.label),
          _capital(DiaperKind.dirty.label),
          tr.reportColStool,
        ],
        widths: const [1, 0.8, 0.7, 0.8, 3.2],
        rows: [
          for (final d in report.diapers)
            [
              ReportCell(day.format(d.date)),
              ReportCell('${d.summary.diapers}'),
              ReportCell('${d.summary.wet}'),
              ReportCell('${d.summary.dirty}'),
              ReportCell.spans([
                for (final (i, (label, n, strong)) in [
                  for (final k in StoolKind.values)
                    if (d.stools[k] case final n?)
                      (k.label, n, k == StoolKind.watery),
                  for (final c in StoolColor.values)
                    if (d.colors[c] case final n?)
                      (c.label, n, c == StoolColor.pale),
                  for (final a in StoolAmount.values)
                    if (d.amounts[a] case final n?) (a.label, n, false),
                ].indexed) ...[
                  if (i > 0) (text: ' · ', strong: false),
                  (text: '$label ${_times(n)}', strong: strong),
                ],
              ]),
            ],
        ],
      ),
      ReportSection.sleep => ReportTable(
        section: section,
        columns: [tr.reportColDay, LogKind.sleep.label, tr.reportColSleeps],
        widths: const [1, 1.4, 1.4],
        rows: [
          for (final s in report.sleep)
            [
              ReportCell(day.format(s.day)),
              ReportCell(
                s.sleep > Duration.zero ? durationLabel(s.sleep) : '–',
                note: notEnded(report.unfinishedOn(s.day, LogKind.sleep)),
              ),
              ReportCell('${s.sleeps}'),
            ],
        ],
      ),
      ReportSection.food => ReportTable(
        section: section,
        columns: [
          tr.reportColDay,
          LogKind.breast.label,
          LogKind.bottle.label,
          LogKind.solids.label,
          tr.reportColDrinks,
        ],
        widths: const [1, 1.3, 1.3, 0.9, 1.3],
        rows: [
          for (final s in report.food)
            [
              ReportCell(day.format(s.day)),
              ReportCell(
                withAmount(
                  s.breastFeeds,
                  s.breast > Duration.zero ? durationLabel(s.breast) : null,
                ),
                note: notEnded(report.unfinishedOn(s.day, LogKind.breast)),
              ),
              ReportCell(
                withAmount(s.bottles, s.milkMl > 0 ? ml(s.milkMl) : null),
              ),
              ReportCell(withAmount(s.solids, null)),
              ReportCell(
                withAmount(s.drinks, s.drinkMl > 0 ? ml(s.drinkMl) : null),
              ),
            ],
        ],
      ),
      ReportSection.growth => ReportTable(
        section: section,
        columns: [
          tr.reportColDate,
          tr.reportColHeight,
          tr.reportColWeight,
          tr.reportColHead,
          tr.reportColFoot,
        ],
        widths: const [1.3, 1, 1, 1, 1],
        rows: [
          for (final m in report.growth)
            [
              ReportCell(
                date.format(m.entry.date),
                note: m.before ? tr.reportBeforePeriod : '',
              ),
              ReportCell(cm(m.entry.heightCm)),
              ReportCell(kg(m.entry.weightKg)),
              ReportCell(cm(m.entry.headCm)),
              ReportCell(cm(m.entry.footCm)),
            ],
        ],
      ),
      ReportSection.checkups => ReportTable(
        section: section,
        columns: [tr.reportColDate, tr.reportColEntry, tr.reportColNote],
        widths: const [1, 2.2, 2.6],
        rows: [
          for (final e in report.checkups)
            [
              ReportCell(date.format(e.date)),
              ReportCell(_cut(_checkupTitle(e), 200)),
              ReportCell(_cut(e.note)),
            ],
        ],
      ),
      ReportSection.notes => ReportTable(
        section: section,
        columns: [tr.reportColTime, tr.reportColEntry, tr.reportColNote],
        widths: const [1.3, 2, 2.9],
        rows: [
          for (final e in report.notes)
            [
              ReportCell(when(e.at)),
              ReportCell(
                _cut(
                  // Solid food's line is its note, shown beside it.
                  e.log.kind == LogKind.solids
                      ? LogKind.solids.label
                      : logText(e.log, report.made),
                  200,
                ),
              ),
              ReportCell(_cut(e.log.note)),
            ],
        ],
      ),
    });
  }
  return ReportText(
    title: tr.reportTitle,
    child: child,
    about: [
      tr.kidsAgeBornBorn2(
        ageLabel(report.child, report.made),
        date.format(report.child.birthDate),
      ),
      tr.reportPeriodLine(range, tr.reportDays(period.days)),
      tr.reportMadeOn(
        '${date.format(report.made)}, ${time.format(report.made)}',
      ),
    ],
    tables: tables,
    footer: tr.reportFooter,
    running: '$child · ${tr.reportTitle} · $range',
  );
}

String _checkupTitle(ChildEntry e) {
  if (e.kind == ChildEntryKind.vaccination) {
    final v = vaccinationById(e.refId);
    return v == null
        ? (e.title.isEmpty ? tr.kidsTabVaccinations : e.title)
        : tr.kidsVaccinationTitleDose(v.title, v.dose);
  }
  return checkupById(e.refId)?.title ??
      (e.title.isEmpty ? tr.kidsTabCheckups : e.title);
}

/// "Famio-Bericht-Mia-2026-12-02.pdf": the child's first name only, as far
/// as a file name may hold it, and the day it was made.
String reportFileName(Child child, DateTime made) {
  final first = withoutEmoji(child.name)
      .split(RegExp(r'\s+'))
      .first
      .replaceAll(RegExp(r'[\\/:*?"<>|.\x00-\x1F]'), '');
  final name = first.length > 30 ? first.substring(0, 30) : first;
  final day =
      '${made.year.toString().padLeft(4, '0')}-'
      '${made.month.toString().padLeft(2, '0')}-'
      '${made.day.toString().padLeft(2, '0')}';
  return '${['Famio', tr.reportFileWord, if (name.isNotEmpty) name, day].join('-')}.pdf';
}
