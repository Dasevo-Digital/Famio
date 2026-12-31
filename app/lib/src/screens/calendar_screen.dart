import 'dart:async';
import 'package:famio_client/famio_client.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../design/app_icons.dart';

import '../app_state.dart';
import '../data/birthdays.dart';
import '../data/busy_times.dart';
import '../data/country.dart';
import '../data/holidays.dart';
import '../data/family_data.dart';
import '../data/family_extras.dart';
import '../data/phone_calendars.dart';
import '../data/week_plan.dart';
import '../design/components.dart';
import '../design/palette.dart';
import '../format.dart';
import '../platform/device_calendar.dart';
import '../widgets/data_builder.dart';
import '../widgets/member_avatar.dart';
import '../widgets/phone_calendars_section.dart';
import '../widgets/save_file.dart';
import '../widgets/sync_status_icon.dart';
import 'calendar_connect_screen.dart';
import 'deferred_sections.dart';
import 'event_editor.dart';
import '../widgets/assignment_confirmation.dart';
import 'event_import_screen.dart';
import '../l10n.dart';
import 'free_time_screen.dart';

/// Month grid plus the agenda of the selected day; side by side when wide.
class CalendarScreen extends StatefulWidget {
  const CalendarScreen({super.key});

  /// A day to show, e.g. from a tapped notification (#385): the calendar
  /// takes it when it is on screen or comes there.
  static final requestedDay = ValueNotifier<DateTime?>(null);

  @override
  State<CalendarScreen> createState() => _CalendarScreenState();
}

class _CalendarScreenState extends State<CalendarScreen> {
  late DateTime _selected;
  late DateTime _month = DateTime(_selected.year, _selected.month);
  StreamSubscription<Set<String>>? _zoneChanges;
  var _followsToday = true;

  void _today() {
    _selected = DateUtils.dateOnly(AppScope.engineOf(context).calendar.today());
    _month = DateTime(_selected.year, _selected.month);
  }

  @override
  void initState() {
    super.initState();
    final engine = AppScope.read(context).engine!;
    _selected = DateUtils.dateOnly(engine.calendar.today());
    _takeRequested();
    CalendarScreen.requestedDay.addListener(_requested);
    var zone = engine.familyTimeZone;
    _zoneChanges = engine.changes.listen((_) {
      if (zone == engine.familyTimeZone) return;
      zone = engine.familyTimeZone;
      if (mounted && _followsToday) setState(_today);
    });
  }

  @override
  void dispose() {
    CalendarScreen.requestedDay.removeListener(_requested);
    _zoneChanges?.cancel();
    super.dispose();
  }

  void _requested() {
    if (mounted && CalendarScreen.requestedDay.value != null) {
      setState(_takeRequested);
    }
  }

  void _takeRequested() {
    final day = CalendarScreen.requestedDay.value;
    if (day == null) return;
    CalendarScreen.requestedDay.value = null;
    _followsToday = false;
    _selected = DateUtils.dateOnly(day);
    _month = DateTime(_selected.year, _selected.month);
  }

  void _changeMonth(int delta) => setState(() {
    _followsToday = false;
    _month = DateTime(_month.year, _month.month + delta);
    final lastDay = DateUtils.getDaysInMonth(_month.year, _month.month);
    _selected = DateTime(
      _month.year,
      _month.month,
      _selected.day.clamp(1, lastDay),
    );
  });

  void _select(DateTime day) => setState(() {
    _followsToday = false;
    _selected = day;
    _month = DateTime(day.year, day.month);
  });

  var _printing = false;

