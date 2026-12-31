part of '../kids_screens.dart';

class _Timeline extends StatelessWidget {
  const _Timeline({
    required this.child,
    required this.entries,
    required this.color,
  });

  final Child child;
  final List<ChildEntry> entries;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final horizon = DateUtils.addDaysToDate(today, 183);
    final ageMonths = child.ageInMonths(now);
    final reached = {
      for (final e in entries)
        if (e.kind == ChildEntryKind.milestone) e.refId,
    };

    final upcoming = <_TimelineItem>[
      for (final d in [
        ...checkupPlan(child, entries, now),
        ...vaccinationPlan(child, entries, now),
      ])
        if (d.appointment case final a?)
          _TimelineItem(
            date: a.appointmentAt,
            title: d.isCheckup ? d.title : tr.dueVaccination(d.title),
            subtitle: a.date.isBefore(today)
                ? tr.timelineAppointmentWasDone
                : [
                    // The text begins with a space for joining after a date.
                    if (a.time != null) tr.remindersTime(a.time).trim(),
                    tr.commonEvent,
                  ].join(' · '),
            icon: d.isCheckup ? AppIcons.stethoscope : AppIcons.syringe,
            color: const Color(0xFF3587D6),
            due: d,
            future: true,
          )
        else if (!d.optional &&
            (d.open ||
                (d.state == DueState.upcoming && d.from.isBefore(horizon))))
          _TimelineItem(
            date: d.from,
            title: d.isCheckup ? d.title : tr.dueVaccination(d.title),
            subtitle: d.open
                ? tr.timelineDueNowSubtitle(d.subtitle)
                : d.subtitle,
            icon: d.isCheckup ? AppIcons.stethoscope : AppIcons.syringe,
            color: d.open
                ? Theme.of(context).colorScheme.error
                : FamioColors.of(context).inkSoft,
            due: d,
            future: true,
          ),
      for (final m in milestonesFor(child.sex))
        if (!reached.contains(m.id) && milestoneIsUpcoming(m, ageMonths))
          _TimelineItem(
            date: child.ageDate(m.fromMonth),
            title: m.title,
            subtitle: tr.timelineTypicallyBetween(
              _windowAge(m.fromMonth),
              _windowAge(m.toMonth),
            ),
            icon: AppIcons.star,
            color: FamioColors.of(context).inkSoft,
            future: true,
          ),
      for (final p in developmentPhasesFor(child.sex))
        if (phaseIsUpcoming(p, ageMonths.toDouble()))
          _TimelineItem(
            date: child.ageDate(p.fromMonth),
            title: p.title,
            subtitle: tr.timelinePhase(
              _windowAge(p.fromMonth),
              _windowAge(p.toMonth),
            ),
            icon: AppIcons.sparkle,
            color: FamioColors.of(context).inkSoft,
            info: p.info,
            future: true,
          ),
    ]..sort((a, b) => a.date.compareTo(b.date));

    final past = [
      for (final e in entries)
        if (!e.planned)
          () {
            final (icon, c) = _entryLook(e.kind, color);
            return _TimelineItem(
              date: e.date,
              title: _entryTitle(e),
              subtitle: e.note.isEmpty ? null : e.note,
              icon: icon,
              color: c,
              photos: e.photos,
              entry: e,
            );
          }(),
    ]..sort((a, b) => b.date.compareTo(a.date));

