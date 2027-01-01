import 'dart:io';

import 'package:famio_server/famio_server.dart';
import 'package:famio_shared/famio_shared.dart';
import 'package:test/test.dart';

/// What an editor says about who will see an entry (#710) is what the
/// server then sends: every entry is judged before it is written, as the
/// apps do, and compared with what each member's sync brings.
void main() {
  late FamioServerApp app;
  late FamilyMember mama, papa, kid, sister, oma, ha, carer;
  late List<FamilyMember> members;
  var clock = 1000;

  setUp(() {
    app = FamioServerApp.inMemory();
    FamilyMember create(String name, {MemberRole role = MemberRole.adult}) =>
        app.accounts.create(
          username: name.toLowerCase(),
          displayName: name,
          role: role,
          isAdmin: name == 'Mama',
        );
    mama = create('Mama');
    papa = create('Papa');
    kid = create('Kid', role: MemberRole.child);
    sister = create('Sister', role: MemberRole.child);
    oma = create('Oma', role: MemberRole.guest);
    ha = create('HA', role: MemberRole.service);
    final paul = create('Paul', role: MemberRole.guest);
    final now = DateTime.now();
    app.care.start(
      paul.id,
      CareScope(from: now, until: now.add(const Duration(days: 1))),
      createdBy: mama.id,
    );
    carer = app.accounts.byId(paul.id)!;
    members = [mama, papa, kid, sister, oma, ha, carer];
  });
  tearDown(() async {
    await app.close();
    Directory(app.dataDir).deleteSync(recursive: true);
  });

  SyncRecord? received(FamilyMember who, SyncRecord r) => app.records
      .sync(const SyncRequest(since: 0, changes: []), who.id)
      .changes
      .where((c) => c.collection == r.collection && c.id == r.id && !c.deleted)
      .firstOrNull;

  /// Judges [data] as [author]'s editor would, stores it and compares.
  void check(
    String what,
    String collection,
    Map<String, Object?> data, {
    FamilyMember? author,
    String? id,
    SyncRecord? appointment,
  }) {
    final writer = author ?? mama;
    final record = SyncRecord(
      collection: collection,
      id: id ?? newId(),
      data: data,
      updatedAt: clock += 1000,
      rev: app.records.get(collection, id ?? '')?.rev ?? 0,
    );
    final stored = app.records.get(collection, record.id);
    final preview = RecordVisibility.asWritten(
      record,
      writer.id,
      previous: stored,
      absences: [
        for (final r in app.records.all(Collections.absences))
          MemberAbsence.fromRecord(r),
      ],
      today: DateTime.now(),
    );
    final response = app.records.sync(
      SyncRequest(since: app.records.currentRev, changes: [record]),
      writer.id,
    );
    expect(response.rejected, isEmpty, reason: what);
    for (final m in members) {
      final expected = RecordVisibility.forMember(
        preview,
        m,
        appointment: appointment,
      );
      final got = received(m, record);
      final reach = got == null
          ? RecordReach.none
          : got.data['title'] == '' && data['title'] != ''
          ? RecordReach.busy
          : RecordReach.full;
      expect(
        reach,
        expected.reach,
        reason: '$what: ${m.displayName} (${expected.reason.name})',
      );
    }
  }

  CalendarEvent event({
    bool confidential = false,
    List<String> memberIds = const [],
    String? bringerId,
    String? pickerId,
  }) => CalendarEvent(
    id: '',
    title: 'Termin',
    start: DateTime.utc(2027, 3, 1, 9),
    end: DateTime.utc(2027, 3, 1, 10),
    confidential: confidential,
    memberIds: memberIds,
    bringerId: bringerId,
    pickerId: pickerId,
  );

  test('appointments', () {
    check('family', Collections.events, event().toData());
    check(
      'with participants',
      Collections.events,
      event(memberIds: [kid.id]).toData(),
    );
    check(
      'confidential',
      Collections.events,
      event(confidential: true).toData(),
    );
    check(
      'confidential with a child and guests driving',
      Collections.events,
      event(
        confidential: true,
        memberIds: [kid.id],
        bringerId: oma.id,
        pickerId: papa.id,
      ).toData(),
    );
    check(
      "a child's own confidential one",
      Collections.events,
      event(confidential: true, memberIds: [kid.id]).toData(),
      author: kid,
    );
    check('restricted', Collections.events, {
      ...event().toData(),
      SyncRecord.visibilityKey: [papa.id, oma.id],
    });
    check('restricted and confidential', Collections.events, {
      ...event(confidential: true, memberIds: [oma.id]).toData(),
      SyncRecord.visibilityKey: [mama.id, oma.id, kid.id, ha.id],
    });
  });

  test('a packing list reaches as far as its appointment', () {
    for (final (what, data) in [
      ('confidential', event(confidential: true, memberIds: [kid.id]).toData()),
      (
        'restricted',
        {
          ...event().toData(),
          SyncRecord.visibilityKey: [mama.id, sister.id],
        },
      ),
      ('family', event().toData()),
    ]) {
      final trip = newId();
      check('$what trip', Collections.events, data, id: trip);
      for (final audience in [
        null,
        [mama.id, kid.id, oma.id],
      ]) {
        check(
          '$what trip, list for ${audience ?? 'all'}',
          Collections.shoppingLists,
          ShoppingList(
            id: '',
            name: 'Packliste',
            packing: true,
            eventId: trip,
            visibleTo: audience,
          ).toData(),
          appointment: app.records.get(Collections.events, trip),
        );
      }
    }
    check(
      'shopping list',
      Collections.shoppingLists,
      ShoppingList(id: '', name: 'Einkauf', visibleTo: [papa.id]).toData(),
    );
  });

  test('documents', () {
    for (final category in DocumentCategory.values) {
      for (final audience in [
        null,
        <String>[],
        [papa.id, kid.id, oma.id, ha.id],
      ]) {
        check(
          '${category.name} for ${audience ?? 'all'}',
          Collections.documents,
          FamilyDocument(
            id: '',
            title: 'Dokument',
            category: category,
            file: null,
            visibleTo: audience,
          ).toData(),
        );
      }
    }
    check(
      "a child's letter from the doctor",
      Collections.documents,
      FamilyDocument(
        id: '',
        title: 'Befund',
        category: DocumentCategory.health,
        file: null,
        visibleTo: [kid.id, mama.id],
      ).toData(),
      author: kid,
    );
  });

  test('tasks, with those who take care of them', () {
    for (final audience in [
      null,
      <String>[],
      [papa.id, oma.id],
    ]) {
      for (final assignees in [
        <String>[],
        [kid.id],
        [oma.id, sister.id],
      ]) {
        check(
          'for ${audience ?? 'all'}, done by $assignees',
          Collections.tasks,
          Task(
            id: '',
            title: 'Aufgabe',
            assigneeIds: assignees,
            visibleTo: audience,
          ).toData(),
        );
      }
    }
  });

  test('a restricted task reaches whoever stands in for its assignee', () {
    String day(int offset) => DateTime.now()
        .toUtc()
        .add(Duration(days: offset))
        .toIso8601String()
        .substring(0, 10);
    void absence(int from, int to) => app.records.writeAs(papa.id, [
      SyncRecord(
        collection: Collections.absences,
        id: 'away',
        data: {
          'memberId': papa.id,
          'from': day(from),
          'to': day(to),
          'substituteId': sister.id,
          'shareRestricted': true,
        },
        updatedAt: clock += 1000,
      ),
    ]);
    absence(-3, 3);
    Map<String, Object?> task(List<String> audience) => Task(
      id: 't',
      title: 'Aufgabe',
      assigneeIds: [papa.id],
      visibleTo: audience,
    ).toData();
    check('away', Collections.tasks, task([mama.id]), id: 't');
    expect(received(sister, app.records.get('tasks', 't')!), isNotNull);
    // The app sends the audience it got, with the substitute in it.
    List<String> audience() => app.records.get('tasks', 't')!.visibleTo!;
    expect(audience(), contains(sister.id));
    check('still away', Collections.tasks, task(audience()), id: 't');
    absence(-9, -5);
    check('back again', Collections.tasks, task(audience()), id: 't');
    expect(received(sister, app.records.get('tasks', 't')!), isNull);
  });

  test('without their consent, and what only they see, it does not (#715)', () {
    final today = DateTime.now().toUtc();
    String day(int offset) =>
        today.add(Duration(days: offset)).toIso8601String().substring(0, 10);
    for (final (writer, agreed) in [
      (mama, null),
      (mama, true),
      (papa, false),
      (papa, true),
      (papa, null),
    ]) {
      app.records.writeAs(writer.id, [
        SyncRecord(
          collection: Collections.absences,
          id: 'away-${writer.id}-$agreed',
          data: {
            'memberId': papa.id,
            'from': day(-3),
            'to': day(3),
            'substituteId': sister.id,
            'shareRestricted': ?agreed,
          },
          updatedAt: clock += 1000,
        ),
      ]);
      for (final audience in [
        null,
        [papa.id],
        [papa.id, mama.id],
        [papa.id, sister.id],
      ]) {
        // Written by papa, so nobody else belongs to his own ones.
        check(
          '${writer.displayName}, $agreed: $audience',
          Collections.tasks,
          Task(
            id: '',
            title: 'Aufgabe',
            assigneeIds: [papa.id],
            visibleTo: audience,
          ).toData(),
          author: papa,
        );
      }
      app.records.writeAs(writer.id, [
        SyncRecord(
          collection: Collections.absences,
          id: 'away-${writer.id}-$agreed',
          data: const {},
          deleted: true,
          updatedAt: clock += 1000,
        ),
      ]);
    }
  });

  test('notes, health data and the inbox', () {
    for (final audience in [
      null,
      <String>[],
      [papa.id, kid.id, oma.id, ha.id],
    ]) {
      check(
        'note for ${audience ?? 'all'}',
        Collections.notes,
        FamilyNote(id: '', title: 'Notiz', visibleTo: audience).toData(),
      );
      final child = newId();
      check('child for ${audience ?? 'all'}', Collections.children, {
        ...Child(
          id: '',
          name: 'Mia',
          birthDate: DateTime(2024),
          guardianIds: audience ?? const [],
        ).toData(),
        SyncRecord.visibilityKey: audience,
      }, id: child);
      check('entry for ${audience ?? 'all'}', Collections.childEntries, {
        ...ChildEntry(
          id: '',
          childId: child,
          kind: ChildEntryKind.memory,
          date: DateTime(2026),
          title: 'Erster Schritt',
        ).toData(),
        SyncRecord.visibilityKey: audience,
      });
      if (audience == null) continue;
      check(
        'medication for $audience',
        Collections.medications,
        Medication(
          id: '',
          name: 'Tropfen',
          personName: 'Mia',
          start: DateTime(2026),
          careIds: [mama.id, ...audience],
        ).toData(),
      );
    }
    for (final author in [mama, kid]) {
      for (final forChildren in [false, true]) {
        check(
          'inbox of ${author.displayName}, for children: $forChildren',
          Collections.inbox,
          InboxItem(
            id: '',
            title: 'Brief',
            createdAt: DateTime(2026),
            createdBy: author.id,
            forChildren: forChildren,
          ).toData(),
          author: author,
        );
      }
    }
  });
}
