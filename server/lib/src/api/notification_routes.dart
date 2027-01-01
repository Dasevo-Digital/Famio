part of '../api.dart';

const _noticeScope = Accounts.noticeScope;

/// Push targets (ntfy) and Famio's own notifications.
extension _NotificationRoutes on FamioApi {
  PushService get _push =>
      push ?? (throw ApiException(404, 'not_found', t('Push nicht verfügbar')));

  Response _pushTargets(Request request) {
    final member = _auth(request);
    return _json({
      'targets': [for (final t in _push.targets(member.id)) t.toJson()],
    });
  }

  /// Adds a device and sends it a test message right away.
  Future<Response> _addPushTarget(Request request) async {
    final member = _auth(request);
    final body = await _body(request);
    await _confirmPassword(request, member, body: body);
    final target = await _push.add(
      member.id,
      name: body['name'] as String? ?? '',
      url: body['url'] as String? ?? '',
      token: body['token'] as String?,
      details: body['details'] as bool? ?? false,
    );
    final error = await _push.test(member.id, target.id);
    return _json({...target.toJson(), 'lastError': error}, status: 201);
  }

  Response _deletePushTarget(Request request, String id) {
    final member = _auth(request);
    _push.remove(member.id, id);
    return _json({'ok': true});
  }

  Future<Response> _testPushTarget(Request request, String id) async {
    final member = _auth(request);
    final error = await _push.test(member.id, id);
    return _json({'ok': error == null, 'error': error});
  }

  WebPush get _web =>
      push?.web ??
      (throw ApiException(404, 'not_found', t('Push nicht verfügbar')));

  /// The server's VAPID key for the browser and the member's browsers.
  Response _webPush(Request request) {
    final member = _auth(request);
    return _json({
      'publicKey': _web.publicKey,
      'subscriptions': [
        for (final s in _web.subscriptions(member.id)) s.toJson(),
      ],
    });
  }

  /// Stores a browser's subscription (the web app repeats it on each
  /// start, the browser may have renewed it); with `test` it gets a test
  /// message right away.
  Future<Response> _subscribeWebPush(Request request) async {
    final signedIn = _auth(request);
    final body = await _body(request);
    // Who sent it may be gone by now (#373).
    final member = _stillSignedIn(request, signedIn);
    final keys = body['keys'];
    final id = await _web.subscribe(
      member.id,
      beforeStoring: () => _stillSignedIn(request, member),
      endpoint: body['endpoint'] as String? ?? '',
      p256dh: keys is Map ? keys['p256dh'] as String? ?? '' : '',
      auth: keys is Map ? keys['auth'] as String? ?? '' : '',
      device: cleanDeviceName(body['device']) ?? '',
    );
    final error = body['test'] == true ? await _web.test(member.id, id) : null;
    return _json({'id': id, 'lastError': error}, status: 201);
  }

  /// The browser itself turned notifications off.
  Future<Response> _unsubscribeWebPush(Request request) async {
    final member = _auth(request);
    final body = await _body(request);
    _web.unsubscribe(member.id, endpoint: body['endpoint'] as String? ?? '');
    return _json({'ok': true});
  }

  Response _deleteWebPush(Request request, String id) {
    final member = _auth(request);
    _web.unsubscribe(member.id, id: id);
    return _json({'ok': true});
  }

  Future<Response> _testWebPush(Request request, String id) async {
    final member = _auth(request);
    final error = await _web.test(member.id, id);
    return _json({'ok': error == null, 'error': error});
  }

  /// Adults: whose phone gets alarms and rings (own push or ntfy).
  Response _reachability(Request request) {
    final member = _member(request);
    if (!member.isAdult) {
      throw ApiException(403, 'forbidden', t('Nur Erwachsene'));
    }
    final members = [
      for (final m in accounts.members())
        if (!m.isService) m.id,
    ];
    return _json({
      for (final MapEntry(key: id, value: r)
          in _push.reachability(members, noticeScope: _noticeScope).entries)
        id: {'ownPush': r.ownPush?.toUtc().toIso8601String(), 'ntfy': r.ntfy},
    });
  }

  Response _quietHours(Request request) {
    final member = _auth(request);
    return _json(_push.quietHours(member.id).toJson());
  }

  Future<Response> _setQuietHours(Request request) async {
    final signedIn = _auth(request);
    final quiet = QuietHours.fromJson(await _body(request));
    final member = _stillSignedIn(request, signedIn);
    _push.setQuietHours(member.id, quiet);
    return _json(quiet.toJson());
  }

