import 'dart:async';
import 'dart:io';

import 'package:famio_client/famio_client.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/family_data.dart';
import '../data/health_logic.dart';
import '../design/palette.dart';
import '../environment.dart';
import '../l10n.dart';
import '../push/own_push.dart';
import '../security/app_lock.dart';

/// One thing that runs right now, as the lock screen shows it (#629): a
/// Live Activity on iOS (lock screen and Dynamic Island), a Live Update on
/// Android 16 (a promoted ongoing notification), an ordinary ongoing
/// notification on older Android.
///
/// Its clock counts by itself on the device ([start] up, or down to
/// [end]): nothing needs to change while Famio sleeps.
@immutable
class LiveItem {
  const LiveItem({
    required this.id,
    required this.look,
    required this.title,
    required this.subtitle,
    required this.start,
    required this.staleAt,
    this.end,
    this.target,
  });

  /// Stable per source: `log:<id>`, `cook:<slot>`, `sos`, `trip`.
  final String id;

  /// What the device draws: `sleep`, `breast`, `walk`, `cooking`, `trip`,
  /// `sos`, or the neutral `timer` (see [LiveActivities]).
  final String look;
  final String title;
  final String subtitle;

  /// Counts up from here; with [end], down from here to [end].
  final DateTime start;
  final DateTime? end;

  /// Too old by then, also when Famio no longer runs: a timer nobody
  /// stopped. Android ends it then (a timeout of the notification); iOS
  /// only dims it (its stale date) and ends it itself after eight hours.
  final DateTime staleAt;

  /// What a tap opens, or null: Famio opens where it was.
  final NoticeTarget? target;

  Map<String, Object?> toArgs() => {
    'id': id,
    'look': look,
    'title': title,
    'subtitle': subtitle,
    'start': start.millisecondsSinceEpoch,
    'end': end?.millisecondsSinceEpoch,
    'stale': staleAt.millisecondsSinceEpoch,
    // iOS opens Famio's link, Android its own intent.
    'link': target?.link,
    'target': target?.encode(),
    // Android's lock screen shows only this (VISIBILITY_PRIVATE).
    'publicTitle': AppEnv.appName,
    'publicText': switch (look) {
      'sos' => tr.liveSosRunning,
      _ when end != null => tr.liveTimerRunning,
      _ => tr.liveTimerSince(DateFormat.jm(appLanguage).format(start)),
    },
  };

  @override
  bool operator ==(Object other) =>
      other is LiveItem &&
      other.id == id &&
      other.look == look &&
      other.title == title &&
      other.subtitle == subtitle &&
      other.start == start &&
      other.end == end &&
      other.staleAt == staleAt &&
      other.target == target;

  @override
  int get hashCode =>
      Object.hash(id, look, title, subtitle, start, end, staleAt, target);

  @override
  String toString() => 'LiveItem($id, $look, $title, $subtitle)';
}

/// A kitchen timer of the cooking mode while it counts down. It lives only
/// on this device, not in the family's data.
@immutable
class KitchenTimerLive {
  const KitchenTimerLive({
    required this.slot,
    required this.recipe,
    required this.step,
    required this.start,
    required this.end,
  });

  final int slot;
  final String recipe;

  /// "Schritt 2 von 5"
  final String step;
  final DateTime start;
  final DateTime end;
}

/// This device's press of the emergency button while it runs (see
/// `SosController`): only the phone that raised the alarm shows it.
@immutable
class SosLive {
  const SosLive({
    required this.since,
    this.alertId,
    this.byService = false,
    this.owner,
  });

  /// Null while the alarm is on its way, or without internet.
  final String? alertId;
  final DateTime since;

  /// Android: the alarm's own service shows "Notruf läuft" already, as a
  /// Live Update of its own (see `SosLocationService.kt`).
  final bool byService;

  /// The controller that set it; only it takes it away again.
  final Object? owner;
}

