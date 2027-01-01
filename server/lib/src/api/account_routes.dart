part of '../api.dart';

/// The longest address of a server the Apple profile takes.
const _maxAddress = 2000;

/// The signed-in member's own account: profile, sessions, password, app passwords.
extension _AccountRoutes on FamioApi {
  Response _appPasswords(Request request) {
    final member = _auth(request);
    return _json({
      'passwords': [
        for (final p in accounts.appPasswords(member.id)) p.toJson(),
      ],
    });
  }

  Future<Response> _createAppPassword(Request request) async {
    final member = _auth(request);
    _refuseCarer(member);
    final body = await _body(request);
    // It outlives every session, so a stolen one must not leave one behind.
    await _confirmPassword(request, member, body: body);
    final (password, secret) = accounts.createAppPassword(
      member.id,
      name: body['name'] as String? ?? '',
      includeConfidential: body['includeConfidential'] as bool? ?? false,
    );
    _audit(member, 'hat ein Kalender-App-Passwort „${password.name}“ erstellt');
    return _json({
      'password': password.toJson(),
      'secret': secret,
    }, status: 201);
  }

  /// A configuration profile for Apple devices: connects Apple Calendar via
  /// CalDAV with a new app password and, for the server's own certificate,
  /// makes the device trust it. [url] is the address the app uses.
  Future<Response> _appleProfile(Request request) async {
    final member = _auth(request);
    _refuseCarer(member);
    final body = await _body(request);
    await _confirmPassword(request, member, body: body);
    final url = body['url'] as String? ?? '';
    final base = url.length > _maxAddress ? null : Uri.tryParse(url);
    if (base == null ||
        base.host.isEmpty ||
        !(base.scheme == 'http' || base.scheme == 'https')) {
      throw ApiException(400, 'invalid_url', t('Ungültige Serveradresse'));
    }
    final own = base.scheme == 'http' || base.port == tlsPort;
    final tls = this.tls;
    if (own && (tls == null || tlsPort == null)) {
      throw ApiException(
        400,
        'no_tls',
        t(
          'Apple Kalender braucht HTTPS: den HTTPS-Port des Servers (FAMIO_TLS_PORT) einschalten oder die Adresse über den Reverse-Proxy verwenden.',
        ),
      );
    }
    if (own && !tls!.covers(base.host)) {
      _mayAddName(member, tls, base.host);
      // The listener switches to the new certificate after this request.
      tls.addName(base.host);
      _audit(member, 'hat „${base.host}“ ins HTTPS-Zertifikat aufgenommen');
    }
    final (password, secret) = accounts.createAppPassword(
      member.id,
      name: (body['name'] as String?)?.trim().isNotEmpty == true
          ? (body['name'] as String).trim()
          : t('Apple Kalender'),
    );
    _audit(member, 'hat ein Apple-Profil „${password.name}“ erstellt');
    final port = own ? tlsPort! : base.port;
    final host = base.host.contains(':') ? '[${base.host}]' : base.host;
    final prefix = own ? '' : trimEnd(base.path, '/');
    return _json({
      'fileName': 'Famio-Kalender.mobileconfig',
      'password': password.toJson(),
      'profile': appleCalendarProfile(
        host: base.host,
        port: port,
        principalUrl:
            'https://$host:$port$prefix/dav/principals/'
            '${Uri.encodeComponent(member.username)}/',
        username: member.username,
        password: secret,
        rootCertificate: own ? derOf(tls!.identity.caPem!) : null,
      ),
    }, status: 201);
  }

  /// Whether [member] may have [host] added to the HTTPS certificate (#714):
  /// adults only, for everybody else it has to be in there already.
  void _mayAddName(FamilyMember member, ServerTls tls, String host) {
    if (!ServerTls.validName(host)) {
      throw ApiException(400, 'invalid_url', t('Ungültige Serveradresse'));
    }
    if (!member.isAdult) {
      throw ApiException(
        403,
        'name_not_covered',
        t(
          'Unter dieser Adresse kennt der Server sich noch nicht. Bitte zuerst einen Erwachsenen, hier sein eigenes Kalender-Profil zu erstellen.',
        ),
      );
    }
    if (tls.full) {
      throw ApiException(
        400,
        'too_many_names',
        t(
          'Der Server hat schon {count} Adressen gelernt, mehr nimmt er nicht auf. Bitte eine davon verwenden.',
          {'count': ServerTls.maxLearned},
        ),
      );
    }
  }

  Response _deleteAppPassword(Request request, String id) {
    final member = _auth(request);
    accounts.deleteAppPassword(member.id, id);
    return _json({'ok': true});
  }

  Response _me(Request request) {
    final member = _auth(request);
    return _json({
      ...member.toJson(),
      'hasPassword': accounts.hasPassword(member.id),
    });
  }

  /// Members may change their own display name and color.
  Future<Response> _updateMe(Request request) async {
    final signedIn = _auth(request);
    final body = await _body(request);
    // Who sent it may be gone by now (#373).
    final member = _stillSignedIn(request, signedIn);
    final updated = accounts.update(
      member.id,
      displayName: body['displayName'] as String?,
      color: body['color'] as int?,
      birthday: body.containsKey('birthday') ? body['birthday'] : _unchanged,
    );
    hub.notifyMembersChanged();
    return _json(updated.toJson());
  }

