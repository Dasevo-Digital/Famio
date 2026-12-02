import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:famio_server/famio_server.dart';
import 'package:famio_shared/famio_shared.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

/// Care access for a period (#316): a babysitter or grandparent sees, until
/// the end, exactly what an adult shared – and the account then goes.
void main() {
  late FamioServerApp app;
  late FamilyMember sarah, tom, lena, ben, guest, service;
  late Map<String, String> tokens;
  var clock = 1000;
  final now = DateTime.now();

  setUp(() {
    app = FamioServerApp.inMemory();
    sarah = app.accounts.create(
      username: 'sarah',
      displayName: 'Sarah',
      isAdmin: true,
    );
    tom = app.accounts.create(username: 'tom', displayName: 'Tom');
    lena = app.accounts.create(
      username: 'lena',
      displayName: 'Lena',
      role: MemberRole.child,
    );
    ben = app.accounts.create(
      username: 'ben',
      displayName: 'Ben',
      role: MemberRole.child,
    );
    guest = app.accounts.create(
      username: 'gast',
      displayName: 'Gast',
      role: MemberRole.guest,
    );
    service = app.accounts.create(
      username: 'ha',
      displayName: 'HA',
      role: MemberRole.service,
    );
    tokens = {
      for (final m in [sarah, tom, lena, ben, guest, service])
        m.id: app.accounts.createSession(m.id),
    };
  });
  tearDown(() async {
    await app.close();
    Directory(app.dataDir).deleteSync(recursive: true);
  });

  Future<(int, Map<String, Object?>)> call(
    String? token,
    String method,
    String path, [
    Object? body,
  ]) async {
    final response = await app.handler(
      Request(
        method,
        Uri.parse('http://famio.test/$path'),
        headers: {
          'authorization': ?(token == null ? null : 'Bearer $token'),
          'content-type': 'application/json',
        },
        body: body == null ? null : jsonEncode(body),
      ),
    );
    final text = await response.readAsString();
    final json = text.isEmpty || !text.startsWith('{')
        ? <String, Object?>{}
        : (jsonDecode(text) as Map).cast<String, Object?>();
    return (response.statusCode, json);
  }

  Future<SyncResponse> sync(
    String token, {
    List<SyncRecord> changes = const [],
  }) async {
    final (status, json) = await call(
      token,
      'POST',
      'api/sync',
      SyncRequest(since: 0, changes: changes).toJson(),
    );
    expect(status, 200);
    return SyncResponse.fromJson(json);
  }

  SyncRecord record(
    String collection,
    String id,
    Map<String, Object?> data, {
    List<String>? audience,
  }) => SyncRecord(
    collection: collection,
    id: id,
    data: {...data, SyncRecord.visibilityKey: ?audience},
    updatedAt: clock += 1000,
  );

  String instant(DateTime at) => at.toUtc().toIso8601String();

  SyncRecord event(
    String id,
    String title,
    DateTime start, {
    List<String> members = const [],
    bool confidential = false,
    List<String>? audience,
    String? bringer,
    Map<String, Object?>? recurrence,
    List<Map<String, Object?>>? files,
  }) => record(Collections.events, id, {
    'title': title,
    'start': instant(start),
    'end': instant(start.add(const Duration(hours: 1))),
    'memberIds': members,
    'confidential': confidential,
    'bringerId': ?bringer,
    'recurrence': ?recurrence,
    'files': ?files,
  }, audience: audience);

  /// The family's data as Sarah enters it.
  Future<void> seed() async {
    await sync(
      tokens[sarah.id]!,
      changes: [
        record(Collections.contacts, 'doc', {
          'name': 'Dr. Kinderärztin',
          'role': 'pediatrician',
          'phone': '040 123',
          'childIds': ['mia'],
          'birthday': '1980-02-03',
        }),
        record(Collections.contacts, 'nachbarin', {
          'name': 'Nachbarin',
          'phone': '040 456',
        }),
        record(Collections.contacts, 'anwalt', {
          'name': 'Anwalt',
          'phone': '040 789',
        }),
        record(
          Collections.children,
          'mia',
          {
            'name': 'Mia',
            'birthDate': '2022-04-05',
            'guardianIds': [sarah.id, tom.id],
            'emergency': {
              'allergies': 'Erdnüsse',
              'conditions': 'Asthma',
              'doctorContactId': 'doc',
            },
          },
          audience: [sarah.id, tom.id],
        ),
        record(
          Collections.children,
          'emil',
          {
            'name': 'Emil',
            'birthDate': '2020-01-01',
            'emergency': {'allergies': 'Laktose'},
          },
          audience: [sarah.id, tom.id],
        ),
        record(
          Collections.childLogs,
          'log',
          {'childId': 'mia', 'kind': 'temperature', 'temperatureC': 39.5},
          audience: [sarah.id, tom.id],
        ),
        record(
          Collections.medications,
          'med-mia',
          {
            'name': 'Salbutamol',
            'personName': 'Mia',
            'dose': '2 Hübe',
            'times': ['08:00'],
            'start': '2026-01-01',
            'stock': 40,
            'careIds': [sarah.id],
          },
          audience: [sarah.id],
        ),
        record(
          Collections.medications,
          'med-tom',
          {
            'name': 'Sertralin',
            'start': '2026-01-01',
            'careIds': [sarah.id],
          },
          audience: [sarah.id],
        ),
        record(Collections.notes, 'note', {
          'title': 'Familienregeln',
          'text': 'Nur für uns',
        }),
        record(Collections.chatMessages, 'msg', {
          'chatId': 'family',
          'authorId': sarah.id,
          'text': 'Hallo',
          'sentAt': instant(now),
        }),
        event(
          'lena-sport',
          'Turnen Lena',
          now.add(const Duration(hours: 5)),
          members: [lena.id],
        ),
        event(
          'ben-sport',
          'Fußball Ben',
          now.add(const Duration(hours: 6)),
          members: [ben.id],
        ),
        event(
          'family-dinner',
          'Essen bei Opa',
          now.add(const Duration(hours: 7)),
        ),
        event(
          'lena-later',
          'Zahnarzt Lena',
          now.add(const Duration(days: 10)),
          members: [lena.id],
        ),
        event(
          'lena-therapy',
          'Logopädie',
          now.add(const Duration(hours: 8)),
          members: [lena.id],
          confidential: true,
        ),
        event(
          'lena-private',
          'Geschenk für Lena kaufen',
          now.add(const Duration(hours: 9)),
          members: [lena.id],
          audience: [sarah.id],
        ),
        event(
          'lena-daily',
          'Hausaufgaben',
          now.subtract(const Duration(days: 5)),
          members: [lena.id],
          recurrence: {'frequency': 'daily', 'interval': 1},
        ),
      ],
    );
  }

  /// A care access by [admin] (Sarah unless given), redeemed; returns the
  /// carer's session and member.
  Future<(String, FamilyMember)> join(
    Map<String, Object?> body, {
    String? admin,
  }) async {
    final (
      created,
      invite,
    ) = await call(admin ?? tokens[sarah.id], 'POST', 'api/admin/care', {
      'displayName': 'Ute',
      'relation': 'Oma',
      'from': instant(now.subtract(const Duration(hours: 1))),
      'until': instant(now.add(const Duration(days: 3))),
      ...body,
    });
    expect(created, 201, reason: '$invite');
    final code = invite['code'] as String;
    final (checked, info) = await call(null, 'POST', 'api/auth/invite/check', {
      'code': code,
    });
    expect((checked, info['role']), (200, 'guest'));
    expect(info['careUntil'], isNotNull);
    expect(info.keys, isNot(contains('care')), reason: 'not what it shares');
    final (joined, session) = await call(null, 'POST', 'api/auth/invite', {
      'code': code,
      'username': 'ute',
      'password': 'ruhige-wiese-42',
      'device': 'Handy',
    });
    expect(joined, 200, reason: '$session');
    final member = FamilyMember.fromJson(
      (session['member'] as Map).cast<String, Object?>(),
    );
    return (session['token'] as String, member);
  }

  Future<CareSheet> sheet(String token) async {
    final (status, json) = await call(token, 'GET', 'api/me/care');
    expect(status, 200, reason: '$json');
    return CareSheet.fromJson(json);
  }

  group('what a carer sees', () {
    test('the covered children\'s appointments of the period, chosen '
        'contacts, names only without the emergency facts', () async {
      await seed();
      final (token, ute) = await join({
        'childIds': ['mia'],
        'memberIds': [lena.id],
        'contactIds': ['doc', 'nachbarin'],
      });
      expect(ute.role, MemberRole.guest);
      expect(ute.isCarer, isTrue);
      expect(ute.relation, 'Oma');
      expect(ute.name, 'Oma Ute');

      final s = await sheet(token);
      expect(s.by, 'Sarah');
      expect(s.children.map((c) => c.name), ['Mia', 'Lena']);
      final mia = s.children.first;
      expect(mia.emergency, isNull, reason: 'health data not ticked');
      expect(mia.birthDate, isNull);
      expect(mia.doctor, isNull);
      expect(s.medications, isEmpty);
      expect(s.contacts.map((c) => c.name), ['Dr. Kinderärztin', 'Nachbarin']);
      expect(s.contacts.first.childIds, isEmpty, reason: 'no links');
      expect(s.contacts.first.birthday, isNull);

      final ids = {for (final a in s.appointments) a.eventId};
      expect(ids, {'lena-sport', 'lena-daily'});
      final daily = s.appointments.where((a) => a.eventId == 'lena-daily');
      // From an hour ago to three days ahead.
      expect(daily.length, inInclusiveRange(3, 4));
      for (final a in s.appointments) {
        expect(a.start.isBefore(now.add(const Duration(days: 3))), isTrue);
        expect(a.end.isAfter(now.subtract(const Duration(hours: 1))), isTrue);
      }
      expect(s.appointments.firstWhere((a) => a.eventId == 'lena-sport').who, [
        'Lena',
      ]);
      final text = jsonEncode(s.toJson());
      for (final hidden in [
        'Fußball Ben',
        'Essen bei Opa',
        'Zahnarzt Lena',
        'Logopädie',
        'Geschenk',
        'Emil',
        'Laktose',
        'Erdnüsse',
        'Asthma',
        'Salbutamol',
        'Sertralin',
        'Anwalt',
        'Familienregeln',
        '39.5',
      ]) {
        expect(text, isNot(contains(hidden)), reason: hidden);
      }
    });

    test(
      'the emergency facts and plans only when an adult ticks them',
      () async {
        await seed();
        final (token, _) = await join({
          'childIds': ['mia'],
          'emergency': true,
          'medicationIds': ['med-mia'],
        });
        final s = await sheet(token);
        final mia = s.children.single;
        expect(mia.emergency?.allergies, 'Erdnüsse');
        expect(mia.emergency?.conditions, 'Asthma');
        expect(mia.doctor?.phone, '040 123');
        expect(mia.birthDate, DateTime(2022, 4, 5));
        final med = s.medications.single;
        expect((med.name, med.dose), ('Salbutamol', '2 Hübe'));
        expect(med.times, ['08:00']);
        expect(med.stock, isNull, reason: 'not the stock');
        expect(med.careIds, isEmpty, reason: 'not who else sees it');
        final text = jsonEncode(s.toJson());
        for (final hidden in ['Emil', 'Laktose', 'Sertralin', '39.5']) {
          expect(text, isNot(contains(hidden)), reason: hidden);
        }
      },
    );

    test('family appointments only when asked for, and those the carer is '
        'named for', () async {
      await seed();
      final (token, ute) = await join({
        'memberIds': [ben.id],
        'familyEvents': true,
      });
      await sync(
        tokens[sarah.id]!,
        changes: [
          event(
            'pickup',
            'Kita abholen',
            now.add(const Duration(hours: 2)),
            members: [lena.id],
            bringer: ute.id,
          ),
          event(
            'ute-therapy',
            'Arzt mit Ute',
            now.add(const Duration(hours: 3)),
            members: [ute.id],
            confidential: true,
          ),
        ],
      );
      final s = await sheet(token);
      expect(
        {for (final a in s.appointments) a.eventId},
        {'ben-sport', 'family-dinner', 'pickup', 'ute-therapy'},
      );
      final pickup = s.appointments.firstWhere((a) => a.eventId == 'pickup');
      expect(pickup.mine, isTrue);
      expect(pickup.bringer, 'Oma Ute');
      expect(pickup.who, isEmpty, reason: 'Lena is not looked after');
    });

    test('the sync brings nothing, and nothing is written', () async {
      await seed();
      final (token, ute) = await join({
        'childIds': ['mia'],
        'memberIds': [lena.id],
        'contactIds': ['doc'],
        'emergency': true,
        'medicationIds': ['med-mia'],
        'familyEvents': true,
      });
      final first = await sync(token);
      expect(first.changes, isEmpty);
      final write = await sync(
        token,
        changes: [
          record(Collections.chatMessages, 'from-ute', {
            'chatId': 'family',
            'authorId': ute.id,
            'text': 'Alles gut',
          }),
          record(Collections.notes, 'note', {'title': 'Überschrieben'}),
        ],
      );
      expect(write.changes, isEmpty);
      expect(write.refused.map((r) => r.id).toSet(), {'from-ute', 'note'});
      for (final r in write.rejected) {
        expect(r.deleted, isTrue);
        expect(r.data, isEmpty, reason: 'only the key goes back');
      }
      expect(app.records.get(Collections.chatMessages, 'from-ute'), isNull);
      expect(
        app.records.get(Collections.notes, 'note')!.data['title'],
        'Familienregeln',
      );
      // Not as an older app that thinks it is a guest would ask either.
      for (final collection in Collections.all) {
        expect(
          app.records.all(collection, visibleToMember: ute.id),
          isEmpty,
          reason: collection,
        );
      }
    });

    test('nothing through the other ways a guest reads', () async {
      await seed();
      final file = await app.files.save(
        owner: sarah.id,
        name: 'einladung.pdf',
        mime: 'application/pdf',
        body: Stream.value(utf8.encode('%PDF Turnen')),
      );
      await sync(
        tokens[sarah.id]!,
        changes: [
          event(
            'lena-sport',
            'Turnen Lena',
            now.add(const Duration(hours: 5)),
            members: [lena.id],
            files: [file.toJson()],
          ),
          SyncRecord(
            collection: Collections.notes,
            id: 'note',
            data: const {},
            deleted: true,
            updatedAt: clock += 1000,
          ),
        ],
      );
      final (token, ute) = await join({
        'memberIds': [lena.id],
        'contactIds': ['doc'],
      });
      expect(
        (await sheet(token)).appointments.map((a) => a.eventId),
        contains('lena-sport'),
      );
      // The appointment's attachment stays the family's.
      expect((await call(token, 'GET', 'api/files/${file.id}')).$1, 404);
      final (_, trash) = await call(token, 'GET', 'api/trash');
      expect(trash['items'], isEmpty);
      expect(
        (await call(tokens[sarah.id], 'GET', 'api/trash')).$2['items'],
        isNotEmpty,
      );
      final from = instant(now.subtract(const Duration(days: 1)));
      final to = instant(now.add(const Duration(days: 5)));
      final (_, occurrences) = await call(
        token,
        'GET',
        'api/calendar/occurrences?from=$from&to=$to',
      );
      expect(occurrences['occurrences'], isEmpty);
      final (_, overview) = await call(token, 'GET', 'api/overview');
      expect(overview['countdowns'], isEmpty);
      expect(overview['chores'], isEmpty);
      // No calendar apps, feeds, uploads.
      expect(
        (await call(token, 'POST', 'api/me/app-passwords', {
          'name': 'Kalender',
          'password': 'ruhige-wiese-42',
        })).$1,
        403,
      );
      expect(
        (await call(token, 'POST', 'api/calendar/feeds', {
          'name': 'Plan',
          'scope': 'all',
        })).$1,
        403,
      );
      // Nor through CalDAV, should it ever hold an app password.
      final (_, secret) = app.accounts.createAppPassword(ute.id, name: 'x');
      final dav = await app.handler(
        Request(
          'PROPFIND',
          Uri.parse('http://famio.test/dav/calendars/ute/events/'),
          headers: {
            'authorization':
                'Basic ${base64.encode(utf8.encode('ute:$secret'))}',
            'depth': '1',
          },
        ),
      );
      expect(dav.statusCode, 403);
      final upload = await app.handler(
        Request(
          'POST',
          Uri.parse('http://famio.test/api/files?name=a.txt'),
          headers: {
            'authorization': 'Bearer $token',
            'content-type': 'text/plain',
          },
          body: 'x',
        ),
      );
      expect(upload.statusCode, 403);
      // Its personal export holds nothing of the family.
      final zip = await app.exports.member(ute);
      final archive = ZipDecoder().decodeBytes(zip.readAsBytesSync());
      zip.deleteSync();
      final names = [for (final f in archive.files) f.name];
      expect(names.where((n) => n.startsWith('records/')), isEmpty);
      expect(names.where((n) => n.startsWith('files/')), isEmpty);
      final trashJson = archive.files.firstWhere((f) => f.name == 'trash.json');
      expect(jsonDecode(utf8.decode(trashJson.content as List<int>)), isEmpty);
    });

    test('of the members only itself, the children it looks after and the '
        'adults, without birthdays', () async {
      app.accounts.update(sarah.id, birthday: '1985-06-07');
      app.accounts.update(lena.id, birthday: '2016-03-04');
      final (token, ute) = await join({
        'memberIds': [lena.id],
      });
      final (_, json) = await call(token, 'GET', 'api/members');
      final members = [
        for (final m in json['members'] as List)
          FamilyMember.fromJson((m as Map).cast()),
      ];
      expect(
        {for (final m in members) m.id},
        {ute.id, sarah.id, tom.id, lena.id},
      );
      expect(members.every((m) => m.birthday == null), isTrue);
    });
  });

  group('setting it up', () {
    test('only admins, not other adults, children, guests or service '
        'accounts', () async {
      await seed();
      for (final who in [tom, lena, guest, service]) {
        final (status, _) = await call(
          tokens[who.id],
          'POST',
          'api/admin/care',
          {
            'until': instant(now.add(const Duration(days: 1))),
            'childIds': ['mia'],
          },
        );
        expect(status, 403, reason: who.username);
      }
      expect(app.invites.open(), isEmpty);
    });

    test('checks the period and what is shared', () async {
      await seed();
      await sync(
        tokens[tom.id]!,
        changes: [
          record(
            Collections.contacts,
            'toms',
            {'name': 'Toms Kollege'},
            audience: [tom.id],
          ),
        ],
      );
      Future<(int, String)> create(Map<String, Object?> body) async {
        final (status, json) = await call(
          tokens[sarah.id],
          'POST',
          'api/admin/care',
          body,
        );
        return (status, json['error'] as String? ?? '');
      }

      final until = instant(now.add(const Duration(days: 1)));
      expect(
        await create({
          'childIds': ['mia'],
        }),
        (400, 'invalid_period'),
      );
      expect(
        await create({
          'until': instant(now.subtract(const Duration(minutes: 1))),
          'childIds': ['mia'],
        }),
        (400, 'invalid_period'),
      );
      expect(
        await create({
          'until': instant(now.add(const Duration(days: 40))),
          'childIds': ['mia'],
        }),
        (400, 'invalid_period'),
      );
      expect(
        await create({
          'from': instant(now.add(const Duration(days: 70))),
          'until': instant(now.add(const Duration(days: 72))),
          'childIds': ['mia'],
        }),
        (400, 'invalid_period'),
      );
      expect(await create({'until': until}), (400, 'care_no_children'));
      expect(
        await create({
          'until': until,
          'childIds': ['gibt-es-nicht'],
        }),
        (400, 'invalid_care'),
      );
      expect(
        await create({
          'until': until,
          'memberIds': [tom.id],
        }),
        (400, 'invalid_care'),
        reason: 'only children',
      );
      expect(
        await create({
          'until': until,
          'childIds': ['mia'],
          'contactIds': ['toms'],
        }),
        (400, 'invalid_care'),
        reason: 'not Sarah\'s to share',
      );
      expect(
        await create({
          'until': until,
          'childIds': ['mia'],
          'medicationIds': ['med-mia'],
          'emergency': 'ja',
        }),
        (400, 'invalid_care'),
      );
      // A month from a later start.
      final (status, json) = await call(
        tokens[sarah.id],
        'POST',
        'api/admin/care',
        {
          'from': instant(now.add(const Duration(days: 20))),
          'until': instant(now.add(const Duration(days: 50))),
          'childIds': ['mia'],
        },
      );
      expect(status, 201);
      final scope = CareScope.fromJson((json['care'] as Map).cast());
      expect(scope.emergency, isFalse, reason: 'off unless ticked');
      expect(scope.medicationIds, isEmpty);
      expect(scope.events, isTrue);
      expect(scope.familyEvents, isFalse);
    });

    test('a carer keeps its limits: no other role, no admin', () async {
      await seed();
      final (_, ute) = await join({
        'childIds': ['mia'],
      });
      for (final body in [
        {'role': 'adult'},
        {'isAdmin': true},
        {'role': 'service'},
      ]) {
        final (status, json) = await call(
          tokens[sarah.id],
          'PATCH',
          'api/admin/users/${ute.id}',
          body,
        );
        expect((status, json['error']), (400, 'care_account'), reason: '$body');
      }
      final (renamed, _) = await call(
        tokens[sarah.id],
        'PATCH',
        'api/admin/users/${ute.id}',
        {'displayName': 'Ute M.'},
      );
      expect(renamed, 200);
      expect(app.accounts.byId(ute.id)!.role, MemberRole.guest);
    });
  });

  group('the end', () {
    test('at the end the account goes; its devices learn why, the admins '
        'hear of it once', () async {
      await seed();
      final (token, ute) = await join({
        'childIds': ['mia'],
        'emergency': true,
      });
      final before = app.notices.latest(sarah.id);
      expect(app.api.endExpiredCare(), 0, reason: 'not yet');
      expect(app.api.endExpiredCare(now: now.add(const Duration(days: 4))), 1);
      expect(app.accounts.byId(ute.id), isNull);
      expect(app.care.isCarer(ute.id), isFalse);
      expect(app.db.select('SELECT * FROM care_access'), isEmpty);
      final (status, json) = await call(token, 'GET', 'api/me/care');
      expect((status, json['error']), (401, 'care_ended'));
      expect(
        (await call(token, 'POST', 'api/sync', {'since': 0})).$2['error'],
        'care_ended',
      );
      final notices = app.notices.after(sarah.id, before);
      expect(notices, hasLength(1));
      expect(notices.single['title'], 'Betreuung beendet');
      expect(notices.single['body'], contains('Oma Ute'));
      List<Object?> careNotices(FamilyMember m) => [
        for (final n in app.notices.after(m.id, 0))
          if (n['title'] == 'Betreuung beendet') n,
      ];
      expect(careNotices(tom), isEmpty, reason: 'not an admin');
      expect(careNotices(lena), isEmpty);
      // Once.
      expect(app.api.endExpiredCare(now: now.add(const Duration(days: 5))), 0);
      expect(app.notices.after(sarah.id, before), hasLength(1));
    });

    test(
      'also between the runs of the job: the next request ends it',
      () async {
        await seed();
        final (token, ute) = await join({
          'childIds': ['mia'],
        });
        app.db.execute(
          'UPDATE care_access SET ends_at = ? WHERE member_id = ?',
          [
            now.subtract(const Duration(minutes: 1)).millisecondsSinceEpoch,
            ute.id,
          ],
        );
        final (status, json) = await call(token, 'GET', 'api/me/care');
        expect((status, json['error']), (401, 'care_ended'));
        expect(app.accounts.byId(ute.id), isNull);
        expect(app.care.isCarer(ute.id), isFalse);
      },
    );

    test('an admin ends it early or moves the end', () async {
      await seed();
      final papa = app.accounts.update(tom.id, isAdmin: true);
      final (token, ute) = await join({
        'childIds': ['mia'],
      });
      final later = now.add(const Duration(days: 6));
      final (moved, info) = await call(
        tokens[sarah.id],
        'PATCH',
        'api/admin/care/${ute.id}',
        {'until': instant(later)},
      );
      expect(moved, 200);
      int ms(DateTime? at) => at!.millisecondsSinceEpoch;
      expect(ms(CareAccessInfo.fromJson(info).scope.until), ms(later));
      expect(ms((await sheet(token)).scope.until), ms(later));
      expect(ms(app.accounts.byId(ute.id)!.careUntil), ms(later));
      final (tooLong, _) = await call(
        tokens[sarah.id],
        'PATCH',
        'api/admin/care/${ute.id}',
        {'until': instant(now.add(const Duration(days: 40)))},
      );
      expect(tooLong, 400);
      final (notAdmin, _) = await call(
        tokens[lena.id],
        'DELETE',
        'api/admin/care/${ute.id}',
      );
      expect(notAdmin, 403);

      final sarahBefore = app.notices.latest(sarah.id);
      final (ended, _) = await call(
        tokens[papa.id],
        'DELETE',
        'api/admin/care/${ute.id}',
      );
      expect(ended, 200);
      expect(app.accounts.byId(ute.id), isNull);
      expect((await call(token, 'GET', 'api/me')).$2['error'], 'care_ended');
      expect(app.notices.after(sarah.id, sarahBefore), hasLength(1));
      expect(
        [
          for (final n in app.notices.after(papa.id, 0))
            if (n['title'] == 'Betreuung beendet') n,
        ],
        isEmpty,
        reason: 'ended it',
      );
      final (again, _) = await call(
        tokens[sarah.id],
        'DELETE',
        'api/admin/care/${ute.id}',
      );
      expect(again, 404);
    });

    test('the carer ends it itself by deleting the account', () async {
      await seed();
      final (token, ute) = await join({
        'childIds': ['mia'],
      });
      final before = app.notices.latest(sarah.id);
      final (status, _) = await call(token, 'DELETE', 'api/me', {
        'password': 'ruhige-wiese-42',
      });
      expect(status, 200);
      expect(app.accounts.byId(ute.id), isNull);
      expect(app.care.isCarer(ute.id), isFalse);
      expect(app.notices.after(sarah.id, before), hasLength(1));
    });

    test(
      'a care invitation expires with the care access at the latest',
      () async {
        await seed();
        final until = now.add(const Duration(hours: 2));
        final (_, invite) = await call(
          tokens[sarah.id],
          'POST',
          'api/admin/care',
          {
            'until': instant(until),
            'childIds': ['mia'],
            'hours': 48,
          },
        );
        expect(
          DateTime.parse(invite['expiresAt'] as String).isAfter(until),
          isFalse,
        );
      },
    );
  });
}
