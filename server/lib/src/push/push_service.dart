import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:famio_shared/famio_shared.dart';
import 'package:http/http.dart' as http;
import 'package:sqlite3/sqlite3.dart';
import 'package:timezone/timezone.dart' as tz;

import '../accounts.dart';
import '../api_exception.dart';
import '../record_store.dart';
import '../remote_url_policy.dart';
import '../i18n.dart';
import 'delivery.dart';
import 'event_notices.dart';
import 'web_push.dart';

/// A notification for some members, with and without details.
class PushNotice {
  const PushNotice({
    required this.to,
    required this.title,
    required this.body,
    required this.brief,
    this.tag = 'house',
    this.place = false,
    this.urgent = false,
    this.stillValid,
    this.target,
    this.category,
  });

  final Set<String> to;
  final String title;
  final String body;

  /// Shown instead when the target wants no details.
  final String brief;

  /// ntfy emoji tag.
  final String tag;

  /// An arrival or leaving notice (may stay loud in the quiet time).
  final bool place;

  /// An emergency: always loud, also in the quiet time; devices show it
  /// as an alarm.
  final bool urgent;

  /// Asked before each further try of an [urgent] notice: an alarm that
  /// ended meanwhile is not sounded again after "Notfall beendet" (#396).
  final bool Function()? stillValid;

  /// What tapping it opens in the app (#385).
  final NoticeTarget? target;

  /// The kind a member may switch off (#344); none for emergencies and the
  /// account's security, which always arrive (see NoticeChoices).
  final NoticeCategory? category;
}

/// The task or appointment [r] is, as a notice target.
NoticeTarget? _recordTarget(SyncRecord r) => switch (r.collection) {
  Collections.tasks => NoticeTarget.task(r.id),
  Collections.events => NoticeTarget.event(r.id),
  _ => null,
};

/// The kind of a notice about the task or appointment [r].
NoticeCategory? _recordCategory(SyncRecord r) => switch (r.collection) {
  Collections.tasks => NoticeCategory.tasks,
  Collections.events => NoticeCategory.events,
  _ => null,
};

/// Real push notifications while the apps are closed: the server publishes
/// to each member's ntfy topic (https://ntfy.sh or a self-hosted ntfy),
/// and the ntfy app on the phone shows them.
///
/// Without "details" only a hint like "Neue Nachricht" leaves the server.
class PushService {
  PushService({
    required this._db,
    required this.records,
    required this.accounts,
    required this.location,
    http.Client? client,
    RemoteUrlPolicy? urlPolicy,
    this.onOperationalError,
    this.onSent,
    this.retries = urgentRetries,
    this.deadline = noticeDeadline,
    this.noticesPerSync = 10,
    this.maxSends = 8,
  }) : _client = client ?? (urlPolicy ?? const RemoteUrlPolicy()).client(),
       _ownsClient = client == null,
       _urlPolicy = urlPolicy ?? const RemoteUrlPolicy();

  final Database _db;
  final RecordStore records;
  final Accounts accounts;
  final tz.Location Function() location;
  final http.Client _client;
  final bool _ownsClient;
  final RemoteUrlPolicy _urlPolicy;
  final void Function(String event)? onOperationalError;

  /// Called after each attempt to send to ntfy (for the metrics).
  final void Function({required bool ok})? onSent;

  /// Waits before trying an urgent notice again (see [urgentRetries]).
  final List<Duration> retries;

  /// How long one try may take (see [noticeDeadline]).
  final Duration deadline;

  /// Notices one member gets at most for one sync of someone else; what
  /// goes beyond is told in one more notice (#475).
  final int noticesPerSync;

  /// Notices sent to ntfy and browsers at the same time; the others wait
  /// their turn. Emergencies never wait (#475).
  final int maxSends;

  /// Completes when the server shuts down: no more tries after that.
  final _stopped = Completer<void>();

  /// Browsers with Web Push (the web app); they get every notice too.
  WebPush? web;

  /// Famio's own push (see NoticeBox): gets every notice for the members
  /// allowed to see it, whether or not they use ntfy.
  /// [quiet]: those of [memberIds] in their quiet time.
  void Function(List<String> memberIds, PushNotice notice, Set<String> quiet)?
  onNotice;

  /// The key under which [onNotice] stored a notice for a member
  /// (NoticeBox.linkFor): ntfy's link carries only that key, so the entry's
  /// id does not leave the server (#578). Without one there is no link.
  String? Function(String memberId, PushNotice notice)? noticeLink;

  /// Sends still running (tests wait for them).
  final _pending = <Future<void>>{};

  Future<void> get idle async {
    await _assignmentRun;
    await Future.wait(_pending.toList());
  }

  // --- targets -------------------------------------------------------------

  List<PushTarget> targets(String memberId) => [
    for (final row in _db.select(
      'SELECT * FROM push_targets WHERE member_id = ? ORDER BY created_at',
      [memberId],
    ))
      _target(row),
  ];

