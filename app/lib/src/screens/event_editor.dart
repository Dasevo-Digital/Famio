import 'package:famio_client/famio_client.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../design/app_icons.dart';

import '../app_state.dart';
import '../data/family_data.dart';
import '../data/family_extras.dart';
import '../design/components.dart';
import '../design/palette.dart';
import '../format.dart';
import '../widgets/event_comments.dart';
import '../widgets/event_reminders.dart';
import '../widgets/files.dart';
import '../widgets/member_avatar.dart';
import '../widgets/sheet_messenger.dart';
import '../widgets/undo_delete.dart';
import '../widgets/assignment_confirmation.dart';
import 'list_templates.dart';
import '../l10n.dart';
import '../widgets/notification_ask.dart';
import '../widgets/unsaved_input.dart';
import '../widgets/who_sees.dart';

/// Opens the editor for a new event on [day], or for an existing
/// [occurrence] (which may be one appearance of a series).
/// [start], [end], [allDay], [title] and [memberIds] prefill a new
/// appointment (e.g. a free time found for several people, a quick entry).
///
/// A guest reads an appointment and may comment on it, but enters and
/// changes none (the server keeps guests' changes out): [occurrence]
/// opens for reading, a new one not at all. Returns whether it was saved.
Future<bool> showEventEditor(
  BuildContext context, {
  DateTime? day,
  Occurrence? occurrence,
  DateTime? start,
  DateTime? end,
  bool allDay = false,
  String? title,
  String? location,
  String? notes,
  List<FileRef>? files,
  Set<String>? memberIds,
}) async {
  if (AppScope.read(context).engine?.iAmGuest ?? false) {
    if (occurrence != null) await _showEventDetails(context, occurrence);
    return false;
  }
  final saved = await Navigator.of(context).push<bool>(
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => _EventEditor(
        day: day,
        occurrence: occurrence,
        start: start,
        end: end,
        allDay: allDay,
        title: title,
        location: location,
        notes: notes,
        files: files,
        memberIds: memberIds,
      ),
    ),
  );
  return saved ?? false;
}

Future<void> _showEventDetails(BuildContext context, Occurrence occurrence) =>
    showModalBottomSheet<void>(
      context: context,
      // Above the floating navigation bar.
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      // "Rückgängig" for a deleted comment over the sheet (#364).
      builder: (_) =>
          SheetMessenger(child: _EventDetails(occurrence: occurrence)),
    );

/// An appointment for reading: when, where, who, its files and comments.
class _EventDetails extends StatelessWidget {
  const _EventDetails({required this.occurrence});

  final Occurrence occurrence;

  String get _when {
    final o = occurrence;
    if (o.event.allDay) {
      final last = DateTime(o.end.year, o.end.month, o.end.day - 1);
      return DateUtils.isSameDay(last, o.start) || last.isBefore(o.start)
          ? dayLabel(o.start)
          : '${dayLabel(o.start)} – ${dayLabel(last)}';
    }
    return DateUtils.isSameDay(o.start, o.end)
        ? '${dateTimeLabel(o.start)} – ${timeLabel(o.end)}'
        : '${dateTimeLabel(o.start)} – ${dateTimeLabel(o.end)}';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = FamioColors.of(context);
    final engine = AppScope.engineOf(context);
    final e = occurrence.event;
    final who = e.memberIds.isEmpty
        ? tr.commonWholeFamily
        : [for (final id in e.memberIds) ?engine.member(id)?.name].join(', ');
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        24,
        0,
        24,
        24 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(e.title, style: theme.textTheme.titleLarge),
          const SizedBox(height: 8),
          Text(_when),
          if (e.location.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(e.location),
          ],
          const SizedBox(height: 4),
          Text(who, style: TextStyle(color: c.inkSoft)),
          if (engine.liftsLabel(e) case final lifts?) ...[
            const SizedBox(height: 4),
            Text(lifts, style: TextStyle(color: c.inkSoft)),
          ],
          if (e.notes.isNotEmpty) ...[
            const SizedBox(height: 12),
            SelectableText(e.notes),
          ],
          if (e.files.isNotEmpty) ...[
            ListHeading(tr.tasksPhotos),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final file in e.files)
                  FileThumb(
                    file: file,
                    gallery: e.files,
                    section: FamioSection.calendar,
                  ),
              ],
            ),
          ],
          const SizedBox(height: 12),
          Text(
            tr.eventGuestReadOnly,
            style: theme.textTheme.bodySmall?.copyWith(color: c.inkSoft),
          ),
          const SizedBox(height: 8),
          EventComments(eventId: e.id),
        ],
      ),
    );
  }
}

