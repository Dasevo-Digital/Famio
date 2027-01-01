part of '../api.dart';

/// Members and server administration.
extension _AdminRoutes on FamioApi {
  Response _adminOverview(Request request) {
    _admin(request);
    return _json(_overview().toJson());
  }

  ServerOverview _overview() {
    final (fileCount, fileBytes) = files.usage();
    return ServerOverview(
      version: serverVersion,
      startedAt: _startedAt,
      settings: settings.stored,
      defaults: settings.defaults,
      effective: settings.effective,
      trustProxy: trustProxy,
      ingressAuth: ingressAuth,
      databaseBytes: dbSize?.call() ?? 0,
      fileCount: fileCount,
      fileBytes: fileBytes,
      recordCounts: records.counts(),
      memberCount: accounts.members().length,
      sessionCount: accounts.sessionCount,
      connectedClients: hub.connectedClients,
      tlsPort: tlsPort,
      tlsFingerprint: tlsFingerprint,
      requireTls: requireTls,
      encryptedAtRest: encryptedAtRest,
      keySeparate: keySeparate,
      locationCodeSet: locations?.codeSet ?? false,
      outdatedApps: _outdatedApps(),
      timeZones: _timeZones ??= [
        for (final zone in tz.timeZoneDatabase.locations.keys)
          if (zone.contains('/') && !zone.startsWith('Etc/')) zone,
      ]..sort(),
    );
  }

  static List<String>? _timeZones;

  /// Devices used in the last three months whose app is older than this
  /// server, for "Apps älter als der Server" in the status.
  List<({String member, String device, String version})> _outdatedApps() {
    final since = DateTime.now().subtract(const Duration(days: 90));
    return [
      for (final u in accounts.adminUsers(serverVersion: serverVersion))
        for (final s in u.sessions)
          if (s.outdated && s.lastSeen.isAfter(since))
            (
              member: u.member.displayName,
              device: s.device ?? '',
              version: s.appVersionNumber ?? '',
            ),
    ];
  }

