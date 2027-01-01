import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:famio_shared/famio_shared.dart';
import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:shelf/shelf.dart';
import 'package:shelf_router/shelf_router.dart';
import 'package:shelf_web_socket/shelf_web_socket.dart';

import 'package:timezone/timezone.dart' as tz;

import 'accounts.dart';
import 'api_exception.dart';
import 'auth/mfa.dart';
import 'auth/passkeys.dart';
import 'auth/sso.dart';
import 'auth/totp.dart';
import 'calendar/calendar_feeds.dart';
import 'calendar/calendar_importer.dart';
import 'calendar/ics_export.dart';
import 'calendar/ics_file_import.dart';
import 'calendar/ics_import.dart' show IcsTooComplex, runIsolated;
import 'calendar/readable_events.dart';
import 'crypto/tls.dart';
import 'dav/apple_profile.dart';
import 'calendar/calendar_access.dart';
import 'dav/caldav_server.dart';
import 'dav/dav_properties.dart';
import 'dav/step_marks.dart';
import 'documents/paperless.dart';
import 'mail/mail_inbox.dart';
import 'photos/photovault.dart';
import 'updates/app_updates.dart';
import 'dav/caldav_sync.dart';
import 'dav/dav_client.dart';
import 'dav/google_oauth.dart';
import 'files/file_store.dart';
import 'remote_stream.dart';
import 'remote_url_policy.dart';
import 'security.dart';
import 'settings.dart';
import 'family/repeating_tasks.dart';
import 'backup/backup_job.dart';
import 'metrics.dart';
import 'family/care.dart';
import 'family/invites.dart';
import 'family/sos.dart';
import 'hint_socket.dart';
import 'hub.dart';
import 'export/data_export.dart';
import 'lists/list_sync.dart';
import 'landing_page.dart';
import 'web_app.dart';
import 'location/location_service.dart';
import 'push/notice_box.dart';
import 'push/push_service.dart';
import 'push/web_push.dart';
import 'record_store.dart';
import 'request_body.dart';
import 'i18n.dart';

part 'api/account_routes.dart';
part 'api/app_update_routes.dart';
part 'api/admin_routes.dart';
part 'api/auth_routes.dart';
part 'api/calendar_routes.dart';
part 'api/care_routes.dart';
part 'api/export_routes.dart';
part 'api/file_routes.dart';
part 'api/trash_routes.dart';
part 'api/list_routes.dart';
part 'api/location_routes.dart';
part 'api/mail_routes.dart';
part 'api/notification_routes.dart';
part 'api/overview_routes.dart';
part 'api/paperless_routes.dart';
part 'api/photovault_routes.dart';
part 'api/invite_routes.dart';
part 'api/sos_routes.dart';
part 'api/web_routes.dart';

const serverVersion = '2.0.81';

/// Marks a field that the request leaves as it is.
const Object _unchanged = Accounts.keep;

/// The Home Assistant supervisor's ingress proxy address.
const _ingressProxy = '172.30.32.2';

/// Builds the HTTP handler for the whole server.
class FamioApi {
  FamioApi({
    required this.accounts,
    required this.records,
    required this.hub,
    required this.feeds,
    required this.files,
    this.clientAddress = const ClientAddress(trustProxy: false),
    LoginThrottle? throttle,
    this.setupCode,
    this.importer,
    required this.settings,
    this.ingressAuth = false,
    this.trustProxy = false,
    this.dbSize,
    this.compactDatabase,
    this.davSteps,
    this.davProperties,
    this.paperless,
    this.mailInbox,
    this.photoVault,
    this.appUpdates,
    this.auditLog,
    this.requireTls = false,
    this.tlsPort,
    this.tls,
    this.encryptedAtRest = false,
    this.keySeparate = false,
    this.onEventsChanged,
    this.caldav,
    this.lists,
    this.exports,
    this.calendarAccess,
    this.locations,
    this.push,
    this.notices,
    this.sos,
    this.invites,
    this.care,
    this.backups,
    this.metrics,
    this.metricsToken,
    this.selfCheckClient,
    this.webClient,
    this.hostLookup = InternetAddress.lookup,
    required this.mfa,
    required this.passkeys,
    this.sso,
    this.webApp,
  }) : throttle = throttle ?? LoginThrottle();

  /// The web app below `/app/` (also the Home Assistant sidebar); null
  /// if the server was built without it.
  final WebApp? webApp;

  /// Two-factor login with an authenticator app.
  final Mfa mfa;

  /// Signing in with a passkey (web app).
  final Passkeys passkeys;

  /// Sign-in with an OpenID Connect provider; null in some tests.
  final SsoService? sso;

  /// Logins waiting for the second factor: challenge → user, device and
  /// which password was given (see [Accounts.passwordEpoch]).
  final _challenges =
      <
        String,
        ({
          String userId,
          String? device,
          DateTime expires,
          int tries,
          int epoch,
        })
      >{};

  /// Short-lived, one-time approvals for signing the same account in on a
  /// second device. Only the SHA-256 digest is kept in memory; restarting the
  /// server invalidates every open pairing.
  final _devicePairings =
      <
        String,
        ({
          String userId,
          DateTime expires,
          bool verified,
          String? sessionHash,
          String authorization,
        })
      >{};

  final Accounts accounts;
  final RecordStore records;
  final ChangeHub hub;
  final CalendarFeeds feeds;
  final FileStore files;
  final ClientAddress clientAddress;
  final LoginThrottle throttle;

  /// Required to create the first account unless the request comes directly
  /// from the local network (not through a proxy).
  final String? setupCode;
  final CalendarImporter? importer;

  /// Runtime settings (public URL, time zone, upload limit).
  final SettingsStore settings;
  final bool ingressAuth;
  final bool trustProxy;