  /// The kinds of notices the member switched off (#344). Only their own:
  /// there is no way to change those of somebody else.
  Response _noticeChoices(Request request) {
    final member = _auth(request);
    return _json(_push.noticeChoices(member.id).toJson());
  }

  /// Unknown kinds (of a newer app) are left out.
  Future<Response> _setNoticeChoices(Request request) async {
    final signedIn = _auth(request);
    final choices = NoticeChoices.fromJson(await _body(request));
    final member = _stillSignedIn(request, signedIn);
    _push.setNoticeChoices(member.id, choices);
    return _json(choices.toJson());
  }

  NoticeBox get _box =>
      notices ??
      (throw ApiException(404, 'not_found', t('Benachrichtigungen fehlen')));

  /// Signed in normally or with a phone's notification-only token.
  FamilyMember _noticeMember(Request request) {
    final token = _bearer(request);
    if (token != null) {
      if (accounts.userForToken(token, scope: _noticeScope) case final m?) {
        // A care access ends on time here as well (#316), not only at the
        // next run of the job.
        if (m.careUntil case final until? when !until.isAfter(DateTime.now())) {
          endCare(m.id);
          throw _careEnded();
        }
        return m;
      }
    }
    return _auth(request);
  }

  /// New notifications after `after`; with `wait` (seconds, at most 300)
  /// the request stays open until one arrives. Without `after` only the
  /// current position is returned, so a new device starts fresh.
  Future<Response> _notices(Request request) async {
    final member = _noticeMember(request);
    final query = request.url.queryParameters;
    final latest = _box.latest(member.id);
    final after = int.tryParse(query['after'] ?? '');
    // Unknown position (new device, data wiped): start at the newest.
    if (after == null || after > latest) {
      return _json({'notices': const [], 'last': latest});
    }
    final wait = (int.tryParse(query['wait'] ?? '') ?? 0).clamp(0, 300);
    final found = await _box.wait(
      member.id,
      after,
      timeout: Duration(seconds: wait),
    );
    // Minutes may have passed: an account gone meanwhile gets nothing.
    if (_noticeMember(request).id != member.id) {
      throw ApiException(401, 'unauthorized', t('Nicht angemeldet'));
    }
    return _json({
      'notices': found,
      'last': found.isEmpty ? after : found.last['id'],
    });
  }

  /// What a notification's link from ntfy opens (`famio://open?notice=…`,
  /// #578): only for the member the notification was for, as long as it is
  /// kept ([NoticeBox.keep]).
  Response _noticeLink(Request request, String key) {
    final member = _auth(request);
    final target = _box.targetOf(member.id, key);
    if (target == null) {
      throw ApiException(
        404,
        'not_found',
        t('Benachrichtigung nicht gefunden'),
      );
    }
    return _json({'target': target.encode()});
  }

  /// A token that can only fetch notifications, for the phone's
  /// background service (it never sees the app's login).
  Future<Response> _noticeDeviceToken(Request request) async {
    final signedIn = _auth(request);
    final body = await _body(request);
    final member = _stillSignedIn(request, signedIn);
    final device = cleanDeviceName(body['device']);
    final token = accounts.createSession(
      member.id,
      device: t('{device} · Benachrichtigungen', {
        'device': device ?? t('Telefon'),
      }),
      scope: _noticeScope,
      // It ends with the app's sign-in on this phone (#718).
      originToken: _appSession(request),
    );
    return _json({'token': token}, status: 201);
  }

  /// The app claims the token of the phone's running service for its own
  /// session: one from before #718, or the session is a new one. An unknown
  /// token and one of another member get the same answer, which tells the
  /// app that the service needs a new one.
  Future<Response> _noticeClaimDeviceToken(Request request) async {
    final signedIn = _auth(request);
    final session = _appSession(request);
    final body = await _body(request);
    final member = _stillSignedIn(request, signedIn);
    final token = body['token'];
    if (session == null ||
        token is! String ||
        token.isEmpty ||
        !accounts.claimPhoneToken(
          member.id,
          token,
          session,
          scope: _noticeScope,
        )) {
      throw ApiException(
        404,
        'unknown_token',
        t('Diese Mitteilungen sind hier nicht angemeldet'),
      );
    }
    return _json({'ok': true});
  }

  Response _testNotice(Request request) {
    final member = _noticeMember(request);
    _box.add(
      [member.id],
      PushNotice(
        to: {},
        title: 'Famio',
        body: t('Benachrichtigungen funktionieren 🎉'),
        brief: t('Benachrichtigungen funktionieren 🎉'),
        tag: 'tada',
      ),
    );
    return _json({'ok': true});
  }
}
