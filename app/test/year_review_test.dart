import 'package:clock/clock.dart';
import 'package:famio/src/app_state.dart';
import 'package:famio/src/data/family_data.dart';
import 'package:famio/src/data/year_review.dart';
import 'package:famio/src/design/theme.dart';
import 'package:famio/src/screens/year_review_screen.dart';
import 'package:famio_client/famio_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

const _members =
    '[{"id":"m1","username":"mama","displayName":"Mama"},'
    '{"id":"m2","username":"papa","displayName":"Papa"},'
    '{"id":"k1","username":"mia","displayName":"Mia","role":"child"}]';

SyncEngine _family() {
  final e = SyncEngine(
    store: LocalStore.open(':memory:')..setMeta('members', _members),
    api: FamioApiClient('localhost:1'),
    memberId: 'm1',
  );
  e
    ..saveEvent(
      CalendarEvent(
        id: 'urlaub',
        title: 'Ostsee',
        start: DateTime(2026, 7, 20),
        end: DateTime(2026, 7, 27),
        allDay: true,
      ),
    )
    ..saveEvent(
      CalendarEvent(
        id: 'arzt',
        title: 'Zahnarzt',
        start: DateTime(2026, 3, 3, 9),
        end: DateTime(2026, 3, 3, 10),
      ),
    )
    ..saveEvent(
      CalendarEvent(
        id: 'alt',
        title: 'Vorjahr',
        start: DateTime(2025, 5, 1),
        end: DateTime(2025, 5, 2),
        allDay: true,
      ),
    )
    ..saveEvent(
      CalendarEvent(
        id: 'kur',
        title: 'Reha-Klinik',
        start: DateTime(2026, 9, 1),
        end: DateTime(2026, 9, 15),
        allDay: true,
        confidential: true,
      ),
    )
    ..saveTask(
      Task(
        id: 't1',
        title: 'Steuer',
        done: true,
        completedAt: DateTime(2026, 5, 1),
      ),
    )
    ..saveTask(const Task(id: 't2', title: 'Offen'));
  for (final (id, member) in [('p1', 'k1'), ('p2', 'k1'), ('p3', 'm2')]) {
    e.put(
      Collections.pointEntries,
      id,
      PointEntry(
        id: id,
        memberId: member,
        points: 1,
        title: 'Tisch decken',
        kind: PointKind.chore,
        at: DateTime(2026, 4, 1),
      ).toData(),
    );
  }
  for (var i = 0; i < 30; i++) {
    e.put(
      Collections.chatMessages,
      'c$i',
      ChatMessage(
        id: 'c$i',
        chatId: 'family',
        authorId: 'm1',
        sentAt: DateTime(2026, 1 + i % 12, 1 + i),
        attachment: FileRef(
          id: 'f$i',
          name: 'foto$i.jpg',
          mime: 'image/jpeg',
          size: 1,
        ),
      ).toData(),
    );
  }
  e.saveChild(Child(id: 'k', name: 'Mia', birthDate: DateTime(2024, 3, 1)));
  for (final entry in [
    ChildEntry(
      id: 'e1',
      childId: 'k',
      kind: ChildEntryKind.milestone,
      date: DateTime(2026, 2, 10),
      title: 'Erste Schritte',
    ),
    ChildEntry(
      id: 'e2',
      childId: 'k',
      kind: ChildEntryKind.measurement,
      date: DateTime(2026, 1, 10),
      heightCm: 80,
    ),
    ChildEntry(
      id: 'e3',
      childId: 'k',
      kind: ChildEntryKind.measurement,
      date: DateTime(2026, 6, 10),
      heightCm: 84,
    ),
    // The last height of the year was taken at the U-examination.
    ChildEntry(
      id: 'e4',
      childId: 'k',
      kind: ChildEntryKind.checkup,
      refId: 'U7a',
      date: DateTime(2026, 11, 10),
      heightCm: 87.5,
    ),
  ]) {
    e.saveChildEntry(entry);
  }
  return e;
}

