// Famio stays open for days: its pages move on with the day, unless
// somebody picked another one (#724).
import 'package:clock/clock.dart';
import 'package:famio/src/app.dart';
import 'package:famio/src/app_state.dart';
import 'package:famio/src/data/family_data.dart';
import 'package:famio/src/screens/calendar_screen.dart';
import 'package:famio/src/screens/location_screens.dart';
import 'package:famio_client/famio_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest.dart' as tz;

void main() {
  setUpAll(() async {
    tz.initializeTimeZones();
    await initializeDateFormatting('de');
  });
  const me = FamilyMember(id: 'm1', username: 'mama', displayName: 'Mama');

  /// What the clock is ahead of the time the test pumped: a night in which
  /// no timer ran.
  late Duration skipped;
  late SyncEngine engine;

  /// The app, opened at [start]; the clock goes on with the pumped time.
  Future<void> opened(
    WidgetTester tester,
    DateTime start,
    Future<void> Function() body, {
    String? zone,
    http.Client? httpClient,
  }) async {
    tester.view.physicalSize = const Size(1400, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({
      'tour.offered': true,
      'language': 'de',
      'tips.enabled': false,
    });
    FlutterSecureStorage.setMockInitialValues({});
    skipped = Duration.zero;
    final store = LocalStore.open(':memory:');
    if (zone != null) store.setMeta('familyTimeZone', zone);
    engine = SyncEngine(
      store: store,
      api: FamioApiClient('http://localhost:1', httpClient: httpClient),
      memberId: me.id,
    );
    for (final (day, title) in [(4, 'Montagstermin'), (5, 'Zahnarzt')]) {
      engine.saveEvent(
        CalendarEvent(
          id: 'e$day',
          title: title,
          start: DateTime(2027, 1, day, 15),
          end: DateTime(2027, 1, day, 16),
        ),
      );
    }
    final state = AppState();
    await state.init();
    state
      ..me = me
      ..engine = engine;
    final zero = tester.binding.clock.now();
    await withClock(
      Clock(
        () =>
            start.add(tester.binding.clock.now().difference(zero)).add(skipped),
      ),
      () async {
        await tester.pumpWidget(FamioApp(state: state));
        await tester.pumpAndSettle();
        await body();
        // What was saved waits a moment for its sync.
        await tester.pump(const Duration(seconds: 1));
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  Future<void> go(WidgetTester tester, String section) async {
    await tester.tap(find.text(section).first);
    await tester.pumpAndSettle();
  }

  /// Another app in front for [time], without a timer running meanwhile.
  Future<void> away(WidgetTester tester, Duration time) async {
    for (final s in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
    skipped += time;
    for (final s in [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
    await tester.pumpAndSettle();
  }

  /// The day in the calendar's heading.
  Finder heading(String day) => find.descendant(
    of: find.byType(CalendarScreen),
    matching: find.text(day),
  );

  final evening = DateTime(2027, 1, 4, 20);

  testWidgets('calendar: opened in the evening, looked at in the morning', (
    tester,
  ) async {
    await opened(tester, evening, () async {
      await go(tester, 'Kalender');
      expect(heading('Montag, 4. Januar'), findsWidgets);
      await away(tester, const Duration(hours: 12));
      expect(heading('Montag, 4. Januar'), findsNothing);
      expect(heading('Dienstag, 5. Januar'), findsWidgets);
      expect(heading('Zahnarzt'), findsWidgets);
      // "+" is for today as well.
      await tester.tap(find.byTooltip('Neuer Termin').first);
      await tester.pumpAndSettle();
      expect(find.text('Di., 5. Jan. 2027'), findsWidgets);
    });
  });

  testWidgets('calendar: moves on at midnight while it is looked at', (
    tester,
  ) async {
    await opened(tester, evening, () async {
      await go(tester, 'Kalender');
      await tester.pump(const Duration(hours: 3, minutes: 59));
      await tester.pump();
      expect(heading('Montag, 4. Januar'), findsWidgets);
      await tester.pump(const Duration(minutes: 1, seconds: 2));
      await tester.pump();
      expect(heading('Dienstag, 5. Januar'), findsWidgets);
    });
  });

  testWidgets('a computer that slept finds out within minutes', (tester) async {
    await opened(tester, evening, () async {
      await go(tester, 'Kalender');
      skipped += const Duration(hours: 12);
      await tester.pump(const Duration(minutes: 11));
      await tester.pump();
      expect(heading('Dienstag, 5. Januar'), findsWidgets);
    });
  });

  testWidgets('a day somebody picked stays, until they start anew', (
    tester,
  ) async {
    await opened(tester, DateTime(2027, 1, 4, 23, 30), () async {
      await go(tester, 'Kalender');
      await tester.tap(heading('20').first);
      await tester.pumpAndSettle();
      expect(heading('Mittwoch, 20. Januar'), findsWidgets);
      // Past midnight, and after asking somebody in another app.
      await tester.pump(const Duration(minutes: 45));
      await tester.pump();
      await away(tester, const Duration(minutes: 20));
      expect(heading('Mittwoch, 20. Januar'), findsWidgets);
      // Another section for a moment.
      await go(tester, 'Aufgaben');
      await tester.pump(const Duration(minutes: 5));
      await go(tester, 'Kalender');
      expect(heading('Mittwoch, 20. Januar'), findsWidgets);
      // The next morning it is today.
      await away(tester, const Duration(hours: 6));
      expect(heading('Dienstag, 5. Januar'), findsWidgets);
    });
  });

  testWidgets('a day picked today stays after a long break', (tester) async {
    await opened(tester, DateTime(2027, 1, 4, 8), () async {
      await go(tester, 'Kalender');
      await tester.tap(heading('20').first);
      await tester.pumpAndSettle();
      await away(tester, const Duration(hours: 9));
      expect(heading('Mittwoch, 20. Januar'), findsWidgets);
    });
  });

  testWidgets('picked, then another section until the next day', (
    tester,
  ) async {
    await opened(tester, evening, () async {
      await go(tester, 'Kalender');
      await tester.tap(heading('20').first);
      await tester.pumpAndSettle();
      await go(tester, 'Aufgaben');
      // Famio stays in front, on a screen that never sleeps.
      await tester.pump(const Duration(hours: 5));
      await go(tester, 'Kalender');
      expect(heading('Dienstag, 5. Januar'), findsWidgets);
    });
  });

  testWidgets('the next month by hand, then back to this day', (tester) async {
    await opened(tester, evening, () async {
      await go(tester, 'Kalender');
      await tester.tap(find.byTooltip('Nächster Monat'));
      await tester.pumpAndSettle();
      expect(heading('Donnerstag, 4. Februar'), findsWidgets);
      await tester.tap(find.byTooltip('Voriger Monat'));
      await tester.pumpAndSettle();
      await away(tester, const Duration(hours: 5));
      expect(heading('Dienstag, 5. Januar'), findsWidgets);
    });
  });

  testWidgets('an open editor keeps its day', (tester) async {
    await opened(tester, evening, () async {
      await go(tester, 'Kalender');
      await tester.tap(find.byTooltip('Neuer Termin').first);
      await tester.pumpAndSettle();
      expect(find.text('Mo., 4. Jan. 2027'), findsWidgets);
      await away(tester, const Duration(hours: 12));
      expect(find.text('Mo., 4. Jan. 2027'), findsWidgets);
      expect(find.text('Di., 5. Jan. 2027'), findsNothing);
    });
  });

  testWidgets('the day of the family, not of the device', (tester) async {
    // 11 in the morning of Monday here is Tuesday there.
    await opened(
      tester,
      DateTime.utc(2027, 1, 4, 9, 30),
      zone: 'Pacific/Kiritimati',
      () async {
        await go(tester, 'Kalender');
        expect(heading('Montag, 4. Januar'), findsWidgets);
        await tester.pump(const Duration(minutes: 31));
        await tester.pump();
        expect(heading('Dienstag, 5. Januar'), findsWidgets);
      },
    );
  });

  testWidgets('meals and budget over the new year', (tester) async {
    await opened(tester, DateTime(2026, 12, 31, 18), () async {
      engine.saveBudgetEntry(
        BudgetEntry(
          id: 'old',
          date: DateTime(2026, 12, 28),
          cents: 1111,
          category: 'Freizeit',
          note: 'Kino',
        ),
      );
      await tester.pumpAndSettle();
      await go(tester, 'Essen');
      expect(find.text('28. Dez. – 3. Jan.'), findsOneWidget);
      await go(tester, 'Finanzen');
      expect(find.text('Dezember 2026'), findsOneWidget);
      await away(tester, const Duration(days: 3, hours: 15));
      expect(find.text('Januar 2027'), findsOneWidget);
      await go(tester, 'Essen');
      expect(find.text('4. Jan. – 10. Jan.'), findsOneWidget);

      // The week after next, picked: stays today, not tomorrow.
      await tester.tap(find.byTooltip('Nächste Woche'));
      await tester.pumpAndSettle();
      expect(find.text('11. Jan. – 17. Jan.'), findsOneWidget);
      await away(tester, const Duration(hours: 5));
      expect(find.text('11. Jan. – 17. Jan.'), findsOneWidget);
      await away(tester, const Duration(hours: 15));
      expect(find.text('4. Jan. – 10. Jan.'), findsOneWidget);
    });
  });

  testWidgets('timetable: this week, or the one picked', (tester) async {
    final friday = DateTime(2027, 1, 8, 20);
    await opened(tester, friday, () async {
      engine.saveChild(
        Child(id: 'c1', name: 'Mia', birthDate: DateTime(2018, 5, 4)),
      );
      engine.saveTimetable(
        const Timetable(childId: 'c1').withLesson(1, 0, 'Mathe'),
      );
      await tester.pumpAndSettle();
      await go(tester, 'Stundenplan');
      expect(find.text('4. Jan. – 8. Jan.'), findsOneWidget);
      await tester.tap(find.byTooltip('Nächste Woche'));
      await tester.pumpAndSettle();
      expect(find.text('11. Jan. – 15. Jan.'), findsOneWidget);
      // On Saturday the page starts with that week anyway: the one picked
      // is still the same.
      await away(tester, const Duration(hours: 4, minutes: -30));
      await tester.pump(const Duration(minutes: 45));
      await tester.pump();
      expect(find.text('11. Jan. – 15. Jan.'), findsOneWidget);
      await away(tester, const Duration(days: 9));
      expect(find.text('18. Jan. – 22. Jan.'), findsOneWidget);
    });
  });

  testWidgets('the way of the day is loaded for the new day', (tester) async {
    final asked = <DateTime>[];
    await opened(
      tester,
      evening,
      httpClient: MockClient((request) async {
        if (request.url.path != '/api/location/history') {
          return http.Response('{}', 404);
        }
        asked.add(
          DateTime.parse(request.url.queryParameters['from']!).toLocal(),
        );
        return http.Response('{"points":[]}', 200);
      }),
      () async {
        Navigator.of(tester.element(find.byType(Scaffold).first)).push(
          MaterialPageRoute<void>(
            builder: (_) => const LocationHistoryScreen(member: me),
          ),
        );
        await tester.pumpAndSettle();
        expect(asked, [DateTime(2027, 1, 4)]);
        await away(tester, const Duration(hours: 12));
        expect(asked, [DateTime(2027, 1, 4), DateTime(2027, 1, 5)]);
        final today = tester.widget<ChoiceChip>(
          find.widgetWithText(ChoiceChip, 'Heute'),
        );
        expect(today.selected, isTrue);
      },
    );
  });

  testWidgets('the home page greets with the new date', (tester) async {
    await opened(tester, evening, () async {
      expect(find.text('Montag, 4. Januar'), findsWidgets);
      await away(tester, const Duration(hours: 12));
      expect(find.text('Dienstag, 5. Januar'), findsWidgets);
      expect(find.text('Montag, 4. Januar'), findsNothing);
    });
  });
}