/// A repetition the editor offers: the presets, and the one a series
/// already has if it is none of them (every 3 weeks from a calendar app or
/// an .ics file), so saving keeps it.
@immutable
class _Repeat {
  const _Repeat(this.frequency, [this.interval = 1]);

  static _Repeat of(Recurrence? r) =>
      r == null ? none : _Repeat(r.frequency, r.interval < 1 ? 1 : r.interval);

  static const none = _Repeat(null);

  static const presets = [
    none,
    _Repeat(RecurrenceFrequency.daily),
    _Repeat(RecurrenceFrequency.weekly),
    _Repeat(RecurrenceFrequency.weekly, 2),
    _Repeat(RecurrenceFrequency.monthly),
    _Repeat(RecurrenceFrequency.yearly),
  ];

  final RecurrenceFrequency? frequency;
  final int interval;

  String get label => switch ((frequency, interval)) {
    (null, _) => tr.eventRepeatNever,
    (RecurrenceFrequency.daily, 1) => tr.eventRepeatDaily,
    (RecurrenceFrequency.weekly, 1) => tr.eventRepeatWeekly,
    (RecurrenceFrequency.weekly, 2) => tr.eventRepeatBiweekly,
    (RecurrenceFrequency.monthly, 1) => tr.eventRepeatMonthly,
    (RecurrenceFrequency.yearly, 1) => tr.eventRepeatYearly,
    (RecurrenceFrequency.daily, final n) => tr.eventRepeatEveryDays(n),
    (RecurrenceFrequency.weekly, final n) => tr.eventRepeatEveryWeeks(n),
    (RecurrenceFrequency.monthly, final n) => tr.eventRepeatEveryMonths(n),
    (RecurrenceFrequency.yearly, final n) => tr.eventRepeatEveryYears(n),
  };

  @override
  bool operator ==(Object other) =>
      other is _Repeat &&
      other.frequency == frequency &&
      other.interval == interval;

  @override
  int get hashCode => Object.hash(frequency, interval);
}

enum _Scope { this_, all }

class _EventEditor extends StatefulWidget {
  const _EventEditor({
    this.day,
    this.occurrence,
    this.start,
    this.end,
    this.allDay = false,
    this.title,
    this.location,
    this.notes,
    this.files,
    this.memberIds,
  });

  final DateTime? day;
  final Occurrence? occurrence;
  final DateTime? start;
  final DateTime? end;

  /// [start] and [end] are whole days (the end exclusive).
  final bool allDay;
  final String? title;
  final String? location;
  final String? notes;
  final List<FileRef>? files;
  final Set<String>? memberIds;

  @override
  State<_EventEditor> createState() => _EventEditorState();
}

class _EventEditorState extends State<_EventEditor> with UnsavedInput {
  late final CalendarEvent? _original = widget.occurrence?.event;
  late final _title = TextEditingController(
    text: _original?.title ?? widget.title,
  );
  late final _location = TextEditingController(
    text: _original?.location ?? widget.location,
  );
  late final _notes = TextEditingController(
    text: _original?.notes ?? widget.notes,
  );

  late final _files = [...?(_original?.files ?? widget.files)];
  var _uploading = false;

  late bool _allDay;
  late DateTime _start;
  late DateTime _end;
  late _Repeat _repeat;
  DateTime? _until;

  /// Weekly series: the days of the week (1 = Monday).
  var _weekdays = <int>{};
  late Set<String> _memberIds;

