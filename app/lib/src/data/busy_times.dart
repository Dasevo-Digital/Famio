import 'package:famio_client/famio_client.dart';

import 'family_extras.dart';

/// When somebody is busy on one day by the calendars of their phones.
class BusyDay {
  const BusyDay({
    required this.memberId,
    required this.allDay,
    required this.times,
    required this.readAt,
  });

  final String memberId;

  /// Busy the whole day, whatever [times] say.
  final bool allDay;

  /// In the family's time zone, in order, cut to the day.
  final List<({DateTime start, DateTime end})> times;

  /// When the phones last confirmed it (the oldest of several).
  final DateTime readAt;
}

/// A time a member is busy, in the family's time zone.
typedef BusySpan = ({String memberId, DateTime start, DateTime end});

/// Busy times from the phones' calendars (#691). Apart from the family's
/// appointments ([FamilyData.occurrences]) on purpose: only the calendar and
/// "Wann haben alle Zeit?" ask for them. They fill every working day, so the
/// start page, wall display, widget, reminders, overviews, search and
/// printed plans leave them out.
extension BusyTimesData on SyncEngine {
  /// Guests, carers and service accounts neither share nor see any.
  bool get sharesBusyTimes =>
      myRole == MemberRole.adult || myRole == MemberRole.child;

  /// What still counts, by member; two phones of one person are one.
  Map<String, List<BusyTimes>> _busyByMember(DateTime? now) {
    final at = now ?? DateTime.fromMillisecondsSinceEpoch(this.now);
    final known = {for (final m in members) m.id};
    final result = <String, List<BusyTimes>>{};
    for (final times in parsed(
      Collections.busyTimes,
      'busy times',
      BusyTimes.fromRecord,
    )) {
      if (times.isStale(at) || !known.contains(times.memberId)) continue;
      (result[times.memberId] ??= []).add(times);
    }
    return result;
  }

  /// [sources] between [from] and [to] as one.
  static BusyTimes _together(
    String memberId,
    List<BusyTimes> sources,
    DateTime from,
    DateTime to,
  ) => BusyTimes.of(
    id: '',
    memberId: memberId,
    from: from.millisecondsSinceEpoch,
    to: to.millisecondsSinceEpoch,
    blocks: [for (final s in sources) ...s.blocks],
    days: [for (final s in sources) ...s.days],
    updatedAt: 0,
  );

  /// Who is busy on [day] and when, in the members' order, oneself last.
  List<BusyDay> busyOn(DateTime day, {DateTime? now}) {
    final byMember = _busyByMember(now);
    if (byMember.isEmpty) return const [];
    final start = calendar.day(day);
    final end = calendar.addDays(day, 1);
    final date = DateTime.utc(day.year, day.month, day.day);
    DateTime at(int ms) =>
        calendar.local(DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true));
    final result = <BusyDay>[];
    for (final member in [
      for (final m in members)
        if (m.id != memberId) m.id,
      memberId,
    ]) {
      final sources = byMember[member];
      if (sources == null) continue;
      final times = _together(member, sources, start, end);
      final allDay =
          times.days.any(
            (d) => !date.isBefore(d.first) && !date.isAfter(d.last),
          ) ||
          times.blocks.any((b) => b.start <= times.from && b.end >= times.to);
      if (!allDay && times.blocks.isEmpty) continue;
      result.add(
        BusyDay(
          memberId: member,
          allDay: allDay,
          times: [
            for (final b in times.blocks) (start: at(b.start), end: at(b.end)),
          ],
          readAt: DateTime.fromMillisecondsSinceEpoch(
            sources.map((s) => s.updatedAt).reduce((a, b) => a < b ? a : b),
          ),
        ),
      );
    }
    return result;
  }

  /// Everybody's busy times on the calendar days from [from] until before
  /// [to] (at most [BusyTimes.maxWindow]); all-day ones take the whole day.
  List<BusySpan> busyForDays(DateTime from, DateTime to, {DateTime? now}) {
    final start = calendar.day(from);
    final end = calendar.day(to);
    DateTime at(int ms) =>
        calendar.local(DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true));
    return [
      for (final MapEntry(key: member, value: sources) in _busyByMember(
        now,
      ).entries)
        if (_together(member, sources, start, end) case final times) ...[
          for (final b in times.blocks)
            (memberId: member, start: at(b.start), end: at(b.end)),
          for (final d in times.days)
            (
              memberId: member,
              start: calendar.day(d.first),
              end: calendar.addDays(d.last, 1),
            ),
        ],
    ];
  }
}
