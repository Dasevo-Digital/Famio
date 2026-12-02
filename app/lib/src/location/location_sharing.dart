import 'dart:convert';
import 'dart:io';

import 'package:famio_client/famio_client.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../l10n.dart';

/// Permission level for location on this device.
enum LocationPermission {
  none,

  /// Only while the app is in use; reliable background sharing is unavailable.
  foreground,
  always,
}

/// What the device allows and does for location sharing.
class DeviceSharingStatus {
  const DeviceSharingStatus({
    this.enabled = false,
    this.permission = LocationPermission.none,
    this.precise = false,
    this.locationOn = true,
    this.batteryUnrestricted = true,
    this.notifications = true,
    this.lastFixAt,
    this.lastSuccessfulUploadAt,
    this.lastServerResponseAt,
    this.lastServerStatus,
    this.lastErrorAt,
    this.lastError,
  });

  factory DeviceSharingStatus.fromMap(Map<Object?, Object?> map) =>
      DeviceSharingStatus(
        enabled: map['enabled'] as bool? ?? false,
        permission: LocationPermission.values.firstWhere(
          (p) => p.name == map['permission'],
          orElse: () => LocationPermission.none,
        ),
        precise: map['precise'] as bool? ?? false,
        locationOn: map['locationOn'] as bool? ?? true,
        batteryUnrestricted: map['batteryUnrestricted'] as bool? ?? true,
        notifications: map['notifications'] as bool? ?? true,
        lastFixAt: _time(map['lastFixAt']),
        lastSuccessfulUploadAt: _time(map['lastSuccessfulUploadAt']),
        lastServerResponseAt: _time(map['lastServerResponseAt']),
        lastServerStatus: map['lastServerStatus'] as String?,
        lastErrorAt: _time(map['lastErrorAt']),
        lastError: map['lastError'] as String?,
      );

  /// Sharing is switched on on this device.
  final bool enabled;
  final LocationPermission permission;
  final bool precise;

  /// Location (GPS) is switched on in the phone's quick settings.
  final bool locationOn;

  /// Exempt from battery optimisation; otherwise some phones stop sharing.
  final bool batteryUnrestricted;
  final bool notifications;

  /// Most recent GPS fix measured on this device, including a fix still
  /// waiting for an upload.
  final DateTime? lastFixAt;

  /// Most recent successful upload containing a position.
  final DateTime? lastSuccessfulUploadAt;

  /// Most recent HTTP response from the Famio server and its status.
  final DateTime? lastServerResponseAt;
  final String? lastServerStatus;

  /// The last failed transfer. Kept separate because no server response was
  /// received in this case.
  final DateTime? lastErrorAt;
  final String? lastError;
}

DateTime? _time(Object? value) {
  final milliseconds = (value as num?)?.toInt();
  return milliseconds == null
      ? null
      : DateTime.fromMillisecondsSinceEpoch(milliseconds);
}

/// Whose positions this phone's service sends: the server and member it was
/// switched on for, with the server's pinned certificate. Kept by the app,
/// as the service goes on when the app's session ends elsewhere (#611).
@immutable
class SharingOwner {
  const SharingOwner({required this.server, required this.memberId, this.pin});

  static SharingOwner? tryParse(String? json) {
    if (json == null) return null;
    try {
      final map = (jsonDecode(json) as Map).cast<String, Object?>();
      return SharingOwner(
        server: map['server'] as String,
        memberId: map['member'] as String,
        pin: map['pin'] as String?,
      );
    } catch (_) {
      return null;
    }
  }

  final String server;
  final String memberId;
  final String? pin;

  String toJson() =>
      jsonEncode({'server': server, 'member': memberId, 'pin': ?pin});
}

/// Location sharing of this phone. The positions are measured and sent by a
/// native service (Android: `LocationService.kt`, iOS: `LocationReporter`
/// in `AppDelegate.swift`), so sharing continues with the app closed; the
/// desktop apps only show the family's positions.
class LocationSharing {
  LocationSharing._();

  static const _channel = MethodChannel('famio/location');

  /// Where [SharingOwner] is kept, in the app's preferences.
  static const ownerKey = 'location.owner';

  static bool get supported =>
      debugSupported ?? (!kIsWeb && (Platform.isAndroid || Platform.isIOS));

  /// Tests act as a phone with it (the channel answered by a mock).
  @visibleForTesting
  static bool? debugSupported;

  /// Tests answer the requests made with the service's token with it.
  @visibleForTesting
  static http.Client? debugHttpClient;

  /// A client with the service's [token] at [server].
  static FamioApiClient _client(String server, String token, String? pin) =>
      FamioApiClient(
        server,
        token: token,
        pinnedCertificate: pin,
        httpClient: debugHttpClient,
      );

  static Future<DeviceSharingStatus> status() async {
    if (!supported) return const DeviceSharingStatus();
    final map = await _channel.invokeMapMethod<Object?, Object?>('status');
    return DeviceSharingStatus.fromMap(map ?? const {});
  }

  /// Asks for location access; with [background] for "all the time".
  static Future<DeviceSharingStatus> requestPermission({
    bool background = false,
  }) async {
    final map = await _channel.invokeMapMethod<Object?, Object?>(
      'requestPermission',
      {'background': background},
    );
    return DeviceSharingStatus.fromMap(map ?? const {});
  }

