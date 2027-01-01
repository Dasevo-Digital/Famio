import 'dart:convert';

import 'package:famio_shared/famio_shared.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:timezone/timezone.dart' as tz;

import '../accounts.dart';
import '../api_exception.dart';
import '../i18n.dart';
import '../record_store.dart';

/// Care accesses for a period (#316): a babysitter, grandparent or
/// neighbour joins with an invitation as a guest and sees, until the end,
/// what an adult shared ([CareScope]) – and nothing else of the family.
///
/// The carer's sync brings nothing (see `RecordStore.isCarer`): everything
/// shared comes in one sheet ([sheet]) that the server puts together from
/// the scope at each request, so a change of the family's data or an
/// ended access shows at once and nothing can linger in records the app
/// keeps. At the end the account goes (see `FamioApi.endCare`).
class CareAccess {
  CareAccess(this._db, {required this.accounts, required this.records}) {
    _load();
  }

  final Database _db;
  final Accounts accounts;
  final RecordStore records;

  /// The scopes by member id, read once and after every change: asked for
  /// every record the server hands out ([isCarer]).
  var _scopes = <String, ({CareScope scope, String? createdBy})>{};

  /// Ids of ended accesses: still carers, see [isCarer].
  var _ended = <String>{};

  void _load() {
    _ended = {
      for (final row in _db.select('SELECT member_id FROM care_ended'))
        row['member_id'] as String,
    };
    _scopes = {
      for (final row in _db.select('SELECT * FROM care_access'))
        row['member_id'] as String: (
          scope: CareScope.fromJson(
            (jsonDecode(row['scope'] as String) as Map).cast(),
          ),
          createdBy: row['created_by'] as String?,
        ),
    };
  }

  /// Also after the access ended and its account went: a request of it
  /// still on the way gets nothing (see `RecordStore.isCarer`).
  bool isCarer(String memberId) =>
      _scopes.containsKey(memberId) || _ended.contains(memberId);

  /// Whether [memberId] has an access that still runs (an [isCarer] may have
  /// ended).
  bool isActive(String memberId) => _scopes.containsKey(memberId);

  CareScope? scopeOf(String memberId) => _scopes[memberId]?.scope;

  /// The adult who set the access up.
  String? createdBy(String memberId) => _scopes[memberId]?.createdBy;

  /// All care accesses, soonest end first.
  List<CareAccessInfo> all() => [
    for (final e in _scopes.entries)
      CareAccessInfo(
        memberId: e.key,
        scope: e.value.scope,
        createdBy: e.value.createdBy,
      ),
  ]..sort((a, b) => a.scope.until.compareTo(b.scope.until));

  /// [info] for the app of the adult [memberId], which tells before an entry
  /// is saved whether the carer will see it (#722). Of what was chosen one by
  /// one only what this adult sees as well, and who could see that when the
  /// access was set up only if nobody else is among them.
  CareAccessInfo knownTo(String memberId, CareAccessInfo info) {
    final scope = info.scope;
    final members = {for (final m in accounts.members()) m.id};
    final audiences = <String, List<String>?>{};
    List<String> shared(String collection, List<String> ids) {
      final seen = <String>[];
      for (final id in ids) {
        final r = records.get(collection, id);
        if (r == null || r.deleted || !records.canAccess(r, memberId)) continue;
        seen.add(id);
        final key = CareScope.audienceKey(collection, id);
        if (!scope.audiences.containsKey(key)) continue;
        final then = scope.audiences[key];
        if (then == null ||
            r.visibleTo == null ||
            scope.stillShared(key, r.visibleTo, members: members)) {
          audiences[key] = then?.where(members.contains).toList();
        }
      }
      return seen;
    }

    return CareAccessInfo(
      memberId: info.memberId,
      createdBy: info.createdBy,
      scope: CareScope(
        from: scope.from,
        until: scope.until,
        childIds: shared(Collections.children, scope.childIds),
        memberIds: scope.memberIds,
        events: scope.events,
        familyEvents: scope.familyEvents,
        contactIds: shared(Collections.contacts, scope.contactIds),
        emergency: scope.emergency,
        medicationIds: shared(Collections.medications, scope.medicationIds),
        numbers: scope.numbers,
        audiences: audiences,
      ),
    );
  }