  /// Asks for the week (this, the next or the selected day's) and saves
  /// its plan as a PDF to print.
  Future<void> _printWeekPlan() async {
    final engine = AppScope.engineOf(context);
    final messenger = ScaffoldMessenger.of(context);
    final thisWeek = weekPlanMonday(engine.calendar.today());
    final nextWeek = DateTime(thisWeek.year, thisWeek.month, thisWeek.day + 7);
    final selectedWeek = weekPlanMonday(_selected);
    String range(DateTime monday) =>
        '${DateFormat.MMMd(appLanguage).format(monday)} – '
        '${DateFormat.MMMd(appLanguage).format(DateTime(monday.year, monday.month, monday.day + 6))}';
    final monday = await showModalBottomSheet<DateTime>(
      context: context,
      useRootNavigator: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text(tr.weekPlanWhichWeek),
              subtitle: Text(tr.weekPlanWhichWeekHint),
            ),
            for (final (week, label) in [
              (thisWeek, tr.weekPlanThisWeekOption),
              (nextWeek, tr.weekPlanNextWeekOption),
              if (selectedWeek != thisWeek && selectedWeek != nextWeek)
                (selectedWeek, tr.weekPlanSelectedWeek),
            ])
              ListTile(
                leading: const Icon(AppIcons.printer),
                title: Text(label),
                subtitle: Text(range(week)),
                onTap: () => Navigator.pop(context, week),
              ),
          ],
        ),
      ),
    );
    if (monday == null || !mounted) return;
    setState(() => _printing = true);
    try {
      final bytes = await weekPlanPdf(buildWeekPlan(engine, monday));
      final saved = await saveBytes(
        dialogTitle: tr.weekPlanPrint,
        fileName: 'famio-plan-${dayKey(monday)}.pdf',
        bytes: bytes,
        mimeType: 'application/pdf',
      );
      messenger.showSnackBar(
        SnackBar(content: Text(saved ? tr.weekPlanSaved : tr.weekPlanNotSaved)),
      );
    } on Object {
      // In the browser offline, the PDF part could not be fetched.
      messenger.showSnackBar(SnackBar(content: Text(tr.weekPlanFailed)));
    } finally {
      if (mounted) setState(() => _printing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = FamioColors.of(context);
    // Guests read the calendar; appointments are entered by the family.
    final guest = AppScope.engineOf(context).iAmGuest;
    return SectionPage(
      section: FamioSection.calendar,
      title: tr.sectionCalendar,
      subtitle: DateFormat.MMMMEEEEd(appLanguage).format(_selected),
      actions: [
        if (!guest)
          BubbleButton(
            icon: AppIcons.scanBarcode,
            tooltip: tr.calendarRecognizeEventsPhotoText,
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const EventImportScreen(),
              ),
            ),
          ),
        BubbleButton(
          icon: AppIcons.calendarSearch,
          tooltip: tr.freeTimeTitle,
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => const FreeTimeScreen()),
          ),
        ),
        BubbleButton(
          icon: AppIcons.printer,
          tooltip: tr.weekPlanPrint,
          onPressed: _printing ? null : _printWeekPlan,
        ),
        // Calendars of other apps go through the server (#635); only this
        // device's own ones do not need it (#691).
        if (!AppScope.of(context).localMode || DeviceCalendar.supported)
          BubbleButton(
            icon: AppIcons.arrowsLeftRight,
            tooltip: AppScope.of(context).localMode
                ? phoneCalendarsTitle(context)
                : tr.calendarConnectGoogleAppleCalendar,
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const CalendarConnectScreen(),
              ),
            ),
          ),
        BubbleButton(
          icon: AppIcons.calendarDot,
          tooltip: tr.commonToday,
          onPressed: () => setState(() {
            _followsToday = true;
            _today();
          }),
        ),
        const SyncStatusIcon(),
      ],
      floating: guest
          ? null
          : AddButton(
              color: c.strong(FamioSection.calendar),
              tooltip: tr.eventNewEvent,
              onPressed: () => showEventEditor(context, day: _selected),
            ),
      body: DataBuilder(
        collections: const {
          Collections.events,
          Collections.externalEvents,
          Collections.calendarSubscriptions,
          Collections.children,
          Collections.contacts,
          Collections.externalBirthdays,
          Collections.busyTimes,
          'members',
        },
        builder: (context, engine) => _WithPhoneCalendars(
          builder: (context, constraints, phone) {
            final wide = constraints.maxWidth >= 840;
            final gridStart = _gridStart(_month);
            final gridEnd = DateTime(
              gridStart.year,
              gridStart.month,
              gridStart.day + 42,
            );
            final own = engine.occurrencesForDays(gridStart, gridEnd);
            // Without a server: the device's own calendars, read only.
            final others = [
              for (final e in phone.events)
                ...e.occurrencesBetween(gridStart, gridEnd),
            ];
            final occurrences = others.isEmpty
                ? own
                : ([...own, ...others]
                    ..sort((a, b) => a.start.compareTo(b.start)));
            final byDay = _groupByDay(occurrences);

            final grid = SoftCard(
              padding: const EdgeInsets.all(10),
              child: _MonthGrid(
                month: _month,
                selected: _selected,
                byDay: byDay,
                detailed: wide,
                engine: engine,
                onSelect: _select,
                onChangeMonth: _changeMonth,
              ),
            );
            final agenda = _DayAgenda(
              day: _selected,
              occurrences: byDay[_selected] ?? const [],
              busy: engine.busyOn(_selected),
              calendarsNote: phone.refused
                  ? (engine.local
                        ? tr.phoneCalendarsRefusedText
                        : tr.phoneCalendarsRefusedFamily)
                  : phone.missing.isNotEmpty
                  ? tr.phoneCalendarsMissing(phone.missing.join(', '))
                  : null,
              engine: engine,
            );

            if (wide) {
              return Padding(
                padding: const EdgeInsets.only(bottom: 20),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(child: grid),
                    const SizedBox(width: 16),
                    SizedBox(
                      width: 360,
                      child: SoftCard(padding: EdgeInsets.zero, child: agenda),
                    ),
                  ],
                ),
              );
            }
            return Column(
              children: [
                SizedBox(height: 52.0 * 6 + 84, child: grid),
                Expanded(child: agenda),
              ],
            );
          },
        ),
      ),
    );
  }

  /// Monday on or before the first of [month].
  static DateTime _gridStart(DateTime month) =>
      DateTime(month.year, month.month, 1 - (month.weekday - 1));

  /// Maps each day to the occurrences touching it (multi-day ones repeat).
  static Map<DateTime, List<Occurrence>> _groupByDay(List<Occurrence> all) {
    final map = <DateTime, List<Occurrence>>{};
    for (final o in all) {
      var day = DateUtils.dateOnly(o.start);
      // End is exclusive; a timed event ending at midnight stays on its day.
      final last = o.end.isAfter(o.start)
          ? DateUtils.dateOnly(o.end.subtract(const Duration(milliseconds: 1)))
          : day;
      while (!day.isAfter(last)) {
        map.putIfAbsent(day, () => []).add(o);
        day = DateTime(day.year, day.month, day.day + 1);
      }
    }
    return map;
  }
}

