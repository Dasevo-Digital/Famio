import 'dart:convert';
import 'dart:async';

import 'package:famio_shared/famio_shared.dart';

import 'google_login_result.dart';
import 'platform/net.dart';
import 'package:http/http.dart' as http;
import 'client_texts.dart';

part 'api_transfers.dart';

/// The HTTP client of [FamioApiClient.local]: there is no server.
class _LocalOnlyClient extends http.BaseClient {
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      Future.error(ApiError(0, localOnlyCode, ClientTexts.localOnly));
}

/// [ApiError.code] of everything that needs a server while Famio runs
/// without one (#635).
const localOnlyCode = 'local_only';

/// Error returned by the server, or a connection problem ([status] 0).
class ApiError implements Exception {
  const ApiError(this.status, this.code, this.message);

  final int status;
  final String code;
  final String message;

  bool get isUnauthorized => status == 401;
  bool get isNetwork => status == 0;

  /// Needs a server, and Famio runs without one (#635).
  bool get isLocalOnly => code == localOnlyCode;

  @override
  String toString() => message;
}

class ServerInfo {
  const ServerInfo({
    required this.version,
    required this.setupRequired,
    this.setupCodeRequired = false,
    this.singleSignOn,
  });

  final String version;
  final bool setupRequired;

  /// Button text for signing in with the single sign-on provider, if the
  /// server offers it.
  final String? singleSignOn;

  /// The first account can only be created with the code from the server
  /// log (setup through a reverse proxy or the internet).
  final bool setupCodeRequired;
}

/// Protection of the connection to the server.
enum TransportSecurity {
  /// HTTPS.
  encrypted,

  /// Plain HTTP inside the home network (private address or local name).
  localNetwork,

  /// Plain HTTP to an internet address: refused by the app.
  insecure,
}

/// The password was right; the server now asks for the code of the
/// authenticator app (or a recovery code): see [FamioApiClient.loginTwoFactor].
class TwoFactorRequired implements Exception {
  const TwoFactorRequired(this.challenge);

  final String challenge;
}

/// Two-factor and single sign-on state of the signed-in member.
class TwoFactorStatus {
  const TwoFactorStatus({
    required this.enabled,
    required this.recoveryCodesLeft,
    required this.required,
    required this.sessionVerified,
    required this.singleSignOn,
    this.singleSignOnName,
    this.singleSignOnLabel,
  });

  factory TwoFactorStatus.fromJson(Map<String, Object?> json) =>
      TwoFactorStatus(
        enabled: json['twoFactor'] as bool? ?? false,
        recoveryCodesLeft: (json['recoveryCodesLeft'] as num?)?.toInt() ?? 0,
        required: json['required'] as bool? ?? false,
        sessionVerified: json['sessionVerified'] as bool? ?? false,
        singleSignOn: json['singleSignOn'] as bool? ?? false,
        singleSignOnName: json['singleSignOnName'] as String?,
        singleSignOnLabel: json['singleSignOnLabel'] as String?,
      );

  /// Authenticator app set up.
  final bool enabled;
  final int recoveryCodesLeft;

  /// An admin made two-factor login mandatory for this member.
  final bool required;

  /// This device signed in with a second factor (or single sign-on).
  final bool sessionVerified;

  /// Linked to the provider; [singleSignOnName] is the account there.
  final bool singleSignOn;
  final String? singleSignOnName;

  /// The server offers single sign-on under this name.
  final String? singleSignOnLabel;

  /// Must set up two-factor login before using the app.
  bool get setupNeeded => required && !enabled && !sessionVerified;

  /// Must confirm a code on this device before using the app.
  bool get verifyNeeded => required && enabled && !sessionVerified;
}

/// A sign-in in the browser at the single sign-on provider: open [url],
/// then poll with [flow] and [secret].
class SsoFlow {
  const SsoFlow({
    required this.url,
    required this.flow,
    required this.secret,
    this.code,
  });

  final Uri url;
  final String flow;
  final String secret;

  /// To type in the browser before the sign-in takes effect (servers before
  /// 2.0.50 ask for none).
  final String? code;
}

/// Result of a successful login or first setup.
class LoginResult {
  const LoginResult({required this.token, required this.member});

  final String token;
  final FamilyMember member;
}

/// A passkey of the signed-in member (see [FamioApiClient.passkeys]).
typedef PasskeyEntry = ({
  String id,
  String name,
  DateTime createdAt,
  DateTime? lastUsed,
});

/// Thin typed wrapper around the Famio HTTP API.
class FamioApiClient {
  static const maxBufferedFileBytes = 128 * 1024 * 1024;
  FamioApiClient(
    String baseUrl, {
    this.token,
    this.pinnedCertificate,
    http.Client? httpClient,
  }) : baseUrl = normalizeUrl(baseUrl),
       _http = httpClient ?? platformHttpClient(pinnedCertificate),
       isLocal = false;

  /// For Famio without a server (#635): every request fails at once with
  /// [ClientTexts.localOnly], nothing leaves the device.
  FamioApiClient.local()
    : baseUrl = Uri.parse('http://famio.invalid/'),
      token = null,
      pinnedCertificate = null,
      _http = _LocalOnlyClient(),
      isLocal = true;

  /// See [FamioApiClient.local].
  final bool isLocal;

  final Uri baseUrl;
  String? token;

  /// SHA-256 fingerprint of the key of the server's own certificate,
  /// confirmed by the user on first connect. Only this key is accepted
  /// besides certificates trusted by the system (e.g. Let's Encrypt).
  final String? pinnedCertificate;
  final http.Client _http;

  /// Connects to [url] and returns the fingerprint of its certificate if
  /// the system does not trust it (self-signed): the app then asks the user.
  /// Returns null if the certificate is trusted or not HTTPS; throws
  /// [ApiError] if the server is not reachable.
  static Future<String?> untrustedCertificate(Uri url) =>
      platformUntrustedCertificate(url);

  static const _timeout = Duration(seconds: 20);

  /// The server shows a certificate other than the confirmed one.
  static String get tlsRejected => ClientTexts.tlsRejected;

  /// Language of the server's messages (`accept-language`); the server
  /// answers in German without it.
  static String? language;

  /// Version and platform of this app ("2.0.1 android", see
  /// [appVersionHeader]): the server administration shows which devices
  /// still need an update. Not sent by the web app, which the server serves.
  static String? appVersion;

  /// When this iPhone app stops opening (see [appProfileHeader]); the
  /// administration warns ahead of time.
  static String? profileExpires;

  /// Accepts user input like `homeassistant.local:8765` and returns a URL.
  static const _web = bool.fromEnvironment('dart.library.js_interop');

  static Uri normalizeUrl(String input) {
    var text = input.trim();
    if (!text.contains('://')) text = 'http://$text';
    var uri = Uri.parse(text);
    // "https://" alone would only fail deep in the connection (#498).
    if (uri.host.isEmpty) {
      throw const FormatException('The address has no host');
    }
    // A typed address without port means Famio's port; the web app gets
    // the full address of its own page.
    if (!uri.hasPort && uri.scheme == 'http' && !_web) {
      uri = uri.replace(port: 8765);
    }
    final path = uri.path.endsWith('/') ? uri.path : '${uri.path}/';
    return uri.replace(path: path, query: null, fragment: null);
  }

  Future<ServerInfo> health() async {
    final Map<String, Object?> json;
    try {
      json = await _send('GET', 'api/health');
    } on ApiError catch (e) {
      // Another web server in the house (a router, a NAS): a page instead
      // of JSON, or no such address at all. A Famio server that cannot be
      // reached through its proxy (502, 503 …) stays what it is (GRU-008).
      if ((e.code == 'invalid_response' && e.status < 500) || e.status == 404) {
        throw ApiError(e.status, 'not_famio', ClientTexts.notFamio);
      }
      rethrow;
    }
    if (json['name'] != 'famio') {
      throw ApiError(0, 'not_famio', ClientTexts.notFamio);
    }
    return ServerInfo(
      version: json['version'] as String,
      setupRequired: json['setupRequired'] as bool,
      setupCodeRequired: json['setupCodeRequired'] as bool? ?? false,
      singleSignOn: json['sso'] as String?,
    );
  }

