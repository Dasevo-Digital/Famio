import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:famio_client/famio_client.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../app_state.dart';
import '../data/family_data.dart';
import '../data/school_bag.dart';
import '../design/app_icons.dart';
import '../design/components.dart';
import '../design/palette.dart';
import '../format.dart';
import '../l10n.dart';
import '../widgets/data_builder.dart';
import '../widgets/day_scope.dart';
import '../widgets/dispose_with.dart';
import '../widgets/undo_delete.dart';

List<String> get _days => weekdaysShort(5);

/// What the timetable of a child depends on: holidays and appointments
/// change the day as well, not only the timetable itself.
const timetableCollections = {
  Collections.children,
  Collections.timetables,
  Collections.vacations,
  Collections.events,
  Collections.externalEvents,
  Collections.calendarSubscriptions,
};

/// Distinct friendly colors for up to twelve subjects.
const _subjectColors = [
  0xFF3587D6,
  0xFFE8703A,
  0xFF2A9D6E,
  0xFFDB4A7E,
  0xFF7B5BE0,
  0xFFE89B1A,
  0xFF1AA3A3,
  0xFFB07A3C,
  0xFF6E8F12,
  0xFFC2410C,
  0xFF0E7490,
  0xFF9D4EDD,
];

/// Colors by alphabetical position of the subject in the timetable, so
/// subjects only share a color beyond twelve.
Color subjectColor(Timetable t, String subject) {
  final subjects = {for (final l in t.lessons) l.subject.toLowerCase()}.toList()
    ..sort();
  final i = subjects.indexOf(subject.toLowerCase());
  return Color(_subjectColors[(i < 0 ? 0 : i) % _subjectColors.length]);
}

/// "Montag, 4. Januar".
String _dateLong(DateTime day) => DateFormat.MMMMEEEEd(appLanguage).format(day);

/// "4.1.".
String _dateShort(DateTime day) => DateFormat.Md(appLanguage).format(day);

/// Whether [day] is today or tomorrow, in words; else its date.
String schoolDayTitle(DateTime day) {
  final now = clock.now();
  return switch (DateUtils.dateOnly(
    day,
  ).difference(DateUtils.dateOnly(now)).inHours) {
    // A day has 23 or 25 hours when the clocks change.
    0 => tr.commonToday,
    > 0 && < 36 => tr.timetableForTomorrow,
    _ => tr.timetableForDay(_dateLong(day)),
  };
}

/// A child's school week; tap a cell to fill it in, for every week or for
/// that day only, and a weekday for a day off.
class TimetableView extends StatefulWidget {
  const TimetableView({super.key, required this.child});

  final Child child;

  @override
  State<TimetableView> createState() => _TimetableViewState();
}

/// A change to a timetable as it is when it is saved, not as it was when a
/// dialog opened: another device may have changed it meanwhile (#672).
typedef _Edit = Timetable Function(Timetable t);

/// The first day changes are kept for: Monday two weeks ago.
DateTime _oldest() {
  final now = clock.now();
  return DateTime(now.year, now.month, now.day - now.weekday + 1 - 14);
}

class _TimetableViewState extends State<TimetableView> with FollowsToday {
  Child get child => widget.child;

  @override
  DateTime get today => DateUtils.dateOnly(clock.now());

  /// The Monday shown first: this week's, at the weekend the next one's.
  DateTime get _firstMonday {
    final now = today;
    final monday = DateTime(now.year, now.month, now.day - now.weekday + 1);
    return now.weekday > DateTime.friday
        ? DateTime(monday.year, monday.month, monday.day + 7)
        : monday;
  }

  /// Shows the week [weeks] after the one shown.
  void _changeWeek(int weeks) {
    final first = picked ?? _firstMonday;
    final monday = DateTime(first.year, first.month, first.day + weeks * 7);
    pick(monday == _firstMonday ? null : monday);
  }

  /// Saves an edit of this child's timetable. Taken before a dialog opens:
  /// what is entered there counts even when a tapped notification has closed
  /// this page or shows a sibling's timetable meanwhile (#673).
  void Function(_Edit edit) _saver() {
    final engine = AppScope.engineOf(context);
    final id = child.id;
    return (edit) {
      // Deleted meanwhile, on another device.
      if (engine.child(id) == null) return;
      engine.saveTimetable(
        // What was different weeks ago is of no use any more.
        edit(
          engine.timetable(id) ?? Timetable(childId: id),
        ).withoutChangesBefore(_oldest()),
      );
    };
  }

