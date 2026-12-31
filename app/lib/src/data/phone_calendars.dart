import 'dart:async';
import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:famio_client/famio_client.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../platform/device_calendar.dart';
import 'busy_times.dart';

/// "Kalender von diesem Handy" (#691): reads the calendars their owner chose
/// on this device and tells the family when they are busy – only the times
/// ([BusyTimes]), and only what changed. Without a server it keeps the
/// appointments in memory for this device's own calendar and stores nothing.
///
/// What was chosen stays on this device and belongs to the account that
/// chose it: another account on the same device starts with nothing.
class PhoneCalendars extends ChangeNotifier {
  PhoneCalendars({this.leaveLimit = const Duration(seconds: 5)});

  /// Prefix of the choice kept per account in the device's preferences.
  static const prefsPrefix = 'phoneCalendars:';

  /// Opening Famio reads the calendars at most this often.
  static const every = Duration(minutes: 15);

  /// How long signing out waits for the server to take the times back.
  final Duration leaveLimit;

  SharedPreferences? _prefs;
  SyncEngine? _engine;

  /// The random code of this device in its record's id.
  String? _device;
  var _chosen = const <String>{};
  var _events = const <({CalendarEvent event, bool free})>[];
  DateTime? _readAt;
  var _refused = false;
  var _failed = false;
  Future<void>? _running;
  var _again = false;
  StreamSubscription<void>? _changes;
  Timer? _regularly;
  Timer? _soon;

  /// Whether calendars are chosen.
  bool get on => _engine != null && _chosen.isNotEmpty;

  /// Ids of the chosen calendars.
  Set<String> get chosen => _chosen;

  /// Famio may not read the calendars (any more).
  bool get refused => on && _refused;

  /// The last reading failed for another reason.
  bool get failed => on && !_refused && _failed;

  bool get reading => _running != null;

  /// Without a server: the appointments of the chosen calendars, in memory
  /// only. Empty with one.
  List<CalendarEvent> get events => [for (final e in _events) e.event];

  /// When [events] keep [memberId] busy, for "Wann haben alle Zeit?".
  List<BusySpan> busyEvents(String memberId) => [
    for (final (:event, :free) in _events)
      if (!free) (memberId: memberId, start: event.start, end: event.end),
  ];

  /// When this device last read its calendars; null before the first time.
  DateTime? get readAt {
    if (_readAt case final at?) return at;
    final told = _told;
    return told == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(told.updatedAt);
  }

  /// The server is too old for busy times: they wait on this device.
  bool get serverTooOld =>
      on && !(_engine?.serverTakes(Collections.busyTimes) ?? true);

  String? get _recordId {
    final engine = _engine;
    final device = _device;
    return engine == null || device == null
        ? null
        : BusyTimes.recordId(engine.memberId, device);
  }

  /// What the family was told last.
  BusyTimes? get _told {
    final id = _recordId;
    final record = id == null
        ? null
        : _engine!.record(Collections.busyTimes, id);
    return record == null ? null : BusyTimes.fromRecord(record);
  }

  /// A session is open: what its account chose here goes on.
  Future<void> attach(SyncEngine engine) async {
    detach();
    if (!DeviceCalendar.supported) return;
    _engine = engine;
    final prefs = _prefs ??= await SharedPreferences.getInstance();
    if (!identical(_engine, engine)) return;
    // Another account signed in: the former one's choice goes. That of
    // Famio without a server stays with its data, next to an account.
    for (final key in prefs.getKeys().toList()) {
      if (key.startsWith(prefsPrefix) &&
          key != '$prefsPrefix${engine.memberId}' &&
          key.startsWith('${prefsPrefix}local-') == engine.local) {
        await prefs.remove(key);
      }
    }
    if (!identical(_engine, engine)) return;
    _load(prefs.getString('$prefsPrefix${engine.memberId}'));
    if (!on) return;
    _watch();
    notifyListeners();
    await refresh(force: true);
  }

