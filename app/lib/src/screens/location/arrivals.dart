part of '../location_screens.dart';

/// "Ankunft erwarten" on a place (#628): who is expected here by when.
/// Adults only; the server tells the other adults if nobody came.
class ArrivalWatchesSection extends StatelessWidget {
  const ArrivalWatchesSection({super.key, required this.place});

  final Place place;

  @override
  Widget build(BuildContext context) {
    return DataBuilder(
      collections: const {
        Collections.arrivalWatches,
        Collections.locationSettings,
        'members',
      },
      builder: (context, engine) {
        final watches = engine.arrivalWatchesAt(place.id);
        final theme = Theme.of(context);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(height: 16),
            Text(tr.arrivalTitle, style: theme.textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(tr.arrivalHint, style: theme.textTheme.bodySmall),
            for (final w in watches)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: switch (engine.member(w.memberId)) {
                  final m? => MemberAvatar(m, radius: 18),
                  null => const Icon(AppIcons.user),
                },
                title: Text(engine.member(w.memberId)?.name ?? '?'),
                subtitle: Text(arrivalSummary(w)),
                // Another adult's only they and the admins change.
                onTap: engine.mayWatchArrivalOf(w.memberId)
                    ? () => showArrivalWatchDialog(
                        context,
                        place: place,
                        initial: w,
                      )
                    : null,
              ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                icon: const Icon(AppIcons.plus),
                label: Text(tr.arrivalTitle),
                onPressed: () => showArrivalWatchDialog(context, place: place),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// "Mo–Fr · spätestens 08:00 (ab 06:30) · 15 Minuten Puffer".
String arrivalSummary(ArrivalWatch w) {
  final text = tr.arrivalSummary(
    _weekdayRange(w.weekdays),
    _clockTime(w.byMinute),
    _clockTime(w.fromMinute),
    tr.arrivalGraceMinutes(w.graceMinutes),
  );
  return w.schoolDaysOnly ? '$text${tr.arrivalSchoolDays}' : text;
}

/// "Mo–Fr", "Mo, Mi, Fr": three days or more in a row as a range.
String _weekdayRange(List<int> days) {
  final parts = <String>[];
  var i = 0;
  while (i < days.length) {
    var j = i;
    while (j + 1 < days.length && days[j + 1] == days[j] + 1) {
      j++;
    }
    if (j - i >= 2) {
      parts.add('${weekdayShort(days[i])}–${weekdayShort(days[j])}');
    } else {
      for (var k = i; k <= j; k++) {
        parts.add(weekdayShort(days[k]));
      }
    }
    i = j + 1;
  }
  return parts.join(', ');
}

/// Minutes after midnight as the app shows times.
String _clockTime(int minute) => DateFormat.jm(
  appLanguage,
).format(DateTime(2024, 1, 1, minute ~/ 60, minute % 60));

/// Adds or changes who is expected at [place]; it saves itself (and
/// removes the watch with "Nicht mehr erwarten").
Future<void> showArrivalWatchDialog(
  BuildContext context, {
  required Place place,
  ArrivalWatch? initial,
}) => showDialog<void>(
  context: context,
  builder: (_) => _ArrivalWatchDialog(place: place, initial: initial),
);

class _ArrivalWatchDialog extends StatefulWidget {
  const _ArrivalWatchDialog({required this.place, this.initial});

  final Place place;
  final ArrivalWatch? initial;

  @override
  State<_ArrivalWatchDialog> createState() => _ArrivalWatchDialogState();
}

class _ArrivalWatchDialogState extends State<_ArrivalWatchDialog> {
  static const _graces = [5, 10, 15, 20, 30, 45, 60, 90, 120];

  String? _member;
  late final Set<int> _days = {
    ...widget.initial?.weekdays ?? const [1, 2, 3, 4, 5],
  };
  late int _by = widget.initial?.byMinute ?? 8 * 60;

  /// Chosen by hand; otherwise [ArrivalWatch.defaultLead] before [_by].
  late int? _from = widget.initial?.hasOwnStart ?? false
      ? widget.initial!.fromMinute
      : null;
  late int _grace = widget.initial?.graceMinutes ?? ArrivalWatch.defaultGrace;
  late bool _school = widget.initial?.schoolDaysOnly ?? false;

  int get _start =>
      _from ?? (_by - ArrivalWatch.defaultLead).clamp(0, _by).toInt();

  @override
  void initState() {
    super.initState();
    _member = widget.initial?.memberId;
  }

  /// Members whose location Famio can show: adults and children not left
  /// out of "Wo ist wer?"; of the adults only who this member may expect
  /// somewhere (see [FamilyExtras.mayWatchArrivalOf]).
  List<FamilyMember> _candidates(SyncEngine engine) {
    final hidden = engine.locationSettings;
    return [
      for (final m in engine.members)
        if ((m.isAdult || m.isChild) &&
            engine.mayWatchArrivalOf(m.id) &&
            (!hidden.hides(m.id) || m.id == widget.initial?.memberId))
          m,
    ];
  }

  /// What "Nur an Schultagen" can rely on: up to which day Famio knows the
  /// school holidays, or that it knows none.
  String? _schoolHolidaysHint(SyncEngine engine) {
    final known = engine.schoolHolidaysKnown;
    if (known.always) return null;
    final last = known.lastDay;
    return last == null
        ? tr.arrivalSchoolDaysUnknown
        : tr.arrivalSchoolDaysKnownUntil(
            DateFormat.yMd(appLanguage).format(last),
          );
  }

  Future<int?> _pick(int minute) async {
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: minute ~/ 60, minute: minute % 60),
    );
    return picked == null ? null : picked.hour * 60 + picked.minute;
  }

  void _save(SyncEngine engine) {
    engine.saveArrivalWatch(
      ArrivalWatch(
        id: widget.initial?.id ?? newId(),
        placeId: widget.place.id,
        memberId: _member!,
        weekdays: _days.toList()..sort(),
        byMinute: _by,
        fromMinute: _from,
        graceMinutes: _grace,
        schoolDaysOnly: _school,
      ),
    );
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final engine = AppScope.of(context).engine!;
    final candidates = _candidates(engine);
    _member ??=
        candidates.where((m) => m.isChild).firstOrNull?.id ??
        candidates.firstOrNull?.id;
    final labels = weekdaysShort();
    final error = _days.isEmpty
        ? tr.arrivalChooseDay
        : _start >= _by
        ? tr.arrivalFromBeforeBy
        : null;
    final graces = {..._graces, _grace}.toList()..sort();
    final watched = engine.member(_member ?? '');
    final schoolHint = _school ? _schoolHolidaysHint(engine) : null;
    return AlertDialog(
      scrollable: true,
      title: Text(widget.initial == null ? tr.arrivalTitle : tr.arrivalEdit),
      content: SizedBox(
        width: 400,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.place.name,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            Text(tr.arrivalWho),
            Wrap(
              spacing: 6,
              children: [
                for (final m in candidates)
                  ChoiceChip(
                    label: Text(m.name),
                    selected: _member == m.id,
                    onSelected: (_) => setState(() => _member = m.id),
                  ),
              ],
            ),
            // The server tells them once (it reads where they have been).
            if (watched != null &&
                watched.isAdult &&
                watched.id != engine.memberId &&
                watched.id != widget.initial?.memberId)
              Text(
                tr.arrivalAdultTold(watched.name),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            const SizedBox(height: 12),
            Text(tr.locationDays),
            Wrap(
              spacing: 6,
              children: [
                for (var day = 1; day <= 7; day++)
                  FilterChip(
                    label: Text(labels[day - 1]),
                    selected: _days.contains(day),
                    onSelected: (selected) => setState(
                      () => selected ? _days.add(day) : _days.remove(day),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  icon: const Icon(AppIcons.clock),
                  label: Text(tr.arrivalBy(_clockTime(_by))),
                  onPressed: () async {
                    final picked = await _pick(_by);
                    if (picked != null && mounted) {
                      setState(() => _by = picked);
                    }
                  },
                ),
                OutlinedButton.icon(
                  icon: const Icon(AppIcons.clock),
                  label: Text(tr.arrivalFrom(_clockTime(_start))),
                  onPressed: () async {
                    final picked = await _pick(_start);
                    if (picked != null && mounted) {
                      setState(() => _from = picked);
                    }
                  },
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              tr.arrivalFromHint,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<int>(
              isExpanded: true,
              initialValue: _grace,
              decoration: InputDecoration(labelText: tr.arrivalGrace),
              items: [
                for (final g in graces)
                  DropdownMenuItem(
                    value: g,
                    child: Text(tr.arrivalGraceMinutes(g)),
                  ),
              ],
              onChanged: (g) {
                if (g != null) setState(() => _grace = g);
              },
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(tr.arrivalSchoolDaysOnly),
              value: _school,
              onChanged: (v) => setState(() => _school = v),
            ),
            // Below, not as the tile's subtitle: that is cut after two lines.
            Text(
              tr.arrivalSchoolDaysOnlyHint,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            if (schoolHint != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  schoolHint,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            if (error != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  error,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
          ],
        ),
      ),
      actions: [
        if (widget.initial != null)
          TextButton(
            onPressed: () {
              engine.deleteArrivalWatch(widget.initial!.id);
              Navigator.pop(context);
            },
            child: Text(tr.arrivalRemove),
          ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr.commonCancel),
        ),
        FilledButton(
          onPressed: error == null && _member != null
              ? () => _save(engine)
              : null,
          child: Text(tr.commonSave),
        ),
      ],
    );
  }
}