  /// What an admin should still set up, with where to do it.
  Future<Response> _setupChecklist(Request request) async {
    final admin = _admin(request);
    final s = settings.effective;
    final steps = <SetupStep>[];

    final url = s.publicUrl;
    if (url == null || url.isEmpty) {
      steps.add(
        SetupStep(
          id: 'address',
          title: t('Öffentliche Adresse'),
          done: false,
          detail: t(
            'Nicht eingetragen: Die Apps erreichen Famio nur im Heimnetz, und Google oder iCloud können Famio-Kalender nicht abonnieren.',
          ),
          where: t('Server-Verwaltung → Einstellungen → Öffentliche Adresse'),
        ),
      );
    } else {
      final reachable = await _reachesItself(url);
      steps.add(
        SetupStep(
          id: 'address',
          title: t('Öffentliche Adresse'),
          done: reachable,
          url: url,
          detail: reachable
              ? t('{url} ist über HTTPS erreichbar.', {'url': url})
              : await _pointsToItself(url)
              // E.g. a Proxmox container named like the address: its
              // /etc/hosts sends the request to itself, not to the proxy.
              ? t(
                  '{url} führt auf diesem Rechner zu ihm selbst statt zum Reverse-Proxy (meist, weil Container oder Rechner so heißen, siehe /etc/hosts). Von außen kann die Adresse trotzdem funktionieren – die App prüft sie dann von deinem Gerät aus.',
                  {'url': url},
                )
              : t(
                  '{url} antwortet dem Server nicht. Reverse-Proxy, DNS und Zertifikat prüfen (im Heimnetz kann es auch am Router liegen, der Anfragen an sich selbst nicht zurückleitet).',
                  {'url': url},
                ),
          where: t('Reverse-Proxy (z. B. Nginx Proxy Manager)'),
        ),
      );
    }

    final https = requireTls && (trustProxy || ingressAuth || tlsPort != null);
    steps.add(
      SetupStep(
        id: 'https',
        title: t('Nur verschlüsselt'),
        done: https,
        detail: https
            ? t('Anmeldung und Daten gehen nur über HTTPS.')
            : t(
                'Klartext aus dem Netz ist erlaubt (FAMIO_REQUIRE_TLS=false). Nur kurz für alte Apps nutzen.',
              ),
        where: t('FAMIO_REQUIRE_TLS in der Server-Konfiguration'),
      ),
    );

    final keyOk = encryptedAtRest && keySeparate;
    steps.add(
      SetupStep(
        id: 'key',
        title: t('Schlüssel getrennt von den Daten'),
        done: keyOk,
        detail: keyOk
            ? t(
                'Datenbank und Dateien sind verschlüsselt, der Schlüssel liegt woanders. Die Schlüsseldatei separat sichern!',
              )
            : encryptedAtRest
            ? t(
                'Der Schlüssel liegt im Datenordner: Wer eine Sicherung hat, hat auch den Schlüssel. FAMIO_KEY_FILE auf einen anderen Ort setzen.',
              )
            : t('Die Daten sind nicht verschlüsselt.'),
        where: t('FAMIO_KEY_FILE in der Server-Konfiguration'),
      ),
    );

    final family = [
      for (final m in accounts.members())
        if (!m.isService) m,
    ];
    steps.add(
      SetupStep(
        id: 'members',
        title: t('Familie eingeladen'),
        done: family.length > 1,
        detail: family.length > 1
            ? t('{count} Mitglieder.', {'count': family.length})
            : t('Bisher nur du. Lade die Familie per QR-Code oder Link ein.'),
        where: t('Server-Verwaltung → Benutzer → Mitglied hinzufügen'),
      ),
    );

    final twoFactor = mfa.hasTotp(admin.id);
    steps.add(
      SetupStep(
        id: 'twoFactor',
        title: t('Zwei-Faktor für dich'),
        done: twoFactor,
        detail: twoFactor
            ? t('Dein Admin-Konto ist mit einem zweiten Faktor geschützt.')
            : t(
                'Admins sollten einen zweiten Faktor (Authenticator-App) einrichten.',
              ),
        where: t('Einstellungen → Anmeldung & Sicherheit'),
      ),
    );

    if (push case final p?) {
      final now = DateTime.now();
      // Only who uses a Famio app can be reached; a child without a phone
      // is no gap to close.
      final devices = accounts.appDevices();
      bool usesApp(FamilyMember m) => devices[m.id]?.isNotEmpty ?? false;
      final noApp = [
        for (final m in family)
          if (!usesApp(m)) m.displayName,
      ];
      final reach = p.reachability([
        for (final m in family)
          if (usesApp(m)) m.id,
      ], noticeScope: _noticeScope);
      final missing = [
        for (final m in family)
          if (reach[m.id] case final r?
              when r.ntfy == 0 &&
                  (r.ownPush == null ||
                      now.difference(r.ownPush!) > const Duration(days: 2)))
            m,
      ];
      // Famio's own notifications reach an iPhone in the background only
      // through Apple's push service (paid developer account); until then
      // ntfy does.
      final iPhones = [
        for (final m in missing)
          if (devices[m.id]!.every((d) => d.startsWith('ios'))) m.displayName,
      ];
      steps.add(
        SetupStep(
          id: 'push',
          title: t('Benachrichtigungen erreichen alle'),
          done: missing.isEmpty,
          detail: [
            if (missing.isEmpty)
              t(
                'Jedes Mitglied mit Famio-App bekommt Alarme und Erinnerungen aufs Handy.',
              )
            else
              t(
                'Noch nicht erreichbar: {names}. In deren App die Benachrichtigungen einschalten (Famio-eigene oder ntfy).',
                {'names': missing.map((m) => m.displayName).join(', ')},
              ),
            if (iPhones.isNotEmpty)
              t(
                'Auf dem iPhone ({names}) geht das vorerst nur mit der ntfy-App.',
                {'names': iPhones.join(', ')},
              ),
            if (noApp.isNotEmpty)
              t('Ohne Famio-App: {names}.', {'names': noApp.join(', ')}),
          ].join(' '),
          where: t(
            'Einstellungen → Benachrichtigungen (in der jeweiligen App)',
          ),
        ),
      );
    }

    final job = backups;
    if (job == null) {
      steps.add(
        SetupStep(
          id: 'backup',
          title: t('Sicherung'),
          done: false,
          detail: t(
            'Die eingebaute Sicherung ist aus (FAMIO_BACKUP_DIR=off). Dann muss Proxmox, Home Assistant oder ein anderes Werkzeug das Datenverzeichnis sichern.',
          ),
          where: t('FAMIO_BACKUP_DIR in der Server-Konfiguration'),
        ),
      );
    } else {
      final newest = job.list().firstOrNull;
      final fresh =
          newest != null &&
          DateTime.now().difference(newest.at) < BackupJob.freshFor;
      // A backup that is fine by itself but starts no server helps nobody.
      final rehearsal = job.lastRehearsal;
      final starts = rehearsal == null || rehearsal.ok;
      final ok = fresh && newest.fullyVerified && starts;
      steps.add(
        SetupStep(
          id: 'backup',
          title: t('Sicherung'),
          done: ok,
          detail: ok
              ? t(
                  'Die letzte nächtliche Sicherung ist geprüft und lässt sich wiederherstellen. Für den Ernstfall eine Kopie außer Haus aufbewahren.',
                )
              : newest == null
              ? t(
                  'Noch keine Sicherung – die erste entsteht heute Nacht um 3 Uhr oder mit „Jetzt sichern“.',
                )
              : !fresh
              ? t(
                  'Die letzte Sicherung ist älter als einen Tag. Fehler: {error}.',
                  {'error': job.lastError ?? t('keiner gemeldet')},
                )
              // Kept despite its fault, e.g. contents the running data
              // lacks itself (#572): say what is wrong.
              : newest.check?.ok == false
              ? [
                  t('Die Prüfung der letzten Sicherung meldet: {problems}.', {
                    'problems': newest.check!.problems
                        .map(localizeServerText)
                        .join('; '),
                  }),
                  ...newest.check!.notes.map(localizeServerText),
                ].join(' ')
              : !starts
              ? t('Die Probe der Wiederherstellung meldet: {problems}', {
                  'problems': rehearsal.problems
                      .map(localizeServerText)
                      .join('; '),
                })
              : t(
                  'Die letzte Sicherung ist noch nicht oder nicht erfolgreich geprüft.',
                ),
          where: t('Server-Verwaltung → Status → Sicherungen'),
        ),
      );
    }

    // Swiss school holidays differ by municipality; Famio shows none there.
    final swiss = settings.country == FamilyCountry.ch;
    steps.add(
      SetupStep(
        id: 'region',
        title: swiss
            ? t('Kanton für Feiertage')
            : t('Bundesland für Feiertage'),
        done: s.holidayRegion != null,
        detail: s.holidayRegion != null
            ? swiss
                  ? t('Die Feiertage erscheinen im Kalender.')
                  : t('Feiertage und Schulferien erscheinen im Kalender.')
            : swiss
            ? t('Ohne Kanton zeigt der Kalender keine Feiertage.')
            : t(
                'Ohne Bundesland zeigt der Kalender keine Feiertage und Schulferien.',
              ),
        where: t('Server-Verwaltung → Einstellungen'),
      ),
    );
    final ignored = settings.ignoredSetupSteps;
    return _json({
      'steps': [
        for (final s in steps)
          (ignored.contains(s.id) ? s.copyWith(ignored: true) : s).toJson(),
      ],
    });
  }

