import 'dart:async';
import 'dart:convert';

import 'package:famio_shared/famio_shared.dart';
import 'package:timezone/timezone.dart' as tz;

import '../i18n.dart';
import 'push_service.dart';

/// What happened to an appointment since the others last heard of it (#648):
/// told as one change once it rests, also when several members changed it
/// (#676).
class EventEdit {
  EventEdit(this.before) : after = before, live = before;

  /// The appointment as those know it who did not change it.
  final SyncRecord before;

  /// As it is now; its deletion mark when it was deleted.
  SyncRecord after;

  /// The last version that was not deleted: who could not see that one is
  /// not told that it is gone.
  SyncRecord live;

  /// The appointment as those know it who changed it themselves: [before]
  /// with what they changed.
  final _known = <String, SyncRecord>{};

  /// What belongs together when somebody changes it, the title last: that
  /// alone is no news.
  static const _parts = [
    ['start', 'end', 'allDay', 'recurrence'],
    ['exceptions'],
    ['location'],
    ['bringerId'],
    ['pickerId'],
    ['memberIds'],
    ['title'],
  ];

  bool changedBy(String member) => _known.containsKey(member);

  /// What [member] last knew of the appointment. Who changed the place only
  /// is still told that somebody else moved it.
  SyncRecord knownTo(String member) => _known[member] ?? before;

  /// Who changed it, the last one at the end.
  final _editors = <String>[];

  /// Who made the last change that is not [member]'s own.
  String? lastEditorBut(String member) =>
      _editors.where((e) => e != member).lastOrNull;

  /// Takes in what [member] made of it; whether that is news to the others.
  bool take(String member, SyncRecord next) {
    after = next;
    _editors
      ..remove(member)
      ..add(member);
    if (next.deleted) return true;
    final was = CalendarEvent.fromRecord(live).toData();
    final now = CalendarEvent.fromRecord(next).toData();
    final changed = [
      for (final part in _parts)
        if (part.any((key) => jsonEncode(was[key]) != jsonEncode(now[key])))
          ...part,
    ];
    live = next;
    final known = knownTo(member);
    _known[member] = known.copyWith(
      data: {...known.data, for (final key in changed) key: next.data[key]},
    );
    return changed.any((key) => key != 'title');
  }

  /// Dates of the series that became appointments of their own ("nur diesen
  /// Termin"): told with those, not as cancelled.
  final detached = <DateTime>{};

  /// Whether single dates of a series were taken out (or put back).
  bool get skipsDates =>
      after.data['recurrence'] != null &&
      jsonEncode(before.data['exceptions'] ?? const []) !=
          jsonEncode(after.data['exceptions'] ?? const []);
}

/// The changes one member made that are not told yet, by appointment.
class EventEdits {
  final byId = <String, EventEdit>{};

  /// When the first of them began to rest.
  var since = DateTime.now();
  Timer? timer;
}

/// A notice for one member; built in the language it goes out in.
typedef MemberNotice = ({String member, PushNotice Function() build});

enum _Lift { bring, pick }

/// The notices about new, moved, changed and cancelled appointments (#648).
///
/// Only who takes part or drives hears of them, not whoever made the change;
/// an appointment for the whole family (nobody named) tells its drivers
/// only. Notes, colours, reminders, attachments and who sees it are no news,
/// neither is anything about an appointment that is over. Confidential ones
/// say only that something happened and by whom.
class EventNotices {
  EventNotices({
    required this.zone,
    required this.now,
    required this.editor,
    required this.name,
  });

  final tz.Location zone;
  final DateTime now;

  /// Who made the change: not told.
  final String editor;

  /// A member's name.
  final String Function(String? id) name;

  /// The appointment with its times in the family's zone.
  CalendarEvent read(SyncRecord r) =>
      CalendarEvent.fromRecord(r).inTimeZone(zone.name);

  // --- what is told ----------------------------------------------------------

  List<MemberNotice> created(SyncRecord r) {
    final event = read(r);
    if (event.sourceId != null || _over(event)) return const [];
    return [
      for (final m in _named(event).difference({editor}))
        (member: m, build: () => _new(event, m, event.confidential)),
    ];
  }

