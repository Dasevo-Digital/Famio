import 'dart:convert';
import 'dart:io';

import 'package:famio_server/famio_server.dart';
import 'package:famio_shared/famio_shared.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';
import 'package:timezone/timezone.dart' as tz;

/// What an editor says about somebody with a care access (#722) is what the
/// server then puts on their page – as far as the app can know it, and where
/// it cannot it never says they do not see it.
void main() {
  late FamioServerApp app;
  late FamilyMember mama, papa, mia, tom, ute;
  var clock = 1000;
  final now = DateTime.now();
  final tomorrow = now.add(const Duration(days: 1));

  setUp(() {
    app = FamioServerApp.inMemory();
    FamilyMember create(
      String name, {
      MemberRole role = MemberRole.adult,
      bool admin = false,
    }) => app.accounts.create(
      username: name.toLowerCase(),
      displayName: name,
      role: role,
      isAdmin: admin,
    );
    mama = create('Mama', admin: true);
    papa = create('Papa');
    mia = create('Mia', role: MemberRole.child);
    tom = create('Tom', role: MemberRole.child);
    ute = create('Ute', role: MemberRole.guest);
  });
  tearDown(() async {
    await app.close();
    Directory(app.dataDir).deleteSync(recursive: true);
  });

  void start(CareScope scope) {
    app.care.start(ute.id, scope, createdBy: mama.id);
    ute = app.accounts.byId(ute.id)!;
  }

  /// What the app of [who] learns with the members.
  Future<List<CareAccessInfo>?> told(FamilyMember who) async {
    final response = await app.handler(
      Request(
        'GET',
        Uri.parse('http://famio.test/api/members'),
        headers: {
          'authorization': 'Bearer ${app.accounts.createSession(who.id)}',
        },
      ),
    );
    final json = jsonDecode(await response.readAsString()) as Map;
    final care = json['care'] as List?;
    return care == null
        ? null
        : [for (final c in care) CareAccessInfo.fromJson((c as Map).cast())];
  }

  DateTime today() {
    final at = tz.TZDateTime.from(now, app.location);
    return tz.TZDateTime(app.location, at.year, at.month, at.day);
  }

  /// Whether [id] is on the carer's page at [at], with all that the app says
  /// it shows.
  bool onPage(String collection, String id, DateTime at) {
    final sheet = app.care.sheet(ute.id, location: app.location, now: at);
    return switch (collection) {
      Collections.events => sheet.appointments.any((a) => a.eventId == id),
      Collections.medications => sheet.medications.any((m) => m.id == id),
      Collections.children => sheet.children.any((c) => c.id == id),
      Collections.contacts =>
        sheet.contacts.any((c) => c.id == id) ||
            sheet.children.any((c) => c.doctor?.id == id),
      _ => '${jsonEncode(sheet.toJson())} '.contains(id),
    };
  }

  /// Judges [data] as the editors of Mama and Papa do before it is saved,
  /// stores it and compares; returns what Mama's says.
  Future<RecordVisibility> check(
    String what,
    String collection,
    Map<String, Object?> data, {
    String? id,
  }) async {
    final key = id ?? newId();
    final stored = app.records.get(collection, key);
    RecordVisibility? mamas;
    final said = <(String, RecordVisibility)>[];
    final record = SyncRecord(
      collection: collection,
      id: key,
      data: data,
      updatedAt: clock += 1000,
      rev: stored?.rev ?? 0,
    );
    final members = app.accounts.members();
    for (final who in [mama, papa]) {
      final draft = RecordVisibility.asWritten(
        record,
        who.id,
        previous: stored,
        today: today(),
      );
      final info = (await told(who))!.singleWhere((c) => c.memberId == ute.id);
      final v = RecordVisibility.forMember(
        draft,
        ute,
        care: CareView(
          info,
          members: members,
          today: today(),
          timeZone: app.location.name,
          now: now,
        ),
      );
      if (who == mama) mamas = v;
      // Mama saves it: Papa would have added himself to who sees it.
      if (!RecordVisibility.inAudience(record, who.id)) continue;
      // Papa's editor only for what Papa may open.
      if (who == mama ||
          stored == null ||
          app.records.canAccess(stored, who.id)) {
        said.add((who.username, v));
      }
      said.add((
        '${who.username}, not told',
        RecordVisibility.forMember(
          draft,
          ute,
          care: CareView.unknown(
            ute.id,
            until: ute.careUntil!,
            members: members,
            today: today(),
            chosen: [if (stored != null) key],
            timeZone: app.location.name,
            now: now,
          ),
        ),
      ));
    }
    final response = app.records.sync(
      SyncRequest(since: app.records.currentRev, changes: [record]),
      mama.id,
    );
    expect(response.rejected, isEmpty, reason: what);
    final scope = app.care.scopeOf(ute.id)!;
    final at = scope.from.isAfter(now) ? scope.from : now;
    final shown = onPage(collection, key, at);
    for (final (who, v) in said) {
      final reason = '$what ($who): ${v.reach.name}, ${v.reason.name}';
      switch (v.reach) {
        case RecordReach.carePage:
          expect(shown, isTrue, reason: reason);
        case RecordReach.maybeCarePage:
          break;
        default:
          expect(shown, isFalse, reason: reason);
      }
    }
    return mamas!;
  }

  Map<String, Object?> event({
    List<String> members = const [],
    DateTime? start,
    bool confidential = false,
    String? picker,
    Recurrence? recurrence,
    List<String>? audience,
    bool allDay = false,
  }) => {
    ...CalendarEvent(
      id: '',
      title: 'Turnen',
      // A whole day goes from midnight to midnight.
      start: allDay
          ? DateTime(tomorrow.year, tomorrow.month, tomorrow.day)
          : start ?? tomorrow,
      end: allDay
          ? DateTime(tomorrow.year, tomorrow.month, tomorrow.day + 1)
          : (start ?? tomorrow).add(const Duration(hours: 1)),
      memberIds: members,
      confidential: confidential,
      pickerId: picker,
      recurrence: recurrence,
      allDay: allDay,
    ).toData(),
    SyncRecord.visibilityKey: ?audience,
  };

  Map<String, Object?> medicine([List<String>? audience]) => {
    ...Medication(
      id: '',
      name: 'Tropfen',
      personName: 'Mia',
      start: now,
    ).toData(),
    SyncRecord.visibilityKey: ?audience,
  };

  CareScope scope({
    Duration begins = const Duration(hours: -1),
    Duration ends = const Duration(days: 3),
    bool events = true,
    bool familyEvents = false,
    bool emergency = false,
    List<String> medicationIds = const [],
    List<String> childIds = const [],
    List<String> contactIds = const [],
    Map<String, List<String>?> audiences = const {},
  }) => CareScope(
    from: now.add(begins),
    until: now.add(ends),
    memberIds: [mia.id],
    events: events,
    familyEvents: familyEvents,
    emergency: emergency,
    medicationIds: medicationIds,
    childIds: childIds,
    contactIds: contactIds,
    audiences: audiences,
  );

  Future<void> appointments({required bool family, bool any = true}) async {
    Future<void> expectReach(
      String what,
      Map<String, Object?> data,
      bool seen,
    ) async {
      final v = await check(what, Collections.events, data);
      expect(
        v.reach,
        seen && any ? RecordReach.carePage : RecordReach.none,
        reason: what,
      );
    }

    await expectReach('with the child', event(members: [mia.id]), true);
    await expectReach('of another child', event(members: [tom.id]), false);
    await expectReach('of an adult', event(members: [papa.id]), false);
    await expectReach('of the whole family', event(), family);
    await expectReach(
      'confidential',
      event(members: [mia.id], confidential: true),
      false,
    );
    await expectReach(
      'confidential, the carer picks up',
      event(members: [mia.id], confidential: true, picker: ute.id),
      true,
    );
    await expectReach(
      'the carer takes part',
      event(members: [papa.id, ute.id]),
      true,
    );
    await expectReach(
      'kept from the carer',
      event(members: [mia.id], audience: [mama.id, papa.id]),
      false,
    );
    await expectReach(
      'over since days',
      event(members: [mia.id], start: now.subtract(const Duration(days: 3))),
      false,
    );
    await expectReach(
      'after the end',
      event(members: [mia.id], start: now.add(const Duration(days: 40))),
      false,
    );
    await expectReach(
      'a series since months',
      event(
        members: [mia.id],
        start: now.subtract(const Duration(days: 60)),
        recurrence: const Recurrence(RecurrenceFrequency.daily),
      ),
      true,
    );
    await expectReach(
      'a whole day',
      event(members: [mia.id], allDay: true),
      true,
    );
  }

  test('appointments', () async {
    start(scope());
    await appointments(family: false);
  });

  test('appointments, with those of the whole family', () async {
    start(scope(familyEvents: true));
    await appointments(family: true);
  });

  test('appointments when they are not shared', () async {
    start(scope(events: false, familyEvents: true));
    await appointments(family: true, any: false);
  });

  test('appointments of a care access that is still to come', () async {
    start(scope(begins: const Duration(hours: 12), familyEvents: true));
    await appointments(family: true);
    final v = await check(
      'planned',
      Collections.events,
      event(members: [mia.id]),
    );
    expect(v.from, now.add(const Duration(hours: 12)).toUtc());
  });

  test('a medication: shared, not shared, kept closer', () async {
    Future<RecordVisibility> save(Map<String, Object?> data, String id) =>
        check('medication $id', Collections.medications, data, id: id);
    SyncRecord stored(String id, Map<String, Object?> data) => SyncRecord(
      collection: Collections.medications,
      id: id,
      data: data,
      updatedAt: clock += 1000,
    );
    final all = [mama.id, papa.id];
    app.records.sync(
      SyncRequest(
        since: 0,
        changes: [
          stored('shared', medicine(all)),
          stored('other', medicine(all)),
          stored('mine', medicine([mama.id])),
        ],
      ),
      mama.id,
    );
    start(
      scope(
        medicationIds: ['shared', 'mine'],
        audiences: {
          'medications/shared': all,
          'medications/mine': [mama.id],
        },
      ),
    );

    final changed = await save(medicine(all), 'shared');
    expect(
      (changed.reach, changed.reason),
      (RecordReach.carePage, VisibilityReason.careShared),
    );
    expect((await save(medicine(all), 'other')).reach, RecordReach.none);
    expect(
      (await save(medicine([mama.id]), 'mine')).reach,
      RecordReach.carePage,
    );
    expect(
      (await check('new', Collections.medications, medicine(all))).reach,
      RecordReach.none,
    );
    // Papa no longer sees it: nor does the carer. Who could see it back then
    // nobody is told, so giving it back to him may show it again.
    expect((await save(medicine([mama.id]), 'shared')).reach, RecordReach.none);
    expect(
      (await save(medicine(all), 'shared')).reach,
      RecordReach.maybeCarePage,
    );
    expect((await save(medicine(), 'shared')).reach, RecordReach.carePage);
  });

  test('children, contacts and what is never on the page', () async {
    Map<String, Object?> child(String name) =>
        Child(id: '', name: name, birthDate: DateTime.utc(2023, 5, 1)).toData();
    app.records.sync(
      SyncRequest(
        since: 0,
        changes: [
          for (final id in ['mia', 'tom'])
            SyncRecord(
              collection: Collections.children,
              id: id,
              data: child(id),
              updatedAt: clock += 1000,
            ),
          for (final id in ['doc', 'plumber'])
            SyncRecord(
              collection: Collections.contacts,
              id: id,
              data: {'name': id},
              updatedAt: clock += 1000,
            ),
        ],
      ),
      mama.id,
    );
    final shared = scope(
      childIds: ['mia'],
      contactIds: ['doc'],
      audiences: {'children/mia': null, 'contacts/doc': null},
    );
    start(shared);
    Future<VisibilityReason> why(
      String collection,
      String id,
      Map<String, Object?> data,
    ) async =>
        (await check('$collection $id', collection, data, id: id)).reason;

    expect(
      await why(Collections.children, 'mia', child('Mia')),
      VisibilityReason.careNameOnly,
    );
    expect(
      await why(Collections.children, 'tom', child('Tom')),
      VisibilityReason.careAccess,
    );
    expect(
      await why(Collections.contacts, 'doc', {'name': 'Praxis'}),
      VisibilityReason.careShared,
    );
    expect(
      await why(Collections.contacts, 'plumber', {'name': 'Klempner'}),
      VisibilityReason.careAccess,
    );
    for (final (collection, data) in [
      (Collections.notes, {'text': 'Hallo'}),
      (Collections.tasks, {'title': 'Müll', 'assigneeId': ute.id}),
      (Collections.documents, {'title': 'Ausweis'}),
      (Collections.shoppingLists, {'name': 'Einkauf'}),
      (Collections.inbox, {'title': 'Brief', 'forChildren': true}),
    ]) {
      final v = await check(collection, collection, data);
      expect(v.reach, RecordReach.none, reason: collection);
    }
    // With the emergency facts also the birthday and the doctor.
    app.care.start(
      ute.id,
      scope(childIds: ['mia'], emergency: true, audiences: shared.audiences),
      createdBy: mama.id,
    );
    expect(
      await why(Collections.children, 'mia', child('Mia')),
      VisibilityReason.careShared,
    );
    expect(
      await why(Collections.contacts, 'doc', {'name': 'Praxis'}),
      VisibilityReason.careUnsure,
    );
  });

  test('over: nothing any more', () async {
    start(scope());
    final info = (await told(mama))!.single;
    final v =
        CareView(
          info,
          members: app.accounts.members(),
          today: today(),
          timeZone: app.location.name,
          now: now.add(const Duration(days: 4)),
        ).of(
          SyncRecord(
            collection: Collections.events,
            id: 'e',
            data: event(members: [mia.id]),
            updatedAt: 1,
          ),
        );
    expect(v.reach, RecordReach.none);
  });

  test('the adults learn no more of it than they see themselves', () async {
    app.records.sync(
      SyncRequest(
        since: 0,
        changes: [
          for (final (id, audience) in [
            ('both', [mama.id, papa.id]),
            ('mine', [mama.id]),
            // Papa sees it only since Mia does no longer.
            ('since', [mama.id, papa.id]),
          ])
            SyncRecord(
              collection: Collections.medications,
              id: id,
              data: medicine(audience),
              updatedAt: clock += 1000,
            ),
        ],
      ),
      mama.id,
    );
    start(
      scope(
        medicationIds: ['both', 'mine', 'since', 'gone'],
        audiences: {
          'medications/both': [mama.id, papa.id],
          'medications/mine': [mama.id],
          'medications/since': [mama.id, mia.id],
        },
      ),
    );
    final papas = (await told(papa))!.single.scope;
    expect(papas.medicationIds, ['both', 'since']);
    expect(papas.audiences, {
      'medications/both': [mama.id, papa.id],
    });
    expect((await told(mama))!.single.scope.medicationIds, [
      'both',
      'mine',
      'since',
    ]);
    for (final who in [mia, ute]) {
      expect(await told(who), isNull, reason: who.username);
    }
  });

  test('an open invitation counts as somebody who may see it', () async {
    app.invites.create(
      role: MemberRole.guest,
      createdBy: mama.id,
      displayName: 'Paul',
      care: scope(),
    );
    final info = (await told(papa))!.single;
    expect((info.isInvitation, info.createdBy), (true, mama.id));
    // Not who it is for.
    expect(jsonEncode(info.toJson()), isNot(contains('Paul')));
    RecordVisibility of(List<String> members) =>
        CareView(
          info,
          members: app.accounts.members(),
          today: today(),
          timeZone: app.location.name,
          now: now,
        ).of(
          SyncRecord(
            collection: Collections.events,
            id: 'e',
            data: event(members: members),
            updatedAt: 1,
          ),
        );
    expect(
      (of([mia.id]).reach, of([mia.id]).reason),
      (RecordReach.maybeCarePage, VisibilityReason.careInvited),
    );
    expect(of([tom.id]).reach, RecordReach.none);
  });
}
