import 'dart:async';
import 'dart:convert';

import 'package:famio_server/famio_server.dart';
import 'package:famio_server/src/api_exception.dart';
import 'package:famio_server/src/lists/list_provider.dart';
import 'package:famio_server/src/lists/list_sync.dart';
import 'package:famio_server/src/lists/ms_todo.dart';
import 'package:famio_shared/famio_shared.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';
import 'package:timezone/data/latest_all.dart' as tz_data;

/// Another app's list kept in memory; counts the calls Famio makes.
class FakeProvider implements ListProvider {
  FakeProvider({this.kind = 'mstodo', this.oneEntryPerTitle = false});

  @override
  final String kind;
  @override
  final bool oneEntryPerTitle;
  @override
  bool get hasDueDates => !oneEntryPerTitle;
  @override
  bool get hasSteps => !oneEntryPerTitle;
  @override
  Map<String, Object?> get credentials => const {'token': 'x'};

  final entries = <String, RemoteItem>{};
  Future<List<RemoteItem>> Function()? itemsOverride;
  var writes = 0;
  var reads = 0;
  var _next = 0;

  /// The next create arrives there, but its answer does not come back
  /// (like a request that runs into the time limit).
  var loseNextAnswer = false;

  RemoteItem add(
    String title, {
    String note = '',
    bool done = false,
    List<StepDraft> steps = const [],
  }) {
    final id = oneEntryPerTitle ? title : 'r${_next++}';
    return entries[id] = RemoteItem(
      id: id,
      title: title,
      note: note,
      done: done,
      modified: oneEntryPerTitle ? null : DateTime.now(),
      steps: _steps(steps),
    );
  }

  List<RemoteStep> _steps(List<StepDraft> steps) => [
    for (final s in steps)
      RemoteStep(id: 's${_next++}', text: s.text, done: s.done),
  ];

  @override
  Future<List<RemoteList>> lists() async => const [
    RemoteList(id: 'L', name: 'Liste'),
  ];

  @override
  Future<List<RemoteItem>> items(String listId) async {
    reads++;
    return itemsOverride?.call() ?? [...entries.values];
  }

  @override
  Future<RemoteItem> create(String listId, ItemDraft item) async {
    writes++;
    final id = oneEntryPerTitle ? item.title : 'r${_next++}';
    if (loseNextAnswer) {
      loseNextAnswer = false;
      entries[id] = RemoteItem(id: id, title: item.title, note: item.note);
      throw ListProviderException('antwortet nicht rechtzeitig');
    }
    return entries[id] = RemoteItem(
      id: id,
      title: item.title,
      note: item.note,
      done: item.done,
      due: item.due,
      modified: oneEntryPerTitle ? null : DateTime.now(),
      steps: _steps(item.steps),
    );
  }

  @override
  Future<void> update(
    String listId,
    RemoteItem previous,
    ItemDraft item,
  ) async {
    writes++;
    if (oneEntryPerTitle) entries.remove(previous.id);
    final id = oneEntryPerTitle ? item.title : previous.id;
    entries[id] = RemoteItem(
      id: id,
      title: item.title,
      note: item.note,
      done: item.done,
      due: item.due,
      modified: oneEntryPerTitle ? null : DateTime.now(),
      steps: _steps(item.steps),
    );
  }

  @override
  Future<void> delete(String listId, RemoteItem item) async {
    writes++;
    entries.remove(item.id);
  }
}