  /// How the web app runs: `server` (inside Home Assistant, signed in by
  /// it), `client` (Home Assistant add-on connected to another Famio
  /// server) or `browser`; null for servers before 0.18.
  Future<String?> panelMode() async {
    try {
      return (await _send('GET', 'api/panel'))['mode'] as String?;
    } on ApiError catch (e) {
      if (e.status == 404) return null;
      rethrow;
    }
  }

  Future<LoginResult> setup({
    required String username,
    required String displayName,
    required String password,
    String? setupCode,
    String? device,
  }) => _login('api/auth/setup', {
    'username': username,
    'displayName': displayName,
    'password': password,
    'setupCode': ?setupCode,
    'device': device,
  });

  Future<LoginResult> login({
    required String username,
    required String password,
    String? device,
  }) => _login('api/auth/login', {
    'username': username,
    'password': password,
    'device': device,
  });

  /// Second step after [TwoFactorRequired]: the code from the
  /// authenticator app or a recovery code.
  Future<LoginResult> loginTwoFactor({
    required String challenge,
    required String code,
  }) => _login('api/auth/login/two-factor', {
    'challenge': challenge,
    'code': code,
  });

  Future<void> logout() => _send('POST', 'api/auth/logout');

  // --- passkeys (web app) -----------------------------------------------------

  /// `PublicKeyCredentialRequestOptions` (JSON, base64url) for signing in.
  Future<Map<String, Object?>> passkeyLoginOptions() =>
      _send('POST', 'api/auth/passkey/options');

  /// Signs in with the browser's answer to [passkeyLoginOptions].
  Future<LoginResult> loginWithPasskey(
    Map<String, Object?> credential, {
    String? device,
  }) =>
      _login('api/auth/passkey', {'credential': credential, 'device': device});

  Future<List<PasskeyEntry>> passkeys() async {
    final json = await _send('GET', 'api/me/passkeys');
    return [
      for (final p in (json['passkeys'] as List).cast<Map>())
        (
          id: p['id'] as String,
          name: p['name'] as String,
          createdAt: DateTime.parse(p['createdAt'] as String).toLocal(),
          lastUsed: switch (p['lastUsed']) {
            final String t => DateTime.parse(t).toLocal(),
            _ => null,
          },
        ),
    ];
  }

  /// `PublicKeyCredentialCreationOptions` (JSON, base64url) for a new
  /// passkey of this member; the server checks [password] first.
  Future<Map<String, Object?>> passkeyOptions({required String password}) =>
      _send('POST', 'api/me/passkeys/options', {'password': password});

  /// Stores the browser's answer to [passkeyOptions].
  Future<void> addPasskey({
    required Map<String, Object?> credential,
    required String name,
  }) => _send('POST', 'api/me/passkeys', {
    'credential': credential,
    'name': name,
  });

  Future<void> deletePasskey(String id) =>
      _send('DELETE', 'api/me/passkeys/${Uri.encodeComponent(id)}');

  // --- invitations -----------------------------------------------------------

  /// What [code] invites to (role, suggested name), without signing in.
  Future<InviteInfo> checkInvite(String code) async => InviteInfo.fromJson(
    await _send('POST', 'api/auth/invite/check', {'code': code}),
  );

  /// Joins the family with an invitation; the member chooses the login.
  Future<LoginResult> redeemInvite({
    required String code,
    required String username,
    required String password,
    String displayName = '',
    String? device,
  }) => _login('api/auth/invite', {
    'code': code,
    'username': username,
    'password': password,
    'displayName': displayName,
    'device': device,
  });

  /// Admins: a new invitation; [InviteInfo.code] is only known now.
  Future<InviteInfo> createInvite({
    required MemberRole role,
    String displayName = '',
  }) async => InviteInfo.fromJson(
    await _send('POST', 'api/admin/invites', {
      'role': role.name,
      'displayName': displayName,
    }),
  );

  Future<List<InviteInfo>> openInvites() async => [
    for (final i
        in (await _send('GET', 'api/admin/invites'))['invites'] as List? ??
            const [])
      InviteInfo.fromJson((i as Map).cast()),
  ];

  /// Admins: the server's backups (`enabled`, `lastAt`, `lastError`,
  /// `backups`: name, at, bytes).
  Future<Map<String, Object?>> backupStatus() =>
      _send('GET', 'api/admin/backups');

  /// Admins: a backup now.
  Future<void> backupNow() => _send('POST', 'api/admin/backups');

  /// Admins: what is still to set up (address, HTTPS, key, family, two
  /// factors, notifications, backups, holidays).
  /// Admins: leaves a setup step as it is, or shows it again.
  Future<void> ignoreSetupStep(String id, {required bool ignored}) =>
      _send('PUT', 'api/admin/setup/ignored', {'id': id, 'ignored': ignored});

  Future<List<SetupStep>> setupChecklist() async {
    final json = await _send('GET', 'api/admin/setup');
    return [
      for (final s in json['steps'] as List? ?? const [])
        SetupStep.fromJson((s as Map).cast()),
    ];
  }

  /// Admins: tries the newest backup (opens it with the data key, checks
  /// it is intact and complete); `ok`, `problems`, `notes`, counts.
  Future<Map<String, Object?>> checkBackup() =>
      _send('POST', 'api/admin/backups/check');

  /// Admins: starts a server with a copy of the newest backup and reads it
  /// as a new device would (#712); `ok`, `problems`, counts. Null on a
  /// server that cannot yet.
  Future<Map<String, Object?>?> rehearseRestore() async {
    try {
      return await _send(
        'POST',
        'api/admin/backups/rehearse',
        null,
        const Duration(minutes: 5),
      );
    } on ApiError catch (e) {
      if (e.status == 404 && e.code == 'invalid_response') return null;
      rethrow;
    }
  }

  Future<void> revokeInvite(String id) =>
      _send('DELETE', 'api/admin/invites/${Uri.encodeComponent(id)}');

  // --- care access (#316) ----------------------------------------------------

  /// Admins: a care access for a period, as an invitation. What it shares:
  /// [scope] (the server checks it is the admin's to share).
  Future<InviteInfo> createCare(
    CareScope scope, {
    String displayName = '',
    String? relation,
  }) async => InviteInfo.fromJson(
    await _send('POST', 'api/admin/care', {
      ...scope.toJson(),
      'displayName': displayName,
      'relation': ?relation,
    }),
  );

  /// Admins: the running care accesses.
  Future<List<CareAccessInfo>> careAccesses() async => [
    for (final c
        in (await _send('GET', 'api/admin/care'))['care'] as List? ?? const [])
      CareAccessInfo.fromJson((c as Map).cast()),
  ];

  /// Admins: the care access of [memberId] ends at [until] instead.
  Future<CareAccessInfo> moveCareEnd(String memberId, DateTime until) async =>
      CareAccessInfo.fromJson(
        await _send(
          'PATCH',
          'api/admin/care/${Uri.encodeComponent(memberId)}',
          {'until': until.toUtc().toIso8601String()},
        ),
      );

  /// Admins: ends the care access of [memberId] now; the account goes.
  Future<void> endCare(String memberId) =>
      _send('DELETE', 'api/admin/care/${Uri.encodeComponent(memberId)}');

  /// The carer's own sheet: what is shared with it.
  Future<CareSheet> careSheet() async =>
      CareSheet.fromJson(await _send('GET', 'api/me/care'));

  // --- two-factor ------------------------------------------------------------

  Future<TwoFactorStatus> twoFactorStatus() async =>
      TwoFactorStatus.fromJson(await _send('GET', 'api/me/two-factor'));

  /// Starts the setup: the secret and the `otpauth://` link for the QR code.
  Future<({String secret, String uri})> beginTotp({
    required String password,
  }) async {
    final json = await _send('POST', 'api/me/two-factor/totp', {
      'password': password,
    });
    return (secret: json['secret'] as String, uri: json['uri'] as String);
  }

  /// Activates two-factor login; returns the recovery codes (shown once).
  Future<List<String>> confirmTotp(String code) async {
    final json = await _send('POST', 'api/me/two-factor/totp/confirm', {
      'code': code,
    });
    return (json['recoveryCodes'] as List).cast();
  }

  Future<void> disableTotp({required String password, required String code}) =>
      _send('POST', 'api/me/two-factor/totp/disable', {
        'password': password,
        'code': code,
      });

  Future<List<String>> newRecoveryCodes(String code) async {
    final json = await _send('POST', 'api/me/two-factor/recovery-codes', {
      'code': code,
    });
    return (json['recoveryCodes'] as List).cast();
  }