  Future<PushTarget> add(
    String memberId, {
    required String name,
    required String url,
    String? token,
    bool details = false,
  }) async {
    final uri = Uri.tryParse(url.trim());
    if (uri == null ||
        uri.host.isEmpty ||
        uri.pathSegments.where((s) => s.isNotEmpty).isEmpty ||
        uri.hasQuery ||
        uri.userInfo.isNotEmpty) {
      throw ApiException.badRequest(
        'invalid_url',
        t(
          'Bitte die HTTPS-Adresse des ntfy-Themas angeben, z. B. https://ntfy.sh/famio-geheimer-name',
        ),
      );
    }
    await _urlPolicy.check(uri);
    if (_db
                .select(
                  'SELECT COUNT(*) FROM push_targets WHERE member_id = ?',
                  [memberId],
                )
                .first
                .columnAt(0)
            as int >=
        10) {
      throw ApiException.badRequest('too_many', t('Höchstens 10 Geräte'));
    }
    final id = newId();
    _db.execute(
      'INSERT INTO push_targets (id, member_id, name, url, token, details,'
      ' created_at) VALUES (?, ?, ?, ?, ?, ?, ?)',
      [
        id,
        memberId,
        name.trim().isEmpty ? t('Gerät') : name.trim(),
        uri.toString(),
        token == null || token.trim().isEmpty ? null : token.trim(),
        details ? 1 : 0,
        DateTime.now().millisecondsSinceEpoch,
      ],
    );
    return targets(memberId).firstWhere((t) => t.id == id);
  }

  /// Closes only the client this service created itself. A supplied client is
  /// shared with other server services and remains owned by its caller.
  /// Stops waiting to try again (before [idle] when the server shuts down).
  void stop() {
    if (!_stopped.isCompleted) {
      // Changes still resting are told now: nobody remembers them later.
      tellEventChanges();
      _stopped.complete();
    }
    web?.stop();
    // Waiting notices are not sent any more.
    while (_turns.isNotEmpty) {
      _turns.removeFirst().complete(false);
    }
  }

  void close() {
    stop();
    if (_ownsClient) _client.close();
    web?.close();
  }

  // --- reachability -----------------------------------------------------------

  /// Whether alarms and rings reach each member's phone: the last contact
  /// of a phone fetching Famio's own notifications (scope [noticeScope])
  /// and the number of ntfy devices without an error.
  Map<String, ({DateTime? ownPush, int ntfy})> reachability(
    Iterable<String> memberIds, {
    required String noticeScope,
  }) => {
    for (final id in memberIds)
      id: (
        ownPush: switch (_db.select(
          'SELECT MAX(last_seen) AS seen FROM sessions'
          ' WHERE user_id = ? AND scope = ?',
          [id, noticeScope],
        ).first['seen']) {
          final int ms => DateTime.fromMillisecondsSinceEpoch(ms),
          _ => null,
        },
        ntfy:
            _db
                    .select(
                      'SELECT COUNT(*) FROM push_targets'
                      ' WHERE member_id = ? AND last_error IS NULL',
                      [id],
                    )
                    .first
                    .columnAt(0)
                as int,
      ),
  };

  // --- quiet hours ------------------------------------------------------------

  QuietHours quietHours(String memberId) {
    final row = _db.select(
      'SELECT config FROM quiet_hours WHERE member_id = ?',
      [memberId],
    ).firstOrNull;
    if (row == null) return const QuietHours();
    return QuietHours.fromJson(
      (jsonDecode(row['config'] as String) as Map).cast<String, Object?>(),
    );
  }

  void setQuietHours(String memberId, QuietHours quiet) => _db.execute(
    'INSERT INTO quiet_hours (member_id, config) VALUES (?, ?)'
    ' ON CONFLICT DO UPDATE SET config = excluded.config',
    [memberId, jsonEncode(quiet.toJson())],
  );

  // --- kinds -----------------------------------------------------------------

  /// The kinds of notices [memberId] switched off (#344).
  NoticeChoices noticeChoices(String memberId) =>
      _choices[memberId] ??= _readChoices(memberId);

  final _choices = <String, NoticeChoices>{};

  NoticeChoices _readChoices(String memberId) {
    final row = _db.select(
      'SELECT config FROM notice_choices WHERE member_id = ?',
      [memberId],
    ).firstOrNull;
    if (row == null) return const NoticeChoices();
    try {
      return NoticeChoices.fromJson(
        (jsonDecode(row['config'] as String) as Map).cast<String, Object?>(),
      );
    } on FormatException {
      return const NoticeChoices();
    }
  }

  void setNoticeChoices(String memberId, NoticeChoices choices) {
    final before = noticeChoices(memberId);
    final placesOn =
        !before.allows(NoticeCategory.places) &&
        choices.allows(NoticeCategory.places);
    _db.execute(
      'INSERT INTO notice_choices (member_id, config) VALUES (?, ?)'
      ' ON CONFLICT DO UPDATE SET config = excluded.config',
      [
        memberId,
        jsonEncode({
          ...choices.toJson(),
          _placesOnKey: placesOn
              ? DateTime.now().millisecondsSinceEpoch
              : placesOnSince(memberId)?.millisecondsSinceEpoch,
        }),
      ],
    );
    _choices[memberId] = choices;
  }

  static const _placesOnKey = 'placesOnAt';

  /// When [memberId] last switched place notices on again: a sharing phone
  /// that asks for the place notices since before does not get those of
  /// the time they were off.
  DateTime? placesOnSince(String memberId) {
    final row = _db.select(
      'SELECT config FROM notice_choices WHERE member_id = ?',
      [memberId],
    ).firstOrNull;
    try {
      return switch (row == null
          ? null
          : (jsonDecode(row['config'] as String) as Map)[_placesOnKey]) {
        final int ms => DateTime.fromMillisecondsSinceEpoch(ms),
        _ => null,
      };
    } on FormatException {
      return null;
    }
  }

  /// Whether [notice] reaches [memberId] at all: emergencies always do,
  /// other kinds unless the member switched them off.
  bool wants(String memberId, PushNotice notice) =>
      notice.urgent || noticeChoices(memberId).allows(notice.category);

  /// Whether [notice] reaches [memberId] silently right now.
  bool isQuiet(String memberId, PushNotice notice, {DateTime? now}) =>
      !notice.urgent && _inQuietTime(memberId, place: notice.place, now: now);

