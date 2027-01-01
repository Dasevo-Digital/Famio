import 'member.dart';
import 'texts.dart';

/// A signed-in device (login session) of a member.
/// Header in which the apps send their version and platform
/// ("2.0.1 android").
const appVersionHeader = 'x-famio-app';

/// Header in which an iPhone app installed from a Mac sends when its
/// provisioning profile ends (ISO 8601): with a free developer account
/// iOS no longer opens it a week after installing.
const appProfileHeader = 'x-famio-profile';

class DeviceSession {
  const DeviceSession({
    required this.id,
    required this.createdAt,
    required this.lastSeen,
    this.device,
    this.current = false,
    this.appVersion,
    this.outdated = false,
    this.profileExpires,
    this.location = false,
    this.notices = false,
  });

  factory DeviceSession.fromJson(Map<String, Object?> json) => DeviceSession(
    id: json['id'] as String,
    device: json['device'] as String?,
    createdAt: DateTime.fromMillisecondsSinceEpoch(json['createdAt'] as int),
    lastSeen: DateTime.fromMillisecondsSinceEpoch(json['lastSeen'] as int),
    current: json['current'] as bool? ?? false,
    appVersion: json['appVersion'] as String?,
    outdated: json['outdated'] as bool? ?? false,
    profileExpires: switch (json['profileExpires']) {
      final int ms => DateTime.fromMillisecondsSinceEpoch(ms),
      _ => null,
    },
    location: json['location'] as bool? ?? false,
    notices: json['notices'] as bool? ?? false,
  );

  /// The end in [header] ([appProfileHeader]) if it is a sensible date.
  static DateTime? parseProfileHeader(String? header) {
    if (header == null || header.length > 40) return null;
    final at = DateTime.tryParse(header.trim());
    if (at == null) return null;
    final now = DateTime.now();
    return at.isAfter(now.subtract(const Duration(days: 30))) &&
            at.isBefore(now.add(const Duration(days: 400)))
        ? at
        : null;
  }

  /// [header] if it is a version with an optional platform; anything else
  /// is not stored.
  static String? parseAppHeader(String? header) {
    final v = header?.trim();
    if (v == null || v.length > 40) return null;
    return RegExp(r'^\d+\.\d+\.\d+( [a-z]+)?$').hasMatch(v) ? v : null;
  }

  /// Short public handle; the token itself is only stored hashed.
  final String id;
  final String? device;
  final DateTime createdAt;
  final DateTime lastSeen;

  /// The session the request was made with.
  final bool current;

  /// Version and platform of the app ("2.0.1 android"); null for the
  /// browser, Home Assistant and apps before 2.0.1.
  final String? appVersion;

  /// "2.0.1" of [appVersion].
  String? get appVersionNumber => appVersion?.split(' ').first;

  /// The app is older than the server: it may not show everything others
  /// write, or drop it when saving.
  final bool outdated;

  /// An iPhone app installed from a Mac stops opening at this time (see
  /// [appProfileHeader]); null for all others.
  final DateTime? profileExpires;

  /// The token of a phone's background service that only reports its
  /// position. Signing it out ends sharing there and needs the parents'
  /// code (#594).
  final bool location;

  /// The token of a phone's background service that only fetches
  /// notifications and that the app on it has not claimed yet: it stands
  /// for itself, later ones go with the app's own entry (#718).
  final bool notices;

  Map<String, Object?> toJson() => {
    'id': id,
    'device': device,
    'createdAt': createdAt.millisecondsSinceEpoch,
    'lastSeen': lastSeen.millisecondsSinceEpoch,
    'current': current,
    'appVersion': ?appVersion,
    if (outdated) 'outdated': true,
    'profileExpires': ?profileExpires?.millisecondsSinceEpoch,
    if (location) 'location': true,
    if (notices) 'notices': true,
  };
}

/// A member as seen in the server's user management.
class AdminUser {
  const AdminUser({
    required this.member,
    required this.createdAt,
    this.hasPassword = true,
    this.homeAssistant = false,
    this.sessions = const [],
    this.twoFactor = false,
    this.singleSignOn = false,
  });

  factory AdminUser.fromJson(Map<String, Object?> json) => AdminUser(
    member: FamilyMember.fromJson(json),
    createdAt: DateTime.fromMillisecondsSinceEpoch(json['createdAt'] as int),
    hasPassword: json['hasPassword'] as bool? ?? true,
    homeAssistant: json['homeAssistant'] as bool? ?? false,
    twoFactor: json['twoFactor'] as bool? ?? false,
    singleSignOn: json['singleSignOn'] as bool? ?? false,
    sessions: [
      for (final s in json['sessions'] as List? ?? const [])
        DeviceSession.fromJson((s as Map).cast()),
    ],
  );

