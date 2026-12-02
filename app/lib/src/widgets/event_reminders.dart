import 'package:famio_client/famio_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../design/app_icons.dart';
import '../format.dart';
import '../l10n.dart';

/// The usual reminders of a timed appointment: minutes before its start.
Map<int, String> get timedReminderPresets => {
  0: tr.eventStart,
  5: tr.event5MinutesBefore,
  15: tr.event15MinutesBefore,
  30: tr.event30MinutesBefore,
  60: tr.event1HourBefore,
  120: tr.event2HoursBefore,
  1440: tr.event1DayBefore,
};

/// The usual reminders of an all-day appointment: minutes before midnight
/// of its day; negative = after midnight (-480 is 8:00 on the day).
Map<int, String> get allDayReminderPresets => {
  -480: tr.eventDay8M,
  360: tr.eventDayBefore6P,
  1800: tr.event2DaysBefore6,
  9600: tr.event1WeekBefore8,
};

/// How a reminder [minutes] before the start reads, e.g. "1 Stunde
/// vorher" or "2 Tage vorher um 18:00" ([allDay]: before midnight).
String eventReminderLabel(int minutes, {required bool allDay}) {
  final preset = (allDay
      ? allDayReminderPresets
      : timedReminderPresets)[minutes];
  if (preset != null) return preset;
  if (allDay) {
    // Days before at a time of day: minutes = days × 1440 − time.
    final days = (minutes / 1440).ceil();
    final time = days * 1440 - minutes;
    if (days >= 0 && time < 1440) {
      return tr.eventReminderDaysBeforeAt(
        days,
        timeLabel(DateTime(2000, 1, 1, time ~/ 60, time % 60)),
      );
    }
  }
  if (minutes < 0) return tr.eventReminderAfterStart(-minutes);
  if (minutes > 0 && minutes % 1440 == 0) {
    return tr.eventReminderDaysBefore(minutes ~/ 1440);
  }
  if (minutes > 0 && minutes % 60 == 0) {
    return tr.eventReminderHoursBefore(minutes ~/ 60);
  }
  return tr.eventReminderMinutesBefore(minutes);
}

/// The reminders of an appointment (#345): each in a line of its own that
/// can be taken out, and "Erinnerung hinzufügen" with the usual choices
/// and a time of one's own, up to [CalendarEvent.maxReminders].
class EventRemindersField extends StatelessWidget {
  const EventRemindersField({
    super.key,
    required this.values,
    required this.allDay,
    required this.onChanged,
  });

  /// Minutes before the start, earliest first.
  final List<int> values;
  final bool allDay;
  final ValueChanged<List<int>> onChanged;

  Future<void> _add(BuildContext context) async {
    final presets = allDay ? allDayReminderPresets : timedReminderPresets;
    final picked = await showDialog<({int? minutes})>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(tr.eventReminderAdd),
        children: [
          for (final MapEntry(key: minutes, value: label) in presets.entries)
            if (!values.contains(minutes))
              SimpleDialogOption(
                onPressed: () => Navigator.pop(context, (minutes: minutes)),
                child: Text(label),
              ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, (minutes: null)),
            child: Text(tr.eventReminderCustom),
          ),
        ],
      ),
    );
    if (picked == null || !context.mounted) return;
    final minutes =
        picked.minutes ??
        await showDialog<int>(
          context: context,
          builder: (_) => _CustomReminderDialog(allDay: allDay),
        );
    if (minutes == null) return;
    onChanged(CalendarEvent.normalizeReminders([...values, minutes]));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final full = values.length >= CalendarEvent.maxReminders;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            children: [
              Icon(AppIcons.bell, color: theme.colorScheme.onSurfaceVariant),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  tr.eventReminders,
                  style: theme.textTheme.labelLarge,
                ),
              ),
            ],
          ),
        ),
        if (values.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(48, 8, 12, 0),
            child: Text(
              tr.eventNoReminder,
              style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
            ),
          ),
        for (final minutes in values)
          ListTile(
            contentPadding: const EdgeInsetsDirectional.only(start: 48),
            title: Text(eventReminderLabel(minutes, allDay: allDay)),
            trailing: IconButton(
              tooltip: tr.eventReminderRemove,
              icon: const Icon(AppIcons.x),
              onPressed: () => onChanged([
                for (final v in values)
                  if (v != minutes) v,
              ]),
            ),
          ),
        Padding(
          padding: const EdgeInsetsDirectional.only(start: 36),
          child: full
              ? Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(
                    tr.eventReminderMax(CalendarEvent.maxReminders),
                    style: theme.textTheme.bodySmall,
                  ),
                )
              : TextButton.icon(
                  icon: const Icon(AppIcons.plus, size: 18),
                  label: Text(tr.eventReminderAdd),
                  onPressed: () => _add(context),
                ),
        ),
      ],
    );
  }
}