  /// Confirms the second factor for this session.
  Future<void> verifyTwoFactor(String code) =>
      _send('POST', 'api/me/two-factor/verify', {'code': code});

  // --- single sign-on ----------------------------------------------------------

  /// Starts signing in ([link] false) or linking the own account in the
  /// browser.
  Future<SsoFlow> startSso({bool link = false, String? device}) async {
    final json = await _send('POST', 'api/auth/sso/start', {
      'mode': link ? 'link' : 'login',
      'device': device,
    });
    return SsoFlow(
      url: Uri.parse(json['url'] as String),
      flow: json['flow'] as String,
      secret: json['secret'] as String,
      code: json['code'] as String?,
    );
  }

  /// Null while the browser part is still open; the session once done (for
  /// linking: the own member, [LoginResult.token] empty).
  Future<LoginResult?> pollSso(SsoFlow flow) async {
    final json = await _send('POST', 'api/auth/sso/poll', {
      'flow': flow.flow,
      'secret': flow.secret,
    });
    if (json['status'] != 'done') return null;
    final result = LoginResult(
      token: json['token'] as String? ?? '',
      member: FamilyMember.fromJson((json['member'] as Map).cast()),
    );
    if (result.token.isNotEmpty) token = result.token;
    return result;
  }

  Future<void> unlinkSso() => _send('DELETE', 'api/me/sso');

  Future<FamilyMember> me() async =>
      FamilyMember.fromJson(await _send('GET', 'api/me'));

  /// Settings for all apps: `mapTileUrl` (null = OpenStreetMap).
  Future<Map<String, Object?>> config() => _send('GET', 'api/config');

  Future<List<FamilyMember>> members() async => (await family()).members;

  /// The members and, for adults, what the care accesses and open
  /// invitations to one share (#722); null from a server that does not tell.
  Future<({List<FamilyMember> members, List<CareAccessInfo>? care})>
  family() async {
    final json = await _send('GET', 'api/members');
    return (
      members: [
        for (final m in json['members'] as List)
          FamilyMember.fromJson((m as Map).cast()),
      ],
      care: switch (json['care']) {
        final List<Object?> list => [
          for (final c in list) CareAccessInfo.fromJson((c as Map).cast()),
        ],
        _ => null,
      },
    );
  }

  Future<FamilyMember> createMember({
    required String username,
    required String displayName,
    required String password,
    bool isAdmin = false,
    MemberRole role = MemberRole.adult,
  }) async => FamilyMember.fromJson(
    await _send('POST', 'api/members', {
      'username': username,
      'displayName': displayName,
      'password': password,
      'isAdmin': isAdmin,
      'role': role.name,
    }),
  );

  Future<void> deleteMember(String id) => _send('DELETE', 'api/members/$id');

  /// Deletes the signed-in account after a fresh password (and optional MFA)
  /// confirmation. Shared family entries remain available to the family.
  Future<void> deleteMyAccount({required String password, String? code}) =>
      _send('DELETE', 'api/me', {'password': password, 'code': ?code});

  /// Returns how many calendar apps lost their password with it (0 also
  /// with older servers, which do not say).
  Future<int> changePassword({
    required String currentPassword,
    required String newPassword,
  }) async =>
      (await _send('PUT', 'api/me/password', {
            'currentPassword': currentPassword,
            'newPassword': newPassword,
          }))['appPasswords']
          as int? ??
      0;

  /// Changes the own display name, color and/or birthday ([clearBirthday]
  /// removes it).
  Future<FamilyMember> updateMe({
    String? displayName,
    int? color,
    Birthday? birthday,
    bool clearBirthday = false,
  }) async => FamilyMember.fromJson(
    await _send('PATCH', 'api/me', {
      'displayName': ?displayName,
      'color': ?color,
      if (birthday != null || clearBirthday) 'birthday': birthday?.toString(),
    }),
  );

  /// Devices the own account is signed in on.
  Future<List<DeviceSession>> mySessions() async {
    final json = await _send('GET', 'api/me/sessions');
    return [
      for (final s in json['sessions'] as List)
        DeviceSession.fromJson((s as Map).cast()),
    ];
  }

  /// Signs one of the own sessions out. A phone's location session needs
  /// the parents' [code] when one is set (#594).
  Future<void> deleteMySession(String sessionId, {String? code}) => _send(
    'DELETE',
    'api/me/sessions/$sessionId',
    code == null ? null : {'code': code},
  );

  /// Approves one new device of the current account for five minutes.
  Future<DevicePairing> createDevicePairing() async =>
      DevicePairing.fromJson(await _send('POST', 'api/me/device-pairings'));

  /// Signs in with a one-time approval created on another signed-in device.
  Future<LoginResult> redeemDevicePairing({
    required String secret,
    String? device,
  }) => _login('api/auth/device-pair', {'secret': secret, 'device': device});

  // --- server administration (admins only) ---------------------------------

  Future<ServerOverview> adminOverview() async =>
      ServerOverview.fromJson(await _send('GET', 'api/admin/overview'));

  /// Keys with a null value reset that setting to the server default.
  Future<ServerOverview> updateServerSettings(
    Map<String, Object?> changes,
  ) async => ServerOverview.fromJson(
    await _send('PATCH', 'api/admin/settings', changes),
  );

  /// Sets all server settings back to their defaults.
  Future<ServerOverview> resetServerSettings() async =>
      ServerOverview.fromJson(await _send('POST', 'api/admin/settings/reset'));

  /// Deletes all of the family's data on the server (see the server's
  /// `/api/admin/wipe`). [confirm] must be "LÖSCHEN". Returns how many
  /// records, files and members were removed.
  Future<({int records, int files, int members})> wipeServerData({
    required String password,
    required String confirm,
    bool removeMembers = false,
  }) async {
    final json = await _send('POST', 'api/admin/wipe', {
      'password': password,
      'confirm': confirm,
      'removeMembers': removeMembers,
    });
    return (
      records: (json['records'] as num?)?.toInt() ?? 0,
      files: (json['files'] as num?)?.toInt() ?? 0,
      members: (json['members'] as num?)?.toInt() ?? 0,
    );
  }

  /// Calendars shared with member [id] and which an admin switched off.
  Future<List<MemberCalendar>> memberCalendars(String id) async =>
      _memberCalendars(await _send('GET', 'api/admin/users/$id/calendars'));

  /// Switches the calendars [hidden] off for member [id].
  Future<List<MemberCalendar>> setMemberCalendars(
    String id,
    Iterable<String> hidden,
  ) async => _memberCalendars(
    await _send('PUT', 'api/admin/users/$id/calendars', {
      'hidden': [...hidden],
    }),
  );

  static List<MemberCalendar> _memberCalendars(Map<String, Object?> json) => [
    for (final c in json['calendars'] as List? ?? const [])
      MemberCalendar.fromJson((c as Map).cast()),
  ];

  Future<List<AdminUser>> adminUsers() async {
    final json = await _send('GET', 'api/admin/users');
    return [
      for (final u in json['users'] as List)
        AdminUser.fromJson((u as Map).cast()),
    ];
  }

  Future<FamilyMember> updateUser(
    String id, {
    String? username,
    String? displayName,
    bool? isAdmin,
    int? color,
    Birthday? birthday,
    bool clearBirthday = false,
    MemberRole? role,
    ServiceAccess? serviceAccess,
    String? password,

    /// How the family calls the member („Oma“); '' removes it.
    String? relation,
  }) async => FamilyMember.fromJson(
    await _send('PATCH', 'api/admin/users/$id', {
      'relation': ?relation,
      'password': ?password,
      'username': ?username,
      'displayName': ?displayName,
      'isAdmin': ?isAdmin,
      'color': ?color,
      'role': ?role?.name,
      'serviceAccess': ?serviceAccess?.name,
      if (birthday != null || clearBirthday) 'birthday': birthday?.toString(),
    }),
  );

  /// Returns how many devices were signed out.
  Future<int> resetPassword(
    String id,
    String password, {
    bool signOut = true,
  }) async {
    final json = await _send('PUT', 'api/admin/users/$id/password', {
      'password': password,
      'signOut': signOut,
    });
    return json['signedOut'] as int? ?? 0;
  }

  /// Signs a member out on one device, or on all (except this one).
  /// Switches off two-factor login of member [id] (lost phone).
  /// [password] is the admin's own, needed for their own account only.
  Future<void> resetTwoFactor(String id, {String? password}) => _send(
    'DELETE',
    'api/admin/users/$id/two-factor',
    password == null ? null : {'password': password},
  );