  final FamilyMember member;
  final DateTime createdAt;

  /// Members created through Home Assistant start without a password.
  final bool hasPassword;
  final bool homeAssistant;
  final List<DeviceSession> sessions;

  /// Signs in with an authenticator app as second factor.
  final bool twoFactor;

  /// Linked to the single sign-on provider.
  final bool singleSignOn;

  DateTime? get lastSeen => sessions.isEmpty
      ? null
      : sessions.map((s) => s.lastSeen).reduce((a, b) => a.isAfter(b) ? a : b);

  Map<String, Object?> toJson() => {
    ...member.toJson(),
    'createdAt': createdAt.millisecondsSinceEpoch,
    'hasPassword': hasPassword,
    'homeAssistant': homeAssistant,
    'twoFactor': twoFactor,
    'singleSignOn': singleSignOn,
    'sessions': [for (final s in sessions) s.toJson()],
  };
}

/// Server settings that admins can change from any app.
///
/// A `null` value means "use the default" (environment variable or built-in).
class ServerSettings {
  const ServerSettings({
    this.publicUrl,
    this.timeZone,
    this.maxUploadMb,
    this.mapTileUrl,
    this.mapProvider,
    this.locationHistoryDays,
    this.twoFactorRequired,
    this.hiddenModules,
    this.holidayRegion,
    this.country,
  });

  factory ServerSettings.fromJson(Map<String, Object?> json) => ServerSettings(
    publicUrl: json['publicUrl'] as String?,
    timeZone: json['timeZone'] as String?,
    maxUploadMb: json['maxUploadMb'] as int?,
    mapTileUrl: json['mapTileUrl'] as String?,
    mapProvider: MapTileProvider.parse(json['mapProvider']),
    locationHistoryDays: json['locationHistoryDays'] as int?,
    twoFactorRequired: TwoFactorPolicy.parse(json['twoFactorRequired']),
    hiddenModules: (json['hiddenModules'] as List?)?.cast<String>(),
    holidayRegion: json['holidayRegion'] as String?,
    country: json['country'] as String?,
  );

  /// Address under which the server is reachable from the internet.
  final String? publicUrl;

  /// IANA zone of the family, e.g. `Europe/Berlin`.
  final String? timeZone;
  final int? maxUploadMb;

  /// Map tiles for the family map, e.g. `https://tiles.example.org/{z}/{x}/{y}.png`;
  /// null uses OpenStreetMap.
  final String? mapTileUrl;

  /// The selected family-wide map provider. Older servers omit this field;
  /// clients then infer OpenStreetMap or a custom XYZ address from the URL.
  final MapTileProvider? mapProvider;

  /// How long precise location points remain available. The current position
  /// is unaffected; null means the server default (seven days).
  final int? locationHistoryDays;

  /// Who must sign in with a second factor; null: nobody.
  final TwoFactorPolicy? twoFactorRequired;

  /// Areas the family does not use (e.g. `budget`): hidden in every app.
  /// Their data stays on the server. Null or empty: all are shown.
  final List<String>? hiddenModules;

  /// Federal state or canton whose public holidays the calendars show
  /// ([HolidayRegion.code], e.g. `NW`, `AT-9`, `CH-ZH`); null: none. It
  /// always belongs to [country].
  final String? holidayRegion;

  /// The family's country ([FamilyCountry.code]); null: Germany. Decides
  /// emergency numbers and whether the German check-up, vaccination and
  /// maternity rules apply.
  final String? country;

  /// Areas that can be hidden (the names of the app's sections); start and
  /// settings always stay.
  static const optionalModules = [
    'tasks',
    'shopping',
    'calendar',
    'chat',
    'documents',
    'kids',
    'timetable',
    'location',
    'chores',
    'meals',
    'budget',
    'health',
    'contacts',
    // Not a section: connections to Bring! and Microsoft To Do.
    listSyncModule,
    // Part of the budget section.
    subscriptionsModule,
    ...tileModules,
  ];

  /// In [hiddenModules]: tiles of the start page the family does not want.
  /// The area itself stays in the menu.
  static const tileModules = [
    'tile.inbox',
    'tile.today',
    'tile.weather',
    'tile.memories',
    'tile.countdown',
    'tile.waste',
    'tile.tasks',
    'tile.deadlines',
    'tile.shopping',
    'tile.meals',
    'tile.chores',
    'tile.chat',
    'tile.location',
    'tile.medications',
    'tile.kids',
    'tile.birthdays',
    'tile.documents',
    'tile.budget',
    'tile.notes',
    'tile.wishes',
    'tile.loans',
  ];