  /// Refuse unencrypted API access unless it comes through a TLS proxy,
  /// Home Assistant ingress or from this machine.
  final bool requireTls;
  final int? tlsPort;

  /// The server's own HTTPS certificate (null without HTTPS port).
  final ServerTls? tls;
  String? get tlsFingerprint => tls?.fingerprint;
  final bool encryptedAtRest;
  final bool keySeparate;

  /// Push notifications through ntfy; null in some tests.
  final PushService? push;

  /// Famio's own push notifications; null in some tests.
  final NoticeBox? notices;

  /// The emergency button; null in some tests.
  final SosService? sos;

  /// Invitations for new members; null in some tests.
  final Invites? invites;

  /// Care accesses for a period (#316); null in some tests.
  final CareAccess? care;

  /// Nightly backups; null when switched off.
  final BackupJob? backups;

  /// Counters for `/metrics`; the endpoint exists only with [metricsToken].
  final ServerMetrics? metrics;
  final String? metricsToken;

  /// For the setup checklist: can the server reach itself under its
  /// public address?
  final http.Client? selfCheckClient;

  /// Name resolution for the recipe page and the setup checklist.
  final HostLookup hostLookup;

  /// Fetches recipe pages and pictures (`/api/web/*`); by default one that
  /// only connects to public addresses (see [RemoteUrlPolicy.client]).
  final http.Client? webClient;
  late final http.Client _webClient = webClient ?? _webPolicy.client();
  late final _webPolicy = RemoteUrlPolicy(lookup: hostLookup);

  /// Recipe pages and pictures being fetched, per member (#575).
  final _webFetches = _WebFetchLimit();

  /// Location sharing of the members' phones.
  final LocationService? locations;

  /// Two-way sync with other CalDAV servers; null in some tests.
  final CalDavSync? caldav;

  /// Connections to Bring! and Microsoft To Do; null in some tests.
  final ListSync? lists;

  /// Data exports; null in some tests.
  final DataExport? exports;

  /// Calendar sharing and the admins' calendar profiles.
  final CalendarAccess? calendarAccess;

  /// Called when events changed, e.g. to push them to other calendars.
  final void Function()? onEventsChanged;

  /// Receives security relevant admin actions (who did what), e.g. to
  /// print them to the server log.
  final void Function(String line)? auditLog;

  /// Size of the database file in bytes.
  final int Function()? dbSize;

  /// Rewrites the database file without deleted content.
  final void Function()? compactDatabase;

  /// Remembers checklist steps calendar apps saw (see [CalDavServer]).
  final DavStepMarks? davSteps;

  /// Colour, order and name members' calendar apps set.
  final DavProperties? davProperties;

  /// The family's Paperless-ngx documents, if an admin connected it.
  final PaperlessLink? paperless;

  /// The family's e-mail inbox (a mailbox an admin set up).
  final MailInbox? mailInbox;

  /// The family's PhotoVault, if an admin connected it.
  final PhotoVaultLink? photoVault;

  /// App packages for the family's apps, if an admin switched it on.
  final AppUpdates? appUpdates;
  final _startedAt = DateTime.now();

  /// The family's time zone (calendar feeds, floating imported times).
  tz.Location get location => settings.location;
  String? get publicUrl => settings.publicUrl;

  /// The route templates (`/api/members/<id>`), CalDAV's included: the
  /// request log names these instead of paths with user names, ids and
  /// file names in them.
  List<String> get routes => [
    ..._routeTable().templates,
    ...CalDavServer.routes,
  ];

