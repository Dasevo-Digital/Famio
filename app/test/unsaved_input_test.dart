// Tapping a notification closes the pages of its section. What was entered
// there and stored nowhere stays until the person agrees (#658); chat texts
// are kept as drafts, and an emergency waits for none of this.
import 'package:famio/src/app.dart';
import 'package:famio/src/app_state.dart';
import 'package:famio/src/data/bank_import.dart';
import 'package:famio/src/data/family_data.dart';
import 'package:famio/src/platform/opened_files.dart';
import 'package:famio/src/design/app_icons.dart';
import 'package:famio/src/screens/bank_import_screen.dart';
import 'package:famio/src/screens/budget_screens.dart';
import 'package:famio/src/screens/caldav_screens.dart';
import 'package:famio/src/screens/calendar_screen.dart';
import 'package:famio/src/screens/care_screens.dart';
import 'package:famio/src/screens/chat_screens.dart';
import 'package:famio/src/screens/contacts_screens.dart';
import 'package:famio/src/screens/cooking_mode.dart';
import 'package:famio/src/screens/deadlines_screen.dart';
import 'package:famio/src/screens/documents_screen.dart';
import 'package:famio/src/screens/event_editor.dart';
import 'package:famio/src/screens/event_import_screen.dart';
import 'package:famio/src/screens/home_screen.dart';
import 'package:famio/src/screens/kids_emergency_screens.dart';
import 'package:famio/src/screens/kids_screens.dart';
import 'package:famio/src/screens/location_screens.dart';
import 'package:famio/src/screens/meals_screens.dart';
import 'package:famio/src/screens/medication_screens.dart';
import 'package:famio/src/screens/pregnancy_screens.dart';
import 'package:famio/src/screens/sos_alert_screen.dart';
import 'package:famio/src/widgets/files.dart';
import 'package:famio/src/widgets/unsaved_input.dart';
import 'package:famio_client/famio_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _members =
    '[{"id":"m1","username":"bea","displayName":"Bea","isAdmin":true},'
    '{"id":"m2","username":"tom","displayName":"Tom"}]';

const _question = 'Eingaben verwerfen?';
const _keep = 'Weiter bearbeiten';
const _discard = 'Verwerfen';