    return ListView(
      padding: EdgeInsets.only(top: 8, bottom: listBottomPadding(context)),
      children: [
        if (upcoming.isNotEmpty) ...[
          ListHeading(tr.tasksComingUp),
          // Booked appointments always, other suggestions only the next
          // few: check-ups and vaccinations, milestones and phases each get
          // their own share so that many milestones never push out a
          // check-up.
          for (final item in [
            ...upcoming.where((i) => i.due?.appointment != null),
            ...upcoming
                .where((i) => i.due != null && i.due!.appointment == null)
                .take(6),
            ...upcoming.where((i) => i.due == null && i.info == null).take(4),
            ...upcoming.where((i) => i.info != null).take(2),
          ]..sort((a, b) => a.date.compareTo(b.date)))
            _TimelineRow(item: item, child: child),
        ],
        _TodayMarker(color: color, label: tr.timelineTodayAge(ageLabel(child))),
        if (past.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(44, 8, 16, 8),
            child: Text(
              tr.timelineNoEntriesYetTap,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        for (final (i, item) in past.indexed) ...[
          if (i == 0 || _ageGroup(past[i - 1].date) != _ageGroup(item.date))
            Padding(
              padding: const EdgeInsets.fromLTRB(44, 14, 0, 4),
              child: Text(
                _ageGroup(item.date),
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  color: FamioColors.of(context).text(color),
                ),
              ),
            ),
          _TimelineRow(item: item, child: child),
        ],
        _TimelineRow(
          item: _TimelineItem(
            date: child.birthDate,
            title: tr.timelineBirth,
            subtitle: tr.timelineWelcomeName(child.name),
            icon: AppIcons.babyCarriage,
            color: color,
          ),
          child: child,
          last: true,
        ),
      ],
    );
  }

  String _ageGroup(DateTime date) {
    final months = child.ageInMonths(date);
    if (months < 1) return tr.timelineFirstWeeks;
    if (months < 12) return tr.kidsAtMonths(months);
    final years = months ~/ 12;
    return years == 1 ? tr.timeline2ndYear : tr.timelineYearsYears(years);
  }
}

class _TodayMarker extends StatelessWidget {
  const _TodayMarker({required this.color, required this.label});

  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    final c = FamioColors.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: Row(
        children: [
          Container(
            width: 32,
            height: 32,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            child: const Icon(AppIcons.sun, color: Colors.white, size: 18),
          ),
          const SizedBox(width: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Text(
              label,
              style: Theme.of(context).textTheme.labelLarge?.copyWith(
                color: c.text(
                  color,
                  on: Color.alphaBlend(
                    color.withValues(alpha: 0.15),
                    c.background,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TimelineRow extends StatelessWidget {
  const _TimelineRow({
    required this.item,
    required this.child,
    this.last = false,
  });

  final _TimelineItem item;
  final Child child;
  final bool last;

  @override
  Widget build(BuildContext context) {
    final c = FamioColors.of(context);
    final theme = Theme.of(context);
    final entry = item.entry;
    final due = item.due;
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 32,
            child: Column(
              children: [
                Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    color: item.future
                        ? c.surface
                        : item.color.withValues(alpha: 0.16),
                    shape: BoxShape.circle,
                    border: item.future
                        ? Border.all(color: c.line, width: 2)
                        : null,
                  ),
                  child: Icon(item.icon, size: 17, color: item.color),
                ),
                if (!last) Expanded(child: Container(width: 3, color: c.line)),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: GestureDetector(
                onTap: entry != null
                    ? () => showEntryEditor(
                        context,
                        child: child,
                        kind: entry.kind,
                        existing: entry,
                      )
                    : due != null
                    ? () => showDueActions(context, child, due)
                    : item.info != null
                    ? () => _showPhaseInfo(context, item.title, item.info!)
                    : null,
                child: Opacity(
                  opacity: item.future ? 0.75 : 1,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(item.title, style: theme.textTheme.titleMedium),
                      Text(
                        [
                          entry?.dateUnknown == true
                              ? tr.kidsDateUnknown
                              : _date.format(item.date),
                          ?item.subtitle,
                        ].join(' · '),
                        style: theme.textTheme.bodySmall,
                      ),
                      if (item.photos.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        SizedBox(
                          height: 110,
                          child: ListView.separated(
                            scrollDirection: Axis.horizontal,
                            itemCount: item.photos.length,
                            separatorBuilder: (_, _) =>
                                const SizedBox(width: 8),
                            itemBuilder: (context, i) => Semantics(
                              container: true,
                              button: true,
                              label: openFileLabel(item.photos[i]),
                              child: GestureDetector(
                                onTap: () => openFileRef(
                                  context,
                                  item.photos[i],
                                  gallery: item.photos,
                                ),
                                child: SizedBox(
                                  width: 110,
                                  child: CachedImage(
                                    item.photos[i],
                                    thumb: 480,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// --- milestones --------------------------------------------------------------