/// The space for the calendar and what this device's calendars add to it
/// (#691).
class _WithPhoneCalendars extends StatelessWidget {
  const _WithPhoneCalendars({required this.builder});

  final Widget Function(
    BuildContext context,
    BoxConstraints constraints,
    PhoneCalendars phone,
  )
  builder;

  @override
  Widget build(BuildContext context) {
    final phone = AppScope.of(context).phoneCalendars;
    return ListenableBuilder(
      listenable: phone,
      builder: (context, _) => LayoutBuilder(
        builder: (context, constraints) => builder(context, constraints, phone),
      ),
    );
  }
}

Color eventColor(BuildContext context, SyncEngine engine, CalendarEvent e) {
  // Not Famio's: quieter than the family's own appointments.
  if (DeviceCalendar.isSource(e.sourceId)) {
    return Theme.of(context).colorScheme.outline;
  }
  // Like the school holiday calendars German families subscribe to.
  if (isSchoolHolidaySource(e.sourceId)) return const Color(0xFF5B8DEF);
  if (isHolidaySource(e.sourceId)) return const Color(0xFF7A8796);
  if (isBirthdaySource(e.sourceId)) {
    final color = engine.birthdayOf(e.sourceId)?.color;
    return color == null ? const Color(0xFFE89B1A) : Color(color);
  }
  if (e.sourceId != null) {
    final color = engine.calendarSubscription(e.sourceId)?.color;
    return color == null
        ? Theme.of(context).colorScheme.tertiary
        : Color(color);
  }
  final member = e.memberIds.isEmpty ? null : engine.member(e.memberIds.first);
  return member?.color != null
      ? Color(member!.color!)
      : Theme.of(context).colorScheme.primary;
}