  /// Whether the arrivals a sharing phone shows itself (#659) are to be
  /// silent for [memberId] right now.
  bool placesQuiet(String memberId, {DateTime? now}) =>
      _inQuietTime(memberId, place: true, now: now);

  bool _inQuietTime(String memberId, {required bool place, DateTime? now}) {
    final quiet = quietHours(memberId);
    if (place && quiet.placesLoud) return false;
    final local = tz.TZDateTime.from(now ?? DateTime.now(), location());
    return quiet.isQuietAt(local);
  }

  void remove(String memberId, String id) => _db.execute(
    'DELETE FROM push_targets WHERE member_id = ? AND id = ?',
    [memberId, id],
  );

  /// Sends a test message and returns the error, if any.
  Future<String?> test(String memberId, String id) async {
    final row = _db.select(
      'SELECT * FROM push_targets WHERE member_id = ? AND id = ?',
      [memberId, id],
    );
    if (row.isEmpty) {
      throw ApiException(404, 'not_found', t('Gerät nicht gefunden'));
    }
    return _send(
      row.first,
      PushNotice(
        to: {},
        title: 'Famio',
        body: t('Push-Benachrichtigungen funktionieren 🎉'),
        brief: t('Push-Benachrichtigungen funktionieren 🎉'),
        tag: 'tada',
      ),
    );
  }

  // --- what happened ----------------------------------------------------------

  /// Changes members synced (see [RecordStore.onStored]). Many messages of
  /// one chat in one sync (a phone that was offline) become one notice, and
  /// nobody gets more than [noticesPerSync] for one sync (#475).
  void stored(String userId, List<(SyncRecord, SyncRecord?)> changes) {
    final names = {for (final m in accounts.members()) m.id: m.name};
    String name(String? id) => names[id] ?? t('Jemand');
    final budget = NoticeBudget(noticesPerSync);
    final chats = <String, List<SyncRecord>>{};
    for (final (r, before) in changes) {
      if (r.collection == Collections.chatMessages &&
          !r.deleted &&
          (before == null || before.deleted)) {
        (chats['${r.data['chatId']}'] ??= []).add(r);
      }
    }
    _storedEvents(userId, changes, name, budget);
    for (final (r, before) in changes) {
      if (r.collection == Collections.absences) {
        _absence(r, before, userId, name, budget);
        continue;
      }
      if (r.deleted) continue;
      if (r.collection == Collections.chatMessages &&
          (chats['${r.data['chatId']}']?.length ?? 0) > 1) {
        final messages = chats['${r.data['chatId']}']!;
        if (identical(r, messages.last)) {
          deliver(() => _chats(messages, userId, name), r, budget: budget);
        }
        continue;
      }
      if (r.collection == Collections.assignmentResponses) {
        final parent = records.get(
          r.data['targetCollection'] as String,
          r.data['targetId'] as String,
        );
        if (parent == null ||
            parent.deleted ||
            (before?.data['decision'] == r.data['decision'] &&
                before?.data['fingerprint'] == r.data['fingerprint'])) {
          continue;
        }
        final author = parent.updatedBy;
        if (author != null &&
            author != userId &&
            accounts.byId(author) != null) {
          final accepted =
              r.data['decision'] == AssignmentDecision.accepted.name;
          deliver(
            () => PushNotice(
              to: {author},
              title: t('Rückmeldung zur Zuständigkeit'),
              body: parent.data['confidential'] == true
                  ? t('Neue Rückmeldung')
                  : accepted
                  ? t('{name} übernimmt: {title}', {
                      'name': name(userId),
                      'title': parent.data['title'] ?? '',
                    })
                  : t('{name} kann nicht: {title}', {
                      'name': name(userId),
                      'title': parent.data['title'] ?? '',
                    }),
              brief: t('Neue Rückmeldung'),
              tag: 'clipboard',
              target: _recordTarget(parent),
              category: _recordCategory(parent),
            ),
            parent,
            budget: budget,
          );
        }
        continue;
      }
      final fresh = before == null || before.deleted;
      PushNotice? build() => switch (r.collection) {
        Collections.chatMessages when fresh => _chat(r, userId, name),
        Collections.tasks => _task(r, before, userId),
        Collections.eventComments when fresh => _comment(r, userId, name),
        Collections.pointEntries => _points(r, before, userId, name),
        Collections.trips => _trip(r, userId, name),
        _ => null,
      };
      if (build() != null) deliver(() => build()!, r, budget: budget);
    }
    _tellSkipped(budget, name(userId));
  }

  /// One more notice for whoever had enough of [author]'s changes (#475).
  void _tellSkipped(NoticeBudget budget, String author) {
    for (final MapEntry(key: member, value: count) in budget.skipped.entries) {
      deliver(
        () => PushNotice(
          to: {member},
          title: 'Famio',
          body: t('{count} weitere Änderungen von {name}', {
            'count': count,
            'name': author,
          }),
          brief: t('Weitere Änderungen in Famio'),
        ),
        null,
      );
    }
  }

  // --- appointments ----------------------------------------------------------

  /// Appointments changed or deleted, by who did it last: told together once
  /// that member leaves them alone for [eventSettle] (#648), so moving one
  /// twice, or deleting it and "Rückgängig", is one notice or none. New ones
  /// are told right away. One that two members change is told once, as it is
  /// in the end (#676).
  final _eventEdits = <String, EventEdits>{};

  /// How long changes of appointments rest before they are told, and at the
  /// latest after the first of them.
  Duration eventSettle = const Duration(minutes: 2);
  static const _eventSettleMax = Duration(minutes: 5);

