import 'dart:math';

import '../ids.dart';
import '../sync_record.dart';
import 'chores.dart' show dayKey, daysBetween;

/// A busy time in ms since epoch (UTC); the end is exclusive.
typedef BusyBlock = ({int start, int end});

/// Whole calendar days, both included, as `DateTime.utc` dates: they are
/// the same days in every time zone.
typedef BusyDays = ({DateTime first, DateTime last});

/// When a member is busy by the calendars of one of their phones (#691),
/// stored in `Collections.busyTimes` with one record per member and device.
///
/// Only times: what the appointments are, where, with whom and in which
/// calendar stays on the phone. Times that overlap or follow each other
/// become one, so not even how many appointments there are shows. The
/// server keeps nothing but these fields, whatever an app sends ([clean]).
class BusyTimes {
  const BusyTimes._({
    required this.id,
    required this.memberId,
    required this.from,
    required this.to,
    required this.blocks,
    required this.days,
    required this.updatedAt,
  });

  /// What [blocks] and [days] of a device's calendars come to between [from]
  /// and [to]. More than [maxBlocks] end the period earlier: what follows is
  /// unknown then, not free.
  factory BusyTimes.of({
    required String id,
    required String memberId,
    required int from,
    required int to,
    required Iterable<BusyBlock> blocks,
    required Iterable<BusyDays> days,
    required int updatedAt,
  }) {
    var end = max(from, min(to, from + maxWindow.inMilliseconds));
    var merged = _mergeBlocks(blocks, from, end);
    if (merged.length > maxBlocks) {
      end = merged[maxBlocks].start;
      merged = merged.sublist(0, maxBlocks);
    }
    return BusyTimes._(
      id: id,
      memberId: memberId,
      from: from,
      to: end,
      blocks: List.unmodifiable(merged),
      days: List.unmodifiable(
        // The period's edges are midnights of the device's zone, up to 14
        // hours off UTC: a day more on both sides belongs to it.
        _mergeDays(days, _utcDay(from).subtract(_day), _utcDay(end).add(_day)),
      ),
      updatedAt: updatedAt,
    );
  }

  /// Throws a [FormatException] for anything that is not made of times.
  factory BusyTimes.fromRecord(SyncRecord r) {
    Never invalid() => throw const FormatException('Invalid busy times');
    // The latest instant Dart knows; beyond it no date can be made.
    int instant(Object? value) =>
        value is int && value >= 0 && value <= 8640000000000000
        ? value
        : invalid();
    List<Object?> pair(Object? value) =>
        value is List && value.length == 2 ? value : invalid();
    DateTime date(Object? value) => _parseDay(value) ?? invalid();
    final memberId = r.data['memberId'];
    final blocks = r.data['blocks'] ?? const <Object?>[];
    final days = r.data['days'] ?? const <Object?>[];
    if (memberId is! String ||
        memberId.isEmpty ||
        blocks is! List ||
        days is! List) {
      invalid();
    }
    return BusyTimes.of(
      id: r.id,
      memberId: memberId,
      from: instant(r.data['from']),
      to: instant(r.data['to']),
      updatedAt: instant(r.data['updatedAt']),
      blocks: [
        for (final block in blocks.map(pair))
          (start: instant(block[0]), end: instant(block[1])),
      ],
      days: [
        for (final range in days.map(pair))
          (first: date(range[0]), last: date(range[1])),
      ],
    );
  }

  /// How far ahead a phone tells its busy times (eight weeks).
  static const windowDays = 56;

  /// No record covers more, whoever wrote it.
  static const maxWindow = Duration(days: 70);
  static const maxBlocks = 1500;

  /// Unchanged times are sent again after this long, so the others see that
  /// the phone still answers for them.
  static const refreshAfter = Duration(days: 1);

  /// Times nobody confirmed for this long count no more: the phone is lost,
  /// signed out without a connection or no longer in use.
  static const staleAfter = Duration(days: 14);

  /// The server deletes them after this long.
  static const keptFor = Duration(days: 30);

  final String id;
  final String memberId;

  /// The period the times are known for, in ms since epoch.
  final int from;
  final int to;