  /// Starts sharing for [memberId]: the phone gets its own token that can
  /// only report positions, and sharing is resumed on the server.
  static Future<void> enable({
    required FamioApiClient api,
    required String serverUrl,
    required String? certificatePin,
    required String device,
    required String memberId,
    Iterable<Place> places = const [],
  }) async {
    final token = await api.locationDeviceToken(device);
    await api.resumeLocation();
    try {
      await _channel.invokeMethod('start', {
        'url': serverUrl,
        'token': token,
        'pin': certificatePin,
        'device': device,
      });
    } on PlatformException catch (e) {
      if (e.code != 'not_saved') rethrow;
      // Not kept on this phone: sharing would stop with the next restart
      // without a word. The new token, which nothing uses, is signed out
      // (#621).
      await _end(token, server: serverUrl, pin: certificatePin);
      throw PlatformException(code: e.code, message: tr.locationAccessNotSaved);
    }
    await _setOwner(
      SharingOwner(server: serverUrl, memberId: memberId, pin: certificatePin),
    );
    await updateRegions(places);
  }

  /// The token of the running service, null if none runs.
  static Future<String?> token() async =>
      supported ? await _channel.invokeMethod<String>('token') : null;

  /// For whom the service was switched on, if the app knows.
  static Future<SharingOwner?> owner() async => SharingOwner.tryParse(
    (await SharedPreferences.getInstance()).getString(ownerKey),
  );

  static Future<void> _setOwner(SharingOwner? owner) async {
    final prefs = await SharedPreferences.getInstance();
    if (owner == null) {
      await prefs.remove(ownerKey);
    } else {
      await prefs.setString(ownerKey, owner.toJson());
    }
  }

  /// Makes sure a switched-on service runs with the current server address
  /// (e.g. after switching to HTTPS).
  ///
  /// With [memberId] (signed in on this phone): a service still running
  /// for another account ends, as it would send that account's positions
  /// (#611). Member ids are random, so the same id at another address is
  /// the same server reached otherwise (HTTPS, a moved server). A service
  /// of the same account follows this session, which claims its token
  /// with [api]: a new password changed here keeps it (#610).
  static Future<void> refresh({
    required String serverUrl,
    required String? certificatePin,
    required String device,
    String? memberId,
    FamioApiClient? api,
    Iterable<Place> places = const [],
  }) async {
    if (!supported) return;
    final token = await _channel.invokeMethod<String>('token');
    if (token == null) return;
    // An access without a switched-on service is a leftover: the iPhone's
    // keychain keeps it when the app is deleted, and signing in after a new
    // installation would share again by itself (#501).
    if (!(await status()).enabled) return;
    if (memberId != null) {
      final owner = await LocationSharing.owner();
      if (owner != null && owner.memberId != memberId) {
        await _end(token, server: owner.server, pin: owner.pin);
        return;
      }
    }
    try {
      await _channel.invokeMethod('start', {
        'url': serverUrl,
        'token': token,
        'pin': certificatePin,
        'device': device,
      });
    } on PlatformException catch (e) {
      // The service keeps what it had; the next start tries again.
      if (e.code != 'not_saved') rethrow;
    }
    if (memberId != null) {
      // Also a service started by an older app, which ended sharing with
      // every session: it belongs to the account signed in now.
      await _setOwner(
        SharingOwner(
          server: serverUrl,
          memberId: memberId,
          pin: certificatePin,
        ),
      );
    }
    if (api != null) {
      try {
        await api.linkLocationToken(token);
      } catch (_) {
        // An older server, offline: the next start claims it.
      }
    }
    await updateRegions(places);
  }

  /// A client with the service's own location token, at the server it
  /// reports to ([fallbackServer] if the app does not know it), or null if
  /// no service runs. For when no session is signed in (#611); close it
  /// after use.
  static Future<FamioApiClient?> phoneApi({String? fallbackServer}) async {
    final token = await LocationSharing.token();
    if (token == null) return null;
    final owner = await LocationSharing.owner();
    final server = owner?.server ?? fallbackServer;
    if (server == null) return null;
    return _client(server, token, owner?.pin);
  }

  /// Stops the service and signs [token] out at [server].
  static Future<void> _end(
    String token, {
    required String server,
    String? pin,
  }) async {
    await _channel.invokeMethod('stop');
    await _setOwner(null);
    final api = _client(server, token, pin);
    try {
      await api.logout();
    } on ApiError {
      // Offline: the token expires unused after 90 days.
    } finally {
      api.close();
    }
  }

  /// Keeps iOS geofences in sync with the family's saved places. Android
  /// intentionally keeps its own continuous foreground-service strategy.
  static Future<void> updateRegions(Iterable<Place> places) async {
    if (!supported) return;
    await _channel.invokeMethod('setRegions', {
      // iOS supports at most 20 monitored regions per app.
      'regions': [
        for (final p in places.take(20))
          {
            'id': p.id,
            'lat': p.latitude,
            'lon': p.longitude,
            'radius': p.radius,
          },
      ],
    });
  }

  /// Stops sharing on this device and signs its token out at the server of
  /// [api].
  static Future<void> disable({FamioApiClient? api}) async {
    if (!supported) return;
    final token = await _channel.invokeMethod<String>('token');
    if (token != null && api != null) {
      return _end(
        token,
        server: api.baseUrl.toString(),
        pin: api.pinnedCertificate,
      );
    }
    await _channel.invokeMethod('stop');
    await _setOwner(null);
  }

  static Future<void> openBatterySettings() =>
      _channel.invokeMethod('openBatterySettings');

  static Future<void> openAppSettings() =>
      _channel.invokeMethod('openAppSettings');
}