  _Routes _routeTable() {
    final routes = _Routes(Router())
      ..get('/', _landing)
      ..get('/delete-account', _deleteAccountPage)
      ..get('/.well-known/security.txt', _securityTxt)
      ..get('/app', (Request _) => Response.found('app/'))
      ..get('/app/<path|.*>', _webApp)
      ..get('/api/panel', _panel)
      ..get('/api/health', _health)
      ..get('/metrics', _metrics)
      ..post('/api/auth/setup', _setup)
      ..post('/api/auth/login', _login)
      ..post('/api/auth/login/two-factor', _loginTwoFactor)
      ..post('/api/auth/device-pair', _redeemDevicePairing)
      ..post('/api/auth/passkey/options', _passkeyLoginOptions)
      ..post('/api/auth/passkey', _passkeyLogin)
      ..get('/api/me/passkeys', _myPasskeys)
      ..post('/api/me/passkeys/options', _passkeyOptions)
      ..post('/api/me/passkeys', _addPasskey)
      ..delete('/api/me/passkeys/<id>', _deletePasskey)
      ..post('/api/auth/sso/start', _ssoStart)
      ..get('/api/auth/sso/callback', _ssoCallback)
      ..post('/api/auth/sso/confirm', _ssoConfirm)
      ..post('/api/auth/sso/poll', _ssoPoll)
      ..post('/api/auth/logout', _logout)
      ..get('/api/me/two-factor', _twoFactorStatus)
      ..post('/api/me/two-factor/totp', _totpBegin)
      ..post('/api/me/two-factor/totp/confirm', _totpConfirm)
      ..post('/api/me/two-factor/totp/disable', _totpDisable)
      ..post('/api/me/two-factor/recovery-codes', _recoveryCodes)
      ..post('/api/me/two-factor/verify', _twoFactorVerify)
      ..delete('/api/me/sso', _ssoUnlinkMe)
      ..get('/api/me', _me)
      ..patch('/api/me', _updateMe)
      ..delete('/api/me', _deleteMe)
      ..put('/api/me/password', _changePassword)
      ..post('/api/me/export', _exportMine)
      ..post('/api/admin/export', _exportFamily)
      ..get('/api/me/sessions', _mySessions)
      ..post('/api/me/device-pairings', _createDevicePairing)
      ..delete('/api/me/sessions/<sid>', _deleteMySession)
      ..get('/api/me/app-passwords', _appPasswords)
      ..post('/api/me/app-passwords', _createAppPassword)
      ..delete('/api/me/app-passwords/<id>', _deleteAppPassword)
      ..post('/api/me/apple-profile', _appleProfile)
      ..get('/api/me/push', _pushTargets)
      ..post('/api/me/push', _addPushTarget)
      ..delete('/api/me/push/<id>', _deletePushTarget)
      ..post('/api/me/push/<id>/test', _testPushTarget)
      ..get('/api/me/web-push', _webPush)
      ..post('/api/me/web-push', _subscribeWebPush)
      ..post('/api/me/web-push/unsubscribe', _unsubscribeWebPush)
      ..delete('/api/me/web-push/<id>', _deleteWebPush)
      ..post('/api/me/web-push/<id>/test', _testWebPush)
      ..get('/api/members/reachability', _reachability)
      ..get('/api/me/quiet-hours', _quietHours)
      ..put('/api/me/quiet-hours', _setQuietHours)
      ..get('/api/me/notice-kinds', _noticeChoices)
      ..put('/api/me/notice-kinds', _setNoticeChoices)
      ..get('/api/notifications', _notices)
      ..get('/api/notifications/link/<key>', _noticeLink)
      ..post('/api/notifications/device-token', _noticeDeviceToken)
      ..post('/api/notifications/device-token/link', _noticeClaimDeviceToken)
      ..post('/api/notifications/test', _testNotice)
      ..get('/api/config', _config)
      ..get('/api/overview', _familyOverview)
      ..get('/api/members', _members)
      ..post('/api/members', _createMember)
      ..delete('/api/members/<id>', _deleteMember)
      ..get('/api/admin/overview', _adminOverview)
      ..patch('/api/admin/settings', _adminSettings)
      ..post('/api/admin/settings/reset', _adminResetSettings)
      ..post('/api/admin/wipe', _adminWipe)
      ..get('/api/admin/users', _adminUsers)
      ..post('/api/admin/users', _createMember)
      ..get('/api/admin/backups', _backupStatus)
      ..post('/api/admin/backups', _backupNow)
      ..post('/api/admin/backups/check', _backupCheck)
      ..post('/api/admin/backups/rehearse', _backupRehearse)
      ..get('/api/admin/setup', _setupChecklist)
      ..put('/api/admin/setup/ignored', _ignoreSetupStep)
      ..get('/api/admin/invites', _openInvites)
      ..post('/api/admin/invites', _createInvite)
      ..delete('/api/admin/invites/<id>', _revokeInvite)
      ..post('/api/auth/invite/check', _checkInvite)
      ..post('/api/auth/invite', _redeemInvite)
      ..get('/api/admin/care', _careAccesses)
      ..post('/api/admin/care', _createCare)
      ..patch('/api/admin/care/<id>', _updateCare)
      ..delete('/api/admin/care/<id>', _endCareNow)
      ..get('/api/me/care', _careSheet)
      ..patch('/api/admin/users/<id>', _adminUpdateUser)
      ..put('/api/admin/users/<id>/password', _adminResetPassword)
      ..delete('/api/admin/users/<id>', _deleteMember)
      ..delete('/api/admin/users/<id>/sessions', _adminSignOut)
      ..get('/api/admin/users/<id>/calendars', _adminMemberCalendars)
      ..put('/api/admin/users/<id>/calendars', _adminSetMemberCalendars)
      ..delete('/api/admin/users/<id>/sessions/<sid>', _adminSignOut)
      ..delete('/api/admin/users/<id>/two-factor', _adminResetTwoFactor)
      ..delete('/api/admin/users/<id>/sso', _adminUnlinkSso)
      ..get('/api/admin/sso', _adminSso)
      ..get('/api/admin/paperless', _adminPaperless)
      ..put('/api/admin/paperless', _adminSavePaperless)
      ..delete('/api/admin/paperless', _adminDeletePaperless)
      ..post('/api/admin/paperless/sync', _adminSyncPaperless)
      ..get('/api/admin/mail', _adminMail)
      ..put('/api/admin/mail', _adminSaveMail)
      ..delete('/api/admin/mail', _adminDeleteMail)
      ..post('/api/admin/mail/check', _adminCheckMail)
      ..get('/api/admin/photovault', _adminPhotoVault)
      ..post('/api/admin/photovault/connect', _adminConnectPhotoVault)
      ..put('/api/admin/photovault', _adminSavePhotoVault)
      ..delete('/api/admin/photovault', _adminDeletePhotoVault)
      ..post('/api/admin/photovault/sync', _adminSyncPhotoVault)
      ..get('/api/admin/photovault/albums', _adminPhotoVaultAlbums)
      ..get('/api/admin/app-updates', _adminAppUpdates)
      ..put('/api/admin/app-updates', _adminSaveAppUpdates)
      ..post('/api/admin/app-updates/refresh', _adminRefreshAppUpdates)
      ..get('/api/app-update', _appUpdate)
      ..get('/api/app-update/download', _appUpdateDownload)
      ..put('/api/admin/sso', _adminSaveSso)
      ..delete('/api/admin/sso', _adminDeleteSso)
      ..post('/api/sync', _sync)
      ..get('/api/trash', _trashList)
      ..post('/api/trash/<id>/restore', _trashRestore)
      ..post('/api/location/report', _locationReport)
      ..post('/api/location/device-token', _locationDeviceToken)
      ..post('/api/location/device-token/link', _locationClaimDeviceToken)
      ..post('/api/location/pause', _locationPause)
      ..post('/api/location/code', _locationCheckCode)
      ..post('/api/location/resume', _locationResume)
      ..get('/api/location/history', _locationHistory)
      ..get('/api/location/schedule', _locationSchedule)
      ..put('/api/location/schedule', _locationSetSchedule)
      ..put('/api/admin/location-code', _adminLocationCode)
      ..get('/api/calendar/feeds', _listFeeds)
      ..post('/api/calendar/feeds', _createFeed)
      ..delete('/api/calendar/feeds/<id>', _deleteFeed)
      ..post('/api/calendar/subscriptions/<id>/refresh', _refreshSubscription)
      ..post('/api/calendar/ics-file', _icsFile)
      ..post('/api/web/page', _webPage)
      ..post('/api/web/image', _webImage)
      ..post('/api/calendar/caldav/discover', _caldavDiscover)
      ..post('/api/calendar/google/connect', _googleConnect)
      ..get('/api/calendar/caldav', _caldavAccounts)
      ..post('/api/calendar/caldav', _caldavCreate)
      ..patch('/api/calendar/caldav/<id>', _caldavUpdate)
      ..delete('/api/calendar/caldav/<id>', _caldavDelete)
      ..post('/api/calendar/caldav/<id>/sync', _caldavSync)
      ..get('/api/calendar/occurrences', _occurrences)
      ..get('/api/lists/accounts', _listAccounts)
      ..post('/api/members/<id>/ring', _ring)
      ..post('/api/members/<id>/checkin-request', _requestCheckIn)
      ..post('/api/checkin', _checkIn)
      ..post('/api/sos', _sosRaise)
      ..post('/api/sos/device-token', _sosDeviceToken)
      ..post('/api/sos/<id>/position', _sosPosition)
      ..post('/api/sos/<id>/coming', _sosComing)
      ..post('/api/sos/<id>/resolve', _sosResolve)
      ..post('/api/lists/bring', _listConnectBring)
      ..post('/api/lists/microsoft', _listStartMicrosoft)
      ..post('/api/lists/microsoft/poll', _listPollMicrosoft)
      ..get('/api/lists/accounts/<id>/remote', _listRemoteLists)
      ..put('/api/lists/accounts/<id>/links', _listSetLinks)
      ..post('/api/lists/accounts/<id>/sync', _listSync)
      ..delete('/api/lists/accounts/<id>', _listDisconnect)
      ..get('/ical/<file>', _icalFeed)
      ..get('/api/ws', _ws)
      ..post('/api/ws/ticket', _wsTicket)
      ..post('/api/files', _upload)
      ..get('/api/files/<id>', _download);
    return routes;
  }