  /// More of them do not wait: whoever changes this many keeps no list of
  /// them in memory.
  static const _maxEventEdits = 200;

  EventNotices _eventNotices(
    String editor,
    String Function(String?) name, [
    DateTime? now,
  ]) => EventNotices(
    zone: location(),
    now: now ?? DateTime.now(),
    editor: editor,
    name: name,
  );

  void _storedEvents(
    String userId,
    List<(SyncRecord, SyncRecord?)> changes,
    String Function(String?) name,
    NoticeBudget budget,
  ) {
    final created = <SyncRecord>[];
    var held = false;
    // [before]: what the others know, unless a change rests already.
    void hold(SyncRecord before, SyncRecord after) {
      final holder = _editorOf(after.id);
      final edit = _eventEdits[holder]?.byId[after.id] ?? EventEdit(before);
      final news = edit.take(userId, after);
      if (holder != userId && (holder == null || news)) {
        final mine = _eventEdits[userId] ??= EventEdits();
        if (_eventEdits[holder] case final theirs?) {
          theirs.byId.remove(after.id);
          // It does not rest longer because it changes hands.
          if (theirs.since.isBefore(mine.since)) mine.since = theirs.since;
          if (theirs.byId.isEmpty) {
            theirs.timer?.cancel();
            _eventEdits.remove(holder);
          }
        }
        mine.byId[after.id] = edit;
      }
      held = _eventEdits.containsKey(userId);
    }

    for (final (r, before) in changes) {
      if (r.collection != Collections.events) continue;
      if (before == null || before.deleted) {
        if (!r.deleted) created.add(r);
      } else if (recordDataIsValid(before)) {
        hold(before, r);
      }
    }
    if (created.isNotEmpty) {
      final notices = _eventNotices(userId, name);
      final series = [
        for (final edit in [...?_eventEdits[userId]?.byId.values])
          if (edit.skipsDates) edit,
      ];
      for (final r in created) {
        // Back before anyone heard that it was gone ("Rückgängig"), or a
        // date taken out of its series ("nur diesen Termin") together with
        // the appointment that replaces it: one change, not two.
        final resting = _eventEdits[_editorOf(r.id)]?.byId[r.id];
        final before = resting != null && resting.after.deleted
            ? resting.before
            : notices.detachedFrom(series, r);
        if (before != null) {
          hold(before, r);
          continue;
        }
        for (final n in notices.created(r)) {
          deliver(n.build, r, budget: budget);
        }
      }
    }
    if (!held || _stopped.isCompleted) return;
    final edits = _eventEdits[userId]!;
    edits.timer?.cancel();
    if (edits.byId.length >= _maxEventEdits) {
      _tellEdits(userId);
      return;
    }
    final latest = edits.since.add(_eventSettleMax).difference(DateTime.now());
    edits.timer = Timer(latest < eventSettle ? latest : eventSettle, () {
      try {
        _tellEdits(userId);
      } catch (_) {
        onOperationalError?.call('push_event_changes_failed');
      }
    });
  }

  /// Who changed appointment [id] last, if that still rests.
  String? _editorOf(String id) => _eventEdits.entries
      .where((e) => e.value.byId.containsKey(id))
      .firstOrNull
      ?.key;

  /// Tells the changes of appointments that still rest (see [eventSettle]).
  void tellEventChanges({DateTime? now}) {
    for (final editor in _eventEdits.keys.toList()) {
      _tellEdits(editor, now: now);
    }
  }

  /// "Alle Daten löschen": nothing about them is told any more.
  void forgetEventChanges() {
    for (final edits in _eventEdits.values) {
      edits.timer?.cancel();
    }
    _eventEdits.clear();
  }

  void _tellEdits(String editor, {DateTime? now}) {
    final edits = _eventEdits.remove(editor);
    if (edits == null) return;
    edits.timer?.cancel();
    final names = {for (final m in accounts.members()) m.id: m.name};
    String name(String? id) => names[id] ?? t('Jemand');
    final notices = _eventNotices(editor, name, now);
    final budget = NoticeBudget(noticesPerSync);
    for (final MapEntry(key: id, value: edit) in edits.byId.entries) {
      final current = records.get(Collections.events, id);
      final gone = current == null || current.deleted;
      // Meanwhile deleted or brought back by someone else: that is told
      // for them.
      if (gone != edit.after.deleted) continue;
      final secret = !gone && current.data['confidential'] == true;
      for (final n in notices.changed(edit, confidential: secret)) {
        // The version before a deletion says who could see it, else the
        // current one: no notice about what somebody may no longer see.
        if (!records.canAccess(edit.live, n.member)) continue;
        if (records.canAccess(edit.before, n.member)) {
          deliver(n.build, gone ? edit.before : current, budget: budget);
          continue;
        }
        // Theirs to see only since this change: new to them, and the old
        // time and place stay with those who knew them.
        if (gone || edit.changedBy(n.member)) continue;
        for (final fresh in notices.created(current)) {
          if (fresh.member != n.member) continue;
          deliver(fresh.build, current, budget: budget);
        }
      }
    }
    _tellSkipped(budget, name(editor));
  }

  Future<void>? _assignmentRun;
  int _assignmentRev = -1;
  String? _assignmentDay;
  final _assignmentQueue =
      Queue<({AssignmentRequest request, DateTime remindAt})>();
  final _responseTargets = <String, (String, String)>{};

  /// Plans follow revisions and the family's day. Quiet minute ticks only
  /// inspect the next due item; persistent keys still deduplicate restarts.
  Future<void> remindAssignments({DateTime? now}) =>
      _assignmentRun ??= _remindAssignments(
        now ?? DateTime.now(),
      ).whenComplete(() => _assignmentRun = null);