enum _Unit { minutes, hours, days }

/// A reminder of one's own: so many minutes, hours or days before; for an
/// all-day appointment so many days before at a time of day.
class _CustomReminderDialog extends StatefulWidget {
  const _CustomReminderDialog({required this.allDay});

  final bool allDay;

  @override
  State<_CustomReminderDialog> createState() => _CustomReminderDialogState();
}

class _CustomReminderDialogState extends State<_CustomReminderDialog> {
  late final _amount = TextEditingController(text: widget.allDay ? '1' : '');
  var _unit = _Unit.minutes;
  var _time = const TimeOfDay(hour: 18, minute: 0);
  String? _error;

  /// A year before at most: more is a typing error (and left out anyway,
  /// see CalendarEvent.maxReminderMinutes).
  static const _maxMinutes = CalendarEvent.maxReminderMinutes;

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  int get _limit => widget.allDay
      ? _maxMinutes ~/ 1440
      : switch (_unit) {
          _Unit.minutes => _maxMinutes,
          _Unit.hours => _maxMinutes ~/ 60,
          _Unit.days => _maxMinutes ~/ 1440,
        };

  void _submit() {
    final n = int.tryParse(_amount.text.trim());
    if (n == null || n < 0 || n > _limit) {
      setState(() => _error = tr.eventReminderNumber(_limit));
      return;
    }
    Navigator.pop(
      context,
      widget.allDay
          ? n * 1440 - (_time.hour * 60 + _time.minute)
          : n *
                switch (_unit) {
                  _Unit.minutes => 1,
                  _Unit.hours => 60,
                  _Unit.days => 1440,
                },
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: Text(tr.eventReminderCustomTitle),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          controller: _amount,
          autofocus: true,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          decoration: InputDecoration(
            labelText: widget.allDay
                ? tr.eventReminderHowManyDays
                : tr.eventReminderHowLong,
            errorText: _error,
            errorMaxLines: 3,
          ),
          onSubmitted: (_) => _submit(),
        ),
        const SizedBox(height: 12),
        if (widget.allDay)
          OutlinedButton.icon(
            icon: const Icon(AppIcons.clock, size: 18),
            label: Text(
              tr.eventReminderAt(
                timeLabel(DateTime(2000, 1, 1, _time.hour, _time.minute)),
              ),
            ),
            onPressed: () async {
              final picked = await showTimePicker(
                context: context,
                initialTime: _time,
              );
              if (picked != null) setState(() => _time = picked);
            },
          )
        else
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final (unit, label) in [
                (_Unit.minutes, tr.eventReminderUnitMinutes),
                (_Unit.hours, tr.eventReminderUnitHours),
                (_Unit.days, tr.eventReminderUnitDays),
              ])
                ChoiceChip(
                  label: Text(label),
                  selected: _unit == unit,
                  onSelected: (_) => setState(() {
                    _unit = unit;
                    _error = null;
                  }),
                ),
            ],
          ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(tr.commonCancel),
      ),
      FilledButton(onPressed: _submit, child: Text(tr.commonAdd)),
    ],
  );
}