  Handler get handler {
    final router = _routeTable().router;
    final dav = CalDavServer(
      accounts: accounts,
      records: records,
      location: () => location,
      throttle: throttle,
      clientAddress: clientAddress,
      onChanged: _eventsChanged,
      onRecordsChanged: () {
        hub.notifyRev(records.currentRev);
        lists?.poke();
      },
      stepMarks: davSteps,
      properties: davProperties,
      patience: () => bodyPatience,
    );
    useRequestLanguage();
    return Pipeline()
        .addMiddleware(metrics?.middleware ?? (inner) => inner)
        .addMiddleware(_language)
        .addMiddleware(_compressJson)
        .addMiddleware(_securityHeaders)
        .addMiddleware(_errors)
        .addMiddleware(_tlsGuard)
        .addHandler(
          (request) => CalDavServer.handles(request)
              ? dav.handle(request)
              : router.call(request),
        );
  }

  /// Events changed outside of `/api/sync` (e.g. by a calendar app).
  void _eventsChanged() {
    hub.notifyRev(records.currentRev);
    onEventsChanged?.call();
  }

  /// Word an admin types to confirm [_adminWipe].
  static const wipeConfirmation = 'LÖSCHEN';

  Future<Response> _sync(Request request) => _large.run((turn) async {
    final signedIn = _auth(request);
    final syncRequest = SyncRequest.fromJson(
      await _body(
        request,
        limit: maxLargeJsonBytes,
        turn: turn,
        checksNumbers: true,
      ),
    );
    // The body may take its time; who sent it may be gone by now (#373).
    final member = _stillSignedIn(request, signedIn);
    final before = records.currentRev;
    final token = _bearer(request);
    final response = records.sync(
      syncRequest,
      member.id,
      session: token == null ? null : accounts.sessionIdOf(token),
    );
    metrics?.syncRequests++;
    advanceRepeatingTasks(records, [
      for (final c in syncRequest.changes)
        if (c.collection == Collections.tasks) c.id,
    ], location: location);
    final after = records.currentRev;
    if (after != before) hub.notifyRev(after);
    if (syncRequest.changes.any(
      (c) => c.collection == Collections.calendarSubscriptions,
    )) {
      importer?.subscriptionsChanged();
    }
    if (syncRequest.changes.any((c) => c.collection == Collections.events)) {
      onEventsChanged?.call();
    }
    if (syncRequest.changes.any(
      (c) =>
          c.collection == Collections.tasks ||
          c.collection == Collections.shoppingItems,
    )) {
      lists?.poke();
    }
    return _json(response.toJson());
  });

  /// Browsers cannot send the token with a WebSocket: they fetch a ticket
  /// first (valid once, for 30 seconds) and put it into the URL.
  final _wsTickets = <String, ({String token, DateTime expires})>{};

  /// Where to report security problems (RFC 9116). Every server runs the
  /// same software, so reports go privately to the project.
  static const securityContact =
      'https://github.com/Dasevo-Digital/Famio/security/advisories/new';

  void _checkThrottle(String address, String key) {
    final wait = throttle.blockedFor(address, key);
    if (wait != null) throw _tooManyAttempts(wait);
  }

  ApiException _tooManyAttempts(Duration wait) => ApiException(
    429,
    'too_many_attempts',
    t('Zu viele Fehlversuche. Bitte in {minutes} Minute(n) erneut versuchen.', {
      'minutes': (wait.inSeconds / 60).ceil(),
    }),
  );