  Future<void> _remindAssignments(DateTime at) async {
    final local = tz.TZDateTime.from(at, location());
    final day = '${location().name}:${local.year}-${local.month}-${local.day}';
    final rebuild = day != _assignmentDay;
    final since = rebuild ? -1 : _assignmentRev;
    final through = records.currentRev;
    if (rebuild) {
      _assignmentQueue.clear();
      _responseTargets.clear();
      _db.execute('DELETE FROM assignment_reminders WHERE sent_at < ?', [
        at.subtract(const Duration(days: 32)).millisecondsSinceEpoch,
      ]);
    }
    final changed = <(String, String), SyncRecord>{};
    for (final collection in [Collections.tasks, Collections.events]) {
      for (final record in records.changesSince(collection, since, '').$1) {
        if (record.rev <= through) changed[(collection, record.id)] = record;
      }
    }
    for (final reply
        in records
            .changesSince(Collections.assignmentResponses, since, '')
            .$1) {
      if (reply.rev > through) continue;
      final key = !reply.deleted && recordDataIsValid(reply)
          ? (
              reply.data['targetCollection'] as String,
              reply.data['targetId'] as String,
            )
          : _responseTargets[reply.id];
      if (reply.deleted) {
        _responseTargets.remove(reply.id);
      } else if (key != null) {
        _responseTargets[reply.id] = key;
      }
      if (!rebuild && key != null) {
        final parent = records.get(key.$1, key.$2);
        if (parent != null) changed[key] = parent;
      }
    }
    if (changed.isNotEmpty) {
      _assignmentQueue.removeWhere(
        (entry) => changed.containsKey((
          entry.request.target.collection,
          entry.request.target.id,
        )),
      );
    }
    var batch = 0;
    for (final record in changed.values) {
      if (!record.deleted && recordDataIsValid(record)) {
        final settings = AssignmentSettings.fromData(record.data);
        final minutes = settings.required ? settings.remindMinutes : null;
        if (minutes != null) {
          // Rebuild at the next family day; include a DST-safe extra day.
          final requests = records.assignmentRequestsDue(
            record,
            at,
            at.add(Duration(minutes: minutes + 26 * 60)),
          );
          for (final request in requests) {
            if (request.deadline case final due? when due.isAfter(at)) {
              _assignmentQueue.add((
                request: request,
                remindAt: due.subtract(Duration(minutes: minutes)),
              ));
            }
          }
        }
      }
      if (++batch % 16 == 0) await Future<void>.delayed(Duration.zero);
    }
    if (changed.isNotEmpty) {
      final ordered = _assignmentQueue.toList()
        ..sort((a, b) => a.remindAt.compareTo(b.remindAt));
      _assignmentQueue
        ..clear()
        ..addAll(ordered);
    }
    _assignmentRev = through;
    _assignmentDay = day;
    var count = 0;
    while (_assignmentQueue.isNotEmpty &&
        !_assignmentQueue.first.remindAt.isAfter(at)) {
      final request = _assignmentQueue.removeFirst().request;
      final record = request.target;
      final current = records.get(record.collection, record.id);
      if (current == null ||
          current.deleted ||
          current.rev != record.rev ||
          !request.deadline!.isAfter(at) ||
          accounts.byId(request.memberId) == null ||
          !records.canAccess(current, request.memberId)) {
        continue;
      }
      final reply = records.get(Collections.assignmentResponses, request.id);
      if (reply != null &&
          !reply.deleted &&
          reply.data['fingerprint'] == request.fingerprint) {
        continue;
      }
      final key = '${request.id}:${request.fingerprint}';
      _db.execute(
        'INSERT OR IGNORE INTO assignment_reminders (id, sent_at) VALUES (?, ?)',
        [key, at.millisecondsSinceEpoch],
      );
      if (_db.updatedRows == 0) continue;
      deliver(
        () => PushNotice(
          to: {request.memberId},
          title: t('Zusage noch offen'),
          body: record.data['confidential'] == true
              ? t('Eine Zuständigkeit wartet auf deine Rückmeldung')
              : t('Bitte die Zuständigkeit bestätigen: {title}', {
                  'title': record.data['title'] ?? '',
                }),
          brief: t('Eine Zuständigkeit wartet auf deine Rückmeldung'),
          tag: 'clipboard',
          target: _recordTarget(record),
          category: _recordCategory(record),
        ),
        record,
      );
      if (++count % 32 == 0) await Future<void>.delayed(Duration.zero);
    }
  }

  /// Whom Famio told about the shopping when: `member|place` → time.
  final _shopNoticed = <String, DateTime>{};

  /// Once in a while is enough: a second visit within this time (popping
  /// back in, GPS leaving and entering again) stays quiet.
  static const shopQuiet = Duration(hours: 3);

  /// [memberId] arrived at a shop: tells only them what is still open on
  /// the shopping lists they can see (not on packing lists).
  void shopArrival(String memberId, Place place, {DateTime? now}) {
    final at = now ?? DateTime.now();
    final key = '$memberId|${place.id}';
    final last = _shopNoticed[key];
    if (last != null && at.difference(last) < shopQuiet) return;
    final lists = {
      for (final r in records.all(
        Collections.shoppingLists,
        visibleToMember: memberId,
      ))
        if (!ShoppingList.fromRecord(r).packing) r.id,
    };
    final open = [
      for (final r in records.all(
        Collections.shoppingItems,
        visibleToMember: memberId,
      ))
        if (ShoppingItem.fromRecord(r) case final i
            when !i.checked && lists.contains(i.listId) && i.name.isNotEmpty)
          i.name,
    ];
    if (open.isEmpty) return;
    _shopNoticed[key] = at;
    final shown = [...open.take(6), if (open.length > 6) '…'].join(', ');
    deliver(
      () => PushNotice(
        to: {memberId},
        title: t('Einkauf bei {place}', {'place': place.name}),
        body: t('{count} offen: {items}', {
          'count': open.length,
          'items': shown,
        }),
        brief: t('Offene Einkäufe'),
        tag: 'shopping_cart',
        category: NoticeCategory.shopping,
        place: true,
        target: const NoticeTarget.section('shopping'),
      ),
      null,
    );
  }

