import '../sync_record.dart';

/// A personal absence. Unlike [Vacation], this does not pause the whole
/// family; tasks and chores can be shown to [substituteId] for the period.
class MemberAbsence {
  const MemberAbsence({
    required this.id,
    required this.memberId,
    required this.from,
    required this.to,
    this.substituteId,
    this.title = '',
    this.shareRestricted = false,
  });

  factory MemberAbsence.fromRecord(SyncRecord r) {
    DateTime day(Object? value) {
      final date = value is String ? DateTime.tryParse(value) : null;
      return date == null
          ? DateTime(2000)
          : DateTime(date.year, date.month, date.day);
    }

    return MemberAbsence(
      id: r.id,
      memberId: r.data['memberId'] as String? ?? '',
      from: day(r.data['from']),
      to: day(r.data['to']),
      substituteId: r.data['substituteId'] as String?,
      title: r.data['title'] as String? ?? '',
      shareRestricted: r.data[shareRestrictedKey] == true,
    );
  }

  final String id;
  final String memberId;
  final DateTime from;
  final DateTime to;
  final String? substituteId;
  final String title;

  /// Whether the substitute may also see the member's tasks that only some
  /// of the family see. Only the member themselves decides it (see
  /// [withConsent]); what nobody but they see stays with them either way
  /// (#715).
  final bool shareRestricted;

  static const shareRestrictedKey = 'shareRestricted';

  bool covers(DateTime day) {
    final date = DateTime(day.year, day.month, day.day);
    return !date.isBefore(from) && !date.isAfter(to);
  }

  /// Whether [other] is another absence of the same member sharing a day.
  bool overlaps(MemberAbsence other) =>
      other.id != id &&
      other.memberId == memberId &&
      !other.to.isBefore(from) &&
      !to.isBefore(other.from);

  Map<String, Object?> toData() => {
    'memberId': memberId,
    'from': _day(from),
    'to': _day(to),
    'substituteId': substituteId,
    if (title.isNotEmpty) 'title': title,
    // Also when not: missing is an app that does not know it yet.
    shareRestrictedKey: shareRestricted,
  };

  /// [data] of an absence as it is kept when [writerId] writes it over
  /// [before] (null for a new one): only the absent member agrees to
  /// [shareRestricted] or takes it back. When somebody else changes who is
  /// away, who stands in or when, what they agreed to no longer holds
  /// (#715). The server keeps to it, whatever an app sends.
  static Map<String, Object?> withConsent(
    Map<String, Object?> data, {
    required String writerId,
    Map<String, Object?>? before,
  }) {
    final agreed = before?[shareRestrictedKey] == true;
    final samePerson = before?['memberId'] == data['memberId'];
    final own = data['memberId'] == writerId;
    return {
      ...data,
      shareRestrictedKey: own && data.containsKey(shareRestrictedKey)
          ? data[shareRestrictedKey] == true
          // An app that does not know it leaves it as it was.
          : agreed &&
                samePerson &&
                (own || _agreedTo.every((key) => before![key] == data[key])),
    };
  }

  static const _agreedTo = ['substituteId', 'from', 'to'];
}

String _day(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-'
    '${date.month.toString().padLeft(2, '0')}-'
    '${date.day.toString().padLeft(2, '0')}';

/// The absence of [memberId] on [day]. Absences of one member should not
/// overlap, but two devices can save them offline: then the one that began
/// last counts (a weekend inside a long stay is the more specific), then
/// the shorter, then the smaller id. App and server both choose with this,
/// so the substitute the app shows is the only one the server lets see the
/// member's private tasks.
MemberAbsence? absenceFor(
  Iterable<MemberAbsence> absences,
  String memberId,
  DateTime day,
) {
  MemberAbsence? best;
  for (final absence in absences) {
    if (absence.memberId != memberId || !absence.covers(day)) continue;
    if (best == null || _morePrecise(absence, best)) best = absence;
  }
  return best;
}

bool _morePrecise(MemberAbsence a, MemberAbsence b) {
  if (a.from != b.from) return a.from.isAfter(b.from);
  if (a.to != b.to) return a.to.isBefore(b.to);
  return a.id.compareTo(b.id) < 0;
}
