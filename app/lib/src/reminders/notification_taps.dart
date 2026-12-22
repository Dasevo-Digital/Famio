import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// How Famio was when a notification was tapped.
enum TapState {
  /// On screen.
  open,

  /// Running, but behind other apps or the lock screen.
  background,

  /// Not running: the tap started it.
  closed,
}

/// One tapped notification: when, how Famio was, and whether it said what
/// to open. Nothing of what it was about.
typedef NotificationTap = ({DateTime at, TapState state, bool target});

/// The last notifications tapped on this device that reached Famio (#666),
/// for the notification settings. A tap missing there never got to Famio:
/// the lock screen of an iPhone kept it (#646), or Android had bundled
/// several notifications, whose own tap only starts the app. They are plain
/// preferences, so they name nothing, and signing out removes them.
class NotificationTaps extends ChangeNotifier {
  NotificationTaps(this._prefs) {
    _lifecycle = AppLifecycleListener(onShow: () => _shownAt = clock.now());
  }

  final SharedPreferences _prefs;
  late final AppLifecycleListener _lifecycle;

  static const key = 'notifications.taps';
  static const kept = 5;

  /// Famio came back to the screen: the tap that brought it there arrives
  /// just before or after that, depending on the platform.
  DateTime? _shownAt;
  static const _justShown = Duration(seconds: 3);

  /// Newest first.
  List<NotificationTap> get all {
    try {
      return [
        for (final t in jsonDecode(_prefs.getString(key) ?? '[]') as List)
          (
            at: DateTime.fromMillisecondsSinceEpoch((t as Map)['at'] as int),
            state: TapState.values.byName(t['state'] as String),
            target: t['target'] as bool,
          ),
      ];
    } catch (_) {
      return const []; // Written by another version.
    }
  }

  /// A tapped notification reached Famio; [started]: it was not running.
  void add({required bool target, bool started = false}) {
    final now = clock.now();
    final taps = [
      (at: now, state: started ? TapState.closed : _state(now), target: target),
      ...all,
    ];
    _prefs.setString(
      key,
      jsonEncode([
        for (final t in taps.take(kept))
          {
            'at': t.at.millisecondsSinceEpoch,
            'state': t.state.name,
            'target': t.target,
          },
      ]),
    );
    notifyListeners();
  }

  TapState _state(DateTime now) {
    final visible = switch (WidgetsBinding.instance.lifecycleState) {
      AppLifecycleState.resumed || AppLifecycleState.inactive || null => true,
      _ => false,
    };
    final shown = _shownAt;
    return visible && (shown == null || now.difference(shown) > _justShown)
        ? TapState.open
        : TapState.background;
  }

  Future<void> clear() async {
    await _prefs.remove(key);
    notifyListeners();
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }
}
