import 'dart:async';
import 'dart:convert';

import 'package:famio/src/app.dart';
import 'package:famio/src/app_state.dart';
import 'package:famio/src/data/family_data.dart';
import 'package:famio/src/data/family_extras.dart';
import 'package:famio/src/design/components.dart';
import 'package:famio/src/l10n.dart';
import 'package:famio/src/screens/kiosk_screen.dart';
import 'package:famio/src/screens/pantry_screens.dart';
import 'package:famio/src/screens/inbox_screen.dart';
import 'package:famio/src/screens/settings_screen.dart';
import 'package:famio/src/screens/shopping_screens.dart';
import 'package:famio/src/screens/wishes_screen.dart';
import 'package:famio/src/widgets/account_widgets.dart';
import 'package:famio/src/widgets/files.dart';
import 'package:famio/src/widgets/photo_viewer.dart';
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
    '[{"id":"m1","username":"mama","displayName":"Mama","isAdmin":true},'
    '{"id":"k1","username":"mia","displayName":"Mia","role":"child"},'
    '{"id":"g1","username":"oma","displayName":"Oma","role":"guest"}]';

SyncEngine _engine(String memberId) => SyncEngine(
  store: LocalStore.open(':memory:')..setMeta('members', _members),
  api: FamioApiClient('localhost:1'),
  memberId: memberId,
);

