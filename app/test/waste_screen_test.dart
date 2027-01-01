import 'package:clock/clock.dart';
import 'package:famio/src/app.dart';
import 'package:famio/src/app_state.dart';
import 'package:famio/src/data/family_data.dart';
import 'package:famio/src/data/waste.dart';
import 'package:famio/src/l10n.dart';
import 'package:famio/src/reminders/reminder_service.dart';
import 'package:famio/src/screens/waste_screen.dart';
import 'package:famio_client/famio_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _members =
    '[{"id":"m1","username":"mama","displayName":"Mama"},'
    '{"id":"m2","username":"papa","displayName":"Papa"},'
    '{"id":"k1","username":"mia","displayName":"Mia","role":"child"}]';

SyncEngine _engine(String memberId) => SyncEngine(
  store: LocalStore.open(':memory:')..setMeta('members', _members),
  api: FamioApiClient('localhost:1'),
  memberId: memberId,
);

CalendarEvent _bin(String id, String title, DateTime day) => CalendarEvent(
  id: id,
  title: title,
  start: day,
  end: DateTime(day.year, day.month, day.day + 1),
  allDay: true,
);

void main() {
  setUpAll(() => initializeDateFormatting('de'));

  group('the chosen calendar is gone (#655)', () {
    final day = DateTime(2027, 1, 12);
    int pickups(SyncEngine e) =>
        e.wastePickups(day, DateTime(2027, 1, 13)).length;
    SyncEngine withCalendar() => _engine('m1')
      ..saveCalendarSubscription(
        const CalendarSubscription(
          id: 'abo',
          name: 'Abfall 2026',
          url: 'https://example.org/abfall.ics',
        ),
      )
      ..saveWasteSettings(
        const WasteSettings(sourceId: 'abo', memberIds: ['m2'], remindHour: 19),
      )
      ..saveEvent(_bin('a', 'Restmüll', day));

    test('deleting it goes back to finding pickups by title', () {
      final e = withCalendar();
      expect(pickups(e), 0, reason: 'only the chosen calendar counts');
      e.deleteCalendarSubscription('abo');
      expect(e.wasteSettings.sourceId, isNull);
      expect(e.wasteSettings.memberIds, ['m2']);
      expect(e.wasteSettings.remindHour, 19);
      expect(e.wasteCalendarGone, isFalse, reason: 'nothing left to say');
      expect(pickups(e), 1);
    });

    test('deleted by an older app: found by title, and said', () {
      final e = withCalendar()
        ..delete(Collections.calendarSubscriptions, 'abo');
      expect(e.wasteCalendarGone, isTrue);
      expect(pickups(e), 1);
    });

    testWidgets('the page says so until another is chosen', (tester) async {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      final e = withCalendar()
        ..delete(Collections.calendarSubscriptions, 'abo');
      final state = AppState();
      await state.init();
      state
        ..me = const FamilyMember(
          id: 'm1',
          username: 'mama',
          displayName: 'Mama',
        )
        ..engine = e;
      await tester.pumpWidget(FamioApp(state: state));
      Navigator.of(
        tester.element(find.byType(Scaffold).first),
      ).push(MaterialPageRoute<void>(builder: (_) => const WasteScreen()));
      await tester.pumpAndSettle();
      expect(find.text(tr.wasteCalendarGone), findsOneWidget);
      // It may only be hidden from her: anything else she changes keeps the
      // family's choice (#674).
      await tester.tap(find.widgetWithText(FilterChip, 'Mama'));
      await tester.pumpAndSettle();
      expect(e.wasteSourceId, 'abo');
      expect(e.wasteSettings.memberIds, ['m1', 'm2']);
      expect(find.text(tr.wasteCalendarGone), findsOneWidget);
      // Chosen on purpose, it is gone for good.
      await tester.tap(find.text(tr.wasteDetectAutomatically));
      await tester.pumpAndSettle();
      expect(e.wasteSourceId, isNull);
      expect(find.text(tr.wasteCalendarGone), findsNothing);
      await tester.pump(const Duration(seconds: 5));
    });
  });

  group('the calendar ends with the year (#728)', () {
    /// A calendar with a pickup every two weeks up to [until]; nothing has
    /// arrived yet without [read].
    SyncEngine feed(
      DateTime until, {
      bool read = true,
      String? error,
      String memberId = 'm1',
    }) {
      final e = _engine(memberId)
        ..saveCalendarSubscription(
          const CalendarSubscription(
            id: 'abo',
            name: 'Abfall 2026',
            url: 'https://example.org/abfall-2026.ics',
          ),
        )
        ..saveWasteSettings(
          const WasteSettings(sourceId: 'abo', memberIds: ['m1']),
        );
      for (
        var d = DateTime(2026, 11, 4);
        !d.isAfter(until);
        d = DateTime(d.year, d.month, d.day + 14)
      ) {
        e.put(Collections.externalEvents, 'x${d.month}-${d.day}', {
          ..._bin('x', 'Tour 3', d).toData(),
          'sourceId': 'abo',
        });
      }
      if (read) {
        e.put(
          Collections.calendarSyncStatus,
          'abo',
          SubscriptionStatus(
            id: 'abo',
            lastSync: DateTime(2026, 12, 1),
            error: error,
          ).toData(),
        );
      }
      return e;
    }

    final yearEnd = DateTime(2026, 12, 31);
    WasteCalendarDue? due(SyncEngine e, DateTime now) =>
        withClock(Clock.fixed(now), () => e.wasteCalendarDue(now));

    test('said from 10 December on, and once it is over', () {
      final e = feed(yearEnd);
      expect(due(e, DateTime(2026, 12, 9, 20)), isNull);
      for (final now in [DateTime(2026, 12, 10, 8), DateTime(2026, 12, 29)]) {
        final d = due(e, now)!;
        expect((d.over, d.year), (false, 2027));
        expect(
          d.text,
          'Der Abfallkalender endet am 30. Dezember. Füge den Kalender für '
          '2027 hinzu, sobald eure Gemeinde ihn herausgibt.',
        );
      }
      for (final now in [DateTime(2026, 12, 31, 8), DateTime(2027, 1, 1, 8)]) {
        final d = due(e, now)!;
        expect((d.over, d.year), (true, 2027));
      }
      // Until it has something to say again: another calendar.
      e
        ..saveCalendarSubscription(
          const CalendarSubscription(
            id: 'neu',
            name: 'Abfall 2027',
            url: 'https://example.org/abfall-2027.ics',
          ),
        )
        ..saveWasteSettings(const WasteSettings(sourceId: 'neu'));
      expect(due(e, DateTime(2027, 1, 1, 8)), isNull);
    });

    test('a calendar that goes on, one not read yet, or none', () {
      final now = DateTime(2026, 12, 29, 12);
      expect(due(feed(DateTime(2027, 2, 15)), now), isNull);
      // Its first import, or this device's first sync, may be running.
      expect(due(feed(yearEnd, read: false), now), isNull);
      expect(due(feed(DateTime(2026), read: false), now), isNull);
      // Never read: the calendar page says what is wrong.
      expect(due(feed(DateTime(2026), error: 'HTTP 404'), now), isNull);
      // Read, and empty.
      expect(due(feed(DateTime(2026)), now)!.over, isTrue);
      final titles = _engine('m1')..saveWasteSettings(const WasteSettings());
      expect(due(titles, now), isNull);
    });

    test('a bin somebody entered counts after its last day', () {
      final e = feed(yearEnd)
        ..saveEvent(_bin('a', 'Restmüll', DateTime(2027, 1, 7)))
        ..saveEvent(_bin('b', 'Gelber Sack', DateTime(2026, 12, 28)));
      List<DateTime> at(DateTime now) => withClock(
        Clock.fixed(now),
        () => [
          for (final r in familyReminders(
            e,
            from: now,
            to: now.add(const Duration(days: 14)),
          ))
            if (r.key.startsWith('waste:')) r.at,
        ],
      );
      // Still in the old year: planned already.
      expect(at(DateTime(2026, 12, 26, 12)), [
        DateTime(2026, 12, 29, 18),
        DateTime(2027, 1, 6, 18),
      ]);
      expect(at(DateTime(2027, 1, 1, 12)), [DateTime(2027, 1, 6, 18)]);
      // In November nothing is missing yet.
      withClock(
        Clock.fixed(DateTime(2026, 11, 20)),
        () => expect(
          e.wastePickups(DateTime(2027, 1, 1), DateTime(2027, 1, 12)),
          isEmpty,
        ),
      );
      // With a calendar that goes on, only that one counts.
      final on = feed(DateTime(2027, 2, 15))
        ..saveEvent(_bin('a', 'Restmüll', DateTime(2027, 1, 7)));
      withClock(
        Clock.fixed(DateTime(2026, 12, 29)),
        () => expect(
          on.wastePickups(DateTime(2027, 1, 1), DateTime(2027, 1, 12)),
          isEmpty,
        ),
      );
    });

    Future<AppState> run(
      WidgetTester tester,
      SyncEngine e,
      FamilyMember me,
      Future<void> Function() body, {
      Size size = const Size(1200, 3200),
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({'tour.offered': true});
      FlutterSecureStorage.setMockInitialValues({});
      final state = AppState();
      await state.init();
      state
        ..me = me
        ..engine = e;
      await withClock(Clock.fixed(DateTime(2027, 1, 1, 9)), () async {
        await tester.pumpWidget(FamioApp(state: state));
        await tester.pumpAndSettle();
        await body();
        await tester.pump(const Duration(seconds: 5));
        await tester.pumpWidget(const SizedBox());
      });
      return state;
    }

    const mama = FamilyMember(id: 'm1', username: 'mama', displayName: 'Mama');
    const mia = FamilyMember(
      id: 'k1',
      username: 'mia',
      displayName: 'Mia',
      role: MemberRole.child,
    );

    testWidgets('start page: with the way there, and put away', (tester) async {
      final state = await run(tester, feed(yearEnd), mama, () async {
        expect(find.text(tr.wasteCalendarOver), findsOneWidget);
        await tester.tap(find.text(tr.wasteCalendarAdd));
        await tester.pumpAndSettle();
        expect(find.byType(WasteScreen), findsOneWidget);
        expect(find.textContaining(tr.wasteCalendarMeanwhile), findsOneWidget);
        expect(find.text(tr.wasteSubscribe), findsOneWidget);
        Navigator.of(tester.element(find.byType(WasteScreen))).pop();
        await tester.pumpAndSettle();
        await tester.tap(find.text(tr.commonHide));
        await tester.pumpAndSettle();
        expect(find.text(tr.wasteCalendarOver), findsNothing);
        expect(find.text(tr.homeBins), findsNothing);
      });
      expect(state.wasteHintHidden, 'abo:2027');
    });

    test('put away for this calendar and this year', () {
      String key(DateTime until, DateTime now) => due(feed(until), now)!.key;
      // In December and after New Year it is the same hint, a year later
      // another one.
      expect(key(yearEnd, DateTime(2026, 12, 12)), 'abo:2027');
      expect(key(yearEnd, DateTime(2027, 1, 20)), 'abo:2027');
      expect(key(DateTime(2027, 12, 31), DateTime(2027, 12, 12)), 'abo:2028');
    });

    testWidgets('large text on a phone', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await run(
        tester,
        feed(yearEnd),
        mama,
        size: const Size(390, 844),
        () async {
          await tester.scrollUntilVisible(
            find.text(tr.wasteCalendarAdd),
            200,
            scrollable: find.byType(Scrollable).first,
          );
          expect(tester.takeException(), isNull);
          expect(
            tester
                .getSize(find.widgetWithText(TextButton, tr.commonHide))
                .height,
            greaterThanOrEqualTo(48),
          );
        },
      );
    });

    testWidgets('a child is not asked to', (tester) async {
      await run(tester, feed(yearEnd, memberId: 'k1'), mia, () async {
        expect(find.text(tr.wasteCalendarOver), findsNothing);
        Navigator.of(
          tester.element(find.byType(Scaffold).first),
        ).push(MaterialPageRoute<void>(builder: (_) => const WasteScreen()));
        await tester.pumpAndSettle();
        expect(find.textContaining(tr.wasteCalendarMeanwhile), findsNothing);
      });
    });
  });

  test('reminds whoever\'s turn it is, on the evening before', () {
    final now = DateTime(2026, 10, 8, 12);
    final mama = _engine('m1')
      ..saveEvent(_bin('a', 'Gelber Sack', DateTime(2026, 10, 13)))
      ..saveEvent(_bin('b', 'Restmüll', DateTime(2026, 10, 20)));
    List<DueReminder> bins(SyncEngine e) => [
      for (final r in familyReminders(
        e,
        from: now,
        to: now.add(const Duration(days: 14)),
      ))
        if (r.key.startsWith('waste:')) r,
    ];
    // Not set up yet: nobody is bothered.
    expect(bins(mama), isEmpty);
    mama.saveWasteSettings(
      const WasteSettings(memberIds: ['m1', 'm2'], rotate: true),
    );
    final papa = _engine('m2')
      ..saveEvent(_bin('a', 'Gelber Sack', DateTime(2026, 10, 13)))
      ..saveEvent(_bin('b', 'Restmüll', DateTime(2026, 10, 20)))
      ..saveWasteSettings(mama.wasteSettings);
    final mine = bins(mama);
    final his = bins(papa);
    // One each, as the weeks alternate.
    expect(mine, hasLength(1));
    expect(his, hasLength(1));
    expect(
      {mine.single.at, his.single.at},
      {DateTime(2026, 10, 12, 18), DateTime(2026, 10, 19, 18)},
    );
    expect(
      {mine.single.title, his.single.title},
      {'Morgen: 🟡 Gelbe Tonne', 'Morgen: ⚫ Restmüll'},
    );
    // The child is in charge of nothing.
    final mia = _engine('k1')
      ..saveEvent(_bin('a', 'Gelber Sack', DateTime(2026, 10, 13)))
      ..saveWasteSettings(mama.wasteSettings);
    expect(bins(mia), isEmpty);
  });

  test('paper every two weeks: the turn goes pickup by pickup', () {
    final mama = _engine('m1');
    for (var n = 0; n < 8; n++) {
      mama.saveEvent(_bin('p$n', 'Altpapier', DateTime(2026, 11, 24 + 14 * n)));
    }
    mama.saveWasteSettings(
      const WasteSettings(memberIds: ['m1', 'm2'], rotate: true),
    );
    final who = [
      for (final p in mama.wastePickups(
        DateTime(2026, 11, 23),
        DateTime(2027, 3, 15),
      ))
        mama.wasteResponsible(p).single.id,
    ];
    expect(who, hasLength(8));
    for (var i = 1; i < who.length; i++) {
      expect(who[i], isNot(who[i - 1]), reason: 'pickup $i');
    }
  });

  test('someone who left the family leaves no week without anyone', () {
    final mama =
        SyncEngine(
          store: LocalStore.open(':memory:')
            ..setMeta(
              'members',
              '[{"id":"m1","username":"mama","displayName":"Mama"},'
                  '{"id":"k1","username":"mia","displayName":"Mia",'
                  '"role":"child"}]',
            ),
          api: FamioApiClient('localhost:1'),
          memberId: 'm1',
        )..saveWasteSettings(
          const WasteSettings(memberIds: ['m1', 'm2'], rotate: true),
        );
    for (var w = 0; w < 4; w++) {
      final pickup = WastePickup(
        DateTime(2026, 11, 23 + 7 * w),
        const [WasteKind.paper],
        const ['Altpapier'],
      );
      expect(mama.wasteResponsible(pickup).map((m) => m.id), ['m1']);
      expect(mama.wasteIsMine(pickup), isTrue);
    }
  });

  testWidgets('start page tile and the settings', (tester) async {
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    const me = FamilyMember(id: 'm1', username: 'mama', displayName: 'Mama');
    final state = AppState();
    await state.init();
    final engine = _engine('m1');
    final tomorrow = DateUtils.addDaysToDate(
      DateUtils.dateOnly(DateTime.now()),
      1,
    );
    engine
      ..saveEvent(_bin('a', 'Altpapier', tomorrow))
      ..saveWasteSettings(const WasteSettings(memberIds: ['m1']));
    state
      ..me = me
      ..engine = engine;
    await tester.pumpWidget(FamioApp(state: state));
    await tester.pump();
    await tester.pump();
    expect(find.text('Tonnen'), findsOneWidget);
    expect(find.text('Morgen: 🔵 Papier'), findsOneWidget);
    expect(find.text('Du bist dran'), findsOneWidget);

    await tester.tap(find.text('Tonnen'));
    await tester.pumpAndSettle();
    expect(find.byType(WasteScreen), findsOneWidget);
    expect(find.text('Automatisch erkennen'), findsOneWidget);
    // Papa joins, then they take turns.
    await tester.tap(find.widgetWithText(FilterChip, 'Papa'));
    await tester.pumpAndSettle();
    expect(engine.wasteSettings.memberIds, ['m1', 'm2']);
    await tester.tap(find.text('Wöchentlich abwechseln'));
    await tester.pumpAndSettle();
    expect(engine.wasteSettings.rotate, isTrue);
    expect(find.text('🔵 Papier'), findsOneWidget);
  });
}
