import 'dart:math';

import '../push.dart';
import '../sync_record.dart';
import '../texts.dart';

/// A place the family cares about (home, school, grandma's …), stored in
/// `Collections.places`. Members get notified when someone arrives or
/// leaves.
class Place {
  const Place({
    required this.id,
    required this.name,
    required this.latitude,
    required this.longitude,
    this.radius = defaultRadius,
    this.notifyMemberIds = const [],
    this.shop = false,
  });

  factory Place.fromRecord(SyncRecord r) => Place(
    id: r.id,
    name: r.data['name'] as String? ?? '',
    latitude: (r.data['latitude'] as num?)?.toDouble() ?? 0,
    longitude: (r.data['longitude'] as num?)?.toDouble() ?? 0,
    radius: ((r.data['radius'] as num?)?.toDouble() ?? defaultRadius).clamp(
      minRadius,
      maxRadius,
    ),
    notifyMemberIds: [
      for (final m in r.data['notifyMemberIds'] as List? ?? const [])
        m as String,
    ],
    shop: r.data['shop'] as bool? ?? false,
  );

  static const defaultRadius = 150.0;
  static const minRadius = 50.0;
  static const maxRadius = 2000.0;

  final String id;
  final String name;
  final double latitude;
  final double longitude;

  /// Meters around the center that count as "here".
  final double radius;

  /// Members who want a notification when someone arrives or leaves.
  final List<String> notifyMemberIds;

  /// A shop: whoever arrives here hears of the open shopping items.
  final bool shop;

  Place copyWith({
    String? name,
    double? latitude,
    double? longitude,
    double? radius,
    List<String>? notifyMemberIds,
    bool? shop,
  }) => Place(
    id: id,
    name: name ?? this.name,
    latitude: latitude ?? this.latitude,
    longitude: longitude ?? this.longitude,
    radius: radius ?? this.radius,
    notifyMemberIds: notifyMemberIds ?? this.notifyMemberIds,
    shop: shop ?? this.shop,
  );

  Map<String, Object?> toData() => {
    'name': name,
    'latitude': latitude,
    'longitude': longitude,
    'radius': radius,
    'notifyMemberIds': notifyMemberIds,
    if (shop) 'shop': true,
  };
}

/// Whether a member's device currently shares its location.
enum SharingState {
  /// Positions arrive regularly.
  active,

  /// Paused with the parents' code, see [MemberLocation.pausedUntil].
  paused,

  /// The app lacks the location permission on the device.
  denied,

  /// Location (GPS) is switched off on the device.
  off,

  /// The owner configured a recurring time window and it is currently
  /// outside that window. No position is retained or shown to the family.
  scheduled,
}

/// A recurring local-time window in which location sharing is allowed.
///
/// Weekdays use Dart's convention: Monday is 1 and Sunday is 7. A window
/// may span midnight, for example Friday 20:00 until Saturday 02:00.
class LocationSchedule {
  const LocationSchedule({
    required this.weekdays,
    required this.startMinute,
    required this.endMinute,
  }) : assert(weekdays.length > 0),
       assert(startMinute >= 0 && startMinute < 24 * 60),
       assert(endMinute >= 0 && endMinute < 24 * 60),
       assert(startMinute != endMinute);

  factory LocationSchedule.fromJson(Map<String, Object?> json) {
    final weekdays = [
      for (final day in json['weekdays'] as List? ?? const [])
        if (day is num) day.toInt(),
    ]..sort();
    final start = (json['startMinute'] as num?)?.toInt();
    final end = (json['endMinute'] as num?)?.toInt();
    if (weekdays.isEmpty ||
        weekdays.length > 7 ||
        weekdays.toSet().length != weekdays.length ||
        weekdays.any((day) => day < DateTime.monday || day > DateTime.sunday) ||
        start == null ||
        end == null ||
        start < 0 ||
        start >= 24 * 60 ||
        end < 0 ||
        end >= 24 * 60 ||
        start == end) {
      throw const FormatException('Ungültiger Standort-Zeitplan');
    }
    return LocationSchedule(
      weekdays: weekdays,
      startMinute: start,
      endMinute: end,
    );
  }