  /// [confidential]: also when only its current version is.
  List<MemberNotice> changed(EventEdit edit, {bool confidential = false}) {
    final before = read(edit.before);
    if (before.sourceId != null) return const [];
    // As each of them knows it: not everybody knows the same version when
    // several members changed it.
    CalendarEvent known(String member) =>
        edit.changedBy(member) ? read(edit.knownTo(member)) : before;
    if (edit.after.deleted) {
      if (_over(before) && _over(read(edit.live))) return const [];
      final secret = confidential || before.confidential;
      return [
        for (final m in {
          ..._named(before),
          ..._named(read(edit.live)),
        }.difference({editor}))
          if (_named(known(m)).contains(m) && !_over(known(m)))
            (member: m, build: () => _cancelled(known(m), m, secret)),
      ];
    }
    final after = read(edit.after);
    if (after.sourceId != null || (_over(before) && _over(after))) {
      return const [];
    }
    final secret = confidential || before.confidential || after.confidential;
    return [
      for (final m in {..._named(before), ..._named(after)})
        if (_change(
              known(m),
              after,
              m,
              // Of a confidential one only the name is told: not their own,
              // when somebody else's change is what is new to them (#694).
              edit.lastEditorBut(m) ?? editor,
              _skipped(edit, known(m), after),
              secret,
            )
            case final build?)
          (member: m, build: build),
    ];
  }

  /// The date of a series in [edits] that [r], a new appointment of the same
  /// member, replaces ("nur diesen Termin" ändern): the date as an
  /// appointment of its own, to compare [r] with. Null for any other new
  /// appointment. Nothing says that the two belong together, so they must
  /// have the title in common, or time, people and audience: with other
  /// people the one is cancelled and the other one new (#676).
  SyncRecord? detachedFrom(Iterable<EventEdit> edits, SyncRecord r) {
    final event = read(r);
    if (event.recurrence != null || event.sourceId != null) return null;
    (int, EventEdit, Occurrence)? best;
    for (final edit in edits) {
      final before = read(edit.before);
      final sameTitle = before.title.trim() == event.title.trim();
      final samePeople =
          _named(before).length == _named(event).length &&
          _named(before).containsAll(_named(event)) &&
          before.confidential == event.confidential &&
          jsonEncode(edit.before.visibleTo) == jsonEncode(r.visibleTo);
      for (final o in _addedDates(edit, before, read(edit.after))) {
        final apart = o.start.difference(event.start).inMinutes.abs();
        if (!sameTitle && (apart != 0 || !samePeople)) continue;
        if (best == null || apart < best.$1) best = (apart, edit, o);
      }
    }
    if (best == null) return null;
    final (_, edit, date) = best;
    edit.detached.add(date.start);
    return edit.before.copyWith(
      data: {...edit.before.data, ..._single(date).toData()},
    );
  }

  // --- the notices -----------------------------------------------------------

  PushNotice _notice({
    required String member,
    required String brief,
    required String title,
    required List<String?> lines,
    required NoticeTarget target,
    required bool confidential,
    String? by,
  }) => PushNotice(
    to: {member},
    // Confidential: neither title nor place nor time leaves the server,
    // also with details on (see [PushService]'s notice about comments).
    title: confidential ? brief : title,
    body: confidential ? name(by ?? editor) : lines.nonNulls.join(' · '),
    brief: brief,
    tag: 'calendar',
    target: target,
    category: NoticeCategory.events,
  );

  PushNotice _new(
    CalendarEvent e,
    String member,
    bool confidential, {
    String? by,
  }) {
    final lifts = _lifts(e, member);
    if (lifts.isNotEmpty) {
      return _driver(e, member, lifts, confidential: confidential, by: by);
    }
    return _notice(
      member: member,
      by: by,
      brief: t('Neuer Termin für dich'),
      title: t('Neuer Termin: {title}', {'title': e.title}),
      lines: [_when(_shown(e))],
      target: NoticeTarget.event(e.id),
      confidential: confidential,
    );
  }