  /// The carers whose access is over at [now].
  List<String> endedAt(DateTime now) => [
    for (final e in _scopes.entries)
      if (e.value.scope.endedAt(now)) e.key,
  ];

  /// Starts the access of [memberId] (inside the transaction that creates
  /// the account, see `Invites.redeem`).
  void start(String memberId, CareScope scope, {String? createdBy}) {
    _db.execute(
      'INSERT OR REPLACE INTO care_access'
      ' (member_id, scope, ends_at, created_by, created_at)'
      ' VALUES (?, ?, ?, ?, ?)',
      [
        memberId,
        jsonEncode(scope.toJson()),
        scope.until.millisecondsSinceEpoch,
        createdBy,
        DateTime.now().millisecondsSinceEpoch,
      ],
    );
    _load();
  }

  /// The access of [memberId] ends at [until] instead (longer or shorter).
  CareScope setUntil(String memberId, DateTime until, {DateTime? now}) {
    final current = scopeOf(memberId);
    if (current == null) {
      throw ApiException(
        404,
        'not_found',
        t('Diesen Betreuungszugang gibt es nicht'),
      );
    }
    checkPeriod(current.from, until, now: now ?? DateTime.now());
    final scope = current.withUntil(until.toUtc());
    _db.execute(
      'UPDATE care_access SET scope = ?, ends_at = ? WHERE member_id = ?',
      [
        jsonEncode(scope.toJson()),
        scope.until.millisecondsSinceEpoch,
        memberId,
      ],
    );
    _load();
    return scope;
  }

  /// Ends the access (its account goes with it, see `FamioApi.endCare`);
  /// the id stays a carer's.
  void remove(String memberId, {DateTime? now}) {
    if (!_scopes.containsKey(memberId)) return;
    _db.execute('DELETE FROM care_access WHERE member_id = ?', [memberId]);
    _db.execute(
      'INSERT OR REPLACE INTO care_ended (member_id, ended_at) VALUES (?, ?)',
      [memberId, (now ?? DateTime.now()).millisecondsSinceEpoch],
    );
    _load();
  }

  /// Throws unless [from] to [until] is a period a care access may have at
  /// [now]: it ends in the future, begins before it ends and at most
  /// [CareScope.maxAhead] from now, and lasts at most [CareScope.maxLength]
  /// from its beginning (or from now, once it has begun), its last day up
  /// to its end.
  static void checkPeriod(
    DateTime from,
    DateTime until, {
    required DateTime now,
  }) {
    if (!until.isAfter(now)) {
      throw ApiException.badRequest(
        'invalid_period',
        t('Das Ende der Betreuung muss in der Zukunft liegen'),
      );
    }
    if (!from.isBefore(until)) {
      throw ApiException.badRequest(
        'invalid_period',
        t('Die Betreuung muss vor ihrem Ende beginnen'),
      );
    }
    if (from.isAfter(now.add(CareScope.maxAhead))) {
      throw ApiException.badRequest(
        'invalid_period',
        t('Eine Betreuung beginnt höchstens {days} Tage im Voraus', {
          'days': CareScope.maxAhead.inDays,
        }),
      );
    }
    final begins = from.isAfter(now) ? from : now;
    if (until.isAfter(
      begins.add(CareScope.maxLength + const Duration(days: 1)),
    )) {
      throw ApiException.badRequest(
        'invalid_period',
        t('Eine Betreuung dauert höchstens {days} Tage', {
          'days': CareScope.maxLength.inDays,
        }),
      );
    }
  }

