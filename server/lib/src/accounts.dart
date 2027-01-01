import 'dart:convert';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:famio_shared/famio_shared.dart';
import 'package:sqlite3/sqlite3.dart';

import 'api_exception.dart';
import 'auth/password_rules.dart';
import 'i18n.dart';
import 'security.dart';

/// See [Accounts.onLocationSessionEnded].
typedef LocationSessionEnded =
    void Function(
      String userId,
      String sessionId, {
      String? device,
      required String by,
      bool expired,
    });

/// User accounts and login sessions.
class Accounts {
  final _ingressPairingEpochs = <String, int>{};

  /// Ingress has no bearer session. Family administrators can still revoke
  /// its pending pairing approvals by signing the account out everywhere.
  void invalidateIngressPairings(String userId) =>
      _ingressPairingEpochs[userId] = (_ingressPairingEpochs[userId] ?? 0) + 1;

  /// [iterations]: PBKDF2 rounds for new hashes, [defaultIterations] unless
  /// a test server asks for fewer.
  Accounts(this._db, {this.iterations = defaultIterations});

  final Database _db;
  final _random = Random.secure();

  /// The scope of a phone's location-only token (see [createSession]).
  static const locationScope = 'location';

  /// The scope of a phone's token that only fetches notifications, for its
  /// background service. It belongs to the app session that set it up or
  /// claimed it ([claimPhoneToken]) and ends with that, however it ends
  /// (#718). One from before, which no app has claimed yet, stands for
  /// itself in the device lists.
  static const noticeScope = 'notify';

  /// Hears that a phone's location-only session ended in [deleteSession],
  /// [deleteSessions] or [deleteExpiredSessions]: sharing ended on that
  /// phone, whoever signed it out (#594) or because it went unused (#614).
  /// [sessionId] as in [DeviceSession.id], [device] its stored name, [by]
  /// the member who signed it out, [expired] when nobody did.
  LocationSessionEnded? onLocationSessionEnded;

  /// Hears that an account was deleted ([delete]): what is still open of it
  /// (a WebSocket) closes.
  void Function(String userId)? onDeleted;

  /// PBKDF2 rounds of a real server: what OWASP recommends, about a second
  /// on a small one (#732).
  static const defaultIterations = 600000;

  /// PBKDF2 rounds for new hashes; hashes with fewer are upgraded at login.
  final int iterations;

  /// Sessions unused for this long are signed out.
  static const sessionIdleTimeout = Duration(days: 90);

  bool get hasUsers => _db.select('SELECT 1 FROM users LIMIT 1').isNotEmpty;

  List<FamilyMember> members() => [
    for (final row in _db.select(
      'SELECT *, $_careUntil FROM users ORDER BY display_name COLLATE NOCASE',
    ))
      _member(row),
  ];

  /// When a member's care access ends (#316), as `care_until` of a row from
  /// `users`; see [FamilyMember.careUntil].
  static const _careUntil =
      '(SELECT ends_at FROM care_access c WHERE c.member_id = users.id)'
      ' AS care_until';

  /// The app language of [id] for push messages (German if unknown).
  String languageOf(String id) => _languages[id] ??=
      _db.select('SELECT language FROM users WHERE id = ?', [
            id,
          ]).firstOrNull?['language']
          as String? ??
      'de';

  final _languages = <String, String>{};

  /// Remembers the language [id]'s app asked in.
  void noteLanguage(String id, String language) {
    if (languageOf(id) == language) return;
    _db.execute('UPDATE users SET language = ? WHERE id = ?', [language, id]);
    _languages[id] = language;
  }

  /// App versions of the sessions as stored, so that only a change writes.
  final _appVersions = <String, String>{};

  /// Remembers the Famio version and platform the app of [token] runs,
  /// e.g. "2.0.1 android".
  void noteAppVersion(String token, String version) {
    final hash = _tokenHash(token);
    if (_appVersions[hash] == version) return;
    _db.execute('UPDATE sessions SET app_version = ? WHERE token_hash = ?', [
      version,
      hash,
    ]);
    _appVersions[hash] = version;
  }

  /// Profile ends of the sessions as stored, so that only a change writes.
  final _profileEnds = <String, int>{};

  /// Remembers when the iPhone app of [token] stops opening.
  void noteProfileExpiry(String token, DateTime expires) {
    final hash = _tokenHash(token);
    final ms = expires.millisecondsSinceEpoch;
    if (_profileEnds[hash] == ms) return;
    _db.execute(
      'UPDATE sessions SET profile_expires = ? WHERE token_hash = ?',
      [ms, hash],
    );
    _profileEnds[hash] = ms;
  }

  /// Active sessions whose app stops opening before [until] (and did not
  /// stop more than a day ago) that nobody was told about yet.
  List<({String session, String member, String device, DateTime expires})>
  expiringProfiles(DateTime until) => [
    for (final row in _db.select(
      'SELECT token_hash, user_id, device, profile_expires FROM sessions'
      ' WHERE scope IS NULL AND last_seen > ? AND profile_expires <= ?'
      ' AND profile_expires > ?'
      ' AND (profile_noticed IS NULL OR profile_noticed != profile_expires)',
      [
        _idleCutoff,
        until.millisecondsSinceEpoch,
        DateTime.now().subtract(const Duration(days: 1)).millisecondsSinceEpoch,
      ],
    ))
      (
        session: row['token_hash'] as String,
        member: row['user_id'] as String,
        device: row['device'] as String? ?? '',
        expires: DateTime.fromMillisecondsSinceEpoch(
          row['profile_expires'] as int,
        ),
      ),
  ];

