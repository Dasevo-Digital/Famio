import 'dart:async';
import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:famio_client/famio_client.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../platform/device_calendar.dart';
import '../secure_vault.dart';
import 'busy_times.dart';

/// What a calendar is called on this device.
typedef _Label = ({String name, String account});

/// "Kalender von diesem Handy" (#691): reads the calendars their owner chose
/// on this device and tells the family when they are busy – only the times
/// ([BusyTimes]), and only what changed. Without a server it keeps the
/// appointments in memory for this device's own calendar and stores nothing.
///
/// What was chosen stays on this device and belongs to the account that
/// chose it: another account on the same device starts with nothing.
class PhoneCalendars extends ChangeNotifier {
  PhoneCalendars({
    required this._vault,
    this.leaveLimit = const Duration(seconds: 5),
  });

  // Asked for when needed: it exists once the app has started.
  final SecureVault Function() _vault;

  /// Prefix of the choice kept per account in the device's preferences:
  /// only the calendars' ids.
  static const prefsPrefix = 'phoneCalendars:';

  /// In the vault, per account: what the chosen calendars are called and
  /// whose they are, often a mail address. They stood in the preferences
  /// before, in the clear and in an iPhone's backup (#734).
  static const _namesEntry = 'phoneCalendarsNames:';

  /// In the vault, per account: this device's code in its record's id. Not
  /// in the preferences, which an iPhone's backup takes to a new phone: two
  /// phones with one code would take each other's times back.
  static const _deviceEntry = 'phoneCalendarsDevice:';

  /// Opening Famio reads the calendars at most this often.
  static const every = Duration(minutes: 15);

  /// How long signing out waits for the server to take the times back.
  final Duration leaveLimit;

  SharedPreferences? _prefs;
  SyncEngine? _engine;

  /// The random code of this device in its record's id.
  String? _device;
  var _chosen = const <String>{};

  /// What the chosen ones were called when they were last there.
  var _labels = const <String, _Label>{};
  var _missing = const <String>[];
  var _unknown = false;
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

  /// The names of the chosen calendars this device no longer has.
  List<String> get missing => on ? _missing : const [];