  /// One throttled attempt whose [check] takes its time – a password, a
  /// code kept as a hash: null if it was wrong (see [LoginThrottle.attempt]).
  /// Never check first and count afterwards: many at once would all pass
  /// (#478).
  Future<T?> _attempt<T extends Object>(
    String address,
    String key,
    Future<T?> Function() check, {
    bool forgive = true,
  }) async {
    try {
      return await throttle.attempt(address, key, check, forgive: forgive);
    } on TooManyAttempts catch (e) {
      throw _tooManyAttempts(e.wait);
    }
  }

  /// Whether [password] is the member's, as one throttled attempt under
  /// [key]. Accounts without a password have none to confirm.
  Future<bool> _passwordRight(
    String address,
    String key,
    FamilyMember member,
    Object? password,
  ) async {
    if (!accounts.hasPassword(member.id)) {
      _checkThrottle(address, key);
      return true;
    }
    return await _attempt(
          address,
          key,
          () async =>
              await accounts.checkPassword(
                member.id,
                password is String ? password : '',
              )
              ? true
              : null,
        ) ??
        false;
  }

  void _audit(FamilyMember actor, String action) =>
      auditLog?.call(oneLine('[audit] ${_who(actor)} $action'));

  /// [member] again after a request awaited something – its body, a
  /// password check: an account deleted meanwhile (a care access that
  /// ended, for one, #316) or a session that ended gets nothing and
  /// changes nothing (#373). With the role it has now.
  FamilyMember _stillSignedIn(Request request, FamilyMember member) {
    final again = _auth(request);
    if (again.id != member.id) {
      throw ApiException(401, 'unauthorized', t('Nicht angemeldet'));
    }
    return again;
  }

  /// [admin] again after a request awaited something: still signed in and
  /// still an admin – and an adult with [adult] (#373).
  FamilyMember _stillAdmin(
    Request request,
    FamilyMember admin, {
    bool adult = false,
  }) {
    final again = _stillSignedIn(request, admin);
    if (!again.isAdmin) {
      throw ApiException(403, 'forbidden', t('Nur für Administratoren'));
    }
    if (adult && again.role != MemberRole.adult) {
      throw ApiException(403, 'forbidden', t('Nur für Erwachsene'));
    }
    return again;
  }

  /// The devices of an ended care access keep nothing of it (#316), as of
  /// a removed account.
  ApiException _careEnded() =>
      ApiException(401, 'care_ended', t('Die Betreuung ist beendet.'));

  /// A care access only reads what is shared with it (#316): no uploads,
  /// no calendar apps, nothing of its own beside its profile.
  void _refuseCarer(FamilyMember member) {
    if (member.isCarer) {
      throw ApiException(
        403,
        'forbidden',
        t('Mit einem Betreuungszugang nicht verfügbar'),
      );
    }
  }

  /// Ends the care access of [memberId] (#316): its devices are told why
  /// (`care_ended`) and keep nothing of it; the account and what only it
  /// could see go, as when an admin removes a member. A carer neither
  /// connects calendars nor lists (guests may not), so nothing goes out to
  /// other apps. The admins and whoever set it up hear of it once, but not
  /// [by], who ended it early; null when it ran out.
  void endCare(String memberId, {FamilyMember? by}) {
    final carer = accounts.byId(memberId);
    final createdBy = care?.createdBy(memberId);
    care?.remove(memberId);
    if (carer == null) return;
    records.purgeMember(memberId);
    invites?.revokeBy(memberId);
    accounts.delete(memberId, reason: 'care_ended');
    locations?.memberDeleted(memberId);
    if (by == null) {
      auditLog?.call(
        oneLine(
          '[audit] Der Betreuungszugang von ${_who(carer)} ist abgelaufen '
          'und wurde entfernt',
        ),
      );
    } else {
      _audit(
        by,
        by.id == memberId
            ? 'hat den eigenen Betreuungszugang beendet'
            : 'hat den Betreuungszugang von ${_who(carer)} beendet',
      );
    }
    final to = {
      for (final m in accounts.members())
        if (m.isAdmin || (m.id == createdBy && m.isAdult)) m.id,
    }..remove(by?.id);
    push?.deliver(
      () => PushNotice(
        to: to,
        title: t('Betreuung beendet'),
        body: by == null
            ? t(
                'Der Betreuungszugang von {name} ist abgelaufen. Das Konto wurde entfernt.',
                {'name': carer.name},
              )
            : t(
                'Der Betreuungszugang von {name} wurde beendet. Das Konto wurde entfernt.',
                {'name': carer.name},
              ),
        brief: t('Betreuung beendet'),
        tag: 'bust_in_silhouette',
        target: const NoticeTarget.section('settings'),
        category: NoticeCategory.family,
      ),
      null,
    );
    hub.notifyMembersChanged();
    calendarAccess?.reapply();
    hub.notifyRev(records.currentRev);
  }

  /// Ends the care accesses whose time ran out (each minute, see
  /// `FamioServerApp.startBackgroundJobs`); returns how many.
  int endExpiredCare({DateTime? now}) {
    final ended = care?.endedAt(now ?? DateTime.now()) ?? const <String>[];
    for (final id in ended) {
      endCare(id);
    }
    return ended.length;
  }

