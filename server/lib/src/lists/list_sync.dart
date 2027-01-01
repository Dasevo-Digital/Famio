import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:famio_shared/famio_shared.dart';
import 'package:http/http.dart' as http;
import 'package:sqlite3/sqlite3.dart';
import 'package:timezone/timezone.dart' as tz;

import '../background.dart';
import '../api_exception.dart';
import '../database.dart';
import '../family/repeating_tasks.dart';
import '../record_store.dart';
import 'bring.dart';
import 'list_provider.dart';
import 'ms_todo.dart';
import 'provider_http.dart';
import '../i18n.dart';

/// Keeps Famio's tasks and shopping lists in sync with lists in other apps
/// (Bring!, Microsoft To Do), in both directions. Each member connects their
/// own account and picks which Famio list goes with which list there.
///
/// Per entry the server remembers a fingerprint of the state both sides
/// last agreed on. Whichever side differs from it changed: its state wins
/// and goes to the other side. If both changed, the newer change wins (Famio
/// wins if the other app does not tell when it changed). Deletions travel
/// both ways. Writing the agreed state back prevents echoes.
class ListSync {
  ListSync({
    required this.db,
    required this.records,
    required this.timeZone,
    required this.onChanged,
    required this.enabled,
    this.location,
    http.Client? client,
    this.interval = const Duration(minutes: 5),
    this.requestTimeout = const Duration(seconds: 20),
    Duration connectTimeout = const Duration(seconds: 10),
    Duration retryDelay = const Duration(seconds: 2),
    this.providerFor,
    this.bringBase,
    this.graphBase,
    this.loginBase,
    this.log,
  }) : _client = ProviderHttpClient(
         client ?? ProviderHttpClient.connecting(connectTimeout),
         timeout: requestTimeout,
         retryDelay: retryDelay,
       );

  final Database db;
  final RecordStore records;

  /// The family's zone, for due dates sent to Microsoft To Do.
  final String Function() timeZone;

  /// Called after Famio data changed.
  final void Function() onChanged;

  /// Whether the family uses list connections at all (server setting).
  final bool Function() enabled;

  /// The family's zone, for advancing repeating tasks ticked off there.
  final tz.Location Function()? location;
  final Duration interval;

  /// How long one request to the other app may take, connecting included;
  /// then it is aborted.
  final Duration requestTimeout;

  /// Tests replace the providers; otherwise Bring! or Microsoft To Do.
  final ListProvider Function(String kind, Map<String, Object?> credentials)?
  providerFor;
  final Uri? bringBase;
  final Uri? graphBase;
  final Uri? loginBase;

  /// Writes a line to the server log (what a sync did, errors).
  final void Function(String line)? log;
  final http.Client _client;

  Timer? _timer;
  Timer? _poke;
  final _running = <String, Future<void>>{};

  /// Pending Microsoft sign-ins: flow id → member, client id, device code.
  final _deviceLogins =
      <
        String,
        ({
          String memberId,
          String clientId,
          String deviceCode,
          DateTime expires,
        })
      >{};

  static const tasksList = 'tasks';

