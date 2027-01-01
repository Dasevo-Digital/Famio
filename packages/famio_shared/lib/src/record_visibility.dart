import 'care_view.dart';
import 'collections.dart';
import 'member.dart';
import 'models/absence.dart';
import 'models/inbox.dart';
import 'models/task.dart';
import 'sync_record.dart';

/// How much of a record reaches a member.
enum RecordReach {
  /// All of it.
  full,

  /// Only that the time is taken: a confidential appointment for a service
  /// account (Home Assistant, a wall display).
  busy,

  /// Not the record, but what of it is on the page of a care access (#722).
  carePage,

  /// Perhaps as [carePage]: what the access shares is not known for sure.
  maybeCarePage,

  none,
}

/// Why a member gets a record or not; the app says it in words.
enum VisibilityReason {
  // --- received ---

  /// Nothing restricts it.
  everyone,

  /// Every adult gets it, others only under conditions.
  adult,

  /// Its audience names them.
  chosen,

  /// They take care of the task.
  assigned,

  /// They stand in for an absent member who takes care of the task.
  standsIn,

  /// They take part in the confidential appointment or drive somebody.
  takesPart,

  /// They wrote it (a child's inbox entry, a confidential appointment).
  own,

  /// A service account gets a confidential appointment as a busy time.
  confidentialBusy,

  // --- on the page of a care access (see CareView) ---

  /// Its care access shares it.
  careShared,

  /// Of a child only the name, not the emergency facts.
  careNameOnly,

  /// What the care access shares is not known here.
  careUnsure,

  /// Whoever accepts an open invitation to a care access.
  careInvited,

  // --- not received ---

  /// Its audience names others.
  notChosen,

  /// Health data nobody shared with them by name.
  healthNotChosen,

  /// Service accounts get no health data at all.
  serviceHealth,

  /// Service accounts get no documents and scanned letters.
  serviceHidden,

  /// A confidential appointment they have no part in.
  confidential,

  /// The appointment it belongs to does not reach them.
  appointment,

  /// An inbox entry not shared with the children.
  notForChildren,

  /// Only adults get this kind of record.
  adultsOnly,

  /// Guests get no records of this kind.
  guestArea,

  /// Guests get tasks only when assigned or shown to them.
  guestTask,

  /// A care access has its own page and gets no records (#316).
  careAccess,
}

/// Whether a member gets a record, and why: the one place for the rule as
/// far as the record itself, the member's role and id decide it (#710). The
/// server sends by it (`RecordStore.canAccess`) and the apps tell with it,
/// before something is saved, who will see it.
///
/// What needs other records is the caller's to look up: the appointment a
/// comment or packing list belongs to is passed in, replies to assignments
/// and saved conflicts only the server knows.
class RecordVisibility {
  const RecordVisibility._(this.reach, this.reason, [this.from]);

  const RecordVisibility._none(VisibilityReason reason)
    : this._(RecordReach.none, reason);

  const RecordVisibility._full(VisibilityReason reason)
    : this._(RecordReach.full, reason);

  /// What `CareView` finds for a care access: on its page, [from] on if that
  /// is still to come, and [sure] or only perhaps.
  const RecordVisibility.onCarePage(
    VisibilityReason reason, {
    bool sure = true,
    DateTime? from,
  }) : this._(
         sure ? RecordReach.carePage : RecordReach.maybeCarePage,
         reason,
         from,
       );

  const RecordVisibility.notOnCarePage()
    : this._none(VisibilityReason.careAccess);

  final RecordReach reach;
  final VisibilityReason reason;

  /// When it begins, for a care access that is still to come.
  final DateTime? from;

  /// Whether the record itself reaches them, whole or as a busy time.
  bool get visible => reach == RecordReach.full || reach == RecordReach.busy;