  /// Minutes before the start, earliest first (#345).
  var _reminders = <int>[];
  var _confidential = false;
  String? _bringerId;
  String? _pickerId;
  var _countdown = false;
  var _confirmation = const AssignmentSettings();

  bool get _isSeries => _original?.recurrence != null;

  /// The presets, and the series' own repetition if it is none of them.
  late final _repeats = [
    ..._Repeat.presets,
    if (_Repeat.of(_original?.recurrence) case final own
        when !_Repeat.presets.contains(own))
      own,
  ];

  @override
  Object? get input => [
    _title,
    _location,
    _notes,
    _files,
    _uploading,
    _allDay,
    _start,
    _end,
    _repeat.frequency,
    _repeat.interval,
    _until,
    _weekdays,
    _memberIds,
    _reminders,
    _confidential,
    _bringerId,
    _pickerId,
    _countdown,
    _confirmation,
  ];

  /// From the quick entry or a letter: typed or read, but not saved.
  @override
  bool get prefilled =>
      _original == null &&
      [
        widget.title,
        widget.location,
        widget.notes,
      ].any((text) => text != null && text.isNotEmpty);

  @override
  void initState() {
    super.initState();
    final o = widget.occurrence;
    if (o != null) {
      _allDay = o.event.allDay;
      _start = o.start;
      _end = o.end;
      _repeat = _Repeat.of(o.event.recurrence);
      _until = o.event.recurrence?.until;
      _weekdays = {...?o.event.recurrence?.weekdays};
      _memberIds = {...o.event.memberIds};
      _reminders = o.event.reminders;
      _confidential = o.event.confidential;
      _bringerId = o.event.bringerId;
      _pickerId = o.event.pickerId;
      _countdown = o.event.countdown;
      _confirmation = o.event.assignmentConfirmation;
    } else {
      final now = inCalendarZone(
        DateTime.now(),
        AppScope.read(context).engine!.familyTimeZone,
      );
      final day = widget.day ?? now;
      // Next full hour today, 9:00 on other days.
      final hour = DateUtils.isSameDay(day, now)
          ? (now.hour + 1).clamp(0, 23)
          : 9;
      _allDay = widget.allDay && widget.start != null && widget.end != null;
      _start =
          widget.start ?? calendarDate(now, day.year, day.month, day.day, hour);
      _end = widget.end ?? _start.add(const Duration(hours: 1));
      _repeat = _Repeat.none;
      _memberIds = {...?widget.memberIds};
      _reminders = const [15];
    }
  }

  @override
  void dispose() {
    _title.dispose();
    _location.dispose();
    _notes.dispose();
    super.dispose();
  }

  /// Last day shown to the user; all-day ends are stored exclusive.
  DateTime get _endDay => _allDay
      ? calendarDate(_end, _end.year, _end.month, _end.day - 1)
      : calendarDate(_end, _end.year, _end.month, _end.day);

  void _setAllDay(bool allDay) => setState(() {
    if (allDay == _allDay) return;
    _allDay = allDay;
    final startDay = calendarDate(
      _start,
      _start.year,
      _start.month,
      _start.day,
    );
    final endDay = calendarDate(_end, _end.year, _end.month, _end.day);
    if (allDay) {
      _start = startDay;
      _end = calendarDate(_end, endDay.year, endDay.month, endDay.day + 1);
      // The times of day of the other kind mean something else.
      _reminders = _reminders.isEmpty ? const [] : const [360];
    } else {
      _start = calendarDate(
        _start,
        startDay.year,
        startDay.month,
        startDay.day,
        9,
      );
      _end = _start.add(const Duration(hours: 1));
      _reminders = _reminders.isEmpty ? const [] : const [15];
    }
  });

  Future<void> _pickStartDate() async {
    final picked = await _pickDate(_start);
    if (picked == null) return;
    setState(() {
      final length = _end.difference(_start);
      _start = calendarDate(
        _start,
        picked.year,
        picked.month,
        picked.day,
        _start.hour,
        _start.minute,
      );
      _end = _start.add(length);
    });
  }

