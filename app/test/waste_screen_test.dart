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