  /// In [hiddenModules]: the family keeps no track of subscriptions.
  static const subscriptionsModule = 'subscriptions';

  /// In [hiddenModules]: the family does not connect lists in other apps.
  static const listSyncModule = 'listSync';

  /// In [hiddenModules]: no location sharing; phones pause their reports.
  static const locationModule = 'location';

  static const keys = [
    'publicUrl',
    'timeZone',
    'maxUploadMb',
    'mapTileUrl',
    'mapProvider',
    'locationHistoryDays',
    'twoFactorRequired',
    'hiddenModules',
    'holidayRegion',
    'country',
  ];

  Map<String, Object?> toJson() => {
    'publicUrl': publicUrl,
    'timeZone': timeZone,
    'maxUploadMb': maxUploadMb,
    'mapTileUrl': mapTileUrl,
    'mapProvider': mapProvider?.wire,
    'locationHistoryDays': locationHistoryDays,
    'twoFactorRequired': twoFactorRequired?.name,
    'hiddenModules': hiddenModules,
    'holidayRegion': holidayRegion,
    'country': country,
  };
}

/// Basemap choice. Martin is an own, privacy-friendly XYZ tile service that
/// serves the family's PMTiles/MBTiles; it is not a different data format for
/// the clients.
enum MapTileProvider {
  openStreetMap('osm'),
  martin('martin'),
  custom('custom');

  const MapTileProvider(this.wire);

  final String wire;

  static MapTileProvider? parse(Object? value) =>
      values.where((provider) => provider.wire == value).firstOrNull;
}

/// Members who must use two-factor login (or single sign-on).
enum TwoFactorPolicy {
  admins('Administratoren'),

  /// Admins and adults: children often have no authenticator app.
  adults('Alle Erwachsenen'),
  all('Alle Mitglieder');

  const TwoFactorPolicy(this._label);

  final String _label;

  /// The label in the language of [sharedTexts].
  String get label => sharedText('TwoFactorPolicy.$name', _label);

  static TwoFactorPolicy? parse(Object? value) =>
      values.where((p) => p.name == value).firstOrNull;

  bool appliesTo(FamilyMember member) => switch (this) {
    admins => member.isAdmin,
    adults => member.isAdmin || member.isAdult,
    all => true,
  };
}

/// Status and configuration of the server, for admins.
class ServerOverview {
  const ServerOverview({
    required this.version,
    required this.startedAt,
    required this.settings,
    required this.defaults,
    required this.effective,
    this.trustProxy = false,
    this.ingressAuth = false,
    this.databaseBytes = 0,
    this.fileCount = 0,
    this.fileBytes = 0,
    this.recordCounts = const {},
    this.memberCount = 0,
    this.sessionCount = 0,
    this.connectedClients = 0,
    this.tlsPort,
    this.tlsFingerprint,
    this.requireTls = false,
    this.encryptedAtRest = false,
    this.keySeparate = false,
    this.locationCodeSet = false,
    this.outdatedApps = const [],
    this.timeZones = const [],
  });

  factory ServerOverview.fromJson(Map<String, Object?> json) => ServerOverview(
    version: json['version'] as String,
    startedAt: DateTime.fromMillisecondsSinceEpoch(json['startedAt'] as int),
    settings: ServerSettings.fromJson((json['settings'] as Map).cast()),
    defaults: ServerSettings.fromJson((json['defaults'] as Map).cast()),
    effective: ServerSettings.fromJson((json['effective'] as Map).cast()),
    trustProxy: json['trustProxy'] as bool? ?? false,
    ingressAuth: json['ingressAuth'] as bool? ?? false,
    databaseBytes: json['databaseBytes'] as int? ?? 0,
    fileCount: json['fileCount'] as int? ?? 0,
    fileBytes: json['fileBytes'] as int? ?? 0,
    recordCounts: (json['recordCounts'] as Map? ?? const {}).cast(),
    memberCount: json['memberCount'] as int? ?? 0,
    sessionCount: json['sessionCount'] as int? ?? 0,
    connectedClients: json['connectedClients'] as int? ?? 0,
    tlsPort: json['tlsPort'] as int?,
    tlsFingerprint: json['tlsFingerprint'] as String?,
    requireTls: json['requireTls'] as bool? ?? false,
    encryptedAtRest: json['encryptedAtRest'] as bool? ?? false,
    keySeparate: json['keySeparate'] as bool? ?? false,
    locationCodeSet: json['locationCodeSet'] as bool? ?? false,
    outdatedApps: [
      for (final a in json['outdatedApps'] as List? ?? const [])
        if (a is Map)
          (
            member: '${a['member']}',
            device: '${a['device']}',
            version: '${a['version']}',
          ),
    ],
    timeZones: [
      for (final zone in json['timeZones'] as List? ?? const [])
        if (zone is String) zone,
    ],
  );

