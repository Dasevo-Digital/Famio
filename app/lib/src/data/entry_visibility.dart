import 'package:clock/clock.dart';
import 'package:famio_client/famio_client.dart';
import 'package:intl/intl.dart';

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
        members: [for (final m in members) m.id],
        today: calendar.today(clock.now()),
      );

  /// Everybody with an account and what they get of [entry] (see [draft]);
  /// at the end whoever accepts an open invitation to a care access, if the
  /// entry may then be on its page.
  List<MemberVisibility> whoSees(SyncRecord entry) {
    // A packing list reaches as far as the trip it is for.
    final trip = switch (entry.data['eventId']) {
      final String id when entry.collection == Collections.shoppingLists =>
        record(Collections.events, id),
      _ => null,
    };
    final now = clock.now();
    final today = calendar.today(now);
    CareView page(CareAccessInfo info) => CareView(
      info,
      members: allMembers,
      today: today,
      timeZone: familyTimeZone,
      now: now,
    );
    // What a care access shares only adults are told, and by newer servers.
    CareView pageOf(FamilyMember carer) =>
        switch (careAccesses?.where((c) => c.memberId == carer.id)) {
          Iterable(firstOrNull: final info?) => page(info),
          _ => CareView.unknown(
            carer.id,
            until: carer.careUntil!,
            members: allMembers,
            today: today,
            chosen: [if (record(entry.collection, entry.id) != null) entry.id],
            timeZone: familyTimeZone,
            now: now,
          ),
        };
    final invited = [
      for (final c in careAccesses ?? const <CareAccessInfo>[])
        if (c.isInvitation) page(c).of(entry),
    ].where((v) => v.reach != RecordReach.none).firstOrNull;
    return [
      for (final m in allMembers)
        (
          member: m,
          visibility: RecordVisibility.forMember(
            entry,
            m,
            appointment: trip,
            care: m.isCarer ? pageOf(m) : null,
          ),
        ),
      if (invited != null)
        (
          member: FamilyMember(
            id: '',
            username: '',
            displayName: tr.visibilityCareInvitation,
            role: MemberRole.guest,
            careUntil: now,
          ),
          visibility: invited,
        ),
    ];
  }

  /// Whether a care access runs, is planned or offered: then what it shares
  /// is worth asking for again before telling who sees an entry (#722).
  bool get hasCareAccess =>
      (careAccesses?.isNotEmpty ?? false) || allMembers.any((m) => m.isCarer);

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
/// comes after them, if it gets it, and last who finds it on the page of a
/// care access. [me] is addressed directly.
String whoSeesLine(List<MemberVisibility> who, String me) {
  bool sees(MemberVisibility m) => m.visibility.reach == RecordReach.full;
  // A care access never gets the entry itself: the family is whole without.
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
  List<String> carers(RecordReach reach) => [
    for (final m in who)
      if (m.member.isCarer && m.visibility.reach == reach)
        m.member.id.isEmpty ? tr.visibilityCareInvitee : m.member.name,
  ];
  final onPage = carers(RecordReach.carePage);
  final perhaps = carers(RecordReach.maybeCarePage);
  final services = [
    for (final m in who)
      if (m.member.isService && sees(m)) m.member.name,
  ];
  if (iSee &&
      seeing.length == 1 &&
      services.isEmpty &&
      onPage.isEmpty &&
      perhaps.isEmpty) {
    return tr.visibilityOnlyYou;
  }
  // "Everyone except" names them all, also a care access.
  final except = [...others, ...carers(RecordReach.none)];
  var line = seeing.length > 1 && others.isEmpty
      ? tr.visibilityFamily
      // Shorter and clearer than a list that does not name them all.
      : seeing.length > 3 && except.length <= 2
      ? tr.visibilityAllExcept(_names(except))
      : tr.visibilityNames(_names(seeing));
  if (services.isNotEmpty) line = tr.visibilityPlus(line, _names(services));
  if (onPage.isNotEmpty) line = tr.visibilityPlusCare(line, _names(onPage));
  if (perhaps.isNotEmpty) {
    line = tr.visibilityPlusMaybeCare(line, _names(perhaps));
  }
  return line;
}

/// At most three names, then how many more.
String _names(List<String> names) => names.length <= 3
    ? names.join(', ')
    : tr.visibilityAndMore(names.take(3).join(', '), names.length - 3);

/// [v] in words: "Sieht es nicht".
String visibilityLabel(RecordVisibility v) => switch (v.reach) {
  RecordReach.full => tr.visibilitySees,
  RecordReach.busy => tr.visibilitySeesBusy,
  RecordReach.carePage => switch (v.from) {
    final from? => tr.visibilitySeesCareFrom(
      DateFormat.MMMMd(appLanguage).format(from.toLocal()),
    ),
    null => tr.visibilitySeesCare,
  },
  RecordReach.maybeCarePage => tr.visibilityMaybeCare,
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
  VisibilityReason.careShared => switch (collection) {
    Collections.events => tr.visibilityWhyCareEvent,
    Collections.medications => tr.visibilityWhyCareMedication,
    Collections.children => tr.visibilityWhyCareChild,
    _ => tr.visibilityWhyCareShared,
  },
  VisibilityReason.careNameOnly => tr.visibilityWhyCareName,
  VisibilityReason.careUnsure => tr.visibilityWhyCareUnsure,
  VisibilityReason.careInvited => tr.visibilityWhyCareInvited,
};