  /// What the member [memberId] with [role] gets of [r]. [appointment]: the
  /// one [r] comments on or is packed for, if any (its tombstone keeps the
  /// audience).
  ///
  /// All conditions have to hold; of those that do not, the reason names
  /// the one no choice in an editor can change first.
  factory RecordVisibility.of(
    SyncRecord r,
    String memberId,
    MemberRole role, {
    SyncRecord? appointment,
  }) {
    final adult = role == MemberRole.adult;
    final health = Collections.isHealth(r.collection, r.data);
    if (role == MemberRole.service) {
      if (Collections.serviceHidden.contains(r.collection)) {
        return const RecordVisibility._none(VisibilityReason.serviceHidden);
      }
      if (health) {
        return const RecordVisibility._none(VisibilityReason.serviceHealth);
      }
    }
    if (role == MemberRole.guest &&
        !Collections.guestReadable.contains(r.collection)) {
      return const RecordVisibility._none(VisibilityReason.guestArea);
    }
    if (!adult && Collections.adultReadable.contains(r.collection)) {
      return const RecordVisibility._none(VisibilityReason.adultsOnly);
    }
    // Comments and packing lists reach as far as their appointment does.
    if (!r.deleted &&
        appointment != null &&
        !inAudience(appointment, memberId)) {
      return const RecordVisibility._none(VisibilityReason.appointment);
    }
    if (!inAudience(r, memberId)) {
      return const RecordVisibility._none(VisibilityReason.notChosen);
    }
    final hidden = hiddenFromChildren(r);
    if (hidden && role == MemberRole.child) {
      return (r.data['createdBy'] ?? r.updatedBy) == memberId
          ? const RecordVisibility._full(VisibilityReason.own)
          : const RecordVisibility._none(VisibilityReason.notForChildren);
    }
    // Health data goes to children only when they are named, also when
    // nobody was chosen.
    if (health && !adult && !_restricted(r)) {
      return const RecordVisibility._none(VisibilityReason.healthNotChosen);
    }
    // Everyone but adults gets confidential appointments, and what belongs
    // to them, only with a part in them.
    final event = r.collection == Collections.events ? r : appointment;
    final confidential = event != null && isConfidential(event);
    if (confidential && !adult) {
      if (role == MemberRole.service) {
        return isBusyFor(r, role)
            ? const RecordVisibility._(
                RecordReach.busy,
                VisibilityReason.confidentialBusy,
              )
            : const RecordVisibility._none(VisibilityReason.confidential);
      }
      if (_takesPart(event, memberId)) {
        return const RecordVisibility._full(VisibilityReason.takesPart);
      }
      return event.updatedBy == memberId
          ? const RecordVisibility._full(VisibilityReason.own)
          : const RecordVisibility._none(VisibilityReason.confidential);
    }
    if (role == MemberRole.guest && !_guestTask(r, memberId)) {
      return const RecordVisibility._none(VisibilityReason.guestTask);
    }
    return RecordVisibility._full(_whyVisible(r, memberId, adult: adult));
  }

  /// [RecordVisibility.of] for a member as the apps know them: a care access
  /// gets no record at all, only what [care] finds for its page.
  factory RecordVisibility.forMember(
    SyncRecord r,
    FamilyMember member, {
    SyncRecord? appointment,
    CareView? care,
  }) => member.isCarer
      ? care?.of(r) ?? const RecordVisibility.notOnCarePage()
      : RecordVisibility.of(
          r,
          member.id,
          member.role,
          appointment: appointment,
        );

  /// The reason for something received that no role limits.
  static VisibilityReason _whyVisible(
    SyncRecord r,
    String memberId, {
    required bool adult,
  }) {
    if (r.collection == Collections.tasks) {
      if (Task.assigneesIn(r.data).contains(memberId)) {
        return VisibilityReason.assigned;
      }
      if ((r.data[substitutesKey] as List? ?? const []).contains(memberId)) {
        return VisibilityReason.standsIn;
      }
    }
    if (_restricted(r)) return VisibilityReason.chosen;
    // Others get it only under conditions: here being an adult is why.
    if (adult) {
      if (isConfidential(r)) {
        return _takesPart(r, memberId)
            ? VisibilityReason.takesPart
            : VisibilityReason.adult;
      }
      if (hiddenFromChildren(r) || Collections.isHealth(r.collection, r.data)) {
        return VisibilityReason.adult;
      }
    }
    return VisibilityReason.everyone;
  }

  /// Whether [r]'s audience ([SyncRecord.visibleTo]) includes [memberId].
  static bool inAudience(SyncRecord r, String memberId) =>
      switch (r.data[SyncRecord.visibilityKey]) {
        final List<Object?> ids => ids.contains(memberId),
        _ => true,
      };

  /// Whether [r] has an audience at all, instead of the whole family.
  static bool _restricted(SyncRecord r) =>
      r.data[SyncRecord.visibilityKey] is List;

  /// An entry of the family inbox nobody shared with the children: scanned
  /// letters are often about health or money before anyone files them.
  /// Children receive only what they filed themselves (GRU-084).
  static bool hiddenFromChildren(SyncRecord r) =>
      r.collection == Collections.inbox &&
      !r.deleted &&
      r.data[InboxItem.forChildrenKey] != true;

  /// Whether [r] is an appointment of Famio marked confidential.
  static bool isConfidential(SyncRecord r) =>
      r.collection == Collections.events && r.data['confidential'] == true;

  /// Whether a member with [role] gets [r] only as a busy time.
  static bool isBusyFor(SyncRecord r, MemberRole role) =>
      role == MemberRole.service && isConfidential(r);

  /// [r] as a member with [role] gets it: for a service account a
  /// confidential appointment is only a busy time.
  static SyncRecord shown(SyncRecord r, MemberRole role) => isBusyFor(r, role)
      ? r.copyWith(
          data: {...r.data, 'title': '', 'location': '', 'notes': ''}
            ..remove('files'),
        )
      : r;