  /// Whether this account has a password to confirm things with.
  Future<bool> hasPassword() async =>
      (await _send('GET', 'api/me'))['hasPassword'] == true;

  Future<void> unlinkUserSso(String id) =>
      _send('DELETE', 'api/admin/users/$id/sso');

  /// The single sign-on provider (without its secret) and the address to
  /// register there as redirect URI.
  Future<Map<String, Object?>> ssoConfig() => _send('GET', 'api/admin/sso');

  /// An empty [clientSecret] keeps the stored one.
  Future<Map<String, Object?>> saveSsoConfig({
    required String issuer,
    required String clientId,
    required String clientSecret,
    required String label,
    required bool matchUsername,
  }) => _send('PUT', 'api/admin/sso', {
    'issuer': issuer,
    'clientId': clientId,
    'clientSecret': clientSecret,
    'label': label,
    'matchUsername': matchUsername,
  });

  Future<void> deleteSsoConfig() => _send('DELETE', 'api/admin/sso');

  /// The Paperless-ngx connection (without its token) and the last sync.
  Future<Map<String, Object?>> paperless() =>
      _send('GET', 'api/admin/paperless');

  /// Connects and syncs; an empty [token] keeps the stored one. [dueField]
  /// names a date field whose value becomes the expiry (empty: none).
  Future<Map<String, Object?>> savePaperless({
    required String url,
    required String token,
    required String tag,
    required List<String> memberIds,
    String dueField = '',
  }) => _send('PUT', 'api/admin/paperless', {
    'url': url,
    'token': token,
    'tag': tag,
    'memberIds': memberIds,
    'dueField': dueField,
  });

  Future<Map<String, Object?>> deletePaperless() =>
      _send('DELETE', 'api/admin/paperless');

  Future<Map<String, Object?>> syncPaperless() =>
      _send('POST', 'api/admin/paperless/sync');

  /// The family's e-mail inbox: the mailbox (never its password, only
  /// `passwordSet`), the approved senders and the last check.
  Future<Map<String, Object?>> mailInbox() => _send('GET', 'api/admin/mail');

  /// Saves the mailbox and checks it in the background; an empty
  /// [password] keeps the stored one (only for the same server, port,
  /// encryption and user name). [senders]: `{address, memberId}`.
  /// [authservId]: the mail server whose sender checks count ('' for the
  /// topmost one).
  Future<Map<String, Object?>> saveMailInbox({
    required bool enabled,
    required String host,
    required int port,
    required String security,
    required String username,
    required String password,
    required String folder,
    required String address,
    required List<Map<String, Object?>> senders,
    String authservId = '',
  }) => _send('PUT', 'api/admin/mail', {
    'enabled': enabled,
    'host': host,
    'port': port,
    'security': security,
    'username': username,
    'password': password,
    'folder': folder,
    'address': address,
    'senders': senders,
    'authservId': authservId,
  });

  Future<Map<String, Object?>> deleteMailInbox() =>
      _send('DELETE', 'api/admin/mail');

  /// Checks the mailbox now and answers with the result. The server
  /// answers after two minutes at the latest ("running": the check goes
  /// on), within this request's time limit.
  Future<Map<String, Object?>> checkMailInbox() =>
      _send('POST', 'api/admin/mail/check', null, const Duration(minutes: 3));

  /// The PhotoVault connection (without token or passwords), its options
  /// and the last sync.
  Future<Map<String, Object?>> photoVault() =>
      _send('GET', 'api/admin/photovault');

  /// Signs the server in to PhotoVault: [url], [name] and [password], then
  /// [vorgang] and [code] if the answer is `{step: 'totp', vorgang}`.
  Future<Map<String, Object?>> connectPhotoVault({
    String? url,
    String? name,
    String? password,
    String? vorgang,
    String? code,
  }) => _send('POST', 'api/admin/photovault/connect', {
    'url': ?url,
    'name': ?name,
    'password': ?password,
    'vorgang': ?vorgang,
    'code': ?code,
  });

  /// Saves the options (`memories`, `albumId`, `shareUrl`,
  /// `sharePassword`, `birthdays`, `memberIds`) and syncs.
  Future<Map<String, Object?>> savePhotoVault(Map<String, Object?> options) =>
      _send('PUT', 'api/admin/photovault', options);

  Future<Map<String, Object?>> deletePhotoVault() =>
      _send('DELETE', 'api/admin/photovault');

  Future<Map<String, Object?>> syncPhotoVault() =>
      _send('POST', 'api/admin/photovault/sync');

  /// PhotoVault's albums: `{id, name, count}`.
  Future<List<Map<String, Object?>>> photoVaultAlbums() async => [
    for (final a
        in (await _send('GET', 'api/admin/photovault/albums'))['albums']
                as List? ??
            const [])
      (a as Map).cast<String, Object?>(),
  ];

  /// Reads a calendar file (`.ics`) on the server without saving anything:
  /// the events to show, and what cannot be taken over.
  /// A web page read by the server (the web app may not fetch other sites
  /// itself): its final address and HTML.
  Future<({Uri url, String html})> fetchWebPage(Uri url) async {
    final page = await _send('POST', 'api/web/page', {
      'url': url.toString(),
    }, const Duration(seconds: 60));
    return (
      url: Uri.parse(page['url'] as String? ?? url.toString()),
      html: page['html'] as String? ?? '',
    );
  }

  /// Lets the server keep the picture at [url] as an upload.
  Future<FileRef> importWebImage(Uri url) async {
    final file = await _send('POST', 'api/web/image', {
      'url': url.toString(),
    }, const Duration(seconds: 60));
    return FileRef.fromJson(file)!;
  }

  Future<IcsFilePreview> readIcsFile(String ics) async =>
      IcsFilePreview.fromJson(
        await _send('POST', 'api/calendar/ics-file', {
          'ics': ics,
        }, const Duration(minutes: 2)),
      );

  // --- app updates through the server --------------------------------------

  /// Whether the server hands out app packages, and which (admins).
  Future<Map<String, Object?>> appUpdates() =>
      _send('GET', 'api/admin/app-updates');

  /// Switches the distribution on (fetching the packages, which takes a
  /// while) or off.
  Future<Map<String, Object?>> saveAppUpdates({required bool enabled}) => _send(
    'PUT',
    'api/admin/app-updates',
    {'enabled': enabled},
    const Duration(minutes: 10),
  );

  Future<Map<String, Object?>> refreshAppUpdates() => _send(
    'POST',
    'api/admin/app-updates/refresh',
    null,
    const Duration(minutes: 10),
  );

  /// The package the server offers for [platform], or null.
  Future<AppUpdateOffer?> appUpdate(AppPlatform platform) async {
    try {
      return AppUpdateOffer.fromJson(
        await _send('GET', 'api/app-update?platform=${platform.name}'),
      );
    } on ApiError catch (e) {
      if (e.status == 404) return null;
      rethrow;
    }
  }

  /// The package's bytes as they arrive, with the total size if known.
  Future<(int?, Stream<List<int>>)> downloadAppUpdate(
    AppPlatform platform,
  ) async {
    final request = http.Request(
      'GET',
      baseUrl.resolve('api/app-update/download?platform=${platform.name}'),
    )..headers.addAll(authHeaders);
    final http.StreamedResponse response;
    try {
      response = await _http.send(request).timeout(_timeout);
    } on ApiError {
      rethrow;
    } catch (e) {
      throw ApiError(0, 'network', ClientTexts.unreachable(e));
    }
    if (response.statusCode != 200) {
      _decode(await http.Response.fromStream(response));
    }
    return (response.contentLength, response.stream);
  }

  Future<void> signOutUser(String id, {String? sessionId}) => _send(
    'DELETE',
    sessionId == null
        ? 'api/admin/users/$id/sessions'
        : 'api/admin/users/$id/sessions/$sessionId',
  );

  /// The member's calendar feeds and the server's public base URL, if one
  /// is configured (needed for Google Calendar).
  Future<(List<CalendarFeed>, Uri? publicUrl)> calendarFeeds() async {
    final json = await _send('GET', 'api/calendar/feeds');
    final public = json['publicUrl'] as String?;
    return (
      [
        for (final f in json['feeds'] as List)
          CalendarFeed.fromJson((f as Map).cast()),
      ],
      // Taken as configured: behind a proxy there is no default port.
      public == null
          ? null
          : Uri.parse(public.endsWith('/') ? public : '$public/'),
    );
  }

