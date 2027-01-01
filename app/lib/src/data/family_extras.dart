import 'package:famio_client/famio_client.dart';

import 'concerns.dart';
import 'edit_merge.dart';
import 'family_data.dart';
import '../l10n.dart';

/// Typed access to the modules added in 0.13: chores, points and pocket
/// money, routines, event comments, polls, list templates, the pantry and
/// medication plans.
extension FamilyExtras on SyncEngine {
  /// The signed-in member (null until the member list arrived).
  FamilyMember? get me => member(memberId);

  MemberRole get myRole => me?.role ?? MemberRole.adult;

  bool get iAmAdult => myRole == MemberRole.adult;

  /// Whose reminder a payment is: who pays it, else (also when that account
  /// is gone) every adult who sees it.
  bool subscriptionIsMine(Subscription a) =>
      a.memberId == null ? iAmAdult : concernsMe([a.memberId]);

  bool get iAmGuest => myRole == MemberRole.guest;

  /// Whether this member sets up, changes or removes an expected arrival
  /// of [memberId] (#628): every adult that of the children and their own,
  /// an adult's only the admins too, since it reads where they have been.
  bool mayWatchArrivalOf(String memberId) =>
      iAmAdult &&
      (memberId == this.memberId ||
          (me?.isAdmin ?? false) ||
          !(member(memberId)?.isAdult ?? true));

  /// Whether this member may change [collection] at all: the server undoes
  /// the rest after the next sync without a word (`RecordStore.mayWrite`),
  /// so the app does not offer it. Guests tick off and chat, children do
  /// not manage what [Collections.adultOnly] holds.
  bool mayWrite(String collection) => switch (myRole) {
    MemberRole.adult || MemberRole.service => true,
    MemberRole.guest =>
      collection == Collections.tasks ||
          Collections.guestWritable.contains(collection),
    MemberRole.child => !Collections.adultOnly.contains(collection),
  };

  /// Whether this member may switch "Privat" for [existing] (null: a new
  /// appointment): children only for their own, entered by them with nobody
  /// else taking part (the server keeps the flag of other appointments).
  bool mayChangeConfidential(CalendarEvent? existing) =>
      myRole != MemberRole.child ||
      existing == null ||
      CalendarEvent.childOwns(
        record(Collections.events, existing.id)?.data ?? const {},
        memberId,
      );

  /// Whether this member may take others out of [existing] (null: a new
  /// appointment): children only in appointments they decide about, i.e.
  /// entered and, if confidential, made so themselves (the server puts the
  /// others back otherwise).
  bool mayRemoveParticipants(CalendarEvent? existing) =>
      myRole != MemberRole.child ||
      existing == null ||
      CalendarEvent.childEntered(
        record(Collections.events, existing.id)?.data ?? const {},
        memberId,
      );

  /// Whether this member may name single people taking part in [existing]
  /// (null: a new appointment): children not in an appointment of the
  /// whole family they did not enter, which naming themselves would take
  /// from everyone else (the server keeps it the family's, #559).
  bool mayNameParticipants(CalendarEvent? existing) {
    if (myRole != MemberRole.child || existing == null) return true;
    final data = record(Collections.events, existing.id)?.data ?? const {};
    return CalendarEvent.childEntered(data, memberId) ||
        (data['memberIds'] as List? ?? const []).isNotEmpty;
  }

  /// Whom this member may add to [existing] as taking part or driving:
  /// null for anybody. In a confidential appointment someone else entered
  /// or made confidential, children add nobody new (the server drops them,
  /// #551).
  Set<String>? participantsAllowed(CalendarEvent? existing) {
    if (myRole != MemberRole.child || existing == null) return null;
    final stored = record(Collections.events, existing.id);
    final data = stored?.data ?? const <String, Object?>{};
    if (data['confidential'] != true ||
        CalendarEvent.childEntered(data, memberId)) {
      return null;
    }
    return {
      ?stored?.updatedBy,
      for (final id in data['memberIds'] as List? ?? const [])
        if (id is String) id,
      if (data['bringerId'] case final String id) id,
      if (data['pickerId'] case final String id) id,
    };
  }