  /// Records the server wrote itself (arrival notices).
  void serverStored(Iterable<SyncRecord> changes) {
    final names = {for (final m in accounts.members()) m.id: m.name};
    for (final r in changes) {
      if (r.deleted || r.collection != Collections.locationAlerts) continue;
      final alert = LocationAlert.fromRecord(r);
      final to = r.visibleTo?.toSet() ?? {};
      if (to.isEmpty) continue;
      deliver(
        () => PushNotice(
          to: to,
          title: 'Famio',
          body: alert.text(names[alert.memberId] ?? t('Jemand')),
          brief: alert.checkIn != null
              ? t('Neuer Check-in')
              : t('Neue Ortsmeldung'),
          // Phones that share their location show arrivals themselves,
          // but not check-ins: those get their own tag.
          tag: alert.checkIn != null ? 'wave' : 'round_pushpin',
          // Check-ins are "Sicherheit", "Bitte abholen" always arrives.
          category: alert.noticeCategory,
          place: true,
          target: const NoticeTarget.section('location'),
        ),
        r,
      );
    }
  }

  /// "Bin unterwegs": the family hears where to and when.
  PushNotice _trip(SyncRecord r, String author, String Function(String?) name) {
    final trip = Trip.fromRecord(r);
    final eta = tz.TZDateTime.from(trip.eta, location());
    String two(int n) => n.toString().padLeft(2, '0');
    return PushNotice(
      to: _everyone(r, except: author),
      title: 'Famio',
      body: t('{name} ist unterwegs nach {place}, ca. {time} da', {
        'name': name(author),
        'place': trip.placeName,
        'time': '${two(eta.hour)}:${two(eta.minute)}',
      }),
      brief: t('Jemand ist unterwegs'),
      tag: switch (trip.mode) {
        TripMode.walk => 'walking',
        TripMode.bike => 'bike',
        TripMode.car => 'car',
        TripMode.transit => 'bus',
      },
      category: NoticeCategory.places,
      place: true,
      target: const NoticeTarget.section('location'),
    );
  }

  PushNotice? _chat(
    SyncRecord r,
    String author,
    String Function(String?) name,
  ) {
    final m = ChatMessage.fromRecord(r);
    final body = m.poll != null
        ? '📊 ${m.poll!.question}'
        : m.text.isNotEmpty
        ? m.text
        : '📎 ${m.attachment?.name ?? t('Anhang')}';
    return PushNotice(
      to: _everyone(r, except: author),
      title: ChatIds.isDirect(m.chatId)
          ? name(author)
          : t('{name} · Familie', {'name': name(author)}),
      body: body,
      brief: t('Neue Nachricht'),
      tag: 'speech_balloon',
      target: NoticeTarget.chat(m.chatId),
      category: NoticeCategory.chat,
    );
  }

  /// Several new messages of one chat: one notice, with the last of them.
  PushNotice _chats(
    List<SyncRecord> messages,
    String author,
    String Function(String?) name,
  ) {
    final last = _chat(messages.last, author, name)!;
    final count = messages.length;
    return PushNotice(
      to: last.to,
      title: last.title,
      body: t('{count} neue Nachrichten, zuletzt: {text}', {
        'count': count,
        'text': last.body,
      }),
      brief: t('{count} neue Nachrichten', {'count': count}),
      tag: last.tag,
      target: last.target,
      category: last.category,
    );
  }

  /// Somebody else entered, changed or removed a member's absence: they hear
  /// of it, whoever they are (a guest receives no absences), without what it
  /// says (#715).
  void _absence(
    SyncRecord r,
    SyncRecord? before,
    String editor,
    String Function(String?) name,
    NoticeBudget budget,
  ) {
    final old = before == null || before.deleted ? null : before.data;
    final now = r.deleted ? null : r.data;
    const fields = ['memberId', 'from', 'to', 'substituteId', 'title'];
    if (fields.every((key) => old?[key] == now?[key])) return;
    for (final id in {old?['memberId'], now?['memberId']}) {
      if (id is! String || id == editor) continue;
      final member = accounts.byId(id);
      if (member == null || member.isService || member.isCarer) continue;
      deliver(
        () => PushNotice(
          to: {id},
          title: t('Deine Abwesenheit'),
          body: now?['memberId'] != id
              ? t('{name} hat eine Abwesenheit von dir gelöscht', {
                  'name': name(editor),
                })
              : old?['memberId'] != id
              ? t('{name} hat eine Abwesenheit für dich eingetragen', {
                  'name': name(editor),
                })
              : t('{name} hat deine Abwesenheit geändert', {
                  'name': name(editor),
                }),
          brief: t('Deine Abwesenheit wurde geändert'),
          tag: 'calendar',
          target: const NoticeTarget.page(NoticeTarget.absences),
          category: NoticeCategory.family,
        ),
        null,
        budget: budget,
      );
    }
  }