  /// Leaves a setup step as it is, or shows it again.
  Future<Response> _ignoreSetupStep(Request request) async {
    final admin = _admin(request);
    final body = await _body(request);
    final id = body['id'];
    if (id is! String || !RegExp(r'^[A-Za-z][A-Za-z_-]{0,39}$').hasMatch(id)) {
      throw ApiException.badRequest('invalid_step', t('Unbekannter Punkt'));
    }
    final ignored = body['ignored'] == true;
    settings.ignoreSetupStep(id, ignored: ignored);
    _audit(
      admin,
      ignored
          ? 'hat den Einrichtungspunkt „$id“ ignoriert'
          : 'zeigt den Einrichtungspunkt „$id“ wieder an',
    );
    return _json({'ok': true});
  }

  /// Whether [url]'s host resolves to this machine itself.
  Future<bool> _pointsToItself(String url) async {
    try {
      final host = Uri.parse(url).host;
      final addresses = await hostLookup(
        host,
      ).timeout(const Duration(seconds: 3));
      final own = {
        for (final i in await NetworkInterface.list(includeLoopback: true))
          for (final a in i.addresses) a.address,
      };
      return addresses.any((a) => a.isLoopback || own.contains(a.address));
    } catch (_) {
      return false;
    }
  }

  /// Whether `<url>/api/health` answers as Famio within a few seconds.
  Future<bool> _reachesItself(String url) async {
    final client = selfCheckClient;
    if (client == null) return false;
    try {
      final base = Uri.parse(url.endsWith('/') ? url : '$url/');
      final response = await client
          .get(base.resolve('api/health'))
          .timeout(const Duration(seconds: 6));
      return response.statusCode == 200 &&
          response.body.contains('"name":"famio"');
    } catch (_) {
      return false;
    }
  }