  /// Weekdays on which this window starts, sorted and without duplicates.
  final List<int> weekdays;
  final int startMinute;
  final int endMinute;

  bool activeAt(DateTime local) {
    final minute = local.hour * 60 + local.minute;
    if (startMinute < endMinute) {
      return weekdays.contains(local.weekday) &&
          minute >= startMinute &&
          minute < endMinute;
    }
    if (minute >= startMinute) return weekdays.contains(local.weekday);
    final previous = local.weekday == DateTime.monday
        ? DateTime.sunday
        : local.weekday - 1;
    return minute < endMinute && weekdays.contains(previous);
  }

  Map<String, Object?> toJson() => {
    'weekdays': weekdays,
    'startMinute': startMinute,
    'endMinute': endMinute,
  };
}

/// Last known position and sharing status of a member, stored by the
/// server in `Collections.memberLocations` (record id = member id).
class MemberLocation {
  const MemberLocation({
    required this.memberId,
    required this.state,
    this.latitude,
    this.longitude,
    this.accuracy,
    this.at,
    this.lastContact,
    this.pausedUntil,
    this.placeId,
    this.placeSince,
    this.battery,
    this.device,
    this.platform,
    this.otherDevice,
  });

  factory MemberLocation.fromRecord(SyncRecord r) => MemberLocation(
    memberId: r.id,
    state:
        SharingState.values
            .where((s) => s.name == r.data['state'])
            .firstOrNull ??
        SharingState.active,
    latitude: (r.data['latitude'] as num?)?.toDouble(),
    longitude: (r.data['longitude'] as num?)?.toDouble(),
    accuracy: (r.data['accuracy'] as num?)?.toDouble(),
    at: _time(r.data['at']),
    lastContact: _time(r.data['lastContact']),
    pausedUntil: _time(r.data['pausedUntil']),
    placeId: r.data['placeId'] as String?,
    placeSince: _time(r.data['placeSince']),
    battery: r.data['battery'] as int?,
    device: r.data['device'] as String?,
    platform: r.data['platform'] as String?,
    otherDevice: r.data['otherDevice'] as String?,
  );

  final String memberId;
  final SharingState state;
  final double? latitude;
  final double? longitude;

  /// Radius of uncertainty in meters.
  final double? accuracy;

  /// When the position was measured.
  final DateTime? at;

  /// When the device last reported (also while paused or without a fix).
  final DateTime? lastContact;

  /// End of a pause; null while paused means until resumed by hand.
  final DateTime? pausedUntil;

  /// The [Place] the member is at, if any, and since when.
  final String? placeId;
  final DateTime? placeSince;

  /// Battery level of the device in percent.
  final int? battery;
  final String? device;

  /// `android` or `ios`. Devices can report sparingly to save power; the UI
  /// must therefore always show the age of the actual GPS measurement.
  final String? platform;

  /// Another device of the member that shares too, by its name: only
  /// [device] counts (the one switched on last), the other is ignored.
  final String? otherDevice;

  bool get hasPosition => latitude != null && longitude != null;

  /// The same with [otherDevice] instead (null: none).
  MemberLocation withOtherDevice(String? otherDevice) => MemberLocation(
    memberId: memberId,
    state: state,
    latitude: latitude,
    longitude: longitude,
    accuracy: accuracy,
    at: at,
    lastContact: lastContact,
    pausedUntil: pausedUntil,
    placeId: placeId,
    placeSince: placeSince,
    battery: battery,
    device: device,
    platform: platform,
    otherDevice: otherDevice,
  );

  /// The same without what the device measured: position, place, battery
  /// and the device itself (it signed out, #587). [lastContact] is the one
  /// of a device that goes on sharing, if any (#594).
  MemberLocation withoutPosition({DateTime? lastContact}) => MemberLocation(
    memberId: memberId,
    state: state,
    lastContact: lastContact,
    pausedUntil: pausedUntil,
    otherDevice: otherDevice,
  );

