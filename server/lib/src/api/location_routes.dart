part of '../api.dart';

const _locationScope = Accounts.locationScope;

/// The longest pause with an end (#577); without one it lasts until resumed.
const _maxPauseMinutes = 7 * 24 * 60;

/// Most bytes of a report: 1000 positions of some 200 bytes, what a phone
/// without a connection collected (#713).
const _maxReportBytes = 512 * 1024;

/// Location sharing of the members' phones.
extension _LocationRoutes on FamioApi {
  LocationService get _locations =>
      locations ??
      (throw ApiException(404, 'not_found', t('Standort nicht verfügbar')));

  /// Who reports positions: with a token its session (the app's or the
  /// phone's location-only token, see [_locationDeviceToken]), never Home
  /// Assistant's ingress then; without one the ingress user.
  FamilyMember _reporter(Request request, String? token) {
    final app = token == null ? null : accounts.userForToken(token);
    // The app's sign-in counts as it does everywhere else; the token that
    // can only report goes on in the background (#731).
    if (app != null) _checkTwoFactorPolicy(request, app, token!);
    final member = token == null
        ? _ingressMember(request)
        : app ?? accounts.userForToken(token, scope: _locationScope);
    if (member == null) {
      throw ApiException(401, 'unauthorized', t('Nicht angemeldet'));
    }
    if (member.isGuest) {
      throw ApiException(403, 'forbidden', t('Für Gäste nicht verfügbar'));
    }
    _checkWriter(member);
    return member;
  }

  /// A phone reports its positions. Works with the app's session and with
  /// the phone's location-only token (see [_locationDeviceToken]).
  Future<Response> _locationReport(Request request) async {
    final token = _bearer(request);
    _reporter(request, token);
    final body = await _body(
      request,
      limit: _maxReportBytes,
      checksNumbers: true,
    );
    final List<LocationFix> fixes;
    try {
      fixes = [
        for (final f in (body['fixes'] as List? ?? const []).take(1000))
          LocationFix.fromJson((f as Map).cast()),
      ];
    } on FormatException {
      // A time or battery that is no number (JSON allows 1e400, #479).
      throw ApiException.badRequest(
        'invalid_fix',
        t('Ungültige Standortmeldung'),
      );
    }
    final state =
        SharingState.values.where((s) => s.name == body['state']).firstOrNull ??
        SharingState.active;
    final device = cleanDeviceName(body['device']);
    // The session may have ended while the body was on its way (signed out
    // in "Meine Geräte", say): then this phone reports nothing any more
    // (#612). Checked again here, and nothing waits from here on.
    final member = _reporter(request, token);
    // Which of the member's devices this is: its session (#576).
    final session = token == null ? null : accounts.sessionDevice(token);
    if (token != null && session == null) {
      throw ApiException(401, 'unauthorized', t('Nicht angemeldet'));
    }
    final result = _locations.report(
      member,
      fixes: fixes,
      state: state,
      device: device == null || device.isEmpty
          ? null
          : device.substring(0, device.length.clamp(0, 60)),
      platform: switch (body['platform']) {
        'ios' => 'ios',
        'android' => 'android',
        _ => null,
      },
      deviceKey: session == null ? 'ingress' : 's:${session.id}',
      enabledAt: session?.since,
    );
    // Place notices for this member, so the phone can show them even while
    // the app is closed. Check-ins come through the notifications (they
    // must not wait for the next position report).
    final since = (body['alertsSince'] as num?)?.toInt();
    final names = {for (final m in accounts.members()) m.id: m.name};
    // Switched off (#344): the phone shows none either, nor those stored
    // in that time once they are on again.
    final wanted =
        push?.noticeChoices(member.id).allows(NoticeCategory.places) ?? true;
    final on = push?.placesOnSince(member.id)?.millisecondsSinceEpoch ?? 0;
    // The phone shows them without sound in the member's quiet time (#659);
    // older apps do not look and ring as before.
    final quiet = push?.placesQuiet(member.id) ?? false;
    return _json({
      ...result.toJson(),
      if (since != null && wanted)
        'alerts': [
          for (final r in records.all(
            Collections.locationAlerts,
            visibleToMember: member.id,
          ))
            if (LocationAlert.fromRecord(r) case final a
                when a.at.millisecondsSinceEpoch > since &&
                    r.updatedAt >= on &&
                    a.checkIn == null)
              {
                'id': a.id,
                'text': a.text(names[a.memberId] ?? t('Jemand')),
                'at': a.at.millisecondsSinceEpoch,
                if (quiet) 'quiet': true,
              },
        ],
    });
  }

