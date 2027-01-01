import 'collections.dart';
import 'member.dart';
import 'models/care.dart';
import 'models/event.dart';
import 'record_visibility.dart';
import 'sync_record.dart';

/// What a care access (#316) shows of the family's records on its page: one
/// rule for the page the server puts together ([CareSheet]) and for the apps,
/// which say before something is saved who will see it (#722).
class CareView {
  /// The access [info]; [members] is the family with its roles, [today] the
  /// beginning of the day in the family's zone [timeZone].
  CareView(
    CareAccessInfo info, {
    required Iterable<FamilyMember> members,
    required DateTime today,
    String? timeZone,
    DateTime? now,
  }) : this._(
         info,
         members,
         today: today,
         timeZone: timeZone,
         now: now,
         known: true,
       );

  /// An access until [until] nobody told this app the scope of: as wide as
  /// one can be, so that whatever it may show counts as possible. [chosen]:
  /// the entry itself if it exists already – children, contacts and
  /// medications are shared one by one, never a new one.
  CareView.unknown(
    String memberId, {
    required DateTime until,
    required Iterable<FamilyMember> members,
    required DateTime today,
    List<String> chosen = const [],
    String? timeZone,
    DateTime? now,
  }) : this._(
         CareAccessInfo(
           memberId: memberId,
           scope: CareScope(
             from: today,
             until: until,
             childIds: chosen,
             memberIds: [
               for (final m in members)
                 if (m.isChild) m.id,
             ],
             familyEvents: true,
             contactIds: chosen,
             emergency: true,
             medicationIds: chosen,
           ),
         ),
         members,
         today: today,
         timeZone: timeZone,
         now: now,
         known: false,
       );

  CareView._(
    this.info,
    Iterable<FamilyMember> members, {
    required this.today,
    required this.timeZone,
    required DateTime? now,
    required this.known,
  }) : now = now ?? DateTime.now(),
       _members = {for (final m in members) m.id: m};

  final CareAccessInfo info;
  final Map<String, FamilyMember> _members;
  final DateTime today;
  final String? timeZone;
  final DateTime now;

  /// Whether [info] is what the access shares, see [CareView.unknown].
  final bool known;

  CareScope get scope => info.scope;

  /// Before the access begins there are only the children's names.
  bool get begun => !now.isBefore(scope.from);

  /// The child accounts it covers, as long as they are a child's.
  late final covered = {
    for (final id in scope.memberIds)
      if (_members[id]?.isChild ?? false) id,
  };

  /// Whose view it shares: the adult admin who set it up, as long as they
  /// are one; else what every adult admin sees. What one of them may not see
  /// (a contact only for someone else, say) the carer does not get either.
  late final List<String> grantors = () {
    final admins = [
      for (final m in _members.values)
        if (m.isAdmin && m.isAdult) m.id,
    ];
    return admins.contains(info.createdBy) ? [info.createdBy!] : admins;
  }();

  /// Whether the carer itself takes part in [event] or drives somebody.
  bool takesPart(CalendarEvent event) =>
      event.memberIds.contains(info.memberId) ||
      event.bringerId == info.memberId ||
      event.pickerId == info.memberId;

  /// Whether the appointment [r] (read as [event]) is one of those shared,
  /// at whatever time.
  bool sharesEvent(SyncRecord r, CalendarEvent event) {
    // What adults kept from the carer stays so.
    if (!scope.events || !RecordVisibility.inAudience(r, info.memberId)) {
      return false;
    }
    if (takesPart(event)) return true;
    // A confidential one only when the carer takes part in it.
    return !event.confidential &&
        (event.memberIds.any(covered.contains) ||
            (scope.familyEvents && event.memberIds.isEmpty));
  }

  /// When [event] is on the page: what is over by today is no use to the
  /// carer.
  List<Occurrence> occurrences(CalendarEvent event) => event.occurrencesBetween(
    scope.from.isAfter(today) ? scope.from : today,
    scope.until,
  );

  /// Whether the child, contact or medication [r] may still be shown:
  /// visible to whoever stands for the access ([grantors]) and to no fewer
  /// people than when it was shared ([CareScope.audiences]).
  bool stillShared(SyncRecord r) =>
      _grantorsSee(r) &&
      scope.stillShared(_key(r), r.visibleTo, members: _members.keys.toSet());

  bool _grantorsSee(SyncRecord r) {
    bool sees(String id) =>
        RecordVisibility.of(r, id, _members[id]!.role).visible;
    return grantors.isNotEmpty &&
        // Which of the admins set it up is not known either.
        (known ? grantors.every(sees) : grantors.any(sees));
  }

  static String _key(SyncRecord r) => CareScope.audienceKey(r.collection, r.id);

  /// What the carer finds of [r] on its page.
  RecordVisibility of(SyncRecord r) {
    if (r.deleted || scope.endedAt(now)) return _none;
    switch (r.collection) {
      case Collections.events:
        final event = CalendarEvent.fromRecord(r).inTimeZone(timeZone);
        return sharesEvent(r, event) && occurrences(event).isNotEmpty
            ? _page(VisibilityReason.careShared)
            : _none;
      case Collections.medications:
        return _chosen(r, scope.medicationIds);
      case Collections.contacts:
        // Also the pediatrician of a child whose emergency facts are shared.
        return scope.emergency && !scope.contactIds.contains(r.id)
            ? _page(VisibilityReason.careUnsure, sure: false)
            : _chosen(r, scope.contactIds);
      case Collections.children:
        return _chosen(
          r,
          scope.childIds,
          scope.emergency
              ? VisibilityReason.careShared
              : VisibilityReason.careNameOnly,
        );
      default:
        return _none;
    }
  }

  static const _none = RecordVisibility.notOnCarePage();

  RecordVisibility _chosen(
    SyncRecord r,
    List<String> ids, [
    VisibilityReason reason = VisibilityReason.careShared,
  ]) {
    if (!ids.contains(r.id) || !stillShared(r)) return _none;
    // Who could see it back then the server may have kept to itself.
    final sure = r.visibleTo == null || scope.audiences.containsKey(_key(r));
    return _page(sure ? reason : VisibilityReason.careUnsure, sure: sure);
  }

  RecordVisibility _page(VisibilityReason reason, {bool sure = true}) =>
      RecordVisibility.onCarePage(
        info.isInvitation
            ? VisibilityReason.careInvited
            : known
            ? reason
            : VisibilityReason.careUnsure,
        sure: sure && known && !info.isInvitation,
        // The names are there from the start.
        from: begun || reason == VisibilityReason.careNameOnly
            ? null
            : scope.from,
      );
}
