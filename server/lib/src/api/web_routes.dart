part of '../api.dart';

/// Start page, web app, Home Assistant panel and the WebSocket.
extension _WebRoutes on FamioApi {
  /// A recipe page for the web app: browsers may not read other sites
  /// (CORS), and the web app's content policy only lets it talk to a few
  /// hosts. HTML only, at most [_maxPage]; see [_webGet].
  Future<Response> _webPage(Request request) async {
    final member = _member(request);
    return _webFetches.run(member.id, () async {
      final (uri, response) = await _webGet(request);
      if (!(response.headers['content-type'] ?? '').contains('html')) {
        await _webDiscard(response);
        throw ApiException.badRequest('not_html', t('Das ist keine Webseite.'));
      }
      final tooLarge = ApiException(
        413,
        'too_large',
        t('Die Seite ist zu groß.'),
      );
      if ((response.contentLength ?? 0) > _maxPage) {
        await _webDiscard(response);
        throw tooLarge;
      }
      final Uint8List bytes;
      try {
        bytes = await readTransferBytes(_webRead(response), maxBytes: _maxPage);
      } on TransferTooLarge {
        throw tooLarge;
      }
      return _json({
        'url': uri.toString(),
        'html': utf8.decode(bytes, allowMalformed: true),
      });
    });
  }

  /// The photo of an imported recipe, kept like an upload of the member (so
  /// the upload limits apply too). The apps cannot do this themselves in the
  /// browser; JPEG, PNG, WebP and GIF, at most [_maxImage]; see [_webGet].
  Future<Response> _webImage(Request request) async {
    final member = _member(request);
    return _webFetches.run(member.id, () async {
      final (uri, response) = await _webGet(request);
      final mime = (response.headers['content-type'] ?? '')
          .split(';')
          .first
          .trim()
          .toLowerCase();
      if (!_webImages.contains(mime)) {
        await _webDiscard(response);
        throw ApiException.badRequest('not_image', t('Das ist kein Bild.'));
      }
      final tooLarge = ApiException(
        413,
        'too_large',
        t('Das Bild ist zu groß.'),
      );
      if ((response.contentLength ?? 0) > _maxImage) {
        await _webDiscard(response);
        throw tooLarge;
      }
      final name = uri.pathSegments.lastOrNull ?? '';
      var size = 0;
      final file = await files.save(
        owner: member.id,
        name: name.isEmpty ? 'rezept' : name,
        mime: mime,
        body: _webRead(response).map((chunk) {
          size += chunk.length;
          if (size > _maxImage) throw tooLarge;
          return chunk;
        }),
      );
      return _json(file.toJson(), status: 201);
    });
  }

  /// Fetches the `url` of [request]: HTTPS only, never into a private
  /// network (also not through a redirect, nor when the name points
  /// elsewhere by the time the server connects: see
  /// [RemoteUrlPolicy.client]). Returns where it ended up.
  Future<(Uri, http.StreamedResponse)> _webGet(Request request) async {
    final body = await _body(request);
    var uri = Uri.tryParse(body['url'] as String? ?? '');
    if (uri == null || !uri.hasAuthority) {
      throw ApiException.badRequest('invalid_url', t('Ungültige Adresse'));
    }
    for (var hop = 0; hop < 5; hop++) {
      await _webPolicy.check(uri!);
      final http.StreamedResponse response;
      try {
        // 20 seconds until the page answers and between two of its parts.
        response = await sendStreamed(
          _webClient,
          'GET',
          uri,
          headers: {'user-agent': 'Mozilla/5.0 (Famio Rezept-Import)'},
          followRedirects: false,
          answer: const Duration(seconds: 20),
          pause: const Duration(seconds: 20),
        );
      } on TimeoutException {
        throw _webNoAnswer();
      } on Exception catch (e) {
        if (_webNetworkError(e)) throw _webUnreachable();
        rethrow;
      }
      final location = response.headers['location'];
      if (response.statusCode >= 300 &&
          response.statusCode < 400 &&
          location != null) {
        await _webDiscard(response);
        uri = uri.resolve(location);
        continue;
      }
      if (response.statusCode != 200) {
        await _webDiscard(response);
        throw ApiException(
          502,
          'page_unavailable',
          t('Die Seite antwortet mit {code}.', {'code': response.statusCode}),
        );
      }
      return (uri, response);
    }
    throw ApiException(502, 'page_unavailable', t('Zu viele Weiterleitungen.'));
  }