  Future<CalendarFeed> createCalendarFeed({
    required String name,
    required FeedScope scope,
    required String password,
    bool hideDetails = false,
  }) async => CalendarFeed.fromJson(
    await _send('POST', 'api/calendar/feeds', {
      'password': password,
      'name': name,
      'scope': scope.name,
      'hideDetails': hideDetails,
    }),
  );

  Future<void> deleteCalendarFeed(String id) =>
      _send('DELETE', 'api/calendar/feeds/$id');

  /// Asks the server to import a subscription now; returns the new status.
  Future<SubscriptionStatus> refreshSubscription(String id) async {
    final json = await _send('POST', 'api/calendar/subscriptions/$id/refresh');
    return SubscriptionStatus.fromRecord(
      SyncRecord(
        collection: Collections.calendarSyncStatus,
        id: id,
        data: json,
        updatedAt: 0,
      ),
    );
  }

  // --- CalDAV ---------------------------------------------------------------

  /// Passwords of calendar apps connected to Famio's CalDAV server.
  // --- push notifications (ntfy) ------------------------------------------

  Future<List<PushTarget>> pushTargets() async {
    final json = await _send('GET', 'api/me/push');
    return [
      for (final t in json['targets'] as List)
        PushTarget.fromJson((t as Map).cast()),
    ];
  }

  /// Adds a device; the server sends a test message right away (see
  /// [PushTarget.lastError]).
  Future<PushTarget> addPushTarget({
    required String name,
    required String url,
    required String password,
    String? token,
    bool details = false,
  }) async => PushTarget.fromJson(
    await _send('POST', 'api/me/push', {
      'password': password,
      'name': name,
      'url': url,
      'token': ?token,
      'details': details,
    }),
  );

  Future<void> deletePushTarget(String id) =>
      _send('DELETE', 'api/me/push/$id');

  /// Returns the error, or null if the test message went out.
  Future<String?> testPushTarget(String id) async =>
      (await _send('POST', 'api/me/push/$id/test'))['error'] as String?;

  // --- Web Push (the web app) -------------------------------------------------

  /// The server's VAPID key (the browser's `applicationServerKey`) and how
  /// many browsers of this member get notices.
  Future<({String publicKey, int browsers})> webPush() async {
    final json = await _send('GET', 'api/me/web-push');
    return (
      publicKey: json['publicKey'] as String,
      browsers: (json['subscriptions'] as List).length,
    );
  }

  /// Hands the browser's subscription to the server; with [test] it sends
  /// a test message and returns its error, if any.
  Future<String?> subscribeWebPush({
    required String endpoint,
    required String p256dh,
    required String auth,
    required String device,
    bool test = false,
  }) async =>
      (await _send('POST', 'api/me/web-push', {
            'endpoint': endpoint,
            'keys': {'p256dh': p256dh, 'auth': auth},
            'device': device,
            'test': test,
          }))['lastError']
          as String?;

  Future<void> unsubscribeWebPush(String endpoint) =>
      _send('POST', 'api/me/web-push/unsubscribe', {'endpoint': endpoint});

  Future<List<AppPassword>> appPasswords() async {
    final json = await _send('GET', 'api/me/app-passwords');
    return [
      for (final p in json['passwords'] as List)
        AppPassword.fromJson((p as Map).cast()),
    ];
  }

  /// Creates an app password; the secret is only shown this once.
  Future<(AppPassword, String secret)> createAppPassword({
    required String name,
    required String password,
    bool includeConfidential = false,
  }) async {
    final json = await _send('POST', 'api/me/app-passwords', {
      'password': password,
      'name': name,
      'includeConfidential': includeConfidential,
    });
    return (
      AppPassword.fromJson((json['password'] as Map).cast()),
      json['secret'] as String,
    );
  }

  /// A configuration profile that connects Apple Calendar to Famio (with a
  /// new app password) for devices reaching the server at [url].
  Future<({String fileName, String profile})> appleProfile({
    required Uri url,
    required String password,
    String? name,
  }) async {
    final json = await _send('POST', 'api/me/apple-profile', {
      'password': password,
      'url': url.toString(),
      'name': ?name,
    });
    return (
      fileName: json['fileName'] as String,
      profile: json['profile'] as String,
    );
  }

  Future<void> deleteAppPassword(String id) =>
      _send('DELETE', 'api/me/app-passwords/$id');

  /// Calendars the server finds with these credentials (e.g. iCloud).
  Future<List<CalDavCalendarInfo>> discoverCalDav({
    required String url,
    required String username,
    required String password,
  }) async {
    final json = await _send('POST', 'api/calendar/caldav/discover', {
      'url': url,
      'username': username,
      'password': password,
    }, _slow);
    return [
      for (final c in json['calendars'] as List)
        CalDavCalendarInfo.fromJson((c as Map).cast()),
    ];
  }

  /// Hands the code from Google's login page to the server; returns a
  /// one-time grant id, the account's e-mail and its calendars.
  Future<(String grant, String? email, List<CalDavCalendarInfo>)>
  connectGoogle({
    required String clientId,
    required String clientSecret,
    required GoogleLoginResult login,
  }) async {
    final json = await _send('POST', 'api/calendar/google/connect', {
      'clientId': clientId,
      'clientSecret': clientSecret,
      'code': login.code,
      'codeVerifier': login.codeVerifier,
      'redirectUri': login.redirectUri,
    }, _slow);
    return (
      json['grant'] as String,
      json['email'] as String?,
      [
        for (final c in json['calendars'] as List)
          CalDavCalendarInfo.fromJson((c as Map).cast()),
      ],
    );
  }

  Future<List<CalDavAccount>> calDavAccounts() async {
    final json = await _send('GET', 'api/calendar/caldav');
    return [
      for (final a in json['accounts'] as List)
        CalDavAccount.fromJson((a as Map).cast()),
    ];
  }

  /// Connects a calendar and runs the first sync.
  Future<CalDavAccount> createCalDavAccount({
    String serverUrl = '',
    String username = '',
    String password = '',
    required CalDavCalendarInfo calendar,
    bool onlyMine = false,
    CalendarSharing sharing = const CalendarSharing.family(),
    String? googleGrant,
  }) async => CalDavAccount.fromJson(
    await _send('POST', 'api/calendar/caldav', {
      'name': calendar.name,
      'serverUrl': serverUrl,
      'username': username,
      'password': password,
      'calendarUrl': calendar.url,
      'calendarName': calendar.name,
      'onlyMine': onlyMine,
      'sharedWith': sharing.toJson(),
      // Older servers only know "just me".
      'privateImport': sharing.private,
      'googleGrant': ?googleGrant,
    }, _slow),
  );

  Future<CalDavAccount> updateCalDavAccount(
    String id, {
    String? password,
    bool? onlyMine,
    CalendarSharing? sharing,
  }) async => CalDavAccount.fromJson(
    await _send('PATCH', 'api/calendar/caldav/$id', {
      'password': ?password,
      'onlyMine': ?onlyMine,
      if (sharing != null) ...{
        'sharedWith': sharing.toJson(),
        'privateImport': sharing.private,
      },
    }, _slow),
  );

  Future<void> deleteCalDavAccount(String id) =>
      _send('DELETE', 'api/calendar/caldav/$id', null, _slow);

  Future<CalDavAccount> syncCalDavAccount(String id) async =>
      CalDavAccount.fromJson(
        await _send('POST', 'api/calendar/caldav/$id/sync', null, _slow),
      );

  // --- lists in other apps --------------------------------------------------

  Future<List<ListAccount>> listAccounts() async {
    final json = await _send('GET', 'api/lists/accounts');
    return [
      for (final a in json['accounts'] as List)
        ListAccount.fromJson((a as Map).cast()),
    ];
  }

  /// Signs in to Bring!; the server keeps a token, not the password.
  Future<ListAccount> connectBring({
    required String email,
    required String password,
  }) async => ListAccount.fromJson(
    await _send('POST', 'api/lists/bring', {
      'email': email,
      'password': password,
    }, _slow),
  );