  PushNotice? _task(SyncRecord r, SyncRecord? before, String editor) {
    final task = Task.fromRecord(r);
    if (task.done) return null;
    // Only whoever was just given the task.
    final to = task.assigneeIds.toSet()
      ..remove(editor)
      ..removeAll(
        before == null || before.deleted
            ? const <String>[]
            : Task.assigneesIn(before.data),
      );
    if (to.isEmpty) return null;
    return PushNotice(
      to: to,
      title: t('Neue Aufgabe für dich'),
      body: task.title,
      brief: t('Neue Aufgabe für dich'),
      tag: 'white_check_mark',
      target: NoticeTarget.task(r.id),
      category: NoticeCategory.tasks,
    );
  }

  PushNotice? _comment(
    SyncRecord r,
    String author,
    String Function(String?) name,
  ) {
    final c = EventComment.fromRecord(r);
    final eventRecord = records.get(Collections.events, c.eventId);
    if (eventRecord == null || eventRecord.deleted) return null;
    final event = CalendarEvent.fromRecord(eventRecord);
    final to =
        (event.memberIds.isEmpty
                ? _everyone(r, except: author)
                : event.memberIds.toSet().difference({author}))
            .where((m) => records.canAccess(r, m));
    final brief = t('Neuer Kommentar zu einem Termin');
    return PushNotice(
      to: to.toSet(),
      // Confidential: nothing about it leaves the server, also with details
      // on: ntfy.sh and the like only see what the notice says, and a random
      // key to open it instead of the appointment's id (#578).
      title: event.confidential
          ? brief
          : t('Kommentar zu „{title}“', {'title': event.title}),
      body: event.confidential ? name(author) : '${name(author)}: ${c.text}',
      brief: brief,
      tag: 'calendar',
      target: NoticeTarget.event(c.eventId),
      category: NoticeCategory.events,
    );
  }

  PushNotice? _points(
    SyncRecord r,
    SyncRecord? before,
    String editor,
    String Function(String?) name,
  ) {
    final e = PointEntry.fromRecord(r);
    final was = before == null || before.deleted
        ? null
        : PointEntry.fromRecord(before).status;
    if (e.status == PointStatus.pending && was != PointStatus.pending) {
      // An adult's chore ticked off on the wall display: nothing to confirm.
      if (e.kind == PointKind.chore &&
          e.points == 0 &&
          accounts.adultIds().contains(e.memberId)) {
        return null;
      }
      final what = e.kind == PointKind.reward
          ? t('{name} wünscht sich: {title} ({points} Punkte)', {
              'name': name(e.memberId),
              'title': e.title,
              'points': e.points,
            })
          : '${name(e.memberId)}: ${e.title} erledigt (+${e.points})';
      return PushNotice(
        to: accounts.adultIds().toSet().difference({editor}),
        title: t('Bitte bestätigen'),
        body: what,
        brief: t('Eine Anfrage bei den Ämtern wartet'),
        tag: 'star',
        target: const NoticeTarget.section('chores'),
        category: NoticeCategory.chores,
      );
    }
    if (was == PointStatus.pending &&
        e.status != PointStatus.pending &&
        e.memberId != editor) {
      final ok = e.status == PointStatus.approved;
      return PushNotice(
        to: {e.memberId},
        title: ok ? t('Bestätigt 👍') : t('Leider abgelehnt'),
        body: e.kind == PointKind.reward
            ? e.title
            : t('{title} ({sign}{points} Punkte)', {
                'title': e.title,
                'sign': ok ? '+' : '',
                'points': e.points,
              }),
        brief: ok
            ? t('Deine Anfrage wurde bestätigt')
            : t('Deine Anfrage wurde abgelehnt'),
        tag: ok ? 'star' : 'no_entry',
        target: const NoticeTarget.section('chores'),
        category: NoticeCategory.chores,
      );
    }
    return null;
  }

  Set<String> _everyone(SyncRecord r, {required String except}) =>
      (r.visibleTo ?? [for (final m in accounts.members()) m.id])
          .toSet()
          .difference({except});

  // --- delivery --------------------------------------------------------------

  /// Sends [notice] to the targets of its members who may see [about]
  /// (all of them without [about], e.g. a direct call to one member).
  /// Sends what [build] makes to its recipients, built once per app
  /// language of the recipients.
  /// With [budget], members who had enough for this sync are left out
  /// (emergencies always go out).
  void deliver(
    PushNotice Function() build,
    SyncRecord? about, {
    NoticeBudget? budget,
  }) {
    final first = build();
    if (first.to.isEmpty) return;
    // Kinds a member switched off go nowhere, neither to the devices nor
    // to ntfy or browsers; nor do they count for the budget (#344).
    final allowed = [
      for (final id in first.to)
        if ((about == null || records.canAccess(about, id)) &&
            wants(id, first) &&
            (budget == null || first.urgent || budget.take(id)))
          id,
    ];
    if (allowed.isEmpty) return;
    final byLanguage = <String, List<String>>{};
    for (final id in allowed) {
      (byLanguage[accounts.languageOf(id)] ??= []).add(id);
    }
    for (final MapEntry(key: language, value: ids) in byLanguage.entries) {
      final notice = language == requestLanguage
          ? first
          : inLanguage(language, build);
      _deliver(notice, ids);
    }
  }