  /// In order, without overlaps, within the period.
  final List<BusyBlock> blocks;

  /// All-day entries, apart from [blocks]: a day is the same day in every
  /// time zone, an instant is not. In order, without overlaps.
  final List<BusyDays> days;

  /// When the phone last read its calendars, by the server's clock.
  final int updatedAt;

  bool isStale(DateTime now) =>
      updatedAt < now.millisecondsSinceEpoch - staleAfter.inMilliseconds;

  /// Whether [other] says the same, whenever it was read.
  bool sameTimes(BusyTimes other) =>
      _sameList(blocks, other.blocks) && _sameList(days, other.days);

  Map<String, Object?> toData() => {
    'memberId': memberId,
    'from': from,
    'to': to,
    'blocks': [
      for (final b in blocks) [b.start, b.end],
    ],
    'days': [
      for (final d in days) [dayKey(d.first), dayKey(d.last)],
    ],
    'updatedAt': updatedAt,
  };

  /// The code of a device in its record's id: random, it says nothing about
  /// the device.
  static String newDevice() => newId().replaceAll('-', '').substring(0, 20);

  static String recordId(String memberId, String device) => '$memberId-$device';

  /// Whether [id] is one of [memberId]'s records. A device's code is hex
  /// digits only: no words fit into an id either.
  static bool isOwnId(String id, String memberId) =>
      id.startsWith('$memberId-') &&
      _device.hasMatch(id.substring(memberId.length + 1));

  static final _device = RegExp(r'^[0-9a-f]{8,27}$');

  /// [r] with the known fields only, the times merged and nothing read later
  /// than [now]. Throws a [FormatException] if it cannot be read.
  static SyncRecord clean(SyncRecord r, {required int now}) {
    if (r.deleted) return r.copyWith(data: const {});
    final times = BusyTimes.fromRecord(r);
    return r.copyWith(
      data: {...times.toData(), 'updatedAt': min(times.updatedAt, now)},
    );
  }

  static const _day = Duration(days: 1);

  static DateTime _utcDay(int ms) {
    final at = DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);
    return DateTime.utc(at.year, at.month, at.day);
  }

  /// "2026-12-31", and nothing else.
  static DateTime? _parseDay(Object? value) {
    if (value is! String || !_dayFormat.hasMatch(value)) return null;
    final parts = [for (final p in value.split('-')) int.parse(p)];
    final day = DateTime.utc(parts[0], parts[1], parts[2]);
    // No 31 February, which Dart would move on.
    return dayKey(day) == value ? day : null;
  }

  static final _dayFormat = RegExp(r'^\d{4}-\d{2}-\d{2}$');

  static List<BusyBlock> _mergeBlocks(
    Iterable<BusyBlock> blocks,
    int from,
    int to,
  ) {
    final sorted = [
      for (final b in blocks)
        if (max(b.start, from) < min(b.end, to))
          (start: max(b.start, from), end: min(b.end, to)),
    ]..sort((a, b) => a.start.compareTo(b.start));
    final merged = <BusyBlock>[];
    for (final b in sorted) {
      final last = merged.lastOrNull;
      if (last == null || b.start > last.end) {
        merged.add(b);
      } else if (b.end > last.end) {
        merged.last = (start: last.start, end: b.end);
      }
    }
    return merged;
  }

  static List<BusyDays> _mergeDays(
    Iterable<BusyDays> days,
    DateTime from,
    DateTime to,
  ) {
    final sorted = [
      for (final d in days)
        if (!d.last.isBefore(d.first) &&
            !d.last.isBefore(from) &&
            !d.first.isAfter(to))
          (
            first: d.first.isBefore(from) ? from : d.first,
            last: d.last.isAfter(to) ? to : d.last,
          ),
    ]..sort((a, b) => a.first.compareTo(b.first));
    final merged = <BusyDays>[];
    for (final d in sorted) {
      final last = merged.lastOrNull;
      if (last == null || daysBetween(last.last, d.first) > 1) {
        merged.add(d);
      } else if (d.last.isAfter(last.last)) {
        merged.last = (first: last.first, last: d.last);
      }
    }
    return merged;
  }

  static bool _sameList<T>(List<T> a, List<T> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}