  /// A new scope from a request of [admin]: what is shared must exist and
  /// be the admin's to share.
  CareScope parse(
    Map<String, Object?> body, {
    required FamilyMember admin,
    required DateTime now,
  }) {
    DateTime? instant(String key) => switch (body[key]) {
      final String text => DateTime.tryParse(text)?.toUtc(),
      _ => null,
    };
    final until = instant('until');
    if (until == null) {
      throw ApiException.badRequest(
        'invalid_period',
        t('Bitte angeben, bis wann die Betreuung geht'),
      );
    }
    final from = instant('from') ?? now.toUtc();
    // A care access begins now or later; one a day back is still today.
    if (from.isBefore(now.subtract(const Duration(days: 1)))) {
      throw ApiException.badRequest(
        'invalid_period',
        t('Der Beginn der Betreuung liegt zu weit zurück'),
      );
    }
    checkPeriod(from, until, now: now);

    List<String> ids(String key) {
      final value = body[key];
      if (value == null) return const [];
      if (value is! List || value.any((id) => id is! String)) {
        throw ApiException.badRequest(
          'invalid_care',
          t('Ungültige Auswahl für die Betreuung'),
        );
      }
      return {for (final id in value) id as String}.toList();
    }

    bool shared(String collection, String id) {
      final r = records.get(collection, id);
      return r != null && !r.deleted && records.canAccess(r, admin.id);
    }

    void check(String collection, List<String> list) {
      if (list.any((id) => !shared(collection, id))) {
        throw ApiException.badRequest(
          'invalid_care',
          t('Ungültige Auswahl für die Betreuung'),
        );
      }
    }

    final childIds = ids('childIds');
    check(Collections.children, childIds);
    final memberIds = ids('memberIds');
    if (memberIds.any((id) => accounts.byId(id)?.isChild != true)) {
      throw ApiException.badRequest(
        'invalid_care',
        t('Ungültige Auswahl für die Betreuung'),
      );
    }
    if (childIds.isEmpty && memberIds.isEmpty) {
      throw ApiException.badRequest(
        'care_no_children',
        t('Bitte mindestens ein Kind auswählen'),
      );
    }
    final contactIds = ids('contactIds');
    check(Collections.contacts, contactIds);
    final medicationIds = ids('medicationIds');
    check(Collections.medications, medicationIds);
    bool flag(String key, bool fallback) => switch (body[key]) {
      final bool value => value,
      null => fallback,
      _ => throw ApiException.badRequest(
        'invalid_care',
        t('Ungültige Auswahl für die Betreuung'),
      ),
    };
    // Health data: only when asked for in so many words.
    final emergency = flag('emergency', false);
    // Who sees each of them now: one kept closer later is no longer shared.
    final audiences = <String, List<String>?>{};
    void note(String collection, String? id) {
      final r = id == null ? null : records.get(collection, id);
      if (r == null || r.deleted || !records.canAccess(r, admin.id)) return;
      audiences[CareScope.audienceKey(collection, r.id)] = r.visibleTo;
    }

    for (final id in childIds) {
      note(Collections.children, id);
      if (!emergency) continue;
      try {
        final child = Child.fromRecord(records.get(Collections.children, id)!);
        note(Collections.contacts, child.emergency.doctorContactId);
      } on Object {
        // A record that does not read shares nothing more.
      }
    }
    for (final id in contactIds) {
      note(Collections.contacts, id);
    }
    for (final id in medicationIds) {
      note(Collections.medications, id);
    }
    return CareScope(
      from: from,
      until: until,
      childIds: childIds,
      memberIds: memberIds,
      events: flag('events', true),
      familyEvents: flag('familyEvents', false),
      contactIds: contactIds,
      emergency: emergency,
      medicationIds: medicationIds,
      numbers: flag('numbers', true),
      audiences: audiences,
    );
  }