  /// A token that can only report positions, for the phone's background
  /// service: it never unlocks family data if the phone is compromised.
  Future<Response> _locationDeviceToken(Request request) async {
    final member = _member(request);
    final session = _appSession(request);
    final body = await _body(request);
    final device = cleanDeviceName(body['device']);
    final token = accounts.createSession(
      member.id,
      device: t('{device} · Standort', {'device': device ?? t('Telefon')}),
      scope: _locationScope,
      // A new password changed on this phone keeps it (#610).
      originToken: session,
    );
    return _json({'token': token}, status: 201);
  }

  /// The app session token the request signed in with; null through Home
  /// Assistant's ingress.
  String? _appSession(Request request) =>
      _ingressMember(request) == null ? _bearer(request) : null;

  /// The app claims the location token of the phone's running service for
  /// its own session after signing in again there (#610): a new password
  /// changed on this phone keeps it then, those of other devices end. An
  /// unknown token and one of another member get the same answer.
  Future<Response> _locationClaimDeviceToken(Request request) async {
    final member = _member(request);
    final session = _appSession(request);
    final body = await _body(request);
    final token = body['token'];
    if (session == null ||
        token is! String ||
        token.isEmpty ||
        !accounts.claimPhoneToken(
          member.id,
          token,
          session,
          scope: _locationScope,
        )) {
      throw ApiException(
        404,
        'not_found',
        t('Standortfreigabe nicht gefunden'),
      );
    }
    return _json({'ok': true});
  }

  /// The member of the phone's location-only token, for asking whether
  /// ending sharing needs the parents' code once the app's session ended
  /// elsewhere (#611). Accepted only there.
  FamilyMember? _locationTokenMember(Request request) {
    final token = _bearer(request);
    if (token == null) return null;
    final member = accounts.userForToken(token, scope: _locationScope);
    if (member == null) return null;
    if (member.isGuest) {
      throw ApiException(403, 'forbidden', t('Für Gäste nicht verfügbar'));
    }
    return member;
  }

  /// The parents' code of [body], throttled per member and address. A
  /// missing or empty code is refused but not counted as a wrong guess:
  /// apps ask that way whether a code is needed at all (#595).
  Future<void> _checkLocationCode(
    Request request,
    FamilyMember member,
    Map<String, Object?> body,
  ) async {
    final address = clientAddress.of(request);
    final key = '#loccode:${member.id}';
    _checkThrottle(address, key);
    final code = body['code'] is String ? body['code'] as String : '';
    if (code.isEmpty && _locations.codeSet) {
      throw ApiException(403, 'wrong_code', t('Der Eltern-Code stimmt nicht'));
    }
    final right = await _attempt(
      address,
      key,
      () async => await _locations.checkCode(code) ? true : null,
    );
    if (right == null) {
      throw ApiException(403, 'wrong_code', t('Der Eltern-Code stimmt nicht'));
    }
  }

  /// Whether ending sharing on a phone needs the parents' code: only if
  /// one is set and the family shares locations at all (#595).
  bool get _sharingNeedsCode {
    final service = locations;
    return service != null && service.enabled && service.codeSet;
  }

  /// Ending sharing on a phone (signing out there) needs the parents' code
  /// too, but pauses nobody: the phone signs its location token out after
  /// this, and another phone of the member goes on sharing (#587). Without
  /// a code set, or with location hidden, nothing to check: the phone can
  /// always be signed out (#595). Also with the phone's location-only token,
  /// when its app session ended elsewhere and sharing went on (#611).
  Future<Response> _locationCheckCode(Request request) async {
    final member = _locationTokenMember(request) ?? _member(request);
    final body = await _body(request);
    if (!_sharingNeedsCode) return _json({'ok': true, 'noCode': true});
    await _checkLocationCode(request, member, body);
    return _json({'ok': true});
  }

  /// Pausing needs the parents' code, whoever asks.
  Future<Response> _locationPause(Request request) async {
    final member = _member(request);
    final body = await _body(request);
    final target = body['memberId'] as String? ?? member.id;
    if (accounts.byId(target) == null) {
      throw ApiException(404, 'not_found', t('Mitglied nicht gefunden'));
    }
    await _checkLocationCode(request, member, body);
    final minutes = body['minutes'];
    if (minutes != null &&
        (minutes is! int || minutes < 1 || minutes > _maxPauseMinutes)) {
      throw ApiException.badRequest(
        'invalid_duration',
        t('Eine Pause dauert 1 Minute bis 7 Tage, oder bis zum Fortsetzen.'),
      );
    }
    _locations.pause(
      target,
      duration: minutes is int ? Duration(minutes: minutes) : null,
      byMember: member.id,
    );
    _audit(
      member,
      'hat die Standortfreigabe von ${_who(accounts.byId(target))} pausiert',
    );
    return _json({'ok': true});
  }