  Future<void> _pickEndDate() async {
    final picked = await _pickDate(_endDay);
    if (picked == null) return;
    setState(() {
      _end = _allDay
          ? calendarDate(_end, picked.year, picked.month, picked.day + 1)
          : calendarDate(
              _end,
              picked.year,
              picked.month,
              picked.day,
              _end.hour,
              _end.minute,
            );
      _fixOrder();
    });
  }

  Future<void> _pickTime({required bool start}) async {
    final value = start ? _start : _end;
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(value),
    );
    if (picked == null) return;
    setState(() {
      final updated = calendarDate(
        value,
        value.year,
        value.month,
        value.day,
        picked.hour,
        picked.minute,
      );
      if (start) {
        final length = _end.difference(_start);
        _start = updated;
        _end = _start.add(length);
      } else {
        _end = updated;
        _fixOrder();
      }
    });
  }

  void _fixOrder() {
    if (!_end.isBefore(_start)) return;
    if (_allDay) {
      _end = calendarDate(_start, _start.year, _start.month, _start.day + 1);
    } else {
      _end = _start.add(const Duration(hours: 1));
    }
  }

  Future<DateTime?> _pickDate(DateTime initial) => showFamioDatePicker(
    context: context,
    initialDate: initial,
    firstDate: DateTime(1900),
    lastDate: DateTime(2100),
  );

  CalendarEvent _edited(String id) => CalendarEvent(
    id: id,
    title: _title.text.trim(),
    start: _start,
    end: _end,
    allDay: _allDay,
    location: _location.text.trim(),
    notes: _notes.text.trim(),
    memberIds: _memberIds.toList(),
    recurrence: _repeat.frequency == null
        ? null
        : Recurrence(
            _repeat.frequency!,
            interval: _repeat.interval,
            until: _until,
            weekdays: _repeat.frequency == RecurrenceFrequency.weekly
                ? _weekdayList()
                : const [],
          ),
    reminders: _reminders,
    confidential: _confidential,
    files: _files,
    bringerId: _allDay ? null : _bringerId,
    pickerId: _allDay ? null : _pickerId,
    countdown: _countdown,
    assignmentConfirmation: _confirmation,
    // Other calendar apps (CalDAV) know the event by its UID.
    icalUid: id == _original?.id ? _original?.icalUid : null,
  );

  /// The whole appointment as edited, all dates of a series.
  CalendarEvent _whole() => switch ((_original, widget.occurrence)) {
    (final original?, final occurrence?) =>
      _isSeries
          ? original.movedSeries(_edited(original.id), occurrence.start)
          : _edited(original.id).copyWith(exceptions: original.exceptions),
    _ => _edited(newId()),
  };

  /// Selected weekdays; only the start's weekday means "none given".
  List<int> _weekdayList() {
    final days = Recurrence.normalizeWeekdays(_weekdays);
    return days.length == 1 && days.single == _start.weekday ? const [] : days;
  }

  Future<void> _addFile() async {
    final picked = await pickFile(context);
    if (picked == null || !mounted) return;
    setState(() => _uploading = true);
    try {
      final file = await uploadPicked(context, picked);
      if (mounted) setState(() => _files.add(file));
    } on ApiError catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(e.message)));
      }
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  /// Others taking part whom this member may not take out (see
  /// [FamilyExtras.mayRemoveParticipants]).
  Set<String> _keptParticipants(SyncEngine engine) =>
      engine.mayRemoveParticipants(_original)
      ? const {}
      : {
          for (final id in _original?.memberIds ?? const <String>[])
            if (id != engine.memberId) id,
        };

  Future<void> _save() async {
    if (_uploading) return;
    if (_title.text.trim().isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(tr.commonEnterTitle)));
      return;
    }
    final engine = AppScope.engineOf(context);
    final original = _original;
    final occurrence = widget.occurrence;

    if (original == null || occurrence == null) {
      engine.saveEvent(_whole());
    } else if (!_isSeries) {
      engine.saveEvent(_whole(), opened: original);
    } else {
      final scope = await _askScope(tr.eventSaveChange);
      if (scope == null) return;
      if (scope == _Scope.this_) {
        // Detach this occurrence as a standalone event.
        engine.saveEvent(_skip(original, occurrence), opened: original);
        engine.saveEvent(
          _edited(newId()).copyWith(recurrence: null),
          seriesId: original.id,
        );
      } else {
        engine.saveEvent(_whole(), opened: original);
      }
    }
    if (!mounted) return;
    if (_reminders.isNotEmpty) askForNotifications(context);
    Navigator.pop(context, true);
  }

  Future<void> _delete() async {
    final engine = AppScope.engineOf(context);
    final original = _original!;
    if (_isSeries) {
      final scope = await _askScope(tr.eventDelete);
      if (scope == null) return;
      if (scope == _Scope.this_) {
        engine.saveEvent(_skip(original, widget.occurrence!));
      } else if (mounted) {
        _deleteWithUndo(engine, original);
      }
    } else {
      _deleteWithUndo(engine, original);
    }
    if (mounted) Navigator.pop(context);
  }

  void _deleteWithUndo(SyncEngine engine, CalendarEvent event) =>
      deleteWithUndo(
        context,
        what: event.title,
        collections: const {Collections.events},
        delete: () => engine.deleteEvent(event.id),
      );

  static CalendarEvent _skip(CalendarEvent series, Occurrence o) =>
      series.copyWith(
        exceptions: {...series.exceptions, DateUtils.dateOnly(o.start)},
      );

  Future<_Scope?> _askScope(String title) => showDialog<_Scope>(
    context: context,
    builder: (context) => SimpleDialog(
      title: Text(title),
      children: [
        // Single dates of a series somebody else entered stay as they are:
        // the server would keep its exceptions (#416).
        if (AppScope.engineOf(context).mayChangeOccurrences(_original))
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, _Scope.this_),
            child: Text(tr.eventOnlyEvent),
          )
        else
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
            child: Text(tr.eventSingleDatesByCreator),
          ),
        SimpleDialogOption(
          onPressed: () => Navigator.pop(context, _Scope.all),
          child: Text(tr.eventAllEventsSeries),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final engine = AppScope.engineOf(context);
    final theme = Theme.of(context);
    final dateFormat = DateFormat.yMMMEd(appLanguage);

    Widget dateRow(
      String label,
      DateTime day,
      VoidCallback onDate,
      VoidCallback onTime,
      DateTime time,
    ) => Row(
      children: [
        SizedBox(width: 56, child: Text(label)),
        Expanded(
          child: Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: onDate,
              child: Text(dateFormat.format(day)),
            ),
          ),
        ),
        if (!_allDay)
          TextButton(onPressed: onTime, child: Text(timeLabel(time))),
      ],
    );

    return SectionPage(
      section: FamioSection.calendar,
      title: _original == null ? tr.eventNewEvent : tr.eventEditEvent,
      actions: [
        ColorButton(
          label: tr.commonSave,
          color: FamioColors.of(context).strong(FamioSection.calendar),
          onPressed: _uploading ? null : _save,
        ),
      ],
      bodyPadding: EdgeInsets.zero,
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: ListView(
            padding: EdgeInsets.fromLTRB(20, 8, 20, listBottomPadding(context)),
            children: [
              TextField(
                controller: _title,
                autofocus: _original == null,
                textCapitalization: TextCapitalization.sentences,
                decoration: InputDecoration(labelText: tr.commonTitle),
              ),
              const SizedBox(height: 8),
              SwitchListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                secondary: const Icon(AppIcons.sun),
                title: Text(tr.commonAllDay),
                value: _allDay,
                onChanged: _setAllDay,
              ),
              dateRow(
                tr.commonStart,
                _start,
                _pickStartDate,
                () => _pickTime(start: true),
                _start,
              ),
              dateRow(
                tr.commonEnd,
                _endDay,
                _pickEndDate,
                () => _pickTime(start: false),
                _end,
              ),
              const Divider(height: 32),
              DropdownButtonFormField<_Repeat>(
                isExpanded: true,
                initialValue: _repeat,
                decoration: InputDecoration(
                  labelText: tr.eventRepeat,
                  prefixIcon: Icon(AppIcons.repeat),
                ),
                items: [
                  for (final r in _repeats)
                    DropdownMenuItem(value: r, child: Text(r.label)),
                ],
                onChanged: (r) => setState(() => _repeat = r ?? _Repeat.none),
              ),
              if (_repeat.frequency == RecurrenceFrequency.weekly) ...[
                const SizedBox(height: 12),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final (i, label) in weekdaysShort().indexed)
                      FilterChip(
                        label: Text(label),
                        showCheckmark: false,
                        selected: _weekdays.isEmpty
                            ? i + 1 == _start.weekday
                            : _weekdays.contains(i + 1),
                        onSelected: (on) => setState(() {
                          if (_weekdays.isEmpty) _weekdays = {_start.weekday};
                          on ? _weekdays.add(i + 1) : _weekdays.remove(i + 1);
                        }),
                      ),
                  ],
                ),
              ],
              if (_repeat != _Repeat.none) ...[
                const SizedBox(height: 8),
                Row(
                  children: [
                    const SizedBox(width: 12),
                    Text(tr.eventEnds),
                    const Spacer(),
                    InputChip(
                      label: Text(
                        _until == null
                            ? tr.eventRepeatNever
                            : tr.eventDate(dateFormat.format(_until!)),
                      ),
                      onPressed: () async {
                        final picked = await _pickDate(_until ?? _start);
                        if (picked != null) setState(() => _until = picked);
                      },
                      onDeleted: _until == null
                          ? null
                          : () => setState(() => _until = null),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 16),
              // Values that are no preset (from a calendar app) stay.
              EventRemindersField(
                values: _reminders,
                allDay: _allDay,
                onChanged: (v) => setState(() => _reminders = v),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                secondary: const Icon(AppIcons.lock),
                title: Text(tr.commonPrivate),
                subtitle: Text(
                  engine.mayChangeConfidential(_original)
                      ? tr.eventNotCalendarSubscriptionsGoogle
                      : tr.commonAudienceSetByAdults,
                ),
                value: _confidential,
                onChanged: engine.mayChangeConfidential(_original)
                    ? (v) => setState(() => _confidential = v)
                    : null,
              ),
              WhoSees(
                collection: Collections.events,
                id: _original?.id,
                data: (engine) => engine.eventData(_whole(), opened: _original),
                choice: [
                  _confidential,
                  _memberIds,
                  // A whole day has nobody driving.
                  _allDay,
                  _bringerId,
                  _pickerId,
                ],
                padding: EdgeInsets.zero,
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                secondary: const Icon(AppIcons.partyPopper),
                title: Text(tr.homeCountdown),
                subtitle: Text(tr.eventStartPageWallDisplay),
                value: _countdown,
                onChanged: (v) => setState(() => _countdown = v),
              ),
              const SizedBox(height: 8),
              if (!_allDay) ...[
                Text(tr.eventWhoDrives, style: theme.textTheme.labelLarge),
                const SizedBox(height: 8),
                for (final (label, value, set) in [
                  (tr.eventDropsOff, _bringerId, (String? v) => _bringerId = v),
                  (tr.eventPicksUp, _pickerId, (String? v) => _pickerId = v),
                ])
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: DropdownButtonFormField<String?>(
                      isExpanded: true,
                      initialValue: engine.members.any((m) => m.id == value)
                          ? value
                          : null,
                      decoration: InputDecoration(
                        labelText: label,
                        prefixIcon: const Icon(AppIcons.car),
                        isDense: true,
                      ),
                      items: [
                        DropdownMenuItem(
                          value: null,
                          child: Text(tr.eventNobodyAssigned),
                        ),
                        for (final m in engine.members)
                          if (!m.isChild)
                            DropdownMenuItem(
                              value: m.id,
                              enabled:
                                  m.id == value ||
                                  (engine
                                          .participantsAllowed(_original)
                                          ?.contains(m.id) ??
                                      true),
                              child: Text(m.name),
                            ),
                      ],
                      onChanged: (v) => setState(() => set(v)),
                    ),
                  ),
                const SizedBox(height: 8),
              ],
              Text(tr.eventWhoTakingPart, style: theme.textTheme.labelLarge),
              if (!_allDay && (_bringerId != null || _pickerId != null))
                AssignmentSettingsEditor(
                  value: _confirmation,
                  onChanged: (v) => setState(() => _confirmation = v),
                ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  ChoiceChip(
                    avatar: const Icon(AppIcons.usersThree, size: 18),
                    label: Text(tr.commonWholeFamily),
                    selected: _memberIds.isEmpty,
                    onSelected:
                        _keptParticipants(engine).isEmpty &&
                            engine.participantsAllowed(_original) == null
                        ? (_) => setState(_memberIds.clear)
                        : null,
                  ),
                  for (final m in engine.members)
                    FilterChip(
                      avatar: MemberAvatar(m, radius: 10),
                      label: Text(m.name),
                      selected: _memberIds.contains(m.id),
                      // Children take only themselves out of appointments
                      // they did not enter (#416), add nobody new to a
                      // confidential one of others (#551) and name nobody
                      // in one of the whole family (#559).
                      onSelected:
                          (_memberIds.contains(m.id) &&
                                  _keptParticipants(engine).contains(m.id)) ||
                              (!_memberIds.contains(m.id) &&
                                  (!engine.mayNameParticipants(_original) ||
                                      !(engine
                                              .participantsAllowed(_original)
                                              ?.contains(m.id) ??
                                          true)))
                          ? null
                          : (on) => setState(
                              () => on
                                  ? _memberIds.add(m.id)
                                  : _memberIds.remove(m.id),
                            ),
                    ),
                ],
              ),
              if (engine.participantsAllowed(_original) != null) ...[
                const SizedBox(height: 8),
                Text(
                  tr.eventNoNewParticipants,
                  style: theme.textTheme.bodySmall,
                ),
              ] else if (!engine.mayNameParticipants(_original)) ...[
                const SizedBox(height: 8),
                Text(
                  tr.eventWholeFamilyStays,
                  style: theme.textTheme.bodySmall,
                ),
              ],
              const SizedBox(height: 16),
              TextField(
                controller: _location,
                decoration: InputDecoration(
                  labelText: tr.commonPlace,
                  prefixIcon: Icon(AppIcons.mapPin),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _notes,
                minLines: 2,
                maxLines: 6,
                textCapitalization: TextCapitalization.sentences,
                decoration: InputDecoration(
                  labelText: tr.commonNotes,
                  prefixIcon: Icon(AppIcons.note),
                ),
              ),
              const SizedBox(height: 12),
              ListHeading(tr.tasksPhotos),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final (i, file) in _files.indexed)
                    FileThumb(
                      file: file,
                      gallery: _files,
                      section: FamioSection.calendar,
                      onRemove: () => setState(() => _files.removeAt(i)),
                    ),
                  SizedBox.square(
                    dimension: 72,
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        padding: EdgeInsets.zero,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      onPressed: _uploading ? null : _addFile,
                      child: _uploading
                          ? const SizedBox.square(
                              dimension: 22,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : Tooltip(
                              message: tr.tasksAddPhoto,
                              child: const Icon(AppIcons.paperclip),
                            ),
                    ),
                  ),
                ],
              ),
              if (_original != null) ...[
                if (_original.sourceId == null)
                  PackingListTile(event: _original),
                const SizedBox(height: 8),
                EventComments(eventId: _original.id),
                const SizedBox(height: 24),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    icon: const Icon(AppIcons.trash),
                    label: Text(tr.eventDelete),
                    style: TextButton.styleFrom(
                      foregroundColor: theme.colorScheme.error,
                    ),
                    onPressed: _delete,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