  /// First step of signing in to Microsoft To Do with the family's own
  /// app registration ([clientId]).
  Future<DeviceLogin> startMicrosoftLogin(String clientId) async =>
      DeviceLogin.fromJson(
        await _send('POST', 'api/lists/microsoft', {
          'clientId': clientId,
        }, _slow),
      );

  /// Null while the member has not confirmed yet.
  Future<ListAccount?> pollMicrosoftLogin(String flow) async {
    final json = await _send('POST', 'api/lists/microsoft/poll', {
      'flow': flow,
    }, _slow);
    return json['status'] == 'done'
        ? ListAccount.fromJson((json['account'] as Map).cast())
        : null;
  }

  Future<List<RemoteListInfo>> remoteLists(String accountId) async {
    final json = await _send(
      'GET',
      'api/lists/accounts/$accountId/remote',
      null,
      _slow,
    );
    return [
      for (final l in json['lists'] as List)
        RemoteListInfo.fromJson((l as Map).cast()),
    ];
  }

  /// Sets which Famio list goes with which list there and syncs.
  Future<ListAccount> setListLinks(
    String accountId,
    List<ListLink> links,
  ) async => ListAccount.fromJson(
    (await _send('PUT', 'api/lists/accounts/$accountId/links', {
          'links': [for (final l in links) l.toJson()],
        }, _slow))['account']
        as Map<String, Object?>,
  );

  Future<ListAccount> syncListAccount(String accountId) async =>
      ListAccount.fromJson(
        (await _send(
              'POST',
              'api/lists/accounts/$accountId/sync',
              null,
              _slow,
            ))['account']
            as Map<String, Object?>,
      );

  Future<void> disconnectListAccount(String accountId) =>
      _send('DELETE', 'api/lists/accounts/$accountId', null, _slow);

  // --- location -------------------------------------------------------------

  /// A token that can only report positions, for a phone's background
  /// service.
  // --- Famio's own push ------------------------------------------------------

  /// Notifications after [after] (null: only the current position). With
  /// [wait] the server holds the request until one arrives.
  Future<NoticeBatch> notices({
    int? after,
    Duration wait = Duration.zero,
  }) async => NoticeBatch.fromJson(
    await _send(
      'GET',
      after == null
          ? 'api/notifications'
          : 'api/notifications?after=$after&wait=${wait.inSeconds}',
      null,
      wait + _timeout,
    ),
  );

  /// A token for a phone's background service that can only fetch
  /// notifications.
  Future<String> noticeDeviceToken(String device) async =>
      (await _send('POST', 'api/notifications/device-token', {
            'device': device,
          }))['token']
          as String;

  /// Claims the phone's notification [token] for this app session (#718).
  /// False if the server does not know it (any more): the service needs a
  /// new one. Older servers, which do not know the question, count as yes.
  Future<bool> linkNoticeToken(String token) async {
    try {
      await _send('POST', 'api/notifications/device-token/link', {
        'token': token,
      });
      return true;
    } on ApiError catch (e) {
      if (e.status == 404) return e.code != 'unknown_token';
      rethrow;
    }
  }

  Future<void> testNotice() => _send('POST', 'api/notifications/test');

  /// What a notification's link from ntfy opens (see [NoticeLink]); null
  /// when the server no longer knows it (or it was for someone else).
  /// Older servers send their links with the target itself.
  Future<NoticeTarget?> noticeTarget(String key) async {
    try {
      final found = await _send(
        'GET',
        'api/notifications/link/${Uri.encodeComponent(key)}',
      );
      return NoticeTarget.decode(found['target'] as String?);
    } on ApiError catch (e) {
      if (e.status == 404) return null;
      rethrow;
    }
  }

  /// Raises an emergency (or updates the open one); returns its id.
  Future<String> raiseSos({
    double? latitude,
    double? longitude,
    double? accuracy,
    int? battery,
  }) async =>
      (await _send('POST', 'api/sos', {
            'latitude': ?latitude,
            'longitude': ?longitude,
            'accuracy': ?accuracy,
            'battery': ?battery,
          }))['id']
          as String;

  /// A token for the phone's background service that can only send
  /// emergency positions.
  Future<String> sosDeviceToken(String device) async =>
      (await _send('POST', 'api/sos/device-token', {'device': device}))['token']
          as String;

  Future<void> sosPosition(
    String id, {
    required double latitude,
    required double longitude,
    double? accuracy,
    int? battery,
  }) => _send('POST', 'api/sos/${Uri.encodeComponent(id)}/position', {
    'latitude': latitude,
    'longitude': longitude,
    'accuracy': ?accuracy,
    'battery': ?battery,
  });

  /// Tells the adults where this member is and how it is going.
  Future<void> checkIn(String note, {double? latitude, double? longitude}) =>
      _send('POST', 'api/checkin', {
        'note': note,
        'latitude': ?latitude,
        'longitude': ?longitude,
      });

  /// Asks [memberId] to check in (adults only).
  Future<void> requestCheckIn(String memberId) => _send(
    'POST',
    'api/members/${Uri.encodeComponent(memberId)}/checkin-request',
  );

  /// Adults: whose phone gets alarms and rings.
  Future<Map<String, Reachability>> reachability() async => {
    for (final e in (await _send('GET', 'api/members/reachability')).entries)
      if (e.value is Map)
        e.key: Reachability.fromJson((e.value! as Map).cast()),
  };

  /// Lets [memberId]'s phone ring loudly (adults only, once a minute).
  Future<void> ringMember(String memberId) =>
      _send('POST', 'api/members/${Uri.encodeComponent(memberId)}/ring');

  Future<void> sosComing(String id) =>
      _send('POST', 'api/sos/${Uri.encodeComponent(id)}/coming');

  Future<void> sosResolve(String id) =>
      _send('POST', 'api/sos/${Uri.encodeComponent(id)}/resolve');

  Future<QuietHours> quietHours() async =>
      QuietHours.fromJson(await _send('GET', 'api/me/quiet-hours'));

  Future<QuietHours> setQuietHours(QuietHours quiet) async =>
      QuietHours.fromJson(
        await _send('PUT', 'api/me/quiet-hours', quiet.toJson()),
      );

  /// The kinds of notifications the member switched off (#344).
  Future<NoticeChoices> noticeChoices() async =>
      NoticeChoices.fromJson(await _send('GET', 'api/me/notice-kinds'));

  Future<NoticeChoices> setNoticeChoices(NoticeChoices choices) async =>
      NoticeChoices.fromJson(
        await _send('PUT', 'api/me/notice-kinds', choices.toJson()),
      );

  Future<String> locationDeviceToken(String device) async =>
      (await _send('POST', 'api/location/device-token', {
            'device': device,
          }))['token']
          as String;

  /// Claims the phone's location [token] for this app session (#610): a
  /// new password changed with this session keeps it then. Older servers
  /// answer 404.
  Future<void> linkLocationToken(String token) =>
      _send('POST', 'api/location/device-token/link', {'token': token});

  Future<LocationReportResult> reportLocation(
    List<LocationFix> fixes, {
    SharingState state = SharingState.active,
    String? device,
  }) async => LocationReportResult.fromJson(
    await _send('POST', 'api/location/report', {
      'fixes': [for (final f in fixes) f.toJson()],
      'state': state.name,
      'device': ?device,
    }),
  );

  /// Pauses location sharing of [memberId] (default: yourself); needs the
  /// parents' code. [duration] null pauses until resumed.
  Future<void> pauseLocation({
    required String code,
    String? memberId,
    Duration? duration,
  }) => _send('POST', 'api/location/pause', {
    'code': code,
    'memberId': ?memberId,
    'minutes': ?duration?.inMinutes,
  });

  /// Checks the parents' code before sharing ends on this phone (signing
  /// out there); pauses nobody (#587). Servers before 2.0.60 answer 404.
  Future<void> checkLocationCode(String code) =>
      _send('POST', 'api/location/code', {'code': code});

  Future<void> resumeLocation({String? memberId}) =>
      _send('POST', 'api/location/resume', {'memberId': ?memberId});

  Future<LocationSchedule?> locationSchedule({String? memberId}) async {
    final json = await _send(
      'GET',
      Uri(
        path: 'api/location/schedule',
        queryParameters: {'member': ?memberId},
      ).toString(),
    );
    final schedule = json['schedule'];
    return schedule is Map ? LocationSchedule.fromJson(schedule.cast()) : null;
  }

