import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:math';

import 'package:famio_shared/famio_shared.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import 'api_client.dart';
import 'client_texts.dart';
import 'device_storage.dart';
import 'local_store.dart';
import 'platform/net.dart';

enum SyncState { idle, syncing, offline, unauthorized, attention }

class SyncStatus {
  const SyncStatus(this.state, {this.lastSync, this.message});

  final SyncState state;
  final DateTime? lastSync;
  final String? message;
}

/// Offline-first data access: every write lands in the [LocalStore] first and
/// is pushed in the background. Remote changes arrive through `/api/sync`,
/// triggered by WebSocket hints, a periodic timer and local writes.
class SyncEngine {
  SyncEngine({
    required this.store,
    required this.api,
    required this.memberId,
    this.pollInterval = const Duration(minutes: 1),
    this.connectedPollInterval = const Duration(minutes: 10),
  }) {
    _clockOffset = int.tryParse(store.getMeta('clockOffset') ?? '') ?? 0;
    try {
      final saved = jsonDecode(store.getMeta('blockedChanges') ?? '[]') as List;
      for (final value in saved) {
        final issue = SyncWriteIssue.fromJson((value as Map).cast());
        _blocked[(issue.collection, issue.id)] = issue;
      }
    } on FormatException {
      _blocked.clear();
      store.setMeta('blockedChanges', null);
    } on TypeError {
      _blocked.clear();
      store.setMeta('blockedChanges', null);
    }
    try {
      final rules = store.getMeta('familyTimeZoneRules');
      if (rules != null) _useZoneRules((jsonDecode(rules) as Map).cast());
    } on FormatException {
      store.setMeta('familyTimeZoneRules', null);
    } on TypeError {
      store.setMeta('familyTimeZoneRules', null);
    }
    final cached = store.getMeta('members');
    if (cached != null) {
      _members = [
        for (final m in jsonDecode(cached) as List)
          FamilyMember.fromJson((m as Map).cast()),
      ];
    }
    if (store.getMeta(_careKey) case final care?) {
      _careAccesses = [
        for (final c in jsonDecode(care) as List)
          CareAccessInfo.fromJson((c as Map).cast()),
      ];
    }
  }

  final LocalStore store;
  final FamioApiClient api;

  /// The logged-in member, recorded as editor of local changes.
  final String memberId;

  /// How often to sync without the WebSocket (it tells about changes).
  final Duration pollInterval;

  /// Safety net while the WebSocket is up; its hints normally come first.
  final Duration connectedPollInterval;

  static const _pushBatch = 500;

  /// Bytes of records per push request: the server takes up to 16 MiB,
  /// and many large entries (long notes, recognised document texts) in one
  /// batch of [_pushBatch] went over it – then nothing arrived any more
  /// (#426).
  static const _pushBytes = 4 * 1024 * 1024;

  /// What a record adds to a request besides its data.
  static const _recordOverhead = 256;

  final _changes = StreamController<Set<String>>.broadcast();
  final _status = StreamController<SyncStatus>.broadcast();
  final _refusals = StreamController<void>.broadcast();
  final _refused = <SyncWriteIssue>[];

  /// Own edits the server turned down (this member may not make them,
  /// code `not_allowed`) or kept only partly (code `partly_kept`, #550)
  /// since they were last taken; the stored versions are back on the
  /// device. Older servers do not tell (#539).
  List<SyncWriteIssue> takeRefusedChanges() {
    final taken = [..._refused];
    _refused.clear();
    return taken;
  }

  /// Fires when [takeRefusedChanges] has something new.
  Stream<void> get refusedChanges => _refusals.stream;

  final _storageFailures = StreamController<DeviceStorageException>.broadcast();

  /// What was entered could not be kept on this device (see [put]).
  Stream<DeviceStorageException> get storageFailures => _storageFailures.stream;

  var _currentStatus = const SyncStatus(SyncState.idle);

  /// Collections the server does not know yet; their edits stay local until
  /// the server is updated (retried on the next app start).
  final _unsupported = <String>{};
  final _blocked = <(String, String), SyncWriteIssue>{};
  final _readable = Expando<bool>();
  var _clockOffset = 0;
  String? _zoneKey;

  /// The app bundles no zone database; it calculates with the rules the
  /// server sent for the family's zone.
  bool _useZoneRules(Map<String, Object?> rules) {
    if (!registerCalendarZone(rules)) return false;
    _zoneKey = rules['key'] as String?;
    return true;
  }