  /// Self-service account deletion for adults and guests. Shared family
  /// entries deliberately stay: removing them could erase data owned by
  /// other family members. What only this member could see goes with them.
  Future<Response> _deleteMe(Request request) async {
    final member = _auth(request);
    _checkWriter(member);
    // A service account (Home Assistant, a wall display) has no password and
    // is set up by an admin; it is removed there, not with its own token.
    if (member.role == MemberRole.service) {
      throw ApiException(
        403,
        'forbidden',
        t('Dienstkonten entfernt ein Administrator.'),
      );
    }
    // A child's account (its log, its points, its school things) is the
    // parents' to remove, in the server administration (GRU-134).
    if (member.role == MemberRole.child) {
      throw ApiException(
        403,
        'child_account',
        t('Kinderkonten entfernt ein Erwachsener in der Server-Verwaltung.'),
      );
    }
    if (member.isAdmin && accounts.adminCount <= 1) {
      throw ApiException.badRequest(
        'last_admin',
        t(
          'Lege zuerst einen weiteren Administrator an oder übergib die Verwaltung.',
        ),
      );
    }
    final body = await _body(request);
    // An account without a password (SSO, passkey) has none to confirm:
    // like the other confirmations, its session and second factor count
    // (#500). Both are one attempt: a right password alone must not forgive
    // wrong codes.
    var passwordOk = true;
    final confirmed = await _attempt(
      clientAddress.of(request),
      '#delete:${member.id}',
      () async {
        passwordOk =
            !accounts.hasPassword(member.id) ||
            await accounts.checkPassword(
              member.id,
              body['password'] as String? ?? '',
            );
        return passwordOk &&
                (!mfa.hasTotp(member.id) ||
                    mfa.check(member.id, body['code'] as String? ?? ''))
            ? true
            : null;
      },
    );
    if (confirmed == null) {
      throw ApiException(
        403,
        'reauth_required',
        passwordOk
            ? t('Bestätigungscode falsch')
            : t('Passwort zur Bestätigung falsch'),
      );
    }
    if (member.isCarer) {
      // Ends the care access early, and the admins hear of it (#316).
      endCare(member.id, by: member);
      return _json({'ok': true});
    }
    // First, so nothing of the deletion reaches their calendars and lists
    // in other apps.
    await caldav?.disconnectUser(member.id);
    await lists?.disconnectMember(member.id);
    locations?.memberDeleted(member.id);
    records.purgeMember(member.id);
    invites?.revokeBy(member.id);
    accounts.delete(
      member.id,
    ); // cascades sessions, feeds, app passwords and SSO.
    _audit(member, 'hat das eigene Konto gelöscht');
    hub.notifyMembersChanged();
    hub.notifyRev(records.currentRev);
    if (calendarAccess?.reapply() ?? false) hub.notifyRev(records.currentRev);
    return _json({'ok': true});
  }

  Response _mySessions(Request request) {
    final member = _auth(request);
    final user = accounts
        .adminUsers(
          currentToken: _bearer(request),
          serverVersion: serverVersion,
        )
        .firstWhere((u) => u.member.id == member.id);
    return _json({
      'sessions': [for (final s in user.sessions) s.toJson()],
    });
  }

  /// Signs one of the own devices out. A phone's location token ends
  /// sharing there: that needs the parents' code like a pause (#594).
  Future<Response> _deleteMySession(Request request, String sid) async {
    final member = _auth(request);
    if (accounts.isLocationSession(member.id, sid) && _sharingNeedsCode) {
      // Older apps send no body: then the code is missing.
      await _checkLocationCode(request, member, await _optionalBody(request));
    }
    accounts.deleteSessions(member.id, sessionId: sid, by: member.id);
    return _json({'ok': true});
  }

  Future<Response> _changePassword(Request request) async {
    final member = _auth(request);
    final body = await _body(request);
    // Guessing the current password with a stolen session is throttled too.
    // Home Assistant users start without a password and may set one freely.
    if (!await _passwordRight(
      clientAddress.of(request),
      '#pw:${member.id}',
      member,
      body['currentPassword'],
    )) {
      throw ApiException(
        403,
        'invalid_credentials',
        t('Aktuelles Passwort falsch'),
      );
    }
    await accounts.setPassword(member.id, body['newPassword'] as String? ?? '');
    // A new password also locks out whoever may know the old one, on the
    // calendar apps and on the phones as well: of the location tokens only
    // the one of this device stays, the one this session set up or claimed
    // (#610). Ending sharing otherwise still takes the parents' code
    // ("Meine Geräte", pauses, #594); a new password ends the location
    // tokens of all other devices, and the family sees that it ended (see
    // [FamioApi.locationSessionEnded]).
    final session = _bearer(request);
    final signedOut = accounts.deleteSessions(
      member.id,
      exceptToken: session,
      keepLocationOf: session,
      by: member.id,
    );
    // The app says that the calendar apps have to be set up again (#719).
    final appPasswords = accounts.deleteAppPasswords(member.id);
    return _json({
      'ok': true,
      'signedOut': signedOut,
      'appPasswords': appPasswords,
    });
  }
}