  /// [member] now takes [lifts] (and no longer [lost]); [changes]: what
  /// else changed, else when and where it is.
  PushNotice _driver(
    CalendarEvent e,
    String member,
    Set<_Lift> lifts, {
    Set<_Lift> lost = const {},
    List<String> changes = const [],
    required bool confidential,
    String? by,
  }) => _notice(
    member: member,
    by: by,
    brief: t('Du bist für eine Fahrt eingetragen'),
    title: '${_drives(lifts)}: ${e.title}',
    lines: [
      if (changes.isNotEmpty)
        ...changes
      else ...[
        _liftWhen(_shown(e), lifts),
        if (e.location.trim().isNotEmpty) e.location.trim(),
      ],
      if (lost.isNotEmpty) _drivesNoMore(lost),
      _askReply(e),
    ],
    target: NoticeTarget.event(e.id),
    confidential: confidential,
  );

  PushNotice _cancelled(CalendarEvent e, String member, bool confidential) {
    final shown = _shown(e);
    return _notice(
      member: member,
      brief: t('Termin abgesagt'),
      title: t('Abgesagt: {title}', {'title': e.title}),
      lines: [
        e.recurrence == null ? _when(shown) : t('alle Termine der Serie'),
      ],
      // The appointment is gone: its day in the calendar.
      target: NoticeTarget.day(shown.start),
      confidential: confidential,
    );
  }

  /// What [member] hears of the change, null for nothing.
  PushNotice Function()? _change(
    CalendarEvent before,
    CalendarEvent after,
    String member,
    String by,
    List<Occurrence> skipped,
    bool confidential,
  ) {
    final now = _lifts(after, member);
    final gained = now.difference(_lifts(before, member));
    final lost = _lifts(before, member).difference(now);
    final was = _named(before).contains(member);
    final isIn = _named(after).contains(member);
    if (!was) {
      // They took themselves out, or gave their lift away: no news (#694).
      return isIn ? () => _new(after, member, confidential, by: by) : null;
    }
    if (!isIn && after.memberIds.isNotEmpty) {
      // Only told if they still see it (see [PushService]).
      return () => _notice(
        member: member,
        by: by,
        brief: t('Termin geändert'),
        title:
            '${lost.isEmpty ? t('Nicht mehr dabei') : _drivesNoMore(lost)}'
            ': ${after.title}',
        lines: [_when(_shown(after)), ..._others(before, after, member)],
        target: NoticeTarget.event(after.id),
        confidential: confidential,
      );
    }
    final moved =
        _replaced(before, after) ||
        _times(before, after).isNotEmpty ||
        before.location.trim() != after.location.trim() ||
        _others(before, after, member).isNotEmpty;
    if (gained.isNotEmpty) {
      return () => _driver(
        after,
        member,
        gained,
        lost: lost,
        by: by,
        changes: moved ? _lines(before, after, member) : const [],
        confidential: confidential,
      );
    }
    if (!moved && lost.isEmpty) {
      if (skipped.isEmpty) return null;
      return () => _notice(
        member: member,
        by: by,
        brief: t('Termin abgesagt'),
        title: t('Abgesagt: {title}', {'title': after.title}),
        lines: [_dates(skipped)],
        target: NoticeTarget.day(skipped.first.start),
        confidential: confidential,
      );
    }
    return () => _notice(
      member: member,
      by: by,
      brief: t('Termin geändert'),
      title: moved
          ? t('Termin geändert: {title}', {'title': after.title})
          : '${_drivesNoMore(lost)}: ${after.title}',
      lines: [
        if (moved) ..._lines(before, after, member) else _when(_shown(after)),
        if (moved && lost.isNotEmpty) _drivesNoMore(lost),
        if (skipped.isNotEmpty)
          t('Entfällt: {dates}', {'dates': _dates(skipped)}),
        // What they agreed to has changed: the reply is asked for again.
        if (moved && now.isNotEmpty) _askReply(after),
      ],
      target: NoticeTarget.event(after.id),
      confidential: confidential,
    );
  }

  // --- texts -----------------------------------------------------------------

  /// Everything that changed but what [member] drives.
  List<String> _lines(CalendarEvent b, CalendarEvent a, String member) => [
    if (_replaced(b, a)) t('statt {title}', {'title': b.title}),
    ..._times(b, a),
    if (b.location.trim() != a.location.trim())
      t('Ort: {place}', {'place': _arrow(b.location, a.location)}),
    ..._others(b, a, member),
    if (a.recurrence != null) t('alle Termine der Serie'),
  ];

  /// Whether [a] is an appointment of its own in place of a date of the
  /// series [b] was taken from, and something else. A new title alone is no
  /// news, but this is another appointment.
  static bool _replaced(CalendarEvent b, CalendarEvent a) =>
      b.id != a.id && b.title.trim() != a.title.trim();

