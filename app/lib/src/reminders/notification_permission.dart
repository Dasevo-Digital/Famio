import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Whether this device lets Famio show notifications, and the system's
/// question for it.
abstract class NotificationPermissionPlatform {
  /// True or false; null where there is nothing to ask (web, Windows,
  /// Linux). Android before 13 has no question, but notifications may be
  /// switched off in its settings.
  Future<bool?> allowed();

  /// Shows the system's question (once per installation on Apple's
  /// platforms); true when notifications are allowed afterwards.
  Future<bool> request();
}

/// Through the notifications plugin: Android 13 and later, iOS, macOS.
class PluginNotificationPermission implements NotificationPermissionPlatform {
  FlutterLocalNotificationsPlugin get _plugin =>
      FlutterLocalNotificationsPlugin();

  @override
  Future<bool?> allowed() async {
    if (kIsWeb) return null;
    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
        return _plugin
            .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin
            >()
            ?.areNotificationsEnabled();
      case TargetPlatform.iOS:
        final options = await _plugin
            .resolvePlatformSpecificImplementation<
              IOSFlutterLocalNotificationsPlugin
            >()
            ?.checkPermissions();
        return options == null
            ? null
            : options.isEnabled || options.isProvisionalEnabled;
      case TargetPlatform.macOS:
        final options = await _plugin
            .resolvePlatformSpecificImplementation<
              MacOSFlutterLocalNotificationsPlugin
            >()
            ?.checkPermissions();
        return options == null
            ? null
            : options.isEnabled || options.isProvisionalEnabled;
      default:
        return null;
    }
  }

  @override
  Future<bool> request() async {
    if (kIsWeb) return false;
    final answer = switch (defaultTargetPlatform) {
      TargetPlatform.android =>
        await _plugin
            .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin
            >()
            ?.requestNotificationsPermission(),
      TargetPlatform.iOS =>
        await _plugin
            .resolvePlatformSpecificImplementation<
              IOSFlutterLocalNotificationsPlugin
            >()
            ?.requestPermissions(alert: true, badge: true, sound: true),
      TargetPlatform.macOS =>
        await _plugin
            .resolvePlatformSpecificImplementation<
              MacOSFlutterLocalNotificationsPlugin
            >()
            ?.requestPermissions(alert: true, badge: true, sound: true),
      _ => null,
    };
    return answer ?? false;
  }
}

/// Notifications on this device (#503): Famio asks for them where they are
/// needed – a reminder chosen, the emergency setup opened – not when it
/// starts or someone signs in, and only once with its own explanation (see
/// askForNotifications). Settings and the start page offer them again while
/// they are off. Reminders are planned all the same; they just do not show
/// until notifications are allowed.
class NotificationAccess extends ChangeNotifier {
  NotificationAccess(this._prefs, {this.onGranted});

  final SharedPreferences _prefs;

  /// Notifications became allowed (plan the reminders again).
  final VoidCallback? onGranted;

  /// For tests: the platform's answers.
  @visibleForTesting
  static NotificationPermissionPlatform platform =
      PluginNotificationPermission();

  static const askedKey = 'notifications.asked';
  static const _hintKey = 'notifications.hintHidden';

  bool? _allowed;

  /// The last known answer; null while unknown or where nothing is asked.
  bool? get allowed => _allowed;

  /// Known to be off on this device.
  bool get missing => _allowed == false;

  /// Famio asked on this device already (with "Weiter" or "Später").
  bool get asked => _prefs.getBool(askedKey) ?? false;

  /// The start page's hint was closed.
  bool get hintHidden => _prefs.getBool(_hintKey) ?? false;

  /// How many notifications this device has planned (see ReminderService):
  /// with none, an off switch costs nothing worth a hint.
  final plannedReminders = ValueNotifier(0);

  /// Asks the platform (without a question to the person).
  Future<bool?> refresh() async {
    bool? now;
    try {
      now = await platform.allowed();
    } catch (_) {
      now = null; // Tests, or a platform without the plugin.
    }
    if (now != _allowed) {
      final before = _allowed;
      _allowed = now;
      // Back from the system's settings with notifications on.
      if (before == false && now == true) onGranted?.call();
      notifyListeners();
    }
    return now;
  }

  /// The system's question; true when allowed afterwards.
  Future<bool> request() async {
    await _prefs.setBool(askedKey, true);
    var granted = false;
    try {
      granted = await platform.request();
    } catch (_) {
      granted = false;
    }
    final before = _allowed;
    final now = await refresh() ?? granted;
    if (now && before != false) onGranted?.call();
    return now;
  }

  /// "Später": Famio does not ask again by itself.
  Future<void> later() => _prefs.setBool(askedKey, true);

  Future<void> hideHint() async {
    await _prefs.setBool(_hintKey, true);
    notifyListeners();
  }
}
