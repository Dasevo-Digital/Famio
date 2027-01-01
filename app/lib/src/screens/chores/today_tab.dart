part of '../chores_screens.dart';

class _TodayTab extends StatelessWidget {
  const _TodayTab({required this.engine});

  final SyncEngine engine;

  @override
  Widget build(BuildContext context) {
    final c = FamioColors.of(context);
    final color = c.strong(FamioSection.chores);
    final today = DateUtils.dateOnly(clock.now());
    final pending = engine.iAmAdult ? engine.pendingPoints : <PointEntry>[];
    final people = _people(engine, today);
    final shared = [
      for (final ch in engine.chores)
        if (engine.choreDue(ch, today) && engine.choreDoers(ch, today).isEmpty)
          ch,
    ];
    if (engine.chores.isEmpty && engine.routines.isEmpty && pending.isEmpty) {
      return EmptyHint(
        icon: AppIcons.trophy,
        color: color,
        text: engine.iAmAdult
            ? tr.choresNoChoresYetDecide
            : tr.choresNoChoresYetAsk,
        action: engine.iAmAdult
            ? ColorButton(
                label: tr.choresCreateFirstChore,
                color: color,
                icon: AppIcons.plus,
                onPressed: () => showChoreEditor(context),
              )
            : null,
      );
    }
    final holiday = engine.holidayOn(today);
    return ListView(
      padding: EdgeInsets.only(bottom: listBottomPadding(context)),
      children: [
        if (holiday != null) _HolidayBanner(holiday: holiday),
        if (pending.isNotEmpty) ...[
          ListHeading(tr.choresWaitingConfirmation, color: color),
          for (final e in pending)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: _PendingTile(entry: e, engine: engine),
            ),
        ],
        for (final person in people)
          _PersonToday(person: person, engine: engine, day: today),
        if (shared.isNotEmpty) ...[
          ListHeading(tr.shoppingEveryone),
          for (final chore in shared)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: _ChoreTile(
                chore: chore,
                engine: engine,
                day: today,
                forMember: null,
              ),
            ),
        ],
      ],
    );
  }
}

class _PendingTile extends StatelessWidget {
  const _PendingTile({required this.entry, required this.engine});

  final PointEntry entry;
  final SyncEngine engine;

  @override
  Widget build(BuildContext context) {
    final who = engine.member(entry.memberId);
    final c = FamioColors.of(context);
    return SoftCard(
      padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
      child: Row(
        children: [
          if (who != null) MemberAvatar(who, radius: 16),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  entry.kind == PointKind.reward
                      ? tr.choresNameWishesTitle(who?.name ?? '?', entry.title)
                      : '${who?.name ?? '?'}: ${entry.title}',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                Text(
                  entry.points > 0
                      ? tr.choresPointsPoints(entry.points)
                      // A wish takes points off: it costs what it says.
                      : tr.choresPointsPointsBalanceBalance(
                          entry.points.abs(),
                          engine.pointBalance(entry.memberId),
                        ),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: tr.choresDecline,
            color: c.danger,
            icon: const Icon(AppIcons.x),
            onPressed: () => engine.decidePoints(entry, approve: false),
          ),
          IconButton.filled(
            tooltip: tr.commonConfirm,
            style: IconButton.styleFrom(
              backgroundColor: c.strong(FamioSection.chores),
            ),
            icon: const Icon(AppIcons.check, color: Colors.white),
            onPressed: () => engine.decidePoints(entry, approve: true),
          ),
        ],
      ),
    );
  }
}

class _PersonToday extends StatelessWidget {
  const _PersonToday({
    required this.person,
    required this.engine,
    required this.day,
  });

  final FamilyMember person;
  final SyncEngine engine;
  final DateTime day;

  @override
  Widget build(BuildContext context) {
    final absence = engine.absenceOf(person.id, day);
    final collects = engine.collectsPoints(person.id);
    final routines = [
      if (absence == null)
        for (final r in engine.routinesFor(person.id, day))
          // Those for everybody are the children's; an adult is here for a
          // chore (#726).
          if (collects || r.memberId == person.id) r,
    ];
    final chores = absence == null || absence.substituteId != null
        ? engine.choresOf(person.id, day)
        : <Chore>[];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 18, 4, 8),
          child: Row(
            children: [
              MemberAvatar(person, radius: 16),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      person.name,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    if (absence != null)
                      Text(
                        absence.substituteId == null
                            ? tr.absenceAway
                            : tr.absenceRepresentedBy(
                                engine.member(absence.substituteId!)?.name ??
                                    tr.absenceUnknownMember,
                              ),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                  ],
                ),
              ),
              // Guests receive no points: no balance of zero (#545).
              if (collects && !engine.iAmGuest)
                _PointsChip(engine.pointBalance(person.id)),
            ],
          ),
        ),
        if (routines.isEmpty && chores.isEmpty)
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 4),
            child: Text(
              tr.kioskFreeToday,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ),
        for (final r in routines)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: _RoutineTile(
              routine: r,
              engine: engine,
              day: day,
              memberId: person.id,
            ),
          ),
        for (final chore in chores)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: _ChoreTile(
              chore: chore,
              engine: engine,
              day: day,
              forMember: engine.effectiveAssignee(person.id, day),
            ),
          ),
      ],
    );
  }
}