  /// What the carer [memberId] sees at [now] (the clock by default), in the
  /// family's [location].
  ///
  /// Put together anew each time by the rule the apps know too ([CareView]),
  /// so what changed since the access was set up counts: every shared item
  /// must still be visible to whoever stands for the access and to no fewer
  /// people than when it was shared, a covered child account must still be a
  /// child's, and a record that does not read is left out. Before the
  /// access begins ([CareScope.from]) there is only the period and the
  /// children's names: no health data, contacts or appointments for an
  /// account that may exist weeks ahead.
  CareSheet sheet(
    String memberId, {
    required tz.Location location,
    DateTime? now,
  }) {
    final access = _scopes[memberId];
    if (access == null) {
      throw ApiException(
        404,
        'not_found',
        t('Diesen Betreuungszugang gibt es nicht'),
      );
    }
    final scope = access.scope;
    final at = now ?? DateTime.now();
    final members = {for (final m in accounts.members()) m.id: m};
    final today = tz.TZDateTime.from(at, location);
    final view = CareView(
      CareAccessInfo(
        memberId: memberId,
        scope: scope,
        createdBy: access.createdBy,
      ),
      members: members.values,
      today: tz.TZDateTime(location, today.year, today.month, today.day),
      timeZone: location.name,
      now: at,
    );
    final begun = view.begun;
    final health = begun && scope.emergency;

    SyncRecord? shared(String collection, String? id) {
      if (id == null) return null;
      final r = records.get(collection, id);
      return r == null || r.deleted || !view.stillShared(r) ? null : r;
    }

    // A record that no longer reads is left out, not the whole page.
    T? read<T>(SyncRecord? r, T Function(SyncRecord r) parse) {
      if (r == null) return null;
      try {
        return parse(r);
      } on Object {
        return null;
      }
    }

    final covered = view.covered;
    final children = <CareChild>[];
    for (final id in scope.childIds) {
      final child = read(shared(Collections.children, id), Child.fromRecord);
      if (child == null) continue;
      children.add(
        CareChild(
          id: child.id,
          name: child.name,
          color: child.color,
          // The rest of a child's record is health data.
          birthDate: health ? child.birthDate : null,
          emergency: health ? child.emergency : null,
          doctor: health
              ? read(
                  shared(Collections.contacts, child.emergency.doctorContactId),
                  FamilyContact.fromRecord,
                )
              : null,
        ),
      );
    }
    String fold(String name) => name.trim().toLowerCase();
    final named = {for (final c in children) fold(c.name)};
    for (final id in covered) {
      final m = members[id]!;
      // A child of the kids' section with the same name is the same child.
      if (named.contains(fold(m.displayName))) continue;
      children.add(CareChild(id: m.id, name: m.name, color: m.color));
    }

    // Names the carer may read beside an appointment: the children it
    // looks after, the adults and itself – no other child of the family.
    String? name(String? id) {
      final m = id == null ? null : members[id];
      if (m == null) return null;
      return m.isAdult || id == memberId || covered.contains(id)
          ? m.name
          : null;
    }

    final appointments = <CareAppointment>[];
    if (begun && scope.events) {
      for (final r in records.all(Collections.events)) {
        final event = read(
          r,
          (r) => CalendarEvent.fromRecord(r).inTimeZone(location.name),
        );
        if (event == null || !view.sharesEvent(r, event)) continue;
        final occurrences = read(r, (_) => view.occurrences(event)) ?? const [];
        for (final o in occurrences) {
          appointments.add(
            CareAppointment(
              eventId: event.id,
              title: event.title,
              start: o.start,
              end: o.end,
              allDay: event.allDay,
              location: event.location,
              notes: event.notes,
              who: [for (final id in event.memberIds) ?name(id)],
              bringer: name(event.bringerId),
              picker: name(event.pickerId),
              mine: view.takesPart(event),
            ),
          );
        }
      }
      appointments.sort((a, b) => a.start.compareTo(b.start));
    }

    return CareSheet(
      scope: scope,
      children: children,
      appointments: appointments.take(_maxAppointments).toList(),
      contacts: [
        if (begun)
          for (final id in scope.contactIds)
            ?read(shared(Collections.contacts, id), FamilyContact.fromRecord),
      ],
      medications: [
        if (begun)
          for (final id in scope.medicationIds)
            ?read(shared(Collections.medications, id), Medication.fromRecord),
      ],
      by: switch (access.createdBy) {
        final String id => members[id]?.name,
        null => null,
      },
    );
  }

  /// More than enough for a month of a family's appointments.
  static const _maxAppointments = 500;
}