  /// The app's end-to-end tests point Bring! and Microsoft To Do at a local
  /// stand-in (`FAMIO_TEST_LIST_SERVICES`, `app/tool/fake_list_services.py`):
  /// Bring! below `bring/`, Microsoft Graph below `graph/` and the Microsoft
  /// sign-in below `login/` of the returned address. Only an http(s)
  /// address on this computer counts (127.0.0.1, ::1, localhost), so the
  /// setting can never send what members type in (passwords, tokens) to
  /// another host; anything else gives null.
  static Uri? testServicesBase(String? text) {
    final uri = Uri.tryParse(text?.trim() ?? '');
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        !const {'127.0.0.1', '::1', 'localhost'}.contains(uri.host)) {
      return null;
    }
    return uri.path.endsWith('/') ? uri : uri.replace(path: '${uri.path}/');
  }

  void start() {
    _timer ??= Timer.periodic(interval, (_) => _syncSoon());
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
    _poke?.cancel();
  }

  /// Famio tasks or shopping items changed: sync soon (batched).
  void poke() {
    if (!enabled()) return;
    _poke?.cancel();
    _poke = Timer(const Duration(seconds: 5), _syncSoon);
  }

  void _syncSoon() => inBackground('listen', syncAll, log: log);

  Future<void> syncAll() async {
    if (!enabled()) return;
    for (final row in db.select('SELECT id FROM list_accounts')) {
      try {
        await syncAccount(row['id'] as String);
      } on Object {
        log?.call('[listen] Verbindung konnte nicht abgeglichen werden');
      }
    }
  }

  /// The client aborts each request after [requestTimeout]. A call can
  /// renew the token, make a request and repeat it, so this bound is larger;
  /// it only matters for providers that hang without HTTP.
  Future<T> _providerCall<T>(String provider, Future<T> Function() call) async {
    try {
      return await call().timeout(requestTimeout * 4);
    } on TimeoutException {
      throw ListProviderException(
        t('{provider} antwortet nicht rechtzeitig.', {'provider': provider}),
      );
    } on TransferTooLarge {
      throw ListProviderException(
        t('{provider} hat eine zu große Antwort geliefert.', {
          'provider': provider,
        }),
      );
    } on http.ClientException catch (e) {
      // Not reachable at all (also after the repeat): a different message
      // than an answer that does not come.
      throw ListProviderException(
        t('Keine Verbindung zu {provider}.', {'provider': provider}),
        detail: e.message,
      );
    }
  }

  Future<T> _callProvider<T>(
    ListProvider provider,
    Future<T> Function() call,
  ) => _providerCall(_label(provider), call);

  // --- accounts --------------------------------------------------------------

  void _checkEnabled() {
    if (!enabled()) {
      throw ApiException(
        403,
        'lists_disabled',
        t('Listen-Anbindungen sind in der Server-Verwaltung ausgeschaltet.'),
      );
    }
  }

  /// The member's connected accounts with their links and status.
  List<Map<String, Object?>> accounts(String memberId) => [
    for (final row in db.select(
      'SELECT * FROM list_accounts WHERE user_id = ? ORDER BY created_at',
      [memberId],
    ))
      _accountJson(row),
  ];

  Map<String, Object?> _accountJson(Row row) => {
    'id': row['id'],
    'provider': row['provider'],
    'name': row['name'],
    'lastSync': row['last_sync'],
    'lastError': row['last_error'],
    'links': [
      for (final l in db.select(
        'SELECT famio_list, remote_list, remote_name FROM list_links'
        ' WHERE account_id = ? ORDER BY famio_list',
        [row['id']],
      ))
        {
          'famioList': l['famio_list'],
          'remoteList': l['remote_list'],
          'remoteName': l['remote_name'],
        },
    ],
  };

  Row _account(String id, String memberId) {
    final row = db.select(
      'SELECT * FROM list_accounts WHERE id = ? AND user_id = ?',
      [id, memberId],
    ).firstOrNull;
    if (row == null) {
      throw ApiException(404, 'not_found', t('Verbindung nicht gefunden'));
    }
    return row;
  }

  Map<String, Object?> _store(
    String memberId,
    String provider,
    String name,
    Map<String, Object?> credentials,
  ) {
    final id = newId();
    db.execute(
      'INSERT INTO list_accounts (id, user_id, provider, name, credentials,'
      ' created_at) VALUES (?, ?, ?, ?, ?, ?)',
      [
        id,
        memberId,
        provider,
        name,
        jsonEncode(credentials),
        DateTime.now().millisecondsSinceEpoch,
      ],
    );
    return _accountJson(
      db.select('SELECT * FROM list_accounts WHERE id = ?', [id]).first,
    );
  }

  Future<Map<String, Object?>> connectBring(
    String memberId, {
    required String email,
    required String password,
  }) async {
    _checkEnabled();
    try {
      final credentials = await _providerCall(
        'Bring!',
        () => BringProvider.signIn(
          _client,
          email: email.trim(),
          password: password,
          base: bringBase,
        ),
      );
      return _store(memberId, 'bring', 'Bring! (${email.trim()})', credentials);
    } on ListProviderException catch (e) {
      throw ApiException(400, 'provider_error', e.message);
    }
  }

  /// First step of signing in to Microsoft: what the member has to do.
  Future<Map<String, Object?>> startMicrosoft(
    String memberId, {
    required String clientId,
  }) async {
    _checkEnabled();
    final id = clientId.trim();
    if (!RegExp(r'^[0-9a-fA-F-]{36}$').hasMatch(id)) {
      throw ApiException.badRequest(
        'invalid_client_id',
        t(
          'Die Client-ID (Anwendungs-ID) hat die Form 00000000-0000-0000-0000-000000000000.',
        ),
      );
    }
    try {
      final json = await _providerCall(
        'Microsoft To Do',
        () => MsTodoProvider.startDeviceLogin(
          _client,
          clientId: id,
          login: loginBase,
        ),
      );
      final flow = newId();
      _deviceLogins.removeWhere((_, f) => f.expires.isBefore(DateTime.now()));
      _deviceLogins[flow] = (
        memberId: memberId,
        clientId: id,
        deviceCode: '${json['device_code']}',
        expires: DateTime.now().add(
          Duration(seconds: (json['expires_in'] as num?)?.toInt() ?? 900),
        ),
      );
      return {
        'flow': flow,
        'userCode': json['user_code'],
        'verificationUri': json['verification_uri'],
        'interval': json['interval'] ?? 5,
      };
    } on ListProviderException catch (e) {
      throw ApiException(400, 'provider_error', e.message);
    }
  }

  /// Second step: `{status: pending}` until the member confirmed, then the
  /// new account.
  Future<Map<String, Object?>> pollMicrosoft(
    String memberId,
    String flow,
  ) async {
    final login = _deviceLogins[flow];
    if (login == null || login.memberId != memberId) {
      throw ApiException(404, 'not_found', t('Anmeldung nicht gefunden'));
    }
    try {
      final credentials = await _providerCall(
        'Microsoft To Do',
        () => MsTodoProvider.pollDeviceLogin(
          _client,
          clientId: login.clientId,
          deviceCode: login.deviceCode,
          login: loginBase,
        ),
      );
      if (credentials == null) return {'status': 'pending'};
      _deviceLogins.remove(flow);
      return {
        'status': 'done',
        'account': _store(memberId, 'mstodo', 'Microsoft To Do', credentials),
      };
    } on ListProviderException catch (e) {
      // Microsoft refused or the code expired; after a network problem the
      // member's next poll may still succeed.
      if (e.signedOut) _deviceLogins.remove(flow);
      throw ApiException(400, 'provider_error', e.message);
    }
  }

  /// Ends every connection, after the runs in progress: before all family
  /// data is deleted, so a later run does not delete the entries in the
  /// other apps too (as CalDAV does before a wipe).
  Future<void> disconnectAll() async {
    _poke?.cancel();
    while (_running.isNotEmpty) {
      await Future.wait([
        for (final run in _running.values) run.catchError((Object _) {}),
      ]);
    }
    _deviceLogins.clear();
    db.execute('DELETE FROM list_items');
    db.execute('DELETE FROM list_links');
    db.execute('DELETE FROM list_accounts');
  }

  /// Ends [memberId]'s connections, after their runs in progress: before
  /// their account and private entries go, so no run deletes those entries
  /// in the other apps as well.
  Future<void> disconnectMember(String memberId) async {
    final ids = [
      for (final row in db.select(
        'SELECT id FROM list_accounts WHERE user_id = ?',
        [memberId],
      ))
        row['id'] as String,
    ];
    for (final id in ids) {
      Future<void>? waited;
      for (
        var run = _running[id];
        run != null && !identical(run, waited);
        run = _running[id]
      ) {
        waited = run;
        await run.catchError((Object _) {});
      }
    }
    db.execute('DELETE FROM list_accounts WHERE user_id = ?', [memberId]);
  }

  void disconnect(String id, String memberId) {
    _account(id, memberId);
    db.execute('DELETE FROM list_accounts WHERE id = ?', [id]);
  }

  ListProvider _provider(Row account) {
    final kind = account['provider'] as String;
    final credentials = (jsonDecode(account['credentials'] as String) as Map)
        .cast<String, Object?>();
    if (providerFor case final factory?) return factory(kind, credentials);
    return switch (kind) {
      'bring' => BringProvider(_client, credentials, base: bringBase),
      _ => MsTodoProvider(
        _client,
        credentials,
        timeZone: timeZone(),
        graph: graphBase,
        login: loginBase,
      ),
    };
  }

  void _keepCredentials(String id, ListProvider provider) => db.execute(
    'UPDATE list_accounts SET credentials = ? WHERE id = ?',
    [jsonEncode(provider.credentials), id],
  );

  Future<List<Map<String, Object?>>> remoteLists(
    String id,
    String memberId,
  ) async {
    _checkEnabled();
    final account = _account(id, memberId);
    final provider = _provider(account);
    try {
      final lists = await _callProvider(provider, provider.lists);
      _keepCredentials(id, provider);
      return [for (final l in lists) l.toJson()];
    } on ListProviderException catch (e) {
      throw ApiException(400, 'provider_error', e.message);
    }
  }

  /// Which Famio list goes with which list there. [links]: `{famioList:
  /// 'tasks' or a shopping list id, remoteList, remoteName}`.
  void setLinks(String id, String memberId, List<Object?> links) {
    _checkEnabled();
    final account = _account(id, memberId);
    final bring = account['provider'] == 'bring';
    final linked = {
      for (final row in db.select(
        'SELECT famio_list FROM list_links WHERE account_id = ?',
        [id],
      ))
        row['famio_list'] as String,
    };
    final wanted = <String, (String, String)>{};
    for (final l in links) {
      if (l is! Map) continue;
      final famio = l['famioList'];
      final remote = l['remoteList'];
      if (famio is! String || remote is! String || remote.isEmpty) continue;
      if (famio == tasksList) {
        if (bring) {
          throw ApiException.badRequest(
            'invalid_link',
            t('Bring! kennt nur Einkaufslisten.'),
          );
        }
      } else {
        final list = records.get(Collections.shoppingLists, famio);
        if (list == null ||
            list.deleted ||
            !records.canAccess(list, memberId)) {
          // Linked before and gone since: the app sends it along with the
          // others, which could not be linked any more then (#699). It is
          // left out, and its link goes.
          if (linked.contains(famio)) continue;
          throw ApiException.badRequest(
            'invalid_link',
            t('Diese Einkaufsliste gibt es nicht.'),
          );
        }
      }
      wanted[famio] = (remote, '${l['remoteName'] ?? ''}');
    }
    db.execute('BEGIN');
    try {
      for (final row in db.select(
        'SELECT famio_list, remote_list FROM list_links WHERE account_id = ?',
        [id],
      )) {
        final famio = row['famio_list'] as String;
        if (wanted[famio]?.$1 != row['remote_list']) {
          // Another list there: start over, nothing is deleted.
          db.execute(
            'DELETE FROM list_links WHERE account_id = ? AND famio_list = ?',
            [id, famio],
          );
          db.execute(
            'DELETE FROM list_items WHERE account_id = ? AND famio_list = ?',
            [id, famio],
          );
        }
      }
      for (final MapEntry(key: famio, value: (remote, name))
          in wanted.entries) {
        db.execute(
          'INSERT INTO list_links (account_id, famio_list, remote_list,'
          ' remote_name) VALUES (?, ?, ?, ?) ON CONFLICT DO UPDATE SET'
          ' remote_name = excluded.remote_name',
          [id, famio, remote, name],
        );
      }
      db.execute('COMMIT');
    } catch (_) {
      rollBack(db);
      rethrow;
    }
  }

  // --- syncing ---------------------------------------------------------------

  /// Syncs one account; runs of the same account never overlap.
  /// [report]: log the outcome even if nothing changed (a member asked).
  Future<void> syncAccount(String id, {bool report = false}) {
    final previous = _running[id] ?? Future<void>.value();
    final next = previous.then((_) => _syncAccount(id, report: report));
    _running[id] = next;
    return next.whenComplete(() {
      if (identical(_running[id], next)) _running.remove(id);
    });
  }

  Future<void> _syncAccount(String id, {bool report = false}) async {
    if (!enabled()) return;
    final account = db.select('SELECT * FROM list_accounts WHERE id = ?', [
      id,
    ]).firstOrNull;
    if (account == null) return;
    final memberId = account['user_id'] as String;
    final provider = _provider(account);
    String? error;
    var changed = false;
    final links = db.select('SELECT * FROM list_links WHERE account_id = ?', [
      id,
    ]);
    if (report && links.isEmpty) {
      log?.call('[listen] ${_label(provider)}: keine Liste zugeordnet');
    }
    for (final link in links) {
      final stats = _SyncStats();
      final name = '${_label(provider)} „${link['remote_name']}“';
      try {
        changed |= await _syncLink(
          id,
          memberId,
          provider,
          link['famio_list'] as String,
          link['remote_list'] as String,
          stats,
        );
        if (report || stats.changes > 0) log?.call('[listen] $name: $stats');
        if (stats.unfit.firstOrNull case final title?) {
          error ??= stats.unfit.length == 1
              ? t(
                  '„{title}“ ist zu groß für Famio und wurde nicht übernommen.',
                  {'title': _short(title)},
                )
              : t(
                  '{count} Einträge sind zu groß für Famio und wurden nicht übernommen, zum Beispiel „{title}“.',
                  {'count': stats.unfit.length, 'title': _short(title)},
                );
        }
      } on ListProviderException catch (e) {
        error = e.message;
        log?.call(
          '[listen] $name: $error${e.detail == null ? '' : ' (${e.detail})'}',
        );
        if (e.signedOut) break;
      } on http.ClientException catch (e) {
        error = t('Keine Verbindung zu {provider}.', {
          'provider': _label(provider),
        });
        log?.call('[listen] $name: $error (${e.message})');
      } on Object {
        error = t('Unerwarteter Fehler beim Abgleich mit {provider}.', {
          'provider': _label(provider),
        });
        log?.call('[listen] $name: $error');
      }
    }
    _keepCredentials(id, provider);
    db.execute(
      'UPDATE list_accounts SET last_sync = ?, last_error = ? WHERE id = ?',
      [DateTime.now().millisecondsSinceEpoch, error, id],
    );
    if (changed) onChanged();
  }

  /// A title for a message: one that is too large may be all title.
  static String _short(String title) {
    final runes = title.trim().runes;
    return runes.length <= 60
        ? title.trim()
        : '${String.fromCharCodes(runes.take(60))}…';
  }

  static String _label(ListProvider p) =>
      p.kind == 'bring' ? 'Bring!' : 'Microsoft To Do';

  /// Syncs [famioList] with [remoteList]; true if Famio data changed.
  Future<bool> _syncLink(
    String accountId,
    String memberId,
    ListProvider provider,
    String famioList,
    String remoteList,
    _SyncStats stats,
  ) async {
    final isTasks = famioList == tasksList;
    final collection = isTasks ? Collections.tasks : Collections.shoppingItems;
    if (!isTasks) {
      final list = records.get(Collections.shoppingLists, famioList);
      // Also gone for whoever connected it once the list is no longer
      // theirs to see: their sync would take its items for deleted.
      if (list == null || list.deleted || !records.canAccess(list, memberId)) {
        stats.missing = true;
        return false;
      }
    }

    final remote = {
      for (final r in await _callProvider(
        provider,
        () => provider.items(remoteList),
      ))
        r.id: r,
    };
    stats.remote = remote.length;
    final links = {
      for (final row in db.select(
        'SELECT item_id, remote_id, hash FROM list_items'
        ' WHERE account_id = ? AND famio_list = ?',
        [accountId, famioList],
      ))
        row['item_id'] as String: (
          remote: row['remote_id'] as String,
          hash: row['hash'] as String,
        ),
    };
    final famio = {
      for (final r in records.all(collection, visibleToMember: memberId))
        if (isTasks || r.data['listId'] == famioList) r.id: r,
    };
    stats.famio = famio.length;
    final dueDates = isTasks && provider.hasDueDates;
    final steps = isTasks && provider.hasSteps;

    String hashOf(_State? s) => s == null ? '' : s.hash;
    _State? famioState(SyncRecord? r) => r == null || r.deleted
        ? null
        : _State.ofRecord(r, isTasks, dueDates: dueDates, steps: steps);
    _State remoteState(RemoteItem r) =>
        _State.ofRemote(r, dueDates: dueDates, steps: steps);

    final famioWrites = <SyncRecord>[];
    // Links that describe what Famio will hold once [famioWrites] are
    // stored. They wait for it: if a later call fails (Microsoft's 429,
    // say), the next run must still see Famio's old state as the linked
    // one, or it would take that for a change here and send it back.
    final afterWrite = <void Function()>[];
    void link(String itemId, String remoteId, _State state) => db.execute(
      'INSERT INTO list_items (account_id, famio_list, item_id, remote_id,'
      ' hash) VALUES (?, ?, ?, ?, ?) ON CONFLICT DO UPDATE SET'
      ' remote_id = excluded.remote_id, hash = excluded.hash',
      [accountId, famioList, itemId, remoteId, state.hash],
    );
    void unlink(String itemId) => db.execute(
      'DELETE FROM list_items WHERE account_id = ? AND famio_list = ?'
      ' AND item_id = ?',
      [accountId, famioList, itemId],
    );
    Future<void> push(String itemId, _State state, RemoteItem? there) async {
      stats.sent++;
      if (there == null) {
        final created = await _callProvider(
          provider,
          () => provider.create(remoteList, state.draft),
        );
        link(itemId, created.id, state);
      } else {
        await _callProvider(
          provider,
          () => provider.update(remoteList, there, state.draft),
        );
        link(itemId, provider.oneEntryPerTitle ? state.title : there.id, state);
      }
    }

    /// Items whose link goes once [famioWrites] are stored.
    final unlinking = <String>{};
    void unlinkAfterWrite(String itemId) {
      unlinking.add(itemId);
      afterWrite.add(() => unlink(itemId));
    }

    void pull(String itemId, RemoteItem there) {
      final record = _record(
        collection,
        itemId,
        there,
        records.get(collection, itemId),
        famioList,
        isTasks,
        steps: steps,
        dueDates: dueDates,
      );
      // One that Famio cannot store stays there and here as it is: it would
      // stop the whole list, this run and every later one (#467).
      if (!records.storable(record)) {
        stats.unfit.add(there.title);
        return;
      }
      stats.taken++;
      famioWrites.add(record);
      final state = remoteState(there);
      afterWrite.add(() => link(itemId, there.id, state));
    }

    // Bring! keeps one entry per name. Several entries here linked to the
    // same one there (added again in Famio while a ticked-off one was still
    // on the list, before 2.0.16) are one thing: the open, newest one stays.
    if (provider.oneEntryPerTitle) {
      final byRemote = <String, List<String>>{};
      for (final MapEntry(key: itemId, value: l) in links.entries) {
        (byRemote[l.remote] ??= []).add(itemId);
      }
      for (final ids in byRemote.values) {
        if (ids.length < 2) continue;
        final alive = [
          for (final id in ids)
            if (famio[id] case final r? when !r.deleted) r,
        ]..sort(_openNewestFirst);
        final keep = alive.firstOrNull?.id;
        for (final id in ids) {
          if (id == keep) continue;
          if (famio[id] case final r? when !r.deleted) {
            famioWrites.add(_tombstone(r));
            stats.merged++;
          }
          unlinkAfterWrite(id);
          links.remove(id);
        }
      }
    }

    final linkedRemote = <String>{};
    for (final MapEntry(key: itemId, value: l) in links.entries) {
      final record = famio[itemId] ?? records.get(collection, itemId);
      // No longer visible to this member: neither sent nor deleted.
      if (record != null &&
          !record.deleted &&
          !records.canAccess(record, memberId)) {
        continue;
      }
      final here = famioState(
        record != null && (isTasks || record.data['listId'] == famioList)
            ? record
            : null,
      );
      final there = remote[l.remote];
      linkedRemote.add(l.remote);
      final thereState = there == null ? null : remoteState(there);
      final hereChanged = hashOf(here) != l.hash;
      final thereChanged = hashOf(thereState) != l.hash;
      if (here == null && thereState == null) {
        unlink(itemId);
        continue;
      }
      if (!hereChanged && !thereChanged) continue;
      final famioWins =
          hereChanged &&
          (!thereChanged ||
              there?.modified == null ||
              (record?.updatedAt ?? 0) >=
                  there!.modified!.millisecondsSinceEpoch);
      if (famioWins) {
        if (here == null) {
          await _callProvider(
            provider,
            () => provider.delete(remoteList, there!),
          );
          stats.deleted++;
          unlink(itemId);
        } else {
          await push(itemId, here, there);
        }
      } else if (there == null) {
        if (record != null && !record.deleted) {
          famioWrites.add(_tombstone(record));
          stats.deleted++;
        }
        unlinkAfterWrite(itemId);
      } else {
        pull(itemId, there);
      }
    }

    // New on either side. Apps with one entry per name first pair up
    // entries of the same name, so a first sync creates no duplicates.
    // Done entries that are new on one side stay there: otherwise
    // connecting would copy all of Bring's "recently bought" or every
    // completed task over as ticked off clutter.
    final unlinkedRemote = [
      for (final r in remote.values)
        if (!linkedRemote.contains(r.id)) r,
    ];
    final byTitle = <String, RemoteItem>{
      if (provider.oneEntryPerTitle)
        for (final r in unlinkedRemote) r.title.trim().toLowerCase(): r,
    };
    // Other apps: an entry there just like a new one here (same title and
    // note) is that one – created by a run whose answer did not come in
    // time, or already on both sides when they were connected.
    String twinKey(String title, String note) =>
        '${title.trim().toLowerCase()}\n${note.trim()}';
    final twins = <String, List<RemoteItem>>{};
    if (!provider.oneEntryPerTitle) {
      for (final r in unlinkedRemote) {
        (twins[twinKey(r.title, r.note)] ??= []).add(r);
      }
    }
    final paired = <String>{};
    // Names linked there now (one entry per name): a new entry of the same
    // name here is that entry again. Entries just removed above are gone;
    // the database still has the links that go with them.
    final gone = {
      for (final w in famioWrites)
        if (w.deleted) w.id,
    };
    final linkedTitles = <String, String>{
      if (provider.oneEntryPerTitle)
        for (final row in db.select(
          'SELECT item_id, remote_id FROM list_items'
          ' WHERE account_id = ? AND famio_list = ?',
          [accountId, famioList],
        ))
          if (!unlinking.contains(row['item_id']))
            (row['remote_id'] as String).trim().toLowerCase():
                row['item_id'] as String,
    };
    for (final record in [...famio.values]) {
      if (links.containsKey(record.id) || gone.contains(record.id)) continue;
      final here = famioState(record)!;
      final title = here.title.trim().toLowerCase();
      if (linkedTitles[title] case final otherId?) {
        final other = gone.contains(otherId) ? null : famio[otherId];
        final otherState = famioState(other);
        if (!here.done && (otherState == null || otherState.done)) {
          // Bought before, needed again: the new entry takes over the one
          // there, the ticked-off one here goes.
          if (other != null && !other.deleted) {
            famioWrites.add(_tombstone(other));
            stats.merged++;
          }
          unlinkAfterWrite(otherId);
          linkedTitles[title] = record.id;
          await push(
            record.id,
            here,
            remote.values
                .where((r) => r.title.trim().toLowerCase() == title)
                .firstOrNull,
          );
        } else {
          // Still open (or this one is done): one entry is enough.
          famioWrites.add(_tombstone(record));
          stats.merged++;
        }
        continue;
      }
      final same = provider.oneEntryPerTitle
          ? byTitle[title]
          : twins[twinKey(here.title, here.note)]
                ?.where((r) => !paired.contains(r.id))
                .firstOrNull;
      if (same != null && paired.add(same.id)) {
        if (hashOf(here) == remoteState(same).hash) {
          // Already the same on both sides: only linked.
          link(record.id, same.id, here);
        } else if (here.done && !same.done) {
          // Still needed on one side beats bought long ago on the other.
          pull(record.id, same);
        } else {
          await push(record.id, here, same);
        }
      } else if (!here.done) {
        await push(record.id, here, null);
      }
    }
    for (final there in unlinkedRemote) {
      if (paired.contains(there.id) || there.done) continue;
      pull(newId(), there);
    }

    if (famioWrites.isEmpty) {
      for (final apply in afterWrite) {
        apply();
      }
      return false;
    }
    records.writeAs(memberId, famioWrites);
    for (final apply in afterWrite) {
      apply();
    }
    if (isTasks) {
      advanceRepeatingTasks(records, [
        for (final w in famioWrites) w.id,
      ], location: location?.call() ?? tz.local);
    }
    return true;
  }

  /// The steps there as Famio's checklist; steps of the same text keep
  /// their id (and so their place in open screens).
  static List<TaskStep> _checklist(
    List<RemoteStep> there,
    List<TaskStep> before,
  ) {
    final left = [...before];
    return [
      for (final step in there)
        if (step.text.trim().isNotEmpty)
          TaskStep(
            id: switch (left.indexWhere(
              (s) => s.text.trim() == step.text.trim(),
            )) {
              -1 => newId(),
              final i => left.removeAt(i).id,
            },
            text: step.text.trim(),
            done: step.done,
          ),
    ];
  }

  /// Open before ticked off, then the latest change first.
  static int _openNewestFirst(SyncRecord a, SyncRecord b) {
    final aDone = a.data['checked'] == true;
    final bDone = b.data['checked'] == true;
    if (aDone != bDone) return aDone ? 1 : -1;
    return b.updatedAt.compareTo(a.updatedAt);
  }

  static SyncRecord _tombstone(SyncRecord r) => SyncRecord(
    collection: r.collection,
    id: r.id,
    data: const {},
    deleted: true,
    updatedAt: _after(r),
  );

  static int _after(SyncRecord? r) {
    final now = DateTime.now().millisecondsSinceEpoch;
    return r == null || r.updatedAt < now ? now : r.updatedAt + 1;
  }

  static SyncRecord _record(
    String collection,
    String id,
    RemoteItem there,
    SyncRecord? previous,
    String famioList,
    bool isTasks, {
    required bool steps,
    required bool dueDates,
  }) {
    final live = previous != null && !previous.deleted ? previous : null;
    final Map<String, Object?> data;
    if (isTasks) {
      final task = live == null ? null : Task.fromRecord(live);
      data = (task ?? Task(id: id, title: '', createdAt: DateTime.now()))
          .copyWith(
            title: there.title,
            notes: there.note,
            done: there.done,
            // An app with due dates says when (or that there is none);
            // without them Famio keeps its own.
            due: dueDates ? there.due : task?.due,
            completedAt: there.done
                ? (task?.completedAt ?? DateTime.now())
                : null,
            checklist: steps
                ? _checklist(there.steps, task?.checklist ?? const [])
                : null,
          )
          .toData();
    } else {
      final item = live == null ? null : ShoppingItem.fromRecord(live);
      data = ShoppingItem(
        id: id,
        listId: famioList,
        name: there.title,
        quantity: there.note,
        checked: there.done,
        category: item?.category ?? '',
        memberId: item?.memberId,
      ).toData();
    }
    return SyncRecord(
      collection: collection,
      id: id,
      data: {
        ...SyncRecord.keepExternal(data, live),
        SyncRecord.visibilityKey: ?live?.visibleTo,
      },
      updatedAt: _after(previous),
    );
  }
}