  /// What connected apps only learn with their next sync: the family's
  /// time zone and the upload limit, which come with every sync, and the
  /// two-factor policy, which the next request enforces. The settings form
  /// sends all its fields, so only a real change makes the apps sync at
  /// once.
  (String, int, Object?) _syncedSettings() => (
    location.name,
    settings.maxUploadBytes,
    settings.effective.twoFactorRequired,
  );

  Future<Response> _adminSettings(Request request) async {
    final admin = _admin(request);
    final zone = location.name;
    final before = _syncedSettings();
    final changes = await _body(request);
    settings.update(changes);
    _audit(
      admin,
      'hat Servereinstellungen geändert: '
      '${changes.keys.join(', ')}',
    );
    // The apps reload their configuration with the member list.
    if (changes.containsKey('hiddenModules') ||
        changes.containsKey('holidayRegion') ||
        changes.containsKey('country')) {
      hub.notifyMembersChanged();
    }
    if (changes.containsKey('hiddenModules')) locations?.followModule();
    if (_syncedSettings() != before) hub.notifySettingsChanged();
    // Retention is a privacy boundary. Do not wait for the six-hour
    // housekeeping job when an administrator shortens it.
    if (changes.containsKey('locationHistoryDays')) {
      locations?.collectGarbage();
    }
    // Imported floating times depend on the zone.
    if (location.name != zone) importer?.subscriptionsChanged();
    return _json(_overview().toJson());
  }

  /// Sets every server setting back to its default (environment variables,
  /// add-on options). The parents' code for location sharing stays.
  Response _adminResetSettings(Request request) {
    final admin = _admin(request);
    final zone = location.name;
    final before = _syncedSettings();
    settings.reset();
    // Resetting may also shorten the effective retention.
    locations?.collectGarbage();
    _audit(admin, 'hat die Servereinstellungen auf Standard zurückgesetzt');
    hub.notifyMembersChanged();
    if (_syncedSettings() != before) hub.notifySettingsChanged();
    if (location.name != zone) importer?.subscriptionsChanged();
    return _json(_overview().toJson());
  }

  /// Deletes all of the family's data: every record (calendar, chat, lists,
  /// documents …), uploaded files, positions, calendar connections and
  /// feed links. Accounts stay, unless `removeMembers` also removes
  /// everybody but the admin. Needs the admin's password (if they have one)
  /// and [wipeConfirmation].
  Future<Response> _adminWipe(Request request) async {
    final signedIn = _admin(request);
    final body = await _body(request);
    var admin = _stillAdmin(request, signedIn);
    if (body['confirm'] != FamioApi.wipeConfirmation) {
      throw ApiException.badRequest(
        'confirmation_required',
        t('Zur Bestätigung „{word}“ eingeben', {
          'word': FamioApi.wipeConfirmation,
        }),
      );
    }
    if (!await _passwordRight(
      clientAddress.of(request),
      '#pw:${admin.id}',
      admin,
      body['password'],
    )) {
      throw ApiException(403, 'invalid_credentials', t('Passwort falsch'));
    }
    admin = _stillAdmin(request, admin);
    final removeMembers = body['removeMembers'] as bool? ?? false;
    // First, so nothing of the deletion reaches iCloud, Google & Co., nor
    // Bring! and Microsoft To Do; Paperless-ngx and PhotoVault would bring
    // their documents and photos back with the next sync.
    await caldav?.disconnectAll();
    await lists?.disconnectAll();
    await paperless?.configure(null);
    await photoVault?.disconnect();
    // After a run still going: it must not file into what is wiped.
    await mailInbox?.disconnect();
    admin = _stillAdmin(request, admin);
    final count = records.wipe();
    final fileCount = files.deleteAll();
    locations?.deleteAll();
    feeds.deleteAll();
    notices?.deleteAll();
    push?.forgetEventChanges();
    calendarAccess?.clearHidden();
    var memberCount = 0;
    if (removeMembers) {
      for (final m in accounts.members()) {
        if (m.id == admin.id) continue;
        invites?.revokeBy(m.id);
        // A care access ends with it: its devices learn so (#316).
        final carer = care?.isActive(m.id) ?? false;
        care?.remove(m.id);
        accounts.delete(m.id, reason: carer ? 'care_ended' : 'account_removed');
        memberCount++;
      }
    }
    compactDatabase?.call();
    _audit(
      admin,
      'hat alle Daten gelöscht ($count Einträge, $fileCount Dateien'
      '${removeMembers ? ', $memberCount Mitglieder' : ''})',
    );
    hub.notifyRev(records.currentRev);
    if (memberCount > 0) hub.notifyMembersChanged();
    importer?.subscriptionsChanged();
    return _json({
      'ok': true,
      'records': count,
      'files': fileCount,
      'members': memberCount,
    });
  }