  /// Chosen calendars are not on this device, and it cannot say which: on a
  /// new iPhone set up from a backup, where the names do not come along.
  bool get unknown => on && _unknown;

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
        await forget(key.substring(prefsPrefix.length));
      }
    }
    if (!identical(_engine, engine)) return;
    final kept = prefs.getString('$prefsPrefix${engine.memberId}');
    final inClear = _load(kept);
    if (on) {
      try {
        final names = await _vault().read('$_namesEntry${engine.memberId}');
        if (!identical(_engine, engine)) return;
        _load(names, namesOnly: true);
      } catch (e) {
        debugPrint('Famio: names of the chosen calendars not read: $e');
      }
    }
    // Names of a version before #734: into the vault, out of the
    // preferences.
    if (inClear) await _save(engine);
    if (!identical(_engine, engine) || !on) return;
    await _useDevice(engine);
    if (!identical(_engine, engine)) return;
    _watch();
    notifyListeners();
    await refresh(force: true);
  }

  /// Takes over the choice or, [namesOnly], what the vault knows about it.
  /// Returns whether there were names.
  bool _load(String? kept, {bool namesOnly = false}) {
    if (kept == null) return false;
    try {
      final chosen = <String>{};
      final labels = <String, _Label>{};
      for (final c in jsonDecode(kept) as List) {
        final id = (c as Map)['id'] as String;
        chosen.add(id);
        if (c case {'name': final String name, 'account': final String of}) {
          labels[id] = (name: name, account: of);
        }
      }
      if (!namesOnly) _chosen = chosen;
      _labels = {...labels, ..._labels};
      return labels.isNotEmpty;
    } on FormatException {
      // Nothing chosen then.
    } on TypeError {
      // Likewise.
    }
    return false;
  }

  Future<void> _save(SyncEngine engine) async {
    final chosen = jsonEncode([
      for (final id in _chosen) {'id': id},
    ]);
    final names = jsonEncode([
      for (final id in _chosen)
        if (_labels[id] case final label?)
          {'id': id, 'name': label.name, 'account': label.account},
    ]);
    final prefs = _prefs ??= await SharedPreferences.getInstance();
    // Both begin at once: whoever signs out meanwhile ([forget]) comes after.
    final kept = prefs.setString('$prefsPrefix${engine.memberId}', chosen);
    try {
      await _vault().write('$_namesEntry${engine.memberId}', names);
    } catch (e) {
      // Kept after the next reading that finds the calendars; no reason to
      // leave them in the clear until then.
      debugPrint('Famio: names of the chosen calendars not kept: $e');
    }
    await kept;
  }

  /// This device's code, a new one the first time.
  Future<void> _useDevice(SyncEngine engine) async {
    final entry = '$_deviceEntry${engine.memberId}';
    final known = await _vault().read(entry);
    if (!identical(_engine, engine) || _device != null) return;
    if (known != null && BusyTimes.isOwnId('m-$known', 'm')) {
      _device = known;
      return;
    }
    final device = _device = BusyTimes.newDevice();
    try {
      await _vault().write(entry, device);
    } catch (e) {
      // Another one at the next start then; the times of this one end.
      debugPrint('Famio: code of this device not kept: $e');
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
    _labels = const {};
    _missing = const [];
    _unknown = false;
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
    for (final entry in [_deviceEntry, _namesEntry]) {
      try {
        await _vault().write('$entry$memberId', null);
      } catch (e) {
        debugPrint('Famio: $entry not forgotten: $e');
      }
    }
  }

  /// Chooses [ids]; none turns it off.
  Future<void> choose(Set<String> ids) async {
    final engine = _engine;
    if (engine == null) return;
    if (ids.isEmpty) return turnOff();
    _chosen = Set.unmodifiable(ids);
    _watch();
    notifyListeners();
    await _save(engine);
    await _useDevice(engine);
    if (identical(_engine, engine)) await refresh(force: true);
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
    engine.delete(Collections.busyTimes, id, quiet: true);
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
    var chosen = _chosen;
    // Chosen anew or signed out meanwhile: this reading is no longer true.
    bool over() => !identical(_engine, engine) || !identical(_chosen, chosen);
    try {
      if (!await DeviceCalendar.granted()) {
        if (!over()) _refuse(engine);
        return;
      }
      final there = await DeviceCalendar.calendars();
      if (over()) return;
      final ids = await _recognize(engine, there);
      if (!identical(_engine, engine) || !on) return;
      chosen = _chosen;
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
      } else if (ids.isEmpty) {
        // Not "nothing planned": nobody knows any more.
        _takeBack(engine);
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
    } on DeviceStorageException {
      // No room to note it: the next reading tries again (#733).
      if (!over()) _failed = true;
    }
  }

  /// The chosen calendars among those [there]. An account set up again
  /// gives them new ids; they are known by name and account then. The rest
  /// are [missing], or [unknown] without a name.
  Future<List<String>> _recognize(
    SyncEngine engine,
    List<PhoneCalendar> there,
  ) async {
    final open = {
      for (final c in there)
        if (!c.fromFamio) c.id: (name: c.name, account: c.account),
    };
    final found = <String, _Label>{
      for (final id in _chosen) id: ?open.remove(id),
    };
    final gone = <String, _Label?>{};
    for (final id in _chosen) {
      if (found.containsKey(id)) continue;
      final label = _labels[id];
      final same = [
        for (final MapEntry(:key, :value) in open.entries)
          if (value == label) key,
      ];
      if (same.length == 1) {
        found[same.single] = open.remove(same.single)!;
      } else {
        gone[id] = label;
      }
    }
    final labels = {
      ...found,
      for (final MapEntry(:key, :value) in gone.entries) key: ?value,
    };
    final chosen = {...found.keys, ...gone.keys};
    final changed = !setEquals(chosen, _chosen) || !mapEquals(labels, _labels);
    if (changed) {
      _chosen = Set.unmodifiable(chosen);
      _labels = labels;
    }
    _missing = [
      for (final label in gone.values)
        if (label != null) label.name.isEmpty ? label.account : label.name,
    ];
    _unknown = gone.isNotEmpty && _missing.isEmpty;
    if (changed) await _save(engine);
    return [...found.keys];
  }

  /// The permission was taken back: the family sees no times that nobody
  /// keeps up to date. The choice stays for when it is given again.
  void _refuse(SyncEngine engine) {
    _refused = true;
    _missing = const [];
    _unknown = false;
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
    engine.put(Collections.busyTimes, times.id, times.toData(), quiet: true);
  }

  @override
  void dispose() {
    detach();
    super.dispose();
  }
}