  /// The body of [response]; a stalled or broken download becomes a clean
  /// answer.
  Stream<List<int>> _webRead(http.StreamedResponse response) =>
      response.stream.handleError(
        (Object e) =>
            throw e is TimeoutException ? _webNoAnswer() : _webUnreachable(),
        test: (e) =>
            e is TimeoutException || (e is Exception && _webNetworkError(e)),
      );

  /// A body nobody reads (a redirect, an error page, the wrong type): the
  /// connection is closed instead of reading it to its end, however long.
  Future<void> _webDiscard(http.StreamedResponse response) =>
      response.stream.listen((_) {}, onError: (Object _) {}).cancel();

  /// No connection, a broken one, no valid TLS.
  static bool _webNetworkError(Exception e) =>
      e is http.ClientException ||
      e is SocketException ||
      e is TlsException ||
      e is HttpException;

  static ApiException _webNoAnswer() =>
      ApiException(504, 'page_unavailable', t('Die Seite antwortet nicht.'));

  static ApiException _webUnreachable() => ApiException(
    502,
    'page_unreachable',
    t('Die Seite ist nicht erreichbar.'),
  );

  static const _maxPage = 3 * 1024 * 1024;
  static const _maxImage = 20 * 1024 * 1024;
  static const _webImages = {
    'image/jpeg',
    'image/png',
    'image/webp',
    'image/gif',
  };

  Response _health(Request request) => _json({
    'name': 'famio',
    'version': serverVersion,
    'setupRequired': !accounts.hasUsers,
    // The first client in a shared LAN must not be able to claim the server.
    'setupCodeRequired': !accounts.hasUsers && setupCode != null,
    // Offered on the login screen: "Mit … anmelden".
    if (sso case final sso? when sso.enabled) 'sso': sso.config!.buttonLabel,
  });