  /// Lifts others take now.
  List<String> _others(CalendarEvent b, CalendarEvent a, String member) => [
    if (b.bringerId != a.bringerId && a.bringerId != member)
      if (_who(b.bringerId, a.bringerId, member) case final who?)
        t('Bringen: {name}', {'name': who}),
    if (b.pickerId != a.pickerId && a.pickerId != member)
      if (_who(b.pickerId, a.pickerId, member) case final who?)
        t('Abholen: {name}', {'name': who}),
  ];

  /// "Mama → Papa"; who drove until now knows that it was them.
  String? _who(String? before, String? after, String member) => before == member
      ? (after == null ? null : name(after))
      : _arrow(
          before == null ? '' : name(before),
          after == null ? '' : name(after),
        );

  static String _arrow(String from, String to) {
    final now = to.trim().isEmpty ? '–' : to.trim();
    return from.trim().isEmpty ? now : '${from.trim()} → $now';
  }

  String _drives(Set<_Lift> lifts) => lifts.length > 1
      ? t('Du bringst und holst ab')
      : lifts.contains(_Lift.bring)
      ? t('Du bringst')
      : t('Du holst ab');

  String _drivesNoMore(Set<_Lift> lifts) => lifts.length > 1
      ? t('Du bringst und holst nicht mehr ab')
      : lifts.contains(_Lift.bring)
      ? t('Du bringst nicht mehr')
      : t('Du holst nicht mehr ab');

  String? _askReply(CalendarEvent e) => e.assignmentConfirmation.required
      ? t('Bitte zusagen oder absagen')
      : null;

  /// What changed about when it is; empty if nothing did.
  Set<String> _times(CalendarEvent b, CalendarEvent a) => {
    if (a.allDay != b.allDay ||
        !a.start.isAtSameMomentAs(b.start) ||
        !a.end.isAtSameMomentAs(b.end))
      _moved(b, a),
    if (_rule(a) != _rule(b)) t('Wiederholung geändert'),
  };

  /// "15:00 → 14:00", with the dates only if they differ.
  String _moved(CalendarEvent b, CalendarEvent a) {
    // A series that moved to another day: its next dates say more than the
    // day it once began.
    final began = _sameDay(a.start, b.start);
    final from = began ? b : _shown(b);
    final to = began ? a : _shown(a);
    final sameDay = _sameDay(from.start, to.start);
    if (a.allDay || b.allDay) return _changed(_when(from), _when(to));
    if (a.start.isAtSameMomentAs(b.start)) {
      final clock =
          _sameDay(from.end, from.start) && _sameDay(to.end, to.start);
      return t('Ende: {time}', {
        'time': clock
            ? _arrow(_clock(from.end), _clock(to.end))
            : _arrow(_at(from.end), _at(to.end)),
      });
    }
    // The end is worth telling only when it does not just move along.
    final ends =
        a.duration != b.duration &&
        _sameDay(from.end, from.start) &&
        _sameDay(to.end, to.start);
    String label(CalendarEvent e) => sameDay
        ? (ends ? '${_clock(e.start)}–${_clock(e.end)}' : _clock(e.start))
        : (ends
              ? '${_day(e.start)} ${_clock(e.start)}–${_clock(e.end)}'
              : _at(e.start));
    return _changed(label(from), label(to));
  }

  /// A series can move without its next date saying so.
  String _changed(String from, String to) =>
      from == to ? t('Wiederholung geändert') : _arrow(from, to);

  /// A repetition as it takes effect: the start's own weekday means none.
  static Object _rule(CalendarEvent e) {
    final r = e.recurrence;
    if (r == null) return '';
    final days = r.weekdays.length == 1 && r.weekdays.single == e.start.weekday
        ? ''
        : r.weekdays.join(',');
    final until = r.until;
    return (
      r.frequency,
      r.interval,
      days,
      until == null ? '' : '${until.year}-${until.month}-${until.day}',
    );
  }

  String _when(CalendarEvent e) {
    if (!e.allDay) return _at(e.start);
    final last = tz.TZDateTime(zone, e.end.year, e.end.month, e.end.day - 1);
    return last.isAfter(e.start) && !_sameDay(last, e.start)
        ? '${_day(e.start)} – ${_day(last)}'
        : t('{day} ganztägig', {'day': _day(e.start)});
  }