/// What runs right now in [engine]'s family, as this device may show it on
/// the lock screen. Names and kinds only with [details] (see
/// [LiveActivities.details]); otherwise "Famio: Timer läuft seit 14:05".
///
/// * Running timers of the children's log (sleep, nursing, walk) that this
///   device sees: the server gives it only the records it may see.
/// * The cooking mode's kitchen timers ([kitchen]).
/// * This phone's running emergency alarm ([sos]).
/// * The own "Bin unterwegs" with its estimated arrival.
List<LiveItem> liveItems(
  SyncEngine engine, {
  required DateTime now,
  required bool details,
  Set<String> hidden = const {},
  List<KitchenTimerLive> kitchen = const [],
  SosLive? sos,
}) {
  final time = DateFormat.jm(appLanguage);
  final neutral = AppEnv.appName;
  final items = <LiveItem>[];

  if (sos != null && !sos.byService) {
    final id = sos.alertId;
    final record = id == null ? null : engine.record(Collections.sosAlerts, id);
    final alert = record == null || record.deleted
        ? null
        : SosAlert.fromRecord(record);
    // Ended here or on another device: over. Not yet synced: running.
    final over = (record?.deleted ?? false) || alert?.open == false;
    if (!over) {
      final since = alert?.startedAt ?? sos.since;
      final coming = alert?.state == SosState.coming
          ? engine.member(alert!.comingBy)?.name
          : null;
      items.add(
        LiveItem(
          id: 'sos',
          look: 'sos',
          title: details ? tr.liveSosRunning : neutral,
          subtitle: !details
              ? tr.liveSosRunning
              : coming != null
              ? tr.liveSosComing(coming)
              : tr.liveSince(time.format(since)),
          start: since,
          staleAt: since.add(LiveActivities.sosAge),
          target: id == null ? null : NoticeTarget.sos(id),
        ),
      );
    }
  }

  if (!hidden.contains(FamioSection.kids.name)) {
    final running = <(Child, ChildLog)>[
      for (final child in engine.children)
        for (final log in engine.childLogs(child.id))
          // A timer nobody stopped (from days ago) is not running.
          if (log.running && !timerForgotten(log, now)) (child, log),
    ]..sort((a, b) => a.$2.start.compareTo(b.$2.start));
    for (final (child, log) in running) {
      final since = tr.liveSince(time.format(log.start));
      items.add(
        LiveItem(
          id: 'log:${log.id}',
          look: details ? log.kind.name : 'timer',
          title: !details
              ? neutral
              : switch (log.kind) {
                  LogKind.sleep => tr.liveSleeping(child.name),
                  LogKind.breast => tr.liveBreastfeeding(child.name),
                  _ => tr.liveWalk(child.name),
                },
          subtitle: !details
              ? tr.liveTimerSince(time.format(log.start))
              : log.kind == LogKind.breast && log.side != null
              ? '${log.side!.label} · $since'
              : since,
          start: log.start,
          staleAt: log.start.add(LiveActivities.maxAge),
          target: NoticeTarget.child(child.id),
        ),
      );
    }
  }

  for (final k in kitchen) {
    if (!k.end.isAfter(now)) continue;
    items.add(
      LiveItem(
        id: 'cook:${k.slot}',
        look: details ? 'cooking' : 'timer',
        title: details ? k.recipe : neutral,
        subtitle: details ? k.step : tr.liveTimerRunning,
        start: k.start,
        end: k.end,
        staleAt: k.end,
      ),
    );
  }

  if (!hidden.contains(FamioSection.location.name)) {
    final trip = engine.tripOf(engine.memberId);
    if (trip != null) {
      items.add(
        LiveItem(
          id: 'trip',
          look: details ? 'trip' : 'timer',
          title: details ? tr.liveTripTo(trip.placeName) : neutral,
          subtitle: details
              ? tr.liveArrivalAbout(time.format(trip.eta))
              : tr.liveOnTheWay,
          start: trip.startedAt,
          end: trip.eta.isAfter(trip.startedAt) ? trip.eta : null,
          staleAt: trip.eta.add(const Duration(hours: 1)),
          target: const NoticeTarget.section('location'),
        ),
      );
    }
  }
  // iPhones show a handful per app at most.
  return items.take(LiveActivities.maxItems).toList();
}

