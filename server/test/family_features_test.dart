import 'dart:convert';
import 'dart:io';

import 'package:famio_server/famio_server.dart';
import 'package:famio_server/src/push/push_service.dart';
import 'package:famio_shared/famio_shared.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shelf/shelf_io.dart' as io;
import 'package:test/test.dart';
import 'package:timezone/timezone.dart' as tz;

/// One family member talking to the server.
class _Member {
  _Member(this.base, this.token, this.id);

  final Uri base;
  final String token;
  final String id;
  int rev = 0;

  Future<Map<String, Object?>> call(
    String method,
    String path, [
    Object? body,
  ]) async {
    final request = http.Request(method, base.resolve(path))
      ..headers['authorization'] = 'Bearer $token'
      ..headers['content-type'] = 'application/json';
    if (body != null) request.body = jsonEncode(body);
    final response = await http.Response.fromStream(await request.send());
    final decoded = jsonDecode(response.body);
    return {
      '_status': response.statusCode,
      if (decoded is Map) ...decoded.cast(),
    };
  }

  final seen = <String, SyncRecord>{};

  Future<SyncResponse> sync([List<SyncRecord> changes = const []]) async {
    final response = SyncResponse.fromJson(
      await call(
        'POST',
        'api/sync',
        SyncRequest(since: rev, changes: changes).toJson(),
      ),
    );
    for (final r in [...response.changes, ...response.rejected]) {
      r.deleted
          ? seen.remove('${r.collection}/${r.id}')
          : seen['${r.collection}/${r.id}'] = r;
    }
    rev = response.rev;
    return response;
  }

  Set<String> collections() => {for (final r in seen.values) r.collection};
}

SyncRecord _record(String collection, String id, Map<String, Object?> data) =>
    SyncRecord(
      collection: collection,
      id: id,
      data: data,
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    );

