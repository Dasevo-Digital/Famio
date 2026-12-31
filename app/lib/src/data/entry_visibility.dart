import 'package:clock/clock.dart';
import 'package:famio_client/famio_client.dart';

import 'family_extras.dart';
import '../l10n.dart';

/// A member and what they get of an entry.
typedef MemberVisibility = ({FamilyMember member, RecordVisibility visibility});

/// Who will see an entry, before it is saved (#710): by the server's own
/// rule ([RecordVisibility]), so also without a connection.
extension EntryVisibility on SyncEngine {
  /// [data] as the server keeps it once it is saved here as [id]: who takes
  /// care of a task and who saves something always see it.
  SyncRecord draft(String collection, String id, Map<String, Object?> data) =>
      RecordVisibility.asWritten(
        SyncRecord(
          collection: collection,
          id: id,
          data: data,
          updatedAt: this.now,
        ),
        memberId,
        previous: record(collection, id),
        absences: absences,
        today: calendar.today(clock.now()),
      );

  /// Everybody with an account and what they get of [entry] (see [draft]).
  List<MemberVisibility> whoSees(SyncRecord entry) {
    // A packing list reaches as far as the trip it is for.
    final trip = switch (entry.data['eventId']) {
      final String id when entry.collection == Collections.shoppingLists =>
        record(Collections.events, id),
      _ => null,
    };
    return [
      for (final m in allMembers)
        (
          member: m,
          visibility: RecordVisibility.forMember(entry, m, appointment: trip),
        ),
    ];
  }

  /// Whether an editor has something to say about who sees an entry: not
  /// without a server or anybody else, nor to guests and service accounts,
  /// who do not decide it.
  bool get tellsWhoSees =>
      !local &&
      allMembers.length > 1 &&
      (myRole == MemberRole.adult || myRole == MemberRole.child);
}

/// [who] in one line: "Sehen können das: du, Mama". Only those who see all
/// of it count; a service account (Home Assistant) is no family member and
/// comes last, if it gets it. [me] is addressed directly.
String whoSeesLine(List<MemberVisibility> who, String me) {
  bool sees(MemberVisibility m) => m.visibility.reach == RecordReach.full;
  // A care access never gets an entry: the family is whole without it.
  final family = [
    for (final m in who)
      if (!m.member.isService && !m.member.isCarer) m,
  ];
  final iSee = family.any((m) => m.member.id == me && sees(m));
  final seeing = [
    if (iSee) tr.visibilityYou,
    for (final m in family)
      if (sees(m) && m.member.id != me) m.member.name,
  ];
  final others = [
    for (final m in family)
      if (!sees(m)) m.member.name,
  ];
  final carers = [
    for (final m in who)
      if (m.member.isCarer) m.member.name,
  ];
  final services = [
    for (final m in who)
      if (m.member.isService && sees(m)) m.member.name,
  ];
  if (iSee && seeing.length == 1 && services.isEmpty) {
    return tr.visibilityOnlyYou;
  }
  // "Everyone except" names them all, also a care access.
  final except = [...others, ...carers];
  final line = seeing.length > 1 && others.isEmpty
      ? tr.visibilityFamily
      // Shorter and clearer than a list that does not name them all.
      : seeing.length > 3 && except.length <= 2
      ? tr.visibilityAllExcept(_names(except))
      : tr.visibilityNames(_names(seeing));
  return services.isEmpty ? line : tr.visibilityPlus(line, _names(services));
}

/// At most three names, then how many more.
String _names(List<String> names) => names.length <= 3
    ? names.join(', ')
    : tr.visibilityAndMore(names.take(3).join(', '), names.length - 3);

/// [v] in words: "Sieht es nicht".
String visibilityLabel(RecordVisibility v) => switch (v.reach) {
  RecordReach.full => tr.visibilitySees,
  RecordReach.busy => tr.visibilitySeesBusy,
  RecordReach.none => tr.visibilitySeesNot,
};

/// [reason] in words, for an entry of [collection]: "Gäste sehen keine
/// Dokumente". [mine]: about whoever saves it, chosen or not.
String visibilityReason(
  VisibilityReason reason,
  String collection, {
  bool mine = false,
}) => switch (reason) {
  VisibilityReason.chosen when mine => tr.visibilityWhyMine,
  VisibilityReason.everyone => tr.visibilityWhyEveryone,
  VisibilityReason.adult => tr.visibilityWhyAdult,
  VisibilityReason.chosen => tr.visibilityWhyChosen,
  VisibilityReason.assigned => tr.visibilityWhyAssigned,
  VisibilityReason.standsIn => tr.visibilityWhyStandsIn,
  VisibilityReason.takesPart => tr.visibilityWhyTakesPart,
  VisibilityReason.own => tr.visibilityWhyOwn,
  VisibilityReason.confidentialBusy => tr.visibilityWhyBusy,
  VisibilityReason.notChosen => tr.visibilityWhyNotChosen,
  VisibilityReason.healthNotChosen => tr.visibilityWhyHealth,
  VisibilityReason.serviceHealth => tr.visibilityWhyServiceHealth,
  VisibilityReason.serviceHidden => tr.visibilityWhyServiceHidden,
  VisibilityReason.confidential => tr.visibilityWhyConfidential,
  VisibilityReason.appointment => tr.visibilityWhyAppointment,
  VisibilityReason.notForChildren => tr.visibilityWhyNotForChildren,
  VisibilityReason.adultsOnly => tr.visibilityWhyAdultsOnly,
  VisibilityReason.guestArea => switch (collection) {
    Collections.documents ||
    Collections.externalDocuments => tr.visibilityWhyGuestDocuments,
    _ when Collections.health.contains(collection) =>
      tr.visibilityWhyGuestHealth,
    _ => tr.visibilityWhyGuestArea,
  },
  VisibilityReason.guestTask => tr.visibilityWhyGuestTask,
  VisibilityReason.careAccess => tr.visibilityWhyCare,
};