  /// Prometheus metrics without family data. Only with FAMIO_METRICS_TOKEN
  /// (as bearer token); otherwise the endpoint does not exist.
  Response _metrics(Request request) {
    final expected = metricsToken;
    final m = metrics;
    if (expected == null || m == null) return Response.notFound('');
    final given = _bearer(request) ?? '';
    if (!_constantTimeEquals(given, expected)) {
      return Response(401, headers: {'www-authenticate': 'Bearer'});
    }
    final w = MetricsWriter();
    final now = DateTime.now();
    w
      ..add('famio_info', 'Version of the server', 'gauge', [
        (labels: {'version': serverVersion}, value: 1),
      ])
      ..gauge(
        'famio_uptime_seconds',
        'Seconds since the server started',
        now.difference(m.startedAt).inSeconds,
      )
      ..gauge(
        'famio_process_resident_memory_bytes',
        'Resident memory of the server process',
        residentMemory(),
      );
    final roles = <String, int>{for (final r in MemberRole.values) r.name: 0};
    for (final member in accounts.members()) {
      roles[member.role.name] = roles[member.role.name]! + 1;
    }
    w.add('famio_members', 'Family members by role', 'gauge', [
      for (final e in roles.entries) (labels: {'role': e.key}, value: e.value),
    ]);
    final counts = records.counts();
    w
      ..gauge(
        'famio_records',
        'Live records (all collections)',
        counts.values.fold<int>(0, (a, b) => a + b),
      )
      ..gauge(
        'famio_records_deleted',
        'Deletion marks kept for devices that were offline',
        records.deletedCount(),
      )
      ..gauge('famio_revision', 'Current sync revision', records.currentRev)
      ..gauge(
        'famio_conflicts_open',
        'Changes that crossed and wait for a decision',
        counts[Collections.conflicts] ?? 0,
      )
      ..gauge(
        'famio_websocket_clients',
        'Connected devices (WebSocket)',
        hub.connectedClients,
      );
    final (fileCount, fileBytes) = files.usage();
    w
      ..gauge('famio_files', 'Stored uploads', fileCount)
      ..gauge('famio_files_bytes', 'Size of stored uploads', fileBytes);
    if (dbSize case final size?) {
      w.gauge('famio_database_bytes', 'Size of the main database', size());
    }
    final calendarErrors = [
      for (final r in records.all(Collections.calendarSyncStatus))
        if (r.data['error'] != null) r,
    ].length;
    w.gauge(
      'famio_calendar_subscription_errors',
      'Calendar subscriptions whose last import failed',
      calendarErrors,
    );
    if (backups case final job?) {
      final list = job.list();
      final status = job.status();
      final check = status['lastCheck'] as Map?;
      // Before the first backup the time counts from the start: a new
      // server is not overdue, one whose nightly run never starts is.
      final newest = list.firstOrNull?.at ?? m.startedAt;
      w
        ..gauge('famio_backups', 'Stored backups', list.length)
        ..gauge(
          'famio_backup_last_timestamp_seconds',
          'Time of the newest backup (0: none)',
          (list.firstOrNull?.at.millisecondsSinceEpoch ?? 0) ~/ 1000,
        )
        ..gauge(
          'famio_backup_failed',
          '1 if the last backup attempt failed',
          status['lastError'] == null ? 0 : 1,
        )
        ..gauge(
          'famio_backup_overdue',
          '1 if the newest backup is older than 36 hours',
          now.difference(newest) > BackupJob.freshFor ? 1 : 0,
        )
        ..gauge(
          'famio_backup_check_ok',
          '1 if the last tested backup can be restored (-1: never tested)',
          check == null ? -1 : (check['ok'] == true ? 1 : 0),
        );
    }
    w
      ..add(
        'famio_http_responses_total',
        'Responses by status class',
        'counter',
        [
          for (final e in m.responses.entries)
            (labels: {'class': e.key}, value: e.value),
        ],
      )
      ..counter(
        'famio_sync_requests_total',
        'Sync requests answered',
        m.syncRequests,
      )
      ..add('famio_push_total', 'Push messages via ntfy', 'counter', [
        (labels: {'result': 'sent'}, value: m.pushSent),
        (labels: {'result': 'failed'}, value: m.pushFailed),
      ]);
    return Response.ok(
      w.toString(),
      headers: {
        'content-type': 'text/plain; version=0.0.4; charset=utf-8',
        'cache-control': 'no-store',
      },
    );
  }

  Response _wsTicket(Request request) {
    // A care access gets nothing through the sync: no hints either (#316).
    _refuseCarer(_auth(request));
    // Home Assistant's sidebar signs the WebSocket in itself.
    final token = _bearer(request);
    if (token == null) {
      throw ApiException.badRequest(
        'no_token',
        t('Keine Sitzung zum Anmelden'),
      );
    }
    final now = DateTime.now();
    _wsTickets.removeWhere((_, t) => t.expires.isBefore(now));
    final ticket = _randomToken();
    _wsTickets[ticket] = (
      token: token,
      expires: now.add(const Duration(seconds: 30)),
    );
    return _json({'ticket': ticket});
  }

  FutureOr<Response> _ws(Request request) {
    final ticket = request.url.queryParameters['ticket'];
    String? token;
    if (ticket != null) {
      final entry = _wsTickets.remove(ticket);
      if (entry == null || entry.expires.isBefore(DateTime.now())) {
        throw ApiException(401, 'unauthorized', t('Nicht angemeldet'));
      }
      token = entry.token;
    }
    final member = _auth(request, token: token);
    _refuseCarer(member);
    return listenOnly(
      webSocketHandler((channel, _) {
        hub.add(channel, rev: records.currentRev, memberId: member.id);
      }, pingInterval: const Duration(seconds: 30)),
      bytes: 256 * 1024,
    )(request);
  }

  /// Through Home Assistant's sidebar (ingress).
  bool _viaIngress(Request request) {
    final peer =
        (request.context['shelf.io.connection_info'] as HttpConnectionInfo?)
            ?.remoteAddress;
    return ingressAuth && peer?.address == _ingressProxy;
  }

  Future<Response> _webApp(Request request, String path) async {
    final app = webApp;
    if (app == null) return Response.notFound('Not found');
    return app.serve(request, path);
  }