  Future<LocationSchedule?> setLocationSchedule({
    required String code,
    LocationSchedule? schedule,
    String? memberId,
  }) async {
    final json = await _send('PUT', 'api/location/schedule', {
      'code': code,
      'memberId': ?memberId,
      'schedule': ?schedule?.toJson(),
    });
    final result = json['schedule'];
    return result is Map ? LocationSchedule.fromJson(result.cast()) : null;
  }

  Future<List<LocationFix>> locationHistory({
    String? memberId,
    required DateTime from,
    required DateTime to,
  }) async {
    final json = await _send(
      'GET',
      Uri(
        path: 'api/location/history',
        queryParameters: {
          'member': ?memberId,
          'from': from.toUtc().toIso8601String(),
          'to': to.toUtc().toIso8601String(),
        },
      ).toString(),
    );
    return [
      for (final p in json['points'] as List)
        LocationFix.fromJson((p as Map).cast()),
    ];
  }

  /// Sets (or with null removes) the parents' code for pausing sharing.
  Future<void> setLocationCode(String? code) =>
      _send('PUT', 'api/admin/location-code', {'code': code});

  /// Talking to other calendar servers can take a while.
  static const _slow = Duration(seconds: 120);

  Future<SyncResponse> sync(SyncRequest request) async =>
      SyncResponse.fromJson(await _send('POST', 'api/sync', request.toJson()));

  Future<({List<TrashEntry> items, int? next})> trash({int? before}) async {
    final result = await _send(
      'GET',
      Uri(
        path: 'api/trash',
        queryParameters: {if (before != null) 'before': '$before'},
      ).toString(),
    );
    return (
      items: [
        for (final item in result['items'] as List)
          TrashEntry.fromJson((item as Map).cast()),
      ],
      next: result['next'] as int?,
    );
  }

  Future<void> restoreTrash(String id) =>
      _send('POST', 'api/trash/$id/restore');

  Future<FileRef> uploadFile({
    required List<int> bytes,
    required String name,
    required String mime,
  }) => _uploadFile(bytes: bytes, name: name, mime: mime);

  Future<List<int>> downloadFile(String id, {int? thumb}) =>
      _downloadFile(id, thumb: thumb);

  /// Bounded streaming path for native files; [downloadFile] is the memory
  /// path for previews and browser downloads. [expectedBytes] null: the
  /// length is not known beforehand (then [maxBytes] bounds the transfer).
  Future<void> downloadFileToSink(
    StreamSink<List<int>> sink,
    String id, {
    required int? expectedBytes,
    int? maxBytes,
    void Function(int?)? onLength,
    TransferCancellation? cancellation,
  }) => _downloadFileToSink(
    sink,
    id,
    expectedBytes: expectedBytes,
    maxBytes: maxBytes,
    onLength: onLength,
    cancellation: cancellation,
  );

  Future<FileRef> uploadFileStream({
    required Stream<List<int>> stream,
    required String name,
    required String mime,
    required int maxBytes,
    int? length,
    TransferCancellation? cancellation,
  }) => _uploadFileStream(
    stream: stream,
    name: name,
    mime: mime,
    maxBytes: maxBytes,
    length: length,
    cancellation: cancellation,
  );

  Future<List<int>> exportData({
    required String password,
    bool family = false,
    TransferCancellation? cancellation,
    void Function(int, int?)? onProgress,
    int maxBytes = 64 * 1024 * 1024,
  }) => _exportData(
    password: password,
    family: family,
    cancellation: cancellation,
    onProgress: onProgress,
    maxBytes: maxBytes,
  );

  Future<void> exportDataToSink(
    StreamSink<List<int>> sink, {
    required String password,
    bool family = false,
    TransferCancellation? cancellation,
    void Function(int, int?)? onProgress,
    int maxBytes = 16 * 1024 * 1024 * 1024,
  }) => _exportDataToSink(
    sink,
    password: password,
    family: family,
    cancellation: cancellation,
    onProgress: onProgress,
    maxBytes: maxBytes,
  );

  Uri fileUrl(String id, {int? thumb}) => baseUrl
      .resolve('api/files/$id')
      .replace(queryParameters: {if (thumb != null) 'thumb': '$thumb'});

  Map<String, String> get authHeaders => {
    if (token != null) 'authorization': 'Bearer $token',
    'accept-language': ?language,
    appVersionHeader: ?appVersion,
    appProfileHeader: ?profileExpires,
  };

  /// WebSocket URL for change notifications; authenticate with
  /// [authHeaders] (never put the token into the URL, it gets logged).
  Uri get webSocketUrl => baseUrl
      .resolve('api/ws')
      .replace(scheme: baseUrl.scheme == 'https' ? 'wss' : 'ws');

  /// Where to open the WebSocket. Browsers cannot send the token as a
  /// header, so they put a one-time ticket into the URL (behind Home
  /// Assistant there is no token: its proxy signs in).
  Future<Uri> webSocketConnectUrl() async {
    if (!_web || token == null) return webSocketUrl;
    final json = await _send('POST', 'api/ws/ticket', const {});
    return webSocketUrl.replace(
      queryParameters: {'ticket': json['ticket'] as String},
    );
  }

  /// How well the connection to [url] is protected.
  static TransportSecurity transportSecurity(Uri url) {
    if (url.scheme == 'https') return TransportSecurity.encrypted;
    final host = url.host.toLowerCase();
    final ip = _ipBytes(host);
    final local = ip != null
        ? _isLocalIp(ip)
        : host == 'localhost' ||
              _homeNetworkSuffixes.any(
                (s) => host.endsWith(s) || host == s.substring(1),
              ) ||
              !host.contains('.');
    return local ? TransportSecurity.localNetwork : TransportSecurity.insecure;
  }

  /// Name endings that exist only inside a home network: mDNS, the ones
  /// routers hand out (FRITZ!Box, many others) and the reserved ones. No
  /// public DNS answers for them, so plain HTTP never leaves the house
  /// (#498). Not ".box" alone: that is a public top-level domain.
  static const _homeNetworkSuffixes = [
    '.local',
    '.lan',
    '.home.arpa',
    '.home',
    '.internal',
    '.localdomain',
    '.fritz.box',
  ];

  /// The bytes of an IPv4 or IPv6 address, or null for a host name.
  static List<int>? _ipBytes(String host) {
    final bare = host.startsWith('[') && host.endsWith(']')
        ? host.substring(1, host.length - 1)
        : host;
    try {
      return Uri.parseIPv4Address(bare);
    } on FormatException {
      try {
        return Uri.parseIPv6Address(bare);
      } on FormatException {
        return null;
      }
    }
  }

  /// Loopback, link-local and private ranges.
  static bool _isLocalIp(List<int> b) {
    if (b.length == 4) {
      return b[0] == 127 ||
          b[0] == 10 ||
          (b[0] == 169 && b[1] == 254) ||
          (b[0] == 172 && b[1] >= 16 && b[1] < 32) ||
          (b[0] == 192 && b[1] == 168) ||
          (b[0] == 100 && b[1] >= 64 && b[1] < 128); // CGNAT, e.g. Tailscale
    }
    final loopback = b.take(15).every((x) => x == 0) && b[15] == 1;
    return loopback ||
        (b[0] == 0xfe && (b[1] & 0xc0) == 0x80) || // fe80::/10
        (b[0] & 0xfe) == 0xfc; // fc00::/7
  }

  void close() => _http.close();

  Future<LoginResult> _login(String path, Map<String, Object?> body) async {
    final json = await _send('POST', path, body);
    if (json['twoFactorRequired'] == true) {
      throw TwoFactorRequired(json['challenge'] as String);
    }
    token = json['token'] as String;
    return LoginResult(
      token: token!,
      member: FamilyMember.fromJson((json['member'] as Map).cast()),
    );
  }

  Future<Map<String, Object?>> _send(
    String method,
    String path, [
    Object? body,
    Duration timeout = _timeout,
  ]) async {
    final request = http.Request(method, baseUrl.resolve(path))
      ..headers['accept'] = 'application/json'
      ..headers.addAll(authHeaders);
    if (body != null) {
      request.headers['content-type'] = 'application/json';
      request.body = jsonEncode(body);
    }

    final response = await _bufferedTransfer(
      method,
      request.url,
      headers: request.headers,
      body: body == null ? null : request.body,
      timeout: timeout,
      maxBytes: 160 * 1024 * 1024,
    );

    return _decode(response);
  }