  @override
  Widget build(BuildContext context) {
    final engine = AppScope.engineOf(context);
    final t = engine.timetable(child.id) ?? Timetable(childId: child.id);
    final theme = Theme.of(context);
    final c = FamioColors.of(context);
    final today = this.today;
    final tomorrow = DateTime(today.year, today.month, today.day + 1);
    final first = picked ?? _firstMonday;
    final week = [
      for (var d = 0; d < 5; d++)
        DateTime(first.year, first.month, first.day + d),
    ];
    final free = [for (final day in week) schoolFree(engine, day)];
    final off = [
      for (final (i, day) in week.indexed) free[i] != null || t.isOff(day),
    ];
    // Rows up to the last used period plus one free row.
    final used = [
      for (final l in t.lessons) l.period,
      for (final day in week)
        for (final l in t.lessonsOn(day)) l.period,
    ].fold<int>(-1, (m, p) => p > m ? p : m);
    final rows = (used + 2).clamp(6, t.periods.length);
    final reasons = {for (final r in free) ?r};
    return ListView(
      padding: EdgeInsets.only(top: 4, bottom: listBottomPadding(context)),
      children: [
        if (t.school.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 4),
            child: Text(t.school, style: theme.textTheme.titleSmall),
          ),
        _WeekBar(
          from: week.first,
          to: week.last,
          // What is entered for older weeks would not be kept.
          onPrevious: week.first.isAfter(_oldest())
              ? () => _changeWeek(-1)
              : null,
          onNext: () => _changeWeek(1),
          onNow: picked == null ? null : () => pick(null),
        ),
        const SizedBox(height: 4),
        Table(
          columnWidths: const {0: FixedColumnWidth(56)},
          defaultVerticalAlignment: TableCellVerticalAlignment.middle,
          children: [
            TableRow(
              children: [
                const SizedBox.shrink(),
                for (final (i, day) in week.indexed)
                  _DayHead(
                    day: day,
                    today: day == today,
                    off: off[i],
                    onTap: () => _editDay(t, day),
                  ),
              ],
            ),
            for (var p = 0; p < rows; p++)
              TableRow(
                children: [
                  InkWell(
                    onTap: () => _editPeriod(t, p),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Column(
                        children: [
                          Text('${p + 1}.', style: theme.textTheme.labelLarge),
                          Text(
                            t.periods[p].start,
                            style: theme.textTheme.labelSmall,
                          ),
                        ],
                      ),
                    ),
                  ),
                  for (final (i, day) in week.indexed)
                    // A row as tall as its tallest lesson (large text).
                    TableCell(
                      verticalAlignment:
                          TableCellVerticalAlignment.intrinsicHeight,
                      child: Padding(
                        padding: const EdgeInsets.all(2),
                        child: _Cell(
                          timetable: t,
                          lesson: t.lesson(day.weekday, p),
                          change: t.changeOn(day, p),
                          off: off[i],
                          place: tr.timetableLesson(_days[i], p + 1),
                          onTap: () => _editLesson(t, day, p),
                        ),
                      ),
                    ),
                ],
              ),
          ],
        ),
        if (reasons.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Row(
              children: [
                Icon(AppIcons.calendarX, size: 18, color: c.inkSoft),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '${tr.timetableNoSchool}: ${reasons.join(', ')}',
                    style: theme.textTheme.bodyMedium,
                  ),
                ),
              ],
            ),
          ),
        const SizedBox(height: 12),
        Text(tr.timetableTapSubjectEnterTap, style: theme.textTheme.bodySmall),
        const SizedBox(height: 16),
        DataBuilder(
          collections: timetableCollections,
          builder: (context, engine) =>
              switch (nextSchoolDay(engine, child, tomorrow)) {
                (final day, final bag) => Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: SoftCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          schoolDayTitle(day),
                          style: theme.textTheme.titleSmall,
                        ),
                        const SizedBox(height: 4),
                        Text(bag.summary),
                      ],
                    ),
                  ),
                ),
                null => const SizedBox.shrink(),
              },
        ),
        SoftCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                secondary: const Icon(AppIcons.backpack),
                title: Text(tr.timetableBagCheck),
                subtitle: Text(
                  t.bagCheck == null
                      ? tr.timetableBagCheckOff
                      : tr.timetableBagCheckOn(t.bagCheck!),
                ),
                value: t.bagCheck != null,
                onChanged: (on) => _saver()(
                  (t) => t.withBagCheck(on ? Timetable.defaultBagCheck : null),
                ),
              ),
              if (t.bagCheck != null)
                TextButton.icon(
                  icon: const Icon(AppIcons.clock),
                  label: Text(tr.timetableBagCheckTime),
                  onPressed: () => _editBagCheck(t),
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        _manage(engine, t),
      ],
    );
  }

  /// School and class, a sibling's timetable, a new school year.
  Widget _manage(SyncEngine engine, Timetable t) => SoftCard(
    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
    child: Column(
      children: [
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(AppIcons.pencilSimple),
          title: Text(tr.timetableSchoolClass),
          subtitle: Text(
            t.school.isEmpty ? tr.timetableSchoolClassHint : t.school,
          ),
          onTap: () => _editSchool(t),
        ),
        for (final other in engine.children)
          if (other.id != child.id)
            if (engine.timetable(other.id) case final from?
                when from.lessons.isNotEmpty)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(AppIcons.copy),
                title: Text(tr.timetableCopyFrom(other.name)),
                subtitle: Text(tr.timetableCopyHint),
                onTap: () => _copy(t, from, other),
              ),
        if (t.lessons.isNotEmpty)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(AppIcons.calendarBlank),
            title: Text(tr.timetableNewYear),
            subtitle: Text(tr.timetableNewYearHint),
            onTap: _newYear,
          ),
      ],
    ),
  );

  Future<bool> _ask(String title, String text, String action) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          scrollable: true,
          title: Text(title),
          content: Text(text),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(tr.commonCancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(action),
            ),
          ],
        ),
      ) ??
      false;

  Future<void> _copy(Timetable t, Timetable from, Child other) async {
    final save = _saver();
    if (t.lessons.isNotEmpty &&
        !await _ask(
          tr.timetableCopyFrom(other.name),
          tr.timetableCopyAsk(child.name),
          tr.commonApply,
        )) {
      return;
    }
    _withUndo(
      tr.timetableCopied(other.name),
      () => save(
        (t) => t.copyWith(
          periods: from.periods,
          lessons: from.lessons,
          bring: from.bring,
          teachers: from.teachers,
          changes: const [],
        ),
      ),
    );
  }

  /// Confirmed, so it happens; without the page there is no undo to offer.
  void _withUndo(String message, VoidCallback change) => mounted
      ? deleteWithUndo(
          context,
          collections: {Collections.timetables},
          message: message,
          delete: change,
        )
      : change();

  Future<void> _newYear() async {
    final save = _saver();
    if (!await _ask(
      tr.timetableNewYearAsk(child.name),
      tr.timetableNewYearHint,
      tr.settingsStorageClear,
    )) {
      return;
    }
    _withUndo(tr.timetableCleared, () => save((t) => t.cleared()));
  }

  Future<void> _editSchool(Timetable t) async {
    final save = _saver();
    final school = TextEditingController(text: t.school);
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => DisposeWith(
        controllers: [school],
        child: AlertDialog(
          scrollable: true,
          title: Text(tr.timetableSchoolClass),
          content: TextField(
            controller: school,
            autofocus: true,
            textCapitalization: TextCapitalization.words,
            decoration: InputDecoration(hintText: tr.timetableSchoolClassHint),
            onSubmitted: (_) => Navigator.pop(context, true),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(tr.commonCancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(tr.commonSave),
            ),
          ],
        ),
      ),
    );
    if (ok != true) return;
    final text = school.text.trim();
    save((t) => t.copyWith(school: text));
  }

  /// No lessons on [day], or lessons after all.
  Future<void> _editDay(Timetable t, DateTime day) async {
    final save = _saver();
    final isOff = t.isOff(day);
    if (!await _ask(
      _dateLong(day),
      isOff ? tr.timetableNoSchool : tr.timetableNoSchoolHint,
      isOff ? tr.timetableSchoolAgain : tr.timetableNoSchool,
    )) {
      return;
    }
    save(
      (t) => isOff
          ? t.withoutChange(day, null)
          : t.withChange(LessonChange(date: Timetable.dateKey(day))),
    );
  }

  Future<void> _editBagCheck(Timetable t) async {
    final save = _saver();
    final (hour, minute) =
        parseClock(t.bagCheck) ?? parseClock(Timetable.defaultBagCheck)!;
    final picked = await showTimePicker(
      context: context,
      helpText: tr.timetableBagCheck,
      initialTime: TimeOfDay(hour: hour, minute: minute),
    );
    if (picked == null) return;
    save(
      (t) => t.withBagCheck(
        '${picked.hour.toString().padLeft(2, '0')}:'
        '${picked.minute.toString().padLeft(2, '0')}',
      ),
    );
  }

  Future<void> _editLesson(Timetable t, DateTime day, int period) async {
    final save = _saver();
    final edit = await showDialog<_Edit>(
      context: context,
      builder: (_) => _LessonDialog(timetable: t, day: day, period: period),
    );
    if (edit != null) save(edit);
  }

  Future<void> _editPeriod(Timetable t, int p) async {
    final save = _saver();
    // Stays when this page is closed under the first picker.
    final root = Navigator.of(context, rootNavigator: true).context;
    TimeOfDay parse(String s) => TimeOfDay(
      hour: int.parse(s.split(':')[0]),
      minute: int.parse(s.split(':')[1]),
    );
    String fmt(TimeOfDay t) =>
        '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
    final start = await showTimePicker(
      context: context,
      helpText: tr.timetablePeriodPeriodStarts(p + 1),
      initialTime: parse(t.periods[p].start),
    );
    if (start == null || !root.mounted) return;
    final end = await showTimePicker(
      context: root,
      helpText: tr.timetablePeriodPeriodEnds(p + 1),
      initialTime: parse(t.periods[p].end),
    );
    if (end == null) return;
    save(
      (t) => t.copyWith(
        periods: [
          for (final (i, old) in t.periods.indexed)
            i == p ? Period(fmt(start), fmt(end)) : old,
        ],
      ),
    );
  }
}

