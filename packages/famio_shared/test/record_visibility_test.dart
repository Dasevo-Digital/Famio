import 'package:famio_shared/famio_shared.dart';
import 'package:test/test.dart';

/// Who gets a record as far as it, the role and the id decide it (#710).
void main() {
  const roles = {
    'A': MemberRole.adult,
    'C': MemberRole.child,
    'G': MemberRole.guest,
    'S': MemberRole.service,
  };

  SyncRecord record(
    String collection, [
    Map<String, Object?> data = const {},
    List<String>? audience,
  ]) => SyncRecord(
    collection: collection,
    id: 'r',
    data: {...data, SyncRecord.visibilityKey: ?audience},
    updatedAt: 1,
    updatedBy: 'author',
  );

  RecordVisibility of(
    SyncRecord r,
    MemberRole role, {
    String id = 'x',
    SyncRecord? appointment,
  }) => RecordVisibility.of(r, id, role, appointment: appointment);

  String received(SyncRecord r) => [
    for (final MapEntry(key: letter, value: role) in roles.entries)
      if (of(r, role).visible) letter,
  ].join();

  // Per collection: who gets a record for the whole family, and who of
  // those its audience names. A new collection has to be put here.
  const family = ('ACGS', 'ACGS');
  const notGuests = ('ACS', 'ACS');
  const health = ('A', 'AC');
  const adults = ('A', 'A');
  const table = {
    Collections.assignmentResponses: family,
    Collections.wishes: family,
    Collections.wishClaims: family,
    Collections.notes: family,
    Collections.shoppingAisles: family,
    Collections.shoppingHistory: family,
    Collections.shoppingLists: family,
    Collections.shoppingItems: family,
    Collections.events: family,
    Collections.eventComments: family,
    Collections.chatMessages: family,
    Collections.chatReads: family,
    Collections.pollVotes: family,
    Collections.recipes: family,
    Collections.mealPlan: family,
    Collections.contacts: family,
    Collections.chores: family,
    Collections.routines: family,
    Collections.routineRuns: family,
    Collections.listTemplates: family,
    Collections.pantryItems: family,
    // Guests get tasks only when assigned or shown to them.
    Collections.tasks: ('ACS', 'ACGS'),
    Collections.conflicts: notGuests,
    Collections.loans: notGuests,
    Collections.externalPhotos: notGuests,
    Collections.externalBirthdays: notGuests,
    Collections.savingsGoals: notGuests,
    Collections.locationSettings: notGuests,
    Collections.trips: notGuests,
    Collections.deadlines: notGuests,
    Collections.wasteSettings: notGuests,
    Collections.sosSettings: notGuests,
    Collections.sosAlerts: notGuests,
    Collections.vacations: notGuests,
    Collections.absences: notGuests,
    Collections.rewards: notGuests,
    Collections.pointEntries: notGuests,
    Collections.allowances: notGuests,
    Collections.moneyEntries: notGuests,
    Collections.timetables: notGuests,
    Collections.budgetEntries: notGuests,
    Collections.budgetSettings: notGuests,
    Collections.calendarSubscriptions: notGuests,
    Collections.externalEvents: notGuests,
    Collections.calendarSyncStatus: notGuests,
    Collections.places: notGuests,
    Collections.memberLocations: notGuests,
    Collections.locationAlerts: notGuests,
    // No papers and scanned letters for Home Assistant or a wall display.
    Collections.documents: ('AC', 'AC'),
    Collections.externalDocuments: ('AC', 'AC'),
    // Nor when somebody is busy at work.
    Collections.busyTimes: ('AC', 'AC'),
    // Children: only what was shared with them or they filed themselves.
    Collections.inbox: ('A', 'A'),
    Collections.children: health,
    Collections.childEntries: health,
    Collections.childLogs: health,
    Collections.pregnancies: health,
    Collections.medications: health,
    Collections.medicationIntakes: health,
    Collections.memberEmergency: adults,
    Collections.subscriptions: adults,
    Collections.arrivalWatches: adults,
  };

  test('collections, roles and audiences', () {
    expect(table.keys.toSet(), Collections.all);
    for (final MapEntry(key: collection, value: (all, named))
        in table.entries) {
      expect(received(record(collection)), all, reason: '$collection, family');
      expect(
        received(record(collection, const {}, ['x', 'y'])),
        named,
        reason: '$collection, named',
      );
      expect(
        received(record(collection, const {}, ['y'])),
        '',
        reason: '$collection, others named',
      );
      expect(received(record(collection, const {}, [])), '');
    }
  });

  test('documents about health', () {
    const data = {'category': 'health'};
    for (final c in [Collections.documents, Collections.externalDocuments]) {
      expect(received(record(c, data)), 'A');
      expect(received(record(c, data, ['x'])), 'AC');
      expect(
        of(record(c, data), MemberRole.child).reason,
        VisibilityReason.healthNotChosen,
      );
      expect(
        of(record(c, data, ['x']), MemberRole.guest).reason,
        VisibilityReason.guestArea,
      );
      expect(
        of(record(c, data, ['x']), MemberRole.service).reason,
        VisibilityReason.serviceHidden,
      );
    }
    expect(
      of(record(Collections.children, const {}, ['x']), MemberRole.service),
      isA<RecordVisibility>().having(
        (v) => v.reason,
        'reason',
        VisibilityReason.serviceHealth,
      ),
    );
  });

  test('a confidential appointment', () {
    final e = record(Collections.events, {
      'title': 'Therapie',
      'location': 'Praxis',
      'notes': 'n',
      'files': [1],
      'confidential': true,
      'memberIds': ['kid'],
      'bringerId': 'oma',
      'pickerId': null,
    });
    (RecordReach, VisibilityReason) at(String id, MemberRole role) {
      final v = of(e, role, id: id);
      return (v.reach, v.reason);
    }

    expect(at('x', MemberRole.adult), (
      RecordReach.full,
      VisibilityReason.adult,
    ));
    expect(at('kid', MemberRole.child), (
      RecordReach.full,
      VisibilityReason.takesPart,
    ));
    expect(at('oma', MemberRole.guest), (
      RecordReach.full,
      VisibilityReason.takesPart,
    ));
    expect(at('author', MemberRole.child), (
      RecordReach.full,
      VisibilityReason.own,
    ));
    expect(at('x', MemberRole.child), (
      RecordReach.none,
      VisibilityReason.confidential,
    ));
    expect(at('x', MemberRole.guest), (
      RecordReach.none,
      VisibilityReason.confidential,
    ));
    expect(at('kid', MemberRole.service), (
      RecordReach.busy,
      VisibilityReason.confidentialBusy,
    ));

    final masked = RecordVisibility.shown(e, MemberRole.service).data;
    expect(
      [masked['title'], masked['location'], masked['notes']],
      ['', '', ''],
    );
    expect(masked, isNot(contains('files')));
    expect(RecordVisibility.shown(e, MemberRole.child), same(e));

    // An audience that leaves the wall display out leaves it nothing.
    final few = record(Collections.events, e.data, ['kid']);
    expect(of(few, MemberRole.service).reach, RecordReach.none);
  });

  test('comments and packing lists reach as far as their appointment', () {
    final confidential = record(Collections.events, {
      'confidential': true,
      'memberIds': ['kid'],
    });
    final few = record(Collections.events, const {}, ['y']);
    for (final c in [
      Collections.eventComments,
      Collections.shoppingLists,
      Collections.shoppingItems,
    ]) {
      expect(
        of(record(c), MemberRole.adult, appointment: confidential).visible,
        isTrue,
      );
      expect(
        of(
          record(c),
          MemberRole.child,
          id: 'kid',
          appointment: confidential,
        ).visible,
        isTrue,
      );
      for (final role in [
        MemberRole.child,
        MemberRole.guest,
        MemberRole.service,
      ]) {
        expect(
          of(record(c), role, appointment: confidential),
          isA<RecordVisibility>()
              .having((v) => v.reach, 'reach', RecordReach.none)
              .having((v) => v.reason, 'why', VisibilityReason.confidential),
          reason: '$c, $role',
        );
      }
      // Also adults it does not reach, although the list names them.
      expect(
        of(
          record(c, const {}, ['x']),
          MemberRole.adult,
          appointment: few,
        ).reason,
        VisibilityReason.appointment,
      );
    }
    // A calendar app's own mark is not Famio's.
    final external = SyncRecord(
      collection: Collections.externalEvents,
      id: 'e',
      data: const {'confidential': true},
      updatedAt: 1,
    );
    expect(
      of(
        record(Collections.eventComments),
        MemberRole.child,
        appointment: external,
      ).visible,
      isTrue,
    );
  });

  test('the inbox and children', () {
    final hidden = record(Collections.inbox, const {'createdBy': 'kid'});
    expect(
      of(hidden, MemberRole.child, id: 'kid').reason,
      VisibilityReason.own,
    );
    expect(
      of(hidden, MemberRole.child).reason,
      VisibilityReason.notForChildren,
    );
    expect(of(hidden, MemberRole.adult).reason, VisibilityReason.adult);
    final shared = record(Collections.inbox, const {'forChildren': true});
    expect(received(shared), 'AC');
    expect(of(shared, MemberRole.child).reason, VisibilityReason.everyone);
  });

  test('tasks and those who take care of them', () {
    final assigned = record(Collections.tasks, const {
      'assigneeId': 'x',
      'assigneeIds': ['x', 'z'],
    });
    expect(received(assigned), 'ACGS');
    expect(of(assigned, MemberRole.guest).reason, VisibilityReason.assigned);
    expect(
      of(assigned, MemberRole.guest, id: 'y').reason,
      VisibilityReason.guestTask,
    );
  });

  test('a care access gets nothing', () {
    final carer = FamilyMember(
      id: 'x',
      username: 'x',
      displayName: 'Ute',
      role: MemberRole.guest,
      careUntil: DateTime(2027),
    );
    final v = RecordVisibility.forMember(
      record(Collections.events, const {}, ['x']),
      carer,
    );
    expect((v.visible, v.reason), (false, VisibilityReason.careAccess));
  });

  group('what the server adds when it is written', () {
    final today = DateTime(2026, 12, 31);

    test('the author', () {
      final r = RecordVisibility.asWritten(
        record(Collections.documents, const {}, ['a']),
        'me',
        today: today,
      );
      expect(r.visibleTo, ['a', 'me']);
      expect(r.updatedBy, 'me');
      expect(
        RecordVisibility.asWritten(
          record(Collections.documents),
          'me',
          today: today,
        ).visibleTo,
        isNull,
      );
    });

    test('who takes care of a task or stands in for them', () {
      final away = MemberAbsence(
        id: 'a',
        memberId: 'papa',
        from: DateTime(2026, 12, 30),
        to: DateTime(2027),
        substituteId: 'oma',
        shareRestricted: true,
      );
      final task = record(
        Collections.tasks,
        const {'assigneeId': 'papa'},
        ['me'],
      );
      final written = RecordVisibility.asWritten(
        task,
        'me',
        absences: [away],
        today: today,
      );
      expect(written.visibleTo, ['me', 'papa', 'oma']);
      expect(
        of(written, MemberRole.guest, id: 'oma').reason,
        VisibilityReason.standsIn,
      );
      // Written again once he is back, with the audience the app got.
      final later = RecordVisibility.asWritten(
        written.copyWith(data: {...written.data}..remove('substitutes')),
        'me',
        previous: written,
        absences: [away],
        today: DateTime(2027, 2),
      );
      expect(later.visibleTo, ['me', 'papa']);
    });

    test('a substitute sees restricted tasks only with consent (#715)', () {
      MemberAbsence away({required bool agreed}) => MemberAbsence(
        id: 'a',
        memberId: 'papa',
        from: DateTime(2026, 12, 30),
        to: DateTime(2027),
        substituteId: 'oma',
        shareRestricted: agreed,
      );
      List<String>? audience(
        List<String>? chosen, {
        required bool agreed,
        SyncRecord? previous,
        Map<String, Object?> data = const {},
      }) => RecordVisibility.asWritten(
        record(Collections.tasks, {'assigneeId': 'papa', ...data}, chosen),
        'papa',
        previous: previous,
        absences: [away(agreed: agreed)],
        today: today,
      ).visibleTo;

      expect(audience(['papa', 'me'], agreed: false), ['papa', 'me']);
      expect(audience(['papa', 'me'], agreed: true), ['papa', 'me', 'oma']);
      // What only they see stays with them either way.
      expect(audience(['papa'], agreed: true), ['papa']);
      expect(audience(const [], agreed: true), ['papa']);
      // The whole family: nothing to add.
      expect(audience(null, agreed: false), isNull);
      // Chosen anyway.
      expect(audience(['papa', 'oma'], agreed: false), ['papa', 'oma']);

      // An app that still has the substitute in it says so itself, and
      // takes nobody else out of the audience this way.
      final stored = record(
        Collections.tasks,
        const {'assigneeId': 'papa'},
        ['papa', 'me'],
      );
      expect(
        audience(
          ['papa', 'me', 'oma'],
          agreed: false,
          previous: stored,
          data: const {
            'substitutes': ['oma', 'me'],
          },
        ),
        ['papa', 'me'],
      );
    });
  });
}