  static Map<String, Object?> _decode(http.Response response) {
    Map<String, Object?> json;
    try {
      json = (jsonDecode(utf8.decode(response.bodyBytes)) as Map).cast();
    } catch (_) {
      throw ApiError(
        response.statusCode,
        'invalid_response',
        ClientTexts.unexpectedAnswer(response.statusCode),
      );
    }
    if (response.statusCode >= 400) {
      throw ApiError(
        response.statusCode,
        json['error'] as String? ?? 'error',
        json['message'] as String? ?? ClientTexts.error(response.statusCode),
      );
    }
    return json;
  }
}

/// The events of a calendar file (see [FamioApiClient.readIcsFile]).
class IcsFilePreview {
  const IcsFilePreview({
    required this.events,
    this.skipped = const [],
    this.expanded = 0,
  });

  factory IcsFilePreview.fromJson(Map<String, Object?> json) => IcsFilePreview(
    events: [
      for (final e in json['events'] as List? ?? const [])
        CalendarEvent.fromRecord(
          SyncRecord(
            collection: Collections.events,
            id: (e as Map)['id'] as String,
            data: (e['data'] as Map).cast(),
            updatedAt: 0,
          ),
        ),
    ],
    skipped: [
      for (final s in json['skipped'] as List? ?? const [])
        (
          title: (s as Map)['title'] as String? ?? '',
          reason: s['reason'] as String? ?? '',
        ),
    ],
    expanded: (json['expanded'] as num?)?.toInt() ?? 0,
  );

  /// Ready to save; ids from the file's UIDs (a re-import updates them).
  final List<CalendarEvent> events;
  final List<({String title, String reason})> skipped;

  /// Series with a rule Famio cannot repeat, taken as single events.
  final int expanded;
}

/// An app package the server offers (see [FamioApiClient.appUpdate]). The
/// signed list [sums] lets the app check the package itself.
class AppUpdateOffer {
  const AppUpdateOffer({
    required this.version,
    required this.file,
    required this.size,
    required this.sha256,
    required this.sums,
    required this.signature,
  });

  factory AppUpdateOffer.fromJson(Map<String, Object?> json) => AppUpdateOffer(
    version: json['version'] as String,
    file: json['file'] as String,
    size: (json['size'] as num).toInt(),
    sha256: json['sha256'] as String,
    sums: json['sums'] as String,
    signature: json['signature'] as String,
  );

  final String version;
  final String file;
  final int size;
  final String sha256;
  final String sums;
  final String signature;
}

/// One notification of Famio's own push.
/// Whether alarms and rings reach a member's phone.
class Reachability {
  const Reachability({this.ownPush, this.ntfy = 0});

  factory Reachability.fromJson(Map<String, Object?> json) => Reachability(
    ownPush: DateTime.tryParse(json['ownPush'] as String? ?? '')?.toLocal(),
    ntfy: (json['ntfy'] as num?)?.toInt() ?? 0,
  );

  /// Last contact of a phone fetching Famio's own notifications.
  final DateTime? ownPush;

  /// ntfy devices without an error.
  final int ntfy;

  /// A phone listened within the last half hour, or ntfy is set up.
  bool get reachable =>
      ntfy > 0 ||
      (ownPush != null &&
          DateTime.now().difference(ownPush!) < const Duration(minutes: 30));
}

/// An invitation for a new member.
class InviteInfo {
  const InviteInfo({
    required this.role,
    required this.expiresAt,
    this.id,
    this.displayName = '',
    this.code,
    this.careUntil,
  });

  factory InviteInfo.fromJson(Map<String, Object?> json) => InviteInfo(
    id: json['id'] as String?,
    role: MemberRole.parse(json['role']),
    displayName: json['displayName'] as String? ?? '',
    expiresAt: DateTime.parse(json['expiresAt'] as String).toLocal(),
    code: json['code'] as String?,
    careUntil: DateTime.tryParse(json['careUntil'] as String? ?? '')?.toLocal(),
  );

  final String? id;
  final MemberRole role;
  final String displayName;
  final DateTime expiresAt;

  /// For a care access (#316): when it ends.
  final DateTime? careUntil;

  /// Only right after creating it.
  final String? code;
}

/// What an invitation QR code holds: server, code and (for the server's
/// own certificate) its fingerprint, so the newcomer need not compare it.
class InviteLink {
  const InviteLink({required this.server, required this.code, this.pin});

  static const _prefix = 'famio-invite:';

  final String server;
  final String code;
  final String? pin;

  String encode() =>
      _prefix +
      base64Url
          .encode(utf8.encode(jsonEncode({'s': server, 'c': code, 'p': ?pin})))
          .replaceAll('=', '');

  /// Null if [text] is not a Famio invitation.
  static InviteLink? parse(String text) {
    final t = text.trim();
    if (!t.startsWith(_prefix)) return null;
    try {
      var b64 = t.substring(_prefix.length);
      b64 = b64.padRight((b64.length + 3) ~/ 4 * 4, '=');
      final json = jsonDecode(utf8.decode(base64Url.decode(b64))) as Map;
      final server = json['s'];
      final code = json['c'];
      if (server is! String || code is! String) return null;
      return InviteLink(server: server, code: code, pin: json['p'] as String?);
    } on FormatException {
      return null;
    }
  }
}

/// A short-lived approval returned only to the already signed-in device.
class DevicePairing {
  const DevicePairing({required this.secret, required this.expiresAt});

  factory DevicePairing.fromJson(Map<String, Object?> json) => DevicePairing(
    secret: json['secret'] as String,
    expiresAt: DateTime.parse(json['expiresAt'] as String).toLocal(),
  );

  final String secret;
  final DateTime expiresAt;
}

/// What a device-pairing QR code holds. The certificate pin is the one the
/// already signed-in device trusts, so a scanned code cannot be redirected.
class DevicePairLink {
  const DevicePairLink({required this.server, required this.secret, this.pin});

  static const _prefix = 'famio-pair:';

  final String server;
  final String secret;
  final String? pin;

  String encode() =>
      _prefix +
      base64Url
          .encode(
            utf8.encode(jsonEncode({'s': server, 'k': secret, 'p': ?pin})),
          )
          .replaceAll('=', '');

  static DevicePairLink? parse(String text) {
    final value = text.trim();
    if (!value.startsWith(_prefix)) return null;
    try {
      var payload = value.substring(_prefix.length);
      payload = payload.padRight((payload.length + 3) ~/ 4 * 4, '=');
      final decoded = jsonDecode(utf8.decode(base64Url.decode(payload)));
      if (decoded is! Map) return null;
      final json = decoded;
      final server = json['s'];
      final secret = json['k'];
      final pin = json['p'];
      if (server is! String ||
          secret is! String ||
          secret.isEmpty ||
          pin != null && pin is! String) {
        return null;
      }
      return DevicePairLink(
        server: server,
        secret: secret,
        pin: pin as String?,
      );
    } on Object {
      return null;
    }
  }
}

class Notice {
  const Notice({
    required this.id,
    required this.at,
    required this.title,
    required this.body,
    required this.brief,
    required this.tag,
    this.quiet = false,
    this.alarm = false,
    this.target,
  });

  factory Notice.fromJson(Map<String, Object?> json) => Notice(
    id: json['id'] as int,
    at: DateTime.parse(json['at'] as String),
    title: json['title'] as String? ?? 'Famio',
    body: json['body'] as String? ?? '',
    brief: json['brief'] as String? ?? '',
    tag: json['tag'] as String? ?? '',
    quiet: json['quiet'] as bool? ?? false,
    alarm: json['alarm'] as bool? ?? false,
    target: NoticeTarget.decode(json['target'] as String?),
  );

  final int id;
  final DateTime at;
  final String title;
  final String body;

  /// Instead of title and body when the device shows no details.
  final String brief;
  final String tag;

  /// In the member's quiet time: show without sound.
  final bool quiet;

  /// An emergency (SOS): show as an alarm, always loud.
  final bool alarm;

  /// What tapping it opens (#385); null from older servers.
  final NoticeTarget? target;
}

class NoticeBatch {
  const NoticeBatch(this.notices, this.last);

  factory NoticeBatch.fromJson(Map<String, Object?> json) => NoticeBatch([
    for (final n in json['notices'] as List? ?? const [])
      Notice.fromJson((n as Map).cast()),
  ], json['last'] as int? ?? 0);

  final List<Notice> notices;

  /// Where to continue next time.
  final int last;
}