  /// Whether this member may change or delete single dates of the series
  /// [existing]: children only of series they entered (#416).
  bool mayChangeOccurrences(CalendarEvent? existing) =>
      mayRemoveParticipants(existing);

  /// Whether this member decides who sees an entry stored with
  /// [visibleTo]: children only for new entries and their own private ones
  /// (the server keeps the audience of everything else as it is).
  bool mayChooseAudience({required bool isNew, List<String>? visibleTo}) =>
      myRole != MemberRole.child ||
      isNew ||
      (visibleTo != null &&
          visibleTo.length == 1 &&
          visibleTo.single == memberId);

  /// Whether this member may change and delete [existing] (null: a new
  /// task): guests only tasks they created themselves (see
  /// [Task.createdByKey]); of the others the server keeps only their ticks
  /// (#365). Tasks from before the key are not a guest's own.
  bool mayChangeTask(Task? existing) =>
      myRole != MemberRole.guest ||
      existing == null ||
      Task.createdBy(
        record(Collections.tasks, existing.id)?.data ?? const {},
        memberId,
      );

  /// Whether this member may change or delete the stored record [id] of a
  /// child's entries or log, or an intake: children only what they wrote
  /// themselves (the server keeps what others wrote, #539).
  bool mayChangeHealthRecord(String collection, String id) =>
      myRole != MemberRole.child ||
      record(collection, id)?.updatedBy == memberId;

  List<FamilyMember> get kidMembers =>
      members.where((m) => m.role == MemberRole.child).toList();

  /// Who collects points: children, or everyone if the family has none.
  List<FamilyMember> get pointCollectors {
    final kids = kidMembers;
    return kids.isNotEmpty
        ? kids
        : members.where((m) => m.role != MemberRole.guest).toList();
  }

  bool collectsPoints(String memberId) =>
      pointCollectors.any((m) => m.id == memberId);

  // --- chores ---------------------------------------------------------------