  /// A phone's location-only session ended, however it was signed out
  /// (see [Accounts.onLocationSessionEnded]): sharing ended on that phone,
  /// nothing it measured stays visible (#594). Also when it went unused
  /// for [Accounts.sessionIdleTimeout] ([expired], #614).
  void locationSessionEnded(
    String userId,
    String sessionId, {
    String? device,
    required String by,
    bool expired = false,
  }) {
    final name = locations?.deviceSignedOut(userId, 's:$sessionId');
    final member = accounts.byId(userId);
    final actor = accounts.byId(by) ?? member;
    if (actor == null) return;
    final on = name ?? device ?? '?';
    if (expired) {
      auditLog?.call(
        oneLine(
          '[audit] Die Standortfreigabe von ${_who(member)} auf $on ist '
          'abgelaufen (${Accounts.sessionIdleTimeout.inDays} Tage ohne '
          'Meldung)',
        ),
      );
      return;
    }
    _audit(
      actor,
      actor.id == userId
          ? 'hat das Teilen des Standorts auf $on beendet'
          : 'hat das Teilen des Standorts von ${_who(member)} auf $on beendet',
    );
  }

  Response _session(FamilyMember member, String? device, {String? method}) {
    final known = accounts.hasSessions(member.id);
    final token = accounts.createSession(
      member.id,
      device: device,
      method: method,
    );
    if (known) _announceSignIn(member, device);
    return _json({'token': token, 'member': member.toJson()});
  }

  /// Someone signed in as [member] while it is signed in elsewhere: the
  /// member's other devices hear of it, so a stolen password does not go
  /// unnoticed. Not for the first device of an account.
  void _announceSignIn(FamilyMember member, String? device) {
    final name = cleanDeviceName(device);
    _audit(
      member,
      'hat sich auf einem weiteren Gerät angemeldet (${name ?? '?'})',
    );
    push?.deliver(
      () => PushNotice(
        to: {member.id},
        title: t('Neue Anmeldung bei Famio'),
        body: t(
          'Angemeldet auf: {device}. Warst du das nicht? Unter Einstellungen → Meine Geräte „Das war ich nicht“ wählen.',
          {'device': name ?? t('unbekanntes Gerät')},
        ),
        brief: t('Neue Anmeldung bei Famio'),
        tag: 'key',
        target: const NoticeTarget.page(NoticeTarget.devices),
        // The account's security: never switched off (#344).
      ),
      null,
    );
  }

  /// The signed-in member: Home Assistant ingress or a session token (only
  /// in the Authorization header – URLs end up in proxy logs).
  FamilyMember _auth(Request request, {String? token}) {
    if (_ingressMember(request) case final member?) return member;
    token ??= _bearer(request);
    final member = token == null ? null : accounts.userForToken(token);
    if (member == null) {
      switch (token == null ? null : accounts.endedReason(token)) {
        case 'account_removed':
          // The app then keeps nothing of the account (#560).
          throw ApiException(
            401,
            'account_removed',
            t('Dieses Konto wurde vom Server entfernt.'),
          );
        case 'care_ended':
          throw _careEnded();
      }
      throw ApiException(401, 'unauthorized', t('Nicht angemeldet'));
    }
    // A care access ends on time, also between the runs of the job that
    // removes it (#316).
    if (member.careUntil case final until?
        when !until.isAfter(DateTime.now())) {
      endCare(member.id);
      throw _careEnded();
    }
    _checkTwoFactorPolicy(request, member, token!);
    // Push messages go out in the language of the member's app.
    if (languageFrom(request.headers['accept-language']) case final l?) {
      accounts.noteLanguage(member.id, l);
    }
    // For the administration: which devices still run an older app.
    if (DeviceSession.parseAppHeader(request.headers[appVersionHeader])
        case final v?) {
      accounts.noteAppVersion(token, v);
    }
    if (DeviceSession.parseProfileHeader(request.headers[appProfileHeader])
        case final end?) {
      accounts.noteProfileExpiry(token, end);
    }
    return member;
  }

  void _checkTwoFactorPolicy(
    Request request,
    FamilyMember member,
    String token,
  ) {
    final policy = settings.effective.twoFactorRequired;
    if (policy == null || !policy.appliesTo(member)) return;
    final method = accounts.sessionMethod(token);
    if (_strongMethods.contains(method)) return;
    final path = request.url.path;
    if (_twoFactorFree.contains(path) || path.startsWith('api/me/two-factor')) {
      return;
    }
    final enabled = mfa.hasTotp(member.id);
    throw ApiException(
      403,
      enabled ? 'two_factor_required' : 'two_factor_setup_required',
      enabled
          ? t('Bitte mit dem Code aus der Authenticator-App bestätigen.')
          : t(
              'Für dein Konto ist die Zwei-Faktor-Anmeldung Pflicht – bitte in der App einrichten.',
            ),
    );
  }

  /// Sign-ins that already prove a second factor: the authenticator
  /// code, the identity provider, or a passkey with fingerprint, face or
  /// PIN on the device.
  static const _strongMethods = {'totp', 'sso', 'passkey', 'pair'};

  /// A paired device is as verified as the device that approved it: a
  /// session without second factor pairs one without it ("pair-password"),
  /// which a two-factor policy switched on later still asks for the code.
  static String pairingMethod({required bool verified}) =>
      verified ? 'pair' : 'pair-password';

  String _randomToken() => base64Url
      .encode(List<int>.generate(24, (_) => _random.nextInt(256)))
      .replaceAll('=', '');

  /// Guests have no locations, calendar accounts or pocket money; limited
  /// service accounts only look at them.
  FamilyMember _member(Request request) {
    final member = _auth(request);
    if (member.isGuest) {
      throw ApiException(403, 'forbidden', t('Für Gäste nicht verfügbar'));
    }
    if (request.method != 'GET') _checkWriter(member);
    return member;
  }

  FamilyMember _admin(Request request) {
    final member = _auth(request);
    if (!member.isAdmin) {
      throw ApiException(403, 'forbidden', t('Nur für Administratoren'));
    }
    return member;
  }