  /// Devices used in the last months whose app is older than the server.
  final List<({String member, String device, String version})> outdatedApps;

  final String version;
  final DateTime startedAt;

  /// Values set in the app (null = not overridden).
  final ServerSettings settings;

  /// Values from environment / add-on options or built-in defaults.
  final ServerSettings defaults;

  /// What the server currently uses.
  final ServerSettings effective;

  /// Only configurable on the host (security relevant).
  final bool trustProxy;
  final bool ingressAuth;

  final int databaseBytes;
  final int fileCount;
  final int fileBytes;

  /// Live records per collection.
  final Map<String, int> recordCounts;
  final int memberCount;
  final int sessionCount;
  final int connectedClients;

  /// HTTPS port with the server's own certificate (null: off).
  final int? tlsPort;

  /// SHA-256 of that certificate, to compare when an app asks.
  final String? tlsFingerprint;

  /// Unencrypted access only through the proxy, ingress or localhost.
  final bool requireTls;

  /// Database and files are encrypted on disk.
  final bool encryptedAtRest;

  /// The key is kept outside the data directory (and its backups).
  final bool keySeparate;

  /// Whether the parents' code for pausing location sharing is set.
  final bool locationCodeSet;

  /// Zones the server knows, for picking the family's zone (empty on older
  /// servers). The apps bundle no zone database.
  final List<String> timeZones;

  Map<String, Object?> toJson() => {
    'version': version,
    'startedAt': startedAt.millisecondsSinceEpoch,
    'settings': settings.toJson(),
    'defaults': defaults.toJson(),
    'effective': effective.toJson(),
    'trustProxy': trustProxy,
    'ingressAuth': ingressAuth,
    'databaseBytes': databaseBytes,
    'fileCount': fileCount,
    'fileBytes': fileBytes,
    'recordCounts': recordCounts,
    'memberCount': memberCount,
    'sessionCount': sessionCount,
    'connectedClients': connectedClients,
    'tlsPort': tlsPort,
    'tlsFingerprint': tlsFingerprint,
    'requireTls': requireTls,
    'encryptedAtRest': encryptedAtRest,
    'keySeparate': keySeparate,
    'locationCodeSet': locationCodeSet,
    'outdatedApps': [
      for (final a in outdatedApps)
        {'member': a.member, 'device': a.device, 'version': a.version},
    ],
    'timeZones': timeZones,
  };
}

/// One point of the setup checklist admins see after the first start
/// (`GET /api/admin/setup`).
class SetupStep {
  const SetupStep({
    required this.id,
    required this.title,
    required this.done,
    required this.detail,
    this.where = '',
    this.url = '',
    this.ignored = false,
  });

  factory SetupStep.fromJson(Map<String, Object?> json) => SetupStep(
    id: json['id'] as String? ?? '',
    title: json['title'] as String? ?? '',
    done: json['done'] as bool? ?? false,
    detail: json['detail'] as String? ?? '',
    where: json['where'] as String? ?? '',
    url: json['url'] as String? ?? '',
    ignored: json['ignored'] as bool? ?? false,
  );

  final String id;
  final String title;
  final bool done;

  /// An admin chose to leave it as it is (no Paperless-ngx, no public
  /// address …): it no longer counts as open.
  final bool ignored;

  /// Still to do: neither done nor ignored.
  bool get open => !done && !ignored;

  /// What is the matter, or what was found.
  final String detail;

  /// Where to change it ("Server-Verwaltung → Einstellungen").
  final String where;

  /// The address a step is about (the public address), so the app can
  /// check it from the device as well.
  final String url;

  SetupStep copyWith({bool? done, String? detail, bool? ignored}) => SetupStep(
    id: id,
    title: title,
    done: done ?? this.done,
    detail: detail ?? this.detail,
    where: where,
    url: url,
    ignored: ignored ?? this.ignored,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'title': title,
    'done': done,
    'detail': detail,
    if (where.isNotEmpty) 'where': where,
    if (url.isNotEmpty) 'url': url,
    if (ignored) 'ignored': true,
  };
}