  void _deliver(PushNotice notice, List<String> allowed) {
    final quiet = {
      for (final id in allowed)
        if (isQuiet(id, notice)) id,
    };
    try {
      onNotice?.call(allowed, notice, quiet);
    } catch (_) {
      // A notification must never make the sync that caused it fail.
      onOperationalError?.call('push_notice_store_failed');
    }
    final rows = _db.select(
      'SELECT * FROM push_targets WHERE member_id IN '
      '(${List.filled(allowed.length, '?').join(', ')})',
      allowed,
    );
    for (final row in rows) {
      final member = row['member_id'] as String;
      // Taken now: the send may wait for a slot.
      final link = noticeLink?.call(member, notice);
      _track(
        () => _send(row, notice, quiet: quiet.contains(member), link: link),
        urgent: notice.urgent,
      );
    }
    if (web case final web?) {
      for (final row in web.rowsFor(allowed)) {
        _track(
          () => web.send(row, notice, quiet: quiet.contains(row['member_id'])),
          urgent: notice.urgent,
        );
      }
    }
  }

  void _track(Future<String?> Function() send, {required bool urgent}) {
    late final Future<void> f;
    f = _inTurn(send, urgent: urgent).whenComplete(() => _pending.remove(f));
    _pending.add(f);
  }

  /// Sends running now (at most [maxSends]) and those waiting for a slot.
  var _sending = 0;
  final _turns = Queue<Completer<bool>>();

  /// Runs [send] in one of [maxSends] slots; an emergency right away.
  Future<void> _inTurn(
    Future<String?> Function() send, {
    required bool urgent,
  }) async {
    if (urgent) {
      await send();
      return;
    }
    if (_stopped.isCompleted) return;
    if (_sending >= maxSends) {
      final turn = Completer<bool>();
      _turns.add(turn);
      // The slot of the send before is handed over; false: stopped.
      if (!await turn.future) return;
    } else {
      _sending++;
    }
    try {
      await send();
    } finally {
      if (_turns.isNotEmpty) {
        _turns.removeFirst().complete(true);
      } else {
        _sending--;
      }
    }
  }

  /// Publishes via ntfy's JSON API, an urgent notice with further tries;
  /// returns the error text, if any.
  Future<String?> _send(
    Row row,
    PushNotice notice, {
    bool quiet = false,
    String? link,
  }) => withRetries(
    () async {
      // The target may have gone meanwhile.
      final current = _db.select('SELECT * FROM push_targets WHERE id = ?', [
        row['id'],
      ]).firstOrNull;
      if (current == null) return (null, null);
      return _sendOnce(current, notice, quiet: quiet, link: link);
    },
    urgent: notice.urgent,
    stillValid: notice.stillValid,
    retries: retries,
    stopped: _stopped.future,
  );

  Future<(String?, PushAttempt?)> _sendOnce(
    Row row,
    PushNotice notice, {
    bool quiet = false,
    String? link,
  }) async {
    final uri = Uri.parse(row['url'] as String);
    final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
    final topic = segments.last;
    final base = uri.replace(
      pathSegments: segments.sublist(0, segments.length - 1),
    );
    final details = row['details'] == 1;
    final token = row['token'] as String?;
    String? error;
    PushAttempt? attempt;
    try {
      // Checked again for every notice: a name may point elsewhere now.
      // Within the same deadline as the send: a name server that hangs
      // must not hold up the notice, nor the server's shutdown (#400).
      try {
        await _urlPolicy.check(uri).timeout(deadline);
      } on TimeoutException {
        attempt = (status: null, failed: true);
        throw ApiException(
          504,
          'push_lookup',
          t('Push-Server nicht erreichbar'),
        );
      } on ApiException catch (e) {
        // A name server that fails for a moment: an alarm tries again.
        if (e.code == RemoteUrlPolicy.notFound) {
          attempt = (status: null, failed: true);
        }
        rethrow;
      }
      attempt = await postNotice(
        _client,
        base.replace(path: base.path.isEmpty ? '/' : base.path),
        headers: {
          'content-type': 'application/json',
          if (token != null) 'authorization': 'Bearer $token',
        },
        timeout: deadline,
        body: jsonEncode({
          'topic': topic,
          'title': details ? notice.title : 'Famio',
          'message': details ? notice.body : notice.brief,
          'tags': [notice.tag],
          // Tapped on a phone with Famio: opens what it is about (#385).
          // Only a random key: the app asks the server what it opens, so
          // ntfy learns no ids of chats or appointments (#578).
          if (notice.target != null && link != null)
            'click': NoticeLink.of(link),
          // ntfy's "low": no sound, no vibration, no pop-up.
          if (quiet) 'priority': 2,
          // "urgent": long vibration, breaks through on phones.
          if (notice.urgent) 'priority': 5,
        }),
      );
      final status = attempt.status;
      if (attempt.failed) {
        error = t('Push-Server nicht erreichbar');
      } else if (status != null && status >= 300) {
        error = t('Push-Server antwortet {status}', {'status': status});
      }
    } on ApiException catch (e) {
      error = e.message;
    }
    _db.execute('UPDATE push_targets SET last_error = ? WHERE id = ?', [
      error,
      row['id'],
    ]);
    onSent?.call(ok: error == null);
    return (error, attempt);
  }

  static PushTarget _target(Row row) => PushTarget(
    id: row['id'] as String,
    name: row['name'] as String,
    url: row['url'] as String,
    details: row['details'] == 1,
    hasToken: row['token'] != null,
    lastError: row['last_error'] as String?,
  );
}

/// How many notices each member got for one sync, and how many were left
/// out (see [PushService.noticesPerSync]).
class NoticeBudget {
  NoticeBudget(this.limit);

  final int limit;
  final _given = <String, int>{};
  final skipped = <String, int>{};

  bool take(String member) {
    final given = _given[member] ?? 0;
    if (given < limit) {
      _given[member] = given + 1;
      return true;
    }
    skipped[member] = (skipped[member] ?? 0) + 1;
    return false;
  }
}