  void _load(String? kept) {
    if (kept == null) return;
    try {
      final json = (jsonDecode(kept) as Map).cast<String, Object?>();
      final device = json['device'];
      if (device is! String || !BusyTimes.isOwnId('m-$device', 'm')) return;
      _device = device;
      _chosen = {
        for (final id in json['calendars'] as List)
          if (id is String) id,
      };
    } on FormatException {
      // Nothing chosen then.
    } on TypeError {
      // Likewise.
    }
  }

  /// The session ends; the choice stays for the account's next one here.
  void detach() {
    _changes?.cancel();
    _regularly?.cancel();
    _soon?.cancel();
    _changes = null;
    _regularly = null;
    _soon = null;
    final before = _engine;
    _engine = null;
    _device = null;
    _chosen = const {};
    _events = const [];
    _readAt = null;
    _refused = false;
    _failed = false;
    _again = false;
    if (before != null) notifyListeners();
  }

  /// The account signs out: the family does not keep seeing times nobody
  /// updates. Never holds signing out up: without a connection they count
  /// no more after two weeks ([BusyTimes.staleAfter]).
  Future<void> leave(SyncEngine engine) async {
    final id = _recordId;
    if (engine.local || !identical(_engine, engine) || id == null) return;
    // No more news from here on, also not from a reading under way.
    _changes?.cancel();
    _regularly?.cancel();
    _soon?.cancel();
    _chosen = const {};
    final told = engine.store.get(Collections.busyTimes, id)?.record;
    if (told == null || told.deleted || engine.lastError != null) return;
    try {
      // Not through the engine: closing it would wait for the answer.
      await engine.api
          .sync(
            SyncRequest(
              since: engine.lastRev,
              changes: [
                SyncRecord(
                  collection: Collections.busyTimes,
                  id: id,
                  data: const {},
                  deleted: true,
                  updatedAt: engine.now > told.updatedAt
                      ? engine.now
                      : told.updatedAt + 1,
                  rev: told.rev,
                ),
              ],
              deferInvalidFiles: true,
            ),
          )
          .timeout(leaveLimit);
    } on ApiError {
      // See above.
    } on TimeoutException {
      // Likewise.
    }
  }

  /// Nothing of [memberId]'s choice stays on this device.
  Future<void> forget(String memberId) async {
    final prefs = _prefs ??= await SharedPreferences.getInstance();
    await prefs.remove('$prefsPrefix$memberId');
  }

  /// Chooses [ids]; none turns it off.
  Future<void> choose(Set<String> ids) async {
    final engine = _engine;
    if (engine == null) return;
    if (ids.isEmpty) return turnOff();
    _device ??= BusyTimes.newDevice();
    _chosen = Set.unmodifiable(ids);
    _watch();
    notifyListeners();
    final prefs = _prefs ??= await SharedPreferences.getInstance();
    await prefs.setString(
      '$prefsPrefix${engine.memberId}',
      jsonEncode({
        'device': _device,
        'calendars': [...ids],
      }),
    );
    await refresh(force: true);
  }

  /// Takes the times back from everyone and forgets the choice.
  Future<void> turnOff() async {
    final engine = _engine;
    if (engine == null) return;
    _takeBack(engine);
    detach();
    _engine = engine;
    await forget(engine.memberId);
    notifyListeners();
  }

  void _takeBack(SyncEngine engine) {
    final id = _recordId;
    if (engine.local || id == null) return;
    if (engine.record(Collections.busyTimes, id) == null) return;
    engine.delete(Collections.busyTimes, id);
  }

  void _watch() {
    _changes ??= DeviceCalendar.changes.listen((_) {
      // The system tells of one change several times.
      _soon ??= Timer(const Duration(seconds: 2), () {
        _soon = null;
        refresh(force: true);
      });
    });
    // A tablet stays open for days, and with each one the period moves on.
    _regularly ??= Timer.periodic(const Duration(hours: 1), (_) => refresh());
  }

