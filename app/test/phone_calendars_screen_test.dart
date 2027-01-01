// Busy times from the phones' calendars (#691) on screen: choosing the
// calendars, what the family sees of them and where they stay out.
import 'package:famio/src/app.dart';
import 'package:famio/src/app_state.dart';
import 'package:famio/src/data/busy_times.dart';
import 'package:famio/src/data/day_preview.dart';
import 'package:famio/src/data/family_data.dart';
import 'package:famio/src/data/free_slots.dart';
import 'package:famio/src/data/search.dart';
import 'package:famio/src/data/week_plan.dart';
import 'package:famio/src/data/week_preview.dart';
import 'package:famio/src/design/palette.dart';
import 'package:famio/src/home_widget/widget_sync.dart';
import 'package:famio/src/screens/calendar_connect_screen.dart';
import 'package:famio/src/screens/calendar_screen.dart';
import 'package:famio/src/screens/free_time_screen.dart';
import 'package:famio/src/widgets/phone_calendars_section.dart';
import 'package:famio_client/famio_client.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The app's own fonts: what phones show, not the test font.
Future<void> _loadFonts() async {
  for (final (family, assets) in [
    (
      'Nunito',
      [
        for (final w in [400, 600, 700, 800]) 'assets/fonts/Nunito-$w.ttf',
      ],
    ),
    (
      'Fredoka',
      ['assets/fonts/Fredoka-500.ttf', 'assets/fonts/Fredoka-600.ttf'],
    ),
    ('Lucide', ['assets/fonts/Lucide.ttf']),
  ]) {
    final loader = FontLoader(family);
    for (final a in assets) {
      loader.addFont(rootBundle.load(a));
    }
    await loader.load();
  }
}

String _members({String role = 'adult'}) =>
    '[{"id":"m1","username":"mama","displayName":"Mama","role":"$role"},'
    '{"id":"m2","username":"papa","displayName":"Papa"},'
    '{"id":"k1","username":"mia","displayName":"Mia","role":"child"}]';