/// Shows what runs right now on the lock screen of this phone (#629): the
/// children's running timers, kitchen timers, this phone's emergency alarm
/// and the own way somewhere. iPhone (iOS 16.2 and later) and Android only.
///
/// Famio has no Apple push: the app itself starts, changes and ends them
/// while it runs, when the family's data changes (a sync), the server's
/// settings hide a section or Famio comes to the front. Their clocks count
/// on the device by themselves. A timer stopped on another phone while this
/// Famio sleeps stays until Famio runs again; on Android until it is too
/// old ([LiveItem.staleAt]), on iOS, which only dims it then, until iOS
/// ends it after eight hours.
///
/// The lock screen can be read without unlocking: names and kinds only if
/// this device shows them there ([namesKey], off unless switched on),
/// "Inhalte anzeigen" is on ([OwnPush.detailsKey]) and the app lock is off;
/// otherwise "Famio – Timer läuft seit 14:05". Switched off per device, and
/// signing out ends them all.
class LiveActivities {
  LiveActivities(
    this._prefs, {
    required this._lock,
    ValueListenable<Set<String>>? hidden,
    this.debounce = const Duration(milliseconds: 500),
    DateTime Function()? now,
  }) : _hidden = hidden ?? ValueNotifier(const {}),
       _now = now ?? DateTime.now;

  static const channel = MethodChannel('famio/live');

  /// Per device; on unless switched off.
  static const enabledKey = 'live.enabled';

  /// Per device: names and kinds on the lock screen ("Lena schläft"). Off
  /// unless switched on: the lock screen shows them to anyone who holds
  /// the phone, also children's names and when they sleep.
  static const namesKey = 'live.names';

  /// A running timer of the log older than this is one nobody stopped
  /// (see [timerForgotten]).
  static const maxAge = forgottenTimerAfter;

  /// An emergency alarm shows for at most this long.
  static const sosAge = Duration(hours: 1);
  static const maxItems = 5;

  /// The collections whose changes may change what runs.
  static const _watched = {
    Collections.childLogs,
    Collections.children,
    Collections.sosAlerts,
    Collections.trips,
    'members',
  };

  /// Kitchen timers of the cooking mode (see `CookingModeScreen`).
  static final kitchenTimers = ValueNotifier<List<KitchenTimerLive>>(const []);

  /// This phone's running emergency alarm (see `SosController`).
  static final sos = ValueNotifier<SosLive?>(null);

  static bool get supported =>
      debugSupported ?? (!kIsWeb && (Platform.isIOS || Platform.isAndroid));

  /// Tests on another platform: as if it were a phone.
  @visibleForTesting
  static bool? debugSupported;

  final SharedPreferences _prefs;
  final AppLock _lock;

  /// The sections the server's settings hide: their timers go.
  final ValueListenable<Set<String>> _hidden;
  final DateTime Function() _now;

  /// Changes of the family's data are gathered this long.
  final Duration debounce;

  SyncEngine? _engine;
  StreamSubscription<Set<String>>? _sub;
  AppLifecycleListener? _lifecycle;
  Timer? _timer;
  Future<void> _queue = Future.value();

  /// What this device shows, as last sent.
  final _shown = <String, LiveItem>{};

  /// Ended by somebody else (swiped away, or the system after hours): not
  /// again while it runs on. Android asks not to post those again.
  final _dismissed = <String>{};

  /// All ended (signed out, switched off): nothing to end until one starts.
  var _cleared = false;

  /// The app lock as last seen: it notifies at every trip to the
  /// background, which changes nothing here.
  bool? _locking;

  bool get enabled => _prefs.getBool(enabledKey) ?? true;

  /// Whether names are switched on for the lock screen ([namesKey]).
  bool get names => _prefs.getBool(namesKey) ?? false;

  /// Names and kinds on the lock screen: only if switched on ([names]),
  /// with "Inhalte anzeigen" and without the app lock.
  bool get details =>
      names && (_prefs.getBool(OwnPush.detailsKey) ?? true) && !_lock.enabled;

  /// Whether this device shows them now: [LiveAvailability.on], off in the
  /// system's settings for Famio, or none at all (before iOS 16.2).
  Future<LiveAvailability> availability() async {
    if (!supported) return LiveAvailability.unsupported;
    try {
      return switch (await channel.invokeMethod<String>('status')) {
        'on' => LiveAvailability.on,
        'unsupported' => LiveAvailability.unsupported,
        _ => LiveAvailability.off,
      };
    } on MissingPluginException {
      // A device side without the question: it has them, maybe off.
      try {
        return await channel.invokeMethod<bool>('supported') ?? false
            ? LiveAvailability.on
            : LiveAvailability.off;
      } on PlatformException {
        return LiveAvailability.off;
      } on MissingPluginException {
        return LiveAvailability.off;
      }
    } on PlatformException {
      return LiveAvailability.off;
    }
  }

