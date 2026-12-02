import '../sync_record.dart';

/// "Nicht angekommen" (#628): an adult expects [memberId] at the place
/// [placeId] on [weekdays] by [byMinute], stored in
/// `Collections.arrivalWatches`. Only adults write and receive these.
///
/// The server looks at the positions the member's phone shares anyway: was
/// the member inside the place from [fromMinute] on (or is there now), it
/// says nothing. Otherwise, [graceMinutes] after [byMinute], the adults hear
/// once that day that the member has not arrived – or that Famio cannot
/// tell (no recent position, sharing paused or off). Never on public
/// holidays, family holidays or the member's absences, nor outside the
/// member's sharing schedule; with [schoolDaysOnly] not in school holidays.
///
/// Times are minutes after midnight in the family's time zone; the window
/// stays within one day ([fromMinute] before [byMinute]). Weekdays use
/// Dart's convention: Monday is 1, Sunday 7.
class ArrivalWatch {
  const ArrivalWatch({
    required this.id,
    required this.placeId,
    required this.memberId,
    required this.weekdays,
    required this.byMinute,
    int? fromMinute,
    this.graceMinutes = defaultGrace,
    this.schoolDaysOnly = false,
  }) : ownStart = fromMinute;

  /// Throws a [FormatException] for a watch that cannot work: no weekday,
  /// a time no clock shows, a window that ends before it begins or a grace
  /// period out of [minGrace]–[maxGrace].
  factory ArrivalWatch.fromRecord(SyncRecord r) {
    final placeId = r.data['placeId'];
    final memberId = r.data['memberId'];
    final rawDays = r.data['weekdays'];
    final weekdays = [
      if (rawDays is List)
        for (final day in rawDays)
          if (day is int) day else -1,
    ]..sort();
    final by = parseMinute(r.data['by']);
    final rawFrom = r.data['from'];
    final from = rawFrom == null ? null : parseMinute(rawFrom);
    final grace = r.data['graceMinutes'] ?? defaultGrace;
    final school = r.data['schoolDaysOnly'] ?? false;
    if (placeId is! String ||
        placeId.isEmpty ||
        memberId is! String ||
        memberId.isEmpty ||
        rawDays is! List ||
        weekdays.isEmpty ||
        weekdays.toSet().length != weekdays.length ||
        weekdays.any((d) => d < DateTime.monday || d > DateTime.sunday) ||
        by == null ||
        (rawFrom != null && from == null) ||
        grace is! int ||
        grace < minGrace ||
        grace > maxGrace ||
        school is! bool) {
      throw const FormatException('Ungültige erwartete Ankunft');
    }
    final watch = ArrivalWatch(
      id: r.id,
      placeId: placeId,
      memberId: memberId,
      weekdays: weekdays,
      byMinute: by,
      fromMinute: from,
      graceMinutes: grace,
      schoolDaysOnly: school,
    );
    if (watch.fromMinute >= watch.byMinute) {
      throw const FormatException('Ungültige erwartete Ankunft');
    }
    return watch;
  }

  static const defaultGrace = 15;
  static const minGrace = 5;
  static const maxGrace = 120;

  /// Without a start of its own, the window opens this long before
  /// [byMinute] (at midnight at the earliest).
  static const defaultLead = 90;

  final String id;
  final String placeId;
  final String memberId;

  /// Sorted, without duplicates.
  final List<int> weekdays;

  /// "Spätestens um": minutes after midnight.
  final int byMinute;

  /// The start chosen by hand, if any (see [fromMinute]).
  final int? ownStart;

  /// How long after [byMinute] the adults are told.
  final int graceMinutes;

  /// Not in the school holidays (as far as Famio knows them).
  final bool schoolDaysOnly;

  /// From when a stay at the place counts as the arrival.
  int get fromMinute => ownStart ?? (byMinute - defaultLead).clamp(0, byMinute);

  /// Whether the start was chosen (otherwise [defaultLead] before).
  bool get hasOwnStart => ownStart != null;

  ArrivalWatch copyWith({
    String? memberId,
    List<int>? weekdays,
    int? byMinute,
    int? Function()? fromMinute,
    int? graceMinutes,
    bool? schoolDaysOnly,
  }) => ArrivalWatch(
    id: id,
    placeId: placeId,
    memberId: memberId ?? this.memberId,
    weekdays: weekdays ?? this.weekdays,
    byMinute: byMinute ?? this.byMinute,
    fromMinute: fromMinute == null ? ownStart : fromMinute(),
    graceMinutes: graceMinutes ?? this.graceMinutes,
    schoolDaysOnly: schoolDaysOnly ?? this.schoolDaysOnly,
  );

  Map<String, Object?> toData() => {
    'placeId': placeId,
    'memberId': memberId,
    'weekdays': weekdays,
    'by': formatMinute(byMinute),
    'from': ?_fromText,
    'graceMinutes': graceMinutes,
    if (schoolDaysOnly) 'schoolDaysOnly': true,
  };

  String? get _fromText {
    final from = ownStart;
    return from == null ? null : formatMinute(from);
  }

  /// "08:00".
  static String formatMinute(int minute) =>
      '${(minute ~/ 60).toString().padLeft(2, '0')}:'
      '${(minute % 60).toString().padLeft(2, '0')}';

  /// Minutes after midnight of "8:00" or "08:00"; null for anything else.
  static int? parseMinute(Object? value) {
    final match = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch('$value');
    if (value is! String || match == null) return null;
    final h = int.parse(match[1]!);
    final m = int.parse(match[2]!);
    if (h > 23 || m > 59) return null;
    return h * 60 + m;
  }
}