  /// [expiringProfiles] told about.
  void markProfileNoticed(String session, DateTime expires) => _db.execute(
    'UPDATE sessions SET profile_noticed = ? WHERE token_hash = ?',
    [expires.millisecondsSinceEpoch, session],
  );

  FamilyMember? byId(String id) {
    final rows = _db.select('SELECT *, $_careUntil FROM users WHERE id = ?', [
      id,
    ]);
    return rows.isEmpty ? null : _member(rows.first);
  }

  bool hasPassword(String userId) => _db.select(
    'SELECT 1 FROM users WHERE id = ? AND password_hash IS NOT NULL',
    [userId],
  ).isNotEmpty;

  /// The longest user name (see [_checkUsername]).
  static const maxUsername = 32;

  /// The longest display name, in characters: names go into every list,
  /// notice and audit line.
  static const maxDisplayName = 80;

  /// [name] on one line ([oneLine]: it goes into titles of notices and into
  /// the log, #479); throws if it is longer than [maxDisplayName].
  static String checkDisplayName(String name) {
    name = oneLine(name);
    if (name.runes.length > maxDisplayName) {
      throw ApiException.badRequest(
        'invalid_name',
        t('Der Name ist zu lang (höchstens {count} Zeichen)', {
          'count': '$maxDisplayName',
        }),
      );
    }
    return name;
  }

  /// [name] on one line and cut to [maxDisplayName]: for names nobody typed
  /// into Famio (Home Assistant, invitations from before the limit).
  static String cutDisplayName(String name) {
    name = oneLine(name);
    return name.runes.length > maxDisplayName
        ? String.fromCharCodes(name.runes.take(maxDisplayName)).trim()
        : name;
  }

  FamilyMember create({
    required String username,
    required String displayName,
    String? passwordHash,
    bool isAdmin = false,
    String? haUserId,
    MemberRole role = MemberRole.adult,
  }) {
    _checkAdminRole(role, isAdmin);
    username = username.trim();
    displayName = checkDisplayName(displayName);
    _checkUsername(username);
    if (displayName.isEmpty) displayName = username;
    if (_db.select('SELECT 1 FROM users WHERE username = ?', [
      username,
    ]).isNotEmpty) {
      throw ApiException(409, 'username_taken', t('Benutzername ist vergeben'));
    }
    final id = newId();
    _db.execute(
      'INSERT INTO users (id, username, display_name, password_hash, is_admin,'
      ' color, ha_user_id, created_at, role) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)',
      [
        id,
        username,
        displayName,
        passwordHash,
        isAdmin ? 1 : 0,
        _palette[members().length % _palette.length],
        haUserId,
        DateTime.now().millisecondsSinceEpoch,
        role.name,
      ],
    );
    return byId(id)!;
  }

  /// [reason]: what its devices are told ([endedReason]), `care_ended`
  /// when a care access ran out or was ended (#316).
  void delete(String userId, {String reason = 'account_removed'}) {
    // Its devices learn why the session ended ([endedReason]), and keep
    // nothing of the account then (#560).
    _db.execute(
      'INSERT OR REPLACE INTO ended_sessions (token_hash, reason, at)'
      ' SELECT token_hash, ?, ? FROM sessions WHERE user_id = ?',
      [reason, DateTime.now().millisecondsSinceEpoch, userId],
    );
    _rememberAppPasswords(userId);
    _db.execute('DELETE FROM users WHERE id = ?', [userId]);
    onDeleted?.call(userId);
  }

  /// Why the session of [token] ended, as long as the server keeps it
  /// (as long as an unused session would last): `account_removed`,
  /// `care_ended`, or null
  /// when it does not know (expired, signed out, never existed).
  String? endedReason(String token) =>
      _db.select('SELECT reason FROM ended_sessions WHERE token_hash = ?', [
            _tokenHash(token),
          ]).firstOrNull?['reason']
          as String?;

  /// Counts the passwords set for each member since the server started.
  final _passwordEpochs = <String, int>{};

  /// Changes whenever [userId] gets another password: a sign-in that is
  /// still on its way was for the one before (#731).
  int passwordEpoch(String userId) => _passwordEpochs[userId] ?? 0;

  /// [check]: false keeps a password that newer rules would refuse.
  /// [beforeStoring] runs once the hash is ready, which takes its time:
  /// it may throw to keep the old password (#373).
  Future<void> setPassword(
    String userId,
    String password, {
    bool check = true,
    void Function()? beforeStoring,
  }) async {
    final hash = check ? await hashPassword(password) : await _hash(password);
    beforeStoring?.call();
    _db.execute('UPDATE users SET password_hash = ? WHERE id = ?', [
      hash,
      userId,
    ]);
    _passwordEpochs[userId] = passwordEpoch(userId) + 1;
  }

  /// Checks the password rules and hashes it off the main isolate, so a
  /// login never stalls sync for everybody else. [personal]: the names of
  /// the new member (the family's names are added).
  Future<String> hashPassword(
    String password, {
    Iterable<String> personal = const [],
  }) {
    _checkPassword(password, [...personal, ..._personal()]);
    return _hash(password);
  }