  /// How the web app runs here: in Home Assistant's sidebar the Home
  /// Assistant user is signed in, elsewhere the family signs in as usual.
  Response _panel(Request request) =>
      _json({'mode': _viaIngress(request) ? 'server' : 'browser'});

  Response _landing(Request request) {
    final member = _ingressMember(request);
    final ingress = _viaIngress(request);
    // The sidebar opens the web app; `?info` shows how to connect apps.
    if (ingress &&
        webApp != null &&
        !request.url.queryParameters.containsKey('info')) {
      return Response.found('app/');
    }
    return Response.ok(
      landingPage(
        member: member,
        hasPassword: member != null && accounts.hasPassword(member.id),
        address: _appAddress(request, ingress: ingress),
        version: serverVersion,
        addon: ingress,
        webApp: webApp != null,
      ),
      headers: {'content-type': 'text/html; charset=utf-8'},
    );
  }

  Response _securityTxt(Request request) {
    final now = DateTime.now().toUtc();
    final expires = DateTime.utc(
      now.year,
      now.month,
      now.day,
    ).add(const Duration(days: 180));
    return Response.ok(
      'Contact: ${FamioApi.securityContact}\n'
      'Expires: ${expires.toIso8601String().replaceFirst('.000', '')}\n'
      'Preferred-Languages: de, en\n',
      headers: {'content-type': 'text/plain; charset=utf-8'},
    );
  }

  Response _deleteAccountPage(Request request) => Response.ok(
    accountDeletionPage(webApp: webApp != null),
    headers: {'content-type': 'text/html; charset=utf-8'},
  );

  /// The address to enter in the apps, as seen from [request]: the public
  /// address if set, the proxy's https address, otherwise Famio's own HTTPS
  /// port (plain HTTP only without one). Only shown, so the forwarded
  /// headers need no trust here.
  String _appAddress(Request request, {required bool ingress}) {
    final public = publicUrl;
    if (public != null) return trimEnd(public, '/');
    final uri = request.requestedUri;
    final host = uri.host.contains(':') ? '[${uri.host}]' : uri.host;
    String withPort(String scheme, int port) =>
        '$scheme://$host${port == (scheme == 'https' ? 443 : 80) ? '' : ':$port'}';
    if (uri.scheme == 'https') return withPort('https', uri.port);
    final proto = request.headers['x-forwarded-proto']
        ?.split(',')
        .first
        .trim()
        .toLowerCase();
    // In the Home Assistant sidebar the proxy is HA's, not Famio's.
    if (!ingress && proto == 'https') {
      final port = int.tryParse(request.headers['x-forwarded-port'] ?? '');
      return withPort('https', port ?? 443);
    }
    if (tlsPort case final port?) return withPort('https', port);
    return withPort('http', uri.port);
  }
}

/// How many recipe pages and pictures one member may have the server fetch
/// at the same time and per minute, and all members together at the same
/// time (#575): each holds a few megabytes until it is answered.
class _WebFetchLimit {
  static const perMember = 2;
  static const total = 8;
  static const perMinute = 20;

  var _running = 0;
  final _runningFor = <String, int>{};
  final _recent = <String, List<DateTime>>{};

  Future<T> run<T>(String memberId, Future<T> Function() fetch) async {
    final now = DateTime.now();
    final recent = _recent[memberId] ?? [];
    recent.removeWhere(
      (at) => now.difference(at) >= const Duration(minutes: 1),
    );
    final mine = _runningFor[memberId] ?? 0;
    if (mine >= perMember || _running >= total || recent.length >= perMinute) {
      if (recent.isEmpty) _recent.remove(memberId);
      throw ApiException(
        429,
        'too_many_requests',
        t(
          'Gerade werden zu viele Seiten abgerufen. Bitte gleich noch einmal versuchen.',
        ),
      );
    }
    _recent[memberId] = recent..add(now);
    _runningFor[memberId] = mine + 1;
    _running++;
    try {
      return await fetch();
    } finally {
      _running--;
      final left = _runningFor[memberId]! - 1;
      if (left == 0) {
        _runningFor.remove(memberId);
      } else {
        _runningFor[memberId] = left;
      }
    }
  }
}
