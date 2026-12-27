// The timetable as an area of its own (#669): only for families with a child
// of school age, all children in one place, changes for single days.
import 'package:clock/clock.dart';
import 'package:famio/src/app.dart';
import 'package:famio/src/app_state.dart';
import 'package:famio/src/data/family_data.dart';
import 'package:famio/src/data/holidays.dart';
import 'package:famio/src/data/school_bag.dart';
import 'package:famio/src/design/palette.dart';
import 'package:famio/src/l10n.dart';
import 'package:famio/src/screens/home_shell.dart';
import 'package:famio/src/screens/timetable_screen.dart';
import 'package:famio/src/screens/timetable_view.dart';
import 'package:famio_client/famio_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _members =
    '[{"id":"m1","username":"mama","displayName":"Mama","isAdmin":true}]';

void main() {
  setUpAll(() => initializeDateFormatting('de'));
  setUp(() => familyHolidayRegion = null);
  tearDownAll(() => familyHolidayRegion = null);

  // Monday, 11 January 2027, 7 o'clock.
  final monday = DateTime(2027, 1, 11, 7);
  final mia = Child(id: 'c1', name: 'Mia', birthDate: DateTime(2018, 5, 4));
  final tom = Child(id: 'c2', name: 'Tom', birthDate: DateTime(2016, 5, 4));
  final baby = Child(id: 'c3', name: 'Ida', birthDate: DateTime(2024, 5, 4));
  final table = Timetable(childId: 'c1')
      .withLesson(1, 0, 'Mathe', '204')
      .withLesson(1, 1, 'Sport')
      .withLesson(2, 0, 'Deutsch')
      .withBring('Sport', 'Sportzeug');

  SyncEngine newEngine() => SyncEngine(
    store: LocalStore.open(':memory:')..setMeta('members', _members),
    api: FamioApiClient('localhost:1'),
    memberId: 'm1',
  );

  late SyncEngine engine;
  late AppState state;

  /// The app at [now] in a wide window, in the timetable area if it is there.
  Future<void> run(
    WidgetTester tester,
    void Function(SyncEngine engine) seed,
    Future<void> Function() body, {
    DateTime? now,
    Size size = const Size(1400, 1800),
  }) => withClock(Clock.fixed(now ?? monday), () async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({
      'tips.off': true,
      'tour.seen': true,
    });
    FlutterSecureStorage.setMockInitialValues({});
    engine = newEngine();
    seed(engine);
    state = AppState();
    await state.init();
    state
      ..me = const FamilyMember(
        id: 'm1',
        username: 'mama',
        displayName: 'Mama',
        isAdmin: true,
      )
      ..engine = engine;
    await tester.pumpWidget(FamioApp(state: state));
    await tester.pumpAndSettle();
    await body();
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });

  // The rail comes before the page with the same title.
  Finder rail() => find.text('Stundenplan').first;
  Finder grid(String text) =>
      find.descendant(of: find.byType(Table), matching: find.text(text));
  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  group('who gets the area', () {
    test('from six on, or with a timetable', () {
      withClock(Clock.fixed(monday), () {
        final e = newEngine()..saveChild(baby);
        expect(e.timetableChildren, isEmpty);
        // Five and a half: school starts in summer.
        final leo = Child(
          id: 'c4',
          name: 'Leo',
          birthDate: DateTime(2021, 7, 1),
        );
        e.saveChild(leo);
        expect(e.timetableChildren, isEmpty);
        e.saveTimetable(Timetable(childId: 'c4').withLesson(1, 0, 'Mathe'));
        expect(e.timetableChildren.map((c) => c.id), ['c4']);
        e.saveChild(mia);
        expect(e.timetableChildren.map((c) => c.id), {'c1', 'c4'});
      });
    });

    testWidgets('it comes with the first school child and can be switched '
        'off', (tester) async {
      await run(tester, (e) => e.saveChild(baby), () async {
        expect(find.text('Stundenplan'), findsNothing);
        engine.saveChild(mia);
        await tester.pump(const Duration(seconds: 1));
        await tester.pumpAndSettle();
        expect(rail(), findsOneWidget);
        await tap(tester, rail());
        expect(find.byType(TimetableScreen), findsOneWidget);
        // As the app does once the server settings arrived.
        state
          ..hiddenModules = {'timetable'}
          // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
          ..notifyListeners();
        await tester.pumpAndSettle();
        expect(find.text('Stundenplan'), findsNothing);
        expect(find.byType(TimetableScreen), findsNothing);
      });
    });

    test('a guest has none', () {
      expect(
        sectionsFor(MemberRole.guest, school: true),
        isNot(contains(FamioSection.timetable)),
      );
    });
  });

  testWidgets('several children: the next school day of each, then a tab', (
    tester,
  ) async {
    await run(
      tester,
      (e) => e
        ..saveChild(mia)
        ..saveChild(tom)
        ..saveChild(baby)
        ..saveTimetable(table.copyWith(school: 'Grundschule, 2b')),
      () async {
        await tap(tester, rail());
        expect(find.text('Heute · 08:00–09:35'), findsOneWidget);
        expect(
          find.text('Mathe, Sport · Mitnehmen: Sportzeug'),
          findsOneWidget,
        );
        expect(find.text('Grundschule, 2b'), findsOneWidget);
        expect(find.text('Noch kein Stundenplan'), findsOneWidget);
        expect(find.text('Ida'), findsNothing);
        await tap(tester, find.text('Heute · 08:00–09:35'));
        expect(
          tester.widget<TimetableView>(find.byType(TimetableView)).child.id,
          'c1',
        );
        expect(grid('Mathe'), findsOneWidget);
      },
    );
  });

  testWidgets('after school the next day counts', (tester) async {
    await run(
      tester,
      (e) => e
        ..saveChild(mia)
        ..saveChild(tom)
        ..saveTimetable(table),
      () async {
        await tap(tester, rail());
        expect(find.text('Morgen · 08:00–08:45'), findsOneWidget);
      },
      now: DateTime(2027, 1, 11, 12),
    );
  });

  testWidgets('a lesson is cancelled on one day only, and back again', (
    tester,
  ) async {
    await run(
      tester,
      (e) => e
        ..saveChild(mia)
        ..saveTimetable(table),
      () async {
        await tap(tester, rail());
        await tap(tester, grid('Sport'));
        await tap(tester, find.text('Nur am 11.1.'));
        await tap(tester, find.text('Fällt aus'));
        await tap(tester, find.text('Speichern'));
        final t = engine.timetable('c1')!;
        expect(t.lesson(1, 1)!.subject, 'Sport');
        expect(t.changeOn(monday, 1)!.cancelled, isTrue);
        expect(grid('Fällt aus'), findsOneWidget);
        expect(
          schoolBag(engine, mia, DateTime(2027, 1, 11))!.summary,
          'Mathe · Fällt aus: Sport',
        );
        // Next week as usual.
        await tap(tester, find.byTooltip('Nächste Woche'));
        expect(grid('18.1.'), findsOneWidget);
        expect(grid('Fällt aus'), findsNothing);
        await tap(tester, find.text('Diese Woche'));
        await tap(tester, grid('Sport'));
        await tap(tester, find.text('Änderung zurücknehmen'));
        expect(engine.timetable('c1')!.changes, isEmpty);
        expect(grid('Fällt aus'), findsNothing);
      },
    );
  });

  testWidgets('somebody stands in: another subject that day', (tester) async {
    await run(
      tester,
      (e) => e
        ..saveChild(mia)
        ..saveTimetable(table),
      () async {
        await tap(tester, rail());
        await tap(tester, grid('Mathe'));
        await tap(tester, find.text('Nur am 11.1.'));
        await tester.enterText(find.widgetWithText(TextField, 'Fach'), 'Musik');
        await tester.enterText(
          find.widgetWithText(TextField, 'Raum (optional)'),
          'Aula',
        );
        await tap(tester, find.text('Speichern'));
        expect(grid('Musik'), findsOneWidget);
        expect(grid('Aula'), findsOneWidget);
        expect(engine.timetable('c1')!.lesson(1, 0)!.subject, 'Mathe');
        // Saved as it always is: nothing special any more.
        await tap(tester, grid('Musik'));
        await tester.enterText(find.widgetWithText(TextField, 'Fach'), 'Mathe');
        await tester.enterText(
          find.widgetWithText(TextField, 'Raum (optional)'),
          '204',
        );
        await tap(tester, find.text('Speichern'));
        expect(engine.timetable('c1')!.changes, isEmpty);
      },
    );
  });

  testWidgets('a day off', (tester) async {
    await run(
      tester,
      (e) => e
        ..saveChild(mia)
        ..saveTimetable(table),
      () async {
        await tap(tester, rail());
        await tap(tester, grid('11.1.'));
        await tap(tester, find.widgetWithText(FilledButton, 'Kein Unterricht'));
        expect(engine.timetable('c1')!.isOff(monday), isTrue);
        expect(grid('frei'), findsOneWidget);
        expect(schoolBag(engine, mia, DateTime(2027, 1, 11)), isNull);
        await tap(tester, grid('frei'));
        await tap(tester, find.text('Doch Unterricht'));
        expect(engine.timetable('c1')!.isOff(monday), isFalse);
      },
    );
  });

  testWidgets('teacher, school, a sibling\'s timetable and a new year', (
    tester,
  ) async {
    await run(
      tester,
      (e) => e
        ..saveChild(mia)
        ..saveChild(tom)
        ..saveTimetable(table),
      () async {
        await tap(tester, rail());
        await tap(tester, find.text('Mia').first);
        await tap(tester, grid('Mathe'));
        await tester.enterText(
          find.widgetWithText(TextField, 'Lehrkraft (optional)'),
          'Frau A',
        );
        await tap(tester, find.text('Speichern'));
        expect(engine.timetable('c1')!.teachers, {'Mathe': 'Frau A'});
        // Wide enough for both.
        expect(grid('204 · Frau A'), findsOneWidget);
        await tap(tester, find.text('Schule und Klasse'));
        await tester.enterText(find.byType(TextField), 'Grundschule, 2b');
        await tap(tester, find.text('Speichern'));
        expect(engine.timetable('c1')!.school, 'Grundschule, 2b');

        // Tom has none yet: taken over at once.
        await tap(tester, find.text('Tom').first);
        await tap(tester, find.text('Von Mia übernehmen'));
        final his = engine.timetable('c2')!;
        expect(his.lesson(1, 0)!.subject, 'Mathe');
        expect(his.teachers, {'Mathe': 'Frau A'});
        expect(his.school, isEmpty);

        await tap(tester, find.text('Neues Schuljahr beginnen'));
        await tap(tester, find.text('Leeren'));
        expect(engine.timetable('c2')!.lessons, isEmpty);
        expect(engine.timetable('c1')!.lessons, isNotEmpty);
        await tap(tester, find.text('Rückgängig'));
        expect(engine.timetable('c2')!.lessons, hasLength(3));
      },
    );
  });

  test('the timetable is visible like the child and goes with it (#671)', () {
    withClock(Clock.fixed(monday), () {
      Child of(List<String> guardians) => Child(
        id: 'c1',
        name: 'Mia',
        birthDate: DateTime(2018, 5, 4),
        guardianIds: guardians,
      );
      final e = newEngine()
        ..saveChild(of(['m1']))
        ..saveTimetable(table);
      // Fields of a newer app stay.
      e.put(Collections.timetables, 'c1', {
        ...e.record(Collections.timetables, 'c1')!.data,
        'later': 1,
      });
      SyncRecord plan() => e.record(Collections.timetables, 'c1')!;
      expect(plan().visibleTo, ['m1']);
      e.saveChild(of(['m1', 'm2']));
      expect(plan().visibleTo, ['m1', 'm2']);
      expect(plan().data['later'], 1);
      expect(e.timetable('c1')!.bring, {'Sport': 'Sportzeug'});
      e.saveChild(of(['m1']));
      expect(plan().visibleTo, ['m1']);

      // Families from before: put right when the app starts.
      e.put(Collections.timetables, 'c1', {
        ...plan().data,
        SyncRecord.visibilityKey: ['m1', 'm9'],
      });
      e.applyChildVisibility();
      expect(plan().visibleTo, ['m1']);

      e.deleteChild('c1');
      expect(e.timetable('c1'), isNull);
    });
  });

  group('a lesson dialog', () {
    testWidgets('a known subject typed in keeps teacher and what to bring '
        '(#672)', (tester) async {
      await run(
        tester,
        (e) => e
          ..saveChild(mia)
          ..saveTimetable(table.withTeacher('Sport', 'Herr B')),
        () async {
          await tap(tester, rail());
          await tap(tester, grid('Deutsch'));
          await tester.enterText(
            find.widgetWithText(TextField, 'Fach'),
            'Sport',
          );
          await tester.pump();
          // Shown as well, not only kept.
          expect(
            find.descendant(
              of: find.byType(AlertDialog),
              matching: find.text('Herr B'),
            ),
            findsOneWidget,
          );
          await tap(tester, find.text('Speichern'));
          final t = engine.timetable('c1')!;
          expect(t.lesson(2, 0)!.subject, 'Sport');
          expect(t.bring, {'Sport': 'Sportzeug'});
          expect(t.teachers, {'Sport': 'Herr B'});

          // Emptied on purpose: gone. What was typed first stays.
          await tap(tester, grid('Mathe'));
          await tester.enterText(
            find.widgetWithText(TextField, 'Lehrkraft (optional)'),
            'Frau C',
          );
          await tester.enterText(
            find.widgetWithText(TextField, 'Fach'),
            'Sport',
          );
          await tester.enterText(
            find.widgetWithText(
              TextField,
              'Mitbringen (zu jeder Stunde des Fachs)',
            ),
            '',
          );
          await tap(tester, find.text('Speichern'));
          expect(engine.timetable('c1')!.bring, isEmpty);
          expect(engine.timetable('c1')!.teachers, {'Sport': 'Frau C'});
        },
      );
    });

    testWidgets('another subject does not inherit, a slip put right does '
        '(#704)', (tester) async {
      Finder field(String label) => find.widgetWithText(TextField, label);
      // Letter by letter, as on a keyboard.
      Future<void> type(String text) async {
        for (var i = 1; i <= text.length; i++) {
          await tester.enterText(field('Fach'), text.substring(0, i));
          await tester.pump();
        }
      }

      await run(
        tester,
        (e) => e
          ..saveChild(mia)
          ..saveTimetable(
            table
                .withTeacher('Sport', 'Herr B')
                .withLesson(3, 0, 'Franzsösisch')
                .withTeacher('Franzsösisch', 'Frau D'),
          ),
        () async {
          Timetable now() => engine.timetable('c1')!;
          const sports = {'Sport': 'Sportzeug'};
          await tap(tester, rail());
          // By way of "Sport".
          await tap(tester, grid('Deutsch'));
          await type('Sportabzeichen');
          await tap(tester, find.text('Speichern'));
          expect(now().lesson(2, 0)!.subject, 'Sportabzeichen');
          expect(now().bring, sports);
          expect(now().teachers.containsKey('Sportabzeichen'), isFalse);

          // In the place of "Sport".
          await tap(tester, grid('Sport'));
          await type('Kunst');
          await tap(tester, find.text('Speichern'));
          expect(now().lesson(1, 1)!.subject, 'Kunst');
          expect(now().bring, sports);
          expect(now().teachers.containsKey('Kunst'), isFalse);

          // A slip of the pen put right keeps the teacher.
          await tap(tester, grid('Franzsösisch'));
          await type('Französisch');
          await tap(tester, find.text('Speichern'));
          expect(now().teachers['Französisch'], 'Frau D');

          // Not a second "mathe" beside "Mathe".
          await tap(tester, grid('Kunst'));
          await type('mathe');
          await tap(tester, find.text('Speichern'));
          expect(now().lesson(1, 1)!.subject, 'Mathe');
        },
      );
    });

    testWidgets('what another device changed meanwhile stays (#672)', (
      tester,
    ) async {
      await run(
        tester,
        (e) => e
          ..saveChild(mia)
          ..saveTimetable(table),
        () async {
          await tap(tester, rail());
          await tap(tester, grid('Sport'));
          engine.saveTimetable(
            engine
                .timetable('c1')!
                .withLesson(3, 0, 'Kunst')
                .withBring('Sport', 'Hallenschuhe'),
          );
          await tester.pump(const Duration(seconds: 1));
          await tester.enterText(
            find.widgetWithText(TextField, 'Raum (optional)'),
            'Halle',
          );
          await tap(tester, find.text('Speichern'));
          final t = engine.timetable('c1')!;
          expect(t.lesson(1, 1)!.room, 'Halle');
          expect(t.lesson(3, 0)!.subject, 'Kunst');
          expect(t.bring, {'Sport': 'Hallenschuhe'});
        },
      );
    });

    testWidgets('a notice about a sibling meanwhile: saved for the right '
        'child (#673)', (tester) async {
      await run(
        tester,
        (e) => e
          ..saveChild(mia)
          ..saveChild(tom)
          ..saveTimetable(table),
        () async {
          await tap(tester, rail());
          await tap(tester, find.text('Mia').first);
          await tap(tester, grid('Mathe'));
          await tester.enterText(
            find.widgetWithText(TextField, 'Fach'),
            'Kunst',
          );
          state.openRequest.value = const NoticeTarget.timetable('c2');
          await tester.pumpAndSettle();
          await tap(tester, find.text('Speichern'));
          expect(engine.timetable('c1')!.lesson(1, 0)!.subject, 'Kunst');
          expect(engine.timetable('c2'), isNull);
        },
      );
    });
  });

  testWidgets('older weeks are shown as far as changes are kept (#672)', (
    tester,
  ) async {
    await run(
      tester,
      (e) => e
        ..saveChild(mia)
        ..saveTimetable(table),
      () async {
        await tap(tester, rail());
        await tap(tester, find.byTooltip('Vorherige Woche'));
        await tap(tester, find.byTooltip('Vorherige Woche'));
        expect(find.byTooltip('Vorherige Woche'), findsNothing);
        // The very first day shown.
        await tap(tester, grid('28.12.'));
        await tap(tester, find.widgetWithText(FilledButton, 'Kein Unterricht'));
        expect(engine.timetable('c1')!.isOff(DateTime(2026, 12, 28)), isTrue);
      },
      now: DateTime(2027, 1, 15, 7),
    );
  });

  group('school holidays (#421)', () {
    late SyncEngine e;
    setUp(
      () => e = newEngine()
        ..saveChild(mia)
        ..saveTimetable(table),
    );
    final inHolidays = DateTime(2027, 1, 4);

    test('the state\'s own dates keep the school bag quiet', () {
      expect(schoolBag(e, mia, inHolidays), isNotNull);
      familyHolidayRegion = GermanState.nw;
      expect(schoolBag(e, mia, inHolidays), isNull);
      expect(schoolFree(e, inHolidays), tr.timetableHolidays);
      // The first Monday with school after Christmas.
      expect(
        nextSchoolDay(e, mia, DateTime(2026, 12, 26))!.$1,
        DateTime(2027, 1, 11),
      );
    });

    test('and so does a subscribed calendar, but no other one', () {
      CalendarSubscription feed(String id, String url) =>
          CalendarSubscription(id: id, name: id, url: url);
      void event(String id, String source) => e.store.put(
        SyncRecord(
          collection: Collections.externalEvents,
          id: id,
          data: CalendarEvent(
            id: id,
            title: 'Frei',
            start: DateTime.utc(2027, 1, 11),
            end: DateTime.utc(2027, 1, 13),
            allDay: true,
            sourceId: source,
          ).toData(),
          updatedAt: 1,
        ),
        dirty: false,
      );
      e.saveCalendarSubscription(feed('other', 'https://example.org/a.ics'));
      event('x1', 'other');
      expect(schoolBag(e, mia, DateTime(2027, 1, 11)), isNotNull);
      e.saveCalendarSubscription(
        feed('school', GermanState.by.schoolHolidaysUrl),
      );
      event('x2', 'school');
      expect(schoolBag(e, mia, DateTime(2027, 1, 11)), isNull);
      expect(schoolBag(e, mia, DateTime(2027, 1, 12)), isNull);
      expect(schoolBag(e, mia, DateTime(2027, 1, 18)), isNotNull);
    });
  });
}