  /// Names and user names of every member: a password made of one of
  /// them is quickly guessed by whoever knows the family.
  List<String> _personal() => [
    'famio',
    for (final row in _db.select('SELECT username, display_name FROM users'))
      for (final key in ['username', 'display_name']) row[key] as String,
  ];

  /// Hashes another secret (e.g. the parents' code) like a password.
  Future<String> hashSecret(String secret) => _hash(secret);

  Future<bool> matchesSecret(String secret, String hash) =>
      _matches(secret, hash);

  /// Changes profile fields of a member; null leaves a field unchanged.
  /// At least one administrator always remains.
  FamilyMember update(
    String userId, {
    String? username,
    String? displayName,
    bool? isAdmin,
    int? color,
    Object? birthday = _keep,
    MemberRole? role,
    ServiceAccess? serviceAccess,
    Object? relation = _keep,
  }) {
    final current = byId(userId);
    if (current == null) {
      throw ApiException(404, 'not_found', t('Mitglied nicht gefunden'));
    }
    if (username != null) {
      username = username.trim();
      _checkUsername(username);
      if (_db.select('SELECT 1 FROM users WHERE username = ? AND id != ?', [
        username,
        userId,
      ]).isNotEmpty) {
        throw ApiException(
          409,
          'username_taken',
          t('Benutzername ist vergeben'),
        );
      }
    }
    // Also one of characters that do not show.
    if (displayName != null && oneLine(displayName).isEmpty) {
      throw ApiException.badRequest('invalid_name', t('Der Name fehlt'));
    }
    // Only a new name must keep the limit: one from before it can still be
    // saved unchanged with other fields.
    if (displayName != null && displayName.trim() != current.displayName) {
      displayName = checkDisplayName(displayName);
    }
    _checkAdminRole(role ?? current.role, isAdmin ?? current.isAdmin);
    if (isAdmin == false && current.isAdmin && adminCount <= 1) {
      throw ApiException.badRequest(
        'last_admin',
        t('Es muss mindestens einen Administrator geben'),
      );
    }
    if (birthday != _keep) {
      final parsed = birthday == null || birthday == ''
          ? null
          : Birthday.tryParse(birthday);
      if (birthday != null && birthday != '' && parsed == null) {
        throw ApiException.badRequest(
          'invalid_birthday',
          t('Geburtstag als JJJJ-MM-TT oder --MM-TT angeben'),
        );
      }
      _db.execute('UPDATE users SET birthday = ? WHERE id = ?', [
        parsed?.toString(),
        userId,
      ]);
    }
    if (relation != _keep) {
      if (relation != null && relation is! String) {
        throw ApiException.badRequest(
          'invalid_relation',
          t('Die Beziehung muss ein Text sein'),
        );
      }
      if (relation is String &&
          relation.trim().length > FamilyMember.maxRelationLength) {
        throw ApiException.badRequest(
          'invalid_relation',
          t('Die Beziehung ist zu lang (höchstens {count} Zeichen)', {
            'count': '${FamilyMember.maxRelationLength}',
          }),
        );
      }
      _db.execute('UPDATE users SET relation = ? WHERE id = ?', [
        FamilyMember.cleanRelation(relation),
        userId,
      ]);
    }
    _db.execute(
      'UPDATE users SET username = COALESCE(?, username),'
      ' display_name = COALESCE(?, display_name),'
      ' is_admin = COALESCE(?, is_admin), color = COALESCE(?, color),'
      ' role = COALESCE(?, role),'
      ' service_access = COALESCE(?, service_access)'
      ' WHERE id = ?',
      [
        username,
        displayName?.trim(),
        isAdmin == null ? null : (isAdmin ? 1 : 0),
        color,
        role?.name,
        serviceAccess?.name,
        userId,
      ],
    );
    return byId(userId)!;
  }

  static void _checkAdminRole(MemberRole role, bool isAdmin) {
    if (!isAdmin) return;
    if (role == MemberRole.guest) {
      throw ApiException.badRequest(
        'guest_admin',
        t('Gäste können keine Administratoren sein'),
      );
    }
    if (role == MemberRole.service) {
      throw ApiException.badRequest(
        'service_admin',
        t('Dienstkonten können keine Administratoren sein'),
      );
    }
  }

  /// The member's role; null for an id that is no member (any more): a
  /// deleted account, whose requests still on the way get nothing (#316,
  /// #373).
  MemberRole? roleOf(String userId) {
    final rows = _db.select('SELECT role FROM users WHERE id = ?', [userId]);
    return rows.isEmpty ? null : MemberRole.parse(rows.first.columnAt(0));
  }

  /// What a service account may change; full for everyone else.
  ServiceAccess accessOf(String userId) {
    final rows = _db.select(
      'SELECT role, service_access FROM users WHERE id = ?',
      [userId],
    );
    if (rows.isEmpty || rows.first['role'] != MemberRole.service.name) {
      return ServiceAccess.full;
    }
    return ServiceAccess.parse(rows.first['service_access']);
  }

  /// Ids of the adults (managing chores and pocket money).
  List<String> adultIds() => [
    for (final row in _db.select(
      "SELECT id FROM users WHERE role = 'adult' ORDER BY created_at",
    ))
      row.columnAt(0) as String,
  ];

