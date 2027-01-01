import 'dart:async';

import 'package:clock/clock.dart';
import 'package:famio_client/famio_client.dart';
import 'package:flutter/material.dart';

import '../app_state.dart';
import 'section_shown.dart';

/// What [DayScope] watches.
@immutable
class Days {
  const Days({required this.device, required this.family, this.returned});

  /// Today by this device's clock.
  final DateTime device;

  /// Today in the family's calendar: the device may be in another zone.
  final DateTime family;

  /// When somebody last came back to Famio after a long break (see
  /// [DayScope.longBreak]); null until then.
  final DateTime? returned;

  @override
  bool operator ==(Object other) =>
      other is Days &&
      other.device == device &&
      other.family == family &&
      other.returned == returned;

  @override
  int get hashCode => Object.hash(device, family, returned);
}

/// Tells everything below when another day begins (#724): Famio stays open
/// for days, and its pages showed yesterday in the morning. Looks at
/// midnight, when the app comes back to the front, and every few minutes,
/// since timers stand still while a computer sleeps.
class DayScope extends StatefulWidget {
  const DayScope({super.key, required this.child});

  final Widget child;

  /// A break after which somebody starts anew on another day, instead of
  /// going on with what was looked at the evening before.
  static const longBreak = Duration(hours: 4);

  /// Rebuilds [context] when a day begins or somebody returns after a long
  /// break; null outside the app (tests of a single widget).
  static Days? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_DayMarker>()?.days;

  @override
  State<DayScope> createState() => _DayScopeState();
}

class _DayScopeState extends State<DayScope> with WidgetsBindingObserver {
  /// At the latest then the clock is looked at again.
  static const _atLatest = Duration(minutes: 10);

  SyncEngine? _engine;
  StreamSubscription<Set<String>>? _changes;
  String? _zone;
  Timer? _timer;
  Days? _days;

  /// When Famio was last known to be in front.
  var _seen = clock.now();

  /// A window behind another one is still looked at.
  bool get _inFront => switch (WidgetsBinding.instance.lifecycleState) {
    AppLifecycleState.hidden ||
    AppLifecycleState.paused ||
    AppLifecycleState.detached => false,
    _ => true,
  };

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final engine = AppScope.of(context).engine;
    if (_days != null && engine == _engine) return;
    _changes?.cancel();
    _engine = engine;
    _zone = engine?.familyTimeZone;
    // The family's zone arrives with the first sync, or an admin changes it.
    _changes = engine?.changes.listen((_) {
      if (_zone == engine.familyTimeZone) return;
      _zone = engine.familyTimeZone;
      _look();
    });
    _days = _read(clock.now(), returned: _days?.returned);
    _arm();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _changes?.cancel();
    _timer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final watching = _timer?.isActive ?? false;
    if (!_inFront) {
      if (watching) _seen = clock.now();
      _timer?.cancel();
    } else if (!watching || state == AppLifecycleState.resumed) {
      _look();
    }
  }

  Days _read(DateTime now, {DateTime? returned}) => Days(
    device: DateUtils.dateOnly(now),
    family: familyToday(_engine, now),
    returned: returned,
  );

  void _look() {
    if (!mounted) return;
    final now = clock.now();
    final back = _inFront && now.difference(_seen) >= DayScope.longBreak;
    final days = _read(now, returned: back ? now : _days?.returned);
    _arm();
    if (days != _days) setState(() => _days = days);
  }

  void _arm() {
    _timer?.cancel();
    if (!_inFront) return;
    final now = _seen = clock.now();
    var wait = _atLatest;
    final calendar = _engine?.calendar ?? const FamilyCalendar(null);
    for (final midnight in [
      DateTime(now.year, now.month, now.day + 1),
      calendar.addDays(calendar.today(now), 1),
    ]) {
      // A second later, in case the timer is a little early.
      final until = midnight.difference(now) + const Duration(seconds: 1);
      if (until < wait) wait = until;
    }
    // Never at once, whatever a clock says: that would go round and round.
    _timer = Timer(wait > Duration.zero ? wait : _atLatest, _look);
  }

  @override
  Widget build(BuildContext context) =>
      _DayMarker(days: _days!, child: widget.child);
}

class _DayMarker extends InheritedWidget {
  const _DayMarker({required this.days, required super.child});

  final Days days;

  @override
  bool updateShouldNotify(_DayMarker old) => old.days != days;
}

/// Today in the family's calendar, as a plain date.
DateTime familyToday(SyncEngine? engine, [DateTime? now]) => DateUtils.dateOnly(
  (engine?.calendar ?? const FamilyCalendar(null)).today(now ?? clock.now()),
);

/// A page that stays in memory and shows today (or this week, this month)
/// unless somebody picked another day (#724).
///
/// As long as nobody did, it moves on with the day, also at midnight while
/// it is looked at. What somebody picked stays, past midnight too; only who
/// comes back to the page on another day, after [DayScope.longBreak] or
/// more, starts at today again.
mixin FollowsToday<T extends StatefulWidget> on State<T> {
  DateTime? _picked;
  DateTime? _pickedOn;
  DateTime? _hiddenSince;
  DateTime? _returned;
  DateTime? _today;

  /// Today, as this page counts days: in the family's calendar.
  DateTime get today => familyToday(AppScope.read(context).engine);

  /// The day somebody picked; null while the page follows today.
  DateTime? get picked => _picked;

  /// Shows [day] from now on; null follows today again.
  void pick(DateTime? day) => setState(() {
    _picked = day;
    _pickedOn = day == null ? null : today;
  });

  /// The page shows another today than before. For what is loaded for a day.
  void todayChanged() {}

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final returned = DayScope.of(context)?.returned;
    final shown = SectionShown.of(context);
    final now = clock.now();
    final away = _hiddenSince == null
        ? Duration.zero
        : now.difference(_hiddenSince!);
    final back = returned != _returned || (shown && away >= DayScope.longBreak);
    _returned = returned;
    _hiddenSince = shown ? null : _hiddenSince ?? now;
    final today = this.today;
    final lapsed = _picked != null && back && _pickedOn != today;
    if (lapsed) _picked = _pickedOn = null;
    final moved = _today != null && _today != today;
    _today = today;
    if (_picked == null && (moved || lapsed)) todayChanged();
  }
}