  List<Chore> get chores => parsed(
    Collections.chores,
    'chores by title',
    Chore.fromRecord,
    sort: (a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
  ).toList();

  void saveChore(Chore c) => put(Collections.chores, c.id, c.toData());

  /// Whether [chore] is due on [day]: not on a family holiday.
  bool choreDue(Chore chore, DateTime day) =>
      holidayOn(day) == null && chore.dueOn(day);

  /// Who is in the family, to pass over who left (#726); null as long as
  /// the list has not arrived.
  Set<String>? get presentIds {
    final ids = {for (final m in members) m.id};
    return ids.isEmpty ? null : ids;
  }

  /// Who does [chore] on [day]; empty when anyone may.
  List<String> choreDoers(Chore chore, DateTime day) =>
      chore.doersOn(day, members: presentIds);

  /// The chores [memberId] has on [day], not those anyone may do.
  List<Chore> choresOf(String memberId, DateTime day) => [
    for (final chore in chores)
      if (choreDue(chore, day) && choreDoers(chore, day).contains(memberId))
        chore,
  ];

  /// Who is shown with the chores of [day]: who collects points, and
  /// everybody else who has one that day (not away without a substitute).
  /// In a family with children an adult's chore was nowhere to be seen
  /// (#726).
  List<FamilyMember> choreMembers(DateTime day) => [
    ...pointCollectors,
    for (final m in members)
      if (!collectsPoints(m.id) &&
          choresOf(m.id, day).isNotEmpty &&
          effectiveAssignee(m.id, day) != null)
        m,
  ];

  // --- holidays -------------------------------------------------------------

  List<Vacation> get vacations => parsed(
    Collections.vacations,
    'vacations by start',
    Vacation.fromRecord,
    sort: (a, b) => a.from.compareTo(b.from),
  ).toList();

  /// The family holiday [day] falls into: chores and routines are not due,
  /// no one is reminded of the bins.
  Vacation? holidayOn(DateTime day) => vacationOn(vacations, day);

  void saveVacation(Vacation v) => put(Collections.vacations, v.id, v.toData());

  void deleteVacation(String id) => delete(Collections.vacations, id);

  // --- personal absences ----------------------------------------------------

  List<MemberAbsence> get absences => parsed(
    Collections.absences,
    'absences by start',
    MemberAbsence.fromRecord,
    sort: (a, b) => a.from.compareTo(b.from),
  ).toList();

  MemberAbsence? absenceOf(String memberId, DateTime day) =>
      absenceFor(absences, memberId, day);

  /// What somebody else's substitute may see is kept as the server keeps
  /// it (see [MemberAbsence.withConsent]).
  void saveAbsence(MemberAbsence absence) => put(
    Collections.absences,
    absence.id,
    MemberAbsence.withConsent(
      absence.toData(),
      writerId: memberId,
      before: record(Collections.absences, absence.id)?.data,
    ),
  );

  void deleteAbsence(String id) => delete(Collections.absences, id);

  /// A personal absence does not rewrite the original assignment. It only
  /// changes who takes care of it for the covered day.
  String? effectiveAssignee(String? memberId, DateTime day) {
    if (memberId == null) return null;
    final absence = absenceOf(memberId, day);
    return absence == null ? memberId : absence.substituteId;
  }

  /// A task the substitute does not get to see stays with the member
  /// (#715); without a server everybody's are on this device anyway.
  List<String> effectiveTaskAssignees(Task task, DateTime day) => {
    for (final assigned in task.assigneeIds)
      ?switch (absenceOf(assigned, day)) {
        final absence?
            when absence.substituteId == null ||
                local ||
                RecordVisibility.handedOver(
                  task.visibleTo,
                  assigned,
                  absence,
                  members: [for (final m in members) m.id],
                ) =>
          absence.substituteId,
        _ => assigned,
      },
  }.toList();

  bool taskIsAssignedTo(Task task, String memberId, {DateTime? on}) {
    final day = on ?? task.due ?? task.remindAt ?? DateTime.now();
    return effectiveTaskAssignees(task, day).contains(memberId);
  }

  // --- emergency facts of adults --------------------------------------------

  /// What [memberId] noted for emergencies; null if nothing, and always on
  /// the devices of children and guests (the server sends it to adults
  /// only).
  MemberEmergency? memberEmergency(String memberId) {
    final r = record(Collections.memberEmergency, memberId);
    return r == null ? null : MemberEmergency.fromRecord(r);
  }

  /// Only the own one: the server refuses others.
  void saveMemberEmergency(MemberEmergency e) =>
      put(Collections.memberEmergency, e.memberId, e.toData());

  void deleteChore(String id) => delete(Collections.chores, id);

  /// The entry recording that [chore] was done in the period of [day].
  PointEntry? choreCompletion(Chore chore, DateTime day) {
    final r = record(Collections.pointEntries, chore.completionId(day));
    return r == null ? null : PointEntry.fromRecord(r);
  }

  /// Whether [e] waits for an adult. An adult's chore without points does
  /// not: it is done, also when the wall display, which may only ask, wrote
  /// it (#726).
  bool awaitsDecision(PointEntry e) =>
      e.status == PointStatus.pending &&
      !(e.kind == PointKind.chore &&
          e.points == 0 &&
          member(e.memberId)?.role != MemberRole.child);

  /// Ticks [chore] off for [memberId]: children ask for the points, adults
  /// get them right away. Who collects none only ticks it off.
  /// With [asRequest] (the shared wall display) adults confirm it later.
  void completeChore(
    Chore chore,
    DateTime day,
    String memberId, {
    bool asRequest = false,
  }) {
    final byChild =
        asRequest || (member(memberId)?.role == MemberRole.child && !iAmAdult);
    final entry = PointEntry(
      id: chore.completionId(day),
      memberId: memberId,
      points: collectsPoints(memberId) ? chore.points : 0,
      title: chore.title,
      kind: PointKind.chore,
      at: DateTime.now(),
      refId: chore.id,
      status: byChild ? PointStatus.pending : PointStatus.approved,
      decidedBy: byChild ? null : this.memberId,
    );
    put(Collections.pointEntries, entry.id, entry.toData());
  }

  void undoChore(Chore chore, DateTime day) =>
      delete(Collections.pointEntries, chore.completionId(day));

  // --- points & rewards -----------------------------------------------------

  List<PointEntry> get pointEntries => parsed(
    Collections.pointEntries,
    'point entries newest first',
    PointEntry.fromRecord,
    sort: (a, b) => b.at.compareTo(a.at),
  ).toList();

  List<PointEntry> pointsOf(String memberId) =>
      pointEntries.where((e) => e.memberId == memberId).toList();

  int pointBalance(String memberId) => pointsOf(
    memberId,
  ).where((e) => e.counts).fold(0, (sum, e) => sum + e.points);

  /// What [memberId] may still wish for: [pointBalance] less what open
  /// wishes ask for (the server turns down wishes beyond it, #377).
  int availablePoints(String memberId) =>
      PointEntry.available(pointsOf(memberId), memberId);

  /// Points [memberId]'s open wishes ask for.
  int reservedPoints(String memberId) =>
      pointBalance(memberId) - availablePoints(memberId);

  /// Requests waiting for an adult.
  List<PointEntry> get pendingPoints =>
      pointEntries.where(awaitsDecision).toList();

  void savePointEntry(PointEntry e) =>
      put(Collections.pointEntries, e.id, e.toData());

  void deletePointEntry(String id) => delete(Collections.pointEntries, id);

  void decidePoints(PointEntry e, {required bool approve}) => savePointEntry(
    e.decide(approve ? PointStatus.approved : PointStatus.rejected, memberId),
  );

  List<Reward> get rewards => parsed(
    Collections.rewards,
    'rewards by cost',
    Reward.fromRecord,
    sort: (a, b) => a.cost.compareTo(b.cost),
  ).toList();

  void saveReward(Reward r) => put(Collections.rewards, r.id, r.toData());

  void deleteReward(String id) => delete(Collections.rewards, id);

  /// Exchanges points for [reward]: a wish for children, booked directly
  /// by adults.
  void redeem(Reward reward, String forMember) {
    final asRequest = !iAmAdult;
    final entry = PointEntry(
      id: newId(),
      memberId: forMember,
      points: -reward.cost,
      title: '${reward.emoji} ${reward.title}',
      kind: PointKind.reward,
      at: DateTime.now(),
      refId: reward.id,
      status: asRequest ? PointStatus.pending : PointStatus.approved,
      decidedBy: asRequest ? null : memberId,
    );
    savePointEntry(entry);
  }

  // --- pocket money ----------------------------------------------------------

  Allowance? allowance(String memberId) {
    final r = record(Collections.allowances, memberId);
    return r == null ? null : Allowance.fromRecord(r);
  }

  void saveAllowance(Allowance a) =>
      put(Collections.allowances, a.memberId, a.toData());

  List<MoneyEntry> moneyOf(String memberId) => parsed(
    Collections.moneyEntries,
    'money entries newest first',
    MoneyEntry.fromRecord,
    sort: (a, b) => b.at.compareTo(a.at),
  ).where((e) => e.memberId == memberId).toList();

  int moneyBalance(String memberId) =>
      moneyOf(memberId).fold(0, (sum, e) => sum + e.cents);

  void saveMoneyEntry(MoneyEntry e) =>
      put(Collections.moneyEntries, e.id, e.toData());

  void deleteMoneyEntry(String id) => delete(Collections.moneyEntries, id);

  // --- savings goals --------------------------------------------------------

  List<SavingsGoal> savingsGoals(String memberId) => parsed(
    Collections.savingsGoals,
    'savings goals by target',
    SavingsGoal.fromRecord,
    sort: (a, b) => a.targetCents.compareTo(b.targetCents),
  ).where((g) => g.memberId == memberId).toList();

  void saveSavingsGoal(SavingsGoal g) =>
      put(Collections.savingsGoals, g.id, g.toData());

  void deleteSavingsGoal(String id) => delete(Collections.savingsGoals, id);

  /// Bought: the amount goes off the pocket money, the goal is done.
  void buySavingsGoal(SavingsGoal g) {
    saveMoneyEntry(
      MoneyEntry(
        id: newId(),
        memberId: g.memberId,
        cents: -g.targetCents,
        at: DateTime.now(),
        kind: MoneyKind.spent,
        note: '${g.emoji} ${g.title}',
      ),
    );
    deleteSavingsGoal(g.id);
  }

  /// Turns [points] into pocket money at the member's rate.
  void convertPoints(String memberId, int points) {
    final rate = allowance(memberId)?.centsPerPoint ?? 0;
    if (rate <= 0 || points <= 0) return;
    final now = DateTime.now();
    savePointEntry(
      PointEntry(
        id: newId(),
        memberId: memberId,
        points: -points,
        title: tr.extrasExchangedPocketMoney,
        kind: PointKind.payout,
        at: now,
        decidedBy: this.memberId,
      ),
    );
    saveMoneyEntry(
      MoneyEntry(
        id: newId(),
        memberId: memberId,
        cents: points * rate,
        at: now,
        kind: MoneyKind.points,
        note: tr.extrasPointsPoints(points),
      ),
    );
  }

  // --- routines ---------------------------------------------------------------

  List<Routine> get routines => parsed(
    Collections.routines,
    'routines by time',
    Routine.fromRecord,
    sort: (a, b) => (a.time ?? '99').compareTo(b.time ?? '99'),
  ).toList();

  void saveRoutine(Routine r) => put(Collections.routines, r.id, r.toData());

  void deleteRoutine(String id) => delete(Collections.routines, id);

  /// Routines [memberId] has on [day]; none on a family holiday.
  List<Routine> routinesFor(String memberId, DateTime day) =>
      holidayOn(day) != null
      ? const []
      : routines
            .where(
              (r) =>
                  r.dueOn(day) &&
                  (r.memberId == null || r.memberId == memberId),
            )
            .toList();

  RoutineRun routineRun(Routine routine, DateTime day, String memberId) {
    final id = routine.runId(day, memberId);
    final r = _theirs(Collections.routineRuns, id, memberId);
    return r == null
        ? RoutineRun(
            id: id,
            routineId: routine.id,
            memberId: memberId,
            day: DateTime(day.year, day.month, day.day),
          )
        : RoutineRun.fromRecord(r);
  }

  /// Ticks a step; finishing all steps earns the routine's points.
  void toggleRoutineStep(
    Routine routine,
    DateTime day,
    String memberId,
    String stepId,
  ) {
    final run = routineRun(routine, day, memberId);
    final done = {...run.done};
    done.contains(stepId) ? done.remove(stepId) : done.add(stepId);
    put(
      Collections.routineRuns,
      run.id,
      RoutineRun(
        id: run.id,
        routineId: routine.id,
        memberId: memberId,
        day: run.day,
        done: done,
      ).toData(),
    );
    if (routine.points <= 0) return;
    final pointsId = routine.pointsId(day, memberId);
    final complete = routine.steps.every((s) => done.contains(s.id));
    final existing = _theirs(Collections.pointEntries, pointsId, memberId);
    if (complete && existing == null) {
      final byChild = !iAmAdult;
      savePointEntry(
        PointEntry(
          id: pointsId,
          memberId: memberId,
          points: routine.points,
          title: '${routine.emoji} ${routine.title}',
          kind: PointKind.routine,
          at: DateTime.now(),
          refId: routine.id,
          status: byChild ? PointStatus.pending : PointStatus.approved,
          decidedBy: byChild ? null : this.memberId,
        ),
      );
    } else if (!complete && existing != null) {
      final entry = PointEntry.fromRecord(existing);
      // Confirmed points stay; an open request is withdrawn.
      if (entry.status == PointStatus.pending || iAmAdult) {
        deletePointEntry(existing.id);
      }
    }
  }

  /// The routine's entry [id], also under the name it had before; that one
  /// may be another child's (see [Routine.idBefore]).
  SyncRecord? _theirs(String collection, String id, String memberId) {
    final r = record(collection, id);
    if (r != null) return r;
    final before = record(collection, Routine.idBefore(id, memberId));
    return before?.data['memberId'] == memberId ? before : null;
  }

  // --- event comments ---------------------------------------------------------

  List<EventComment> eventComments(String eventId) => parsed(
    Collections.eventComments,
    'event comments oldest first',
    EventComment.fromRecord,
    sort: (a, b) => a.at.compareTo(b.at),
  ).where((c) => c.eventId == eventId).toList();

  void addEventComment(String eventId, String text) {
    final c = EventComment(
      id: newId(),
      eventId: eventId,
      authorId: memberId,
      at: DateTime.now(),
      text: text,
    );
    put(Collections.eventComments, c.id, c.toData());
  }

  void deleteEventComment(String id) => delete(Collections.eventComments, id);

  // --- polls --------------------------------------------------------------------

  void sendPoll(String chatId, Poll poll) {
    final message = ChatMessage(
      id: newId(),
      chatId: chatId,
      authorId: memberId,
      sentAt: DateTime.now(),
      poll: poll,
      visibleTo: chatAudience(chatId),
    );
    put(Collections.chatMessages, message.id, message.toData());
    markChatRead(chatId, at: message.sentAt);
  }

  void closePoll(ChatMessage message) => put(
    Collections.chatMessages,
    message.id,
    ChatMessage(
      id: message.id,
      chatId: message.chatId,
      authorId: message.authorId,
      sentAt: message.sentAt,
      text: message.text,
      poll: message.poll?.close(),
      visibleTo: message.visibleTo,
    ).toData(),
  );

  List<PollVote> pollVotes(String messageId) => [
    for (final r in records(Collections.pollVotes))
      if (r.data['messageId'] == messageId) PollVote.fromRecord(r),
  ];

  void vote(ChatMessage message, List<String> optionIds) {
    final id = PollVote.idFor(message.id, memberId);
    if (optionIds.isEmpty) {
      delete(Collections.pollVotes, id);
      return;
    }
    put(
      Collections.pollVotes,
      id,
      PollVote(
        messageId: message.id,
        memberId: memberId,
        optionIds: optionIds,
      ).toData(visibleTo: chatAudience(message.chatId)),
    );
  }

  // --- list templates -------------------------------------------------------------

  List<ListTemplate> get listTemplates => parsed(
    Collections.listTemplates,
    'list templates by name',
    ListTemplate.fromRecord,
    sort: (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
  ).toList();

  void saveListTemplate(ListTemplate t) =>
      put(Collections.listTemplates, t.id, t.toData());

  void deleteListTemplate(String id) => delete(Collections.listTemplates, id);

  /// Creates a new list with the template's items; returns its id.
  String listFromTemplate(ListTemplate t, {String? name}) {
    final list = ShoppingList(
      id: newId(),
      name: name ?? t.listName,
      packing: t.packing,
    );
    saveShoppingList(list);
    for (final item in t.items) {
      saveShoppingItem(
        ShoppingItem(
          id: newId(),
          listId: list.id,
          name: item.name,
          quantity: item.quantity,
          category: item.category,
        ),
      );
    }
    return list.id;
  }

  /// The packing list for [event] (the trip), if there is one.
  ShoppingList? packingListOf(String eventId) =>
      shoppingLists.where((l) => l.eventId == eventId).firstOrNull;

  /// Creates a packing list for [event] from [t]: everyone's things once,
  /// the rest once per member in [memberIds] (children's things only for
  /// children). Without members every entry comes once.
  String packingListFor(
    CalendarEvent event,
    ListTemplate t, {
    List<String> memberIds = const [],
  }) {
    final list = ShoppingList(
      id: newId(),
      name: '🧳 ${event.title}',
      packing: true,
      eventId: event.id,
    );
    saveShoppingList(list);
    final people = [for (final id in memberIds) ?member(id)];
    final kids = people.where((m) => m.isChild).toList();
    for (final item in t.items) {
      final List<String?> owners;
      if (people.isEmpty || sharedPackingCategories.contains(item.category)) {
        owners = [null];
      } else if (item.category == 'Kinder') {
        owners = kids.isEmpty ? [null] : [for (final k in kids) k.id];
      } else {
        owners = [for (final p in people) p.id];
      }
      for (final owner in owners) {
        saveShoppingItem(
          ShoppingItem(
            id: newId(),
            listId: list.id,
            name: item.name,
            quantity: item.quantity,
            category: item.category,
            memberId: owner,
          ),
        );
      }
    }
    return list.id;
  }

  /// Saves the items of a list as a template (unticked).
  /// One of the same name is replaced: whoever saves the holiday list each
  /// year had one more template each time (#704).
  ListTemplate templateFromList(ShoppingList list, {String emoji = '📋'}) {
    final (own, name) = ListTemplate.splitEmoji(list.name);
    final before = templateNamed(name);
    final t = ListTemplate(
      id: before?.id ?? newId(),
      name: name,
      emoji: own ?? before?.emoji ?? emoji,
      packing: list.packing,
      items: [
        // A packing list has each person's things once per person.
        for (final i in {
          for (final i in shoppingItems(list.id)) (i.name, i.category): i,
        }.values)
          TemplateItem(i.name, quantity: i.quantity, category: i.category),
      ],
    );
    saveListTemplate(t);
    return t;
  }

  /// The family's own template called [name], whatever emoji it has.
  ListTemplate? templateNamed(String name) {
    String key(String name) =>
        ListTemplate.splitEmoji(name).$2.trim().toLowerCase();
    return listTemplates.where((t) => key(t.name) == key(name)).firstOrNull;
  }

  // --- pantry -----------------------------------------------------------------------

  List<PantryItem> get pantryItems => parsed(
    Collections.pantryItems,
    'pantry items by name',
    PantryItem.fromRecord,
    sort: (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
  ).toList();

  PantryItem? pantryByBarcode(String code) =>
      pantryItems.where((i) => i.barcode == code).firstOrNull;

  void savePantryItem(PantryItem i) =>
      put(Collections.pantryItems, i.id, i.toData());

  void deletePantryItem(String id) => delete(Collections.pantryItems, id);

  // --- medications --------------------------------------------------------------------

  List<Medication> get medications => parsed(
    Collections.medications,
    'medications by person',
    Medication.fromRecord,
    sort: (a, b) {
      final byPerson = a.personName.compareTo(b.personName);
      return byPerson != 0 ? byPerson : a.name.compareTo(b.name);
    },
  ).toList();

  Medication? medication(String id) {
    final r = record(Collections.medications, id);
    return r == null ? null : Medication.fromRecord(r);
  }

  /// Health data: only the chosen members (and the author) see it, what was
  /// taken so far included. With nobody chosen it stays the author's.
  /// [opened]: the plan as the editor opened it; what changed on another
  /// device meanwhile stays (see [mergeEdit]).
  void saveMedication(Medication m, {Medication? opened}) {
    final data = medicationData(m, opened: opened);
    final careIds = data[SyncRecord.visibilityKey]! as List<String>;
    final before = medication(m.id);
    put(Collections.medications, m.id, data);
    if (before != null) _moveTodaysDoses(before, medication(m.id)!);
    final audience = careIds.toSet();
    for (final i in intakes(m.id)) {
      final now = record(Collections.medicationIntakes, i.id)?.visibleTo;
      if (now?.toSet().containsAll(audience) != true ||
          now?.length != audience.length) {
        put(Collections.medicationIntakes, i.id, i.toData(visibleTo: careIds));
      }
    }
  }

  /// What [saveMedication] stores of the plan itself; its intakes go along.
  Map<String, Object?> medicationData(Medication m, {Medication? opened}) {
    final saved = m.careIds.isEmpty ? m.withCare([memberId]) : m;
    final data = edited(
      Collections.medications,
      m.id,
      saved.toData(),
      opened: opened?.toData(),
    );
    // Who cares for the plan and who sees it are one choice, but merged
    // as two lists (an older plan without carers has no audience): the
    // merged carers decide both, as when saving without a merge (#483).
    final careIds = {
      for (final id in data['careIds'] as List? ?? const []) '$id',
    }.toList();
    if (careIds.isEmpty) careIds.add(memberId);
    data['careIds'] = careIds;
    data[SyncRecord.visibilityKey] = careIds;
    return data;
  }

  /// A dose ticked off (or skipped) today stays so when its time in the plan
  /// changes: it is found by the planned time, so it would be open again,
  /// remind once more and be counted twice (#481). It goes to the new time
  /// nearest to the old one.
  void _moveTodaysDoses(Medication before, Medication after) {
    final today = DateTime.now();
    final was = before.dosesOn(today);
    final now = after.dosesOn(today);
    final free = [
      for (final at in now)
        if (!was.contains(at) && intakeAt(after, at) == null) at,
    ];
    for (final at in was) {
      if (free.isEmpty) return;
      if (now.contains(at)) continue;
      final intake = record(Collections.medicationIntakes, before.intakeId(at));
      if (intake == null) continue;
      final to = free.reduce(
        (a, b) => b.difference(at).abs() < a.difference(at).abs() ? b : a,
      );
      free.remove(to);
      put(Collections.medicationIntakes, after.intakeId(to), {
        ...intake.data,
        'scheduled': to.toUtc().toIso8601String(),
      });
      delete(Collections.medicationIntakes, intake.id);
    }
  }

  void deleteMedication(String id) {
    for (final i in intakes(id)) {
      delete(Collections.medicationIntakes, i.id);
    }
    delete(Collections.medications, id);
  }

  List<MedicationIntake> intakes(String medicationId) => parsed(
    Collections.medicationIntakes,
    'intakes newest first',
    MedicationIntake.fromRecord,
    sort: (a, b) => b.at.compareTo(a.at),
  ).where((i) => i.medicationId == medicationId).toList();

  MedicationIntake? intakeAt(Medication m, DateTime scheduled) {
    final r = record(Collections.medicationIntakes, m.intakeId(scheduled));
    return r == null ? null : MedicationIntake.fromRecord(r);
  }

  /// Doses taken since the stock was last counted.
  int takenSinceCount(Medication m) => intakes(m.id)
      .where(
        (i) => !i.skipped && (m.stockAt == null || i.at.isAfter(m.stockAt!)),
      )
      .length;

  /// How long the stock lasts; null when it is not counted.
  MedicationSupply? supplyOf(Medication m, DateTime now) => m.supply(
    taken: takenSinceCount(m),
    now: now,
    open: (dose) => intakeAt(m, dose) == null,
  );

  /// Returns the id of the entry, to take it back.
  String recordIntake(
    Medication m, {
    DateTime? scheduled,
    bool skipped = false,
  }) {
    final intake = MedicationIntake(
      id: scheduled == null ? newId() : m.intakeId(scheduled),
      medicationId: m.id,
      at: DateTime.now(),
      byId: memberId,
      scheduled: scheduled,
      skipped: skipped,
    );
    put(
      Collections.medicationIntakes,
      intake.id,
      intake.toData(visibleTo: m.careIds.isEmpty ? [memberId] : m.careIds),
    );
    return intake.id;
  }

  /// Corrects when a dose was taken; who took it and the planned time stay.
  void moveIntake(String id, DateTime at) {
    final r = record(Collections.medicationIntakes, id);
    if (r == null) return;
    put(Collections.medicationIntakes, id, {
      ...r.data,
      'at': at.toUtc().toIso8601String(),
    });
  }

  void deleteIntake(String id) => delete(Collections.medicationIntakes, id);
}

/// Things a family packs once, not once per person.
// l10n-begin: gespeicherte Packkategorien
const sharedPackingCategories = {
  'Dokumente',
  'Unterwegs',
  'Technik',
  'Gemeinsam',
};
// l10n-end