  Future<void> setEnabled(bool value) async {
    await _prefs.setBool(enabledKey, value);
    refresh();
  }

  Future<void> setNames(bool value) async {
    await _prefs.setBool(namesKey, value);
    refresh();
  }

  /// A session started.
  void attach(SyncEngine engine) {
    if (!supported) return;
    _listen(false);
    _engine = engine;
    _listen(true);
    refresh();
  }

  /// Signed out: all of them end.
  Future<void> detach() async {
    if (!supported) return;
    _listen(false);
    _engine = null;
    _timer?.cancel();
    await _run(_reconcile);
  }

  /// Again now, e.g. after "Inhalte anzeigen" or the language changed.
  void refresh() => _schedule(Duration.zero);

  /// Done with what was asked so far.
  @visibleForTesting
  Future<void> get settled async {
    // Changes of the data come as stream events, a moment later.
    await Future<void>.delayed(Duration.zero);
    while (_timer?.isActive ?? false) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    await _queue;
  }

  void _listen(bool on) {
    if (on) {
      _sub = _engine!.changes.listen((changed) {
        if (changed.any(_watched.contains)) _schedule(debounce);
      });
      // iPhones start them only while Famio is in front.
      _lifecycle = AppLifecycleListener(onResume: refresh);
      _locking = _lock.enabled;
      _lock.addListener(_lockChanged);
      kitchenTimers.addListener(refresh);
      sos.addListener(refresh);
      // A section the admins hide goes from the lock screen too.
      _hidden.addListener(refresh);
    } else {
      _sub?.cancel();
      _sub = null;
      _lifecycle?.dispose();
      _lifecycle = null;
      _lock.removeListener(_lockChanged);
      kitchenTimers.removeListener(refresh);
      sos.removeListener(refresh);
      _hidden.removeListener(refresh);
    }
  }

  void _lockChanged() {
    if (_lock.enabled == _locking) return;
    _locking = _lock.enabled;
    refresh();
  }

  void _schedule(Duration after) {
    if (!supported) return;
    _timer?.cancel();
    _timer = Timer(after, () => _run(_reconcile));
  }

  Future<void> _run(Future<void> Function() step) =>
      _queue = _queue.then((_) => step()).catchError((Object e) {
        debugPrint('Famio: live activities: $e');
      });

  Future<void> _reconcile() async {
    final engine = _engine;
    if (engine == null || !enabled) {
      // Signed out or switched off: all end, also what an earlier run of
      // the app left on the lock screen.
      if (!_cleared) await channel.invokeMethod<bool>('endAll');
      _cleared = true;
      _shown.clear();
      _dismissed.clear();
      return;
    }
    final wanted = <String, LiveItem>{
      for (final item in liveItems(
        engine,
        now: _now(),
        details: details,
        hidden: _hidden.value,
        kitchen: kitchenTimers.value,
        sos: sos.value,
      ))
        item.id: item,
    };
    final active = {...?await channel.invokeListMethod<String>('active')};
    // Gone without Famio ending it: the user swiped it away, or the system
    // ended it after hours. It stays away while it runs on.
    for (final id in _shown.keys) {
      if (!active.contains(id)) _dismissed.add(id);
    }
    _shown.removeWhere((id, _) => !active.contains(id));
    _dismissed.removeWhere((id) => !wanted.containsKey(id));
    for (final id in active) {
      if (wanted.containsKey(id) && !_dismissed.contains(id)) continue;
      await channel.invokeMethod<bool>('end', {'id': id});
      _shown.remove(id);
    }
    for (final item in wanted.values) {
      if (_dismissed.contains(item.id) || _shown[item.id] == item) continue;
      final method = active.contains(item.id) ? 'update' : 'start';
      if (await channel.invokeMethod<bool>(method, item.toArgs()) ?? false) {
        _shown[item.id] = item;
        _cleared = false;
      }
    }
  }
}

/// Whether a device can show [LiveActivities].
enum LiveAvailability {
  on,

  /// Switched off for Famio in the system's settings.
  off,

  /// Not on this device: iPhones before iOS 16.2, computers, browsers.
  unsupported,
}