  Response _adminUsers(Request request) {
    _admin(request);
    return _json({
      'users': [
        for (final u in accounts.adminUsers(
          currentToken: _bearer(request),
          serverVersion: serverVersion,
        ))
          u.toJson(),
      ],
    });
  }

  Future<Response> _adminUpdateUser(Request request, String id) async {
    final signedIn = _admin(request);
    final body = await _body(request);
    // Still an admin once the body is there (#373).
    var admin = _stillAdmin(request, signedIn);
    final before = accounts.byId(id);
    final role = body['role'] == null ? null : MemberRole.parse(body['role']);
    if (before != null &&
        before.isCarer &&
        ((role != null && role != before.role) ||
            body['isAdmin'] == true ||
            body['serviceAccess'] != null)) {
      // Its limits come with the access: it ends, someone else joins anew.
      throw ApiException.badRequest(
        'care_account',
        t(
          'Ein Betreuungszugang bleibt, wie er ist. Beende ihn und lade die Person neu ein.',
        ),
      );
    }
    if (id == admin.id &&
        before != null &&
        ((role != null && role != before.role) ||
            (body['isAdmin'] == false && before.isAdmin))) {
      // Who gives up their own rights confirms it with the password: a slip
      // on the role chips does not lock them out (#487).
      await _confirmPassword(request, admin, body: body);
      admin = _stillAdmin(request, admin);
    }
    final updated = accounts.update(
      id,
      username: body['username'] as String?,
      displayName: body['displayName'] as String?,
      isAdmin: body['isAdmin'] as bool?,
      color: body['color'] as int?,
      birthday: body.containsKey('birthday') ? body['birthday'] : _unchanged,
      role: role,
      serviceAccess: body['serviceAccess'] == null
          ? null
          : ServiceAccess.parse(body['serviceAccess']),
      relation: body.containsKey('relation') ? body['relation'] : _unchanged,
    );
    if (before != null &&
        updated.isService &&
        before.serviceAccess != updated.serviceAccess) {
      _audit(
        admin,
        'hat für ${_who(updated)} „${updated.serviceAccess.label}“ eingestellt',
      );
    }
    if (before != null && before.role != updated.role) {
      _audit(
        admin,
        'hat ${_who(updated)} die Rolle ${updated.role.label} gegeben',
      );
      // Guests share no location: their phones stop at their next report,
      // and what they measured is no longer shown (#614).
      if (updated.isGuest) {
        accounts.deleteSessions(id, onlyLocation: true, by: admin.id);
      }
      // Who sees shared calendars, Paperless documents and PhotoVault
      // pictures depends on the roles.
      // Applied at once from what is stored; the services may be
      // unreachable, their next run brings the rest up to date.
      final documents = paperless?.reapply() ?? false;
      final pictures = photoVault?.reapply() ?? false;
      // Guests share no busy times (#691).
      final busy = records.expireBusyTimes() > 0;
      if ((calendarAccess?.reapply() ?? false) ||
          documents ||
          pictures ||
          busy) {
        hub.notifyRev(records.currentRev);
      }
      unawaited(paperless?.sync());
      unawaited(photoVault?.sync());
    }
    if (before != null && before.isAdmin && !updated.isAdmin) {
      invites?.revokeBy(id);
    }
    if (before != null && before.isAdmin != updated.isAdmin) {
      _audit(
        admin,
        updated.isAdmin
            ? 'hat ${_who(updated)} zum Administrator gemacht'
            : 'hat ${_who(updated)} die Administratorrechte entzogen',
      );
    }
    hub.notifyMembersChanged();
    return _json(updated.toJson());
  }