  var _members = <FamilyMember>[];
  Future<void>? _running;
  var _again = false;
  var _started = false;
  Timer? _poll;
  Timer? _reconnect;
  Timer? _debounce;
  WebSocketChannel? _socket;
  var _socketUp = false;

  /// Change hints arrive over the WebSocket right now (polling is rare).
  bool get live => _socketUp;

  String? get familyTimeZone => store.getMeta('familyTimeZone');
  FamilyCalendar get calendar => FamilyCalendar(familyTimeZone);

  /// Unknown on older servers: use the absolute supported bound; the server
  /// still enforces its configured limit on streamed uploads.
  int get maxUploadBytes =>
      (int.tryParse(store.getMeta('maxUploadBytes') ?? '') ??
              4096 * 1024 * 1024)
          .clamp(1, 4096 * 1024 * 1024);
  var _lastSync = DateTime.fromMillisecondsSinceEpoch(0);

  /// The last attempt and how many failed in a row: a lasting error is
  /// retried less and less often while the WebSocket is up.
  var _lastAttempt = DateTime.fromMillisecondsSinceEpoch(0);
  var _failedSyncs = 0;

  /// 1, 2, 4, 8 minutes after failed attempts, then [connectedPollInterval].
  Duration get _retryWait {
    final wait = pollInterval * (1 << (max(_failedSyncs, 1) - 1).clamp(0, 4));
    return wait < connectedPollInterval ? wait : connectedPollInterval;
  }

  var _reconnectDelay = const Duration(seconds: 2);

  /// Emits the set of collection names whose content changed.
  Stream<Set<String>> get changes => _changes.stream;

  Stream<SyncStatus> get statusChanges => _status.stream;
  SyncStatus get status => _currentStatus;

  /// The family: without service accounts (e.g. Home Assistant), which
  /// only show up as authors ([allMembers]).
  List<FamilyMember> get members => [
    for (final m in _members)
      if (!m.isService || m.id == memberId) m,
  ];

  List<FamilyMember> get allMembers => _members;

  /// What the care accesses and open invitations to one share, as far as an
  /// adult sees it too (#722): to say before saving whether a carer gets an
  /// entry. Null if it is not known: for children, and from older servers.
  List<CareAccessInfo>? get careAccesses => _careAccesses;
  List<CareAccessInfo>? _careAccesses;
  static const _careKey = 'careAccesses';

  FamilyMember? get _own {
    for (final m in _members) {
      if (m.id == memberId) return m;
    }
    return null;
  }

  int get lastRev => int.tryParse(store.getMeta('lastRev') ?? '') ?? 0;

  /// Current time on the server's clock, in ms since epoch.
  int get now => DateTime.now().millisecondsSinceEpoch + _clockOffset;

  // --- data access ----------------------------------------------------------

  /// Live (non-deleted) records of [collection]: a list read again only
  /// after the collection changed (see [memo]), not to be changed.
  Iterable<SyncRecord> records(String collection) => memo(
    'records',
    [collection],
    () => UnmodifiableListView([
      for (final local in store.all(collection))
        if (!local.record.deleted && _valid(local.record)) local.record,
    ]),
  );

  final _memos = <String, ({List<int> versions, Object? value})>{};

  /// The value [compute] made from [collections], kept until one of them
  /// changes in the store. Unlike a memo told by [changes], which arrive
  /// a moment later, it is never stale: right after a write, a failed
  /// transaction or a full download the versions differ and it is
  /// computed again. [key] names the computation together with everything
  /// else it depends on (a parser, the family's zone, the language).
  ///
  /// Screens read the same data many times per change (the start page,
  /// each chat of the chat list), and the family's records are many: with
  /// years of chat, logs and bookings, parsing them all on every location
  /// report of a phone cost far more than drawing.
  ///
  /// The value is shared between all callers: lists from it are copied
  /// before they are changed.
  T memo<T>(String key, List<String> collections, T Function() compute) {
    final fullKey = '$key ${collections.join(',')}';
    final versions = [for (final c in collections) store.version(c)];
    final entry = _memos[fullKey];
    if (entry != null && _sameVersions(entry.versions, versions)) {
      return entry.value as T;
    }
    final value = compute();
    _memos[fullKey] = (versions: versions, value: value);
    return value;
  }

