import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:famio_client/famio_client.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../l10n.dart';

/// What this device does with Famio's own push.
class OwnPushStatus {
  const OwnPushStatus({
    required this.enabled,
    required this.details,
    this.notifications = true,
    this.batteryUnrestricted = true,
  });

  final bool enabled;

  /// Show names and texts (else only e.g. "Neue Nachricht").
  final bool details;

  /// Android: allowed to show notifications at all.
  final bool notifications;

  /// Android: exempt from battery optimisation, so the connection holds.
  final bool batteryUnrestricted;
}

/// Famio's own push notifications – no ntfy, no Google: the device keeps a
/// request to the family's server open, which answers as soon as something
/// happens (see the server's `NoticeBox`).
///
/// * Android: a native background service (`NotifyService.kt`) with its own
///   token, also while the app is closed.
/// * macOS, Windows, Linux (and iOS while open): a loop in the running
///   app; notices are shown when the app is not in front.
class OwnPush {
  OwnPush(this._prefs, {required this.show});

  final SharedPreferences _prefs;

  /// Shows a notice as a system notification.
  final Future<void> Function(Notice notice, {required bool details}) show;

  static const _channel = MethodChannel('famio/notify');

  static bool get native => debugNative ?? (!kIsWeb && Platform.isAndroid);

  /// For tests: the Android service without Android.
  @visibleForTesting
  static bool? debugNative;

  static const _enabledKey = 'ownPush.enabled';
  static const detailsKey = 'ownPush.details';

  /// Android: whose sign-in the service's token belongs to (member and a
  /// digest of the session, see [_signIn]).
  static const _signInKey = 'ownPush.signIn';

  /// On desktops it costs nothing noticeable, so it is on by default; on
  /// phones it needs a background connection and is switched on by hand.
  bool get _enabled => _prefs.getBool(_enabledKey) ?? !native;
  bool get _details => _prefs.getBool(detailsKey) ?? true;

  /// True while this device receives own push (then the app's older
  /// in-app chat and place notifications stay quiet).
  bool get active => _enabled;

  FamioApiClient? _api;
  String? _serverUrl;
  String? _pin;
  String _device = tr.commonDevice;
  String? _memberId;
  var _generation = 0;

  Future<OwnPushStatus> status() async {
    if (!native) return OwnPushStatus(enabled: _enabled, details: _details);
    final map =
        await _channel.invokeMapMethod<Object?, Object?>('status') ?? const {};
    return OwnPushStatus(
      enabled: map['enabled'] as bool? ?? false,
      details: _details,
      notifications: map['notifications'] as bool? ?? true,
      batteryUnrestricted: map['batteryUnrestricted'] as bool? ?? true,
    );
  }

  /// A session started (or the server address changed).
  Future<void> attach(
    FamioApiClient api, {
    required String serverUrl,
    required String? pin,
    required String device,
    String? memberId,
  }) async {
    _api = api;
    _serverUrl = serverUrl;
    _pin = pin;
    _device = device;
    _memberId = memberId;
    if (!_enabled) return;
    native ? await _attachNative(api) : _loop();
  }

  /// Keeps the running service on the current address and settings, and its
  /// token with this sign-in: the two end together (#718). After signing in
  /// again on this phone the service gets a new token, or it would stay
  /// silent without a word.
  Future<void> _attachNative(FamioApiClient api) async {
    final token = await _channel.invokeMethod<String>('token');
    if (token != null) {
      var known = true;
      try {
        known = await api.linkNoticeToken(token);
        if (known) await _prefs.setString(_signInKey, _signIn(api));
      } on ApiError {
        // Offline: the service goes on, and the next start asks.
      }
      if (!identical(_api, api)) return;
      if (known) return _startNative(token);
    }
    final before = _prefs.getString(_signInKey);
    if (before == null ||
        before == _signIn(api) ||
        before.split(':').first != _memberId) {
      // Ended in the list of devices, or another member's: off here too.
      await _prefs.setBool(_enabledKey, false);
      await _prefs.remove(_signInKey);
      if (token != null) await _channel.invokeMethod('stop');
      return;
    }
    await _newAccess(api);
  }