  /// Device names of each member's signed-in apps ("ios (Lenas-iPhone)"),
  /// The app version each active device reports (`<version> <os>`), as
  /// (member, version) pairs; devices that never sent one are left out.
  List<(String, String)> appVersions() => [
    for (final row in _db.select(
      'SELECT user_id, app_version FROM sessions'
      ' WHERE scope IS NULL AND app_version IS NOT NULL AND last_seen > ?',
      [_idleCutoff],
    ))
      (row['user_id'] as String, row['app_version'] as String),
  ];

  /// without the narrow sessions for notifications or locations.
  Map<String, List<String>> appDevices() {
    final devices = <String, List<String>>{};
    for (final row in _db.select(
      'SELECT user_id, device FROM sessions'
      ' WHERE scope IS NULL AND last_seen > ?',
      [_idleCutoff],
    )) {
      (devices[row['user_id'] as String] ??= []).add(
        row['device'] as String? ?? '',
      );
    }
    return devices;
  }

  int get adminCount =>
      _db
              .select('SELECT COUNT(*) FROM users WHERE is_admin = 1')
              .first
              .columnAt(0)
          as int;

  /// All members with account details and devices, for user management.
  /// [currentToken] marks the caller's own session.
  /// Members with their devices; with [serverVersion] older apps are
  /// marked.
  List<AdminUser> adminUsers({String? currentToken, String? serverVersion}) {
    final current = currentToken == null ? null : _tokenHash(currentToken);
    final sessions = <String, List<DeviceSession>>{};
    for (final row in _db.select(
      // The notifications of a device are no device of their own (#718).
      'SELECT * FROM sessions WHERE scope IS NOT ? OR origin IS NULL'
      ' ORDER BY last_seen DESC',
      [noticeScope],
    )) {
      final hash = row['token_hash'] as String;
      (sessions[row['user_id'] as String] ??= []).add(
        DeviceSession(
          id: hash.substring(0, 16),
          device: row['device'] as String?,
          createdAt: DateTime.fromMillisecondsSinceEpoch(
            row['created_at'] as int,
          ),
          lastSeen: DateTime.fromMillisecondsSinceEpoch(
            row['last_seen'] as int,
          ),
          current: hash == current,
          location: row['scope'] == locationScope,
          notices: row['scope'] == noticeScope,
          appVersion: row['app_version'] as String?,
          profileExpires: switch (row['profile_expires']) {
            final int ms => DateTime.fromMillisecondsSinceEpoch(ms),
            _ => null,
          },
          outdated: switch ((row['app_version'] as String?, serverVersion)) {
            (final String app, final String server) =>
              compareVersions(app.split(' ').first, server) < 0,
            _ => false,
          },
        ),
      );
    }
    final linked = {
      for (final row in _db.select('SELECT DISTINCT user_id FROM sso_links'))
        row.columnAt(0) as String,
    };
    return [
      for (final row in _db.select(
        'SELECT *, $_careUntil FROM users ORDER BY display_name COLLATE NOCASE',
      ))
        AdminUser(
          member: _member(row),
          createdAt: DateTime.fromMillisecondsSinceEpoch(
            row['created_at'] as int,
          ),
          hasPassword: row['password_hash'] != null,
          homeAssistant: row['ha_user_id'] != null,
          twoFactor: row['totp_secret'] != null,
          singleSignOn: linked.contains(row['id']),
          sessions: sessions[row['id']] ?? const [],
        ),
    ];
  }

  int get sessionCount =>
      _db.select('SELECT COUNT(*) FROM sessions').first.columnAt(0) as int;

  /// Signs a member out on one device ([sessionId]) or on all devices,
  /// optionally keeping the session of [exceptToken] and the phone's
  /// location-only token that the session of [keepLocationOf] set up or
  /// claimed ([claimPhoneToken]); with [onlyLocation] just the
  /// location-only tokens. Returns the count. [by] signs them out, the
  /// member themselves if null (see [onLocationSessionEnded]).
  ///
  /// The phones' notifications go with their app session and are not
  /// counted (#718); those of [exceptToken] stay with it. One no app has
  /// claimed yet goes with the device of the same name.
  int deleteSessions(
    String userId, {
    String? sessionId,
    String? exceptToken,
    String? keepLocationOf,
    bool onlyLocation = false,
    String? by,
  }) {
    if (sessionId == null && !onlyLocation) invalidateIngressPairings(userId);
    final except = exceptToken == null ? null : _tokenHash(exceptToken);
    final keep = keepLocationOf == null ? null : _tokenHash(keepLocationOf);
    final where =
        'user_id = ? AND (? IS NULL OR substr(token_hash, 1, 16) = ?)'
        ' AND (? IS NULL OR token_hash != ?)'
        ' AND (? IS NULL OR scope IS NOT ? OR origin IS NOT ?)'
        ' AND (scope IS NOT ? OR origin IS NULL)'
        '${onlyLocation ? ' AND scope = ?' : ''}';
    final args = [
      userId,
      sessionId,
      sessionId,
      except,
      except,
      keep,
      locationScope,
      keep,
      noticeScope,
      if (onlyLocation) locationScope,
    ];
    final device = sessionId == null
        ? null
        : _db
                  .select(
                    'SELECT device FROM sessions WHERE $where AND scope IS NULL',
                    args,
                  )
                  .firstOrNull?['device']
              as String?;
    final ended = _db.select(
      'SELECT substr(token_hash, 1, 16) AS id, device FROM sessions'
      ' WHERE $where AND scope = ?',
      [...args, locationScope],
    );
    _db.execute('DELETE FROM sessions WHERE $where', args);
    final count = _db.updatedRows;
    if (device != null) {
      // Its name is the device's, with what it is for behind it.
      _db.execute(
        'DELETE FROM sessions WHERE user_id = ? AND scope = ?'
        ' AND origin IS NULL AND substr(device, 1, ?) = ?',
        [userId, noticeScope, '$device · '.length, '$device · '],
      );
    }
    _endOrphanedNotices();
    for (final row in ended) {
      onLocationSessionEnded?.call(
        userId,
        row['id'] as String,
        device: row['device'] as String?,
        by: by ?? userId,
      );
    }
    return count;
  }