class _ChoreTile extends StatelessWidget {
  const _ChoreTile({
    required this.chore,
    required this.engine,
    required this.day,
    required this.forMember,
  });

  final Chore chore;
  final SyncEngine engine;
  final DateTime day;

  /// Whose turn it is; null for chores anyone may do.
  final String? forMember;

  Future<void> _toggle(BuildContext context, PointEntry? done) async {
    // A declined one is not ticked: ticking asks for the points again
    // (#581), as the server lets children do with their own.
    if (done != null && done.status != PointStatus.rejected) {
      // Confirmed points only adults take back.
      if (done.status == PointStatus.approved && !engine.iAmAdult) return;
      engine.undoChore(chore, day);
      return;
    }
    var who = forMember;
    if (who == null) {
      final me = engine.me;
      if (me != null && me.role != MemberRole.adult) {
        who = me.id;
      } else {
        who = await _pickMember(context, engine, tr.choresWhoDid);
      }
    }
    if (who == null) return;
    engine.completeChore(chore, day, who);
    if (context.mounted && engine.me?.role == MemberRole.child) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(tr.choresGreatParentsWillConfirm)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = FamioColors.of(context);
    final theme = Theme.of(context);
    final done = engine.choreCompletion(chore, day);
    final canTick =
        !engine.iAmGuest &&
        (engine.iAmAdult || forMember == null || forMember == engine.memberId);
    // A declined request only its own child asks for again (or an adult).
    final mayAsk =
        done?.status != PointStatus.rejected ||
        engine.iAmAdult ||
        done!.memberId == engine.memberId;
    // Nothing to confirm without points (#726).
    final isDone =
        done != null &&
        done.status != PointStatus.rejected &&
        !engine.awaitsDecision(done);
    final who = done?.memberId ?? forMember;
    final earns = who == null || engine.collectsPoints(who);
    final status = switch (done?.status) {
      null => chore.repeat == ChoreRepeat.weekly ? tr.choresWeek : null,
      PointStatus.pending when !isDone => tr.choresWaitingConfirmation2,
      PointStatus.approved || PointStatus.pending => tr.choresDone(
        done!.memberId != forMember
            ? tr.choresName(engine.member(done.memberId)?.name ?? '?')
            : '',
      ),
      PointStatus.rejected => tr.choresDeclined,
    };
    return SoftCard(
      padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
      onTap: engine.iAmAdult
          ? () => showChoreEditor(context, chore: chore)
          : null,
      child: Row(
        children: [
          Text(chore.emoji, style: const TextStyle(fontSize: 30)),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  chore.title,
                  style: theme.textTheme.titleMedium?.copyWith(
                    decoration: isDone ? TextDecoration.lineThrough : null,
                  ),
                ),
                if ([if (earns) '+${chore.points} ⭐', ?status].join(' · ')
                    case final line when line.isNotEmpty)
                  Text(line, style: theme.textTheme.bodySmall),
              ],
            ),
          ),
          if (canTick)
            RoundCheck(
              label: chore.title,
              value: done != null && done.status != PointStatus.rejected,
              color: done?.status == PointStatus.pending && !isDone
                  ? c.inkSoft
                  : c.strong(FamioSection.chores),
              size: 34,
              onChanged: mayAsk ? (_) => _toggle(context, done) : null,
            ),
        ],
      ),
    );
  }
}

Future<String?> _pickMember(
  BuildContext context,
  SyncEngine engine,
  String title,
) => showDialog<String>(
  context: context,
  builder: (context) => SimpleDialog(
    title: Text(title),
    children: [
      for (final m in engine.pointCollectors)
        SimpleDialogOption(
          onPressed: () => Navigator.pop(context, m.id),
          child: Row(
            children: [
              MemberAvatar(m),
              const SizedBox(width: 12),
              Text(m.name),
            ],
          ),
        ),
    ],
  ),
);

// --- chores --------------------------------------------------------------------

String _choreSchedule(Chore chore, SyncEngine engine) {
  final when = switch (chore.repeat) {
    ChoreRepeat.once =>
      chore.date == null
          ? tr.choresOnce
          : tr.choresDate(DateFormat.MMMEd(appLanguage).format(chore.date!)),
    ChoreRepeat.weekly => tr.choresOnceWeek,
    ChoreRepeat.daily =>
      chore.weekdays.isEmpty || chore.weekdays.length == 7
          ? tr.eventRepeatDaily
          : (chore.weekdays.toList()..sort())
                .map((d) => _weekdayShort[d - 1])
                .join(', '),
  };
  // Who left the family is passed over (#726).
  final names = [for (final id in chore.memberIds) ?engine.member(id)?.name];
  final who = names.isEmpty
      ? tr.commonEveryoneLower
      : chore.rotate && names.length > 1
      ? tr.choresTakingTurnsNames(names.join(' → '))
      : names.join(', ');
  return '$when · $who';
}