  static bool _sameVersions(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  /// [records] of [collection] parsed with [parse] (and in the order of
  /// [sort]), once per change of the collection; of the records only the
  /// changed ones are parsed again. [key] tells the parsers of a
  /// collection apart, and anything else they depend on. The list and the
  /// objects in it are shared: copy the list to change it, never change
  /// the objects.
  List<T> parsed<T>(
    String collection,
    String key,
    T Function(SyncRecord) parse, {
    int Function(T a, T b)? sort,
  }) => memo('parsed $key', [collection], () {
    final known = _parsedBy('$collection $key');
    final list = [
      for (final r in records(collection))
        (known[r] ??= parse(r) as Object?) as T,
    ];
    if (sort != null) list.sort(sort);
    return List<T>.unmodifiable(list);
  });

  /// What [parsed] made of each record, per parser (#663): one new chat
  /// message must not read the 15,000 before it again. A changed record is
  /// another object, so nothing here is ever stale, and what was made of a
  /// record goes with it.
  final _parsedRecords = <String, Expando<Object>>{};
  String? _parsedZone;

  Expando<Object> _parsedBy(String key) {
    // Times are read in the family's zone and in the device's: after a
    // change of either (a trip, daylight saving) everything is read anew.
    final zone = '$calendarKey ${DateTime.now().timeZoneOffset.inMinutes}';
    if (zone != _parsedZone) {
      _parsedRecords.clear();
      _parsedZone = zone;
    }
    return _parsedRecords[key] ??= Expando(key);
  }

  /// What a calendar computed in the family's zone depends on, for [memo]
  /// keys: its name and the rules this device has for it.
  String get calendarKey => '${familyTimeZone ?? ''} ${_zoneKey ?? ''}';

  bool _valid(SyncRecord r) => _readable[r] ??= recordDataIsValid(r);

  /// Editable local contents that the server could not accept yet.
  List<SyncRecord> get blockedChanges => [
    for (final local in store.dirty)
      if (_isBlocked(local.record)) local.record,
  ];

  bool _isBlocked(SyncRecord r) =>
      _blocked[(r.collection, r.id)]?.updatedAt == r.updatedAt;

  /// Why [r] is among [blockedChanges]: `too_large` (more than
  /// [SyncRecord.maxDataBytes]), `invalid_file_reference` (an attachment
  /// no longer shared) or what else the server said; null if it is not.
  String? blockedReason(SyncRecord r) =>
      _isBlocked(r) ? _blocked[(r.collection, r.id)]!.code : null;

  /// Code of a change held back for its size, here or by the server.
  static const tooLarge = 'too_large';

  final _bytes = Expando<int>();

  int _dataBytes(SyncRecord r) => _bytes[r] ??= SyncRecord.dataBytes(r.data);

  bool _fits(SyncRecord r) => _dataBytes(r) <= SyncRecord.maxDataBytes;

  /// Changes too large for the server wait here as [blockedChanges] (until
  /// edited), and the rest is sent: one of them refused the whole push
  /// before (#426). Not deletions, which only lose their copy for the
  /// bin ([_sendable]).
  void _holdBackTooLarge() {
    var held = false;
    for (final local in store.dirty) {
      final r = local.record;
      if (r.deleted || _isBlocked(r) || !_valid(r) || _fits(r)) continue;
      _blocked[(r.collection, r.id)] = SyncWriteIssue(
        collection: r.collection,
        id: r.id,
        updatedAt: r.updatedAt,
        code: tooLarge,
      );
      held = true;
    }
    if (held) _saveBlocked();
  }

  /// Whether [existing] can go along with its deletion, for the bin: only
  /// a valid record the server takes. Without the copy, the deletion
  /// still counts.
  bool _snapshotFits(SyncRecord existing) =>
      _valid(existing) && _fits(existing);

  /// [r] as it is sent. A deletion kept by an older version may carry a
  /// copy the server cannot take (too large, invalid): it goes without.
  SyncRecord _sendable(SyncRecord r) {
    if (!r.deleted || !r.data.containsKey('deletionSnapshot')) return r;
    final snapshot = r.data['deletionSnapshot'];
    if (snapshot is Map &&
        _snapshotFits(
          SyncRecord(
            collection: r.collection,
            id: r.id,
            data: snapshot.cast<String, Object?>(),
            updatedAt: r.updatedAt,
          ),
        )) {
      return r;
    }
    return r.copyWith(
      data: {
        for (final e in r.data.entries)
          if (e.key != 'deletionSnapshot') e.key: e.value,
      },
    );
  }

  void _saveBlocked() {
    _blocked.removeWhere((key, issue) {
      final local = store.get(key.$1, key.$2);
      return local == null ||
          !local.dirty ||
          local.record.updatedAt != issue.updatedAt;
    });
    store.setMeta(
      'blockedChanges',
      jsonEncode([for (final issue in _blocked.values) issue.toJson()]),
    );
  }

  /// Explicit retry, e.g. after a file was shared again. Polling keeps
  /// receiving other changes without resending an unchanged blocked edit.
  Future<void> retryBlockedChanges() {
    _blocked.clear();
    _saveBlocked();
    return sync();
  }

  SyncRecord? record(String collection, String id) {
    final r = store.get(collection, id)?.record;
    return r == null || r.deleted || !_valid(r) ? null : r;
  }

  AssignmentDecision? assignmentDecision(AssignmentRequest request) {
    final reply = record(Collections.assignmentResponses, request.id);
    if (reply == null) return null;
    final response = AssignmentResponse.fromRecord(reply);
    return response.fingerprint == request.fingerprint
        ? response.decision
        : null;
  }

  void respondToAssignment(
    AssignmentRequest request,
    AssignmentDecision decision,
  ) {
    if (request.memberId != memberId) throw StateError('Not your assignment');
    put(
      Collections.assignmentResponses,
      request.id,
      AssignmentResponse(
        targetCollection: request.target.collection,
        targetId: request.target.id,
        memberId: memberId,
        kind: request.kind,
        fingerprint: request.fingerprint,
        decision: decision,
        occurrence: request.occurrence,
      ).toData(),
    );
  }

  /// Throws a [DeviceStorageException] if this device cannot keep it (no
  /// room left). Then nothing of it is there, a form stays as it is, and
  /// [storageFailures] tells it; not when it is [quiet], for what nobody
  /// asked to be saved.
  void put(
    String collection,
    String id,
    Map<String, Object?> data, {
    bool quiet = false,
  }) => _write(collection, id, data, deleted: false, quiet: quiet);

  void delete(String collection, String id, {bool quiet = false}) =>
      _write(collection, id, const {}, deleted: true, quiet: quiet);

  void _write(
    String collection,
    String id,
    Map<String, Object?> data, {
    required bool deleted,
    bool quiet = false,
  }) {
    final existing = store.get(collection, id)?.record;
    // Strictly increasing per record, even if the clock jumps backwards.
    final updatedAt = max(now, (existing?.updatedAt ?? 0) + 1);
    _orTell(() {
      store.put(
        SyncRecord(
          collection: collection,
          id: id,
          data: deleted
              ? {
                  // The server's trash keeps it; without one there is none.
                  if (!local &&
                      existing != null &&
                      !existing.deleted &&
                      {
                        Collections.tasks,
                        Collections.notes,
                        Collections.events,
                        Collections.documents,
                      }.contains(collection) &&
                      _snapshotFits(existing))
                    'deletionSnapshot': existing.data,
                }
              : SyncRecord.keepExternal(data, existing),
          deleted: deleted,
          updatedAt: updatedAt,
          updatedBy: memberId,
          rev: existing?.rev ?? 0,
        ),
        dirty: true,
      );
    }, quiet: quiet);
    if (_blocked.remove((collection, id)) != null) _saveBlocked();
    _changes.add({collection});
    if (local) return;
    // Batch quick successive edits (typing, ticking off items) into one push.
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), () => sync());
  }

  /// Keeps something on this device, or tells that it could not.
  void _orTell(void Function() keep, {bool quiet = false}) {
    try {
      keep();
    } on DeviceStorageException catch (e) {
      if (!quiet && !_storageFailures.isClosed) _storageFailures.add(e);
      rethrow;
    }
  }

  // --- lifecycle ------------------------------------------------------------

  /// Famio without a server (#635): everything stays in [store] on this
  /// device. Nothing is sent or fetched; what is written stays "not sent"
  /// there, so a server connected later could take it over.
  bool get local => api.isLocal;

  /// The family of Famio without a server: the profiles kept on this
  /// device (a server's member list otherwise, see [refreshMembers]).
  void setLocalMembers(List<FamilyMember> members) {
    if (!local) throw StateError('Only without a server');
    _orTell(
      () => store.setMeta(
        'members',
        jsonEncode([for (final m in members) m.toJson()]),
      ),
    );
    _members = [...members];
    _changes.add({'members'});
  }

  /// Starts background sync: WebSocket hints plus a periodic fallback.
  void start() {
    if (_started) return;
    _started = true;
    // Nothing to talk to.
    if (local) return;
    _poll = Timer.periodic(pollInterval, (_) {
      // The WebSocket's hints replace polling only while syncing works;
      // a failed attempt is retried on every tick (#534).
      if (_socketUp) {
        final now = DateTime.now();
        if (lastError == null
            ? now.difference(_lastSync) < connectedPollInterval
            // A little slack: the tick may come a moment early.
            : now.difference(_lastAttempt) < _retryWait - pollInterval ~/ 10) {
          return;
        }
      }
      sync();
    });
    _connect();
    refreshMembers();
    sync();
  }

  /// The app is in the foreground again: the phone may have cut the
  /// WebSocket meanwhile, so catch up now instead of on the next timer.
  void resumed() {
    if (!_started || local) return;
    if (!_socketUp) {
      _reconnect?.cancel();
      _reconnectDelay = const Duration(seconds: 2);
      if (_socket == null) _connect();
    }
    sync();
  }

  Future<void> stop() async {
    _started = false;
    _poll?.cancel();
    _reconnect?.cancel();
    _debounce?.cancel();
    final socket = _socket;
    _socket = null;
    _socketUp = false;
    // Closing waits for the server's answer, which never comes when the
    // connection broke on the way: signing out (also from another device)
    // waited for good, and the session, its keychain entry and the
    // device's data stayed.
    await socket?.sink.close().timeout(socketCloseWait, onTimeout: () {});
    await _running;
  }

  /// How long [stop] waits for the server to confirm closing the socket.
  static const socketCloseWait = Duration(seconds: 2);

  Future<void> dispose() async {
    await stop();
    await _changes.close();
    await _status.close();
    await _refusals.close();
    await _storageFailures.close();
  }

  Future<void> refreshMembers() async {
    if (local) return;
    try {
      final before = _own;
      final (:members, :care) = await api.family();
      // The engine may have been disposed while the answer was on its way
      // (sign-out, a test's tear-down): then neither store nor streams
      // take anything any more.
      if (_changes.isClosed) return;
      _members = members;
      _careAccesses = care;
      store.setMeta(
        'members',
        jsonEncode([for (final m in _members) m.toJson()]),
      );
      store.setMeta(
        _careKey,
        care == null ? null : jsonEncode([for (final c in care) c.toJson()]),
      );
      _changes.add({'members'});
      final after = _own;
      // A new role (or service access) changes what this device may keep:
      // syncing now lets the server notice the new scope, send everything
      // again and the engine drop what is no longer allowed (#535). Only
      // while syncing in the background, as for the server's other hints.
      if (_started &&
          before != null &&
          after != null &&
          (before.role != after.role ||
              before.serviceAccess != after.serviceAccess)) {
        unawaited(sync());
      }
    } on ApiError catch (e) {
      if (e.isUnauthorized) {
        // The app asks why (an account removed, say) when it signs out.
        lastError = e;
        _setStatus(SyncState.unauthorized, e.message);
      }
    }
  }

  /// How many entries somebody made here that the server does not have yet
  /// (see [Collections.derived]).
  int get unsentChanges => store.dirty
      .where((d) => !Collections.derived.contains(d.record.collection))
      .length;

  /// Whether the server takes [collection], as far as this device knows: an
  /// older one does not know a newer collection, its records stay here.
  bool serverTakes(String collection) => !_unsupported.contains(collection);

  /// Where a carer's app keeps its last page (#316): not family data the
  /// sync brings, but no less private (see [keepOnlyUnsent]).
  static const careSheetKey = 'careSheet';

  /// What stays of a session that ended elsewhere (#560): only the changes
  /// this device has not sent yet. The rest of the family's data and what
  /// the device knew of the family (its members, where syncing stood) go;
  /// opened again, the store first downloads everything anew. For a
  /// stopped engine, before its store is closed.
  void keepOnlyUnsent() {
    store.transaction(() {
      for (final (collection, id) in [...store.keys]) {
        if (Collections.derived.contains(collection) ||
            !(store.get(collection, id)?.dirty ?? false)) {
          store.remove(collection, id);
        }
      }
      for (final key in const [
        'lastRev',
        'syncScope',
        'syncReset',
        'members',
        _careKey,
        'blockedChanges',
        careSheetKey,
      ]) {
        store.setMeta(key, null);
      }
    });
    store.compact();
  }

  // --- sync -----------------------------------------------------------------

  /// Pushes local changes and pulls remote ones. Concurrent calls are merged:
  /// a call during a running sync schedules exactly one follow-up run.
  Future<void> sync() {
    if (local) return Future.value();
    if (_running != null) {
      _again = true;
      return _running!;
    }
    return _running = _syncLoop().whenComplete(() => _running = null);
  }

  Future<void> _syncLoop() async {
    do {
      _again = false;
      await _syncOnce();
    } while (_again &&
        (_currentStatus.state == SyncState.idle ||
            _currentStatus.state == SyncState.attention));
  }

  Future<void> _syncOnce() async {
    _setStatus(SyncState.syncing);
    // Only a successful sync is a recent one: after a failed attempt the
    // poll retries even while the WebSocket is up (#534).
    final started = DateTime.now();
    _lastAttempt = started;
    _announcedAt = DateTime.now();
    try {
      bool more;
      // Downloading everything (first sync or after a reset): an old
      // revision on the next pages is no reason for another reset.
      final resumeReset = store.getMeta('syncReset') == '1';
      if (resumeReset) store.setMeta('lastRev', '0');
      var full = lastRev == 0;
      // After a reset: what the server still has, to drop the rest.
      Set<(String, String)>? received = resumeReset ? {} : null;
      do {
        _holdBackTooLarge();
        final pushed = _nextBatch();
        final sentAt = DateTime.now().millisecondsSinceEpoch;
        final response = await api.sync(
          SyncRequest(
            since: lastRev,
            changes: pushed,
            resettable: true,
            full: full,
            scope: store.getMeta('syncScope') ?? '',
            deferInvalidFiles: true,
            timeZoneKey: _zoneKey,
          ),
        );
        final receivedAt = DateTime.now().millisecondsSinceEpoch;
        _clockOffset = response.serverTime - (sentAt + receivedAt) ~/ 2;
        if (response.reset) {
          store.setMeta('syncReset', '1');
          // A server started anew, maybe with an update: it is asked again.
          _unsupported.clear();
          full = true;
          received = {};
        }
        if (received != null) {
          for (final r in [...response.changes, ...response.rejected]) {
            received.add((r.collection, r.id));
          }
        }
        _apply(pushed, response);
        _unsupported.addAll(response.unsupported);
        more = response.hasMore || _pushable.isNotEmpty;
        if (!more && received != null) {
          _dropMissing(received);
          store.setMeta('syncReset', '0');
          received = null;
        }
      } while (more);
      lastError = null;
      _failedSyncs = 0;
      _lastSync = started;
      _setStatus(
        blockedChanges.isEmpty ? SyncState.idle : SyncState.attention,
        null,
        DateTime.now(),
      );
    } on ApiError catch (e) {
      lastError = e;
      _failedSyncs++;
      _setStatus(
        e.isUnauthorized ? SyncState.unauthorized : SyncState.offline,
        e.message,
      );
    } on DeviceStorageException catch (e) {
      // What the server sent does not fit on this device; the next attempt
      // starts where this one stopped.
      if (_changes.isClosed) return;
      final message = e.full ? ClientTexts.deviceFull : ClientTexts.syncFailed;
      lastError = ApiError(0, 'device_storage', message);
      _failedSyncs++;
      _setStatus(SyncState.offline, message);
    } catch (e) {
      // Something else than Famio's answer (another service under the
      // address): the state stayed at "gleicht ab", without a word (#380).
      // Signed out meanwhile, the store is closed: nothing to say then.
      if (_changes.isClosed) return;
      lastError = ApiError(0, 'sync_failed', ClientTexts.syncFailed);
      _failedSyncs++;
      _setStatus(SyncState.offline, ClientTexts.syncFailed);
    } finally {
      _announce();
    }
  }

  /// Why the last sync failed, e.g. `two_factor_required`.
  ApiError? lastError;

  /// Only the changes waiting to be sent are looked at, not every record:
  /// a sync asks for them twice per page.
  Iterable<SyncRecord> get _pushable {
    // Within a level, in the order they were changed.
    final levels = [<SyncRecord>[], <SyncRecord>[], <SyncRecord>[]];
    for (final local in store.dirty) {
      final r = local.record;
      if (_mayPush(r)) levels[_level(r)].add(_sendable(r));
    }
    return levels.expand((l) => l);
  }

  /// The next request's changes: at most [_pushBatch] records and
  /// [_pushBytes] bytes, at least one.
  List<SyncRecord> _nextBatch() {
    final batch = <SyncRecord>[];
    var bytes = 0;
    for (final r in _pushable) {
      final size = _dataBytes(r) + _recordOverhead;
      if (batch.isNotEmpty &&
          (batch.length >= _pushBatch || bytes + size > _pushBytes)) {
        break;
      }
      batch.add(r);
      bytes += size;
    }
    return batch;
  }

  /// What [sync] sends, in this order.
  Iterable<SyncRecord> get pushOrder => _pushable;

  bool _mayPush(SyncRecord r) =>
      !_unsupported.contains(r.collection) && _valid(r) && !_isBlocked(r);

  /// Parents first (#492): the server takes an item, comment, answer or
  /// log only for a list, appointment, task, child or medication it
  /// already has. Sent in a later batch, or later in the same one, the
  /// parent came too late and the child was refused. A packing list hangs
  /// on an appointment and has items of its own.
  static int _level(SyncRecord r) => switch (r.collection) {
    Collections.shoppingLists => 1,
    Collections.shoppingItems ||
    Collections.eventComments ||
    Collections.assignmentResponses ||
    Collections.childEntries ||
    Collections.childLogs ||
    Collections.medicationIntakes => 2,
    _ => 0,
  };

  void _apply(List<SyncRecord> pushed, SyncResponse response) {
    final changed = <String>{};
    store.transaction(() {
      final previousBlocked =
          response.scope != null && response.scope != store.getMeta('syncScope')
          ? Map.of(_blocked)
          : const <(String, String), SyncWriteIssue>{};
      for (final issue in response.blocked) {
        if (pushed.any(
          (r) =>
              r.collection == issue.collection &&
              r.id == issue.id &&
              r.updatedAt == issue.updatedAt,
        )) {
          _blocked[(issue.collection, issue.id)] = issue;
        }
      }
      for (final p in pushed) {
        if (response.unsupported.contains(p.collection) || _isBlocked(p)) {
          continue;
        }
        // Only if not edited again while the request was in flight.
        if (store.get(p.collection, p.id)?.record.updatedAt == p.updatedAt) {
          store.markClean(p.collection, p.id);
        }
      }
      final sent = {for (final p in pushed) (p.collection, p.id): p.updatedAt};
      for (final remote in [...response.rejected, ...response.changes]) {
        final local = store.get(remote.collection, remote.id);
        // Waits for a later batch, or was changed again while this one was
        // on its way: the server decides when it gets it, and keeps the
        // losing version as a conflict. Taking the server's version here
        // marked the edit as sent, and it was lost without a conflict
        // (#492).
        if (local != null &&
            local.dirty &&
            sent[(remote.collection, remote.id)] != local.record.updatedAt &&
            _mayPush(local.record)) {
          continue;
        }
        // A full download (after every server restart) brings mostly what
        // is here already: not written again, nothing to redraw.
        if (local != null && !local.dirty && _same(local.record, remote)) {
          continue;
        }
        if (local != null &&
            local.dirty &&
            !remote.deleted &&
            _isBlocked(local.record)) {
          continue; // Keep the repairable edit; revocations still take priority.
        }
        if (local != null && local.dirty && _newer(local.record, remote)) {
          continue; // Our pending edit will win on the next push.
        }
        if (remote.deleted) {
          // Nothing to keep of a deleted record.
          if (local != null) store.remove(remote.collection, remote.id);
        } else {
          store.put(remote, dirty: false);
        }
        changed.add(remote.collection);
      }
      // Revalidate after a scope change, but preserve the repair candidate
      // while merging this response. A fresh rejection stays blocked.
      _blocked.removeWhere(
        (key, issue) => identical(previousBlocked[key], issue),
      );
      if (response.timeZone != null && response.timeZone != familyTimeZone) {
        store.setMeta('familyTimeZone', response.timeZone);
        changed.addAll([Collections.events, Collections.externalEvents]);
      }
      if (response.timeZoneRules case final rules? when _useZoneRules(rules)) {
        store.setMeta('familyTimeZoneRules', jsonEncode(rules));
        changed.addAll([Collections.events, Collections.externalEvents]);
      }
      if (response.maxUploadBytes case final limit? when limit > 0) {
        store.setMeta('maxUploadBytes', '$limit');
      }
      store.setMeta('lastRev', '${response.rev}');
      if (response.scope != null) store.setMeta('syncScope', response.scope!);
      store.setMeta('clockOffset', '$_clockOffset');
      _saveBlocked();
    });
    _changed(changed);
    final refused = [
      for (final issue in response.refused)
        // Nobody entered what the device made itself.
        if (!Collections.derived.contains(issue.collection) &&
            pushed.any(
              (r) =>
                  r.collection == issue.collection &&
                  r.id == issue.id &&
                  r.updatedAt == issue.updatedAt,
            ))
          issue,
    ];
    if (refused.isNotEmpty) {
      _refused.addAll(refused);
      if (!_refusals.isClosed) _refusals.add(null);
    }
  }

  /// Changes from the sync, told in one go per second at most: a download
  /// of many pages would otherwise redraw the screens after each one.
  void _changed(Set<String> collections) {
    _unannounced.addAll(collections);
    final now = DateTime.now();
    if (now.difference(_announcedAt) >= const Duration(seconds: 1)) {
      _announce();
    }
  }

  void _announce() {
    _announcedAt = DateTime.now();
    if (_unannounced.isEmpty || _changes.isClosed) return;
    final collections = {..._unannounced};
    _unannounced.clear();
    _changes.add(collections);
  }

  final _unannounced = <String>{};
  var _announcedAt = DateTime.fromMillisecondsSinceEpoch(0);

  static bool _same(SyncRecord a, SyncRecord b) =>
      a.rev == b.rev &&
      a.updatedAt == b.updatedAt &&
      a.updatedBy == b.updatedBy &&
      a.deleted == b.deleted &&
      jsonEncode(a.data) == jsonEncode(b.data);

  /// After a full download: drops what the server no longer has (its
  /// deletion was cleaned up there), unless it waits to be pushed.
  void _dropMissing(Set<(String, String)> received) {
    final changed = <String>{};
    store.transaction(() {
      for (final (collection, id) in store.keys.toList()) {
        if (received.contains((collection, id))) continue;
        if (store.get(collection, id)?.dirty ?? true) continue;
        store.remove(collection, id);
        changed.add(collection);
      }
    });
    _changed(changed);
  }

  /// Strictly newer under the server's last-writer-wins rule.
  static bool _newer(SyncRecord a, SyncRecord b) =>
      a.winsOver(b) &&
      !(a.updatedAt == b.updatedAt && a.updatedBy == b.updatedBy);

  void _setStatus(SyncState state, [String? message, DateTime? lastSync]) {
    _currentStatus = SyncStatus(
      state,
      lastSync: lastSync ?? _currentStatus.lastSync,
      message: message,
    );
    if (!_status.isClosed) _status.add(_currentStatus);
  }

  // --- websocket ------------------------------------------------------------

  /// While [_connect] waits for a browser ticket.
  var _connecting = false;

  /// The WebSocket was up before: the next time it comes up is a return.
  var _wasConnected = false;

  Future<void> _connect() async {
    if (!_started || _connecting) return;
    final WebSocketChannel socket;
    try {
      _connecting = true;
      final Uri url;
      try {
        url = await api.webSocketConnectUrl();
      } finally {
        _connecting = false;
      }
      if (!_started || _socket != null) return;
      socket = platformWebSocket(
        url,
        headers: api.authHeaders,
        pin: api.pinnedCertificate,
        // Notices a dead connection (sleeping laptop, lost Wi-Fi) within a
        // minute, so its hints can replace frequent polling.
        pingInterval: const Duration(seconds: 30),
      );
    } catch (_) {
      _scheduleReconnect();
      return;
    }
    _socket = socket;
    socket.ready.then((_) {
      if (_socket != socket) return;
      _socketUp = true;
      _reconnectDelay = const Duration(seconds: 2);
      // Back after a gap: the server's greeting only tells about its own
      // changes, so send what waits here or retry what failed (#534).
      if (lastError != null || _pushable.isNotEmpty) sync();
      // Hints about the members (a new role among them, #535) sent during
      // the gap are lost; [start] already fetched them the first time.
      if (_wasConnected) refreshMembers();
      _wasConnected = true;
    }, onError: (_) {});
    socket.stream.listen(
      (message) {
        final json = jsonDecode(message as String) as Map;
        switch (json['type']) {
          case 'rev' when (json['rev'] as int) != lastRev:
            sync();
          case 'members':
            refreshMembers();
          // The family's time zone, the upload limit or the two-factor
          // policy changed; the apps notice them when they sync.
          case 'settings':
            sync();
        }
      },
      onDone: _scheduleReconnect,
      onError: (_) {},
      cancelOnError: false,
    );
  }

  void _scheduleReconnect() {
    _socket = null;
    _socketUp = false;
    if (!_started) return;
    _reconnect?.cancel();
    _reconnect = Timer(_reconnectDelay, _connect);
    _reconnectDelay = Duration(seconds: min(_reconnectDelay.inSeconds * 2, 60));
  }
}