class _MonthGrid extends StatelessWidget {
  const _MonthGrid({
    required this.month,
    required this.selected,
    required this.byDay,
    required this.detailed,
    required this.engine,
    required this.onSelect,
    required this.onChangeMonth,
  });

  final DateTime month;
  final DateTime selected;
  final Map<DateTime, List<Occurrence>> byDay;

  /// Show event titles in the cells (wide screens) instead of dots.
  final bool detailed;
  final SyncEngine engine;
  final ValueChanged<DateTime> onSelect;
  final ValueChanged<int> onChangeMonth;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final start = _CalendarScreenState._gridStart(month);
    // The family's today, as "Heute" picks it: the device may be in
    // another zone (and on another date).
    final today = DateUtils.dateOnly(engine.calendar.today());
    final weekdays = [
      for (var i = 0; i < 7; i++)
        DateFormat.E(
          appLanguage,
        ).format(DateTime(2024, 1, 1 + i)), // 1.1.24 = Mo
    ];

    return GestureDetector(
      onHorizontalDragEnd: (details) {
        final v = details.primaryVelocity ?? 0;
        if (v.abs() > 200) onChangeMonth(v < 0 ? 1 : -1);
      },
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(
              children: [
                IconButton(
                  icon: const Icon(AppIcons.caretLeft),
                  tooltip: tr.budgetPreviousMonth,
                  onPressed: () => onChangeMonth(-1),
                ),
                Expanded(
                  child: Text(
                    DateFormat.yMMMM(appLanguage).format(month),
                    textAlign: TextAlign.center,
                    style: theme.textTheme.titleMedium,
                  ),
                ),
                IconButton(
                  icon: const Icon(AppIcons.caretRight),
                  tooltip: tr.budgetNextMonth,
                  onPressed: () => onChangeMonth(1),
                ),
              ],
            ),
          ),
          Row(
            children: [
              for (final w in weekdays)
                Expanded(
                  child: Text(
                    w,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.outline,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 4),
          Expanded(
            child: Column(
              children: [
                for (var week = 0; week < 6; week++)
                  Expanded(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (var d = 0; d < 7; d++)
                          Expanded(
                            child: _DayCell(
                              day: DateTime(
                                start.year,
                                start.month,
                                start.day + week * 7 + d,
                              ),
                              month: month,
                              today: today,
                              selected: selected,
                              occurrences:
                                  byDay[DateTime(
                                    start.year,
                                    start.month,
                                    start.day + week * 7 + d,
                                  )] ??
                                  const [],
                              detailed: detailed,
                              engine: engine,
                              onTap: onSelect,
                            ),
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _DayCell extends StatelessWidget {
  const _DayCell({
    required this.day,
    required this.month,
    required this.today,
    required this.selected,
    required this.occurrences,
    required this.detailed,
    required this.engine,
    required this.onTap,
  });

  final DateTime day;
  final DateTime month;

  /// The family's today (see [FamilyCalendar.today]).
  final DateTime today;
  final DateTime selected;
  final List<Occurrence> occurrences;
  final bool detailed;
  final SyncEngine engine;
  final ValueChanged<DateTime> onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isToday = DateUtils.isSameDay(day, today);
    final isSelected = day == selected;
    final inMonth = day.month == month.month;
    const maxShown = 3;
    // The number alone says nothing to a screen reader (#661).
    final label = [
      DateFormat.MMMMEEEEd(appLanguage).format(day),
      if (isToday) tr.commonTodayLower,
      tr.calendarDayEvents(occurrences.length),
    ].join(', ');

    final number = Container(
      width: 26,
      height: 26,
      alignment: Alignment.center,
      decoration: isToday
          ? BoxDecoration(color: scheme.primary, shape: BoxShape.circle)
          : null,
      child: Text(
        '${day.day}',
        style: TextStyle(
          fontSize: 13,
          fontWeight: isToday ? FontWeight.bold : null,
          color: isToday
              ? scheme.onPrimary
              : inMonth
              ? scheme.onSurface
              : scheme.outline,
        ),
      ),
    );

    // The month grid has fixed cells; its numbers grow only a little with
    // large text (the agenda below shows everything at full size).
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.3,
      child: Padding(
        padding: const EdgeInsets.all(1.5),
        child: Semantics(
          container: true,
          button: true,
          selected: isSelected,
          label: label,
          child: Material(
            color: isSelected ? scheme.primaryContainer : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => onTap(day),
              child: Padding(
                padding: const EdgeInsets.all(3),
                child: detailed
                    // The titles are read after the label, which already
                    // says the date and how many there are.
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          ExcludeSemantics(child: number),
                          for (final o in occurrences.take(maxShown))
                            _CellLabel(occurrence: o, engine: engine),
                          if (occurrences.length > maxShown)
                            ExcludeSemantics(
                              child: Text(
                                '+${occurrences.length - maxShown}',
                                style: Theme.of(context).textTheme.labelSmall,
                              ),
                            ),
                        ],
                      )
                    // Squeezed cells (large text, low windows) shrink their
                    // number and dots instead of overflowing.
                    : FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.topCenter,
                        child: Column(
                          children: [
                            ExcludeSemantics(child: number),
                            const SizedBox(height: 3),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                for (final o in occurrences.take(maxShown))
                                  Container(
                                    width: 6,
                                    height: 6,
                                    margin: const EdgeInsets.symmetric(
                                      horizontal: 1,
                                    ),
                                    decoration: BoxDecoration(
                                      color: eventColor(
                                        context,
                                        engine,
                                        o.event,
                                      ),
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _CellLabel extends StatelessWidget {
  const _CellLabel({required this.occurrence, required this.engine});

  final Occurrence occurrence;
  final SyncEngine engine;

  @override
  Widget build(BuildContext context) {
    final color = eventColor(context, engine, occurrence.event);
    final e = occurrence.event;
    return Container(
      margin: const EdgeInsets.only(top: 2),
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
      width: double.infinity,
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.18),
        border: Border(left: BorderSide(color: color, width: 3)),
        borderRadius: BorderRadius.circular(3),
      ),
      child: Text(
        e.allDay ? e.title : '${timeLabel(occurrence.start)} ${e.title}',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: Theme.of(context).textTheme.labelSmall,
      ),
    );
  }
}

class _DayAgenda extends StatelessWidget {
  const _DayAgenda({
    required this.day,
    required this.occurrences,
    required this.busy,
    required this.calendarsNote,
    required this.engine,
  });

  final DateTime day;
  final List<Occurrence> occurrences;

  /// Who is busy by their phone's calendars (#691): one quiet line per
  /// person below the appointments. The month above shows nothing of it, or
  /// every working day would look full.
  final List<BusyDay> busy;

  /// Famio may no longer read this device's calendars.
  final String? calendarsNote;
  final SyncEngine engine;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListView(
      padding: EdgeInsets.only(bottom: listBottomPadding(context)),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: Text(
            DateFormat.MMMMEEEEd(appLanguage).format(day),
            style: theme.textTheme.titleMedium,
          ),
        ),
        if (occurrences.isEmpty)
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              tr.calendarNoEvents,
              style: TextStyle(color: theme.colorScheme.outline),
            ),
          ),
        for (final o in occurrences)
          _OccurrenceTile(o, day: day, engine: engine),
        for (final b in busy) _BusyTile(b, day: day, engine: engine),
        if (calendarsNote case final note?)
          ListTile(
            leading: Icon(
              AppIcons.warningCircle,
              color: theme.colorScheme.error,
            ),
            title: Text(note, style: theme.textTheme.bodySmall),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const CalendarConnectScreen(),
              ),
            ),
          ),
      ],
    );
  }
}

/// "Papa: Belegt" with the times: known are only these, so a tap explains
/// instead of opening an appointment.
class _BusyTile extends StatelessWidget {
  const _BusyTile(this.busy, {required this.day, required this.engine});

  final BusyDay busy;
  final DateTime day;
  final SyncEngine engine;

  bool get _own => busy.memberId == engine.memberId;

  String get _name => engine.member(busy.memberId)?.name ?? '';

  String get _title => _own ? tr.busyTimesYou : tr.busyTimesOf(_name);

  String get _times => busy.allDay
      ? tr.commonAllDayLower
      : [
          for (final t in busy.times)
            '${timeLabel(t.start)} – ${timeLabel(t.end)}',
        ].join(', ');

  Future<void> _explain(BuildContext context) => showModalBottomSheet<void>(
    context: context,
    // Above the floating navigation bar.
    useRootNavigator: true,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (context) => SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(_title, style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 8),
            Text('${dayLabel(day)}, $_times'),
            const SizedBox(height: 12),
            Text(_own ? tr.busyTimesExplainYou : tr.busyTimesExplain(_name)),
            const SizedBox(height: 12),
            Text(
              tr.busyTimesAsOf(dateTimeLabel(busy.readAt)),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final member = engine.member(busy.memberId);
    final quiet = theme.textTheme.bodySmall;
    return InkWell(
      onTap: () => _explain(context),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Row(
            children: [
              // Below the times of the appointments, not among them.
              const SizedBox(width: 64),
              Icon(AppIcons.clock, size: 16, color: theme.colorScheme.outline),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(_title, style: quiet),
                    Text(_times, style: quiet),
                  ],
                ),
              ),
              if (member != null) MemberAvatar(member, radius: 11),
            ],
          ),
        ),
      ),
    );
  }
}

/// Opens a calendar entry in the editor or its read-only imported view.
Future<void> showCalendarOccurrence(
  BuildContext context,
  SyncEngine engine,
  Occurrence occurrence,
) async {
  if (occurrence.event.sourceId == null) {
    await showEventEditor(context, occurrence: occurrence);
    return;
  }

  final e = occurrence.event;
  final source = engine.calendarSubscription(e.sourceId);
  final when = e.allDay
      ? dayLabel(occurrence.start)
      : '${dateTimeLabel(occurrence.start)} – ${timeLabel(occurrence.end)}';
  await showModalBottomSheet<void>(
    context: context,
    // Above the floating navigation bar.
    useRootNavigator: true,
    showDragHandle: true,
    builder: (context) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(e.title, style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 8),
            Text(when),
            if (e.location.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(e.location),
            ],
            if (e.notes.isNotEmpty) ...[
              const SizedBox(height: 12),
              SelectableText(e.notes),
            ],
            const SizedBox(height: 16),
            Row(
              children: [
                Icon(
                  isBirthdaySource(e.sourceId)
                      ? AppIcons.cake
                      : DeviceCalendar.isSource(e.sourceId)
                      ? AppIcons.smartphone
                      : AppIcons.cloudArrowDown,
                  size: 18,
                  color: eventColor(context, engine, e),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    DeviceCalendar.isSource(e.sourceId)
                        ? tr.phoneCalendarsEventReadOnly
                        : isHolidaySource(e.sourceId)
                        ? familyCountry == FamilyCountry.ch
                              ? tr.calendarAdminsSetCanton
                              : tr.calendarAdminsSetFederalState
                        : isBirthdaySource(e.sourceId)
                        ? tr.calendarWhatChangeProfileChild(
                            engine
                                    .birthdayOf(e.sourceId)
                                    ?.headline(occurrence.start) ??
                                tr.commonBirthday,
                          )
                        : FamilyData.isCalDavSource(e.sourceId)
                        ? tr.calendarConnectedCalendarReadOnly
                        : tr.calendarSourceReadOnlyMake(
                            source?.name ?? tr.calendarSubscription,
                          ),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}

class _OccurrenceTile extends StatelessWidget {
  const _OccurrenceTile(
    this.occurrence, {
    required this.day,
    required this.engine,
  });

  final Occurrence occurrence;
  final DateTime day;
  final SyncEngine engine;

  String _timeText() {
    final e = occurrence.event;
    if (e.allDay) return tr.commonAllDayLower;
    final startsToday = DateUtils.isSameDay(occurrence.start, day);
    final endsToday = DateUtils.isSameDay(occurrence.end, day);
    final from = startsToday ? timeLabel(occurrence.start) : '…';
    final to = endsToday || occurrence.end == occurrence.start
        ? timeLabel(occurrence.end)
        : '…';
    return occurrence.end == occurrence.start ? from : '$from\n$to';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final e = occurrence.event;
    final color = eventColor(context, engine, e);
    final members = [for (final id in e.memberIds) ?engine.member(id)];
    final details = [
      ?engine.liftsLabel(e),
      if (e.location.isNotEmpty) e.location,
      if (e.notes.isNotEmpty) e.notes.split('\n').first,
    ].join(' · ');

    return InkWell(
      onTap: () => showCalendarOccurrence(context, engine, occurrence),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Row(
          children: [
            SizedBox(
              width: 64,
              child: Text(_timeText(), style: theme.textTheme.bodySmall),
            ),
            Container(
              width: 4,
              height: 40,
              decoration: BoxDecoration(
                color: color,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          e.title,
                          style: theme.textTheme.bodyLarge,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (e.recurrence != null && !isBirthdaySource(e.sourceId))
                        Padding(
                          padding: const EdgeInsets.only(left: 6),
                          child: Icon(
                            AppIcons.repeat,
                            size: 14,
                            color: theme.colorScheme.outline,
                          ),
                        ),
                      if (e.reminders.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(left: 4),
                          child: Icon(
                            AppIcons.bell,
                            size: 14,
                            color: theme.colorScheme.outline,
                          ),
                        ),
                    ],
                  ),
                  if (details.isNotEmpty)
                    Text(
                      details,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall,
                    ),
                  if (e.sourceId == null && e.assignmentConfirmation.required)
                    AssignmentPanel(
                      target: engine.record(Collections.events, e.id)!,
                      occurrence: occurrence.start,
                    ),
                ],
              ),
            ),
            if (e.sourceId != null)
              Tooltip(
                message: DeviceCalendar.isSource(e.sourceId)
                    ? phoneCalendarsTitle(context)
                    : isSchoolHolidaySource(e.sourceId)
                    ? tr.calendarSchoolHolidays
                    : isHolidaySource(e.sourceId)
                    ? tr.calendarPublicHoliday
                    : isBirthdaySource(e.sourceId)
                    ? tr.commonBirthday
                    : engine.calendarSubscription(e.sourceId)?.name ??
                          (FamilyData.isCalDavSource(e.sourceId)
                              ? tr.calendarConnectedCalendar
                              : tr.calendarSubscribed),
                child: Icon(
                  isBirthdaySource(e.sourceId)
                      ? AppIcons.cake
                      : DeviceCalendar.isSource(e.sourceId)
                      ? AppIcons.smartphone
                      : AppIcons.cloudArrowDown,
                  color: theme.colorScheme.outline,
                ),
              )
            else if (members.isEmpty)
              Tooltip(
                message: tr.commonWholeFamily,
                child: Icon(
                  AppIcons.usersThree,
                  color: theme.colorScheme.outline,
                ),
              )
            else
              for (final m in members.take(3))
                Padding(
                  padding: const EdgeInsets.only(left: 2),
                  child: MemberAvatar(m, radius: 11),
                ),
          ],
        ),
      ),
    );
  }
}