void main() {
  late FamioServerApp app;
  late String mama;
  late FakeProvider fake;
  late ListSync lists;
  var enabled = true;

  final logLines = <String>[];

  setUp(() {
    logLines.clear();
    app = FamioServerApp.inMemory();
    mama = app.accounts
        .create(
          username: 'mama',
          displayName: 'Mama',
          passwordHash: 'x',
          isAdmin: true,
        )
        .id;
    fake = FakeProvider();
    enabled = true;
    lists = ListSync(
      db: app.db,
      records: app.records,
      timeZone: () => 'Europe/Berlin',
      onChanged: () {},
      enabled: () => enabled,
      providerFor: (_, _) => fake,
      log: logLines.add,
    );
  });

  tearDown(() => app.close());

  String account({
    String id = 'acc',
    String provider = 'mstodo',
    Map<String, Object?> credentials = const {},
  }) {
    app.db.execute(
      'INSERT INTO list_accounts (id, user_id, provider, name, credentials,'
      ' created_at) VALUES (?, ?, ?, ?, ?, 0)',
      [id, mama, provider, 'Test', jsonEncode(credentials)],
    );
    return id;
  }

  /// Like the app: always after the stored version.
  void write(String collection, String id, Map<String, Object?> data) {
    final previous = app.records.get(collection, id)?.updatedAt ?? 0;
    final now = DateTime.now().millisecondsSinceEpoch;
    expect(
      app.records.writeAs(mama, [
        SyncRecord(
          collection: collection,
          id: id,
          data: data,
          updatedAt: now > previous ? now : previous + 1,
        ),
      ]),
      isEmpty,
    );
  }

  void delete(String collection, String id) {
    final r = app.records.get(collection, id)!;
    app.records.writeAs(mama, [
      SyncRecord(
        collection: collection,
        id: id,
        data: const {},
        deleted: true,
        updatedAt: r.updatedAt + 1,
      ),
    ]);
  }

  List<Task> tasks() => [
    for (final r in app.records.all(Collections.tasks)) Task.fromRecord(r),
  ];

  test('first sync brings both sides together, then stays quiet', () async {
    final id = account();
    write(
      Collections.tasks,
      't1',
      Task(id: 't1', title: 'Müll', due: DateTime(2026, 10, 6)).toData(),
    );
    fake.add('Arzt anrufen', note: 'vor 12 Uhr');
    lists.setLinks(id, mama, [
      {'famioList': 'tasks', 'remoteList': 'L', 'remoteName': 'Aufgaben'},
    ]);
    await lists.syncAccount(id);

    expect(fake.entries.values.map((i) => i.title), contains('Müll'));
    expect(
      fake.entries.values.firstWhere((i) => i.title == 'Müll').due,
      DateTime(2026, 10, 6),
    );
    final arzt = tasks().firstWhere((t) => t.title == 'Arzt anrufen');
    expect(arzt.notes, 'vor 12 Uhr');

    expect(
      logLines.single,
      contains('Famio 1, dort 1 Einträge; 1 gesendet, 1 übernommen'),
    );

    final writes = fake.writes;
    await lists.syncAccount(id);
    expect(fake.writes, writes, reason: 'no echo');
    expect(logLines, hasLength(1), reason: 'quiet runs are not logged');
    await lists.syncAccount(id, report: true);
    expect(logLines.last, contains('0 gesendet, 0 übernommen, 0 gelöscht'));
    expect(tasks(), hasLength(2));
    expect(lists.accounts(mama).single['lastError'], isNull);
  });

  test('a provider timeout is bounded and recorded', () async {
    final pending = Completer<List<RemoteItem>>();
    fake.itemsOverride = () => pending.future;
    lists = ListSync(
      db: app.db,
      records: app.records,
      timeZone: () => 'Europe/Berlin',
      onChanged: () {},
      enabled: () => enabled,
      providerFor: (_, _) => fake,
      requestTimeout: const Duration(milliseconds: 10),
      log: logLines.add,
    );
    final id = account();
    lists.setLinks(id, mama, [
      {'famioList': 'tasks', 'remoteList': 'L', 'remoteName': 'Aufgaben'},
    ]);

    await lists.syncAccount(id);

    expect(
      lists.accounts(mama).single['lastError'],
      contains('antwortet nicht rechtzeitig'),
    );
    expect(logLines.single, contains('antwortet nicht rechtzeitig'));
  });

  test('syncAll continues after an unexpected provider failure', () async {
    final broken = FakeProvider()
      ..itemsOverride = () => Future.error(StateError('kaputt'));
    final working = FakeProvider()..add('Weiter synchronisiert');
    lists = ListSync(
      db: app.db,
      records: app.records,
      timeZone: () => 'Europe/Berlin',
      onChanged: () {},
      enabled: () => enabled,
      providerFor: (_, credentials) =>
          credentials['token'] == 'broken' ? broken : working,
      log: logLines.add,
    );
    final badId = account(id: 'bad', credentials: const {'token': 'broken'});
    final goodId = account(id: 'good', credentials: const {'token': 'good'});
    for (final id in [badId, goodId]) {
      lists.setLinks(id, mama, [
        {'famioList': 'tasks', 'remoteList': 'L', 'remoteName': id},
      ]);
    }

    await lists.syncAll();

    expect(broken.reads, 1);
    expect(working.reads, 1);
    expect(
      tasks().map((task) => task.title),
      contains('Weiter synchronisiert'),
    );
    expect(
      lists.accounts(mama).firstWhere((a) => a['id'] == badId)['lastError'],
      contains('Unerwarteter Fehler'),
    );
  });

  test('changes and deletions travel in both directions', () async {
    final id = account();
    write(
      Collections.tasks,
      't1',
      const Task(id: 't1', title: 'Eins').toData(),
    );
    lists.setLinks(id, mama, [
      {'famioList': 'tasks', 'remoteList': 'L'},
    ]);
    await lists.syncAccount(id);
    final remoteId = fake.entries.keys.single;

    // Ticked off there.
    final there = fake.entries[remoteId]!;
    fake.entries[remoteId] = RemoteItem(
      id: remoteId,
      title: there.title,
      done: true,
      modified: DateTime.now().add(const Duration(seconds: 1)),
    );
    await lists.syncAccount(id);
    expect(tasks().single.done, isTrue);
    expect(tasks().single.completedAt, isNotNull);

    // Renamed in Famio.
    write(
      Collections.tasks,
      't1',
      Task.fromRecord(
        app.records.get(Collections.tasks, 't1')!,
      ).copyWith(title: 'Eins (neu)').toData(),
    );
    await lists.syncAccount(id);
    expect(fake.entries[remoteId]!.title, 'Eins (neu)');

    // Deleted in Famio.
    delete(Collections.tasks, 't1');
    await lists.syncAccount(id);
    expect(fake.entries, isEmpty);

    // Deleted there.
    write(
      Collections.tasks,
      't2',
      const Task(id: 't2', title: 'Zwei').toData(),
    );
    await lists.syncAccount(id);
    fake.entries.clear();
    await lists.syncAccount(id);
    expect(app.records.get(Collections.tasks, 't2')!.deleted, isTrue);
  });

  test('a call failing later in a run does not undo a change there', () async {
    final id = account();
    write(
      Collections.tasks,
      't1',
      const Task(id: 't1', title: 'Eins').toData(),
    );
    lists.setLinks(id, mama, [
      {'famioList': 'tasks', 'remoteList': 'L'},
    ]);
    await lists.syncAccount(id);
    final remoteId = fake.entries.keys.single;
    // Ticked off there; a new task here; sending it fails (like a 429).
    fake.entries[remoteId] = RemoteItem(
      id: remoteId,
      title: 'Eins',
      done: true,
      modified: DateTime.now().add(const Duration(seconds: 1)),
    );
    write(
      Collections.tasks,
      't2',
      const Task(id: 't2', title: 'Zwei').toData(),
    );
    fake.loseNextAnswer = true;
    await lists.syncAccount(id);
    expect(lists.accounts(mama).single['lastError'], isNotNull);

    await lists.syncAccount(id);
    expect(fake.entries[remoteId]!.done, isTrue, reason: 'not sent back');
    expect(
      Task.fromRecord(app.records.get(Collections.tasks, 't1')!).done,
      isTrue,
    );
  });

  test('a due date removed there goes here too', () async {
    final id = account();
    write(
      Collections.tasks,
      't1',
      Task(id: 't1', title: 'Eins', due: DateTime(2026, 11, 20)).toData(),
    );
    lists.setLinks(id, mama, [
      {'famioList': 'tasks', 'remoteList': 'L'},
    ]);
    await lists.syncAccount(id);
    final remoteId = fake.entries.keys.single;
    expect(fake.entries[remoteId]!.due, DateTime(2026, 11, 20));
    fake.entries[remoteId] = RemoteItem(
      id: remoteId,
      title: 'Eins',
      modified: DateTime.now().add(const Duration(seconds: 1)),
    );
    await lists.syncAccount(id);
    expect(
      Task.fromRecord(app.records.get(Collections.tasks, 't1')!).due,
      isNull,
    );
  });

  test('Microsoft To Do: due dates in UTC are days in the family zone', () {
    tz_data.initializeTimeZones();
    expect(
      MsTodoProvider.dueDayOf({
        'dateTime': '2026-11-13T23:00:00.0000000',
        'timeZone': 'UTC',
      }, 'Europe/Berlin'),
      DateTime(2026, 11, 14),
    );
    expect(
      MsTodoProvider.dueDayOf({
        'dateTime': '2026-11-14T00:00:00.0000000',
        'timeZone': 'Europe/Berlin',
      }, 'Europe/Berlin'),
      DateTime(2026, 11, 14),
    );
    expect(MsTodoProvider.dueDayOf(null, 'Europe/Berlin'), isNull);
  });

  test('Microsoft To Do: a mailbox in another zone keeps the due day', () {
    tz_data.initializeTimeZones();
    // Midnight of the mailbox, in UTC, for a task due on 14 November.
    for (final (mailbox, dateTime) in [
      ('UTC', '2026-11-14T00:00:00'),
      ('Los Angeles', '2026-11-14T08:00:00'),
      ('Honolulu', '2026-11-14T10:00:00'),
      ('Berlin', '2026-11-13T23:00:00'),
      ('Kolkata', '2026-11-13T18:30:00'),
      ('Tokyo', '2026-11-13T15:00:00'),
      ('Auckland', '2026-11-13T11:00:00'),
    ]) {
      for (final family in [
        'Europe/Berlin',
        'America/Los_Angeles',
        'Asia/Tokyo',
        'Pacific/Auckland',
        'UTC',
      ]) {
        expect(
          MsTodoProvider.dueDayOf({
            'dateTime': '$dateTime.0000000',
            'timeZone': 'UTC',
          }, family),
          DateTime(2026, 11, 14),
          reason: 'mailbox in $mailbox, family in $family',
        );
      }
    }
    // In summer Berlin is two hours ahead; the end of a month.
    expect(
      MsTodoProvider.dueDayOf({
        'dateTime': '2026-07-31T22:00:00.0000000',
        'timeZone': 'UTC',
      }, 'America/New_York'),
      DateTime(2026, 8),
    );
  });

  test('an entry too large for Famio does not stop the list', () async {
    final id = account();
    lists.setLinks(id, mama, [
      {'famioList': 'tasks', 'remoteList': 'L'},
    ]);
    final large = fake.add('Protokoll', note: 'x' * SyncRecord.maxDataBytes);
    fake.add('Milch holen');
    String? error() =>
        app.db.select('SELECT last_error FROM list_accounts').first.columnAt(0)
            as String?;

    await lists.syncAccount(id);
    expect([for (final t in tasks()) t.title], ['Milch holen']);
    expect(error(), contains('„Protokoll“ ist zu groß für Famio'));
    // Not taken for deleted here either.
    expect(fake.entries.keys, contains(large.id));

    // Later runs go on: a change there arrives, once.
    fake.add('Brot holen');
    await lists.syncAccount(id);
    await lists.syncAccount(id);
    expect([
      for (final t in tasks()) t.title,
    ], unorderedEquals(['Milch holen', 'Brot holen']));

    // A linked one that grows too large keeps what Famio had.
    final milk = fake.entries.values.firstWhere(
      (e) => e.title == 'Milch holen',
    );
    fake.entries[milk.id] = RemoteItem(
      id: milk.id,
      title: 'M' * SyncRecord.maxDataBytes,
      modified: DateTime.now().add(const Duration(seconds: 5)),
    );
    await lists.syncAccount(id);
    expect([for (final t in tasks()) t.title], contains('Milch holen'));
    expect(error(), startsWith('2 Einträge sind zu groß für Famio'));
    expect(error()!.length, lessThan(200));

    // Shortened there: comes over, and the message goes.
    fake.entries
      ..[large.id] = RemoteItem(id: large.id, title: 'Protokoll', note: 'kurz')
      ..[milk.id] = RemoteItem(
        id: milk.id,
        title: 'Milch und Eier holen',
        modified: DateTime.now().add(const Duration(seconds: 10)),
      );
    await lists.syncAccount(id);
    expect([
      for (final t in tasks()) t.title,
    ], unorderedEquals(['Milch und Eier holen', 'Brot holen', 'Protokoll']));
    expect(error(), isNull);
  });

  test('Microsoft To Do: a busy sign-in service is no sign-out', () async {
    Future<ListProviderException> refreshAnswering(int status) async {
      final provider = MsTodoProvider(
        MockClient((_) async => http.Response('{}', status)),
        const {'clientId': 'c', 'refresh': 'r', 'expires': 0},
        timeZone: 'Europe/Berlin',
      );
      try {
        await provider.lists();
      } on ListProviderException catch (e) {
        return e;
      }
      fail('no error');
    }

    expect((await refreshAnswering(429)).signedOut, isFalse);
    expect((await refreshAnswering(503)).signedOut, isFalse);
    expect((await refreshAnswering(400)).signedOut, isTrue);
  });

  test('a member\'s connections end after the run in progress', () async {
    final id = account();
    lists.setLinks(id, mama, [
      {'famioList': 'tasks', 'remoteList': 'L'},
    ]);
    final pending = Completer<List<RemoteItem>>();
    fake.itemsOverride = () => pending.future;
    final run = lists.syncAccount(id);
    var ended = false;
    final disconnected = lists.disconnectMember(mama).then((_) => ended = true);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(ended, isFalse, reason: 'waits for the run');
    expect(lists.accounts(mama), isNotEmpty);
    pending.complete(const []);
    await run;
    await disconnected;
    expect(lists.accounts(mama), isEmpty);
  });

  test('the steps of a task travel in both directions', () async {
    final id = account();
    write(
      Collections.tasks,
      'koffer',
      const Task(
        id: 'koffer',
        title: 'Koffer packen',
        checklist: [
          TaskStep(id: 'a', text: 'Pässe'),
          TaskStep(id: 'b', text: 'Ladekabel', done: true),
        ],
      ).toData(),
    );
    fake.add(
      'Garten',
      steps: [(text: 'Rasen mähen', done: false), (text: 'Hecke', done: true)],
    );
    lists.setLinks(id, mama, [
      {'famioList': 'tasks', 'remoteList': 'L'},
    ]);
    await lists.syncAccount(id);

    final there = fake.entries.values.firstWhere(
      (e) => e.title == 'Koffer packen',
    );
    expect(
      [for (final s in there.steps) (s.text, s.done)],
      [('Pässe', false), ('Ladekabel', true)],
    );
    final garden = tasks().firstWhere((t) => t.title == 'Garten');
    expect(
      [for (final s in garden.checklist) (s.text, s.done)],
      [('Rasen mähen', false), ('Hecke', true)],
    );

    // Ticked off there: Famio keeps the step's id.
    fake.entries[there.id] = RemoteItem(
      id: there.id,
      title: there.title,
      modified: DateTime.now().add(const Duration(seconds: 1)),
      steps: [
        RemoteStep(id: 'x', text: 'Pässe', done: true),
        ...there.steps.skip(1),
        const RemoteStep(id: 'y', text: 'Sonnencreme'),
      ],
    );
    await lists.syncAccount(id);
    final suitcase = tasks().firstWhere((t) => t.id == 'koffer');
    expect(
      [for (final s in suitcase.checklist) (s.text, s.done)],
      [('Pässe', true), ('Ladekabel', true), ('Sonnencreme', false)],
    );
    expect(suitcase.checklist.map((s) => s.id).take(2), ['a', 'b']);

    // A step removed in Famio goes there too; nothing else is sent again.
    write(
      Collections.tasks,
      'koffer',
      Task.fromRecord(
        app.records.get(Collections.tasks, 'koffer')!,
      ).copyWith(checklist: suitcase.checklist.take(2).toList()).toData(),
    );
    final writes = fake.writes;
    await lists.syncAccount(id);
    expect(fake.writes, writes + 1);
    expect(fake.entries[there.id]!.steps.map((s) => s.text), [
      'Pässe',
      'Ladekabel',
    ]);
    await lists.syncAccount(id);
    expect(fake.writes, writes + 1);
  });

  test('when both sides changed, the newer change wins', () async {
    final id = account();
    write(Collections.tasks, 't1', const Task(id: 't1', title: 'Alt').toData());
    lists.setLinks(id, mama, [
      {'famioList': 'tasks', 'remoteList': 'L'},
    ]);
    await lists.syncAccount(id);
    final remoteId = fake.entries.keys.single;

    write(
      Collections.tasks,
      't1',
      const Task(id: 't1', title: 'Famio').toData(),
    );
    fake.entries[remoteId] = RemoteItem(
      id: remoteId,
      title: 'Dort, später',
      modified: DateTime.now().add(const Duration(minutes: 1)),
    );
    await lists.syncAccount(id);
    expect(tasks().single.title, 'Dort, später');

    fake.entries[remoteId] = RemoteItem(
      id: remoteId,
      title: 'Dort, früher',
      modified: DateTime.now().subtract(const Duration(minutes: 1)),
    );
    write(
      Collections.tasks,
      't1',
      const Task(id: 't1', title: 'Famio, später').toData(),
    );
    await lists.syncAccount(id);
    expect(tasks().single.title, 'Famio, später');
    expect(fake.entries[remoteId]!.title, 'Famio, später');
  });

  test('an answer lost in time does not create the entry twice', () async {
    final id = account();
    lists.setLinks(id, mama, [
      {'famioList': 'tasks', 'remoteList': 'L'},
    ]);
    write(
      Collections.tasks,
      't1',
      const Task(id: 't1', title: 'Steuer machen', notes: 'Belege').toData(),
    );
    fake.loseNextAnswer = true;
    await lists.syncAccount(id);
    expect(fake.entries, hasLength(1));
    // The next run finds it there instead of creating it again.
    await lists.syncAccount(id);
    await lists.syncAccount(id);
    expect(fake.entries, hasLength(1));
    expect(app.records.all(Collections.tasks), hasLength(1));
  });

  test('Bring!: one shopping list, same names are paired', () async {
    fake = FakeProvider(kind: 'bring', oneEntryPerTitle: true);
    final id = account(provider: 'bring');
    write(Collections.shoppingLists, 'l1', {'name': 'Einkauf'});
    write(Collections.shoppingLists, 'l2', {'name': 'Drogerie'});
    write(
      Collections.shoppingItems,
      'milch',
      const ShoppingItem(
        id: 'milch',
        listId: 'l1',
        name: 'Milch',
        quantity: '2 l',
      ).toData(),
    );
    write(
      Collections.shoppingItems,
      'seife',
      const ShoppingItem(id: 'seife', listId: 'l2', name: 'Seife').toData(),
    );
    fake.add('Milch', note: '1 l');
    fake.add('Brot');

    expect(
      () => lists.setLinks(id, mama, [
        {'famioList': 'tasks', 'remoteList': 'L'},
      ]),
      throwsA(isA<ApiException>()),
    );
    lists.setLinks(id, mama, [
      {'famioList': 'l1', 'remoteList': 'L'},
    ]);
    await lists.syncAccount(id);

    // One Milch, with Famio's quantity; Brot came over; Seife stays out.
    expect(fake.entries.keys, unorderedEquals(['Milch', 'Brot']));
    expect(fake.entries['Milch']!.note, '2 l');
    final items = [
      for (final r in app.records.all(Collections.shoppingItems))
        ShoppingItem.fromRecord(r),
    ];
    expect(items.where((i) => i.name == 'Milch'), hasLength(1));
    expect(items.firstWhere((i) => i.name == 'Brot').listId, 'l1');

    // Ticked off in Famio: moves to "recently" there.
    write(
      Collections.shoppingItems,
      'milch',
      const ShoppingItem(
        id: 'milch',
        listId: 'l1',
        name: 'Milch',
        quantity: '2 l',
        checked: true,
      ).toData(),
    );
    await lists.syncAccount(id);
    expect(fake.entries['Milch']!.done, isTrue);
  });

  test(
    'Bring!: added again in Famio while ticked off stays one entry',
    () async {
      fake = FakeProvider(kind: 'bring', oneEntryPerTitle: true);
      final id = account(provider: 'bring');
      write(Collections.shoppingLists, 'l1', {'name': 'Einkauf'});
      lists.setLinks(id, mama, [
        {'famioList': 'l1', 'remoteList': 'L'},
      ]);
      void item(String itemId, {bool checked = false}) => write(
        Collections.shoppingItems,
        itemId,
        ShoppingItem(
          id: itemId,
          listId: 'l1',
          name: 'Eier',
          quantity: '10',
          checked: checked,
        ).toData(),
      );
      List<ShoppingItem> eggs() => [
        for (final r in app.records.all(Collections.shoppingItems))
          if (ShoppingItem.fromRecord(r) case final i when i.name == 'Eier') i,
      ];

      item('eier1');
      await lists.syncAccount(id);
      item('eier1', checked: true);
      await lists.syncAccount(id);
      expect(fake.entries['Eier']!.done, isTrue);

      // An app before 2.0.16 adds Eier again instead of reopening the entry.
      item('eier2');
      await lists.syncAccount(id);
      await lists.syncAccount(id);
      expect([for (final e in eggs()) (e.id, e.checked)], [('eier2', false)]);
      expect(fake.entries['Eier']!.done, isFalse);
      expect(logLines.last, contains('1 doppelte zusammengeführt'));

      // Once more while it is still open: still one.
      item('eier3');
      await lists.syncAccount(id);
      expect([for (final e in eggs()) e.id], ['eier2']);
    },
  );

  test('Bring!: entries already doubled here become one', () async {
    fake = FakeProvider(kind: 'bring', oneEntryPerTitle: true);
    final id = account(provider: 'bring');
    write(Collections.shoppingLists, 'l1', {'name': 'Einkauf'});
    lists.setLinks(id, mama, [
      {'famioList': 'l1', 'remoteList': 'L'},
    ]);
    for (final itemId in ['a', 'b', 'c']) {
      write(
        Collections.shoppingItems,
        itemId,
        ShoppingItem(id: itemId, listId: 'l1', name: 'Eier').toData(),
      );
    }
    fake.add('Eier');
    // As versions before 2.0.16 left them: three entries, one there.
    for (final itemId in ['a', 'b', 'c']) {
      app.db.execute(
        "INSERT INTO list_items (account_id, famio_list, item_id, remote_id,"
        " hash) VALUES (?, 'l1', ?, 'Eier', '')",
        [id, itemId],
      );
    }
    await lists.syncAccount(id);
    final left = [
      for (final r in app.records.all(Collections.shoppingItems)) r.id,
    ];
    expect(left, hasLength(1));
    expect(fake.entries.keys, ['Eier']);
    expect(app.db.select('SELECT count(*) AS n FROM list_items').first['n'], 1);
  });

  // Either of the doubled entries may be the newer one, which stays.
  for (final written in [
    ['a', 'b', 'neu'],
    ['b', 'a', 'neu'],
  ]) {
    test('Bring!: doubled entries (${written[1]} newer) and a new one of the '
        'name become one', () async {
      fake = FakeProvider(kind: 'bring', oneEntryPerTitle: true);
      final id = account(provider: 'bring');
      write(Collections.shoppingLists, 'l1', {'name': 'Einkauf'});
      lists.setLinks(id, mama, [
        {'famioList': 'l1', 'remoteList': 'L'},
      ]);
      for (final itemId in written) {
        write(
          Collections.shoppingItems,
          itemId,
          ShoppingItem(id: itemId, listId: 'l1', name: 'Eier').toData(),
        );
        await Future<void>.delayed(const Duration(milliseconds: 3));
      }
      fake.add('Eier');
      // Two linked to the one there, a third just added in Famio.
      for (final itemId in ['a', 'b']) {
        app.db.execute(
          "INSERT INTO list_items (account_id, famio_list, item_id, remote_id,"
          " hash) VALUES (?, 'l1', ?, 'Eier', '')",
          [id, itemId],
        );
      }
      // One run is enough: no "Eier" twice until the next one.
      await lists.syncAccount(id);
      expect(app.records.all(Collections.shoppingItems), hasLength(1));
      expect(fake.entries.keys, ['Eier']);
      expect(
        app.db.select('SELECT count(*) AS n FROM list_items').first['n'],
        1,
      );
    });
  }

  test('done entries new on one side are not copied over', () async {
    fake = FakeProvider(kind: 'bring', oneEntryPerTitle: true);
    final id = account(provider: 'bring');
    write(Collections.shoppingLists, 'l1', {'name': 'Einkauf'});
    void item(String id, String name, {bool checked = false}) => write(
      Collections.shoppingItems,
      id,
      ShoppingItem(id: id, listId: 'l1', name: name, checked: checked).toData(),
    );
    item('alt', 'Kaffee', checked: true);
    item('butter', 'Butter', checked: true);
    item('eier', 'Eier');
    fake.add('Mehl', done: true);
    fake.add('Butter');
    fake.add('Eier', done: true);
    fake.add('Brot');
    lists.setLinks(id, mama, [
      {'famioList': 'l1', 'remoteList': 'L'},
    ]);
    await lists.syncAccount(id);

    final items = {
      for (final r in app.records.all(Collections.shoppingItems))
        ShoppingItem.fromRecord(r).name: ShoppingItem.fromRecord(r),
    };
    // Bought long ago there (Mehl) stays out of Famio, ticked off here
    // (Kaffee) stays out of Bring!.
    expect(items.keys, unorderedEquals(['Kaffee', 'Butter', 'Eier', 'Brot']));
    expect(
      fake.entries.keys,
      unorderedEquals(['Mehl', 'Butter', 'Eier', 'Brot']),
    );
    // Still needed on one side wins over bought on the other.
    expect(items['Butter']!.checked, isFalse);
    expect(items['Butter']!.id, 'butter');
    expect(fake.entries['Eier']!.done, isFalse);
    expect(fake.entries['Butter']!.done, isFalse);

    // Unticked later, an entry travels as usual.
    item('alt', 'Kaffee');
    await lists.syncAccount(id);
    expect(fake.entries['Kaffee']!.done, isFalse);
    final writes = fake.writes;
    await lists.syncAccount(id);
    expect(fake.writes, writes, reason: 'no echo');
  });

  test('switched off by the family: nothing happens', () async {
    final id = account();
    write(
      Collections.tasks,
      't1',
      const Task(id: 't1', title: 'Eins').toData(),
    );
    lists.setLinks(id, mama, [
      {'famioList': 'tasks', 'remoteList': 'L'},
    ]);
    enabled = false;
    await lists.syncAccount(id);
    expect(fake.entries, isEmpty);
    expect(
      () => lists.setLinks(id, mama, const []),
      throwsA(isA<ApiException>()),
    );
  });

  group('over the API with the real providers', () {
    late FamioServerApp server;
    late Handler handler;
    late String token;
    final bring = <String, Map<String, String>>{};
    final graph = <String, Map<String, Object?>>{};
    var graphPolls = 0;

    Future<Response> call(String method, String path, [Object? body]) async =>
        handler(
          Request(
            method,
            Uri.parse('http://famio.test/$path'),
            headers: {
              'authorization': 'Bearer $token',
              'content-type': 'application/json',
            },
            body: body == null ? null : jsonEncode(body),
          ),
        );

    setUp(() async {
      bring
        ..clear()
        ..['Brot'] = {'specification': '', 'list': 'purchase'};
      graph.clear();
      graphPolls = 0;
      final client = MockClient((request) async {
        final url = request.url;
        http.Response json(Object body, [int status = 200]) => http.Response(
          jsonEncode(body),
          status,
          headers: {'content-type': 'application/json'},
        );
        if (url.host == 'api.getbring.com') {
          expect(request.headers['X-BRING-API-KEY'], isNotEmpty);
          final path = url.path;
          if (path.endsWith('/bringauth')) {
            final form = Uri.splitQueryString(request.body);
            if (form['password'] != 'richtig') return json({}, 401);
            return json({
              'uuid': 'user-1',
              'access_token': 'tok',
              'refresh_token': 'ref',
              'expires_in': 3600,
            });
          }
          expect(request.headers['Authorization'], 'Bearer tok');
          if (path.endsWith('/bringusers/user-1/lists')) {
            return json({
              'lists': [
                {'listUuid': 'B1', 'name': 'Zuhause'},
              ],
            });
          }
          if (path.endsWith('/bringlists/B1') && request.method == 'GET') {
            List<Map<String, String>> of(String list) => [
              for (final e in bring.entries)
                if (e.value['list'] == list)
                  {'itemId': e.key, 'specification': e.value['specification']!},
            ];
            return json({
              'items': {'purchase': of('purchase'), 'recently': of('recently')},
            });
          }
          if (path.endsWith('/bringlists/B1/items')) {
            final changes =
                (jsonDecode(request.body) as Map)['changes'] as List;
            for (final c in changes.cast<Map>()) {
              final name = c['itemId'] as String;
              switch (c['operation']) {
                case 'REMOVE':
                  bring.remove(name);
                case 'TO_PURCHASE':
                  bring[name] = {
                    'specification': c['spec'],
                    'list': 'purchase',
                  };
                case 'TO_RECENTLY':
                  bring[name] = {
                    'specification': c['spec'],
                    'list': 'recently',
                  };
              }
            }
            return http.Response('', 204);
          }
        }
        if (url.host == 'login.microsoftonline.com') {
          final form = Uri.splitQueryString(request.body);
          if (url.path.endsWith('/devicecode')) {
            expect(form['scope'], contains('Tasks.ReadWrite'));
            return json({
              'device_code': 'dev',
              'user_code': 'ABCD-1234',
              'verification_uri': 'https://microsoft.com/devicelogin',
              'expires_in': 900,
              'interval': 5,
            });
          }
          if (form['grant_type']!.endsWith('device_code')) {
            if (graphPolls++ == 0) {
              return json({'error': 'authorization_pending'}, 400);
            }
            return json({
              'access_token': 'ms',
              'refresh_token': 'msref',
              'expires_in': 3600,
            });
          }
        }
        if (url.host == 'graph.microsoft.com') {
          expect(request.headers['authorization'], 'Bearer ms');
          final path = url.path.replaceFirst('/v1.0/', '');
          if (path == 'me/todo/lists') {
            return json({
              'value': [
                {'id': 'M1', 'displayName': 'Aufgaben'},
              ],
            });
          }
          final steps = RegExp(
            r'^me/todo/lists/M1/tasks/([^/]+)/checklistItems(?:/([^/]+))?$',
          ).firstMatch(path);
          if (steps != null) {
            final items = ((graph[steps[1]]!['checklistItems'] as List?) ?? [])
                .cast<Map<String, Object?>>()
                .toList();
            graph[steps[1]]!['checklistItems'] = items;
            switch (request.method) {
              case 'POST':
                final body = (jsonDecode(request.body) as Map)
                    .cast<String, Object?>();
                items.add({'id': 'c${items.length}', ...body});
                return json(items.last, 201);
              case 'PATCH':
                items
                    .firstWhere((i) => i['id'] == steps[2])
                    .addAll((jsonDecode(request.body) as Map).cast());
                return json({});
              case 'DELETE':
                items.removeWhere((i) => i['id'] == steps[2]);
                return http.Response('', 204);
            }
          }
          if (path == 'me/todo/lists/M1/tasks' && request.method == 'GET') {
            expect(
              url.queryParameters[r'$expand'] ?? 'checklistItems',
              'checklistItems',
            );
            // Two pages, as Graph sends long lists.
            final all = graph.entries.toList();
            final page = url.queryParameters[r'$skip'] == '1' ? 1 : 0;
            return json({
              'value': [
                for (final e in page == 0 ? all.take(1) : all.skip(1))
                  {'id': e.key, ...e.value},
              ],
              if (page == 0 && all.length > 1)
                '@odata.nextLink':
                    'https://graph.microsoft.com/v1.0/me/todo/lists/M1/tasks?\$skip=1',
            });
          }
          if (path == 'me/todo/lists/M1/tasks' && request.method == 'POST') {
            final id = 'g${graph.length}';
            final body = (jsonDecode(request.body) as Map)
                .cast<String, Object?>();
            graph[id] = {
              ...body,
              'lastModifiedDateTime': DateTime.now().toUtc().toIso8601String(),
            };
            return json({'id': id, ...graph[id]!}, 201);
          }
        }
        return http.Response('unexpected ${request.method} $url', 500);
      });
      server = FamioServerApp.inMemory(httpClient: client);
      handler = server.handler;
      final setup = await handler(
        Request(
          'POST',
          Uri.parse('http://famio.test/api/auth/setup'),
          headers: {'content-type': 'application/json'},
          body: jsonEncode({
            'username': 'mama',
            'password': 'tulpe-regal-7',
            'setupCode': server.setupCode,
          }),
        ),
      );
      token =
          (jsonDecode(await setup.readAsString()) as Map)['token'] as String;
    });

    tearDown(() => server.close());

    test('Bring!: sign in, link a list, sync both ways', () async {
      final wrong = await call('POST', 'api/lists/bring', {
        'email': 'mama@example.org',
        'password': 'falsch',
      });
      expect(wrong.statusCode, 400);

      final connected = await call('POST', 'api/lists/bring', {
        'email': 'mama@example.org',
        'password': 'richtig',
      });
      expect(connected.statusCode, 201);
      final account = jsonDecode(await connected.readAsString()) as Map;
      final id = account['id'] as String;
      // Only tokens are kept, never the password.
      final stored =
          server.db
                  .select('SELECT credentials FROM list_accounts')
                  .single['credentials']
              as String;
      expect(stored, isNot(contains('richtig')));

      final remote = await call('GET', 'api/lists/accounts/$id/remote');
      expect(await remote.readAsString(), contains('Zuhause'));

      server.records.writeAs(
        (account.isEmpty ? '' : server.accounts.members().single.id),
        [
          SyncRecord(
            collection: Collections.shoppingLists,
            id: 'l1',
            data: const {'name': 'Einkauf'},
            updatedAt: DateTime.now().millisecondsSinceEpoch,
          ),
          SyncRecord(
            collection: Collections.shoppingItems,
            id: 'milch',
            data: const ShoppingItem(
              id: 'milch',
              listId: 'l1',
              name: 'Milch',
              quantity: '2 l',
            ).toData(),
            updatedAt: DateTime.now().millisecondsSinceEpoch,
          ),
        ],
      );
      final linked = await call('PUT', 'api/lists/accounts/$id/links', {
        'links': [
          {'famioList': 'l1', 'remoteList': 'B1', 'remoteName': 'Zuhause'},
        ],
      });
      expect(linked.statusCode, 200);
      final body = jsonDecode(await linked.readAsString()) as Map;
      expect((body['account'] as Map)['lastError'], isNull);
      expect(bring['Milch'], {'specification': '2 l', 'list': 'purchase'});
      expect(
        server.records
            .all(Collections.shoppingItems)
            .map((r) => r.data['name']),
        contains('Brot'),
      );

      final gone = await call('DELETE', 'api/lists/accounts/$id');
      expect(gone.statusCode, 200);
      expect(server.db.select('SELECT * FROM list_items'), isEmpty);
    });

    test('Microsoft To Do: device code sign-in and paged lists', () async {
      final bad = await call('POST', 'api/lists/microsoft', {
        'clientId': 'keine-id',
      });
      expect(bad.statusCode, 400);

      final start = await call('POST', 'api/lists/microsoft', {
        'clientId': '11111111-2222-3333-4444-555555555555',
      });
      final flow = jsonDecode(await start.readAsString()) as Map;
      expect(flow['userCode'], 'ABCD-1234');

      final pending = await call('POST', 'api/lists/microsoft/poll', {
        'flow': flow['flow'],
      });
      expect(jsonDecode(await pending.readAsString()), {'status': 'pending'});
      final done =
          jsonDecode(
                await (await call('POST', 'api/lists/microsoft/poll', {
                  'flow': flow['flow'],
                })).readAsString(),
              )
              as Map;
      expect(done['status'], 'done');
      final id = (done['account'] as Map)['id'] as String;

      graph['a'] = {
        'title': 'Steuer',
        'status': 'notStarted',
        'checklistItems': [
          {'id': 'x1', 'displayName': 'Belege sammeln', 'isChecked': true},
          {'id': 'x2', 'displayName': 'Elster', 'isChecked': false},
        ],
      };
      graph['b'] = {
        'title': 'Reifen wechseln',
        'status': 'notStarted',
        'dueDateTime': {
          'dateTime': '2026-10-20T00:00:00.0000000',
          'timeZone': 'UTC',
        },
      };
      // Done long ago: stays in Microsoft To Do.
      graph['c'] = {'title': 'Steuer 2025', 'status': 'completed'};
      server.records.writeAs(server.accounts.members().single.id, [
        SyncRecord(
          collection: Collections.tasks,
          id: 't1',
          data: Task(
            id: 't1',
            title: 'Kita-Anmeldung',
            due: DateTime(2026, 11, 2),
            checklist: const [
              TaskStep(id: 's1', text: 'Formular'),
              TaskStep(id: 's2', text: 'Impfpass kopieren', done: true),
            ],
          ).toData(),
          updatedAt: DateTime.now().millisecondsSinceEpoch,
        ),
      ]);
      final linked = await call('PUT', 'api/lists/accounts/$id/links', {
        'links': [
          {'famioList': 'tasks', 'remoteList': 'M1'},
        ],
      });
      expect(
        ((jsonDecode(await linked.readAsString()) as Map)['account']
            as Map)['lastError'],
        isNull,
      );
      graph['b']!['status'] = 'completed';
      await call('POST', 'api/lists/accounts/$id/sync');
      final tasks = [
        for (final r in server.records.all(Collections.tasks))
          Task.fromRecord(r),
      ];
      expect(
        tasks.map((t) => t.title),
        unorderedEquals(['Steuer', 'Reifen wechseln', 'Kita-Anmeldung']),
      );
      final tyres = tasks.firstWhere((t) => t.title == 'Reifen wechseln');
      expect(tyres.done, isTrue);
      expect(tyres.due, DateTime(2026, 10, 20));
      final sent = graph.values.firstWhere(
        (t) => t['title'] == 'Kita-Anmeldung',
      );
      expect((sent['dueDateTime'] as Map)['dateTime'], '2026-11-02T00:00:00');
      expect((sent['dueDateTime'] as Map)['timeZone'], 'Europe/Berlin');
      expect(
        [
          for (final c in sent['checklistItems'] as List)
            ((c as Map)['displayName'], c['isChecked']),
        ],
        [('Formular', false), ('Impfpass kopieren', true)],
      );
      final tax = tasks.firstWhere((t) => t.title == 'Steuer');
      expect(
        [for (final s in tax.checklist) (s.text, s.done)],
        [('Belege sammeln', true), ('Elster', false)],
      );
    });
  });

  test('a linked list that is gone does not keep the others from being '
      'linked (#699)', () async {
    final id = account(provider: 'bring');
    void list(String key) => write(
      Collections.shoppingLists,
      key,
      ShoppingList(id: key, name: key).toData(),
    );
    List<Object?> links() => [
      for (final l in lists.accounts(mama).single['links'] as List)
        (l as Map)['famioList'],
    ];
    Map<String, Object?> link(String famio) => {
      'famioList': famio,
      'remoteList': 'L',
      'remoteName': 'Liste',
    };

    list('alt');
    lists.setLinks(id, mama, [link('alt')]);
    list('neu');
    delete(Collections.shoppingLists, 'alt');
    // As apps send it: the links they were opened with, and the new one.
    lists.setLinks(id, mama, [link('alt'), link('neu')]);
    expect(links(), ['neu']);

    // One that never was linked is still refused, and changes nothing.
    expect(
      () => lists.setLinks(id, mama, [link('neu'), link('erfunden')]),
      throwsA(
        isA<ApiException>().having((e) => e.code, 'code', 'invalid_link'),
      ),
    );
    expect(links(), ['neu']);
  });
}