void main() {
  setUpAll(() => initializeDateFormatting('de'));

  group('points', () {
    final today = DateTime(2026, 9, 28);
    final chore = Chore(
      id: 'c1',
      title: 'Tisch decken',
      points: 3,
      memberIds: const ['k1'],
      start: today,
    );

    test('children ask, adults decide', () {
      final kid = _engine('k1');
      kid.completeChore(chore, today, 'k1');
      final entry = kid.choreCompletion(chore, today)!;
      expect(entry.status, PointStatus.pending);
      expect(kid.pointBalance('k1'), 0);

      final mama = _engine('m1')..savePointEntry(entry);
      mama.decidePoints(entry, approve: true);
      expect(mama.pointBalance('k1'), 3);
    });

    test('adults book directly, the wall display asks', () {
      final mama = _engine('m1');
      mama.completeChore(chore, today, 'k1');
      expect(mama.choreCompletion(chore, today)!.status, PointStatus.approved);
      mama.undoChore(chore, today);
      mama.completeChore(chore, today, 'k1', asRequest: true);
      expect(mama.choreCompletion(chore, today)!.status, PointStatus.pending);
    });

    test('finishing a routine earns its points once', () {
      final kid = _engine('k1');
      final routine = Routine(
        id: 'r1',
        title: 'Morgens',
        points: 2,
        steps: const [
          RoutineStep(id: 'a', title: 'Anziehen'),
          RoutineStep(id: 'b', title: 'Zähne'),
        ],
      );
      kid.toggleRoutineStep(routine, today, 'k1', 'a');
      expect(kid.pointsOf('k1'), isEmpty);
      kid.toggleRoutineStep(routine, today, 'k1', 'b');
      expect(kid.pointsOf('k1').single.points, 2);
      expect(kid.pointsOf('k1').single.status, PointStatus.pending);
      // Unticking withdraws the open request.
      kid.toggleRoutineStep(routine, today, 'k1', 'b');
      expect(kid.pointsOf('k1'), isEmpty);
    });

    test('rewards and pocket money', () {
      final mama = _engine('m1')
        ..savePointEntry(
          PointEntry(
            id: 'p',
            memberId: 'k1',
            points: 20,
            title: 'Bonus',
            kind: PointKind.bonus,
            at: today,
          ),
        );
      mama.redeem(
        const Reward(id: 'r', title: 'Eis', emoji: '🍦', cost: 5),
        'k1',
      );
      expect(mama.pointBalance('k1'), 15);
      mama.saveAllowance(
        Allowance(memberId: 'k1', since: today, centsPerPoint: 10),
      );
      mama.convertPoints('k1', 10);
      expect(mama.pointBalance('k1'), 5);
      expect(mama.moneyBalance('k1'), 100);
    });
  });

  test('family inbox sorts newest first', () {
    final engine = _engine('m1')
      ..saveInboxItem(
        InboxItem(id: 'old', title: 'Alt', createdAt: DateTime(2026, 10, 24)),
      )
      ..saveInboxItem(
        InboxItem(id: 'new', title: 'Neu', createdAt: DateTime(2026, 10, 25)),
      );
    expect(engine.inboxItems.map((item) => item.id), ['new', 'old']);
  });

  test('absence delegates tasks only inside its date range', () {
    final engine = _engine('m1')
      ..saveAbsence(
        MemberAbsence(
          id: 'away',
          memberId: 'k1',
          substituteId: 'm1',
          from: DateTime(2026, 10, 25),
          to: DateTime(2026, 10, 27),
        ),
      );
    final task = Task(
      id: 'task',
      title: 'Pflanzen gießen',
      assigneeIds: const ['k1'],
      due: DateTime(2026, 10, 26),
    );

    expect(engine.taskIsAssignedTo(task, 'm1'), isTrue);
    expect(engine.taskIsAssignedTo(task, 'k1'), isFalse);
    expect(
      engine.taskIsAssignedTo(task, 'k1', on: DateTime(2026, 10, 28)),
      isTrue,
    );

    engine.saveAbsence(
      MemberAbsence(
        id: 'away',
        memberId: 'k1',
        from: DateTime(2026, 10, 25),
        to: DateTime(2026, 10, 27),
      ),
    );
    expect(engine.effectiveTaskAssignees(task, task.due!), isEmpty);
  });

  test('a task the substitute may not see stays with the member (#715)', () {
    MemberAbsence away({bool agreed = false}) => MemberAbsence(
      id: 'away',
      memberId: 'm1',
      substituteId: 'k1',
      from: DateTime(2026, 10, 25),
      to: DateTime(2026, 10, 27),
      shareRestricted: agreed,
    );
    Task task(List<String>? audience) => Task(
      id: 'task',
      title: 'Geschenk besorgen',
      assigneeIds: const ['m1'],
      due: DateTime(2026, 10, 26),
      visibleTo: audience,
    );
    List<String> who(SyncEngine engine, List<String>? audience) =>
        engine.effectiveTaskAssignees(task(audience), DateTime(2026, 10, 26));

    final engine = _engine('m1')..saveAbsence(away());
    expect(who(engine, null), ['k1']);
    expect(who(engine, ['m1', 'k1']), ['k1']);
    expect(who(engine, ['m1', 'm2']), ['m1']);
    expect(who(engine, ['m1']), ['m1']);
    engine.saveAbsence(away(agreed: true));
    expect(who(engine, ['m1', 'g1']), ['k1']);
    expect(who(engine, ['m1']), ['m1']);
    // Somebody who is no longer in the family saw it too.
    expect(who(engine, ['m1', 'left']), ['m1']);

    // Nobody agrees for somebody else, and what the note of the server
    // says about a substitute goes back with the task.
    final other = _engine('m2')..saveAbsence(away(agreed: true));
    expect(other.absences.single.shareRestricted, isFalse);
    other.put(Collections.tasks, 'task', {
      ...task(['m1', 'm2', 'k1']).toData(),
      RecordVisibility.substitutesKey: ['k1'],
    });
    expect(
      other.taskData(
        other.tasks.single.copyWith(title: 'Anders'),
      )['substitutes'],
      ['k1'],
    );
  });

  test('lists from templates and back', () {
    final engine = _engine('m1');
    final id = engine.listFromTemplate(builtInTemplates.first);
    final list = engine.shoppingList(id)!;
    expect(list.name, contains('Urlaub'));
    expect(
      engine.shoppingItems(id).length,
      builtInTemplates.first.items.length,
    );
    final template = engine.templateFromList(list);
    expect(engine.listTemplates.single.items.length, template.items.length);
  });

  test('poll votes carry the chat audience', () {
    final engine = _engine('m1');
    engine.sendPoll(
      ChatIds.direct('m1', 'k1'),
      const Poll(
        question: 'Kino?',
        options: [
          PollOption(id: 'o0', text: 'Ja'),
          PollOption(id: 'o1', text: 'Nein'),
        ],
      ),
    );
    final message = engine.chatMessages(ChatIds.direct('m1', 'k1')).single;
    engine.vote(message, ['o0']);
    final vote = engine.records(Collections.pollVotes).single;
    expect(vote.visibleTo, unorderedEquals(['m1', 'k1']));
    expect(engine.pollVotes(message.id).single.optionIds, ['o0']);
    engine.vote(message, []);
    expect(engine.pollVotes(message.id), isEmpty);
  });

  test('medication intakes reduce the stock', () {
    final engine = _engine('m1');
    final m = Medication(
      id: 'med',
      name: 'Saft',
      times: const ['08:00'],
      start: DateTime(2026),
      stock: 10,
      stockAt: DateTime.now().subtract(const Duration(hours: 1)),
      careIds: const ['m1'],
    );
    engine.saveMedication(m);
    engine.recordIntake(m, scheduled: DateTime(2026, 9, 28, 8));
    engine.recordIntake(m, scheduled: DateTime(2026, 9, 29, 8), skipped: true);
    expect(engine.takenSinceCount(m), 1);
    expect(engine.intakeAt(m, DateTime(2026, 9, 28, 8)), isNotNull);
    expect(engine.records(Collections.medicationIntakes).first.visibleTo, [
      'm1',
    ]);
  });

  test('Open Food Facts lookup', () async {
    final client = MockClient((request) async {
      expect(request.url.path, '/api/v2/product/4000417025005.json');
      return http.Response.bytes(
        utf8.encode(
          jsonEncode({
            'status': 1,
            'product': {
              'product_name_de': 'Vollmilch',
              'brands': 'Hof, Andere',
              'quantity': '1 l',
            },
          }),
        ),
        200,
      );
    });
    final p = await lookupProduct('4000417025005', client: client);
    expect(p?.name, 'Vollmilch (1 l)');
    expect(p?.brand, 'Hof');
    expect(await lookupProduct('abc', client: client), isNull);
  });

  Future<SyncEngine> open(
    WidgetTester tester, {
    required String memberId,
    String? section,
  }) async {
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final state = AppState();
    await state.init();
    final engine = _engine(memberId);
    state
      ..me = engine.members.firstWhere((m) => m.id == memberId)
      ..engine = engine;
    await tester.pumpWidget(FamioApp(state: state));
    if (section != null) {
      await tester.tap(find.text(section).first);
      await tester.pumpAndSettle();
    }
    return engine;
  }

  testWidgets('guests see no health, finance or document sections', (
    tester,
  ) async {
    await open(tester, memberId: 'g1');
    await tester.pumpAndSettle();
    expect(find.text('Ämter'), findsWidgets);
    expect(find.text('Dokumente'), findsNothing);
    expect(find.text('Medizin'), findsNothing);
    expect(find.text('Finanzen'), findsNothing);
    expect(find.text('Standort'), findsNothing);
  });

  testWidgets('a child ticks off a chore and waits for the okay', (
    tester,
  ) async {
    final engine = await open(tester, memberId: 'k1', section: 'Ämter');
    engine.saveChore(
      Chore(
        id: 'c1',
        title: 'Blumen gießen',
        emoji: '🪴',
        points: 2,
        memberIds: const ['k1'],
        start: DateTime(2026),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(find.text('Blumen gießen'), findsOneWidget);
    await tester.tap(find.byType(RoundCheck).first);
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('wartet auf Bestätigung'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('on holiday chores rest and the page says so', (tester) async {
    final engine = await open(tester, memberId: 'm1', section: 'Ämter');
    final now = DateTime.now();
    engine
      ..saveChore(
        Chore(
          id: 'c1',
          title: 'Blumen gießen',
          memberIds: const ['k1'],
          start: DateTime(2026),
        ),
      )
      ..saveVacation(
        Vacation(
          id: 'v1',
          from: DateTime(now.year, now.month, now.day - 1),
          to: DateTime(now.year, now.month, now.day + 6),
        ),
      );
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('Urlaub bis'), findsOneWidget);
    expect(find.text('Blumen gießen'), findsNothing);
    expect(engine.routinesFor('k1', now), isEmpty);

    engine.deleteVacation('v1');
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('Urlaub bis'), findsNothing);
    expect(find.text('Blumen gießen'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('the wall display shows the day', (tester) async {
    final engine = await open(tester, memberId: 'm1');
    // Tomorrow: the display hides today's events once they are over, so an
    // event later today would vanish when the test runs late in the evening.
    final tomorrow = DateUtils.addDaysToDate(
      DateUtils.dateOnly(DateTime.now()),
      1,
    );
    engine
      ..saveEvent(
        CalendarEvent(
          id: 'e1',
          title: 'Turnen',
          start: DateTime(tomorrow.year, tomorrow.month, tomorrow.day, 9),
          end: DateTime(tomorrow.year, tomorrow.month, tomorrow.day, 10),
        ),
      )
      ..saveShoppingList(const ShoppingList(id: 'l1', name: 'Einkauf'))
      ..saveShoppingItem(
        const ShoppingItem(id: 'i1', listId: 'l1', name: 'Brot'),
      );
    await tester.pump();
    final context = tester.element(find.byType(Scaffold).first);
    openKiosk(context);
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
    expect(find.text('Turnen'), findsOneWidget);
    expect(find.text('Brot'), findsOneWidget);
    expect(find.text('Ämter & Routinen'), findsOneWidget);
    await tester.tap(find.byTooltip('Wandanzeige beenden'));
    await tester.pumpAndSettle();
  });

  testWidgets('the inbox: always in the header, as a tile when not empty', (
    tester,
  ) async {
    final engine = await open(tester, memberId: 'm1');
    // A phone: the inbox takes the wall display's place up there.
    tester.view.physicalSize = const Size(390, 844);
    await tester.pumpAndSettle();
    expect(find.byTooltip('Wandanzeige'), findsNothing);
    expect(find.text('Familien-Eingang'), findsNothing);
    await tester.tap(find.byTooltip('Familien-Eingang'));
    await tester.pumpAndSettle();
    expect(find.byType(InboxScreen), findsOneWidget);
    Navigator.of(tester.element(find.byType(InboxScreen))).pop();
    await tester.pumpAndSettle();

    engine.saveInboxItem(
      InboxItem(id: 'i1', title: 'Elternbrief', createdAt: DateTime.now()),
    );
    await tester.pumpAndSettle();
    expect(find.text('Familien-Eingang'), findsOneWidget);
    expect(find.text('Elternbrief'), findsOneWidget);

    // Wider screens keep the wall display next to it.
    tester.view.physicalSize = const Size(1400, 1000);
    await tester.pumpAndSettle();
    expect(find.byTooltip('Wandanzeige'), findsOneWidget);
  });

  testWidgets(
    'inbox shopping conversion preserves text by limiting eligible targets',
    (tester) async {
      final engine = await open(tester, memberId: 'm1');
      engine.saveShoppingList(
        const ShoppingList(id: 'list', name: 'Wocheneinkauf'),
      );
      engine.saveInboxItem(
        const InboxItem(
          id: 'in',
          title: 'Milch',
          text: 'https://example.test/product',
        ),
      );
      final context = tester.element(find.byType(Scaffold).first);
      unawaited(
        Navigator.of(
          context,
        ).push(MaterialPageRoute<void>(builder: (_) => const InboxScreen())),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip(tr.inboxFileAs));
      await tester.pumpAndSettle();
      expect(find.text(tr.inboxShoppingItem), findsNothing);
      expect(engine.inboxItems.single.text, 'https://example.test/product');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      engine.saveInboxItem(const InboxItem(id: 'in', title: 'Milch'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip(tr.inboxFileAs));
      await tester.pumpAndSettle();
      await tester.tap(find.text(tr.inboxShoppingItem));
      await tester.pumpAndSettle();
      expect(engine.inboxItems, isEmpty);
      expect(engine.shoppingItems('list').single.name, 'Milch');
    },
  );

  testWidgets('a dialog keeps its fields until it has faded out', (
    tester,
  ) async {
    final engine = await open(tester, memberId: 'm1');
    final context = tester.element(find.byType(Scaffold).first);
    unawaited(
      Navigator.of(
        context,
      ).push(MaterialPageRoute<void>(builder: (_) => const InboxScreen())),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(tr.inboxAdd));
    await tester.pumpAndSettle();
    final title = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextField),
    );
    // The focused field still loses its focus while the dialog closes.
    await tester.enterText(title.first, 'Elternbrief');
    // "Speichern" turns on with the next frame, once something is typed.
    await tester.pump();
    await tester.tap(find.text(tr.commonSave));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(engine.inboxItems.single.title, 'Elternbrief');
  });

  testWidgets('a tip leaves the bottom of the page free', (tester) async {
    await open(tester, memberId: 'm1');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Einkauf').first);
    await tester.pumpAndSettle();
    expect(find.text('Verstanden'), findsOneWidget);
    final page = tester.element(find.text('Was brauchen wir?'));
    expect(TipInset.of(page), greaterThan(60));
    await tester.tap(find.text('Verstanden'));
    await tester.pumpAndSettle();
    expect(TipInset.of(tester.element(find.text('Was brauchen wir?'))), 0);
  });

  testWidgets('light or dark is chosen per device', (tester) async {
    await open(tester, memberId: 'm1');
    await tester.pumpAndSettle();
    final context = tester.element(find.byType(Scaffold).first);
    unawaited(
      Navigator.of(
        context,
      ).push(MaterialPageRoute<void>(builder: (_) => const SettingsScreen())),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Darstellung'), 200);
    await tester.tap(find.text('Wie das System'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Dunkel').last);
    await tester.pumpAndSettle();
    final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect(app.themeMode, ThemeMode.dark);
    expect(
      Theme.of(tester.element(find.text('Darstellung'))).brightness,
      Brightness.dark,
    );
    // Kept for the next start.
    final again = AppState();
    await again.init();
    expect(again.themeMode.value, ThemeMode.dark);
  });

  testWidgets('a shopping list only some see', (tester) async {
    final engine = await open(tester, memberId: 'm1');
    engine.saveShoppingList(const ShoppingList(id: 'l1', name: 'Geschenke'));
    await tester.pumpAndSettle();
    final context = tester.element(find.byType(Scaffold).first);
    unawaited(
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => const ShoppingListScreen(listId: 'l1'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Mehr'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Wer sieht die Liste?'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ich und …'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mia'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();
    expect(engine.shoppingList('l1')!.visibleTo, ['m1', 'k1']);

    // Back for the whole family.
    await tester.tap(find.byTooltip('Mehr'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Wer sieht die Liste?'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ganze Familie'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();
    expect(engine.shoppingList('l1')!.visibleTo, isNull);
    expect(
      engine.store
          .get(Collections.shoppingLists, 'l1')!
          .record
          .data
          .containsKey(SyncRecord.visibilityKey),
      isTrue,
    );
  });

  testWidgets('the start page warns before this iPhone stops opening Famio', (
    tester,
  ) async {
    await open(tester, memberId: 'm1');
    await tester.pumpAndSettle();
    final state = AppScope.read(tester.element(find.byType(Scaffold).first));
    const title = 'Famio läuft auf diesem iPhone bald ab';
    expect(find.text(title), findsNothing);
    state.profileExpires.value = DateTime.now().add(const Duration(days: 8));
    await tester.pumpAndSettle();
    expect(find.text(title), findsNothing);
    state.profileExpires.value = DateTime.now().add(const Duration(days: 2));
    await tester.pumpAndSettle();
    expect(find.text(title), findsOneWidget);
    expect(find.textContaining('an den Mac anschließen'), findsOneWidget);
    state.profileExpires.value = null;
    await tester.pumpAndSettle();
  });

  testWidgets('the device list shows when an iPhone stops opening Famio', (
    tester,
  ) async {
    await open(tester, memberId: 'm1');
    await tester.pumpAndSettle();
    final context = tester.element(find.byType(Scaffold).first);
    unawaited(
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => Scaffold(
            body: DeviceTile(
              session: DeviceSession(
                id: 's',
                device: 'ios (Lenas-iPhone)',
                createdAt: DateTime(2026, 10, 25),
                lastSeen: DateTime(2026, 10, 26),
                profileExpires: DateTime(2026, 11, 1, 18, 29),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Läuft ab: '), findsOneWidget);
  });

  testWidgets('gift ideas for Mia are hidden from her', (tester) async {
    final engine = await open(tester, memberId: 'm1');
    await tester.pumpAndSettle();
    final context = tester.element(find.byType(Scaffold).first);
    unawaited(
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => const WishesScreen(memberId: 'k1'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Geschenkideen'), findsOneWidget);
    await tester.tap(find.byTooltip('Geschenkidee notieren'));
    await tester.pumpAndSettle();
    expect(find.text('Neue Geschenkidee für Mia'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, 'Fahrradhelm');
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();

    final idea = engine.wishes.single;
    expect((idea.ownerId, idea.ideaBy, idea.isIdea), ('k1', 'm1', true));
    expect(engine.store.get(Collections.wishes, idea.id)!.record.visibleTo, [
      'm1',
      'g1',
    ]);
    expect(find.text('Deine Idee'), findsOneWidget);
    expect(find.text('Mia sieht sie nicht.'), findsOneWidget);
    // Not one of Mia's own wishes.
    expect(find.text('Noch keine Wünsche.'), findsOneWidget);
  });

  testWidgets('pictures open in Famio, one after the other', (tester) async {
    await open(tester, memberId: 'm1');
    await tester.pumpAndSettle();
    const a = FileRef(id: 'f1', name: 'a.jpg', mime: 'image/jpeg', size: 1);
    const b = FileRef(id: 'f2', name: 'b.jpg', mime: 'image/jpeg', size: 1);
    const pdf = FileRef(
      id: 'f3',
      name: 'c.pdf',
      mime: 'application/pdf',
      size: 1,
    );
    final context = tester.element(find.byType(Scaffold).first);
    unawaited(openFileRef(context, b, gallery: const [a, pdf, b]));
    await tester.pumpAndSettle();
    // The PDF is no picture; the viewer starts at the tapped one.
    expect(find.text('2 / 2'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(find.text('1 / 2'), findsOneWidget);
    expect(find.byTooltip('Vorheriges Foto'), findsNothing);
    await tester.tap(find.byTooltip('Nächstes Foto'));
    await tester.pumpAndSettle();
    expect(find.text('2 / 2'), findsOneWidget);
    expect(find.byTooltip('Nächstes Foto'), findsNothing);
    expect(find.byTooltip('In anderer App öffnen'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(PhotoViewer), findsNothing);
  });

  testWidgets('the wall display shows family photos when nobody uses it', (
    tester,
  ) async {
    final engine = await open(tester, memberId: 'm1');
    engine.saveDocument(
      FamilyDocument(
        id: 'd1',
        title: 'Urlaub',
        category: DocumentCategory.photos,
        file: const FileRef(
          id: 'f1',
          name: 'strand.jpg',
          mime: 'image/jpeg',
          size: 10,
        ),
        createdAt: DateTime.now(),
      ),
    );
    await tester.pump();
    final context = tester.element(find.byType(Scaffold).first);
    openKiosk(context);
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
    expect(find.byType(PhotoSlideshow), findsNothing);
    expect(find.byTooltip('Keine Fotos zeigen'), findsOneWidget);
    for (var i = 0; i < 9; i++) {
      await tester.pump(const Duration(seconds: 15));
    }
    expect(find.byType(PhotoSlideshow), findsOneWidget);
    expect(find.byKey(const ValueKey('f1')), findsOneWidget);
    // Other photos meanwhile (PhotoVault draws new ones): the slideshow
    // takes them and leaves out the one that is gone.
    engine
      ..saveDocument(
        FamilyDocument(
          id: 'd2',
          title: 'Garten',
          category: DocumentCategory.photos,
          file: const FileRef(
            id: 'f2',
            name: 'garten.jpg',
            mime: 'image/jpeg',
            size: 10,
          ),
          createdAt: DateTime.now(),
        ),
      )
      ..deleteDocument('d1');
    // After the fade.
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('f2')), findsOneWidget);
    expect(find.byKey(const ValueKey('f1')), findsNothing);
    // A touch brings the day back.
    await tester.tapAt(const Offset(200, 200));
    await tester.pump();
    expect(find.byType(PhotoSlideshow), findsNothing);
    await tester.tap(find.byTooltip('Wandanzeige beenden'));
    await tester.pump(const Duration(seconds: 1));
  });
}