  static bool _takesPart(SyncRecord event, String memberId) => [
    ...?(event.data['memberIds'] as List?),
    event.data['bringerId'],
    event.data['pickerId'],
  ].contains(memberId);

  /// Guests see a task of the whole family only if it is assigned to them;
  /// others they see when its audience names them.
  static bool _guestTask(SyncRecord r, String guestId) =>
      r.collection != Collections.tasks ||
      _restricted(r) ||
      Task.assigneesIn(r.data).contains(guestId);

  // --- what writing adds to an audience -------------------------------------

  /// Key of a task's data: who sees it only because they stand in for an
  /// absent assignee (see [MemberAbsence]); taken out again when the
  /// absence is over.
  static const substitutesKey = 'substitutes';

  /// [data] of a task: whoever takes care of it always sees it.
  static Map<String, Object?> withAssignees(Map<String, Object?> data) =>
      switch (data[SyncRecord.visibilityKey]) {
        final List<Object?> ids => {
          ...data,
          SyncRecord.visibilityKey: {
            ...ids.whereType<String>(),
            ...Task.assigneesIn(data),
          }.toList(),
        },
        _ => data,
      };

  /// Whether the substitute of [absence] looks after a task of [assigneeId],
  /// the absent member, that [audience] sees (null: the whole family): what
  /// they see anyway, and with the member's consent also what only some see.
  /// What nobody but the member sees stays with them (#715), also when those
  /// who saw it too are no longer among [members].
  static bool handedOver(
    Iterable<String>? audience,
    String assigneeId,
    MemberAbsence absence, {
    Iterable<String>? members,
  }) {
    final substitute = absence.substituteId;
    if (substitute == null) return false;
    if (audience == null || audience.contains(substitute)) return true;
    return absence.shareRestricted &&
        audience.any(
          (id) => id != assigneeId && (members?.contains(id) ?? true),
        );
  }

  /// A task only some see is also seen by whoever stands in for one of its
  /// assignees on [day], if that member agreed to it ([handedOver]); who was
  /// added for an absence is noted, so they lose it again afterwards. Apps
  /// send the audience with the substitute in it: those added before count
  /// as added, also when the app's version is older and says so itself.
  static SyncRecord withSubstitutes(
    SyncRecord task,
    SyncRecord? previous, {
    required Iterable<MemberAbsence> Function() absences,
    required DateTime day,
    Iterable<String>? members,
  }) {
    final added = {
      for (final id in previous?.data[substitutesKey] as List? ?? const [])
        '$id',
      // Of what an app sends only who is no real part of the audience: it
      // takes nobody else out of it this way.
      for (final id in task.data[substitutesKey] as List? ?? const [])
        if (previous == null ||
            previous.deleted ||
            !(previous.visibleTo ?? const []).contains('$id'))
          '$id',
    };
    final data = {...task.data}..remove(substitutesKey);
    final ids = task.visibleTo;
    if (ids == null) return task.copyWith(data: data);
    final assignees = Task.assigneesIn(data);
    final base = {
      for (final id in ids)
        if (!added.contains(id) || assignees.contains(id)) id,
    };
    // For overlapping absences only the one the apps show too (absenceFor).
    final away = absences();
    final standing = {
      for (final id in assignees)
        if (absenceFor(away, id, day) case final absence?)
          if (!base.contains(absence.substituteId) &&
              handedOver(base, id, absence, members: members))
            absence.substituteId!,
    }.toList();
    data[SyncRecord.visibilityKey] = [...base, ...standing];
    if (standing.isNotEmpty) data[substitutesKey] = standing;
    return task.copyWith(data: data);
  }

  /// Authors always keep access to what they write (a shopping item: as long
  /// as they see its list).
  static SyncRecord withAuthor(SyncRecord r, String authorId) =>
      inAudience(r, authorId) || r.collection == Collections.shoppingItems
      ? r
      : r.copyWith(
          data: {
            ...r.data,
            SyncRecord.visibilityKey: [...r.visibleTo!, authorId],
          },
        );

  /// [r] with the audience the server gives it when [authorId] writes it
  /// over [previous]: for the apps, before it is saved.
  static SyncRecord asWritten(
    SyncRecord r,
    String authorId, {
    SyncRecord? previous,
    Iterable<MemberAbsence> absences = const [],
    Iterable<String>? members,
    required DateTime today,
  }) {
    var written = r.copyWith(updatedBy: authorId);
    if (r.collection == Collections.tasks) {
      written = withSubstitutes(
        written.copyWith(data: withAssignees(written.data)),
        previous,
        absences: () => absences,
        day: today,
        members: members,
      );
    }
    return withAuthor(written, authorId);
  }
}