/// "4. – 8. Jan." with the weeks before and after.
class _WeekBar extends StatelessWidget {
  const _WeekBar({
    required this.from,
    required this.to,
    required this.onPrevious,
    required this.onNext,
    required this.onNow,
  });

  final DateTime from;
  final DateTime to;

  /// Null: nothing older is kept.
  final VoidCallback? onPrevious;
  final VoidCallback onNext;

  /// Back to the current week; null while it is shown.
  final VoidCallback? onNow;

  @override
  Widget build(BuildContext context) {
    final format = DateFormat.MMMd(appLanguage);
    // The ring of the buttons reaches past them: the list would cut it off.
    const ring = EdgeInsets.all(3);
    return Row(
      children: [
        Padding(
          padding: ring,
          child: onPrevious == null
              ? const SizedBox.square(dimension: BubbleButton.minTarget)
              : BubbleButton(
                  icon: AppIcons.caretLeft,
                  tooltip: tr.timetablePreviousWeek,
                  onPressed: onPrevious,
                ),
        ),
        Expanded(
          child: Column(
            children: [
              Text(
                '${format.format(from)} – ${format.format(to)}',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.titleMedium,
              ),
              if (onNow != null)
                TextButton(onPressed: onNow, child: Text(tr.timetableThisWeek)),
            ],
          ),
        ),
        Padding(
          padding: ring,
          child: BubbleButton(
            icon: AppIcons.caretRight,
            tooltip: tr.timetableNextWeek,
            onPressed: onNext,
          ),
        ),
      ],
    );
  }
}

