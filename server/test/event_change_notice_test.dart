import 'dart:io';

import 'package:famio_server/famio_server.dart';
import 'package:famio_shared/famio_shared.dart';
import 'package:test/test.dart';

/// Who takes part in an appointment or drives hears when somebody else
/// moves, changes or cancels it (#648); nobody hears about notes, what is
/// over, or what they may not see.
void main() {
  late FamioServerApp app;
  late FamilyMember mama, papa, mia, oma;

  setUp(() {
    app = FamioServerApp.inMemory();
    mama = app.accounts.create(
      username: 'mama',
      displayName: 'Mama',
      isAdmin: true,
    );
    papa = app.accounts.create(username: 'papa', displayName: 'Papa');
    mia = app.accounts.create(
      username: 'mia',
      displayName: 'Mia',
      role: MemberRole.child,
    );
    oma = app.accounts.create(username: 'oma', displayName: 'Oma');
  });
  tearDown(() async {
    await app.close();
    Directory(app.dataDir).deleteSync(recursive: true);
  });

  // Far away, so that nothing here is ever over; a Wednesday in March, one
  // hour ahead of UTC in Berlin.
  DateTime at(int hour, {int day = 16, int minute = 0}) =>
      DateTime.utc(2050, 3, day, hour - 1, minute);
  final before = DateTime.utc(2050, 3, 10);

  CalendarEvent event({
    String id = 'e1',
    String title = 'Zahnarzt',
    DateTime? start,
    DateTime? end,
    List<String> who = const [],
    String place = '',
    String notes = '',
    String? bringer,
    String? picker,
    bool confidential = false,
    bool allDay = false,
    bool confirm = false,
    Recurrence? every,
    Set<DateTime> without = const {},
  }) => CalendarEvent(
    id: id,
    title: title,
    start: start ?? at(15),
    end: end ?? (start ?? at(15)).add(const Duration(hours: 1)),
    memberIds: who,
    location: place,
    notes: notes,
    bringerId: bringer,
    pickerId: picker,
    confidential: confidential,
    allDay: allDay,
    recurrence: every,
    exceptions: without,
    assignmentConfirmation: AssignmentSettings(required: confirm),
  );

  var n = 0;
  int stamp() => DateTime.now().millisecondsSinceEpoch + ++n;

  SyncRecord rec(CalendarEvent e, [Map<String, Object?> more = const {}]) =>
      SyncRecord(
        collection: Collections.events,
        id: e.id,
        data: {...e.toData(), ...more},
        updatedAt: stamp(),
      );

  SyncRecord gone(String id) => SyncRecord(
    collection: Collections.events,
    id: id,
    data: const {},
    deleted: true,
    updatedAt: stamp(),
  );

  SyncResponse sync(FamilyMember who, List<SyncRecord> changes) =>
      app.records.sync(SyncRequest(since: 0, changes: changes), who.id);

  final seen = <String, int>{};
  setUp(seen.clear);

  /// What [who] was told since the last call, as "title | body".
  List<String> told(FamilyMember who, {DateTime? now}) {
    app.push.tellEventChanges(now: now);
    final notices = app.notices.after(who.id, seen[who.id] ?? 0);
    if (notices.isNotEmpty) seen[who.id] = notices.last['id'] as int;
    return [for (final x in notices) '${x['title']} | ${x['body']}'];
  }

  Map<String, Object?> last(FamilyMember who) =>
      app.notices.after(who.id, 0).last;

  void nobody() {
    for (final who in [mama, papa, mia, oma]) {
      expect(told(who), isEmpty, reason: who.displayName);
    }
  }

  /// Creates [e] as Mama and forgets what that told.
  void given(CalendarEvent e, [Map<String, Object?> more = const {}]) {
    sync(mama, [rec(e, more)]);
    [mama, papa, mia, oma].forEach(told);
  }

  group('new', () {
    test('who drives is told so, who takes part as before', () {
      sync(mama, [
        rec(
          event(
            title: 'Schwimmen',
            who: [mia.id, mama.id],
            bringer: papa.id,
            picker: oma.id,
            place: 'Hallenbad',
          ),
        ),
      ]);
      expect(told(mia), ['Neuer Termin: Schwimmen | Mi, 16.03. 15:00 Uhr']);
      expect(told(papa), [
        'Du bringst: Schwimmen | Mi, 16.03. 15:00 Uhr · Hallenbad',
      ]);
      expect(told(oma), [
        'Du holst ab: Schwimmen | Mi, 16.03. 16:00 Uhr · Hallenbad',
      ]);
      expect(told(mama), isEmpty);
      expect(last(papa)['brief'], 'Du bist für eine Fahrt eingetragen');
      expect(last(papa)['target'], 'event:e1');
    });

    test('for the whole family: only the drivers', () {
      sync(mama, [rec(event(bringer: papa.id, picker: papa.id))]);
      expect(told(papa), [
        'Du bringst und holst ab: Zahnarzt | Mi, 16.03. 15:00–16:00',
      ]);
      expect(told(mia), isEmpty);
    });

    test('a reply asked for is mentioned', () {
      sync(mama, [rec(event(bringer: papa.id, confirm: true))]);
      expect(told(papa), [
        'Du bringst: Zahnarzt | Mi, 16.03. 15:00 Uhr · '
            'Bitte zusagen oder absagen',
      ]);
    });

    test('nothing about one that is over', () {
      sync(mama, [
        rec(event(start: DateTime.utc(2020, 5, 5, 10), who: [papa.id])),
      ]);
      nobody();
    });
  });

  test('one without an end lasts an hour', () {
    given(event(end: at(15), who: [papa.id]));
    sync(mama, [gone('e1')]);
    expect(told(papa, now: at(15, minute: 59)), hasLength(1));
    given(event(id: 'e2', end: at(15), who: [papa.id]));
    sync(mama, [gone('e2')]);
    expect(told(papa, now: at(16)), isEmpty);
  });

  group('changed', () {
    test('another time: old and new, the date only if it differs', () {
      given(event(who: [papa.id, mama.id]));
      sync(mama, [
        rec(event(start: at(14), who: [papa.id, mama.id])),
      ]);
      expect(told(papa), ['Termin geändert: Zahnarzt | 15:00 → 14:00']);
      expect(last(papa)['brief'], 'Termin geändert');
      expect(last(papa)['target'], 'event:e1');
      expect(told(mama), isEmpty);

      sync(mama, [
        rec(event(start: at(14, day: 17), who: [papa.id, mama.id])),
      ]);
      expect(told(papa), [
        'Termin geändert: Zahnarzt | '
            'Mi, 16.03. 14:00 Uhr → Do, 17.03. 14:00 Uhr',
      ]);
    });

    test('end, length and all day', () {
      given(event(who: [papa.id]));
      sync(mama, [
        rec(event(end: at(17), who: [papa.id])),
      ]);
      expect(told(papa), ['Termin geändert: Zahnarzt | Ende: 16:00 → 17:00']);
      sync(mama, [
        rec(event(start: at(14), end: at(15), who: [papa.id])),
      ]);
      expect(told(papa), [
        'Termin geändert: Zahnarzt | 15:00–17:00 → 14:00–15:00',
      ]);
      sync(mama, [
        rec(
          event(
            start: DateTime(2050, 3, 16),
            end: DateTime(2050, 3, 18),
            allDay: true,
            who: [papa.id],
          ),
        ),
      ]);
      expect(told(papa), [
        'Termin geändert: Zahnarzt | '
            'Mi, 16.03. 14:00 Uhr → Mi, 16.03. – Do, 17.03.',
      ]);
    });

    test('place and driver, for who takes part and who drives', () {
      given(
        event(
          who: [mia.id],
          place: 'Praxis Nord',
          bringer: oma.id,
          picker: papa.id,
        ),
      );
      sync(mama, [
        rec(
          event(
            who: [mia.id],
            place: 'Praxis Süd',
            bringer: papa.id,
            picker: papa.id,
          ),
        ),
      ]);
      expect(told(mia), [
        'Termin geändert: Zahnarzt | '
            'Ort: Praxis Nord → Praxis Süd · Bringen: Oma → Papa',
      ]);
      expect(told(papa), [
        'Du bringst: Zahnarzt | Ort: Praxis Nord → Praxis Süd',
      ]);
      // Oma only drove: she is out of it, and hears by whom.
      expect(told(oma), [
        'Du bringst nicht mehr: Zahnarzt | '
            'Mi, 16.03. 15:00 Uhr · Bringen: Papa',
      ]);
    });

    test('whoever is added gets it as new, whoever is removed is told', () {
      given(event(who: [papa.id]));
      sync(mama, [
        rec(event(start: at(14), who: [oma.id, mama.id])),
      ]);
      expect(told(oma), ['Neuer Termin: Zahnarzt | Mi, 16.03. 14:00 Uhr']);
      expect(told(papa), ['Nicht mehr dabei: Zahnarzt | Mi, 16.03. 14:00 Uhr']);
    });

    test('for the whole family: only who drives', () {
      given(event(bringer: papa.id));
      sync(mama, [rec(event(start: at(14), bringer: papa.id))]);
      expect(told(papa), ['Termin geändert: Zahnarzt | 15:00 → 14:00']);
      expect(told(mia), isEmpty);
      expect(told(oma), isEmpty);
    });

    test('an agreed lift is asked for again when it moves', () {
      given(event(bringer: papa.id, confirm: true));
      sync(mama, [rec(event(start: at(14), bringer: papa.id, confirm: true))]);
      expect(told(papa), [
        'Termin geändert: Zahnarzt | '
            '15:00 → 14:00 · Bitte zusagen oder absagen',
      ]);
    });

    test('notes, title, reminders, files and audience are no news', () {
      given(event(who: [papa.id, mia.id]));
      sync(mama, [
        rec(
          event(title: 'Zahnarzt Dr. M.', notes: 'x', who: [mia.id, papa.id]),
          {
            'reminderMinutes': 30,
            'reminders': [30],
            'countdown': true,
            'files': <Object?>[],
            'visibleTo': [mama.id, papa.id, mia.id],
          },
        ),
      ]);
      nobody();
    });

    test('nothing about one that is over, nor an imported one', () {
      final old = DateTime.utc(2020, 5, 5, 10);
      given(event(start: old, who: [papa.id]));
      sync(mama, [
        rec(event(start: old.add(const Duration(hours: 2)), who: [papa.id])),
      ]);
      nobody();
      given(event(id: 'e2', who: [papa.id]), {'sourceId': 'abo'});
      sync(mama, [
        rec(event(id: 'e2', start: at(14), who: [papa.id]), {
          'sourceId': 'abo',
        }),
      ]);
      nobody();
    });

    test('what the server writes itself is not told', () {
      given(event(who: [papa.id]));
      app.records.writeAsServer([
        rec(event(start: at(14), who: [papa.id])),
      ]);
      app.records.wipe();
      nobody();
    });

    test('a change that was not stored is not told', () {
      given(event(who: [papa.id, mama.id]));
      final stored = app.records.get(Collections.events, 'e1')!;
      final late = sync(oma, [
        rec(
          event(start: at(9), who: [papa.id, mama.id]),
        ).copyWith(updatedAt: stored.updatedAt - 1000),
      ]);
      expect(late.rejected, hasLength(1));
      nobody();
    });
  });

  group('cancelled', () {
    test('with its time, opening that day', () {
      given(event(who: [papa.id], bringer: oma.id));
      sync(mama, [gone('e1')]);
      expect(told(papa), ['Abgesagt: Zahnarzt | Mi, 16.03. 15:00 Uhr']);
      expect(told(oma), ['Abgesagt: Zahnarzt | Mi, 16.03. 15:00 Uhr']);
      expect(told(mia), isEmpty);
      expect(last(papa)['brief'], 'Termin abgesagt');
      expect(last(papa)['target'], 'day:@2050-03-16T00:00:00.000');
    });

    test('not when it is over', () {
      given(event(who: [papa.id]));
      sync(mama, [gone('e1')]);
      app.push.tellEventChanges(now: DateTime.utc(2050, 3, 16, 15));
      nobody();
    });

    test('deleting everything tells nobody', () {
      given(event(who: [papa.id]));
      sync(mama, [gone('e1')]);
      app.push.forgetEventChanges();
      nobody();
    });
  });

  group('who may not see it', () {
    test('removed and out of the audience: nothing', () {
      given(event(who: [papa.id, oma.id]));
      sync(mama, [
        rec(event(start: at(14), who: [oma.id]), {
          'visibleTo': [mama.id, oma.id],
        }),
      ]);
      expect(told(papa), isEmpty);
      expect(told(oma), ['Termin geändert: Zahnarzt | 15:00 → 14:00']);
      sync(mama, [gone('e1')]);
      expect(told(papa), isEmpty);
      expect(told(oma), hasLength(1));
    });

    test('hidden first, then deleted: nothing either', () {
      given(event(who: [papa.id, oma.id]));
      sync(mama, [
        rec(event(who: [oma.id]), {
          'visibleTo': [mama.id, oma.id],
        }),
      ]);
      sync(mama, [gone('e1')]);
      expect(told(papa), isEmpty);
      expect(told(oma), hasLength(1));
    });

    test('hidden by somebody else before it is told: nothing', () {
      given(event(who: [papa.id]));
      sync(mama, [
        rec(event(start: at(14), who: [papa.id])),
      ]);
      app.records.writeAsServer([
        rec(event(start: at(14), who: [papa.id]), {
          'visibleTo': [mama.id],
        }),
      ]);
      expect(told(papa), isEmpty);
    });

    test('a child removed from a confidential one: nothing', () {
      given(event(who: [papa.id, mia.id], confidential: true));
      sync(mama, [
        rec(event(who: [papa.id], confidential: true)),
      ]);
      expect(told(mia), isEmpty);
    });
  });

  test('confidential: neither title nor place nor time', () {
    sync(mama, [
      rec(
        event(
          title: 'Psychotherapie',
          place: 'Praxis Nord',
          who: [papa.id],
          bringer: oma.id,
          confidential: true,
        ),
      ),
    ]);
    expect(told(papa), ['Neuer Termin für dich | Mama']);
    expect(told(oma), ['Du bist für eine Fahrt eingetragen | Mama']);
    sync(mama, [
      rec(
        event(
          title: 'Psychotherapie',
          place: 'Praxis Süd',
          start: at(14),
          who: [papa.id],
          bringer: oma.id,
          confidential: true,
        ),
      ),
    ]);
    expect(told(papa), ['Termin geändert | Mama']);
    // No longer confidential: what it was stays untold.
    sync(mama, [
      rec(event(title: 'Psychotherapie', start: at(13), who: [papa.id])),
    ]);
    expect(told(papa), ['Termin geändert | Mama']);
    sync(mama, [
      rec(event(title: 'Psychotherapie', who: [papa.id], confidential: true)),
    ]);
    expect(told(papa), ['Termin geändert | Mama']);
    sync(mama, [gone('e1')]);
    expect(told(papa), ['Termin abgesagt | Mama']);
  });

  group('series', () {
    const weekly = Recurrence(RecurrenceFrequency.weekly);
    // Swimming on Wednesdays, for months already.
    CalendarEvent swim({
      int hour = 15,
      int day = 5,
      Set<DateTime> without = const {},
      String? bringer,
    }) => event(
      id: 's1',
      title: 'Schwimmen',
      start: DateTime.utc(2050, 1, day, hour - 1),
      who: [papa.id],
      every: weekly,
      without: without,
      bringer: bringer,
    );

    test('one date moved is one notice, not a cancellation and a new one', () {
      given(swim());
      sync(mama, [
        // The new appointment first: the order in a sync does not matter.
        rec(event(id: 'x', title: 'Schwimmen', start: at(17), who: [papa.id])),
        rec(swim(without: {DateTime(2050, 3, 16)})),
      ]);
      expect(told(papa, now: before), [
        'Termin geändert: Schwimmen | 15:00 → 17:00',
      ]);
      expect(last(papa)['target'], 'event:x');
      // Another date, with a new title but at its time.
      sync(mama, [
        rec(swim(without: {DateTime(2050, 3, 16), DateTime(2050, 3, 23)})),
        rec(
          event(
            id: 'y',
            title: 'Schwimmfest',
            start: at(15, day: 23),
            place: 'Freibad',
            who: [papa.id],
          ),
        ),
      ]);
      expect(told(papa, now: before), [
        'Termin geändert: Schwimmfest | statt Schwimmen · Ort: Freibad',
      ]);
    });

    test('something else at the time of a date taken out (#676)', () {
      given(swim());
      // For the same people: one notice that names both.
      sync(mama, [
        rec(swim(without: {DateTime(2050, 3, 16)})),
      ]);
      sync(mama, [
        rec(event(id: 'z', who: [papa.id])),
      ]);
      expect(told(mama, now: before), isEmpty);
      expect(told(papa, now: before), [
        'Termin geändert: Zahnarzt | statt Schwimmen',
      ]);
      // For others: the one is cancelled, the other one is theirs.
      sync(mama, [
        rec(swim(without: {DateTime(2050, 3, 16), DateTime(2050, 3, 23)})),
        rec(
          event(
            id: 'y',
            title: 'Friseur',
            start: at(15, day: 23),
            who: [oma.id],
          ),
        ),
      ]);
      expect(told(papa, now: before), [
        'Abgesagt: Schwimmen | Mi, 23.03. 15:00 Uhr',
      ]);
      expect(told(oma, now: before), [
        'Neuer Termin: Friseur | Mi, 23.03. 15:00 Uhr',
      ]);
      // Neither does a private one swallow the cancellation.
      sync(mama, [
        rec(
          swim(
            without: {
              DateTime(2050, 3, 16),
              DateTime(2050, 3, 23),
              DateTime(2050, 3, 30),
            },
          ),
        ),
        rec(event(id: 'p', start: at(15, day: 30), who: [papa.id]), {
          'visibleTo': [mama.id],
        }),
      ]);
      expect(told(papa, now: before), [
        'Abgesagt: Schwimmen | Mi, 30.03. 15:00 Uhr',
      ]);
    });

    test('a date moved and then deleted is cancelled with its old time', () {
      given(swim());
      sync(mama, [
        rec(swim(without: {DateTime(2050, 3, 16)})),
        rec(event(id: 'x', title: 'Schwimmen', start: at(17), who: [papa.id])),
      ]);
      sync(mama, [gone('x')]);
      expect(told(papa, now: before), [
        'Abgesagt: Schwimmen | Mi, 16.03. 15:00 Uhr',
      ]);
    });

    test('a date taken out is cancelled, one that is over is not', () {
      given(swim());
      sync(mama, [
        rec(swim(without: {DateTime(2050, 3, 2), DateTime(2050, 3, 16)})),
        // Something else, at another time.
        rec(event(id: 'x', title: 'Friseur', start: at(9), who: [papa.id])),
      ]);
      expect(told(papa, now: before), [
        'Neuer Termin: Friseur | Mi, 16.03. 09:00 Uhr',
        'Abgesagt: Schwimmen | Mi, 16.03. 15:00 Uhr',
      ]);
      expect(last(papa)['target'], 'day:@2050-03-16T00:00:00.000');
    });

    test('the whole series is one notice, with its next dates', () {
      given(swim());
      sync(mama, [rec(swim(hour: 14))]);
      expect(told(papa, now: before), [
        'Termin geändert: Schwimmen | 15:00 → 14:00 · alle Termine der Serie',
      ]);
      sync(mama, [rec(swim(hour: 14, day: 6))]);
      expect(told(papa, now: before), [
        'Termin geändert: Schwimmen | '
            'Mi, 16.03. 14:00 Uhr → Do, 10.03. 14:00 Uhr · '
            'alle Termine der Serie',
      ]);
      sync(mama, [
        rec(swim(hour: 14, day: 6), {
          'recurrence': const Recurrence(
            RecurrenceFrequency.weekly,
            interval: 2,
          ).toJson(),
        }),
      ]);
      expect(told(papa, now: before), [
        'Termin geändert: Schwimmen | '
            'Wiederholung geändert · alle Termine der Serie',
      ]);
      sync(mama, [gone('s1')]);
      expect(told(papa, now: before), [
        'Abgesagt: Schwimmen | alle Termine der Serie',
      ]);
    });

    test('its own weekday written out is no change', () {
      given(swim());
      sync(mama, [
        rec(swim(), {
          'recurrence': const Recurrence(
            RecurrenceFrequency.weekly,
            weekdays: [DateTime.wednesday],
          ).toJson(),
        }),
      ]);
      nobody();
    });

    test('one that has ended is over', () {
      given(swim());
      sync(mama, [
        rec(swim(hour: 14), {
          'recurrence': Recurrence(
            RecurrenceFrequency.weekly,
            until: DateTime(2050, 2, 1),
          ).toJson(),
        }),
      ]);
      // It ends now: that is news once.
      expect(told(papa, now: before), hasLength(1));
      sync(mama, [gone('s1')]);
      expect(told(papa, now: before), isEmpty);
    });
  });

  group('together', () {
    test('moved twice is one notice, moved back none', () {
      given(event(who: [papa.id]));
      for (final hour in [14, 12]) {
        sync(mama, [
          rec(event(start: at(hour), who: [papa.id])),
        ]);
      }
      expect(told(papa), ['Termin geändert: Zahnarzt | 15:00 → 12:00']);
      for (final hour in [9, 12]) {
        sync(mama, [
          rec(event(start: at(hour), who: [papa.id])),
        ]);
      }
      expect(told(papa), isEmpty);
    });

    test('deleted and brought back is no news, also from the bin', () {
      given(event(who: [papa.id]));
      sync(mama, [gone('e1')]);
      sync(mama, [
        rec(event(who: [papa.id])),
      ]);
      nobody();
      sync(mama, [gone('e1')]);
      app.records.restoreTrash(
        oma.id,
        app.records.trashFor(oma.id).$1.single.id,
      );
      nobody();
    });

    group('changed by two members (#676)', () {
      test('told once, as it is in the end', () {
        given(event(who: [papa.id, mama.id, oma.id]));
        List<SyncRecord> moved(int hour) => [
          rec(event(start: at(hour), who: [papa.id, mama.id, oma.id])),
        ];
        sync(mama, moved(14));
        sync(papa, moved(13));
        // Papa knows, he chose the time. Mama knows hers.
        expect(told(papa), isEmpty);
        expect(told(mama), ['Termin geändert: Zahnarzt | 14:00 → 13:00']);
        expect(told(oma), ['Termin geändert: Zahnarzt | 15:00 → 13:00']);
        // Back and forth.
        sync(mama, moved(12));
        sync(papa, moved(11));
        sync(mama, moved(10));
        expect(told(mama), isEmpty);
        expect(told(papa), ['Termin geändert: Zahnarzt | 11:00 → 10:00']);
        expect(told(oma), ['Termin geändert: Zahnarzt | 13:00 → 10:00']);
      });

      test('who only adds to it still hears that it moved', () {
        given(event(who: [papa.id, oma.id]));
        sync(mama, [
          rec(event(start: at(14), who: [papa.id, oma.id])),
        ]);
        sync(papa, [
          rec(event(start: at(14), who: [papa.id, oma.id], notes: 'Karte')),
        ]);
        expect(told(papa), ['Termin geändert: Zahnarzt | 15:00 → 14:00']);
        expect(told(oma), ['Termin geändert: Zahnarzt | 15:00 → 14:00']);
        sync(mama, [
          rec(event(start: at(13), who: [papa.id, oma.id])),
        ]);
        sync(papa, [
          rec(event(start: at(13), who: [papa.id, oma.id], place: 'Nord')),
        ]);
        expect(told(papa), ['Termin geändert: Zahnarzt | 14:00 → 13:00']);
        expect(told(oma), [
          'Termin geändert: Zahnarzt | 14:00 → 13:00 · Ort: Nord',
        ]);
        expect(told(mama), isEmpty);
      });

      test('moved, then cancelled by somebody else', () {
        given(event(who: [papa.id, mama.id, oma.id]));
        sync(mama, [
          rec(event(start: at(14), who: [papa.id, mama.id, oma.id])),
        ]);
        sync(papa, [gone('e1')]);
        expect(told(papa), isEmpty);
        expect(told(mama), ['Abgesagt: Zahnarzt | Mi, 16.03. 14:00 Uhr']);
        expect(told(oma), ['Abgesagt: Zahnarzt | Mi, 16.03. 15:00 Uhr']);
      });

      test('whose turn it is to rest does not matter', () async {
        app.push.eventSettle = const Duration(milliseconds: 400);
        given(event(who: [oma.id]));
        given(event(id: 'e2', who: [mama.id]));
        final from = app.notices.latest(oma.id);
        sync(mama, [
          rec(event(start: at(14), who: [oma.id])),
        ]);
        sync(papa, [
          rec(event(start: at(17), who: [oma.id])),
        ]);
        // Mama goes on with something else: hers rest longer than his.
        await Future<void>.delayed(const Duration(milliseconds: 150));
        sync(mama, [
          rec(event(id: 'e2', start: at(9), who: [mama.id])),
        ]);
        await Future<void>.delayed(const Duration(milliseconds: 1500));
        expect(app.notices.after(oma.id, from).map((n) => n['body']), [
          '15:00 → 17:00',
        ]);
      });
    });

    test('many at once stay within what one sync may tell (#475)', () {
      List<SyncRecord> all(int hour) => [
        for (var i = 0; i < 30; i++)
          rec(event(id: 'm$i', start: at(hour), who: [papa.id])),
      ];
      sync(mama, all(15));
      told(papa);
      sync(mama, all(14));
      final notices = told(papa);
      expect(notices, hasLength(11));
      expect(notices.last, 'Famio | 20 weitere Änderungen von Mama');
    });

    test('told by itself once it rests, and when the server stops', () async {
      app.push.eventSettle = const Duration(milliseconds: 50);
      given(event(who: [papa.id]));
      final from = app.notices.latest(papa.id);
      sync(mama, [
        rec(event(start: at(14), who: [papa.id])),
      ]);
      expect(app.notices.after(papa.id, from), isEmpty, reason: 'it rests');
      final told = await app.notices.wait(
        papa.id,
        from,
        timeout: const Duration(seconds: 20),
      );
      expect(told.single['body'], '15:00 → 14:00');

      app.push.eventSettle = const Duration(minutes: 2);
      sync(mama, [
        rec(event(start: at(13), who: [papa.id])),
      ]);
      app.push.stop();
      expect(app.notices.after(papa.id, from).last['body'], '14:00 → 13:00');
    });
  });

  test('who could not see the old version does not learn its time', () {
    final e = event(who: [papa.id], place: 'Praxis Nord');
    sync(mama, [
      rec(e, {
        'visibleTo': [mama.id],
      }),
    ]);
    expect(told(papa), isEmpty);
    sync(mama, [
      rec(event(who: [papa.id], place: 'Praxis Nord', start: at(14)), {
        'visibleTo': null,
      }),
    ]);
    // New to him, not "15:00 → 14:00".
    expect(told(papa), ['Neuer Termin: Zahnarzt | Mi, 16.03. 14:00 Uhr']);
    // From then on he knows it.
    sync(mama, [
      rec(event(who: [papa.id], place: 'Praxis Nord', start: at(13))),
    ]);
    expect(told(papa), ['Termin geändert: Zahnarzt | 14:00 → 13:00']);
  });

  group('who takes themselves out hears nothing (#694)', () {
    test('of an appointment, of a series', () {
      const weekly = Recurrence(RecurrenceFrequency.weekly);
      given(event(who: [papa.id, oma.id]));
      sync(papa, [
        rec(event(who: [oma.id])),
      ]);
      expect(told(papa, now: before), isEmpty);

      given(event(id: 'e2', who: [mama.id, papa.id], every: weekly));
      sync(mama, [
        rec(event(id: 'e2', who: [papa.id], every: weekly)),
      ]);
      expect(told(mama, now: before), isEmpty);
    });

    test('as the driver, also when handing the lift on', () {
      given(event(title: 'Schwimmen', who: [mia.id], bringer: papa.id));
      sync(papa, [
        rec(event(title: 'Schwimmen', who: [mia.id], bringer: oma.id)),
      ]);
      expect(told(oma, now: before), [
        'Du bringst: Schwimmen | Mi, 16.03. 15:00 Uhr',
      ]);
      expect(told(papa, now: before), isEmpty);
    });

    test('but put back by somebody else they do', () {
      given(event(who: [papa.id, oma.id]));
      sync(papa, [
        rec(event(who: [oma.id])),
      ]);
      sync(mama, [
        rec(event(who: [papa.id, oma.id])),
      ]);
      expect(told(papa, now: before), [
        'Neuer Termin: Zahnarzt | Mi, 16.03. 15:00 Uhr',
      ]);
    });
  });

  test('confidential and changed by two: the other one is named, not '
      'oneself (#694)', () {
    CalendarEvent e({String place = '', DateTime? start}) => event(
      who: [papa.id, mama.id],
      confidential: true,
      place: place,
      start: start,
    );
    given(e());
    sync(mama, [rec(e(place: 'Nord'))]);
    sync(papa, [rec(e(place: 'Nord', start: at(14)))]);
    expect(told(papa, now: before), ['Termin geändert | Mama']);
    expect(told(mama, now: before), ['Termin geändert | Papa']);
  });
}