  /// Sets a new password for a member, e.g. when they forgot theirs.
  /// Their other devices are signed out unless `signOut` is false.
  Future<Response> _adminResetPassword(Request request, String id) async {
    final signedIn = _admin(request);
    final body = await _body(request);
    final admin = _stillAdmin(request, signedIn);
    final target = accounts.byId(id);
    if (target == null) {
      throw ApiException(404, 'not_found', t('Mitglied nicht gefunden'));
    }
    if (target.id == admin.id) {
      throw ApiException(
        403,
        'own_account',
        t('Dein eigenes Passwort änderst du in den Einstellungen.'),
      );
    }
    await accounts.setPassword(
      id,
      body['password'] as String? ?? '',
      // Hashing takes its time: still an admin, still the member (#373)?
      beforeStoring: () {
        _stillAdmin(request, admin);
        if (accounts.byId(id) == null) {
          throw ApiException(404, 'not_found', t('Mitglied nicht gefunden'));
        }
      },
    );
    accounts.deleteAppPasswords(id);
    var signedOut = 0;
    if (body['signOut'] as bool? ?? true) {
      // The phones' location tokens too: parents need no code (#594).
      signedOut = accounts.deleteSessions(
        id,
        exceptToken: _bearer(request),
        by: admin.id,
      );
    }
    _audit(admin, 'hat das Passwort von ${_who(target)} zurückgesetzt');
    return _json({'ok': true, 'signedOut': signedOut});
  }

  Response _adminSignOut(Request request, String id, [String? sid]) {
    final admin = _admin(request);
    final count = accounts.deleteSessions(
      id,
      sessionId: sid,
      // "Sign out everywhere" on yourself keeps this device signed in.
      exceptToken: sid == null ? _bearer(request) : null,
      by: admin.id,
    );
    _audit(
      admin,
      'hat ${_who(accounts.byId(id))} auf $count Gerät(en) '
      'abgemeldet',
    );
    return _json({'ok': true, 'signedOut': count});
  }

  /// Settings every app needs, e.g. where map tiles come from.
  Response _config(Request request) {
    final member = _auth(request);
    return _json({
      'mapTileUrl': settings.effective.mapTileUrl,
      'mapProvider': settings.effective.mapProvider?.wire,
      'hiddenModules': settings.effective.hiddenModules ?? const [],
      'holidayRegion': settings.effective.holidayRegion,
      'country': settings.country.code,
      // Whether mails arrive in the inbox, and at which address.
      'mailInbox': ?mailInbox?.publicInfo(member),
    });
  }

  /// A carer gets themselves, the children they look after and the
  /// adults (to know whom to call): names, relation and role only – no user
  /// names, admin rights or birthdays (#316).
  Response _members(Request request) {
    final member = _auth(request);
    final scope = care?.scopeOf(member.id);
    return _json({
      'members': [
        for (final m in accounts.members())
          if (scope == null || m.id == member.id)
            m.toJson()
          else if (m.isAdult || (m.isChild && scope.memberIds.contains(m.id)))
            FamilyMember(
              id: m.id,
              username: '',
              displayName: m.displayName,
              color: m.color,
              role: m.role,
              relation: m.relation,
            ).toJson(),
      ],
      // For the adults' apps: whether a care access shows an entry (#722).
      if (care case final care? when member.isAdult)
        'care': [
          for (final info in [
            ...care.all(),
            for (final i in invites?.open() ?? const <Invite>[])
              if (i.care case final scope?)
                CareAccessInfo.invitation(scope: scope, createdBy: i.createdBy),
          ])
            care.knownTo(member.id, info).toJson(),
        ],
    });
  }

  Response _backupStatus(Request request) {
    _admin(request);
    final job = backups;
    return _json(
      job == null ? {'enabled': false} : {'enabled': true, ...job.status()},
    );
  }

