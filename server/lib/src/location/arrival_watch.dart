import 'package:famio_shared/famio_shared.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:timezone/timezone.dart' as tz;

import '../accounts.dart';
import '../i18n.dart';
import '../push/push_service.dart';
import '../record_store.dart';
import 'location_service.dart';

/// "Nicht angekommen" (#628): the adults hear when a member expected at a
/// place by a time (an [ArrivalWatch]) has not arrived, or that Famio
/// cannot tell.
///
/// Called every minute (see FamioServerApp). It reads only what is there
/// anyway: the positions the member's phone shares ([LocationService]),
/// holidays, absences and the family's holidays. It keeps nothing but a
/// mark per watch and day that the adults were told (`arrival_notices`),
/// so a restart does not tell them twice; the marks go after [keep].
///
/// A stay at the place counts from the start of the window
/// ([ArrivalWatch.fromMinute], by default 90 minutes before the time) up to
/// the check, [ArrivalWatch.graceMinutes] after the time: a precise
/// position within the place's radius, or the place the member is at by
/// the places logic, confirmed in that window or within [staleAfter]. An
/// arrival before the window counts while the member is still there. If
/// there is none, the notice says so only when a precise position from the
/// last [staleAfter] lies elsewhere; otherwise it says why Famio cannot
/// tell (sharing paused or off, no recent position). Never a guess.
class ArrivalWatcher {
  ArrivalWatcher({
    required this.db,
    required this.records,
    required this.accounts,
    required this.locations,
    required this.location,
    required this.settings,
    this.push,
    this.onChanged,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final Database db;
  final RecordStore records;
  final Accounts accounts;
  final LocationService locations;

  /// The family's time zone: days, times and weekdays are read on its
  /// clock (also across the changes to and from summer time).
  final tz.Location Function() location;

  /// The effective server settings (region, country, hidden modules).
  final ServerSettings Function() settings;
  final PushService? push;

  /// Called after records changed (watches cleaned up).
  final void Function()? onChanged;
  final DateTime Function() _clock;

  /// A position older than this says nothing about where the member is now.
  static const staleAfter = Duration(minutes: 30);

  /// A check the server missed (it was down) is made up for this long.
  static const catchUp = Duration(hours: 2);

  /// After a notice, the arrival is told for this long.
  static const followUpFor = Duration(hours: 6);

  /// How long the marks of what was told are kept.
  static const keep = Duration(days: 2);

  /// Looks at every watch whose time has come; returns how many expected
  /// arrivals it reported missing or unclear.
  int check({DateTime? now}) {
    // The family hid location: nothing is kept, nobody is watched.
    if (!locations.enabled) return 0;
    final zone = location();
    final at = tz.TZDateTime.from(now ?? _clock(), zone);
    final watches = <(ArrivalWatch, SyncRecord)>[
      for (final r in records.all(Collections.arrivalWatches))
        if (_parse(r) case final w?) (w, r),
    ];
    if (watches.isEmpty) return 0;
    final places = {
      for (final r in records.all(Collections.places))
        r.id: Place.fromRecord(r),
    };
    final members = {for (final m in accounts.members()) m.id: m};
    final hidden = LocationSettings.fromRecord(
      records.get(Collections.locationSettings, LocationSettings.recordId),
    );
    final today = DateTime.utc(at.year, at.month, at.day);
    var told = 0;
    for (final (watch, record) in watches) {
      final member = members[watch.memberId];
      final place = places[watch.placeId];
      if (member == null ||
          place == null ||
          !(member.isAdult || member.isChild) ||
          hidden.hides(member.id)) {
        continue;
      }
      // The window of yesterday may end after midnight.
      for (final day in [
        today,
        DateTime.utc(today.year, today.month, today.day - 1),
      ]) {
        if (_checkDay(watch, record, member, place, day, at, zone)) told++;
      }
    }
    return told;
  }

  ArrivalWatch? _parse(SyncRecord r) {
    try {
      return ArrivalWatch.fromRecord(r);
    } on FormatException {
      return null;
    } on TypeError {
      return null;
    }
  }

  /// [watch] on [day] (a date, UTC midnight). Returns whether a notice
  /// went out.
  bool _checkDay(
    ArrivalWatch watch,
    SyncRecord record,
    FamilyMember member,
    Place place,
    DateTime day,
    tz.TZDateTime now,
    tz.Location zone,
  ) {
    if (!watch.weekdays.contains(day.weekday)) return false;
    tz.TZDateTime clock(int minute) => tz.TZDateTime(
      zone,
      day.year,
      day.month,
      day.day,
      minute ~/ 60,
      minute % 60,
    );
    final deadline = clock(watch.byMinute);
    final check = deadline.add(Duration(minutes: watch.graceMinutes));
    final start = clock(watch.fromMinute);
    final key = _dayKey(day);
    final mark = db.select(
      'SELECT sent_at, arrived_at FROM arrival_notices'
      ' WHERE watch_id = ? AND day = ?',
      [watch.id, key],
    ).firstOrNull;
    if (mark != null) {
      _followUp(watch, member, place, key, mark, start, now);
      return false;
    }
    if (now.isBefore(check) || !now.isBefore(check.add(catchUp))) {
      return false;
    }
    // Set up or changed after this day's check: from the next one on.
    if (!check.isAfter(
      DateTime.fromMillisecondsSinceEpoch(record.updatedAt, isUtc: true),
    )) {
      return false;
    }
    if (_dayOff(watch, member, day)) return false;
    // The member shares nothing at that time by their own schedule.
    if (!locations.sharesAt(member.id, deadline)) return false;
    if (_arrival(member, place, start, now) != null) return false;
    final doubt = _doubt(member, place, now);
    db.execute(
      'INSERT OR IGNORE INTO arrival_notices (watch_id, day, sent_at)'
      ' VALUES (?, ?, ?)',
      [watch.id, key, now.millisecondsSinceEpoch],
    );
    if (db.updatedRows == 0) return false;
    final name = member.name;
    final time = _time(deadline, zone);
    push?.deliver(
      () => PushNotice(
        to: _adults(member.id),
        title: doubt == null ? t('Noch nicht angekommen') : t('Ankunft unklar'),
        body: doubt == null
            ? t(
                '{name} ist noch nicht bei „{place}“ angekommen (erwartet bis {time}).',
                {'name': name, 'place': place.name, 'time': time},
              )
            : t(
                'Ob {name} bei „{place}“ angekommen ist (erwartet bis {time}), ist unklar: {reason}',
                {
                  'name': name,
                  'place': place.name,
                  'time': time,
                  'reason': _reason(doubt, now, zone),
                },
              ),
        brief: t('Eine erwartete Ankunft fehlt'),
        tag: 'hourglass',
        place: true,
        target: const NoticeTarget.section('location'),
        category: NoticeCategory.places,
      ),
      records.get(Collections.memberLocations, member.id),
    );
    return true;
  }

  /// After a notice: the arrival, once, to the adults who do not hear of
  /// it anyway (those notified of arrivals at [place] get that notice).
  void _followUp(
    ArrivalWatch watch,
    FamilyMember member,
    Place place,
    String key,
    Row mark,
    DateTime start,
    tz.TZDateTime now,
  ) {
    if (mark['arrived_at'] != null) return;
    final sent = DateTime.fromMillisecondsSinceEpoch(
      mark['sent_at'] as int,
      isUtc: true,
    );
    if (!now.isBefore(sent.add(followUpFor))) return;
    final arrived = _arrival(member, place, start, now);
    if (arrived == null) return;
    db.execute(
      'UPDATE arrival_notices SET arrived_at = ? WHERE watch_id = ? AND day = ?',
      [now.millisecondsSinceEpoch, watch.id, key],
    );
    final to = _adults(member.id).difference(place.notifyMemberIds.toSet());
    if (to.isEmpty) return;
    final name = member.name;
    final time = _time(arrived, location());
    push?.deliver(
      () => PushNotice(
        to: to,
        title: t('Angekommen'),
        body: t('{name} ist bei „{place}“ angekommen ({time}).', {
          'name': name,
          'place': place.name,
          'time': time,
        }),
        brief: t('Neue Ortsmeldung'),
        tag: 'round_pushpin',
        place: true,
        target: const NoticeTarget.section('location'),
        category: NoticeCategory.places,
      ),
      records.get(Collections.memberLocations, member.id),
    );
  }

  /// The adults but [memberId]: they decide about watches and see where
  /// everybody is. Whether a notice reaches each of them (the kind
  /// "Orte und Standort" switched off, the position not theirs to see)
  /// [PushService.deliver] decides.
  Set<String> _adults(String memberId) => {
    for (final m in accounts.members())
      if (m.isAdult && m.id != memberId) m.id,
  };

  /// When [member] was at [place] in the window from [start] on, or is
  /// there now; null if no position shows it.
  DateTime? _arrival(
    FamilyMember member,
    Place place,
    DateTime start,
    DateTime now,
  ) {
    final visit = locations.firstVisit(member.id, place, from: start, to: now);
    if (visit != null) return visit;
    // The places logic also keeps a place on coarse positions nearby.
    final state = locations.placeOf(member.id);
    final lastFix = state.lastFix;
    if (state.placeId == place.id &&
        lastFix != null &&
        (!lastFix.isBefore(start) || now.difference(lastFix) <= staleAfter)) {
      return state.placeSince ?? lastFix;
    }
    // Arrived before the window and still there.
    final latest = locations.latestPrecise(member.id);
    if (latest != null &&
        now.difference(latest.at) <= staleAfter &&
        distanceMeters(
              latest.latitude,
              latest.longitude,
              place.latitude,
              place.longitude,
            ) <=
            place.radius) {
      return latest.at;
    }
    return null;
  }

  /// Why Famio cannot tell whether [member] arrived; null when a recent
  /// precise position shows they are elsewhere.
  _Doubt? _doubt(FamilyMember member, Place place, DateTime now) {
    if (locations.isPaused(member.id)) return const _Doubt(_DoubtKind.paused);
    final r = records.get(Collections.memberLocations, member.id);
    final shown = r == null || r.deleted ? null : MemberLocation.fromRecord(r);
    if (shown == null ||
        shown.state == SharingState.denied ||
        shown.state == SharingState.off) {
      return const _Doubt(_DoubtKind.off);
    }
    final latest = locations.latestPrecise(member.id)?.at;
    if (latest == null || now.difference(latest) > staleAfter) {
      return _Doubt(_DoubtKind.stale, latest);
    }
    return null;
  }

  String _reason(_Doubt doubt, tz.TZDateTime now, tz.Location zone) {
    final last = doubt.last;
    return switch (doubt.kind) {
      _DoubtKind.paused => t('Die Standortfreigabe ist pausiert.'),
      _DoubtKind.off => t('Das Handy teilt gerade keinen Standort.'),
      _DoubtKind.stale
          when last != null && _same(tz.TZDateTime.from(last, zone), now) =>
        t('Der letzte genaue Standort ist von {time}.', {
          'time': _time(last, zone),
        }),
      _DoubtKind.stale => t('Heute kam noch kein genauer Standort.'),
    };
  }

  /// Whether [member] has the day off at all: a public holiday, a family
  /// holiday, their absence, or with [ArrivalWatch.schoolDaysOnly] the
  /// school holidays.
  bool _dayOff(ArrivalWatch watch, FamilyMember member, DateTime day) {
    if (_publicHoliday(day)) return true;
    if (vacationOn([
          for (final r in records.all(Collections.vacations))
            Vacation.fromRecord(r),
        ], day) !=
        null) {
      return true;
    }
    if (absenceFor(
          [
            for (final r in records.all(Collections.absences))
              MemberAbsence.fromRecord(r),
          ],
          member.id,
          day,
        ) !=
        null) {
      return true;
    }
    return watch.schoolDaysOnly && _schoolHoliday(day);
  }

  /// A public holiday of the family's federal state or canton; without
  /// one, a holiday of every state of the country (New Year's Day …).
  bool _publicHoliday(DateTime day) {
    final s = settings();
    final region = parseHolidayRegion(s.holidayRegion);
    bool listed(List<Holiday> list) => list.any((h) => _same(h.date, day));
    if (region != null) return listed(region.holidays(day.year));
    final country = FamilyCountry.parse(s.country) ?? FamilyCountry.de;
    return country.regions.every((r) => listed(r.holidays(day.year)));
  }

  /// School holidays as far as the server knows them: in Germany the KMK's
  /// dates for the family's state and the school holiday calendars the
  /// family subscribed to (also beyond those dates), in Austria the
  /// Schulzeitgesetz. Swiss school holidays differ by municipality; Famio
  /// knows none there.
  bool _schoolHoliday(DateTime day) {
    final key = _dayKey(day);
    final rev = records.currentRev;
    if (_schoolCache[key] case (
      final cachedRev,
      final off,
    ) when cachedRev == rev) {
      return off;
    }
    final off = _isSchoolHoliday(day);
    if (_schoolCache.length > 8) _schoolCache.clear();
    _schoolCache[key] = (rev, off);
    return off;
  }

  final _schoolCache = <String, (int, bool)>{};

  bool _isSchoolHoliday(DateTime day) {
    final region = parseHolidayRegion(settings().holidayRegion);
    if (region case final GermanState state) {
      for (final h in [
        ...?officialSchoolHolidays[state],
        ...?schoolHolidayAdditions[state],
      ]) {
        if (!day.isBefore(h.first) && day.isBefore(h.end)) return true;
      }
    }
    if (region case final AustrianState state) {
      // The Christmas holidays begin the year before.
      for (final year in [day.year - 1, day.year]) {
        for (final p in austrianSchoolHolidays(year, state)) {
          if (!day.isBefore(_date(p.first)) && !day.isAfter(_date(p.last))) {
            return true;
          }
        }
      }
    }
    final feeds = {
      for (final r in records.all(Collections.calendarSubscriptions))
        if (schoolHolidayState(CalendarSubscription.fromRecord(r).url) != null)
          r.id,
    };
    if (feeds.isEmpty) return false;
    final zone = location();
    final dayStart = tz.TZDateTime(zone, day.year, day.month, day.day);
    final dayEnd = tz.TZDateTime(zone, day.year, day.month, day.day + 1);
    for (final r in records.all(Collections.externalEvents)) {
      if (!feeds.contains(r.data['sourceId'])) continue;
      final CalendarEvent e;
      try {
        e = CalendarEvent.fromRecord(r);
      } on Object {
        continue;
      }
      if (e.allDay) {
        if (!day.isBefore(_date(e.start)) && day.isBefore(_date(e.end))) {
          return true;
        }
      } else if (e.start.isBefore(dayEnd) && e.end.isAfter(dayStart)) {
        return true;
      }
    }
    return false;
  }

  /// Removes the marks after [keep] and the watches of places or members
  /// that are gone. Returns whether records changed.
  bool collectGarbage({DateTime? now}) {
    final at = now ?? _clock();
    db.execute('DELETE FROM arrival_notices WHERE sent_at < ?', [
      at.subtract(keep).millisecondsSinceEpoch,
    ]);
    final places = {for (final r in records.all(Collections.places)) r.id};
    final members = {for (final m in accounts.members()) m.id};
    final changed = records.writeAsServer([
      for (final r in records.all(Collections.arrivalWatches))
        if (!places.contains(r.data['placeId']) ||
            !members.contains(r.data['memberId']))
          SyncRecord(
            collection: r.collection,
            id: r.id,
            data: const {},
            deleted: true,
            updatedAt: 0,
          ),
    ]);
    if (changed) onChanged?.call();
    return changed;
  }

  /// "08:00" on the family's clock.
  static String _time(DateTime at, tz.Location zone) {
    final local = tz.TZDateTime.from(at, zone);
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(local.hour)}:${two(local.minute)}';
  }

  static String _dayKey(DateTime day) =>
      '${day.year.toString().padLeft(4, '0')}-'
      '${day.month.toString().padLeft(2, '0')}-'
      '${day.day.toString().padLeft(2, '0')}';

  /// The date of [d] (its year, month and day) as UTC midnight.
  static DateTime _date(DateTime d) => DateTime.utc(d.year, d.month, d.day);

  static bool _same(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;
}

enum _DoubtKind { paused, off, stale }

/// Why it is unclear whether somebody arrived; [last] the time of the
/// newest precise position, for [_DoubtKind.stale].
class _Doubt {
  const _Doubt(this.kind, [this.last]);

  final _DoubtKind kind;
  final DateTime? last;
}