void main() {
  late HttpServer server;
  late FamioServerApp app;
  late Uri base;
  late _Member mama; // admin, adult
  late _Member kind;
  late _Member oma;
  final pushed = <Map<String, Object?>>[];

  Future<_Member> login(String username) async {
    final response = await http.post(
      base.resolve('api/auth/login'),
      headers: {'content-type': 'application/json'},
      body: jsonEncode({
        'username': username,
        'password': 'tulpe-regal-7',
        'device': 'test',
      }),
    );
    final body = jsonDecode(response.body) as Map;
    return _Member(
      base,
      body['token'] as String,
      (body['member'] as Map)['id'] as String,
    );
  }

  Future<_Member> addMember(String username, MemberRole role) async {
    final created = await mama.call('POST', 'api/admin/users', {
      'username': username,
      'displayName': username,
      'password': 'tulpe-regal-7',
      'role': role.name,
    });
    expect(created['role'], role.name);
    return login(username);
  }

  setUp(() async {
    pushed.clear();
    app = FamioServerApp.inMemory(
      httpClient: MockClient((request) async {
        pushed.add({
          'url': request.url.toString(),
          'auth': request.headers['authorization'],
          ...(jsonDecode(request.body) as Map).cast<String, Object?>(),
        });
        return http.Response('{}', 200);
      }),
    );
    server = await io.serve(app.handler, InternetAddress.loopbackIPv4, 0);
    base = Uri.parse('http://localhost:${server.port}/');
    final setup = await http.post(
      base.resolve('api/auth/setup'),
      headers: {'content-type': 'application/json'},
      body: jsonEncode({
        'username': 'mama',
        'password': 'tulpe-regal-7',
        'setupCode': app.setupCode,
      }),
    );
    final body = jsonDecode(setup.body) as Map;
    mama = _Member(
      base,
      body['token'] as String,
      (body['member'] as Map)['id'] as String,
    );
    kind = await addMember('kind', MemberRole.child);
    oma = await addMember('oma', MemberRole.guest);
  });

  tearDown(() async {
    await server.close(force: true);
    await app.close();
  });

  group('guests', () {
    test('receive only calendar, chat, shopping and tasks', () async {
      await mama.sync([
        _record(Collections.documents, 'd1', {'title': 'Pass'}),
        _record(Collections.budgetEntries, 'b1', {'cents': 100}),
        _record(Collections.events, 'e1', {'title': 'Fest'}),
        _record(Collections.shoppingItems, 's1', {'name': 'Milch'}),
      ]);
      await oma.sync();
      expect(oma.collections(), {
        Collections.events,
        Collections.shoppingItems,
      });
    });

    test('may chat and tick off, but not change events', () async {
      await mama.sync([
        _record(Collections.events, 'e1', {'title': 'Fest'}),
      ]);
      await oma.sync();
      final response = await oma.sync([
        _record(Collections.events, 'e1', {'title': 'Geändert'}),
        _record(Collections.documents, 'd2', {'title': 'Neu'}),
        _record(Collections.chatMessages, 'm1', {'text': 'Hallo'}),
      ]);
      // The event is set back, the document removed again.
      expect(oma.seen['events/e1']!.data['title'], 'Fest');
      expect(
        response.rejected.where((r) => r.id == 'd2').single.deleted,
        isTrue,
      );
      await mama.sync();
      expect(mama.seen['events/e1']!.data['title'], 'Fest');
      expect(mama.seen.containsKey('documents/d2'), isFalse);
      expect(mama.seen['chat_messages/m1']!.data['text'], 'Hallo');
    });

    test('have no location sharing and cannot become admin', () async {
      final report = await oma.call('POST', 'api/location/report', {
        'fixes': [],
      });
      expect(report['_status'], 403);
      final promote = await mama.call('PATCH', 'api/admin/users/${oma.id}', {
        'isAdmin': true,
      });
      expect(promote['_status'], 400);
    });
  });

  test('absences reach the family, children may not write them', () async {
    final papa = await addMember('papa', MemberRole.adult);
    final absence = MemberAbsence(
      id: 'a1',
      memberId: mama.id,
      from: DateTime(2026, 11, 2),
      to: DateTime(2026, 11, 6),
      substituteId: papa.id,
    );
    final stored = await mama.sync([
      _record(Collections.absences, 'a1', absence.toData()),
    ]);
    expect(stored.unsupported, isEmpty);
    await papa.sync();
    final seen = papa.seen['${Collections.absences}/a1'];
    expect(seen, isNotNull);
    expect(MemberAbsence.fromRecord(seen!).substituteId, papa.id);
    final byChild = await kind.sync([
      _record(Collections.absences, 'a2', absence.toData()),
    ]);
    expect(byChild.rejected, isNotEmpty);
  });

  test('gift ideas never reach the member they are for', () async {
    final papa = await addMember('papa', MemberRole.adult);
    var clock = DateTime.now().millisecondsSinceEpoch;
    final idea = Wish(
      id: 'idee',
      ownerId: mama.id,
      title: 'Kochkurs',
      ideaBy: papa.id,
    );
    // An app that sends no audience (or one with Mama in it).
    await papa.sync([
      SyncRecord(
        collection: Collections.wishes,
        id: 'idee',
        data: idea.toData([mama.id, papa.id, kind.id]),
        updatedAt: ++clock,
      ),
    ]);
    await mama.sync();
    await kind.sync();
    expect(mama.seen.containsKey('${Collections.wishes}/idee'), isFalse);
    expect(kind.seen.containsKey('${Collections.wishes}/idee'), isTrue);

    // An older app writes it back without knowing ideas: still one.
    final old = {...kind.seen['${Collections.wishes}/idee']!.data}
      ..remove(Wish.ideaByKey)
      ..remove(SyncRecord.visibilityKey);
    await kind.sync([
      SyncRecord(
        collection: Collections.wishes,
        id: 'idee',
        data: {...old, 'title': 'Kochkurs (Italienisch)'},
        updatedAt: ++clock,
      ),
    ]);
    await mama.sync();
    expect(mama.seen.containsKey('${Collections.wishes}/idee'), isFalse);
    final stored = app.records.get(Collections.wishes, 'idee')!;
    expect(stored.data[Wish.ideaByKey], papa.id);
    expect(stored.visibleTo, isNot(contains(mama.id)));
    expect(stored.visibleTo, containsAll([papa.id, kind.id]));
  });

  test('a substitute sees the restricted tasks while standing in', () async {
    final papa = await addMember('papa', MemberRole.adult);
    var clock = DateTime.now().millisecondsSinceEpoch;
    SyncRecord task(List<String> visibleTo) => SyncRecord(
      collection: Collections.tasks,
      id: 'arzt',
      data: Task(
        id: 'arzt',
        title: 'Arzttermin verschieben',
        assigneeIds: [mama.id],
        visibleTo: visibleTo,
      ).toData(),
      updatedAt: ++clock,
    );
    bool papaSees() => papa.seen.containsKey('${Collections.tasks}/arzt');
    await mama.sync([
      task([mama.id, kind.id]),
    ]);
    await papa.sync();
    expect(papaSees(), isFalse);

    final today = DateTime.now();
    final absence = MemberAbsence(
      id: 'weg',
      memberId: mama.id,
      from: today.subtract(const Duration(days: 1)),
      to: today.add(const Duration(days: 2)),
      substituteId: papa.id,
      shareRestricted: true,
    );
    await mama.sync([
      SyncRecord(
        collection: Collections.absences,
        id: 'weg',
        data: absence.toData(),
        updatedAt: ++clock,
      ),
    ]);
    await papa.sync();
    expect(papaSees(), isTrue);

    // Mama's app writes the task back as it has it (with Papa in it).
    await mama.sync();
    final copy = mama.seen['${Collections.tasks}/arzt']!;
    await mama.sync([
      SyncRecord(
        collection: Collections.tasks,
        id: 'arzt',
        data: {...copy.data}..remove(RecordStore.substitutesKey),
        updatedAt: ++clock,
      ),
    ]);
    // Back: the absence is deleted, Papa no longer sees the task.
    await mama.sync([
      SyncRecord(
        collection: Collections.absences,
        id: 'weg',
        data: const {},
        deleted: true,
        updatedAt: ++clock,
      ),
    ]);
    await papa.sync();
    expect(papaSees(), isFalse);
    expect(app.records.get(Collections.tasks, 'arzt')!.visibleTo, [
      mama.id,
      kind.id,
    ]);
  });

  test('overlapping absences: only the substitute the apps show', () async {
    final papa = await addMember('papa', MemberRole.adult);
    final oma = await addMember('omama', MemberRole.adult);
    var clock = DateTime.now().millisecondsSinceEpoch;
    await mama.sync([
      SyncRecord(
        collection: Collections.tasks,
        id: 'arzt',
        data: Task(
          id: 'arzt',
          title: 'Arzttermin verschieben',
          assigneeIds: [mama.id],
          visibleTo: [mama.id, kind.id],
        ).toData(),
        updatedAt: ++clock,
      ),
    ]);
    // Two devices planned the same days offline: a long stay with Papa,
    // a weekend inside it with Oma.
    final today = DateTime.now();
    final long = MemberAbsence(
      id: 'lang',
      memberId: mama.id,
      from: today.subtract(const Duration(days: 5)),
      to: today.add(const Duration(days: 5)),
      substituteId: papa.id,
      shareRestricted: true,
    );
    final weekend = MemberAbsence(
      id: 'wochenende',
      memberId: mama.id,
      from: today.subtract(const Duration(days: 1)),
      to: today.add(const Duration(days: 1)),
      substituteId: oma.id,
      shareRestricted: true,
    );
    await mama.sync([
      for (final a in [long, weekend])
        SyncRecord(
          collection: Collections.absences,
          id: a.id,
          data: a.toData(),
          updatedAt: ++clock,
        ),
    ]);
    await papa.sync();
    await oma.sync();
    expect(absenceFor([long, weekend], mama.id, today), weekend);
    expect(oma.seen.containsKey('${Collections.tasks}/arzt'), isTrue);
    expect(papa.seen.containsKey('${Collections.tasks}/arzt'), isFalse);
    expect(
      app.records.get(Collections.tasks, 'arzt')!.visibleTo,
      unorderedEquals([mama.id, kind.id, oma.id]),
    );
  });

  group('shopping lists', () {
    var clock = DateTime.now().millisecondsSinceEpoch;
    SyncRecord list(ShoppingList l, {bool knowsAudience = true}) => SyncRecord(
      collection: Collections.shoppingLists,
      id: l.id,
      data: {
        ...l.toData(),
      }..removeWhere((k, _) => !knowsAudience && k == SyncRecord.visibilityKey),
      updatedAt: ++clock,
    );
    SyncRecord item(String id, String listId, String name) => SyncRecord(
      collection: Collections.shoppingItems,
      id: id,
      data: ShoppingItem(id: id, listId: listId, name: name).toData(),
      updatedAt: ++clock,
    );
    bool has(_Member m, String collection, String id) =>
        m.seen.containsKey('$collection/$id');
    List<String>? audience(String id) =>
        app.records.get(Collections.shoppingItems, id)!.visibleTo;

    test('items go only to who sees their list', () async {
      final papa = await addMember('papa', MemberRole.adult);
      // Mama keeps a list for the presents to herself and Papa.
      await mama.sync([
        list(
          ShoppingList(
            id: 'geschenke',
            name: 'Geschenke',
            visibleTo: [mama.id, papa.id],
          ),
        ),
        item('lego', 'geschenke', 'Lego'),
      ]);
      expect(audience('lego'), unorderedEquals([mama.id, papa.id]));
      await papa.sync();
      await kind.sync();
      expect(has(papa, Collections.shoppingItems, 'lego'), isTrue);
      expect(has(kind, Collections.shoppingLists, 'geschenke'), isFalse);
      expect(has(kind, Collections.shoppingItems, 'lego'), isFalse);

      // Papa adds one from an app that knows nothing of audiences.
      await papa.sync([item('buch', 'geschenke', 'Buch')]);
      expect(audience('buch'), unorderedEquals([mama.id, papa.id]));
      // The child cannot write into it, not even by its id.
      final tried = await kind.sync([item('spion', 'geschenke', 'Spion')]);
      expect(tried.rejected.single.deleted, isTrue);
      expect(app.records.get(Collections.shoppingItems, 'spion'), isNull);

      // An older app renames the list: it stays private.
      await papa.sync([
        list(
          const ShoppingList(id: 'geschenke', name: 'Weihnachten'),
          knowsAudience: false,
        ),
      ]);
      expect(
        app.records.get(Collections.shoppingLists, 'geschenke')!.visibleTo,
        unorderedEquals([mama.id, papa.id]),
      );

      // For the whole family: the items come along …
      await mama.sync([
        list(const ShoppingList(id: 'geschenke', name: 'Weihnachten')),
      ]);
      expect(audience('lego'), isNull);
      await kind.sync();
      expect(has(kind, Collections.shoppingItems, 'lego'), isTrue);
      expect(has(kind, Collections.shoppingItems, 'buch'), isTrue);

      // … and private again: they leave the child's device.
      await mama.sync([
        list(
          ShoppingList(
            id: 'geschenke',
            name: 'Weihnachten',
            visibleTo: [mama.id],
          ),
        ),
      ]);
      await kind.sync();
      await papa.sync();
      expect(has(kind, Collections.shoppingLists, 'geschenke'), isFalse);
      expect(has(kind, Collections.shoppingItems, 'lego'), isFalse);
      expect(has(papa, Collections.shoppingItems, 'buch'), isFalse);
      expect(audience('buch'), [mama.id]);
    });
  });

  group('tasks', () {
    var clock = DateTime.now().millisecondsSinceEpoch;
    SyncRecord task(Task t, {bool knowsAudience = true}) => SyncRecord(
      collection: Collections.tasks,
      id: t.id,
      data: {
        ...t.toData(),
      }..removeWhere((k, _) => !knowsAudience && k == SyncRecord.visibilityKey),
      updatedAt: ++clock,
    );
    bool has(_Member m, String id) =>
        m.seen.containsKey('${Collections.tasks}/$id');
    List<String>? audience(String id) =>
        app.records.get(Collections.tasks, id)!.visibleTo;

    test('whoever takes care of a task always sees it', () async {
      final papa = await addMember('papa', MemberRole.adult);
      await mama.sync([
        task(
          Task(
            id: 'geschenk',
            title: 'Geschenk besorgen',
            assigneeIds: [kind.id, papa.id],
            visibleTo: [mama.id],
          ),
        ),
      ]);
      expect(
        audience('geschenk'),
        unorderedEquals([mama.id, kind.id, papa.id]),
      );
      await kind.sync();
      await papa.sync();
      final t = Task.fromRecord(kind.seen['${Collections.tasks}/geschenk']!);
      expect(t.assigneeIds, [kind.id, papa.id]);
      expect(t.assigneeId, kind.id);
      expect(has(papa, 'geschenk'), isTrue);
    });

    test('apps before 2.0.3 keep who sees a task', () async {
      final papa = await addMember('papa', MemberRole.adult);
      await mama.sync([
        task(
          Task(
            id: 'feier',
            title: 'Feier planen',
            visibleTo: [mama.id, kind.id],
          ),
        ),
      ]);
      await kind.sync([
        task(
          Task(id: 'feier', title: 'Feier planen', done: true),
          knowsAudience: false,
        ),
      ]);
      expect(audience('feier'), unorderedEquals([mama.id, kind.id]));
      await papa.sync();
      expect(has(papa, 'feier'), isFalse);
      // A current app makes it a family task again.
      await mama.sync([task(Task(id: 'feier', title: 'Feier planen'))]);
      expect(audience('feier'), isNull);
      await papa.sync();
      expect(has(papa, 'feier'), isTrue);
    });

    test('guests only see tasks assigned or shown to them', () async {
      final stored = await app.files.save(
        owner: mama.id,
        name: 'r.jpg',
        mime: 'image/jpeg',
        body: Stream.value([1]),
      );
      await mama.sync([
        task(Task(id: 'muell', title: 'Müll')),
        task(Task(id: 'kuchen', title: 'Kuchen', assigneeIds: [oma.id])),
        task(
          Task(id: 'abholen', title: 'Abholen', visibleTo: [mama.id, oma.id]),
        ),
        task(
          Task(
            id: 'foto',
            title: 'Rahmen',
            photos: [
              FileRef(
                id: stored.id,
                name: 'r.jpg',
                mime: 'image/jpeg',
                size: 1,
              ),
            ],
          ),
        ),
      ]);
      await oma.sync();
      expect(
        [
          for (final k in oma.seen.keys)
            if (k.startsWith('${Collections.tasks}/')) k,
        ],
        unorderedEquals([
          '${Collections.tasks}/kuchen',
          '${Collections.tasks}/abholen',
        ]),
      );
      expect(app.records.referencedFor(stored.id, oma.id), isFalse);
      expect(app.records.referencedFor(stored.id, kind.id), isTrue);

      // No longer hers: the task leaves her device, the family keeps it.
      await mama.sync([task(Task(id: 'kuchen', title: 'Kuchen'))]);
      await oma.sync();
      expect(has(oma, 'kuchen'), isFalse);
      await kind.sync();
      expect(has(kind, 'kuchen'), isTrue);

      // What she writes for the family she keeps seeing.
      await oma.sync([task(Task(id: 'blumen', title: 'Blumen gießen'))]);
      await oma.sync();
      expect(has(oma, 'blumen'), isTrue);
      await kind.sync();
      expect(has(kind, 'blumen'), isTrue);
    });

    test('guests lose the family tasks they saw before 2.0.3', () async {
      await mama.sync([
        task(Task(id: 'muell', title: 'Müll')),
        task(Task(id: 'kuchen', title: 'Kuchen', assigneeIds: [oma.id])),
      ]);
      await oma.sync();
      final before = oma.rev;
      app.db.execute("DELETE FROM settings WHERE key = 'guestTasksRestricted'");
      app.records.restrictGuestTasks();
      final response = SyncResponse.fromJson(
        await oma.call(
          'POST',
          'api/sync',
          SyncRequest(since: before, changes: const []).toJson(),
        ),
      );
      final gone = [
        for (final r in response.changes)
          if (r.deleted) r.id,
      ];
      expect(gone, ['muell']);
      // Once only.
      final rev = app.records.currentRev;
      app.records.restrictGuestTasks();
      expect(app.records.currentRev, rev);
    });

    test('push reaches everyone newly given a task', () async {
      final papa = await addMember('papa', MemberRole.adult);
      for (final (m, topic) in [(kind, 'kind'), (papa, 'papa')]) {
        await m.call('POST', 'api/me/push', {
          'password': 'tulpe-regal-7',
          'url': 'https://push.example/$topic',
          'details': true,
        });
      }
      pushed.clear();
      await mama.sync([
        task(Task(id: 'rasen', title: 'Rasen mähen', assigneeIds: [kind.id])),
      ]);
      await app.push.idle;
      expect([for (final p in pushed) p['topic']], ['kind']);
      pushed.clear();
      await mama.sync([
        task(
          Task(
            id: 'rasen',
            title: 'Rasen mähen',
            assigneeIds: [kind.id, papa.id],
          ),
        ),
      ]);
      await app.push.idle;
      expect([for (final p in pushed) p['topic']], ['papa']);
      expect(pushed.single['message'], 'Rasen mähen');
    });
  });

  group('service accounts', () {
    test('read and write like adults, but never become admin', () async {
      final ha = await addMember('homeassistant', MemberRole.service);
      await mama.sync([
        _record(Collections.notes, 'n1', {'title': 'WLAN', 'text': 'Router'}),
        _record(Collections.documents, 'd1', {'title': 'Pass'}),
      ]);
      await ha.sync([
        _record(Collections.shoppingItems, 's1', {'name': 'Milch'}),
      ]);
      expect(ha.seen.containsKey('notes/n1'), isTrue);
      // Documents are not for service accounts (#507).
      expect(ha.seen.containsKey('documents/d1'), isFalse);
      await mama.sync();
      expect(mama.seen['shopping_items/s1']!.data['name'], 'Milch');
      final promote = await mama.call('PATCH', 'api/admin/users/${ha.id}', {
        'isAdmin': true,
      });
      expect(promote['_status'], 400);
      expect(promote['error'], 'service_admin');
    });

    test('messages from Home Assistant: family chat and direct', () async {
      // What the integration's notify entities write (notify.py).
      final ha = await addMember('homeassistant', MemberRole.service);
      final papa = await addMember('papa', MemberRole.adult);
      for (final (m, topic) in [(mama, 'mama'), (papa, 'papa')]) {
        await m.call('POST', 'api/me/push', {
          'password': 'tulpe-regal-7',
          'url': 'https://push.example/$topic',
          'details': true,
        });
      }
      pushed.clear();
      final dm = ChatIds.direct(ha.id, mama.id);
      final response = await ha.sync([
        _record(Collections.chatMessages, 'w1', {
          'chatId': dm,
          'authorId': ha.id,
          'sentAt': DateTime.now().toUtc().toIso8601String(),
          'text': 'Waschmaschine fertig',
          'attachment': null,
          'visibleTo': [ha.id, mama.id],
        }),
        _record(Collections.chatMessages, 'w2', {
          'chatId': ChatIds.family,
          'authorId': ha.id,
          'sentAt': DateTime.now().toUtc().toIso8601String(),
          'text': 'Haustür offen',
          'attachment': null,
          'visibleTo': null,
        }),
      ]);
      expect(response.rejected, isEmpty);
      await app.push.idle;
      expect(
        [for (final p in pushed) '${p['topic']}: ${p['message']}']..sort(),
        [
          'mama: Haustür offen',
          'mama: Waschmaschine fertig',
          'papa: Haustür offen',
        ],
      );
      await mama.sync();
      await papa.sync();
      expect(mama.seen.containsKey('chat_messages/w1'), isTrue);
      expect(papa.seen.containsKey('chat_messages/w1'), isFalse);
      expect(papa.seen.containsKey('chat_messages/w2'), isTrue);
    });

    test('"Abhaken und Einkauf" ticks off and shops, nothing else', () async {
      final ha = await addMember('homeassistant', MemberRole.service);
      final set = await mama.call('PATCH', 'api/admin/users/${ha.id}', {
        'serviceAccess': 'everyday',
      });
      expect(set['serviceAccess'], 'everyday');
      await mama.sync([
        _record(Collections.tasks, 't1', {'title': 'Müll', 'done': false}),
        _record(Collections.events, 'e1', {'title': 'Fest'}),
      ]);
      await ha.sync();
      final response = await ha.sync([
        _record(Collections.tasks, 't1', {'title': 'Müll', 'done': true}),
        _record(Collections.tasks, 't2', {'title': 'Neu'}),
        _record(Collections.events, 'e1', {'title': 'Geändert'}),
        _record(Collections.shoppingItems, 's1', {'name': 'Milch'}),
      ]);
      expect(response.rejected.map((r) => r.id).toSet(), {'t2', 'e1'});
      await mama.sync();
      expect(mama.seen['tasks/t1']!.data['done'], true);
      expect(mama.seen['events/e1']!.data['title'], 'Fest');
      expect(mama.seen['shopping_items/s1']!.data['name'], 'Milch');
      // Renaming is more than ticking off: only the tick counts, the
      // device gets the task back as it is (#556).
      final rename = await ha.sync([
        _record(Collections.tasks, 't1', {'title': 'Anders', 'done': false}),
      ]);
      expect(
        rename.changes.singleWhere((r) => r.id == 't1').data['title'],
        'Müll',
      );
      await mama.sync();
      expect(mama.seen['tasks/t1']!.data['title'], 'Müll');
      expect(mama.seen['tasks/t1']!.data['done'], false);
    });

    test('"Nur lesen" changes nothing', () async {
      final ha = await addMember('homeassistant', MemberRole.service);
      await mama.call('PATCH', 'api/admin/users/${ha.id}', {
        'serviceAccess': 'readOnly',
      });
      final me = await ha.call('GET', 'api/me');
      expect((me['member'] as Map? ?? me)['serviceAccess'], 'readOnly');
      final response = await ha.sync([
        _record(Collections.shoppingItems, 's1', {'name': 'Milch'}),
      ]);
      expect(response.rejected.single.id, 's1');
      final feed = await ha.call('POST', 'api/calendar/feeds', {});
      expect(feed['_status'], 403);
      expect(feed['error'], 'read_only');
    });
  });

  group('children', () {
    SyncRecord points(
      String id,
      String member, {
      PointStatus status = PointStatus.pending,
      int value = 5,
    }) => _record(
      Collections.pointEntries,
      id,
      PointEntry(
        id: id,
        memberId: member,
        points: value,
        title: 'Zimmer aufgeräumt',
        kind: PointKind.chore,
        at: DateTime.now(),
        status: status,
      ).toData(),
    );

    test('ask for points, adults decide', () async {
      await kind.sync([points('p1', kind.id)]);
      await mama.sync();
      expect(mama.seen['point_entries/p1']!.data['status'], 'pending');

      // Approving themselves or granting points to others is undone.
      final self = await kind.sync([
        points('p1', kind.id, status: PointStatus.approved),
        points('p2', kind.id, status: PointStatus.approved, value: 999),
        points('p3', mama.id),
      ]);
      expect(self.rejected.map((r) => r.id).toSet(), {'p1', 'p2', 'p3'});
      expect(kind.seen['point_entries/p1']!.data['status'], 'pending');
      expect(kind.seen.containsKey('point_entries/p2'), isFalse);

      await mama.sync([points('p1', kind.id, status: PointStatus.approved)]);
      await kind.sync();
      expect(kind.seen['point_entries/p1']!.data['status'], 'approved');

      // Approved points stay, also against deleting.
      await kind.sync([
        SyncRecord(
          collection: Collections.pointEntries,
          id: 'p1',
          data: const {},
          deleted: true,
          updatedAt: DateTime.now().millisecondsSinceEpoch + 1000,
        ),
      ]);
      expect(kind.seen['point_entries/p1']!.data['status'], 'approved');
    });

    test('cannot hide members in "Wo ist wer?", adults can', () async {
      final hide = SyncRecord(
        collection: Collections.locationSettings,
        id: LocationSettings.recordId,
        data: const LocationSettings(hiddenMemberIds: ['x']).toData(),
        updatedAt: DateTime.now().millisecondsSinceEpoch,
      );
      await kind.sync([hide]);
      expect(
        app.records.get(
          Collections.locationSettings,
          LocationSettings.recordId,
        ),
        isNull,
      );
      await mama.sync([hide]);
      await kind.sync();
      expect(
        LocationSettings.fromRecord(
          kind.seen['${Collections.locationSettings}/${LocationSettings.recordId}'],
        ).hiddenMemberIds,
        ['x'],
      );
    });

    test('cannot manage chores, rewards or pocket money', () async {
      final response = await kind.sync([
        _record(Collections.chores, 'c1', {'title': 'Nichts tun'}),
        _record(Collections.rewards, 'r1', {'title': 'Pony', 'cost': 1}),
        _record(Collections.moneyEntries, 'm1', {
          'memberId': kind.id,
          'cents': 100000,
        }),
        // Its own routine it ticks off (a sibling's not, #581).
        _record(Collections.routineRuns, 'rr1', {
          'routineId': 'x',
          'memberId': kind.id,
        }),
      ]);
      expect(response.rejected.map((r) => r.id).toSet(), {'c1', 'r1', 'm1'});
      await mama.sync();
      expect(mama.collections(), {Collections.routineRuns});
    });
  });

  /// Today in the family's zone, as the allowance job counts paydays: on a
  /// machine far east or west of it, the device date can differ.
  DateTime familyToday() {
    final now = tz.TZDateTime.now(app.location);
    return DateTime(now.year, now.month, now.day);
  }

  test('weekly pocket money is booked once per payday', () async {
    final today = familyToday();
    final since = DateTime(today.year, today.month, today.day - 20);
    await mama.sync([
      _record(
        Collections.allowances,
        kind.id,
        Allowance(
          memberId: kind.id,
          weeklyCents: 250,
          payday: today.weekday,
          since: since,
        ).toData(),
      ),
    ]);
    expect(app.allowances.run(), 3); // 2 weeks back and today
    expect(app.allowances.run(), 0);

    await kind.sync();
    final bookings = [
      for (final r in kind.seen.values)
        if (r.collection == Collections.moneyEntries) MoneyEntry.fromRecord(r),
    ];
    expect(bookings.map((b) => b.cents), [250, 250, 250]);

    // A booking an adult removed does not come back.
    await mama.sync();
    await mama.sync([
      SyncRecord(
        collection: Collections.moneyEntries,
        id: bookings.first.id,
        data: const {},
        deleted: true,
        updatedAt: DateTime.now().millisecondsSinceEpoch,
      ),
    ]);
    expect(app.allowances.run(), 0);
  });

  test('another payday, or again after a pause: nothing is paid twice '
      '(#358)', () async {
    final today = familyToday();
    DateTime back(int days) =>
        DateTime(today.year, today.month, today.day - days);
    // As apps before 2.0.78 send it: the first day stays as it was.
    SyncRecord allowance(int cents, DateTime payday) => _record(
      Collections.allowances,
      kind.id,
      Allowance(
        memberId: kind.id,
        weeklyCents: cents,
        payday: payday.weekday,
        since: back(80),
      ).toData(),
    );
    DateTime since() => Allowance.fromRecord(
      app.records.get(Collections.allowances, kind.id)!,
    ).since;
    await mama.sync([allowance(500, back(2))]);
    expect(app.allowances.run(), 8);
    // Another amount: the past stays as it was booked.
    await mama.sync([allowance(600, back(2))]);
    expect(since(), back(80));
    expect(app.allowances.run(), 0);
    // Another day: from now on.
    await mama.sync([allowance(600, back(3))]);
    expect(since(), today);
    expect(app.allowances.run(), 0);
    final next = DateTime(today.year, today.month, today.day + 4, 9);
    expect(app.allowances.run(now: next), 1);
    // Nothing for a while, then again.
    await mama.sync([allowance(0, back(3))]);
    expect(app.allowances.run(), 0);
    await mama.sync([allowance(500, back(3))]);
    expect(since(), today);
    expect(app.allowances.run(), 0);
  });

  test('a holiday with paused pocket money books nothing in it', () async {
    final today = familyToday();
    await mama.sync([
      _record(
        Collections.allowances,
        kind.id,
        Allowance(
          memberId: kind.id,
          weeklyCents: 250,
          payday: today.weekday,
          since: DateTime(today.year, today.month, today.day - 20),
        ).toData(),
      ),
      // Last week's payday falls into the holiday.
      _record(
        Collections.vacations,
        'urlaub',
        Vacation(
          id: 'urlaub',
          from: DateTime(today.year, today.month, today.day - 9),
          to: DateTime(today.year, today.month, today.day - 3),
          allowance: true,
        ).toData(),
      ),
    ]);
    expect(app.allowances.run(), 2); // two weeks back and today, minus one
  });

  test(
    'emergency facts of adults: own only, never to children or guests',
    () async {
      final papa = await addMember('papa', MemberRole.adult);
      final mine = MemberEmergency(
        memberId: mama.id,
        info: const EmergencyInfo(allergies: 'Penicillin', bloodType: 'A+'),
        documents: 'Ordner im Arbeitszimmer',
      );
      final r = await mama.sync([
        _record(Collections.memberEmergency, mama.id, mine.toData()),
        // Not someone else's.
        _record(Collections.memberEmergency, papa.id, mine.toData()),
      ]);
      expect(r.rejected.map((x) => x.id), [papa.id]);

      await papa.sync();
      final seen = papa.seen['${Collections.memberEmergency}/${mama.id}'];
      expect(MemberEmergency.fromRecord(seen!).info.allergies, 'Penicillin');
      await kind.sync();
      await oma.sync();
      expect(kind.collections(), isNot(contains(Collections.memberEmergency)));
      expect(oma.collections(), isNot(contains(Collections.memberEmergency)));
      final childWrite = await kind.sync([
        _record(Collections.memberEmergency, kind.id, mine.toData()),
      ]);
      expect(childWrite.rejected.map((x) => x.id), [kind.id]);
      expect(
        app.records.all(Collections.memberEmergency, visibleToMember: kind.id),
        isEmpty,
      );
    },
  );

  test('children save for their own goals, adults for anyone', () async {
    SyncRecord goal(String id, String memberId) => _record(
      Collections.savingsGoals,
      id,
      SavingsGoal(
        id: id,
        memberId: memberId,
        title: 'Fahrrad',
        targetCents: 12000,
      ).toData(),
    );
    final r = await kind.sync([goal('own', kind.id), goal('mamas', mama.id)]);
    expect(r.rejected.map((x) => x.id), ['mamas']);
    // An adult's goal for the child: the child cannot take it over.
    await mama.sync([goal('given', kind.id), goal('mine', mama.id)]);
    await kind.sync();
    final takeOver = await kind.sync([goal('mine', kind.id)]);
    expect(takeOver.rejected.map((x) => x.id), ['mine']);
    expect(kind.collections(), contains(Collections.savingsGoals));
  });

  test('children cannot declare a holiday', () async {
    final r = await kind.sync([
      _record(
        Collections.vacations,
        'frei',
        Vacation(
          id: 'frei',
          from: DateTime(2026, 11, 1),
          to: DateTime(2026, 11, 30),
        ).toData(),
      ),
    ]);
    expect(r.rejected.map((x) => x.id), ['frei']);
  });

  group('push', () {
    test('rejects bad topic addresses', () async {
      for (final url in [
        'ntfy.sh/x',
        'ftp://ntfy.sh/x',
        'http://ntfy.sh/x',
        'https://127.0.0.1/famio',
        'https://ntfy.sh/',
        'https://u:p@ntfy.sh/x',
      ]) {
        final r = await mama.call('POST', 'api/me/push', {
          'password': 'tulpe-regal-7',
          'url': url,
        });
        expect(r['_status'], 400, reason: url);
      }
    });

    test(
      'chat messages reach the others, without details by default',
      () async {
        final added = await kind.call('POST', 'api/me/push', {
          'password': 'tulpe-regal-7',
          'name': 'Handy',
          'url': 'https://push.example/famio-geheim',
          'token': 'tk_123',
        });
        expect(added['_status'], 201);
        expect(pushed.single['topic'], 'famio-geheim');
        expect(pushed.single['url'], 'https://push.example/');
        expect(pushed.single['auth'], 'Bearer tk_123');
        pushed.clear();

        await mama.sync([
          _record(Collections.chatMessages, 'm1', {
            'chatId': ChatIds.family,
            'authorId': mama.id,
            'text': 'Essen ist fertig',
          }),
        ]);
        await app.push.idle;
        expect(pushed.single['message'], 'Neue Nachricht');
        expect(pushed.single['title'], 'Famio');
        expect(jsonEncode(pushed), isNot(contains('Essen')));

        // With details, and never to the author.
        final targets = await kind.call('GET', 'api/me/push');
        final id = ((targets['targets'] as List).single as Map)['id'];
        await kind.call('DELETE', 'api/me/push/$id');
        await kind.call('POST', 'api/me/push', {
          'password': 'tulpe-regal-7',
          'url': 'https://push.example/famio-geheim',
          'details': true,
        });
        pushed.clear();
        await kind.sync([
          _record(Collections.chatMessages, 'm2', {
            'chatId': ChatIds.family,
            'authorId': kind.id,
            'text': 'Komme gleich',
          }),
        ]);
        await mama.sync([
          _record(Collections.chatMessages, 'm3', {
            'chatId': ChatIds.family,
            'authorId': mama.id,
            'text': 'Beeil dich',
          }),
        ]);
        await app.push.idle;
        expect(pushed.single['message'], 'Beeil dich');
        expect(pushed.single['title'], 'mama · Familie');
      },
    );

    test('the other adults hear of a family export (#509)', () async {
      final papa = await addMember('papa', MemberRole.adult);
      await papa.call('POST', 'api/me/push', {
        'password': 'tulpe-regal-7',
        'url': 'https://push.example/papa',
        'details': true,
      });
      pushed.clear();
      final export = await http.post(
        base.resolve('api/admin/export'),
        headers: {
          'authorization': 'Bearer ${mama.token}',
          'content-type': 'application/json',
        },
        body: jsonEncode({'password': 'tulpe-regal-7'}),
      );
      expect(export.statusCode, 200);
      await app.push.idle;
      expect(pushed.single['topic'], 'papa');
      expect(pushed.single['title'], 'Daten der Familie exportiert');
      expect(pushed.single['message'], contains('mama'));
    });

    test('a sign-in on another device is told to the member', () async {
      await kind.call('POST', 'api/me/push', {
        'password': 'tulpe-regal-7',
        'url': 'https://push.example/kind',
        'details': true,
      });
      pushed.clear();
      final login = await http.post(
        base.resolve('api/auth/login'),
        headers: {'content-type': 'application/json'},
        body: jsonEncode({
          'username': 'kind',
          'password': 'tulpe-regal-7',
          'device': 'Laptop im Büro',
        }),
      );
      expect(login.statusCode, 200);
      await app.push.idle;
      expect(pushed.single['topic'], 'kind');
      expect(pushed.single['title'], 'Neue Anmeldung bei Famio');
      expect(pushed.single['message'], contains('Laptop im Büro'));
      // The first device of a new member is no news.
      pushed.clear();
      await addMember('tante', MemberRole.adult);
      await app.push.idle;
      expect(pushed, isEmpty);
    });

    test('point requests go to the adults', () async {
      await mama.call('POST', 'api/me/push', {
        'password': 'tulpe-regal-7',
        'url': 'https://push.example/eltern',
        'details': true,
      });
      pushed.clear();
      await kind.sync([
        _record(
          Collections.pointEntries,
          'p1',
          PointEntry(
            id: 'p1',
            memberId: kind.id,
            points: 3,
            title: 'Müll rausgebracht',
            kind: PointKind.chore,
            at: DateTime.now(),
            status: PointStatus.pending,
          ).toData(),
        ),
      ]);
      await app.push.idle;
      expect(pushed.single['message'], 'kind: Müll rausgebracht erledigt (+3)');
    });

    test('an adult\'s chore ticked off on the wall: nothing to confirm '
        '(#726)', () async {
      final wall = await addMember('wand', MemberRole.service);
      await mama.call('POST', 'api/me/push', {
        'password': 'tulpe-regal-7',
        'url': 'https://push.example/eltern',
        'details': true,
      });
      pushed.clear();
      SyncRecord asked(String id, String member) => _record(
        Collections.pointEntries,
        id,
        PointEntry(
          id: id,
          memberId: member,
          points: 0,
          title: 'Steuer',
          kind: PointKind.chore,
          at: DateTime.now(),
          status: PointStatus.pending,
        ).toData(),
      );
      await wall.sync([asked('p1', mama.id)]);
      await app.push.idle;
      expect(pushed, isEmpty);
      // A child's is for the adults to look at, with or without points.
      await wall.sync([asked('p2', kind.id)]);
      await app.push.idle;
      expect(pushed.single['message'], 'kind: Steuer erledigt (+0)');
    });
  });

  group('emergency button', () {
    test(
      'a child raises an alarm the adults hear, also in quiet time',
      () async {
        // Mama sleeps: quiet hours around the clock.
        final now = tz.TZDateTime.now(app.settings.location);
        String at(int minutes) => QuietHours.format(
          (now.hour * 60 + now.minute + minutes) % (24 * 60),
        );
        await mama.call('PUT', 'api/me/quiet-hours', {
          'enabled': true,
          'start': at(-60),
          'end': at(60),
        });
        await mama.call('POST', 'api/me/push', {
          'password': 'tulpe-regal-7',
          'url': 'https://push.example/famio-mama',
        });
        pushed.clear();

        expect((await oma.call('POST', 'api/sos', {}))['_status'], 403);
        final raised = await kind.call('POST', 'api/sos', {
          'latitude': 53.55,
          'longitude': 10.0,
          'accuracy': 8,
          'battery': 40,
        });
        expect(raised['_status'], 201);
        final id = raised['id'] as String;
        await app.push.idle;

        final notices = await mama.call('GET', 'api/notifications?after=0');
        final alarm = (notices['notices'] as List).last as Map;
        expect(alarm['alarm'], isTrue);
        expect(alarm['quiet'], isFalse);
        expect(alarm['title'], '🚨 SOS von kind');
        expect(pushed.single['priority'], 5);
        expect(pushed.single['title'], 'Famio');
        expect(pushed.single['message'], '🚨 SOS von kind');

        // The child and the adults see it; the guest does not.
        await mama.sync();
        await kind.sync();
        await oma.sync();
        final seen = SosAlert.fromRecord(mama.seen['sos_alerts/$id']!);
        expect(
          (seen.latitude, seen.battery, seen.state),
          (53.55, 40, SosState.active),
        );
        expect(kind.seen['sos_alerts/$id'], isNotNull);
        expect(oma.collections(), isNot(contains(Collections.sosAlerts)));

        // Pressing again within half an hour updates the same alert.
        final again = await kind.call('POST', 'api/sos', {});
        expect(again['id'], id);
        expect(again['latitude'], 53.55);
      },
    );

    test('Home Assistant (a service account) sees alarms too', () async {
      final ha = await addMember('ha', MemberRole.service);
      final id = (await kind.call('POST', 'api/sos', {}))['id'] as String;
      await ha.sync();
      expect(ha.seen['sos_alerts/$id'], isNotNull);
    });

    test('position, "Ich komme" and the end', () async {
      final id = (await kind.call('POST', 'api/sos', {}))['id'] as String;
      final moved = await kind.call('POST', 'api/sos/$id/position', {
        'latitude': 48.1,
        'longitude': 11.5,
      });
      expect(moved['latitude'], 48.1);
      expect(
        (await mama.call('POST', 'api/sos/$id/position', {
          'latitude': 1,
          'longitude': 1,
        }))['_status'],
        404,
        reason: 'only the phone that raised it',
      );
      expect((await kind.call('POST', 'api/sos/$id/coming'))['_status'], 403);

      final kindLast =
          (await kind.call('GET', 'api/notifications'))['last'] as int;
      final coming = await mama.call('POST', 'api/sos/$id/coming');
      expect(coming['state'], 'coming');
      expect(coming['comingBy'], mama.id);
      final kindGot = await kind.call(
        'GET',
        'api/notifications?after=$kindLast',
      );
      expect(
        ((kindGot['notices'] as List).single as Map)['title'],
        'mama kommt',
      );

      final done = await kind.call('POST', 'api/sos/$id/resolve');
      expect(done['state'], 'resolved');
      expect(
        (await kind.call('POST', 'api/sos/$id/position', {
          'latitude': 1,
          'longitude': 1,
        }))['_status'],
        409,
      );
      // A new press after the end is a new alert.
      expect((await kind.call('POST', 'api/sos', {}))['id'], isNot(id));
    });

    test('the background token only sends emergency positions', () async {
      final id = (await kind.call('POST', 'api/sos', {}))['id'] as String;
      final created = await kind.call('POST', 'api/sos/device-token', {
        'device': 'Handy',
      });
      final device = _Member(base, created['token'] as String, kind.id);
      final moved = await device.call('POST', 'api/sos/$id/position', {
        'latitude': 50.1,
        'longitude': 8.6,
      });
      expect(moved['latitude'], 50.1);
      expect((await device.call('POST', 'api/sync', {}))['_status'], 401);
      expect((await device.call('POST', 'api/sos', {}))['_status'], 401);
    });

    test('adults see whose phone gets alarms', () async {
      final before = await mama.call('GET', 'api/members/reachability');
      expect((before[kind.id] as Map)['ownPush'], isNull);
      final created = await kind.call(
        'POST',
        'api/notifications/device-token',
        {'device': 'Handy'},
      );
      final phone = _Member(base, created['token'] as String, kind.id);
      await phone.call('GET', 'api/notifications');
      await kind.call('POST', 'api/me/push', {
        'password': 'tulpe-regal-7',
        'url': 'https://push.example/famio-kind',
      });
      final after = await mama.call('GET', 'api/members/reachability');
      expect((after[kind.id] as Map)['ownPush'], isNotNull);
      expect((after[kind.id] as Map)['ntfy'], 1);
      expect((after[oma.id] as Map)['ownPush'], isNull);
      expect(
        (await kind.call('GET', 'api/members/reachability'))['_status'],
        403,
      );
    });

    test('adults let a phone ring, once a minute', () async {
      final last = (await kind.call('GET', 'api/notifications'))['last'] as int;
      expect(
        (await kind.call('POST', 'api/members/${mama.id}/ring'))['_status'],
        403,
      );
      expect(
        (await mama.call('POST', 'api/members/${kind.id}/ring'))['_status'],
        200,
      );
      final got = await kind.call('GET', 'api/notifications?after=$last');
      final ring = (got['notices'] as List).single as Map;
      expect((ring['tag'], ring['alarm']), ('loud_sound', true));
      expect(ring['title'], '🔔 mama sucht dich');
      expect(
        (await mama.call('POST', 'api/members/${kind.id}/ring'))['_status'],
        429,
      );
    });

    test('check-ins reach the adults, with the place', () async {
      await mama.sync([
        _record(Collections.places, 'school', {
          'name': 'Schule',
          'latitude': 53.55,
          'longitude': 10.0,
          'radius': 150,
        }),
      ]);
      final last = (await mama.call('GET', 'api/notifications'))['last'] as int;
      final sent = await kind.call('POST', 'api/checkin', {
        'note': 'Bin angekommen',
        'latitude': 53.5505,
        'longitude': 10.0005,
      });
      expect(sent['_status'], 201);
      expect(sent['placeName'], 'Schule');
      await app.push.idle;
      final got = await mama.call('GET', 'api/notifications?after=$last');
      final notice = (got['notices'] as List).single as Map;
      expect(notice['body'], 'kind: Bin angekommen (bei „Schule“)');
      expect(notice['tag'], 'wave');
      await mama.sync();
      final alert = LocationAlert.fromRecord(
        mama.seen.values.firstWhere(
          (r) => r.collection == Collections.locationAlerts,
        ),
      );
      expect((alert.checkIn, alert.latitude), ('Bin angekommen', 53.5505));
      expect(
        (await oma.call('POST', 'api/checkin', {'note': 'x'}))['_status'],
        403,
      );

      // Adults ask for one.
      final kindLast =
          (await kind.call('GET', 'api/notifications'))['last'] as int;
      await mama.call('POST', 'api/members/${kind.id}/checkin-request');
      final asked = await kind.call('GET', 'api/notifications?after=$kindLast');
      expect(
        ((asked['notices'] as List).single as Map)['title'],
        'mama bittet um einen Check-in',
      );
    });

    test('a nearly empty battery is told once', () async {
      Future<void> report(int battery) =>
          kind.call('POST', 'api/location/report', {
            'fixes': [
              {
                'lat': 53.55,
                'lon': 10.0,
                'acc': 10,
                'at': DateTime.now().millisecondsSinceEpoch,
                'battery': battery,
              },
            ],
          });
      final last = (await mama.call('GET', 'api/notifications'))['last'] as int;
      await report(40);
      await report(12);
      await report(9);
      await app.push.idle;
      final got = await mama.call('GET', 'api/notifications?after=$last');
      expect(
        [for (final n in got['notices'] as List) (n as Map)['title']],
        ['🔋 kinds Handy hat 12 % Akku'],
      );
    });

    test('only adults change the settings', () async {
      final settings = _record(Collections.sosSettings, SosSettings.recordId, {
        ...const SosSettings(phones: {'x': '0170 1'}).toData(),
      });
      final byKind = await kind.sync([settings]);
      expect(byKind.rejected, isNotEmpty);
      final byMama = await mama.sync([settings]);
      expect(byMama.rejected, isEmpty);
      await kind.sync();
      expect(
        SosSettings.fromRecord(
          kind.seen['sos_settings/${SosSettings.recordId}'],
        ).phones,
        {'x': '0170 1'},
      );
    });
  });

  group('wish lists', () {
    test('who gets a wish stays hidden from its owner', () async {
      await kind.sync([
        _record(Collections.wishes, 'w1', {
          ...Wish(id: 'w1', ownerId: kind.id, title: 'Lego').toData(),
        }),
      ]);
      // Grandma (a guest) sees the wish and claims it for everyone else.
      await oma.sync();
      expect(oma.seen['wishes/w1'], isNotNull);
      final claim = await oma.sync([
        _record(
          Collections.wishClaims,
          'w1',
          WishClaim(wishId: 'w1', claimedBy: oma.id).toData([mama.id, oma.id]),
        ),
      ]);
      expect(claim.rejected, isEmpty);
      await mama.sync();
      expect(
        WishClaim.fromRecord(mama.seen['wish_claims/w1']!).claimedBy,
        oma.id,
      );
      // The child never learns of it, not even by writing the same record.
      await kind.sync();
      expect(kind.seen['wish_claims/w1'], isNull);
      final probe = await kind.sync([
        _record(Collections.wishClaims, 'w1', {'claimedBy': kind.id}),
      ]);
      expect(jsonEncode(probe.toJson()), isNot(contains(oma.id)));
      await mama.sync();
      expect(
        WishClaim.fromRecord(mama.seen['wish_claims/w1']!).claimedBy,
        oma.id,
      );
    });
  });

  group('own push', () {
    Map<String, Object?> chat(String id, String chatId, String text) => {
      'chatId': chatId,
      'authorId': mama.id,
      'text': text,
    };

    test('a device token only fetches notifications', () async {
      final created = await kind.call(
        'POST',
        'api/notifications/device-token',
        {'device': 'Handy'},
      );
      expect(created['_status'], 201);
      final device = _Member(base, created['token'] as String, kind.id);
      // A new device starts at the newest notification.
      final start = await device.call('GET', 'api/notifications');
      expect(start['notices'], isEmpty);
      final last = start['last'] as int;

      await mama.sync([
        _record(
          Collections.chatMessages,
          'n1',
          chat('n1', ChatIds.family, 'Essen ist fertig'),
        ),
      ]);
      await app.push.idle;
      final got = await device.call('GET', 'api/notifications?after=$last');
      final notices = (got['notices'] as List).cast<Map>();
      expect(notices.single['body'], 'Essen ist fertig');
      expect(notices.single['brief'], 'Neue Nachricht');
      expect(got['last'], notices.single['id']);
      // The author gets nothing, and the token can do nothing else.
      final author = await mama.call('GET', 'api/notifications?after=0');
      expect(author['notices'], isEmpty);
      expect((await device.call('POST', 'api/sync', {}))['_status'], 401);
      expect((await device.call('GET', 'api/me'))['_status'], 401);
    });

    test('notifications say what tapping them opens (#385)', () async {
      await mama.sync([
        _record(
          Collections.chatMessages,
          'z1',
          chat('z1', ChatIds.family, 'Essen ist fertig'),
        ),
        _record(
          Collections.tasks,
          'z2',
          Task(id: 'z2', title: 'Müll raus', assigneeIds: [kind.id]).toData(),
        ),
      ]);
      await app.push.idle;
      final got = await kind.call('GET', 'api/notifications?after=0');
      final targets = {
        for (final n in (got['notices'] as List).cast<Map>()) n['target'],
      };
      expect(targets, {'chat:${ChatIds.family}', 'task:z2'});
      // To ntfy as a link the phone's Famio opens.
      final added = await kind.call('POST', 'api/me/push', {
        'password': 'tulpe-regal-7',
        'url': 'https://push.example/famio-geheim',
      });
      expect(added['_status'], 201);
      pushed.clear();
      await mama.sync([
        _record(
          Collections.chatMessages,
          'z3',
          chat('z3', ChatIds.family, 'Noch was'),
        ),
      ]);
      await app.push.idle;
      // Only a random key goes to ntfy; the phone's Famio asks the server
      // what it opens (#578).
      final link = Uri.parse(pushed.single['click'] as String);
      expect(link.queryParameters.keys, [NoticeLink.parameter]);
      expect('$link', isNot(contains(ChatIds.family)));
      final opened = await kind.call(
        'GET',
        'api/notifications/link/${NoticeLink.keyOf(link)}',
      );
      expect(
        NoticeTarget.decode(opened['target'] as String?),
        NoticeTarget.chat(ChatIds.family),
      );
      expect(jsonEncode(pushed), isNot(contains('Noch was')));
    });

    test('in the quiet time notices arrive silently', () async {
      final now = tz.TZDateTime.now(app.settings.location);
      String at(int minutes) =>
          QuietHours.format((now.hour * 60 + now.minute + minutes) % (24 * 60));
      expect((await kind.call('GET', 'api/me/quiet-hours'))['enabled'], false);
      final saved = await kind.call('PUT', 'api/me/quiet-hours', {
        'enabled': true,
        'start': at(-60),
        'end': at(60),
        'placesLoud': true,
      });
      expect(saved['start'], at(-60));
      await kind.call('POST', 'api/me/push', {
        'password': 'tulpe-regal-7',
        'url': 'https://push.example/famio-geheim',
      });
      pushed.clear();

      await mama.sync([
        _record(
          Collections.chatMessages,
          'q1',
          chat('q1', ChatIds.family, 'Gute Nacht'),
        ),
      ]);
      await app.push.idle;
      final kindGot = await kind.call('GET', 'api/notifications?after=0');
      expect((kindGot['notices'] as List).last['quiet'], isTrue);
      expect(pushed.single['priority'], 2);
      final mamaGot = await mama.call('GET', 'api/notifications?after=0');
      expect([
        for (final n in mamaGot['notices'] as List) n['quiet'],
      ], everyElement(isFalse));

      // Arrivals stay loud if wanted; outside the time everything is loud.
      const place = PushNotice(
        to: {},
        title: 'Famio',
        body: 'Mia ist angekommen',
        brief: 'Neue Ortsmeldung',
        place: true,
      );
      expect(app.push.isQuiet(kind.id, place), isFalse);
      await kind.call('PUT', 'api/me/quiet-hours', {
        ...saved,
        'placesLoud': false,
      });
      expect(app.push.isQuiet(kind.id, place), isTrue);
      expect(
        app.push.isQuiet(
          kind.id,
          place,
          now: DateTime.now().add(const Duration(hours: 3)),
        ),
        isFalse,
      );
    });

    test('a waiting request returns as soon as something arrives', () async {
      final last = (await kind.call('GET', 'api/notifications'))['last'] as int;
      final watch = Stopwatch()..start();
      final waiting = kind.call('GET', 'api/notifications?after=$last&wait=20');
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(app.notices.waiting, 1);
      await mama.sync([
        _record(
          Collections.chatMessages,
          'n2',
          chat('n2', ChatIds.family, 'Kommst du?'),
        ),
      ]);
      final got = await waiting;
      expect(watch.elapsed, lessThan(const Duration(seconds: 10)));
      expect((got['notices'] as List).single['body'], 'Kommst du?');
      expect(app.notices.waiting, 0);
    });

    test('only members who may see the record get it', () async {
      final last = (await oma.call('GET', 'api/notifications'))['last'] as int;
      await mama.sync([
        _record(Collections.chatMessages, 'n3', {
          ...chat('n3', ChatIds.direct(mama.id, kind.id), 'Nur für dich'),
          'visibleTo': [mama.id, kind.id],
        }),
      ]);
      await app.push.idle;
      final kindGot = await kind.call('GET', 'api/notifications?after=0');
      expect(jsonEncode(kindGot), contains('Nur für dich'));
      final omaGot = await oma.call('GET', 'api/notifications?after=$last');
      expect(omaGot['notices'], isEmpty);
    });

    test('events for unknown members still sync', () async {
      final response = await mama.call('POST', 'api/sync', {
        'since': 0,
        'changes': [
          _record(Collections.events, 'e1', {
            'title': 'Für jemand Unbekanntes',
            'start': DateTime.now().toUtc().toIso8601String(),
            'end': DateTime.now().toUtc().toIso8601String(),
            'memberIds': ['someone-gone', kind.id],
          }).toJson(),
        ],
      });
      expect(response['_status'], 200);
      final got = await kind.call('GET', 'api/notifications?after=0');
      expect(jsonEncode(got), contains('Für jemand Unbekanntes'));
    });

    test('test message and wipe', () async {
      expect(
        (await kind.call('POST', 'api/notifications/test'))['_status'],
        200,
      );
      final got = await kind.call('GET', 'api/notifications?after=0');
      expect((got['notices'] as List).single['title'], 'Famio');
      app.notices.deleteAll();
      // Position beyond the newest (wiped): back to the start.
      final after = await kind.call(
        'GET',
        'api/notifications?after=${got['last']}&wait=5',
      );
      expect(after['last'], 0);
    });
  });
}