  Map<String, Object?> toData() => {
    'state': state.name,
    'latitude': ?latitude,
    'longitude': ?longitude,
    'accuracy': ?accuracy,
    'at': ?_iso(at),
    'lastContact': ?_iso(lastContact),
    'pausedUntil': ?_iso(pausedUntil),
    'placeId': ?placeId,
    'placeSince': ?_iso(placeSince),
    'battery': ?battery,
    'device': ?device,
    'platform': ?platform,
    'otherDevice': ?otherDevice,
  };
}

/// The family's choices for "Wo ist wer?"; one record
/// ([LocationSettings.recordId]) in `location_settings`, changed by adults
/// only.
class LocationSettings {
  const LocationSettings({this.hiddenMemberIds = const []});

  factory LocationSettings.fromRecord(SyncRecord? r) => LocationSettings(
    hiddenMemberIds: [
      for (final id in r?.data['hiddenMemberIds'] as List? ?? const [])
        if (id is String) id,
    ],
  );

  static const recordId = 'family';

  /// Left out of the list and the map, e.g. children without a phone.
  final List<String> hiddenMemberIds;

  bool hides(String memberId) => hiddenMemberIds.contains(memberId);

  LocationSettings withHidden(String memberId, bool hidden) => LocationSettings(
    hiddenMemberIds: [
      for (final id in hiddenMemberIds)
        if (id != memberId) id,
      if (hidden) memberId,
    ],
  );

  Map<String, Object?> toData() => {'hiddenMemberIds': hiddenMemberIds};
}

/// "Someone arrived at / left a place", written by the server into
/// `Collections.locationAlerts` for each member who asked to be notified.
class LocationAlert {
  const LocationAlert({
    required this.id,
    required this.memberId,
    required this.placeId,
    required this.placeName,
    required this.arrived,
    required this.at,
    this.checkIn,
    this.latitude,
    this.longitude,
  });

  factory LocationAlert.fromRecord(SyncRecord r) => LocationAlert(
    id: r.id,
    memberId: r.data['memberId'] as String? ?? '',
    placeId: r.data['placeId'] as String? ?? '',
    placeName: r.data['placeName'] as String? ?? '',
    arrived: r.data['arrived'] as bool? ?? true,
    at: _time(r.data['at']) ?? DateTime.fromMillisecondsSinceEpoch(0),
    checkIn: r.data['checkIn'] as String?,
    latitude: (r.data['latitude'] as num?)?.toDouble(),
    longitude: (r.data['longitude'] as num?)?.toDouble(),
  );

  /// Texts a member can check in with.
  static List<String> get checkInTexts => [
    sharedText('CheckIn|Bin angekommen', 'Bin angekommen'),
    sharedText('CheckIn|Alles ok', 'Alles ok'),
    sharedText('CheckIn|Bin auf dem Heimweg', 'Bin auf dem Heimweg'),
    sharedText('CheckIn|Bitte abholen', 'Bitte abholen'),
  ];

  final String id;

  /// Who arrived or left.
  final String memberId;
  final String placeId;
  final String placeName;
  final bool arrived;
  final DateTime at;

  /// A check-in the member sent themselves (its text), not a place event.
  final String? checkIn;

  /// The German text of the check-in that asks to be picked up.
  static const pickUpText = 'Bitte abholen';

  /// Whether [checkIn] asks to be picked up: "Bitte abholen" as the member's
  /// app wrote it, in any of Famio's languages.
  bool get asksForPickUp {
    final text = checkIn?.trim().toLowerCase();
    if (text == null || text.isEmpty) return false;
    const key = 'CheckIn|Bitte abholen';
    return {
      pickUpText,
      ?sharedTranslation('en', key),
      ?sharedTranslation('es', key),
    }.any((t) => t.toLowerCase() == text);
  }