/// "Mo 4.1.", a tap marks the day as free.
class _DayHead extends StatelessWidget {
  const _DayHead({
    required this.day,
    required this.today,
    required this.off,
    required this.onTap,
  });

  final DateTime day;
  final bool today;
  final bool off;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = FamioColors.of(context);
    final theme = Theme.of(context);
    return Semantics(
      button: true,
      label: [
        tr.timetableDayAction(_dateLong(day)),
        if (off) tr.timetableNoSchool,
      ].join(', '),
      excludeSemantics: true,
      onTap: onTap,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                weekdayShort(day.weekday),
                textAlign: TextAlign.center,
                style: theme.textTheme.titleSmall?.copyWith(
                  color: today ? c.sectionText(FamioSection.timetable) : null,
                ),
              ),
              Text(
                off ? tr.timetableFree : _dateShort(day),
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall?.copyWith(color: c.inkSoft),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// One lesson: what takes place every week, or on that day only. Returns
/// what is changed as an [_Edit].
class _LessonDialog extends StatefulWidget {
  const _LessonDialog({
    required this.timetable,
    required this.day,
    required this.period,
  });

  final Timetable timetable;
  final DateTime day;
  final int period;

  @override
  State<_LessonDialog> createState() => _LessonDialogState();
}

class _LessonDialogState extends State<_LessonDialog> {
  Timetable get t => widget.timetable;
  late final Lesson? _lesson = t.lesson(widget.day.weekday, widget.period);
  late final LessonChange? _change = t.changeOn(widget.day, widget.period);

  /// What is entered counts for this day only.
  late var _once = _change != null;
  late var _cancelled = _change?.cancelled ?? false;

  // Every week.
  late final _subject = TextEditingController(text: _lesson?.subject);
  late final _room = TextEditingController(text: _lesson?.room);
  late final _teacher = TextEditingController(
    text: t.teachers[_lesson?.subject],
  );
  late final _bring = TextEditingController(text: t.bring[_lesson?.subject]);

  // What the two fields were last filled with: anything else was typed. Set
  // at the start, a `late` value would only be read after the typing.
  var _filledTeacher = '';
  var _filledBring = '';

  // Only on this day: what replaces the lesson, at first the lesson itself.
  late final _onceSubject = TextEditingController(
    text: _cancelled ? _lesson?.subject : _change?.subject ?? _lesson?.subject,
  );
  late final _onceRoom = TextEditingController(
    text: _cancelled ? _lesson?.room : _change?.room ?? _lesson?.room,
  );
  late final _note = TextEditingController(text: _change?.note);

  @override
  void initState() {
    super.initState();
    _filledTeacher = _teacher.text;
    _filledBring = _bring.text;
  }

  @override
  void dispose() {
    for (final c in [
      _subject,
      _room,
      _teacher,
      _bring,
      _onceSubject,
      _onceRoom,
      _note,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  /// Teacher and what to bring belong to the subject: a known one, chosen or
  /// typed, brings them along. What was [typed] into the fields stays.
  void _fill(String subject, {bool typed = false}) {
    if (!typed || _teacher.text == _filledTeacher) {
      _teacher.text = _filledTeacher = t.teachers[subject] ?? '';
    }
    if (!typed || _bring.text == _filledBring) {
      _bring.text = _filledBring = t.bring[subject] ?? '';
    }
  }

  /// Another subject takes them away again: "Sportabzeichen" kept what
  /// "Sport" had brought along on the way there, "Kunst" in its place the
  /// sports things (#704). Not so where only a slip of the pen is put right.
  void _subjectTyped(String text) {
    final typed = text.trim();
    final opened = _lesson?.subject ?? '';
    _fill(
      _known(typed) ?? (_corrects(opened, typed) ? opened : ''),
      typed: true,
    );
  }

  /// The subject of this timetable that [typed] means, whatever its case.
  String? _known(String typed) => t.lessons
      .map((l) => l.subject)
      .where((s) => s.toLowerCase() == typed.toLowerCase())
      .firstOrNull;

  /// "sport" is the "Sport" there is, no subject of its own.
  String _spelled(String typed) =>
      typed == typed.toLowerCase() ? _known(typed) ?? typed : typed;

  /// Whether [now] is [before] with a letter or two put right.
  static bool _corrects(String before, String now) {
    if (before.isEmpty || now.isEmpty) return false;
    final a = before.toLowerCase(), b = now.toLowerCase();
    var row = [for (var i = 0; i <= b.length; i++) i];
    for (var i = 1; i <= a.length; i++) {
      final next = [i];
      for (var j = 1; j <= b.length; j++) {
        next.add(
          [
            row[j] + 1,
            next[j - 1] + 1,
            row[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1),
          ].reduce(math.min),
        );
      }
      row = next;
    }
    return row.last <= math.max(1, a.length ~/ 3);
  }

  void _saveWeekly() {
    final subject = _spelled(_subject.text.trim());
    final room = _room.text;
    final bring = _bring.text.trim(), teacher = _teacher.text.trim();
    // Only what is different here: the rest may have changed on another
    // device since this dialog opened.
    final setBring = bring != (t.bring[subject] ?? '');
    final setTeacher = teacher != (t.teachers[subject] ?? '');
    Navigator.pop<_Edit>(context, (t) {
      final next = t.withLesson(
        widget.day.weekday,
        widget.period,
        subject,
        room,
      );
      if (subject.isEmpty) return next;
      final brought = setBring ? next.withBring(subject, bring) : next;
      return setTeacher ? brought.withTeacher(subject, teacher) : brought;
    });
  }

  void _saveOnce() {
    final subject = _spelled(_onceSubject.text.trim());
    final room = _onceRoom.text.trim();
    final note = _note.text.trim();
    final date = Timetable.dateKey(widget.day);
    final asUsual =
        subject == (_lesson?.subject ?? '') &&
        room == (_lesson?.room ?? '') &&
        note.isEmpty;
    final cancelled = _cancelled || (subject.isEmpty && _lesson != null);
    Navigator.pop<_Edit>(
      context,
      (t) => cancelled
          ? t.withChange(
              LessonChange(date: date, period: widget.period, note: note),
            )
          : asUsual || subject.isEmpty
          ? t.withoutChange(widget.day, widget.period)
          : t.withChange(
              LessonChange(
                date: date,
                period: widget.period,
                subject: subject,
                room: room,
                note: note,
              ),
            ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final subjects = {for (final l in t.lessons) l.subject}.toList()..sort();
    Widget chips(void Function(String subject) pick) => subjects.isEmpty
        ? const SizedBox.shrink()
        : Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final s in subjects)
                  ActionChip(
                    label: Text(s),
                    onPressed: () => setState(() => pick(s)),
                  ),
              ],
            ),
          );
    return AlertDialog(
      scrollable: true,
      title: Text(
        tr.timetableLesson(_days[widget.day.weekday - 1], widget.period + 1),
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              ChoiceChip(
                label: Text(tr.timetableEveryWeek),
                selected: !_once,
                onSelected: (_) => setState(() => _once = false),
              ),
              ChoiceChip(
                label: Text(tr.timetableOnlyOn(_dateShort(widget.day))),
                selected: _once,
                onSelected: (_) => setState(() => _once = true),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (!_once) ...[
            TextField(
              key: const ValueKey('weekly'),
              controller: _subject,
              autofocus: true,
              textCapitalization: TextCapitalization.words,
              onChanged: _subjectTyped,
              decoration: InputDecoration(labelText: tr.timetableSubject),
            ),
            chips((s) {
              _subject.text = s;
              _fill(s);
            }),
            const SizedBox(height: 8),
            TextField(
              controller: _room,
              decoration: InputDecoration(labelText: tr.timetableRoomOptional),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _teacher,
              textCapitalization: TextCapitalization.words,
              decoration: InputDecoration(labelText: tr.timetableTeacher),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _bring,
              decoration: InputDecoration(
                labelText: tr.timetableBring,
                hintText: tr.timetableBringHint,
              ),
            ),
          ] else ...[
            if (_lesson != null)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(tr.timetableCancelled),
                value: _cancelled,
                onChanged: (on) => setState(() => _cancelled = on),
              ),
            if (!_cancelled) ...[
              TextField(
                key: const ValueKey('once'),
                controller: _onceSubject,
                textCapitalization: TextCapitalization.words,
                decoration: InputDecoration(labelText: tr.timetableSubject),
              ),
              chips((s) => _onceSubject.text = s),
              const SizedBox(height: 8),
              TextField(
                controller: _onceRoom,
                decoration: InputDecoration(
                  labelText: tr.timetableRoomOptional,
                ),
              ),
              const SizedBox(height: 8),
            ],
            TextField(
              controller: _note,
              decoration: InputDecoration(
                labelText: tr.timetableNote,
                hintText: tr.timetableNoteHint,
              ),
            ),
          ],
        ],
      ),
      actions: [
        if (!_once && _lesson != null)
          TextButton(
            onPressed: () => Navigator.pop<_Edit>(
              context,
              (t) => t.withLesson(widget.day.weekday, widget.period, ''),
            ),
            child: Text(tr.settingsStorageClear),
          ),
        if (_once && _change != null)
          TextButton(
            onPressed: () => Navigator.pop<_Edit>(
              context,
              (t) => t.withoutChange(widget.day, widget.period),
            ),
            child: Text(tr.timetableTakeBack),
          ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr.commonCancel),
        ),
        FilledButton(
          onPressed: _once ? _saveOnce : _saveWeekly,
          child: Text(tr.commonSave),
        ),
      ],
    );
  }
}

class _Cell extends StatelessWidget {
  const _Cell({
    required this.timetable,
    required this.lesson,
    required this.change,
    required this.off,
    required this.place,
    required this.onTap,
  });