/// What one sync of a link did, for the server log.
class _SyncStats {
  int famio = 0;
  int remote = 0;
  int sent = 0;
  int taken = 0;
  int deleted = 0;

  /// Entries here that were one entry there (see [ListProvider.oneEntryPerTitle]).
  int merged = 0;

  /// Titles of entries there that Famio cannot store (too large).
  final unfit = <String>[];
  bool missing = false;

  int get changes => sent + taken + deleted + merged;

  @override
  String toString() => missing
      ? t('die Famio-Liste gibt es nicht mehr')
      : t(
              'Famio {famio}, dort {remote} Einträge; {sent} gesendet, {taken} übernommen, {deleted} gelöscht',
              {
                'famio': famio,
                'remote': remote,
                'sent': sent,
                'taken': taken,
                'deleted': deleted,
              },
            ) +
            (merged == 0
                ? ''
                : t(', {merged} doppelte zusammengeführt', {
                    'merged': merged,
                  })) +
            (unfit.isEmpty
                ? ''
                : t(', {count} zu groß für Famio', {'count': unfit.length}));
}

/// What both sides compare: title, note (quantity), done, due day and the
/// steps of a task.
class _State {
  _State(this.title, this.note, this.done, this.due, [this.steps = const []]);

  factory _State.ofRecord(
    SyncRecord r,
    bool isTasks, {
    required bool dueDates,
    required bool steps,
  }) {
    if (isTasks) {
      final t = Task.fromRecord(r);
      // A day in a year no calendar has is none the other app takes (#717).
      final due = dueDates && datesInRange(r) ? t.due : null;
      return _State(t.title, t.notes, t.done, due, [
        if (steps)
          for (final s in t.checklist)
            if (s.text.trim().isNotEmpty) (text: s.text.trim(), done: s.done),
      ]);
    }
    final i = ShoppingItem.fromRecord(r);
    return _State(i.name, i.quantity, i.checked, null);
  }

  factory _State.ofRemote(
    RemoteItem r, {
    required bool dueDates,
    required bool steps,
  }) => _State(r.title, r.note, r.done, dueDates ? r.due : null, [
    if (steps)
      for (final s in r.steps)
        if (s.text.trim().isNotEmpty) (text: s.text.trim(), done: s.done),
  ]);

  final String title;
  final String note;
  final bool done;
  final DateTime? due;
  final List<StepDraft> steps;

  /// Without steps the same as before steps were compared, so links made
  /// earlier stay quiet.
  String get hash => sha1
      .convert(
        utf8.encode(
          jsonEncode([
            title.trim(),
            note.trim(),
            done,
            due?.toIso8601String().substring(0, 10),
            if (steps.isNotEmpty)
              [
                for (final s in steps) [s.text, s.done],
              ],
          ]),
        ),
      )
      .toString();

  ItemDraft get draft =>
      ItemDraft(title: title, note: note, done: done, due: due, steps: steps);
}