  Future<Response> _backupNow(Request request) async {
    final admin = _admin(request);
    final job = backups;
    if (job == null) {
      throw ApiException.badRequest(
        'backups_off',
        t('Sicherungen sind ausgeschaltet (FAMIO_BACKUP_DIR=off)'),
      );
    }
    try {
      final backup = await job.run();
      _audit(admin, 'hat eine Sicherung erstellt');
      return _json(backup.toJson(), status: 201);
    } on StateError catch (e) {
      throw ApiException(409, 'backup_running', e.message);
    } catch (_) {
      throw ApiException(
        500,
        'backup_failed',
        t('Die Sicherung ist fehlgeschlagen: {error}', {
          'error': job.lastError,
        }),
      );
    }
  }

  /// The backup jobs and the backup a request names (the newest without).
  (BackupJob, String) _namedBackup(Request request) {
    final job = backups;
    if (job == null) {
      throw ApiException.badRequest(
        'backups_off',
        t('Sicherungen sind ausgeschaltet (FAMIO_BACKUP_DIR=off)'),
      );
    }
    final name =
        request.url.queryParameters['name'] ?? job.list().firstOrNull?.name;
    if (name == null || job.folder(name) == null) {
      throw ApiException(
        404,
        'backup_not_found',
        t('Keine Sicherung gefunden'),
      );
    }
    return (job, name);
  }

  /// Tries a backup (the newest without a name) and returns the result.
  Future<Response> _backupCheck(Request request) async {
    final admin = _admin(request);
    final (job, name) = _namedBackup(request);
    final check = await job.verify(name);
    _audit(admin, 'hat die Sicherung $name geprüft');
    return _json(check.toJson());
  }

  /// Starts a server with a copy of a backup and returns how it went (#712).
  Future<Response> _backupRehearse(Request request) async {
    final admin = _admin(request);
    final (job, name) = _namedBackup(request);
    try {
      final result = await job.rehearse(name);
      _audit(admin, 'hat die Wiederherstellung von $name geprobt');
      return _json(result.toJson());
    } on StateError catch (e) {
      throw ApiException(409, 'rehearsal_running', e.message);
    }
  }

  Future<Response> _createMember(Request request) async {
    _admin(request);
    final body = await _body(request);
    final hash = await accounts.hashPassword(
      body['password'] as String? ?? '',
      personal: [
        body['username'] as String? ?? '',
        body['displayName'] as String? ?? '',
      ],
    );
    // Body and hash take their time: still an admin (#373)?
    final admin = _stillAdmin(request, _admin(request));
    final member = accounts.create(
      username: body['username'] as String? ?? '',
      displayName: body['displayName'] as String? ?? '',
      passwordHash: hash,
      isAdmin: body['isAdmin'] as bool? ?? false,
      role: MemberRole.parse(body['role']),
    );
    _audit(
      admin,
      'hat ${_who(member)} angelegt'
      '${member.isAdmin ? ' (Administrator)' : ''}',
    );
    hub.notifyMembersChanged();
    // Calendars shared with the whole family but hidden for someone need
    // the newcomer in their audience.
    if (calendarAccess?.reapply() ?? false) hub.notifyRev(records.currentRev);
    return _json(member.toJson(), status: 201);
  }

  Future<Response> _deleteMember(Request request, String id) async {
    final admin = _admin(request);
    if (id == admin.id) {
      throw ApiException.badRequest(
        'self_delete',
        t('Du kannst dich nicht selbst löschen'),
      );
    }
    final target = accounts.byId(id);
    // A care access ends as when it runs out: its devices learn so, the
    // other admins hear of it (#316). It has no calendars or lists.
    if (care?.isActive(id) ?? false) {
      endCare(id, by: admin);
      return _json({'ok': true});
    }
    // First, so nothing of the deletion reaches their calendars and lists
    // in other apps (as when they delete their account themselves).
    await caldav?.disconnectUser(id);
    await lists?.disconnectMember(id);
    _stillAdmin(request, admin);
    records.purgeMember(id);
    invites?.revokeBy(id);
    accounts.delete(id);
    locations?.memberDeleted(id);
    if (target != null) _audit(admin, 'hat ${_who(target)} entfernt');
    hub.notifyMembersChanged();
    calendarAccess?.reapply();
    hub.notifyRev(records.currentRev);
    return _json({'ok': true});
  }
}
