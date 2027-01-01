import 'dart:async';

import 'package:clock/clock.dart';
import 'package:famio_client/famio_client.dart';
import 'package:flutter/foundation.dart';

import 'family_extras.dart';

/// Books the weekly pocket money of Famio without a server (#727), as the
/// server does for the families that have one ([PocketMoneyDue]): there this
/// does nothing.
///
/// Paydays come due when Famio opens or comes back, and at midnight while it
/// stays open. An amount set for today is booked within the hour, like on a
/// server: time to correct it. Nothing is paid back for the time before
/// Famio did this: families booked by hand.
class PocketMoney {
  SyncEngine? _engine;
  StreamSubscription<Set<String>>? _changes;
  Timer? _timer;

  /// From now on for [engine], if it has no server.
  void attach(SyncEngine engine) {
    stop();
    if (!engine.local) return;
    _engine = engine;
    _changes = engine.changes.listen((changed) {
      if (changed.contains(Collections.allowances)) _wait();
    });
    refresh();
  }

  void stop() {
    unawaited(_changes?.cancel());
    _changes = null;
    _timer?.cancel();
    _timer = null;
    _engine = null;
  }

  /// Books what is due now.
  void refresh() {
    final engine = _engine;
    if (engine == null) return;
    try {
      book(engine);
    } catch (e) {
      // No room on the device, say: Famio opens anyway, and the next time
      // books the rest.
      debugPrint('Famio: no pocket money booked: $e');
    }
    _wait();
  }

  /// Until the next look, if anybody gets pocket money.
  void _wait() {
    _timer?.cancel();
    _timer = null;
    final engine = _engine;
    if (engine == null || _allowances(engine).isEmpty) return;
    final now = clock.now();
    final midnight = DateTime(
      now.year,
      now.month,
      now.day + 1,
      0,
      0,
      1,
    ).difference(now);
    const hour = Duration(hours: 1);
    _timer = Timer(midnight < hour ? midnight : hour, refresh);
  }

  static List<Allowance> _allowances(SyncEngine engine) => [
    for (final r in engine.records(Collections.allowances))
      if (Allowance.fromRecord(r) case final a when a.weeklyCents > 0) a,
  ];

  /// Books the paydays up to today that are not booked yet, and returns how
  /// many. What was deleted keeps its deletion mark here, as nothing is ever
  /// sent, and does not come back.
  static int book(SyncEngine engine) {
    if (!engine.local) return 0;
    final now = clock.now();
    final today = DateTime(now.year, now.month, now.day);
    final due = PocketMoneyDue.on(
      today,
      notBefore: _from(engine.store, today),
      allowances: _allowances(engine),
      vacations: engine.vacations,
      members: {for (final m in engine.members) m.id},
      known: (id) => engine.store.get(Collections.moneyEntries, id) != null,
      at: (d) => DateTime(d.year, d.month, d.day, 8),
    );
    // Nobody asked for it just now: without room for it on the device, the
    // next time books it (#733).
    var booked = 0;
    try {
      for (final id in due.paused) {
        engine.delete(Collections.moneyEntries, id, quiet: true);
      }
      for (final e in due.bookings) {
        engine.put(Collections.moneyEntries, e.id, e.toData(), quiet: true);
        booked++;
      }
    } on DeviceStorageException catch (e) {
      debugPrint('Famio: pocket money not booked: $e');
    }
    return booked;
  }

  /// The day this began on this device, noted the first time, whether anybody
  /// gets pocket money yet or not. One in the future comes from a clock that
  /// was wrong then: it would hold back every booking.
  static DateTime _from(LocalStore store, DateTime today) {
    final noted = DateTime.tryParse(
      store.getMeta(PocketMoneyDue.fromKey) ?? '',
    );
    if (noted != null && !noted.isAfter(today)) return noted;
    store.setMeta(PocketMoneyDue.fromKey, dayKey(today));
    return today;
  }
}