  final Timetable timetable;

  /// What takes place every week.
  final Lesson? lesson;

  /// What is different on this day.
  final LessonChange? change;

  /// No school that day.
  final bool off;

  /// "Mo, 1. Stunde", for screen readers.
  final String place;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = FamioColors.of(context);
    final text = Theme.of(context).textTheme;
    final change = this.change;
    final cancelled = change != null && change.cancelled && lesson != null;
    final subject = change != null && !change.cancelled
        ? change.subject
        : lesson?.subject;
    final room = change != null && !change.cancelled
        ? change.room
        : lesson?.room ?? '';
    // Nothing is taught: grey, the name stays readable.
    final quiet = subject == null || off || cancelled;
    final color = subject == null
        ? c.surfaceSoft
        : subjectColor(timetable, subject);
    final note = change?.note ?? '';
    // Whoever stands in is not in the timetable.
    final teacher = change == null ? timetable.teachers[subject] ?? '' : '';
    List<String> details({required bool wide}) {
      final all = [
        if (cancelled) tr.timetableCancelled,
        if (!cancelled && room.isNotEmpty) room,
        if (note.isNotEmpty) note,
      ];
      return wide
          ? [...all, if (teacher.isNotEmpty) teacher]
          : all.take(1).toList();
    }

    return Semantics(
      button: true,
      label: subject == null
          ? tr.timetablePlaceFree(place)
          : cancelled
          ? tr.timetablePlaceCancelled(place, subject)
          : change != null
          ? tr.timetablePlaceChanged(place)
          : place,
      child: Material(
        color: quiet ? c.surfaceSoft : color.withValues(alpha: 0.2),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          // Different on this day only.
          side: change == null || off
              ? BorderSide.none
              : BorderSide(color: c.strong(FamioSection.timetable), width: 2),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          // At least 52, taller when large text needs it.
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 52),
            child: Center(
              child: subject == null
                  ? Icon(AppIcons.plus, size: 16, color: c.inkSoft)
                  : Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 2),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          _Fitted(
                            subject,
                            style: text.labelMedium?.copyWith(
                              color: quiet ? c.inkSoft : null,
                              decoration: cancelled
                                  ? TextDecoration.lineThrough
                                  : null,
                            ),
                          ),
                          LayoutBuilder(
                            builder: (context, box) {
                              // A phone has room for one of them.
                              final more = details(wide: box.maxWidth >= 110);
                              return more.isEmpty
                                  ? const SizedBox.shrink()
                                  : _Fitted(
                                      more.join(' · '),
                                      style: text.labelSmall?.copyWith(
                                        color: quiet ? c.inkSoft : null,
                                      ),
                                    );
                            },
                          ),
                        ],
                      ),
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

/// One line that gets a little smaller rather than losing its end: on a
/// phone "Sachkunde" is wider than its cell. Only much longer names are cut.
class _Fitted extends StatelessWidget {
  const _Fitted(this.text, {required this.style});

  final String text;
  final TextStyle? style;

  static const _smallest = 0.72;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) => FittedBox(
      fit: BoxFit.scaleDown,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: box.maxWidth / _smallest),
        child: Text(
          text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: style,
        ),
      ),
    ),
  );
}