  /// The kind of notice this is (#344): a request to be picked up always
  /// arrives, like a ring; other check-ins are [NoticeCategory.safety];
  /// arrivals and departures [NoticeCategory.places].
  NoticeCategory? get noticeCategory => checkIn == null
      ? NoticeCategory.places
      : asksForPickUp
      ? null
      : NoticeCategory.safety;

  /// Where the check-in was sent (only for check-ins).
  final double? latitude;
  final double? longitude;

  String text(String memberName) {
    final args = {'member': memberName, 'place': placeName};
    if (checkIn case final note?) {
      return placeName.isEmpty
          ? '$memberName: $note'
          : sharedText(
              'LocationAlert|{member}: {note} (bei „{place}“)',
              '{member}: {note} (bei „{place}“)',
              {...args, 'note': note},
            );
    }
    return arrived
        ? sharedText(
            'LocationAlert|{member} ist bei „{place}“ angekommen',
            '{member} ist bei „{place}“ angekommen',
            args,
          )
        : sharedText(
            'LocationAlert|{member} hat „{place}“ verlassen',
            '{member} hat „{place}“ verlassen',
            args,
          );
  }

  Map<String, Object?> toData() => {
    'memberId': memberId,
    'placeId': placeId,
    'placeName': placeName,
    'arrived': arrived,
    'at': _iso(at),
    'checkIn': ?checkIn,
    'latitude': ?latitude,
    'longitude': ?longitude,
  };
}

/// One position measured by a device.
class LocationFix {
  const LocationFix({
    required this.latitude,
    required this.longitude,
    required this.at,
    this.accuracy,
    this.battery,
  });

  /// Throws a [FormatException] for a time or battery that is no finite
  /// number (JSON allows 1e400) or a time no date has.
  factory LocationFix.fromJson(Map<String, Object?> json) {
    final at = json['at'] as num;
    final battery = json['battery'] as num?;
    if (!at.isFinite || at.abs() > _maxMilliseconds) {
      throw const FormatException('Ungültiger Zeitpunkt');
    }
    if (battery != null && !battery.isFinite) {
      throw const FormatException('Ungültiger Akkustand');
    }
    return LocationFix(
      latitude: (json['lat'] as num).toDouble(),
      longitude: (json['lon'] as num).toDouble(),
      accuracy: (json['acc'] as num?)?.toDouble(),
      at: DateTime.fromMillisecondsSinceEpoch(at.toInt(), isUtc: true),
      // A level no battery has is left out.
      battery: battery != null && battery >= 0 && battery <= 100
          ? battery.toInt()
          : null,
    );
  }

  /// The range of [DateTime].
  static const _maxMilliseconds = 8640000000000000;

  final double latitude;
  final double longitude;
  final double? accuracy;
  final DateTime at;
  final int? battery;

  bool get valid =>
      latitude.isFinite &&
      longitude.isFinite &&
      latitude.abs() <= 90 &&
      longitude.abs() <= 180 &&
      (accuracy == null || accuracy! >= 0);

  Map<String, Object?> toJson() => {
    'lat': latitude,
    'lon': longitude,
    'acc': ?accuracy,
    'at': at.millisecondsSinceEpoch,
    'battery': ?battery,
  };
}

/// Great-circle distance in meters (haversine).
double distanceMeters(double lat1, double lon1, double lat2, double lon2) {
  const earth = 6371000.0;
  double rad(double d) => d * pi / 180;
  final dLat = rad(lat2 - lat1);
  final dLon = rad(lon2 - lon1);
  final a =
      sin(dLat / 2) * sin(dLat / 2) +
      cos(rad(lat1)) * cos(rad(lat2)) * sin(dLon / 2) * sin(dLon / 2);
  return 2 * earth * asin(min(1, sqrt(a)));
}

DateTime? _time(Object? v) =>
    v is String ? DateTime.tryParse(v)?.toLocal() : null;

String? _iso(DateTime? t) => t?.toUtc().toIso8601String();