  /// Ends the notification tokens whose app session is gone (#718).
  void _endOrphanedNotices() => _db.execute(
    'DELETE FROM sessions WHERE scope = ? AND origin IS NOT NULL'
    ' AND origin NOT IN (SELECT token_hash FROM sessions WHERE scope IS NULL)',
    [noticeScope],
  );

  /// Ties a phone's token [phoneToken] of [userId], limited to [scope], to
  /// the app session of [originToken] on the same phone: of the location
  /// tokens a new password changed with that session keeps it (#610, see
  /// [deleteSessions]), and the notifications end with it (#718). False if
  /// [userId] has no such token.
  bool claimPhoneToken(
    String userId,
    String phoneToken,
    String originToken, {
    required String scope,
  }) {
    _db.execute(
      'UPDATE sessions SET origin = ? WHERE token_hash = ? AND user_id = ?'
      ' AND scope = ? AND last_seen > ?',
      [
        _tokenHash(originToken),
        _tokenHash(phoneToken),
        userId,
        scope,
        _idleCutoff,
      ],
    );
    return _db.updatedRows > 0;
  }

  /// Whether [sessionId] of [userId] is a phone's location-only token.
  bool isLocationSession(String userId, String sessionId) => _db.select(
    'SELECT 1 FROM sessions WHERE user_id = ? AND scope = ?'
    ' AND substr(token_hash, 1, 16) = ? LIMIT 1',
    [userId, locationScope, sessionId],
  ).isNotEmpty;

  /// Returns the member if [password] matches, otherwise null. An account
  /// without a password and one whose hash has fewer rounds take as long as
  /// any other, and as a name nobody has: timing reveals nothing (#731).
  Future<FamilyMember?> verify(String username, String password) async {
    final rows = _db.select(
      'SELECT *, $_careUntil FROM users WHERE username = ?',
      [username.trim()],
    );
    final id = rows.firstOrNull?['id'] as String?;
    final stored = rows.firstOrNull?['password_hash'] as String?;
    final epoch = id == null ? 0 : passwordEpoch(id);
    final rounds = stored == null ? 0 : _rounds(stored);
    final right = stored != null && await _matches(password, stored);
    if (rounds < iterations) {
      if (!right) {
        await _pbkdf2Async(utf8.encode(password), _noSalt, iterations - rounds);
      } else {
        // With more rounds from now on, unless it was changed meanwhile.
        final renewed = await _hash(password);
        _db.execute(
          'UPDATE users SET password_hash = ? WHERE id = ?'
          ' AND password_hash = ?',
          [renewed, id, stored],
        );
      }
    }
    if (!right) return null;
    // Changed while it was being checked: against the new one (#731).
    if (passwordEpoch(id!) != epoch) return verify(username, password);
    return byId(id);
  }

  static final _noSalt = Uint8List(16);

  Future<bool> checkPassword(String userId, String password) async {
    final rows = _db.select('SELECT password_hash FROM users WHERE id = ?', [
      userId,
    ]);
    final stored = rows.isEmpty ? null : rows.first.columnAt(0) as String?;
    return stored != null && await _matches(password, stored);
  }