void main() {
  setUpAll(() => initializeDateFormatting('de'));

  test('the year: numbers, trips, children, photos, chores', () {
    final r = yearReview(_family(), 2026);
    expect(r.events, 3);
    expect(r.tasksDone, 1);
    expect(r.choresDone, 3);
    expect(r.messages, 30);
    expect(r.trips.map((t) => t.title), ['Ostsee']);
    expect(r.kids.single.milestones, ['Erste Schritte']);
    expect(r.kids.single.grownCm, closeTo(7.5, 0.001));
    expect((r.photoCount, r.photos.length), (30, 12));
    expect(
      [for (final c in r.chores) (c.member.displayName, c.count)],
      [('Mia', 2), ('Papa', 1)],
    );
    expect(yearReview(_family(), 2024).isEmpty, isTrue);
  });

  group('repeating tasks (#735)', () {
    final series = Task(
      id: 's',
      title: 'Müll',
      due: DateTime(2027, 1, 4),
      repeat: TaskRepeat.weekly,
      createdAt: DateTime(2026, 10, 1),
    );

    YearReview on(DateTime day, SyncEngine engine, int year) =>
        withClock(Clock.fixed(day), () => yearReview(engine, year));

    test('each tick counts, and taken back it does not', () {
      final e = _family()..saveTask(series);
      for (var i = 0; i < 52; i++) {
        e.saveTask(
          e.tasks
              .firstWhere((t) => t.id == 's')
              .completed(today: DateTime(2027, 1, 4 + 7 * i)),
        );
      }
      e.saveTask(
        Task(
          id: 't3',
          title: 'Reifen',
          done: true,
          completedAt: DateTime(2027, 4, 1),
        ),
      );
      final january = DateTime(2028, 1, 10);
      expect(on(january, e, 2027).tasksDone, 53);
      expect(on(january, e, 2027).seriesGap, isNull);
      final last = e.tasks.firstWhere((t) => t.id == 's');
      e.saveTask(last.completed(today: DateTime(2027, 12, 31)));
      expect(on(january, e, 2027).tasksDone, 54);
      e.saveTask(last);
      expect(on(january, e, 2027).tasksDone, 53);
    });

    test('says where they are missing', () {
      final now = DateTime(2027, 1, 10);
      // No series at all: nothing to say.
      expect(on(now, _family(), 2026).seriesGap, isNull);
      final e = _family()..saveTask(series);
      final r = on(now, e, 2026);
      expect((r.tasksDone, r.seriesGap), (1, SeriesGap.notYet));
      // None there yet in that year.
      expect(on(now, e, 2025).seriesGap, isNull);
      expect(on(DateTime(2028, 12, 31), e, 2027).seriesGap, isNull);
      expect(on(DateTime(2029), e, 2027).seriesGap, SeriesGap.noLonger);
    });

    testWidgets('on the page and in the PDF, also with large text', (
      tester,
    ) async {
      final engine = _family()..saveTask(series);
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      await tester.pumpWidget(
        AppScope(
          state: AppState()..engine = engine,
          child: MaterialApp(
            theme: famioTheme(Brightness.light),
            home: const YearReviewScreen(year: 2026),
          ),
        ),
      );
      await tester.pump();
      await tester.scrollUntilVisible(
        find.textContaining('zählt sie erst ab 2027'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(tester.takeException(), isNull);
      final bytes = await tester.runAsync(
        () => yearReviewPdf(yearReview(engine, 2026)),
      );
      expect(String.fromCharCodes(bytes!.take(5)), '%PDF-');
      await tester.pump(const Duration(seconds: 1));
    });
  });

  test('looks back on the past year until December', () {
    expect(reviewYear(DateTime(2026, 11, 30)), 2025);
    expect(reviewYear(DateTime(2026, 12, 1)), 2026);
    expect(reviewYear(DateTime(2027, 1, 15)), 2026);
  });

  testWidgets('the page and the PDF', (tester) async {
    final engine = _family();
    final state = AppState()..engine = engine;
    tester.view.physicalSize = const Size(1000, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      AppScope(
        state: state,
        child: MaterialApp(
          theme: famioTheme(Brightness.light),
          home: const YearReviewScreen(year: 2026),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Unser Jahr 2026'), findsOneWidget);
    expect(find.text('Mia · 7,5 cm gewachsen'), findsOneWidget);
    expect(find.text('Ostsee'), findsOneWidget);
    expect(find.text('20. Juli – 26. Juli'), findsOneWidget);

    final bytes = await tester.runAsync(
      () => yearReviewPdf(yearReview(engine, 2026)),
    );
    expect(String.fromCharCodes(bytes!.take(5)), '%PDF-');
    expect(bytes.length, greaterThan(1000));
    // Lets the sync debounce run out.
    await tester.pump(const Duration(seconds: 1));
  });
}
