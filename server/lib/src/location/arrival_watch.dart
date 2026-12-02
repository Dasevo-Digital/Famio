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
/// mark per watch and day (`arrival_notices`): that the adults were told,
/// so a restart does not tell them again, or that the day was judged
/// without a notice, so it is judged once. The marks go after [keep].
///
/// A stay at the place counts from the start of the window
/// ([ArrivalWatch.fromMinute], by default 90 minutes before the time) up to
/// the check, [ArrivalWatch.graceMinutes] after the time: a precise
/// position within the place's radius, or the place the member is at by
/// the places logic. An arrival before the window counts while the member
/// is still there. Positions measured after the check are a late arrival.
/// Without an arrival the notice says the member has not arrived only when
/// a precise position measured after the time lies clearly elsewhere and
/// nothing newer lies near the place; otherwise it says why Famio cannot
/// tell (sharing paused or off, several devices, no precise position since
/// the time, one too coarse near the place). Never a guess.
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
    this.onError,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now {
    _startedAt = _clock();
  }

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

  /// Told (once, not every minute) when a check or the clean-up failed;
  /// the server goes on (the audit log).
  final void Function(String line)? onError;
  final DateTime Function() _clock;
  late final DateTime _startedAt;

  /// A position older than this says nothing about where the member is now.
  static const staleAfter = Duration(minutes: 30);

  /// A check the server missed (it was down) is made up for this long.
  static const catchUp = Duration(hours: 2);

  /// A check this late was missed, not just made with the next minute.
  static const onTime = Duration(minutes: 2);

  /// After a start, missed checks wait this long: the phones first send
  /// what they measured while the server was down.
  static const settle = Duration(minutes: 15);

  /// After a notice, the arrival is told for this long.
  static const followUpFor = Duration(hours: 6);

  /// How long the marks of what was told are kept.
  static const keep = Duration(days: 2);

  String? _lastError;

  /// Looks at every watch whose time has come; returns how many expected
  /// arrivals it reported missing, unclear or late. Never throws: what
  /// fails is reported to [onError] once, and the next minute tries again.
  int check({DateTime? now}) {
    var failed = false;
    try {
      final told = _check(now ?? _clock(), () => failed = true);
      if (!failed) _lastError = null;
      return told;
    } on Object catch (e) {
      _report('Prüfung', e);
      return 0;
    }
  }

  int _check(DateTime now, void Function() failed) {
    // The family hid location: nothing is kept, nobody is watched.
    if (!locations.enabled) return 0;
    final zone = location();
    final at = tz.TZDateTime.from(now, zone);
    final watches = <(ArrivalWatch, SyncRecord)>[
      for (final r in records.all(Collections.arrivalWatches))
        if (_parse(r) case final w?) (w, r),
    ];
    if (watches.isEmpty) return 0;
    final places = {
      for (final p in _read(Collections.places, Place.fromRecord)) p.id: p,
    };
    final members = {for (final m in accounts.members()) m.id: m};
    final LocationSettings hidden;
    try {
      hidden = LocationSettings.fromRecord(
        records.get(Collections.locationSettings, LocationSettings.recordId),
      );
    } on Object catch (e) {
      // Who is left out of "Wo ist wer?" cannot be read: nobody is told
      // about anybody.
      failed();
      _report('Prüfung', e);
      return 0;
    }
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
        try {
          if (_checkDay(watch, record, member, place, day, at, zone)) told++;
        } on Object catch (e) {
          // One watch that fails keeps the others going.
          failed();
          _report('Prüfung', e);
        }
      }
    }
    return told;
  }

  ArrivalWatch? _parse(SyncRecord r) {
    try {
      return ArrivalWatch.fromRecord(r);
    } on Object {
      return null;
    }
  }

  /// The records of [collection] that can be read; old or broken ones are
  /// left out instead of stopping the checks.
  List<T> _read<T>(String collection, T Function(SyncRecord) parse) {
    final out = <T>[];
    for (final r in records.all(collection)) {
      try {
        out.add(parse(r));
      } on Object {
        continue;
      }
    }
    return out;
  }

  void _report(String what, Object e) {
    final line = '[ankunft] $what fehlgeschlagen: ${e.runtimeType}';
    if (line == _lastError) return;
    _lastError = line;
    onError?.call(line);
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
      'SELECT sent_at, arrived_at, quiet_for FROM arrival_notices'
      ' WHERE watch_id = ? AND day = ?',
      [watch.id, key],
    ).firstOrNull;
    if (mark != null) {
      final quietFor = mark['quiet_for'] as int?;
      if (quietFor == null) {
        _followUp(watch, member, place, key, mark, start, now);
        return false;
      }
      // Judged already, unless the watch changed since.
      if (quietFor == record.updatedAt) return false;
      db.execute('DELETE FROM arrival_notices WHERE watch_id = ? AND day = ?', [
        watch.id,
        key,
      ]);
    }
    if (now.isBefore(check) || !now.isBefore(check.add(catchUp))) {
      return false;
    }
    // Judged without a notice: not again this day, also not every minute
    // (holidays, absences and positions are read once).
    void quiet() => db.execute(
      'INSERT OR REPLACE INTO arrival_notices'
      ' (watch_id, day, sent_at, quiet_for) VALUES (?, ?, ?, ?)',
      [watch.id, key, now.millisecondsSinceEpoch, record.updatedAt],
    );
    // Set up or changed after this day's check: from the next one on.
    if (!check.isAfter(
      DateTime.fromMillisecondsSinceEpoch(record.updatedAt, isUtc: true),
    )) {
      quiet();
      return false;
    }
    // A check missed while the server was down waits until the phones had
    // time to send what they measured meanwhile.
    if (now.difference(check) > onTime && now.difference(_startedAt) < settle) {
      return false;
    }
    final kind = _day(watch, member, day);
    if (kind == _Day.off) {
      quiet();
      return false;
    }
    // Without positions for part of the window Famio could not see an
    // arrival made then: no notice rather than a guess.
    if (!locations.sharesThroughout(member.id, start, deadline)) {
      quiet();
      return false;
    }
    // On time means by the check: positions measured later are late.
    if (_arrival(member, place, start, check) != null) {
      quiet();
      return false;
    }
    final late = _arrival(member, place, check, now);
    final doubt = late == null
        ? _doubt(member, place, deadline, start, check)
        : null;
    db.execute(
      'INSERT OR IGNORE INTO arrival_notices (watch_id, day, sent_at,'
      ' arrived_at) VALUES (?, ?, ?, ?)',
      [
        watch.id,
        key,
        now.millisecondsSinceEpoch,
        late == null ? null : now.millisecondsSinceEpoch,
      ],
    );
    if (db.updatedRows == 0) return false;
    final args = {
      'name': member.name,
      'place': place.name,
      'time': _time(deadline, zone),
    };
    // Built anew for each language (see PushService.deliver).
    PushNotice notice() {
      if (late != null) {
        return PushNotice(
          to: _adults(member.id),
          title: t('Später angekommen'),
          body: t(
            '{name} ist erst um {arrived} bei „{place}“ angekommen (erwartet bis {time}).',
            {...args, 'arrived': _time(late, zone)},
          ),
          brief: t('Neue Ortsmeldung'),
          tag: 'round_pushpin',
          place: true,
          target: const NoticeTarget.section('location'),
          category: NoticeCategory.safety,
        );
      }
      final said = doubt == null
          ? t(
              '{name} ist noch nicht bei „{place}“ angekommen (erwartet bis {time}).',
              args,
            )
          : t(
              'Ob {name} bei „{place}“ angekommen ist (erwartet bis {time}), ist unklar: {reason}',
              {...args, 'reason': _reason(doubt, place, now, zone)},
            );
      return PushNotice(
        to: _adults(member.id),
        title: doubt == null ? t('Noch nicht angekommen') : t('Ankunft unklar'),
        // "Nur an Schultagen" beyond the school holidays Famio knows.
        body: kind == _Day.unknown
            ? '$said ${t('Ob an diesem Tag Schule ist, weiß Famio nicht: Die Schulferien dafür fehlen.')}'
            : said,
        brief: t('Eine erwartete Ankunft fehlt'),
        tag: 'hourglass',
        place: true,
        target: const NoticeTarget.section('location'),
        category: NoticeCategory.safety,
      );
    }

    push?.deliver(notice, records.get(Collections.memberLocations, member.id));
    return true;
  }

  /// After a notice: the arrival, once, to the adults who do not hear of
  /// it anyway (those notified of arrivals at [place] get that notice,
  /// unless they switched such notices off).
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
    // Arrival notices are "Orte und Standort": who switched those off but
    // heard of the missing arrival ("Sicherheit") hears of it here.
    final told = {
      for (final id in place.notifyMemberIds)
        if (push?.noticeChoices(id).allows(NoticeCategory.places) ?? true) id,
    };
    final to = _adults(member.id).difference(told);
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
        category: NoticeCategory.safety,
      ),
      records.get(Collections.memberLocations, member.id),
    );
  }

  /// The adults but [memberId]: they decide about watches and see where
  /// everybody is. Whether a notice reaches each of them (the kind
  /// "Sicherheit" switched off, the position not theirs to see)
  /// [PushService.deliver] decides.
  Set<String> _adults(String memberId) => {
    for (final m in accounts.members())
      if (m.isAdult && m.id != memberId) m.id,
  };

  /// When [member] was at [place] in the window from [start] to [until],
  /// or is there and was by then; null if no position shows it.
  DateTime? _arrival(
    FamilyMember member,
    Place place,
    DateTime start,
    DateTime until,
  ) {
    final visit = locations.firstVisit(
      member.id,
      place,
      from: start,
      to: until,
    );
    if (visit != null) return visit;
    // The places logic also keeps a place on coarse positions nearby.
    final state = locations.placeOf(member.id);
    final lastFix = state.lastFix;
    final since = state.placeSince ?? lastFix;
    if (state.placeId == place.id &&
        lastFix != null &&
        since != null &&
        !since.isAfter(until) &&
        (!lastFix.isBefore(start) || until.difference(lastFix) <= staleAfter)) {
      return since;
    }
    // Arrived before the window and still there.
    final latest = locations.latestPrecise(member.id, until: until);
    if (latest != null &&
        until.difference(latest.at) <= staleAfter &&
        _distance(latest, place) <= place.radius) {
      return latest.at;
    }
    return null;
  }

  /// Why Famio cannot tell whether [member] arrived by [until]; null when
  /// a precise position measured after [deadline] lies clearly elsewhere
  /// and nothing newer lies near [place].
  _Doubt? _doubt(
    FamilyMember member,
    Place place,
    DateTime deadline,
    DateTime start,
    DateTime until,
  ) {
    if (locations.isPaused(member.id)) return const _Doubt(_DoubtKind.paused);
    final MemberLocation? shown;
    try {
      final r = records.get(Collections.memberLocations, member.id);
      shown = r == null || r.deleted ? null : MemberLocation.fromRecord(r);
    } on Object {
      return const _Doubt(_DoubtKind.off);
    }
    if (shown == null ||
        shown.state == SharingState.denied ||
        shown.state == SharingState.off) {
      return const _Doubt(_DoubtKind.off);
    }
    // Only the device switched on last is shown and kept; the other one
    // may be where the member is.
    if (shown.otherDevice != null) return const _Doubt(_DoubtKind.devices);
    // Within the accuracy of a position the member may be at the place.
    bool near(LocationFix f) =>
        _distance(f, place) - (f.accuracy ?? 0) <= place.radius;
    final precise = locations.latestPrecise(member.id, until: until);
    final after = precise == null || precise.at.isBefore(start)
        ? start
        : precise.at;
    for (final f in locations.fixes(member.id, from: after, to: until)) {
      if ((precise == null || f.at.isAfter(precise.at)) && near(f)) {
        return _Doubt(_DoubtKind.near, f.at);
      }
    }
    if (precise == null || precise.at.isBefore(deadline)) {
      return _Doubt(_DoubtKind.stale, precise?.at);
    }
    if (near(precise)) return _Doubt(_DoubtKind.near, precise.at);
    return null;
  }

  String _reason(
    _Doubt doubt,
    Place place,
    tz.TZDateTime now,
    tz.Location zone,
  ) {
    final last = doubt.last;
    return switch (doubt.kind) {
      _DoubtKind.paused => t('Die Standortfreigabe ist pausiert.'),
      _DoubtKind.off => t('Das Handy teilt gerade keinen Standort.'),
      _DoubtKind.devices => t(
        'Mehrere Geräte teilen den Standort; Famio wertet nur eines aus.',
      ),
      _DoubtKind.near => t(
        'Ein Standort von {time} liegt nahe bei „{place}“, ist aber zu ungenau.',
        {'time': _time(last!, zone), 'place': place.name},
      ),
      _DoubtKind.stale
          when last != null && _same(tz.TZDateTime.from(last, zone), now) =>
        t('Der letzte genaue Standort ist von {time}.', {
          'time': _time(last, zone),
        }),
      _DoubtKind.stale => t('Heute kam noch kein genauer Standort.'),
    };
  }

  /// Whether [member] has [day] off: a public holiday, a family holiday,
  /// their absence, or with [ArrivalWatch.schoolDaysOnly] the school
  /// holidays; [_Day.unknown] when Famio does not know them for the day.
  _Day _day(ArrivalWatch watch, FamilyMember member, DateTime day) {
    if (_publicHoliday(day)) return _Day.off;
    if (vacationOn(_read(Collections.vacations, Vacation.fromRecord), day) !=
        null) {
      return _Day.off;
    }
    if (absenceFor(
          _read(Collections.absences, MemberAbsence.fromRecord),
          member.id,
          day,
        ) !=
        null) {
      return _Day.off;
    }
    if (!watch.schoolDaysOnly) return _Day.on;
    return _schoolDay(day);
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

  /// Whether [day] is a school day as far as the server knows the school
  /// holidays: in Germany the KMK's dates for the family's state and the
  /// school holiday calendars the family subscribed to (also beyond those
  /// dates), in Austria the Schulzeitgesetz. Swiss school holidays differ
  /// by municipality; Famio knows none there. Kept per day until the
  /// records change.
  _Day _schoolDay(DateTime day) {
    final key = _dayKey(day);
    final rev = records.currentRev;
    if (_schoolCache[key] case (
      final cachedRev,
      final result,
    ) when cachedRev == rev) {
      return result;
    }
    final result = _findSchoolDay(day);
    if (_schoolCache.length > 8) _schoolCache.clear();
    _schoolCache[key] = (rev, result);
    return result;
  }

  final _schoolCache = <String, (int, _Day)>{};

  _Day _findSchoolDay(DateTime day) {
    final region = parseHolidayRegion(settings().holidayRegion);
    if (region case final GermanState state) {
      for (final h in [
        ...?officialSchoolHolidays[state],
        ...?schoolHolidayAdditions[state],
      ]) {
        if (!day.isBefore(h.first) && day.isBefore(h.end)) return _Day.off;
      }
    }
    if (region case final AustrianState state) {
      // The Christmas holidays begin the year before.
      for (final year in [day.year - 1, day.year]) {
        for (final p in austrianSchoolHolidays(year, state)) {
          if (!day.isBefore(_date(p.first)) && !day.isAfter(_date(p.last))) {
            return _Day.off;
          }
        }
      }
    }
    final feeds = {
      for (final s in _read(
        Collections.calendarSubscriptions,
        CalendarSubscription.fromRecord,
      ))
        if (schoolHolidayState(s.url) != null) s.id,
    };
    final feedEnds = <DateTime>[];
    if (feeds.isNotEmpty) {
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
        feedEnds.add(e.end);
        if (e.allDay) {
          if (!day.isBefore(_date(e.start)) && day.isBefore(_date(e.end))) {
            return _Day.off;
          }
        } else if (e.start.isBefore(dayEnd) && e.end.isAfter(dayStart)) {
          return _Day.off;
        }
      }
    }
    return SchoolHolidaysKnown.of(region, feedEnds).covers(day)
        ? _Day.on
        : _Day.unknown;
  }

  /// Watches changed by members (see [RecordStore.onStored]): an adult
  /// whose arrival somebody else now expects somewhere hears of it once,
  /// whatever kinds of notices they switched off, because the watch reads
  /// where they have been (#628).
  void stored(String userId, List<(SyncRecord, SyncRecord?)> changes) {
    try {
      for (final (r, before) in changes) {
        if (r.collection != Collections.arrivalWatches || r.deleted) continue;
        final watch = _parse(r);
        if (watch == null || watch.memberId == userId) continue;
        final member = accounts.byId(watch.memberId);
        if (member == null || !member.isAdult) continue;
        final prior = before == null || before.deleted ? null : _parse(before);
        if (prior != null &&
            prior.memberId == watch.memberId &&
            prior.placeId == watch.placeId) {
          continue; // Only a time or the days changed: told already.
        }
        final placeRecord = records.get(Collections.places, watch.placeId);
        final String placeName;
        try {
          placeName = placeRecord == null
              ? '?'
              : Place.fromRecord(placeRecord).name;
        } on Object {
          continue;
        }
        final who = accounts.byId(userId)?.name;
        final time = ArrivalWatch.formatMinute(watch.byMinute);
        push?.deliver(
          () => PushNotice(
            to: {member.id},
            title: t('Ankunft wird erwartet'),
            body: t(
              '{name} hat eingerichtet, dass die anderen Erwachsenen erfahren, wenn du nicht bis {time} bei „{place}“ bist.',
              {'name': who ?? t('Jemand'), 'time': time, 'place': placeName},
            ),
            brief: t('Ankunft wird erwartet'),
            tag: 'information_source',
            target: const NoticeTarget.section('location'),
          ),
          null,
        );
      }
    } on Object catch (e) {
      _report('Mitteilung', e);
    }
  }

  /// Removes the marks after [keep] and the watches of places or members
  /// that are gone. Returns whether records changed. Never throws (see
  /// [check]).
  bool collectGarbage({DateTime? now}) {
    try {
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
    } on Object catch (e) {
      _report('Aufräumen', e);
      return false;
    }
  }

  /// "08:00" on the family's clock.
  static String _time(DateTime at, tz.Location zone) {
    final local = tz.TZDateTime.from(at, zone);
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(local.hour)}:${two(local.minute)}';
  }

  static double _distance(LocationFix f, Place place) =>
      distanceMeters(f.latitude, f.longitude, place.latitude, place.longitude);

  static String _dayKey(DateTime day) =>
      '${day.year.toString().padLeft(4, '0')}-'
      '${day.month.toString().padLeft(2, '0')}-'
      '${day.day.toString().padLeft(2, '0')}';

  /// The date of [d] (its year, month and day) as UTC midnight.
  static DateTime _date(DateTime d) => DateTime.utc(d.year, d.month, d.day);

  static bool _same(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;
}

/// How a day counts for a watch: [off] (a holiday, an absence …), [on],
/// or [unknown] when it asks for school days only and Famio does not know
/// the school holidays for it.
enum _Day { off, on, unknown }

enum _DoubtKind { paused, off, devices, near, stale }

/// Why it is unclear whether somebody arrived; [last] the time of the
/// position it is about ([_DoubtKind.near]) or the newest precise one
/// ([_DoubtKind.stale]).
class _Doubt {
  const _Doubt(this.kind, [this.last]);

  final _DoubtKind kind;
  final DateTime? last;
}