  /// Finds or creates the member linked to a Home Assistant user.
  /// The very first member becomes admin.
  /// A Home Assistant user who opens Famio for the first time joins as a
  /// guest: who they are in the family (and so what of the children's and
  /// health data they get) an admin decides (#508). The first one sets the
  /// server up and becomes its admin. [onJoined] hears of a new member.
  FamilyMember fromHomeAssistant({
    required String haUserId,
    required String haUsername,
    required String displayName,
    void Function(FamilyMember member)? onJoined,
  }) {
    final rows = _db.select(
      'SELECT *, $_careUntil FROM users WHERE ha_user_id = ?',
      [haUserId],
    );
    if (rows.isNotEmpty) return _member(rows.first);
    var username = haUsername.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '');
    if (username.length < 2) username = 'ha_${haUserId.substring(0, 6)}';
    var candidate = username;
    for (var n = 2; _usernameTaken(candidate); n++) {
      candidate = '$username$n';
    }
    final first = !hasUsers;
    final member = create(
      username: candidate,
      // Home Assistant has no limit of its own: cut, not refused.
      displayName: cutDisplayName(displayName),
      isAdmin: first,
      haUserId: haUserId,
      role: first ? MemberRole.adult : MemberRole.guest,
    );
    if (!first) onJoined?.call(member);
    return member;
  }

  /// Creates a session and returns its bearer token (only stored hashed).
  /// A [scope] limits the session to one purpose, see [userForToken].
  /// [method] tells how the member signed in: password, totp or sso.
  /// Whether [userId] is signed in somewhere already (not counting the
  /// phones' scoped location tokens).
  bool hasSessions(String userId) => _db.select(
    'SELECT 1 FROM sessions WHERE user_id = ? AND scope IS NULL'
    ' AND last_seen > ? LIMIT 1',
    [userId, _idleCutoff],
  ).isNotEmpty;

  /// [originToken]: the app session that sets up a phone's token for its
  /// location or its notifications (see [claimPhoneToken]).
  String createSession(
    String userId, {
    String? device,
    String? scope,
    String? method,
    String? originToken,
  }) {
    final token = base64Url
        .encode(List<int>.generate(32, (_) => _random.nextInt(256)))
        .replaceAll('=', '');
    final now = DateTime.now().millisecondsSinceEpoch;
    _db.execute(
      'INSERT INTO sessions (token_hash, user_id, device, created_at,'
      ' last_seen, scope, method, origin) VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
      [
        _tokenHash(token),
        userId,
        cleanDeviceName(device),
        now,
        now,
        scope,
        method,
        originToken == null ? null : _tokenHash(originToken),
      ],
    );
    return token;
  }

  /// The member of a session token. Scoped sessions (e.g. a phone's
  /// location reports) only work where that [scope] is asked for.
  FamilyMember? userForToken(String token, {String? scope}) {
    final hash = _tokenHash(token);
    final rows = _db.select(
      'SELECT u.*, s.last_seen AS session_seen,'
      ' (SELECT ends_at FROM care_access c WHERE c.member_id = u.id)'
      ' AS care_until FROM sessions s JOIN users u ON u.id = s.user_id'
      ' WHERE s.token_hash = ?1 AND s.last_seen > ?2 AND s.scope IS ?3'
      // Notifications last no longer than the app's sign-in (#718), also
      // until the clean-up has taken them away.
      " AND (s.scope IS NOT '$noticeScope' OR s.origin IS NULL OR EXISTS"
      ' (SELECT 1 FROM sessions o WHERE o.token_hash = s.origin'
      ' AND o.scope IS NULL AND o.last_seen > ?2))',
      [hash, _idleCutoff, scope],
    );
    if (rows.isEmpty) return null;
    // Not a database write on every request: minutes are precise enough
    // for "last used" and the idle timeout of months.
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - (rows.first['session_seen'] as int) > 60 * 1000) {
      _db.execute('UPDATE sessions SET last_seen = ? WHERE token_hash = ?', [
        now,
        hash,
      ]);
    }
    return _member(rows.first);
  }

  /// The device behind [token]: its session id (as in [DeviceSession.id])
  /// and since when it is signed in there.
  ({String id, DateTime since})? sessionDevice(String token) {
    final hash = _tokenHash(token);
    final row = _db.select(
      'SELECT created_at FROM sessions WHERE token_hash = ?',
      [hash],
    ).firstOrNull;
    if (row == null) return null;
    return (
      id: hash.substring(0, 16),
      since: DateTime.fromMillisecondsSinceEpoch(
        row['created_at'] as int,
        isUtc: true,
      ),
    );
  }

  /// How the session of [token] signed in (password, totp, sso, passkey,
  /// device pairing or null for sessions of older versions).
  String? sessionMethod(String token) =>
      _db.select('SELECT method FROM sessions WHERE token_hash = ?', [
            _tokenHash(token),
          ]).firstOrNull?['method']
          as String?;

  /// A pairing is valid only while its approving session and password
  /// remain current. Only digests leave this method.
  String? pairingAuthorization(String sessionHash) {
    final rows = _db.select(
      'SELECT u.password_hash FROM sessions s JOIN users u ON u.id = s.user_id'
      ' WHERE s.token_hash = ? AND s.scope IS NULL AND s.last_seen > ?',
      [sessionHash, _idleCutoff],
    );
    if (rows.isEmpty) return null;
    return sha256
        .convert(utf8.encode('${rows.first['password_hash']}'))
        .toString();
  }

  String? ingressPairingAuthorization(String userId) {
    final rows = _db.select('SELECT password_hash FROM users WHERE id = ?', [
      userId,
    ]);
    if (rows.isEmpty) return null;
    return sha256
        .convert(
          utf8.encode(
            '${rows.first['password_hash']}:${_ingressPairingEpochs[userId] ?? 0}',
          ),
        )
        .toString();
  }

  /// The session proved a second factor (e.g. after setting it up).
  void setSessionMethod(String token, String method) => _db.execute(
    'UPDATE sessions SET method = ? WHERE token_hash = ?',
    [method, _tokenHash(token)],
  );

  /// Removes sessions past [sessionIdleTimeout]; returns how many. A
  /// phone's location token among them ended sharing there as if signed
  /// out (#614), see [onLocationSessionEnded].
  int deleteExpiredSessions() {
    final cutoff = _idleCutoff;
    final ended = _db.select(
      'SELECT user_id, substr(token_hash, 1, 16) AS id, device FROM sessions'
      ' WHERE last_seen <= ? AND scope = ?',
      [cutoff, locationScope],
    );
    _db.execute('DELETE FROM sessions WHERE last_seen <= ?', [cutoff]);
    final count = _db.updatedRows;
    _endOrphanedNotices();
    _db.execute('DELETE FROM ended_sessions WHERE at <= ?', [cutoff]);
    _db.execute('DELETE FROM ended_app_passwords WHERE at <= ?', [
      DateTime.now().subtract(_rememberEnded).millisecondsSinceEpoch,
    ]);
    for (final row in ended) {
      final userId = row['user_id'] as String;
      onLocationSessionEnded?.call(
        userId,
        row['id'] as String,
        device: row['device'] as String?,
        by: userId,
        expired: true,
      );
    }
    return count;
  }

  int get _idleCutoff =>
      DateTime.now().subtract(sessionIdleTimeout).millisecondsSinceEpoch;

  /// Signs the session of [token] out (the device itself signs out).
  void deleteSession(String token) {
    final hash = _tokenHash(token);
    final row = _db.select(
      'SELECT user_id, device, scope FROM sessions WHERE token_hash = ?',
      [hash],
    ).firstOrNull;
    _db.execute('DELETE FROM sessions WHERE token_hash = ?', [hash]);
    _endOrphanedNotices();
    if (row != null && row['scope'] == locationScope) {
      final userId = row['user_id'] as String;
      onLocationSessionEnded?.call(
        userId,
        hash.substring(0, 16),
        device: row['device'] as String?,
        by: userId,
      );
    }
  }

  // --- app passwords (CalDAV) ---------------------------------------------

  /// Creates a password for one calendar app and returns it; only its hash
  /// is stored. 80 random bits, grouped for typing on a phone.
  (AppPassword, String) createAppPassword(
    String userId, {
    required String name,
    bool includeConfidential = false,
  }) {
    name = name.trim();
    if (name.isEmpty || name.length > 60) {
      throw ApiException.badRequest(
        'invalid_name',
        t('Bitte einen Namen angeben (höchstens 60 Zeichen)'),
      );
    }
    const alphabet = 'abcdefghijkmnpqrstuvwxyz23456789';
    final chars = [
      for (var i = 0; i < 16; i++) alphabet[_random.nextInt(alphabet.length)],
    ];
    final secret = [
      for (var i = 0; i < 16; i += 4) chars.sublist(i, i + 4).join(),
    ].join('-');
    final id = newId();
    _db.execute(
      'INSERT INTO app_passwords'
      ' (id, user_id, name, secret_hash, include_confidential, created_at)'
      ' VALUES (?, ?, ?, ?, ?, ?)',
      [
        id,
        userId,
        name,
        _tokenHash(_normalizeSecret(secret)),
        includeConfidential ? 1 : 0,
        DateTime.now().millisecondsSinceEpoch,
      ],
    );
    return (appPasswords(userId).firstWhere((p) => p.id == id), secret);
  }

  List<AppPassword> appPasswords(String userId) => [
    for (final row in _db.select(
      'SELECT * FROM app_passwords WHERE user_id = ? ORDER BY created_at',
      [userId],
    ))
      _appPassword(row),
  ];

  /// All of them, when the password changes; returns how many there were.
  int deleteAppPasswords(String userId) {
    _rememberAppPasswords(userId);
    _db.execute('DELETE FROM app_passwords WHERE user_id = ?', [userId]);
    return _db.updatedRows;
  }

  void deleteAppPassword(String userId, String id) {
    _rememberAppPasswords(userId, id: id);
    _db.execute('DELETE FROM app_passwords WHERE user_id = ? AND id = ?', [
      userId,
      id,
    ]);
  }

  /// Deleted app passwords are recognised for this long: calendar apps go
  /// on asking with them (see [wasAppPassword]).
  static const _rememberEnded = Duration(days: 180);

  /// Keeps the hashes of app passwords about to be deleted.
  void _rememberAppPasswords(String userId, {String? id}) => _db.execute(
    'INSERT OR REPLACE INTO ended_app_passwords (secret_hash, at)'
    ' SELECT secret_hash, ?1 FROM app_passwords'
    ' WHERE user_id = ?2 AND (?3 IS NULL OR id = ?3)',
    [DateTime.now().millisecondsSinceEpoch, userId, id],
  );

  /// Whether [secret] is or was somebody's app password: whoever has it did
  /// not guess it (80 random bits), so a refusal is no failed attempt (#719).
  bool wasAppPassword(String secret) => _db.select(
    'SELECT 1 FROM ended_app_passwords WHERE secret_hash = ?1'
    ' UNION ALL SELECT 1 FROM app_passwords WHERE secret_hash = ?1 LIMIT 1',
    [_tokenHash(_normalizeSecret(secret))],
  ).isNotEmpty;

  /// The member and app password for CalDAV credentials, or null.
  (FamilyMember, AppPassword)? appPasswordLogin(
    String username,
    String secret,
  ) {
    final rows = _db.select(
      'SELECT p.*, u.id AS uid FROM app_passwords p'
      ' JOIN users u ON u.id = p.user_id'
      ' WHERE p.secret_hash = ? AND u.username = ?',
      [_tokenHash(_normalizeSecret(secret)), username.trim()],
    );
    if (rows.isEmpty) return null;
    final row = rows.first;
    final now = DateTime.now().millisecondsSinceEpoch;
    // Written at most every few minutes: calendar apps poll often.
    if (now - (row['last_used'] as int? ?? 0) > 5 * 60 * 1000) {
      _db.execute('UPDATE app_passwords SET last_used = ? WHERE id = ?', [
        now,
        row['id'],
      ]);
    }
    return (byId(row['uid'] as String)!, _appPassword(row));
  }

  static String _normalizeSecret(String secret) =>
      secret.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');

  static AppPassword _appPassword(Row row) => AppPassword(
    id: row['id'] as String,
    name: row['name'] as String,
    createdAt: DateTime.fromMillisecondsSinceEpoch(row['created_at'] as int),
    lastUsed: row['last_used'] == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(row['last_used'] as int),
    includeConfidential: row['include_confidential'] == 1,
  );

  bool _usernameTaken(String username) => _db.select(
    'SELECT 1 FROM users WHERE username = ?',
    [username],
  ).isNotEmpty;

  void _checkUsername(String username) {
    if (!RegExp('^[A-Za-z0-9._-]{2,$maxUsername}\$').hasMatch(username)) {
      throw ApiException.badRequest(
        'invalid_username',
        t('Benutzername: 2–32 Zeichen, nur Buchstaben, Ziffern, . _ -'),
      );
    }
  }

  void _checkPassword(String password, Iterable<String> personal) {
    if (password.length < 8) {
      throw ApiException.badRequest(
        'weak_password',
        t('Das Passwort muss mindestens 8 Zeichen haben'),
      );
    }
    if (password.length > 256) {
      throw ApiException.badRequest(
        'weak_password',
        t('Das Passwort darf höchstens 256 Zeichen haben'),
      );
    }
    if (PasswordRules.isWeak(password, personal: personal)) {
      throw ApiException.badRequest(
        'weak_password',
        t(
          'Dieses Passwort ist zu leicht zu erraten. Gut sind drei oder vier zufällige Wörter, etwa mit Bindestrichen dazwischen.',
        ),
      );
    }
  }

  String _tokenHash(String token) =>
      sha256.convert(utf8.encode(token)).toString();

  /// The [DeviceSession.id] of [token].
  String sessionIdOf(String token) => _tokenHash(token).substring(0, 16);

  Future<String> _hash(String password) async {
    final salt = Uint8List.fromList(
      List<int>.generate(16, (_) => _random.nextInt(256)),
    );
    final key = await _pbkdf2Async(utf8.encode(password), salt, iterations);
    return 'pbkdf2_sha256\$$iterations\$${base64.encode(salt)}'
        '\$${base64.encode(key)}';
  }

  static int _rounds(String stored) =>
      int.tryParse(stored.split(r'$').elementAtOrNull(1) ?? '') ?? 0;

  Future<bool> _matches(String password, String stored) async {
    final parts = stored.split(r'$');
    if (parts.length != 4 || parts[0] != 'pbkdf2_sha256') return false;
    final expected = base64.decode(parts[3]);
    final actual = await _pbkdf2Async(
      utf8.encode(password),
      base64.decode(parts[2]),
      int.parse(parts[1]),
    );
    var diff = expected.length ^ actual.length;
    for (var i = 0; i < min(expected.length, actual.length); i++) {
      diff |= expected[i] ^ actual[i];
    }
    return diff == 0;
  }

  /// Rounds worked through so far, for the tests: as good as the time.
  int roundsDone = 0;

  Future<List<int>> _pbkdf2Async(
    List<int> password,
    List<int> salt,
    int rounds,
  ) {
    roundsDone += rounds;
    return _derive(password, salt, rounds);
  }

  // On its own: what runs in the isolate must not hold on to this object.
  static Future<List<int>> _derive(
    List<int> password,
    List<int> salt,
    int rounds,
  ) => Isolate.run(() => _pbkdf2(password, salt, rounds));

  /// PBKDF2-HMAC-SHA256 with a single 32 byte output block.
  static List<int> _pbkdf2(List<int> password, List<int> salt, int rounds) {
    final hmac = Hmac(sha256, password);
    var u = hmac.convert([...salt, 0, 0, 0, 1]).bytes;
    final out = List<int>.of(u);
    for (var i = 1; i < rounds; i++) {
      u = hmac.convert(u).bytes;
      for (var j = 0; j < out.length; j++) {
        out[j] ^= u[j];
      }
    }
    return out;
  }

  static FamilyMember _member(Row row) => FamilyMember(
    id: row['id'] as String,
    username: row['username'] as String,
    displayName: row['display_name'] as String,
    isAdmin: row['is_admin'] == 1,
    color: row['color'] as int?,
    birthday: Birthday.tryParse(row['birthday']),
    role: MemberRole.parse(row['role']),
    serviceAccess: ServiceAccess.parse(row['service_access']),
    relation: FamilyMember.cleanRelation(row['relation']),
    careUntil: switch (row['care_until']) {
      final int ms => DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true),
      _ => null,
    },
  );

  /// Default of [update]'s birthday: leave it as it is.
  static const keep = Object();
  static const _keep = keep;

  /// Same friendly colors as the app's palette.
  static const _palette = [
    0xFF3587D6,
    0xFFE8703A,
    0xFF2A9D6E,
    0xFFDB4A7E,
    0xFF7B5BE0,
    0xFFE89B1A,
    0xFF1AA3A3,
    0xFFB07A3C,
  ];
}
