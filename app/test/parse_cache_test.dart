// Entries are parsed once per change of their collection (#602): a
// location report made the start page parse 32,000 entries again, a chat
// message the chat list 96,000. And never stale: right after a write the
// change shows.
import 'package:famio/src/app.dart';
import 'package:famio/src/app_state.dart';
import 'package:famio/src/data/family_data.dart';
import 'package:famio/src/data/memories.dart';
import 'package:famio/src/data/search.dart';
import 'package:famio/src/screens/search_screen.dart';
import 'package:famio_client/famio_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest_all.dart' as zones;

SyncEngine _engine() => SyncEngine(
  store: LocalStore.open(':memory:')
    ..setMeta(
      'members',
      '[{"id":"m1","username":"mama","displayName":"Mama"},'
          '{"id":"m2","username":"papa","displayName":"Papa"}]',
    ),
  api: FamioApiClient('localhost:1'),
  memberId: 'm1',
);

void main() {
  setUpAll(() => initializeDateFormatting('de'));
  setUpAll(zones.initializeTimeZones);

  test('read again only after its own collection changed', () {
    final e = _engine();
    e.saveTask(const Task(id: 't1', title: 'Müll'));
    e.sendChatMessage(ChatIds.family, text: 'Hallo');
    final task = e.tasks.single;
    final message = e.chatMessages(ChatIds.family).single;
    expect(identical(e.tasks.single, task), isTrue);
    expect(identical(e.chatMessages(ChatIds.family).single, message), isTrue);

    // A location report of a phone: nothing else is parsed again.
    e.put(Collections.memberLocations, 'm2', const {'state': 'active'});
    expect(identical(e.tasks.single, task), isTrue);
    expect(identical(e.chatMessages(ChatIds.family).single, message), isTrue);

    // A write shows at once, without waiting for the change to be told.
    e.saveTask(const Task(id: 't1', title: 'Papiermüll'));
    expect(e.tasks.single.title, 'Papiermüll');
    e.deleteTask('t1');
    expect(e.tasks, isEmpty);
  });

  test('the lists handed out are copies', () {
    final e = _engine();
    e.saveTask(const Task(id: 'b', title: 'B'));
    e.saveTask(const Task(id: 'a', title: 'A'));
    e.tasks.clear();
    e.notes.add(const FamilyNote(id: 'x', title: 'x'));
    expect(e.tasks, hasLength(2));
    expect(e.notes, isEmpty);
  });

  test('chats and their unread messages', () {
    final e = _engine();
    final dm = ChatIds.direct('m1', 'm2');
    void receive(String chat, String id, DateTime at) => e.put(
      Collections.chatMessages,
      id,
      ChatMessage(
        id: id,
        chatId: chat,
        authorId: 'm2',
        sentAt: at,
        text: id,
      ).toData(),
    );
    final now = DateTime.now();
    receive(ChatIds.family, 'f2', now.subtract(const Duration(minutes: 1)));
    receive(ChatIds.family, 'f1', now.subtract(const Duration(minutes: 2)));
    receive(dm, 'd1', now.subtract(const Duration(minutes: 3)));
    expect(e.chatMessages(ChatIds.family).map((m) => m.id), ['f1', 'f2']);
    expect(e.lastChatMessage(ChatIds.family)!.id, 'f2');
    expect(e.latestChatMessage!.id, 'f2');
    expect(e.unreadCount(ChatIds.family), 2);
    expect(e.totalUnread, 3);
    e.markChatRead(
      ChatIds.family,
      at: now.subtract(const Duration(seconds: 90)),
    );
    expect(e.unreadCount(ChatIds.family), 1);
    e.sendChatMessage(dm, text: 'Gleich');
    expect(e.unreadCount(dm), 0);
    expect(e.totalUnread, 1);
    expect(e.lastChatMessage(dm)!.text, 'Gleich');
  });

  test('appointments follow the family zone at once', () {
    final e = _engine()..store.setMeta('familyTimeZone', 'Europe/Berlin');
    final start = DateTime.utc(2026, 12, 2, 9);
    e.saveEvent(
      CalendarEvent(
        id: 'e1',
        title: 'Arzt',
        start: start,
        end: start.add(const Duration(hours: 1)),
      ),
    );
    expect(e.events.single.start.hour, 10);
    e.store.setMeta('familyTimeZone', 'America/New_York');
    expect(e.events.single.start.hour, 4);
  });

  test('a failed transaction leaves nothing of it in what is read', () {
    final e = _engine();
    e.saveTask(const Task(id: 't1', title: 'Vorher'));
    expect(
      () => e.store.transaction(() {
        e.store.put(
          SyncRecord(
            collection: Collections.tasks,
            id: 't1',
            data: const Task(id: 't1', title: 'Abgebrochen').toData(),
            updatedAt: e.now + 10,
          ),
          dirty: false,
        );
        // Read during the transaction: what the start page would do.
        expect(e.tasks.single.title, 'Abgebrochen');
        throw StateError('abort');
      }),
      throwsStateError,
    );
    expect(e.tasks.single.title, 'Vorher');
  });

  test('the start page sees new memories right after the write', () {
    final e = _engine();
    final now = DateTime(2026, 10, 26, 9);
    expect(memoriesToday(e, now).isEmpty, isTrue);
    e.saveEvent(
      CalendarEvent(
        id: 'e1',
        title: 'Ostsee',
        start: DateTime(2025, 10, 25),
        end: DateTime(2025, 10, 29),
        allDay: true,
      ),
    );
    expect(memoriesToday(e, now).lines.single.text, 'Ostsee');
  });

  testWidgets('a search on screen ignores location reports', (tester) async {
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final state = AppState();
    await state.init();
    final engine = _engine()
      ..saveTask(const Task(id: 't1', title: 'Fahrrad reparieren'));
    state
      ..me = const FamilyMember(id: 'm1', username: 'mama', displayName: 'Mama')
      ..engine = engine;
    await tester.pumpWidget(FamioApp(state: state));
    await tester.pumpAndSettle();
    Navigator.of(
      tester.element(find.byType(Scaffold).first),
    ).push(MaterialPageRoute<void>(builder: (_) => const SearchScreen()));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'fahrrad');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(find.text('Fahrrad reparieren'), findsOneWidget);
    final runs = debugSearchRuns;

    engine.put(Collections.memberLocations, 'm2', const {'state': 'active'});
    await tester.pumpAndSettle();
    expect(debugSearchRuns, runs);

    engine.saveTask(const Task(id: 't2', title: 'Fahrradschloss kaufen'));
    await tester.pumpAndSettle();
    expect(debugSearchRuns, runs + 1);
    expect(find.text('Fahrradschloss kaufen'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
  });
}