  /// Home Assistant ingress passes the logged-in HA user as headers. They are
  /// only trusted when the request really comes from the supervisor proxy.
  FamilyMember? _ingressMember(Request request) {
    if (!ingressAuth) return null;
    final info =
        request.context['shelf.io.connection_info'] as HttpConnectionInfo?;
    if (info?.remoteAddress.address != _ingressProxy) return null;
    final haId = request.headers['x-remote-user-id'];
    if (haId == null || haId.isEmpty) return null;
    final member = accounts.fromHomeAssistant(
      haUserId: haId,
      haUsername: request.headers['x-remote-user-name'] ?? '',
      displayName: request.headers['x-remote-user-display-name'] ?? '',
      onJoined: _announceJoin,
    );
    return member;
  }

  /// A Home Assistant user joined as a guest: the admins decide their role.
  void _announceJoin(FamilyMember member) {
    _audit(member, 'ist über Home Assistant als Gast beigetreten');
    final admins = {
      for (final m in accounts.members())
        if (m.isAdmin) m.id,
    };
    push?.deliver(
      () => PushNotice(
        to: admins,
        title: t('Neues Familienmitglied'),
        body: t(
          '{name} hat Famio über Home Assistant geöffnet und ist als Gast dabei. Die Rolle legst du in der Server-Verwaltung fest.',
          {'name': member.displayName},
        ),
        brief: t('Neues Familienmitglied'),
        tag: 'bust_in_silhouette',
        target: const NoticeTarget.section('settings'),
        // Somebody new reads the family's data: the admins always hear it
        // (#344), as of a new sign-in.
      ),
      null,
    );
  }

  /// Most bytes of a JSON body (#713): what the app's forms send is far
  /// smaller. Routes that need more say so, and why.
  static const maxJsonBytes = 64 * 1024;

  /// Without a login: a name, a password, a code, a passkey's answer
  /// (about 1 KB).
  static const maxOpenJsonBytes = 16 * 1024;

  /// Only syncing and calendar files, and only once the login is checked:
  /// the apps before 2.0.69 put 500 changes into one request whatever
  /// their size, newer ones up to 4 MiB (#426); a calendar file may have
  /// 10 MB, a little more as JSON.
  static const maxLargeJsonBytes = 16 * 1024 * 1024;

  /// Syncs and calendar files of more than 256 KB, two at a time.
  final _large = LargeRequests();

  /// How long the server waits for a body (tests wait less).
  BodyPatience bodyPatience = const BodyPatience();

  /// The JSON body of [request]. A number no double holds (`1e400`) is refused:
  /// it reads as infinity, which no JSON can be written from again and no
  /// comparison expects (#479). [checksNumbers]: the caller looks at its
  /// numbers itself – an emergency is raised without a broken position, a sync
  /// goes on without the broken entry.
  Future<Map<String, Object?>> _body(
    Request request, {
    int limit = maxJsonBytes,
    LargeTurn? turn,
    bool checksNumbers = false,
  }) async {
    // Requiring the JSON type forces a CORS preflight for cross-site
    // requests, which fails: no other website can post to Famio in the name
    // of a member signed in through Home Assistant (CSRF).
    final type = request.headers['content-type']?.split(';').first.trim();
    if (type?.toLowerCase() != 'application/json') {
      throw ApiException(
        415,
        'json_required',
        t('Content-Type application/json erwartet'),
      );
    }
    final bytes = await readBody(
      request,
      limit: limit,
      turn: turn,
      bounds: JsonBounds(),
      patience: bodyPatience,
    );
    try {
      // Seen while parsing: a walk through the result could be made as deep as
      // the stack.
      var finite = true;
      final decoded = decodeJsonBytes(
        bytes,
        reviver: (_, value) {
          if (value is double && !value.isFinite) finite = false;
          return value;
        },
      );
      if ((finite || checksNumbers) && decoded is Map) return decoded.cast();
    } on FormatException {
      // Fall through.
    }
    throw ApiException.badRequest('invalid_json', t('Ungültiger JSON-Body'));
  }

  /// The JSON body of a request that may come without one (older apps send
  /// DELETE without a body): empty then. Only for methods a browser always
  /// asks before sending cross-site (CORS preflight), e.g. DELETE.
  Future<Map<String, Object?>> _optionalBody(Request request) async {
    if (request.headers['content-type'] == null) return const {};
    return _body(request);
  }

  /// Whether the request reached Famio encrypted (directly or via proxy).
  bool _encrypted(Request request) =>
      request.context[tlsConnectionKey] == true ||
      // Only without the header is the scheme the connection's own.
      (request.requestedUri.scheme == 'https' &&
          !request.headers.containsKey('x-forwarded-proto')) ||
      clientAddress.forwardedHttps(request);

  Handler _tlsGuard(Handler inner) => (request) {
    final path = request.url.path;
    if (requireTls &&
        (path.startsWith('api/') ||
            // Calendar subscriptions: the token in the address is the only
            // key, so it must not travel in the clear either (#625).
            path.startsWith('ical/') ||
            path == 'metrics' ||
            CalDavServer.handles(request)) &&
        path != 'api/health' &&
        !_encrypted(request)) {
      final peer =
          (request.context['shelf.io.connection_info'] as HttpConnectionInfo?)
              ?.remoteAddress;
      final trusted =
          peer != null &&
          (peer.isLoopback || (ingressAuth && peer.address == _ingressProxy));
      if (!trusted) {
        throw ApiException(
          403,
          'tls_required',
          t(
            'Dieser Server erlaubt nur verschlüsselte Verbindungen. Bitte die https-Adresse verwenden{port}.',
            {
              'port': tlsPort == null
                  ? ''
                  : t(' (im Heimnetz Port {port})', {'port': tlsPort}),
            },
          ),
        );
      }
    }
    return inner(request);
  };