void main() {
  setUpAll(() => initializeDateFormatting('de'));
  late AppState state;
  late SyncEngine engine;
  final start = DateTime(2030, 5, 14, 10);

  Future<void> run(
    WidgetTester tester, {
    Size size = const Size(1400, 1000),
    FamioApiClient? api,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({'tips.off': true});
    FlutterSecureStorage.setMockInitialValues({});
    state = AppState();
    await state.init();
    engine =
        SyncEngine(
            store: LocalStore.open(':memory:')..setMeta('members', _members),
            api: api ?? FamioApiClient('localhost:1'),
            memberId: 'm1',
          )
          ..saveEvent(
            CalendarEvent(
              id: 'e1',
              title: 'Elternabend',
              start: start,
              end: start.add(const Duration(hours: 1)),
            ),
          )
          ..put(
            Collections.sosAlerts,
            's1',
            SosAlert(
              id: 's1',
              memberId: 'm2',
              startedAt: start,
              state: SosState.active,
            ).toData(),
          );
    state
      ..me = engine.members.first
      ..engine = engine;
    await tester.pumpWidget(FamioApp(state: state));
    await tester.pumpAndSettle();
  }

  Future<void> tapNotice(WidgetTester tester, NoticeTarget target) async {
    state.openRequest.value = target;
    await tester.pumpAndSettle();
  }

  /// A new appointment in the calendar, with [title] typed.
  Future<void> newAppointment(WidgetTester tester, {String? title}) async {
    await tapNotice(tester, const NoticeTarget.section('calendar'));
    final calendar = tester.element(find.byType(CalendarScreen));
    showEventEditor(calendar, day: start);
    await tester.pumpAndSettle();
    if (title != null) {
      await tester.enterText(find.byType(TextField).first, title);
      await tester.pump();
    }
  }

  final typed = find.widgetWithText(TextField, 'Zahnarzt');
  final other = find.widgetWithText(TextField, 'Elternabend');

  testWidgets('a tapped notification asks before input is lost', (
    tester,
  ) async {
    await run(tester);
    await newAppointment(tester, title: 'Zahnarzt');
    await tapNotice(tester, NoticeTarget.event('e1', start));
    expect(find.text(_question), findsOneWidget);
    expect(find.textContaining('„Kalender“'), findsOneWidget);
    expect(typed, findsOneWidget);

    await tester.tap(find.text(_keep));
    await tester.pumpAndSettle();
    expect(find.text(_question), findsNothing);
    expect(typed, findsOneWidget);
    expect(other, findsNothing);

    await tapNotice(tester, NoticeTarget.event('e1', start));
    await tester.tap(find.text(_discard));
    await tester.pumpAndSettle();
    expect(typed, findsNothing);
    expect(other, findsOneWidget);
  });

  testWidgets('dismissing the question keeps the input too', (tester) async {
    await run(tester);
    await newAppointment(tester, title: 'Zahnarzt');
    await tapNotice(tester, const NoticeTarget.section('calendar'));
    await tester.tapAt(const Offset(4, 4));
    await tester.pumpAndSettle();
    expect(find.text(_question), findsNothing);
    expect(typed, findsOneWidget);
  });

  testWidgets('an editor nobody typed in closes without a question', (
    tester,
  ) async {
    await run(tester);
    await newAppointment(tester);
    await tapNotice(tester, NoticeTarget.event('e1', start));
    expect(find.text(_question), findsNothing);
    expect(other, findsOneWidget);
  });

  testWidgets('an appointment prepared from other text asks untouched', (
    tester,
  ) async {
    await run(tester);
    await tapNotice(tester, const NoticeTarget.section('calendar'));
    final calendar = tester.element(find.byType(CalendarScreen));
    showEventEditor(calendar, day: start, title: 'Zahnarzt');
    await tester.pumpAndSettle();
    await tapNotice(tester, NoticeTarget.event('e1', start));
    expect(find.text(_question), findsOneWidget);
    expect(typed, findsOneWidget);
  });

  testWidgets('a notification of another section leaves the editor open', (
    tester,
  ) async {
    await run(tester);
    await newAppointment(tester, title: 'Zahnarzt');
    await tapNotice(tester, const NoticeTarget.page(NoticeTarget.deadlines));
    expect(find.text(_question), findsNothing);
    expect(find.byType(DeadlinesScreen), findsOneWidget);
    await tester.tap(find.text('Kalender').first);
    await tester.pumpAndSettle();
    expect(typed, findsOneWidget);
  });

  testWidgets('the tab of the section on screen asks as well', (tester) async {
    await run(tester);
    await newAppointment(tester, title: 'Zahnarzt');
    await tester.tap(find.text('Kalender').first);
    await tester.pumpAndSettle();
    expect(find.text(_question), findsOneWidget);
    await tester.tap(find.text(_keep));
    await tester.pumpAndSettle();
    expect(typed, findsOneWidget);
    await tester.tap(find.text('Kalender').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text(_discard));
    await tester.pumpAndSettle();
    expect(typed, findsNothing);
    expect(find.byType(CalendarScreen), findsOneWidget);
  });

  testWidgets('something shared to Famio goes on top of unsaved input', (
    tester,
  ) async {
    String? share = 'Rezept https://www.chefkoch.de/rezepte/1/Suppe.html';
    const channel = MethodChannel('famio/open_file');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method != 'takeShare' || share == null) return null;
      final text = share;
      share = null;
      return <String, Object?>{'text': text};
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final waiting = share;
    share = null;
    await run(tester);
    await tapNotice(tester, const NoticeTarget.section('meals'));
    final meals = tester.element(find.byType(MealsScreen));
    final navigator = Navigator.of(meals);
    showRecipeEditor(meals);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'Omas Suppe');
    share = waiting;
    OpenedFiles.onOpened!();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Als Rezept importieren'));
    await tester.pumpAndSettle();
    expect(find.text(_question), findsNothing);
    expect(unsavedInput(navigator), isNotNull);
    expect(
      find.widgetWithText(TextField, 'Omas Suppe', skipOffstage: false),
      findsOneWidget,
    );
  });

  testWidgets('two notifications share one question; the last one opens', (
    tester,
  ) async {
    await run(tester);
    await newAppointment(tester, title: 'Zahnarzt');
    await tapNotice(tester, const NoticeTarget.section('calendar'));
    await tapNotice(tester, NoticeTarget.event('e1', start));
    expect(find.text(_question), findsOneWidget);
    await tester.tap(find.text(_discard));
    await tester.pumpAndSettle();
    expect(find.text(_question), findsNothing);
    expect(other, findsOneWidget);
  });

  testWidgets('running kitchen timers are asked about in their own words', (
    tester,
  ) async {
    await run(tester);
    final navigator = Navigator.of(tester.element(find.byType(HomeScreen)));
    navigator.push(
      MaterialPageRoute<void>(
        builder: (_) => const CookingModeScreen(
          recipe: Recipe(
            id: 'r1',
            title: 'Suppe',
            servings: 2,
            steps: '10 Minuten kochen.',
          ),
          servings: 2,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Weiter'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Timer'));
    await tester.pump();
    state.openRequest.value = const NoticeTarget.page(NoticeTarget.deadlines);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Kochmodus verlassen?'), findsOneWidget);
    await tester.tap(find.text('Abbrechen'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(CookingModeScreen), findsOneWidget);
    expect(find.byType(DeadlinesScreen), findsNothing);
    navigator.popUntil((r) => r.isFirst);
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('what is on the start page itself never asks: it stays', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: _Page(unsaved: true)));
    final navigator = Navigator.of(tester.element(find.byType(_Page)));
    expect(openInputPages(navigator), hasLength(1));
    expect(unsavedInput(navigator), isNull);
    navigator.push(
      MaterialPageRoute<void>(builder: (_) => const _Page(unsaved: true)),
    );
    await tester.pumpAndSettle();
    expect(unsavedInput(navigator), isNotNull);
  });

  testWidgets('a locked app asks only after unlocking', (tester) async {
    await run(tester);
    await newAppointment(tester, title: 'Zahnarzt');
    state.lock.locked = true;
    await tapNotice(tester, NoticeTarget.event('e1', start));
    expect(find.text(_question), findsNothing);
    state.lock.signedOut(); // unlocked, as far as the waiting goes
    await tester.pumpAndSettle();
    expect(find.text(_question), findsOneWidget);
    expect(typed, findsOneWidget);
  });

  group('an emergency', () {
    testWidgets('opens over unsaved input, without a question', (tester) async {
      await run(tester);
      await newAppointment(tester, title: 'Zahnarzt');
      await tapNotice(tester, const NoticeTarget.sos('s1'));
      expect(find.text(_question), findsNothing);
      expect(find.byType(SosAlertScreen), findsOneWidget);
      Navigator.of(tester.element(find.byType(SosAlertScreen))).pop();
      await tester.pumpAndSettle();
      expect(typed, findsOneWidget);
    });

    testWidgets('does not wait for a question that is open', (tester) async {
      await run(tester);
      await newAppointment(tester, title: 'Zahnarzt');
      await tapNotice(tester, NoticeTarget.event('e1', start));
      expect(find.text(_question), findsOneWidget);
      await tapNotice(tester, const NoticeTarget.sos('s1'));
      expect(find.byType(SosAlertScreen), findsOneWidget);
    });

    testWidgets('handed over by the phone, it does not wait for the page '
        'an earlier notification opened, nor for a share', (tester) async {
      final targets = <String>[];
      String? share;
      const channel = MethodChannel('famio/open_file');
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'takeTarget' when targets.isNotEmpty:
            return targets.removeAt(0);
          case 'takeShare' when share != null:
            final text = share;
            share = null;
            return <String, Object?>{'text': text};
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await run(tester);
      targets.add('chat:${ChatIds.family}');
      share = 'Etwas Geteiltes';
      OpenedFiles.onOpened!();
      await tester.pumpAndSettle();
      expect(find.text('Etwas Geteiltes'), findsOneWidget);
      targets.add(const NoticeTarget.sos('s1').encode());
      OpenedFiles.onOpened!();
      await tester.pumpAndSettle();
      expect(find.byType(SosAlertScreen), findsOneWidget);
    });
  });

  group('a chat', () {
    final direct = ChatIds.direct('m1', 'm2');
    Finder composer(String chatId) => find.descendant(
      of: find.byWidgetPredicate((w) => w is ChatScreen && w.chatId == chatId),
      matching: find.byType(TextField),
    );
    String text(WidgetTester tester, String chatId) =>
        tester.widget<TextField>(composer(chatId)).controller!.text;

    for (final (name, size) in [
      ('on a phone', const Size(390, 844)),
      ('beside the list', const Size(1400, 1000)),
    ]) {
      testWidgets('$name stays open with its text when its own notification '
          'is tapped', (tester) async {
        await run(tester, size: size);
        await tapNotice(tester, const NoticeTarget.chat(ChatIds.family));
        await tester.enterText(composer(ChatIds.family), 'Bin gleich');
        final open = tester.state(find.byType(ChatScreen));
        await tapNotice(tester, const NoticeTarget.chat(ChatIds.family));
        expect(find.byType(ChatScreen), findsOneWidget);
        expect(tester.state(find.byType(ChatScreen)), same(open));
        expect(text(tester, ChatIds.family), 'Bin gleich');
        expect(find.text(_question), findsNothing);
      });

      testWidgets('$name keeps its text while another one is opened', (
        tester,
      ) async {
        await run(tester, size: size);
        await tapNotice(tester, NoticeTarget.chat(direct));
        await tester.enterText(composer(direct), 'Bringst du Milch mit?');
        await tapNotice(tester, const NoticeTarget.chat(ChatIds.family));
        expect(find.text(_question), findsNothing);
        expect(text(tester, ChatIds.family), isEmpty);
        await tapNotice(tester, NoticeTarget.chat(direct));
        expect(text(tester, direct), 'Bringst du Milch mit?');
      });
    }

    testWidgets('forgets the text once it is sent or the session ends', (
      tester,
    ) async {
      await run(tester, size: const Size(390, 844));
      await tapNotice(tester, NoticeTarget.chat(direct));
      await tester.enterText(composer(direct), 'Bringst du Milch mit?');
      expect(state.chatDrafts, {direct: 'Bringst du Milch mit?'});
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(engine.chatMessages(direct), hasLength(1));
      expect(state.chatDrafts, isEmpty);

      await tester.enterText(composer(direct), 'Noch etwas');
      expect(state.chatDrafts, isNotEmpty);
      final drafts = state.chatDrafts;
      state.me = null;
      await state.debugClose();
      await tester.pumpAndSettle();
      expect(drafts, isEmpty);
    });
  });

  group('knows what is unsaved in', () {
    Future<void> unsavedAfterTyping(
      WidgetTester tester,
      NavigatorState navigator,
    ) async {
      expect(openInputPages(navigator), hasLength(1));
      expect(unsavedInput(navigator), isNull);
      await tester.enterText(find.byType(TextField).first, '12');
      await tester.pump();
      expect(unsavedInput(navigator), isNotNull);
    }

    final transaction = BankTransaction(
      date: DateTime(2026, 11, 3),
      cents: -1250,
      counterparty: 'Markt',
      purpose: 'Einkauf',
    );
    const recipe = Recipe(
      id: 'r1',
      title: 'Suppe',
      servings: 2,
      steps: '10 Minuten kochen.',
    );
    Future<void> page(BuildContext context, Widget page) => Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => page));

    Future<void> type(WidgetTester tester) =>
        tester.enterText(find.byType(TextField).first, 'Etwas');

    final pages =
        <
          String,
          (
            void Function(BuildContext) open,
            Future<void> Function(WidgetTester) change,
          )
        >{
          'an appointment': ((c) => showEventEditor(c, day: start), type),
          'a medication': (showMedicationEditor, type),
          'a child': (showChildEditor, type),
          'a pregnancy': (showPregnancyEditor, type),
          'a contact': (
            (c) => showContactEditor(
              c,
              existing: const FamilyContact(
                id: 'c1',
                name: 'Oma',
                birthday: Birthday(5, 14),
              ),
            ),
            type,
          ),
          'a recipe': (showRecipeEditor, type),
          'a place': ((c) => page(c, const PlaceEditor()), type),
          'a care access': ((c) => page(c, const CareSetupScreen()), type),
          'a letter': ((c) => page(c, const EventImportScreen()), type),
          'a document': (
            (c) => page(
              c,
              const DocumentEditor(
                existing: FamilyDocument(
                  id: 'd1',
                  title: 'Vertrag',
                  category: DocumentCategory.other,
                  file: null,
                ),
              ),
            ),
            type,
          ),
          'a bank statement': (
            (c) => page(c, BankImportScreen(transactions: [transaction])),
            (tester) => tester.tap(find.byType(Checkbox).first),
          ),
          'the cooking mode with a timer': (
            (c) =>
                page(c, const CookingModeScreen(recipe: recipe, servings: 2)),
            (tester) async {
              await tester.tap(find.text('Weiter'));
              await tester.pump();
              await tester.pump(const Duration(milliseconds: 400));
              await tester.tap(find.textContaining('Timer'));
            },
          ),
        };
    for (final MapEntry(key: name, value: (open, change)) in pages.entries) {
      testWidgets(name, (tester) async {
        await run(tester, size: const Size(1000, 1600));
        final home = tester.element(find.byType(HomeScreen));
        final navigator = Navigator.of(home);
        open(home);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        expect(openInputPages(navigator), hasLength(1));
        expect(unsavedInput(navigator), isNull);
        await change(tester);
        await tester.pump();
        expect(unsavedInput(navigator), isNotNull);
        navigator.popUntil((r) => r.isFirst);
        // Closing already: nothing left to ask about.
        expect(unsavedInput(navigator), isNull);
        await tester.pump(const Duration(seconds: 1));
      });
    }

    testWidgets('the limits of the household book', (tester) async {
      await run(tester);
      await tapNotice(tester, const NoticeTarget.section('budget'));
      final navigator = Navigator.of(tester.element(find.byType(BudgetScreen)));
      await tester.tap(find.byIcon(AppIcons.gearSix).last);
      await tester.pumpAndSettle();
      await unsavedAfterTyping(tester, navigator);
    });

    testWidgets('the emergency facts of a child', (tester) async {
      await run(tester);
      engine.saveChild(
        Child(id: 'k1', name: 'Mia', birthDate: DateTime(2024, 5, 14)),
      );
      final home = tester.element(find.byType(HomeScreen));
      final navigator = Navigator.of(home);
      page(home, const EmergencyScreen(childId: 'k1'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(FilledButton).first);
      await tester.pumpAndSettle();
      await unsavedAfterTyping(tester, navigator);
    });

    testWidgets('a calendar being connected', (tester) async {
      await run(
        tester,
        api: FamioApiClient(
          'localhost:1',
          httpClient: MockClient(
            (request) async => request.url.path == '/api/calendar/caldav'
                ? http.Response('{"accounts":[]}', 200)
                : http.Response('Unavailable', 503),
          ),
        ),
      );
      final home = tester.element(find.byType(HomeScreen));
      final navigator = Navigator.of(home);
      page(
        home,
        const Scaffold(
          body: SingleChildScrollView(child: CalDavAccountsSection()),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Kalender verbinden').last);
      await tester.pumpAndSettle();
      await unsavedAfterTyping(tester, navigator);
    });

    testWidgets('a new document, a photo just taken', (tester) async {
      await run(tester);
      final home = tester.element(find.byType(HomeScreen));
      page(
        home,
        const DocumentEditor(
          picked: PickedFile([1, 2, 3], 'Brief.txt', 'text/plain'),
        ),
      );
      await tester.pumpAndSettle();
      expect(unsavedInput(Navigator.of(home)), isNotNull);
    });
  });

  testWidgets('a poll half entered while a notice opens another chat is sent '
      'to its own (#673)', (tester) async {
    await run(tester, size: const Size(390, 844));
    await tapNotice(tester, const NoticeTarget.chat(ChatIds.family));
    await tester.tap(find.byTooltip('Umfrage'));
    await tester.pumpAndSettle();
    final fields = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextField),
    );
    await tester.enterText(fields.at(0), 'Pizza?');
    await tester.enterText(fields.at(1), 'Ja');
    await tester.enterText(fields.at(2), 'Nein');
    await tapNotice(tester, NoticeTarget.chat(ChatIds.direct('m1', 'm2')));
    await tester.tap(find.widgetWithText(FilledButton, 'Senden'));
    await tester.pumpAndSettle();
    expect(engine.chatMessages(ChatIds.family), hasLength(1));
    expect(engine.chatMessages(ChatIds.direct('m1', 'm2')), isEmpty);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
  });
}

class _Page extends StatefulWidget {
  const _Page({required this.unsaved});

  final bool unsaved;

  @override
  State<_Page> createState() => _PageState();
}

class _PageState extends State<_Page> with UnsavedInput {
  @override
  Object? get input => 'text';

  @override
  bool get prefilled => widget.unsaved;

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