  /// Gives the service a token of its own for [api]'s sign-in.
  Future<void> _newAccess(FamioApiClient api) async {
    final token = await api.noticeDeviceToken(_device);
    if (!identical(_api, api)) return _signOut(api, token);
    try {
      await _startNative(token);
    } on PlatformException catch (e) {
      if (e.code != 'not_saved') rethrow;
      // Not kept on this phone: switched off again, and the new token,
      // which nothing uses, is signed out.
      await _prefs.setBool(_enabledKey, false);
      await _signOut(api, token);
      rethrow;
    }
    await _prefs.setString(_signInKey, _signIn(api));
  }

  /// Tells one sign-in of a member on this phone from the next, without
  /// keeping the session itself.
  String _signIn(FamioApiClient api) {
    final digest = sha256.convert(utf8.encode(api.token ?? '')).toString();
    return '$_memberId:${digest.substring(0, 16)}';
  }

  /// Signed out: stop, and sign the phone's own token out as well.
  Future<void> detach() async {
    _generation++;
    final api = _api;
    _api = null;
    if (native) await _stopNative(api);
  }

  Future<void> setEnabled(bool value) async {
    await _prefs.setBool(_enabledKey, value);
    final api = _api;
    if (api == null) return;
    if (native) {
      if (value) {
        await _channel.invokeMethod('requestPermission');
        await _newAccess(api);
      } else {
        await _prefs.remove(_signInKey);
        await _stopNative(api);
      }
    } else {
      value ? _loop() : _generation++;
    }
  }

  Future<void> setDetails(bool value) async {
    await _prefs.setBool(detailsKey, value);
    if (native && _enabled) {
      final token = await _channel.invokeMethod<String>('token');
      if (token != null) await _startNative(token);
    }
  }

  /// Hands the access to the Android service. Fails if the phone could not
  /// keep it (storage full, the keystore): the service would otherwise stay
  /// off after the next restart without a word (#607).
  Future<void> _startNative(String token) async {
    try {
      await _channel.invokeMethod('start', {
        'url': _serverUrl,
        'token': token,
        'pin': _pin,
        'details': _details,
      });
    } on PlatformException catch (e) {
      if (e.code != 'not_saved') rethrow;
      throw PlatformException(code: e.code, message: tr.pushAccessNotSaved);
    }
  }

  Future<void> _stopNative(FamioApiClient? api) async {
    final token = await _channel.invokeMethod<String>('token');
    await _channel.invokeMethod('stop');
    if (token != null && api != null) await _signOut(api, token);
  }

  /// Signs the phone's own [token] out.
  Future<void> _signOut(FamioApiClient api, String token) async {
    try {
      await (signOutClient ?? FamioApiClient.new)(
        api.baseUrl.toString(),
        token: token,
        pinnedCertificate: api.pinnedCertificate,
      ).logout();
    } on ApiError {
      // Offline: the token expires unused after 90 days.
    }
  }

  /// For tests: the client that signs the phone's own token out.
  @visibleForTesting
  static FamioApiClient Function(
    String url, {
    String? token,
    String? pinnedCertificate,
  })?
  signOutClient;

  /// Desktop: fetch while the app runs; a new generation ends older loops.
  Future<void> _loop() async {
    final generation = ++_generation;
    bool current() => generation == _generation && _api != null;
    int? last;
    var delay = const Duration(seconds: 2);
    while (current()) {
      final api = _api!;
      try {
        final batch = last == null
            ? await api.notices()
            : await api.notices(after: last, wait: const Duration(minutes: 4));
        if (!current()) return;
        // In front, the family sees it in the app anyway.
        final inFront =
            WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
        if (last != null) {
          for (final notice in batch.notices.take(5)) {
            // The test message always shows: it is asked for in the app;
            // alarms and rings too, and a sign-in on another device ("key"),
            // which nothing in the app points out.
            if (!inFront ||
                notice.tag == 'tada' ||
                notice.tag == 'key' ||
                notice.alarm) {
              try {
                await show(notice, details: _details);
              } catch (e) {
                // One notice the system would not show (a Linux desktop
                // without a notification service) must not end the loop
                // and with it every later notice.
                debugPrint('Famio: notice ${notice.id} not shown: $e');
              }
            }
          }
        }
        last = batch.last;
        delay = const Duration(seconds: 2);
      } on ApiError catch (e) {
        if (e.isUnauthorized) return;
        await Future<void>.delayed(delay);
        delay = Duration(seconds: (delay.inSeconds * 2).clamp(2, 120));
      }
    }
  }

  /// Asks the server to send a test notification to this member.
  Future<void> test() async => _api?.testNotice();
}