  Handler _securityHeaders(Handler inner) => (request) async {
    final response = await inner(request);
    final path = request.url.path;
    final https = _encrypted(request);
    return response.change(
      headers: {
        'x-content-type-options': 'nosniff',
        'referrer-policy': 'no-referrer',
        // Health data must not linger in proxy or browser caches.
        if ((path.startsWith('api/') && !path.startsWith('api/files/')) ||
            path.startsWith('dav'))
          'cache-control': 'no-store',
        if (path.startsWith('ical/')) 'cache-control': 'no-store, private',
        // Only Home Assistant (same origin through ingress) may embed it.
        if (response.mimeType == 'text/html')
          'content-security-policy':
              path == 'api/auth/sso/callback' || path == 'api/auth/sso/confirm'
              // Its form posts the code back here, and nobody frames it.
              ? ssoConfirmPolicy
              : path == 'app' || path.startsWith('app/')
              ? WebApp.policyFor(
                  tileUrl:
                      settings.effective.mapProvider ==
                          MapTileProvider.openStreetMap
                      ? null
                      : settings.effective.mapTileUrl,
                )
              : landingPagePolicy,
        'permissions-policy': 'camera=(), microphone=(), geolocation=()',
        if (https) 'strict-transport-security': 'max-age=31536000',
      },
    );
  };
}

String _who(FamilyMember? m) => m == null ? 'unbekannt' : '@${m.username}';

/// What a session without second factor may still do when two-factor
/// login is mandatory for its member: set it up, sign out.
const _twoFactorFree = {
  'api/me',
  'api/me/password',
  'api/me/sso',
  'api/auth/logout',
  'api/auth/sso/start',
  // Signing out on a phone that shares its location asks the parents'
  // code, also before the second factor is set up (#337).
  'api/location/code',
};

final _random = Random.secure();

/// Service accounts set to "Nur lesen" or "Abhaken und Einkauf" change
/// nothing beyond what sync lets them (see RecordStore.mayWrite).
void _checkWriter(FamilyMember member) {
  if (member.isLimited) {
    throw ApiException(
      403,
      'read_only',
      t('Dieses Dienstkonto darf das nicht ändern ({access})', {
        'access': member.serviceAccess.label,
      }),
    );
  }
}

bool _constantTimeEquals(String a, String b) {
  var diff = a.length ^ b.length;
  for (var i = 0; i < a.length && i < b.length; i++) {
    diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
  }
  return diff == 0;
}

String? _bearer(Request request) {
  final header = request.headers['authorization'];
  if (header == null || !header.startsWith('Bearer ')) return null;
  return header.substring(7).trim();
}

/// Upload types a browser may display inline. Anything else (HTML, SVG,
/// scripts …) is served as an opaque download, so an uploaded file can
/// never run code in the server's origin – which, behind Home Assistant
/// ingress, is Home Assistant's origin.
const _inlineTypes = {
  'image/jpeg',
  'image/png',
  'image/gif',
  'image/webp',
  'image/heic',
};

Map<String, String> _fileHeaders(String name, String mime) {
  final inline = _inlineTypes.contains(mime.toLowerCase());
  return {
    'content-type': inline ? mime : 'application/octet-stream',
    'content-disposition':
        "${inline ? 'inline' : 'attachment'}; "
        "filename*=UTF-8''${Uri.encodeComponent(name)}",
    'content-security-policy': "default-src 'none'; sandbox",
  };
}

Response _json(Object body, {int status = 200}) => Response(
  status,
  body: jsonEncode(body),
  headers: {'content-type': 'application/json'},
);

/// Sync answers of a real family are hundreds of KB of JSON; gzip makes
/// them about five times smaller for apps and browsers on the go. Keep the
/// body streaming: buffering it here could temporarily double the memory
/// use for a full sync. Home Assistant's ingress compresses for browsers.
Handler _compressJson(Handler inner) => (request) async {
  final response = await inner(request);
  if (response.mimeType != 'application/json' ||
      response.headers.containsKey('content-encoding') ||
      request.headers.containsKey('x-ingress-path') ||
      !(request.headers['accept-encoding'] ?? '').contains('gzip')) {
    return response;
  }
  // Shelf knows the size of ordinary JSON String bodies without reading the
  // stream. Leave small answers uncompressed without recreating a buffer.
  if (response.contentLength case final length? when length < 1024) {
    return response;
  }
  return response.change(
    body: gzip.encoder.bind(response.read()),
    headers: {
      'content-encoding': 'gzip',
      // Shelf has already calculated the uncompressed String body length.
      // A transformed stream must use chunked transfer instead.
      'content-length': null,
      'vary': 'accept-encoding',
    },
  );
};

/// Answers in the language the app or browser asks for (Accept-Language).
Handler _language(Handler inner) =>
    (request) => inLanguage(
      languageFrom(request.headers['accept-language']) ?? 'de',
      () => inner(request),
    );

Handler _errors(Handler inner) => (request) async {
  try {
    return await inner(request);
  } on ApiException catch (e) {
    return _json({'error': e.code, 'message': e.message}, status: e.status);
  } on FormatException catch (e) {
    return _json({'error': 'bad_request', 'message': e.message}, status: 400);
  } on TypeError {
    // A field of the wrong type; the details describe server internals.
    return _json({
      'error': 'bad_request',
      'message': t('Ungültige Anfrage'),
    }, status: 400);
  }
};

/// A [Router] that remembers its route templates (it is sealed, hence a
/// wrapper).
class _Routes {
  _Routes(this.router);

  final Router router;
  final templates = <String>[];

  void _add(String verb, String route, Function handler) {
    templates.add(route);
    router.add(verb, route, handler);
  }

  void get(String route, Function handler) => _add('GET', route, handler);
  void post(String route, Function handler) => _add('POST', route, handler);
  void put(String route, Function handler) => _add('PUT', route, handler);
  void patch(String route, Function handler) => _add('PATCH', route, handler);
  void delete(String route, Function handler) => _add('DELETE', route, handler);
}