  /// Reads the calendars again: at most every [every], unless something
  /// changed or someone asks for it ([force]).
  Future<void> refresh({bool force = false}) {
    if (!on) return Future.value();
    final last = _readAt;
    // Allowed again in the system's settings: at once.
    if (!force &&
        !_refused &&
        last != null &&
        clock.now().difference(last).abs() < every) {
      return Future.value();
    }
    if (_running case final running?) {
      _again = true;
      return running;
    }
    return _running = _readAll().whenComplete(() {
      _running = null;
      notifyListeners();
    });
  }

  Future<void> _readAll() async {
    do {
      _again = false;
      await _read();
    } while (_again && on);
  }

  Future<void> _read() async {
    final engine = _engine;
    if (engine == null || !on || !(engine.local || engine.sharesBusyTimes)) {
      return;
    }
    final chosen = _chosen;
    // Chosen anew or signed out meanwhile: this reading is no longer true.
    bool over() => !identical(_engine, engine) || !identical(_chosen, chosen);
    try {
      if (!await DeviceCalendar.granted()) {
        if (!over()) _refuse(engine);
        return;
      }
      final ids = [
        for (final c in await DeviceCalendar.calendars())
          if (chosen.contains(c.id) && !c.fromFamio) c.id,
      ];
      if (over()) return;
      final now = clock.now();
      if (engine.local) {
        // The calendar can be turned back and far ahead.
        final events = await DeviceCalendar.events(
          ids,
          DateTime(now.year, now.month - 1),
          DateTime(now.year + 1, now.month + 1),
        );
        if (over()) return;
        _events = List.unmodifiable(events);
      } else {
        final from = DateTime(now.year, now.month, now.day);
        final to = DateTime(
          now.year,
          now.month,
          now.day + BusyTimes.windowDays,
        );
        final read = await DeviceCalendar.busy(ids, from, to);
        if (over()) return;
        _tell(engine, read, from, to);
      }
      _readAt = clock.now();
      _refused = false;
      _failed = false;
    } on PlatformException catch (e) {
      if (over()) return;
      if (e.code == 'denied') {
        _refuse(engine);
      } else {
        // What was told stays; the next time tells more.
        _failed = true;
      }
    } on MissingPluginException {
      if (!over()) _failed = true;
    }
  }

  /// The permission was taken back: the family sees no times that nobody
  /// keeps up to date. The choice stays for when it is given again.
  void _refuse(SyncEngine engine) {
    _refused = true;
    _events = const [];
    _takeBack(engine);
  }

  void _tell(
    SyncEngine engine,
    ({List<BusyBlock> blocks, List<BusyDays> days}) read,
    DateTime from,
    DateTime to,
  ) {
    final first = DateTime.utc(from.year, from.month, from.day);
    final last = DateTime.utc(to.year, to.month, to.day - 1);
    final times = BusyTimes.of(
      id: _recordId!,
      memberId: engine.memberId,
      from: from.millisecondsSinceEpoch,
      to: to.millisecondsSinceEpoch,
      blocks: read.blocks,
      days: [
        // All-day ones come by UTC or local midnights, so a day before or
        // after the period may be among them.
        for (final d in read.days)
          if (!d.last.isBefore(first) && !d.first.isAfter(last))
            (
              first: d.first.isBefore(first) ? first : d.first,
              last: d.last.isAfter(last) ? last : d.last,
            ),
      ],
      updatedAt: engine.now,
    );
    final told = _told;
    if (told != null &&
        told.sameTimes(times) &&
        (times.updatedAt - told.updatedAt).abs() <
            BusyTimes.refreshAfter.inMilliseconds) {
      return;
    }
    engine.put(Collections.busyTimes, times.id, times.toData());
  }

  @override
  void dispose() {
    detach();
    super.dispose();
  }
}