void main() {
  setUpAll(() async {
    await initializeDateFormatting('de');
    await _loadFonts();
  });

  const channel = MethodChannel('famio/device_calendar');
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  DateTime at(int day, int hour) =>
      DateTime(today.year, today.month, today.day + day, hour);

  late SyncEngine engine;
  late AppState state;
  late bool granted;
  late bool answer;
  late List<Map<String, Object?>> found;
  late List<Map<String, Object?>> times;
  final calls = <String>[];

  setUp(() {
    granted = false;
    answer = true;
    calls.clear();
    found = [
      {'id': 'work', 'name': 'Arbeit', 'account': 'Firma'},
      {'id': 'sport', 'name': 'Verein', 'account': 'iCloud'},
      {'id': 'ours', 'name': 'Familie', 'account': 'Famio'},
      {
        'id': 'birthdays',
        'name': 'Geburtstage',
        'account': 'Andere',
        'birthdays': true,
      },
    ];
    times = [
      {
        'start': at(0, 9).millisecondsSinceEpoch,
        'end': at(0, 12).millisecondsSinceEpoch,
      },
    ];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      return switch (call.method) {
        'granted' => granted,
        'request' => granted = answer,
        'calendars' => found,
        _ => times,
      };
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  });

  Future<void> open(
    WidgetTester tester, {
    Size size = const Size(1000, 1600),
    double text = 1,
    String role = 'adult',
    bool local = false,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = text;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    SharedPreferences.setMockInitialValues({
      'tour.offered': true,
      'tips.off': true,
    });
    FlutterSecureStorage.setMockInitialValues({});
    state = AppState();
    await state.init();
    engine = SyncEngine(
      store: LocalStore.open(':memory:')
        ..setMeta('members', _members(role: role)),
      api: local ? FamioApiClient.local() : FamioApiClient('localhost:1'),
      memberId: 'm1',
    );
    state
      ..me = engine.members.first
      ..engine = engine;
    await state.phoneCalendars.attach(engine);
    await tester.pumpWidget(FamioApp(state: state));
    await tester.pumpAndSettle();
  }

  Future<void> push(WidgetTester tester, Widget page) async {
    Navigator.of(
      tester.element(find.byType(Scaffold).first),
    ).push(MaterialPageRoute<void>(builder: (_) => page));
    await tester.pumpAndSettle();
  }

  /// The session ends: no timer goes on (the engine's sync, the calendars).
  Future<void> end(WidgetTester tester) async {
    state.phoneCalendars.detach();
    await tester.pumpAndSettle(const Duration(seconds: 1));
  }

  Future<void> show(WidgetTester tester, Finder finder) async {
    await tester.scrollUntilVisible(
      finder,
      200,
      scrollable: find
          .descendant(
            of: find.byType(CalendarConnectScreen),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
  }

  void told(
    String member, {
    List<(DateTime, DateTime)> blocks = const [],
    List<DateTime> days = const [],
  }) {
    final read = DateTime.now().millisecondsSinceEpoch;
    final times = BusyTimes.of(
      id: BusyTimes.recordId(member, 'abcdef0123'),
      memberId: member,
      from: at(0, 0).millisecondsSinceEpoch,
      to: at(56, 0).millisecondsSinceEpoch,
      blocks: [
        for (final (a, b) in blocks)
          (start: a.millisecondsSinceEpoch, end: b.millisecondsSinceEpoch),
      ],
      days: [
        for (final d in days)
          (
            first: DateTime.utc(d.year, d.month, d.day),
            last: DateTime.utc(d.year, d.month, d.day),
          ),
      ],
      updatedAt: read,
    );
    engine.put(Collections.busyTimes, times.id, times.toData());
  }

  final choose = find.widgetWithText(FilledButton, 'Kalender auswählen');

  testWidgets('choosing: explained, asked, nothing chosen before', (
    tester,
  ) async {
    await open(tester);
    await push(tester, const CalendarConnectScreen());
    await show(tester, choose);
    expect(
      find.textContaining(
        'Titel, Orte, Teilnehmer und die Namen der Kalender bleiben',
      ),
      findsOneWidget,
    );
    expect(calls, isEmpty, reason: 'nothing is asked before');

    await tester.tap(choose);
    await tester.pumpAndSettle();
    expect(calls, ['granted', 'request', 'calendars']);
    final switches = tester.widgetList<SwitchListTile>(
      find.byType(SwitchListTile),
    );
    expect(switches, hasLength(3), reason: 'without the birthdays');
    expect(switches.where((s) => s.value), isEmpty);
    // Famio's own calendar is there, but not to be chosen.
    final ours = tester.widget<SwitchListTile>(
      find.widgetWithText(SwitchListTile, 'Familie'),
    );
    expect(ours.onChanged, isNull);
    expect(
      find.text('Kommt aus Famio, jeder Termin erschiene doppelt'),
      findsOneWidget,
    );

    await tester.tap(find.text('Arbeit'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Übernehmen'));
    await tester.pumpAndSettle();
    expect(state.phoneCalendars.chosen, {'work'});
    expect(find.text('1 Kalender ausgewählt'), findsOneWidget);
    expect(find.textContaining('Zuletzt aktualisiert: Heute'), findsOneWidget);
    expect(engine.records(Collections.busyTimes), hasLength(1));

    // Chosen again it shows the choice; none turns it off.
    await tester.tap(find.text('Auswahl ändern'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Arbeit'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Übernehmen'));
    await tester.pumpAndSettle();
    expect(state.phoneCalendars.on, isFalse);
    expect(engine.records(Collections.busyTimes), isEmpty);
    await tester.pumpAndSettle(const Duration(seconds: 5));
  });

  testWidgets('a new phone asks, and a calendar that is gone is told', (
    tester,
  ) async {
    granted = true;
    await open(tester);
    await state.phoneCalendars.choose({'work'});
    // As on a new iPhone set up from the old one's backup: chosen, but the
    // system has never asked.
    granted = false;
    await state.phoneCalendars.refresh(force: true);
    await push(tester, const CalendarConnectScreen());
    await show(tester, find.text('Zugriff erlauben'));
    calls.clear();
    await tester.tap(find.text('Zugriff erlauben'));
    await tester.pumpAndSettle();
    expect(calls.first, 'request');
    expect(find.text('Zugriff erlauben'), findsNothing);
    expect(engine.records(Collections.busyTimes), hasLength(1));

    found.removeWhere((c) => c['id'] == 'work');
    await state.phoneCalendars.refresh(force: true);
    await tester.pumpAndSettle();
    final gone = find.textContaining('Nicht mehr auf diesem Gerät: Arbeit.');
    expect(gone, findsOneWidget);
    expect(engine.records(Collections.busyTimes), isEmpty);
    // Also where the times are looked at.
    await push(tester, const CalendarScreen());
    await tester.scrollUntilVisible(
      gone,
      100,
      scrollable: find
          .descendant(
            of: find.byType(CalendarScreen),
            matching: find.byType(Scrollable),
          )
          .last,
    );

    // Set up from a backup, which knows the calendars but not their names
    // (#734): then it does not say which.
    found.add({'id': 'neu', 'name': 'Arbeit', 'account': 'Firma'});
    state.phoneCalendars.detach();
    await state.vault.write('phoneCalendarsNames:${engine.memberId}', null);
    await state.phoneCalendars.attach(engine);
    await tester.pumpAndSettle();
    expect(gone, findsNothing);
    expect(find.textContaining('die du ausgewählt hattest'), findsOneWidget);
    await end(tester);
  });

  testWidgets('refused: says how to allow it, and nothing is chosen', (
    tester,
  ) async {
    answer = false;
    await open(tester);
    await push(tester, const CalendarConnectScreen());
    await show(tester, choose);
    await tester.tap(choose);
    await tester.pumpAndSettle();
    expect(find.text('Kein Zugriff auf deine Kalender'), findsOneWidget);
    expect(find.text('Einstellungen öffnen'), findsOneWidget);
    expect(find.textContaining('Voller Zugriff'), findsNothing);
    await tester.tap(find.text('Schließen'));
    await tester.pumpAndSettle();
    expect(state.phoneCalendars.on, isFalse);

    // iOS has "add only" and "full access".
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    await tester.tap(choose);
    await tester.pumpAndSettle();
    expect(find.textContaining('Voller Zugriff'), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('taken back later: the calendar says so', (tester) async {
    await open(tester);
    granted = true;
    await state.phoneCalendars.choose({'work'});
    granted = false;
    await state.phoneCalendars.refresh(force: true);
    await push(tester, const CalendarScreen());
    final hint = find.text(
      'Famio darf deine Kalender nicht mehr lesen. Deine Familie sieht nicht, '
      'wann du belegt bist.',
    );
    expect(hint, findsOneWidget);
    await tester.tap(hint);
    await tester.pumpAndSettle();
    expect(find.byType(CalendarConnectScreen), findsOneWidget);
    await end(tester);
  });

  testWidgets('guests and other platforms are not offered it', (tester) async {
    await open(tester, role: 'guest');
    await push(tester, const CalendarConnectScreen());
    expect(find.byType(PhoneCalendarsSection), findsNothing);
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    await open(tester);
    await push(tester, const CalendarConnectScreen());
    expect(find.byType(PhoneCalendarsSection), findsNothing);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('one quiet line per person on the day, no appointment', (
    tester,
  ) async {
    await open(tester);
    told('m2', blocks: [(at(0, 9), at(0, 12)), (at(0, 13), at(0, 17))]);
    told('m1', days: [at(0, 0)]);
    await push(tester, const CalendarScreen());
    expect(find.text('Papa: Belegt'), findsOneWidget);
    expect(find.text('09:00 – 12:00, 13:00 – 17:00'), findsOneWidget);
    expect(find.text('Du: Belegt'), findsOneWidget);
    expect(find.text('ganztägig'), findsOneWidget);
    // The month shows and counts appointments only.
    expect(find.text('Keine Termine'), findsOneWidget);

    await tester.tap(find.text('Papa: Belegt'));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Das stammt aus den Kalendern auf dem Handy von Papa. Famio kennt nur '
        'die Zeiten, nicht die Termine.',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('Stand: Heute'), findsOneWidget);
    expect(find.text('Speichern'), findsNothing);
    await tester.pumpAndSettle(const Duration(seconds: 1));
  });

  testWidgets('"Wann haben alle Zeit?" counts them', (tester) async {
    await open(tester);
    // Papa is away the whole fortnight, for the calendar all day.
    told('m2', days: [for (var i = 0; i < 20; i++) at(i, 0)]);
    await push(tester, const FreeTimeScreen());
    expect(
      find.text('Belegt-Zeiten aus den Handykalendern sind berücksichtigt.'),
      findsOneWidget,
    );
    expect(find.textContaining(' – '), findsNothing, reason: 'no free time');
    // Without him there is some again.
    await tester.tap(find.widgetWithText(FilterChip, 'Papa'));
    await tester.pumpAndSettle();
    expect(find.textContaining(' – '), findsWidgets);
    expect(
      find.text('Belegt-Zeiten aus den Handykalendern sind berücksichtigt.'),
      findsNothing,
    );
    await tester.pumpAndSettle(const Duration(seconds: 1));
  });

  test('a free time lies between the busy ones of everybody asked', () {
    final slots = freeSlots(
      occurrences: const [],
      busy: [
        (memberId: 'm2', start: at(1, 8), end: at(1, 12)),
        (memberId: 'k1', start: at(1, 14), end: at(1, 20)),
        (memberId: 'other', start: at(1, 12), end: at(1, 14)),
      ],
      memberIds: {'m2', 'k1'},
      from: at(1, 0),
      days: 1,
      length: const Duration(hours: 1),
    );
    expect(slots, [(start: at(1, 12), end: at(1, 13))]);
  });

  testWidgets('everywhere else they stay out', (tester) async {
    await open(tester);
    told('m1', blocks: [(at(0, 0), at(3, 0))], days: [at(0, 0)]);
    told('m2', blocks: [(at(0, 0), at(3, 0))], days: [at(0, 0)]);
    await tester.pumpAndSettle();
    expect(engine.busyOn(today), hasLength(2));
    // The start page.
    expect(find.textContaining('Belegt'), findsNothing);
    expect(engine.occurrencesForDays(at(0, 0), at(7, 0)), isEmpty);
    expect(widgetLines(engine, at(0, 8)).$2, isEmpty);
    expect(buildDayPreview(engine, today), isNull);
    final monday = weekPlanMonday(today);
    expect(buildWeekPreview(engine, monday), isNull);
    expect(buildWeekPlan(engine, monday).isEmpty, isTrue);
    expect(
      searchFamily(engine, 'Belegt', sections: FamioSection.values.toSet()),
      isEmpty,
    );
    await tester.pumpAndSettle(const Duration(seconds: 1));
  });

  testWidgets('without a server: the appointments, read only', (tester) async {
    await open(tester, local: true);
    times = [
      {
        'start': at(0, 9).millisecondsSinceEpoch,
        'end': at(0, 12).millisecondsSinceEpoch,
        'title': 'Teamrunde',
        'free': false,
      },
    ];
    await push(tester, const CalendarScreen());
    await tester.tap(find.byTooltip('Kalender von diesem Gerät'));
    await tester.pumpAndSettle();
    // Only what needs no server.
    expect(find.text('Link erstellen'), findsNothing);
    expect(
      find.text(
        'Famio liest die Termine nur und speichert sie nicht, auch nicht in '
        'der Sicherung.',
      ),
      findsOneWidget,
    );
    await tester.tap(choose);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Arbeit'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Übernehmen'));
    await tester.pumpAndSettle();
    expect(calls, contains('events'));
    expect(calls, isNot(contains('busy')));

    Navigator.of(tester.element(find.byType(CalendarConnectScreen))).pop();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Teamrunde').last);
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Aus einem Kalender dieses Geräts. Famio zeigt den Termin nur an und '
        'speichert ihn nicht.',
      ),
      findsOneWidget,
    );
    expect(engine.store.keys, isEmpty);
    await end(tester);
  });

  testWidgets('large text on a phone', (tester) async {
    final semantics = tester.ensureSemantics();
    await open(tester, size: const Size(390, 844), text: 2);
    told(
      'm2',
      blocks: [for (var h = 8; h < 18; h += 2) (at(0, h), at(0, h + 1))],
    );
    await push(tester, const CalendarConnectScreen());
    await show(tester, choose);
    await tester.tap(choose);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Arbeit'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Arbeit'));
    await tester.pumpAndSettle();
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    await tester.tap(find.text('Übernehmen'));
    await tester.pumpAndSettle();
    await show(tester, find.text('Jetzt aktualisieren'));
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    granted = answer = false;
    await tester.tap(find.text('Jetzt aktualisieren'));
    await tester.pumpAndSettle();
    // The system may not have asked on this phone yet; else its settings.
    await show(tester, find.text('Zugriff erlauben'));
    await tester.tap(find.text('Zugriff erlauben'));
    await tester.pumpAndSettle();
    expect(find.text('Einstellungen öffnen'), findsOneWidget);
    await tester.tap(find.text('Schließen'));
    await tester.pumpAndSettle();

    await push(tester, const CalendarScreen());
    final busy = find.text('Papa: Belegt');
    await tester.scrollUntilVisible(
      busy,
      100,
      scrollable: find
          .descendant(
            of: find.byType(CalendarScreen),
            matching: find.byType(Scrollable),
          )
          .last,
    );
    await tester.pumpAndSettle();
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    await tester.tap(busy);
    await tester.pumpAndSettle();
    expect(find.textContaining('Stand: Heute'), findsOneWidget);
    semantics.dispose();
    await end(tester);
  });
}