  /// When a driver is needed: who only picks up, at the end.
  String _liftWhen(CalendarEvent e, Set<_Lift> lifts) => e.allDay
      ? _when(e)
      : !lifts.contains(_Lift.bring)
      ? _at(e.end)
      : lifts.length > 1 && _sameDay(e.start, e.end)
      ? '${_day(e.start)} ${_clock(e.start)}–${_clock(e.end)}'
      : _at(e.start);

  String _dates(List<Occurrence> dates) => [
    for (final o in dates.take(3)) _when(_single(o)),
    if (dates.length > 3) '…',
  ].join(', ');

  String _at(DateTime at) => t('{day} {hour}:{minute} Uhr', {
    'day': _day(at),
    'hour': _two(at.hour),
    'minute': _two(at.minute),
  });

  String _day(DateTime day) => t('{weekday}, {day}.{month}.', {
    'weekday': switch (day.weekday) {
      1 => t('Mo'),
      2 => t('Di'),
      3 => t('Mi'),
      4 => t('Do'),
      5 => t('Fr'),
      6 => t('Sa'),
      _ => t('So'),
    },
    'day': _two(day.day),
    'month': _two(day.month),
  });

  static String _clock(DateTime at) => '${_two(at.hour)}:${_two(at.minute)}';
  static String _two(int n) => n.toString().padLeft(2, '0');

  static bool _sameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  // --- dates -----------------------------------------------------------------

  static Set<String> _named(CalendarEvent e) => {
    ...e.memberIds,
    ?e.bringerId,
    ?e.pickerId,
  };

  static Set<_Lift> _lifts(CalendarEvent e, String member) => {
    if (e.bringerId == member) _Lift.bring,
    if (e.pickerId == member) _Lift.pick,
  };

  /// Whether nothing of [e] is still to come. One without an end ("15 Uhr
  /// Abholen") counts as an hour.
  bool _over(CalendarEvent e) {
    if (e.recurrence != null) return _next(e) == null;
    final end = e.duration.inMinutes > 0
        ? e.end
        : e.start.add(const Duration(hours: 1));
    return !end.isAfter(now);
  }

  /// The date of a series that is on or comes next.
  Occurrence? _next(CalendarEvent e) {
    final from = tz.TZDateTime.from(now, zone);
    // Wider and wider: a daily series needs no list of the next century.
    for (final days in const [40, 400, 4000, 40000]) {
      final found = e.occurrencesBetween(from, from.add(Duration(days: days)));
      if (found.isNotEmpty) return found.first;
    }
    return null;
  }

  /// The date to name for [e]: of a series the next one.
  CalendarEvent _shown(CalendarEvent e) => switch (e.recurrence) {
    null => e,
    _ => switch (_next(e)) {
      null => e,
      final o => _single(o),
    },
  };

  /// One date of a series as an appointment of its own.
  static CalendarEvent _single(Occurrence o) => o.event.copyWith(
    start: o.start,
    end: o.end,
    recurrence: null,
    exceptions: const {},
  );

  /// Dates taken out of the series, that are not over yet and did not
  /// become appointments of their own.
  List<Occurrence> _skipped(
    EventEdit edit,
    CalendarEvent before,
    CalendarEvent after,
  ) => [
    for (final o in _addedDates(edit, before, after))
      if (o.end.isAfter(now)) o,
  ];

  List<Occurrence> _addedDates(
    EventEdit edit,
    CalendarEvent before,
    CalendarEvent after,
  ) {
    if (before.recurrence == null || !edit.skipsDates) return const [];
    int key(DateTime d) => (d.year * 100 + d.month) * 100 + d.day;
    final known = {
      for (final d in before.exceptions) key(d),
      for (final d in edit.detached) key(d),
    };
    final added = [
      for (final d in after.exceptions)
        if (!known.contains(key(d))) d,
    ]..sort();
    return [
      for (final d in added)
        ...before
            .occurrencesBetween(
              tz.TZDateTime(zone, d.year, d.month, d.day),
              tz.TZDateTime(zone, d.year, d.month, d.day + 1),
            )
            .where((o) => _sameDay(o.start, d)),
    ];
  }
}