  /// Sharing again needs no code; others than the member need to be admins.
  Future<Response> _locationResume(Request request) async {
    final member = _member(request);
    final body = await _body(request);
    final target = body['memberId'] as String? ?? member.id;
    if (target != member.id && !member.isAdmin) {
      throw ApiException(
        403,
        'forbidden',
        t('Nur für Eltern (Administratoren)'),
      );
    }
    if (accounts.byId(target) == null) {
      throw ApiException(404, 'not_found', t('Mitglied nicht gefunden'));
    }
    _locations.resume(target);
    return _json({'ok': true});
  }

  /// The way of the last days: only for parents and the member themselves.
  Response _locationHistory(Request request) {
    final member = _member(request);
    final query = request.url.queryParameters;
    final target = query['member'] ?? member.id;
    if (target != member.id && !member.isAdmin) {
      throw ApiException(
        403,
        'forbidden',
        t('Nur für Eltern (Administratoren)'),
      );
    }
    final now = DateTime.now();
    final oldest = now.subtract(_locations.retention);
    final requestedFrom =
        DateTime.tryParse(query['from'] ?? '') ??
        now.subtract(const Duration(days: 1));
    // A point that is about to be collected must not briefly reappear because
    // a client guessed an older query range.
    final from = requestedFrom.isBefore(oldest) ? oldest : requestedFrom;
    final requestedTo = DateTime.tryParse(query['to'] ?? '') ?? now;
    final to = requestedTo.isAfter(now) ? now : requestedTo;
    return _json({
      'points': [
        for (final f in _locations.history(target, from: from, to: to))
          f.toJson(),
      ],
    });
  }

  /// A recurring time window is intentionally private to its owner and the
  /// family's administrators: it can reveal routines even without a point.
  Response _locationSchedule(Request request) {
    final member = _member(request);
    final target = request.url.queryParameters['member'] ?? member.id;
    if (target != member.id && !member.isAdmin) {
      throw ApiException(
        403,
        'forbidden',
        t('Nur für Eltern (Administratoren)'),
      );
    }
    if (accounts.byId(target) == null) {
      throw ApiException(404, 'not_found', t('Mitglied nicht gefunden'));
    }
    return _json({'schedule': _locations.scheduleFor(target)?.toJson()});
  }

  /// Changes need the parents' code just like a manual pause, otherwise a
  /// member could silently bypass the family-wide pause protection.
  Future<Response> _locationSetSchedule(Request request) async {
    final member = _member(request);
    final body = await _body(request);
    final target = body['memberId'] as String? ?? member.id;
    if (target != member.id && !member.isAdmin) {
      throw ApiException(
        403,
        'forbidden',
        t('Nur für Eltern (Administratoren)'),
      );
    }
    if (accounts.byId(target) == null) {
      throw ApiException(404, 'not_found', t('Mitglied nicht gefunden'));
    }
    await _checkLocationCode(request, member, body);
    final raw = body['schedule'];
    LocationSchedule? schedule;
    if (raw != null) {
      if (raw is! Map) {
        throw ApiException.badRequest(
          'invalid_schedule',
          t('Ungültiger Zeitplan'),
        );
      }
      try {
        schedule = LocationSchedule.fromJson(raw.cast());
      } on FormatException {
        throw ApiException.badRequest(
          'invalid_schedule',
          t('Ungültiger Zeitplan'),
        );
      }
    }
    _locations.setSchedule(target, schedule);
    _audit(
      member,
      schedule == null
          ? 'hat den Standort-Zeitplan von ${_who(accounts.byId(target))} entfernt'
          : 'hat den Standort-Zeitplan von ${_who(accounts.byId(target))} geändert',
    );
    return _json({'schedule': schedule?.toJson()});
  }

  Future<Response> _adminLocationCode(Request request) async {
    final admin = _admin(request);
    final body = await _body(request);
    await _locations.setCode(body['code'] as String?);
    _audit(admin, 'hat den Eltern-Code für den Standort geändert');
    return _json({'ok': true, 'codeSet': _locations.codeSet});
  }
}
