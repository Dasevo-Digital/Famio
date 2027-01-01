import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:famio_server/famio_server.dart';
import 'package:famio_server/src/family/care.dart';
import 'package:famio_shared/famio_shared.dart';
import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as io;
import 'package:web_socket_channel/io.dart';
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
      expect(app.care.isActive(ute.id), isFalse);
      // Its id stays a carer's: what is still on the way gets nothing.
      expect(app.care.isCarer(ute.id), isTrue);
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
        expect(app.care.isActive(ute.id), isFalse);
        // Its id stays a carer's: what is still on the way gets nothing.
        expect(app.care.isCarer(ute.id), isTrue);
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
      expect(app.care.isActive(ute.id), isFalse);
      // Its id stays a carer's: what is still on the way gets nothing.
      expect(app.care.isCarer(ute.id), isTrue);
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

  group('while it ends', () {
    /// A request of [token] whose body is still on the way.
    (FutureOr<Response>, StreamController<List<int>>) pending(
      String token,
      String path,
    ) {
      final body = StreamController<List<int>>();
      final response = app.handler(
        Request(
          'POST',
          Uri.parse('http://famio.test/$path'),
          headers: {
            'authorization': 'Bearer $token',
            'content-type': 'application/json',
          },
          body: body.stream,
        ),
      );
      return (response, body);
    }

    Future<void> familyData() => sync(
      tokens[sarah.id]!,
      changes: [
        event(
          'sarah-therapy',
          'Psychotherapie Sarah',
          now.add(const Duration(hours: 3)),
          members: [sarah.id],
          confidential: true,
        ),
      ],
    );

    test('a sync on the way when the access ends gets nothing and changes '
        'nothing (#373)', () async {
      await seed();
      await familyData();
      final (token, ute) = await join({
        'memberIds': [lena.id],
      });
      final (response, body) = pending(token, 'api/sync');
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(app.api.endExpiredCare(now: now.add(const Duration(days: 4))), 1);
      body.add(
        utf8.encode(
          jsonEncode(
            SyncRequest(
              since: 0,
              changes: [
                record(Collections.notes, 'note', {'title': 'Von Ute'}),
              ],
            ).toJson(),
          ),
        ),
      );
      await body.close();
      final answer = await response;
      final text = await answer.readAsString();
      expect(answer.statusCode, 401);
      expect(jsonDecode(text)['error'], 'care_ended');
      for (final secret in [
        'Familienregeln',
        'Hallo',
        'Psychotherapie',
        'Salbutamol',
        'Nachbarin',
      ]) {
        expect(text, isNot(contains(secret)), reason: secret);
      }
      final note = app.records.get(Collections.notes, 'note')!;
      expect(note.data['title'], 'Familienregeln');
      expect(note.updatedBy, isNot(ute.id));
    });

    test('a second request after the end does not let the first one '
        'through', () async {
      await seed();
      final (token, ute) = await join({
        'memberIds': [lena.id],
      });
      final (response, body) = pending(token, 'api/sync');
      await Future<void>.delayed(const Duration(milliseconds: 50));
      app.db.execute('UPDATE care_access SET ends_at = ? WHERE member_id = ?', [
        DateTime.now()
            .subtract(const Duration(seconds: 1))
            .millisecondsSinceEpoch,
        ute.id,
      ]);
      final (second, json) = await call(token, 'GET', 'api/me');
      expect((second, json['error']), (401, 'care_ended'));
      body.add(utf8.encode(jsonEncode(const SyncRequest(since: 0).toJson())));
      await body.close();
      final answer = await response;
      expect(answer.statusCode, 401);
      expect(await answer.readAsString(), isNot(contains('Familienregeln')));
    });

    test('the own export across the end: nothing', () async {
      await seed();
      final (token, _) = await join({
        'memberIds': [lena.id],
      });
      final (response, body) = pending(token, 'api/me/export');
      await Future<void>.delayed(const Duration(milliseconds: 50));
      app.api.endExpiredCare(now: now.add(const Duration(days: 4)));
      body.add(utf8.encode(jsonEncode({'password': 'ruhige-wiese-42'})));
      await body.close();
      final answer = await response;
      expect(answer.statusCode, 401);
      expect(jsonDecode(await answer.readAsString())['error'], 'care_ended');
    });

    test('an id that is no member (any more) gets nothing anywhere', () async {
      await seed();
      final note = app.records.get(Collections.notes, 'note')!;
      expect(app.records.canAccess(note, tom.id), isTrue);
      app.accounts.delete(tom.id);
      expect(app.records.canAccess(note, tom.id), isFalse);
      expect(
        app.records.all(Collections.notes, visibleToMember: tom.id),
        isEmpty,
      );
      expect(
        app.records.all(Collections.events, visibleToMember: 'gibt-es-nicht'),
        isEmpty,
      );
      final answer = app.records.sync(
        SyncRequest(
          since: 0,
          changes: [
            record(Collections.notes, 'note', {'title': 'Von niemandem'}),
          ],
        ),
        tom.id,
      );
      expect(answer.changes, isEmpty);
      expect(answer.refused.map((r) => r.id), ['note']);
      expect(
        app.records.get(Collections.notes, 'note')!.data['title'],
        'Familienregeln',
      );
    });

    test('an ended carer stays one, also after a restart', () async {
      final (_, ute) = await join({
        'memberIds': [lena.id],
      });
      app.api.endExpiredCare(now: now.add(const Duration(days: 4)));
      final again = CareAccess(
        app.db,
        accounts: app.accounts,
        records: app.records,
      );
      expect(again.isCarer(ute.id), isTrue);
      expect(again.isActive(ute.id), isFalse);
    });

    test('a notification token ends at the end as well', () async {
      final (token, ute) = await join({
        'memberIds': [lena.id],
      });
      final (created, json) = await call(
        token,
        'POST',
        'api/notifications/device-token',
        {'device': 'Handy'},
      );
      expect(created, 201, reason: '$json');
      final notify = json['token'] as String;
      app.db.execute('UPDATE care_access SET ends_at = ? WHERE member_id = ?', [
        now.subtract(const Duration(minutes: 1)).millisecondsSinceEpoch,
        ute.id,
      ]);
      final (status, answer) = await call(
        notify,
        'GET',
        'api/notifications?after=0',
      );
      expect((status, answer['error']), (401, 'care_ended'));
      expect(app.accounts.byId(ute.id), isNull);
    });
  });

  group('what is shared, each time anew', () {
    test(
      'before it begins only the period and the children\'s names',
      () async {
        await seed();
        final (token, _) = await join({
          'from': instant(now.add(const Duration(days: 55))),
          'until': instant(now.add(const Duration(days: 80))),
          'childIds': ['mia'],
          'memberIds': [lena.id],
          'contactIds': ['nachbarin'],
          'emergency': true,
          'medicationIds': ['med-mia'],
        });
        final early = await sheet(token);
        expect(early.children.map((c) => c.name), ['Mia', 'Lena']);
        expect(early.children.first.emergency, isNull);
        expect(early.children.first.birthDate, isNull);
        expect(early.children.first.doctor, isNull);
        expect(early.medications, isEmpty);
        expect(early.contacts, isEmpty);
        expect(early.appointments, isEmpty);
        final text = jsonEncode(early.toJson());
        // The phone numbers in full: a random id may hold "040".
        for (final hidden in [
          'Erdnüsse',
          'Asthma',
          'Salbutamol',
          '040 123',
          '040 456',
          '040 789',
        ]) {
          expect(text, isNot(contains(hidden)), reason: hidden);
        }
        // From the beginning on, what was ticked.
        final ute = app.accounts.byId(app.care.all().single.memberId)!;
        final begun = app.care.sheet(
          ute.id,
          location: app.location,
          now: now.add(const Duration(days: 56)),
        );
        expect(begun.children.first.emergency?.allergies, 'Erdnüsse');
        expect(begun.medications.single.name, 'Salbutamol');
        expect(begun.contacts.single.name, 'Nachbarin');
      },
    );

    test('only what the admin who set it up may still see', () async {
      await seed();
      // Tom's own contact, which Sarah does not see, as Mia's doctor.
      await sync(
        tokens[tom.id]!,
        changes: [
          record(
            Collections.contacts,
            'toms-doc',
            {'name': 'Toms Psychiater', 'phone': '040 999'},
            audience: [tom.id],
          ),
          record(
            Collections.children,
            'mia',
            {
              'name': 'Mia',
              'birthDate': '2022-04-05',
              'guardianIds': [sarah.id, tom.id],
              'emergency': {
                'allergies': 'Erdnüsse',
                'doctorContactId': 'toms-doc',
              },
            },
            audience: [sarah.id, tom.id],
          ),
        ],
      );
      await sync(
        tokens[sarah.id]!,
        changes: [
          record(
            Collections.medications,
            'med-mia',
            {
              'name': 'Salbutamol',
              'start': '2026-01-01',
              'careIds': [sarah.id, tom.id],
            },
            audience: [sarah.id, tom.id],
          ),
        ],
      );
      final (token, _) = await join({
        'childIds': ['mia'],
        'contactIds': ['nachbarin'],
        'emergency': true,
        'medicationIds': ['med-mia'],
      });
      var s = await sheet(token);
      expect(s.children.single.emergency?.allergies, 'Erdnüsse');
      expect(s.children.single.doctor, isNull, reason: 'Tom\'s only');
      expect(jsonEncode(s.toJson()), isNot(contains('Psychiater')));
      expect(s.contacts.single.name, 'Nachbarin');
      expect(s.medications.single.name, 'Salbutamol');

      // Sarah later keeps the neighbour and the plan to herself.
      await sync(
        tokens[sarah.id]!,
        changes: [
          record(
            Collections.contacts,
            'nachbarin',
            {'name': 'Nachbarin', 'phone': '040 456'},
            audience: [sarah.id],
          ),
        ],
      );
      // The plan Tom saw too is now Sarah's alone.
      await sync(
        tokens[sarah.id]!,
        changes: [
          record(
            Collections.medications,
            'med-mia',
            {
              'name': 'Salbutamol',
              'start': '2026-01-01',
              'careIds': [sarah.id],
            },
            audience: [sarah.id],
          ),
        ],
      );
      s = await sheet(token);
      expect(s.contacts, isEmpty);
      expect(s.medications, isEmpty);
    });

    test(
      'a child who became an adult, an admin who no longer is one',
      () async {
        await seed();
        // Sarah's own, which Tom does not see.
        await sync(
          tokens[sarah.id]!,
          changes: [
            record(
              Collections.contacts,
              'sarahs',
              {'name': 'Sarahs Freundin', 'phone': '040 111'},
              audience: [sarah.id],
            ),
          ],
        );
        final (token, _) = await join({
          'memberIds': [lena.id],
          'contactIds': ['nachbarin', 'sarahs'],
        });
        var s = await sheet(token);
        expect(s.appointments.map((a) => a.eventId), contains('lena-sport'));
        expect(s.contacts.map((c) => c.name), ['Nachbarin', 'Sarahs Freundin']);
        app.accounts.update(lena.id, role: MemberRole.adult);
        s = await sheet(token);
        expect(s.children, isEmpty);
        expect(s.appointments, isEmpty);
        // Sarah hands the administration to Tom: what he may see stays.
        app.accounts.update(tom.id, isAdmin: true);
        app.accounts.update(sarah.id, isAdmin: false);
        s = await sheet(token);
        expect(s.contacts.map((c) => c.name), ['Nachbarin']);
      },
    );

    test(
      'nothing of yesterday; a record that does not read is left out',
      () async {
        await seed();
        final (status, json) = await call(
          tokens[sarah.id],
          'POST',
          'api/admin/care',
          {
            'from': instant(now.subtract(const Duration(days: 3650))),
            'until': instant(now.add(const Duration(days: 3))),
            'memberIds': [lena.id],
          },
        );
        expect((status, json['error']), (400, 'invalid_period'));
        final (token, _) = await join({
          'from': instant(now.subtract(const Duration(hours: 20))),
          'memberIds': [lena.id],
        });
        app.db.execute(
          'INSERT INTO records (collection, id, data, deleted, updated_at, '
          'updated_by, rev) VALUES (?, ?, ?, 0, 1, ?, ?)',
          [
            Collections.events,
            'broken',
            jsonEncode({'title': 42, 'start': 'x', 'memberIds': 'y'}),
            sarah.id,
            999999,
          ],
        );
        final s = await sheet(token);
        final today = DateTime(now.year, now.month, now.day);
        expect(s.appointments, isNotEmpty);
        for (final a in s.appointments) {
          expect(a.end.isAfter(today), isTrue, reason: a.title);
        }
        expect(s.appointments.map((a) => a.eventId), contains('lena-sport'));
      },
    );

    test('only adult admins set it up or move its end', () async {
      await seed();
      final (_, ute) = await join({
        'memberIds': [lena.id],
      });
      app.accounts.update(ben.id, isAdmin: true);
      final (created, json) = await call(
        tokens[ben.id],
        'POST',
        'api/admin/care',
        {
          'until': instant(now.add(const Duration(days: 3))),
          'memberIds': [lena.id],
          'familyEvents': true,
        },
      );
      expect((created, json['error']), (403, 'forbidden'));
      final (moved, _) = await call(
        tokens[ben.id],
        'PATCH',
        'api/admin/care/${ute.id}',
        {'until': instant(now.add(const Duration(days: 5)))},
      );
      expect(moved, 403);
    });

    test('a carer learns names, not user names or admin rights', () async {
      final (token, _) = await join({
        'memberIds': [lena.id],
      });
      final (_, json) = await call(token, 'GET', 'api/members');
      final others = [
        for (final m in (json['members'] as List).cast<Map<String, Object?>>())
          if (m['id'] != app.care.all().single.memberId) m,
      ];
      expect(others, isNotEmpty);
      for (final m in others) {
        expect(m['username'], '');
        expect(m['isAdmin'], isFalse);
      }
      expect(jsonEncode(json), isNot(contains('"sarah"')));
    });

    test('names are at most 80 characters, also in invitations', () async {
      final long = 'x' * 81;
      for (final path in ['api/admin/care', 'api/admin/invites']) {
        final (status, json) = await call(tokens[sarah.id], 'POST', path, {
          'displayName': long,
          'role': 'adult',
          'until': instant(now.add(const Duration(days: 3))),
          'memberIds': [lena.id],
        });
        expect((status, json['error']), (400, 'invalid_name'), reason: path);
      }
      final (renamed, json) = await call(
        tokens[sarah.id],
        'PATCH',
        'api/admin/users/${tom.id}',
        {'displayName': long},
      );
      expect((renamed, json['error']), (400, 'invalid_name'));
      final (ok, _) = await call(
        tokens[sarah.id],
        'PATCH',
        'api/admin/users/${tom.id}',
        {'displayName': 'x' * 80},
      );
      expect(ok, 200);
    });
  });

  group('accounts that go', () {
    /// A request of [token] whose body is still on the way.
    (FutureOr<Response>, StreamController<List<int>>) pending(
      String method,
      String path, {
      String? token,
      Map<String, String> headers = const {},
    }) {
      final body = StreamController<List<int>>();
      final response = app.handler(
        Request(
          method,
          Uri.parse('http://famio.test/$path'),
          headers: {
            'authorization': ?(token == null ? null : 'Bearer $token'),
            'content-type': 'application/json',
            ...headers,
          },
          body: body.stream,
        ),
      );
      return (response, body);
    }

    Future<Response> send(
      (FutureOr<Response>, StreamController<List<int>>) request,
      Object body,
    ) async {
      final (response, stream) = request;
      stream.add(utf8.encode(body is String ? body : jsonEncode(body)));
      await stream.close();
      return response;
    }

    test(
      'another member deleted narrows nothing; one kept out still does',
      () async {
        final oma = app.accounts.create(username: 'oma', displayName: 'Oma');
        SyncRecord mia(List<String> audience) =>
            record(Collections.children, 'mia', {
              'name': 'Mia',
              'birthDate': '2022-04-05',
              'guardianIds': [sarah.id, oma.id],
              'emergency': {'allergies': 'Erdnüsse'},
            }, audience: audience);
        await sync(
          tokens[sarah.id]!,
          changes: [
            mia([sarah.id, tom.id, oma.id]),
          ],
        );
        final (token, _) = await join({
          'childIds': ['mia'],
          'emergency': true,
        });
        expect(
          (await sheet(token)).children.single.emergency?.allergies,
          'Erdnüsse',
        );
        final (deleted, _) = await call(
          tokens[sarah.id],
          'DELETE',
          'api/admin/users/${oma.id}',
        );
        expect(deleted, 200);
        expect(
          app.records.get(Collections.children, 'mia')!.visibleTo,
          isNot(contains(oma.id)),
        );
        expect(
          (await sheet(token)).children.single.emergency?.allergies,
          'Erdnüsse',
        );
        // Tom, who is still there, no longer sees Mia: she is no longer shared.
        // (After the server's own change at the deletion, by the clock.)
        await sync(
          tokens[sarah.id]!,
          changes: [
            mia(
              [sarah.id],
            ).copyWith(updatedAt: DateTime.now().millisecondsSinceEpoch + 1000),
          ],
        );
        expect(app.records.get(Collections.children, 'mia')!.visibleTo, [
          sarah.id,
        ]);
        expect((await sheet(token)).children, isEmpty);
      },
    );

    test('a name from before the limit can be kept, not set anew', () async {
      final long = 'L' * 100;
      app.db.execute('UPDATE users SET display_name = ? WHERE id = ?', [
        long,
        tom.id,
      ]);
      final (me, _) = await call(tokens[tom.id], 'PATCH', 'api/me', {
        'displayName': long,
        'color': 0xFF112233,
      });
      expect(me, 200);
      final (admin, _) = await call(
        tokens[sarah.id],
        'PATCH',
        'api/admin/users/${tom.id}',
        {'displayName': long, 'username': 'tom', 'color': 0xFF112233},
      );
      expect(admin, 200);
      final (other, json) = await call(tokens[tom.id], 'PATCH', 'api/me', {
        'displayName': 'M' * 100,
      });
      expect((other, json['error']), (400, 'invalid_name'));
      // An invitation from before the limit: cut when someone joins.
      final (_, invite) = await call(
        tokens[sarah.id],
        'POST',
        'api/admin/invites',
        {'displayName': 'Oma', 'role': 'adult'},
      );
      app.db.execute('UPDATE invites SET display_name = ?', ['O' * 100]);
      final (joined, session) = await call(null, 'POST', 'api/auth/invite', {
        'code': invite['code'],
        'username': 'oma',
        'password': 'ruhige-wiese-42',
      });
      expect(joined, 200, reason: '$session');
      expect(
        ((session['member'] as Map)['displayName'] as String).length,
        Accounts.maxDisplayName,
      );
    });

    test(
      'writes on the way when the access ends: 401, nothing stored',
      () async {
        for (final (method, path, body) in [
          ('PUT', 'api/me/quiet-hours', {'from': '22:00', 'to': '07:00'}),
          (
            'PUT',
            'api/me/notice-kinds',
            {
              'off': ['chat'],
            },
          ),
          ('POST', 'api/notifications/device-token', {'device': 'Handy'}),
          ('PATCH', 'api/me', {'displayName': 'Ute X'}),
          (
            'POST',
            'api/me/web-push',
            {
              'endpoint': 'https://fcm.googleapis.com/fcm/send/x',
              'keys': {'p256dh': 'BAAA', 'auth': 'AAAA'},
            },
          ),
        ]) {
          final (token, ute) = await join({
            'memberIds': [lena.id],
          });
          final request = pending(method, path, token: token);
          await Future<void>.delayed(const Duration(milliseconds: 20));
          app.api.endExpiredCare(now: now.add(const Duration(days: 4)));
          final response = await send(request, body);
          expect(response.statusCode, 401, reason: path);
          expect(
            jsonDecode(await response.readAsString())['error'],
            'care_ended',
            reason: path,
          );
          expect(app.accounts.byId(ute.id), isNull);
          // The next one joins anew.
          app.db.execute('DELETE FROM users WHERE username = ?', ['ute']);
        }
      },
    );

    test('a calendar app of a member deleted meanwhile stores nothing and '
        'says so', () async {
      final (status, password) = await call(
        tokens[tom.id],
        'POST',
        'api/me/app-passwords',
        {'name': 'iPhone'},
      );
      expect(status, 201, reason: '$password');
      final basic = base64.encode(utf8.encode('tom:${password['secret']}'));
      final request = pending(
        'PUT',
        'dav/calendars/tom/famio/neu.ics',
        headers: {
          'authorization': 'Basic $basic',
          'content-type': 'text/calendar; charset=utf-8',
        },
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      final (deleted, _) = await call(
        tokens[sarah.id],
        'DELETE',
        'api/admin/users/${tom.id}',
      );
      expect(deleted, 200);
      final response = await send(
        request,
        'BEGIN:VCALENDAR\r\nVERSION:2.0\r\nBEGIN:VEVENT\r\nUID:neu\r\n'
        'DTSTART:20261210T090000Z\r\nDTEND:20261210T100000Z\r\n'
        'SUMMARY:Nach dem Löschen\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n',
      );
      expect(response.statusCode, 401);
      expect(app.records.get(Collections.events, 'neu'), isNull);
    });

    test('a member\'s role is looked up once per question', () async {
      await sync(
        tokens[sarah.id]!,
        changes: [
          for (var i = 0; i < 50; i++)
            record(Collections.notes, 'n$i', {'title': 'Notiz $i'}),
        ],
      );
      var lookups = 0;
      final counting = RecordStore(
        app.db,
        memberIds: () => [for (final m in app.accounts.members()) m.id],
        roleOf: (id) {
          lookups++;
          return app.accounts.roleOf(id);
        },
      );
      counting.canAccess(app.records.get(Collections.notes, 'n1')!, tom.id);
      expect(lookups, 1);
      lookups = 0;
      expect(
        counting.all(Collections.notes, visibleToMember: tom.id).length,
        greaterThanOrEqualTo(50),
      );
      expect(lookups, 1);
    });

    test(
      'WebSockets: none for a care access; closed when the account goes',
      () async {
        final server = await io.serve(
          app.handler,
          InternetAddress.loopbackIPv4,
          0,
        );
        try {
          final (token, _) = await join({
            'memberIds': [lena.id],
          });
          final (ticket, _) = await call(token, 'POST', 'api/ws/ticket');
          expect(ticket, 403);
          final ws = IOWebSocketChannel.connect(
            Uri.parse('ws://localhost:${server.port}/api/ws'),
            headers: {'authorization': 'Bearer ${tokens[tom.id]}'},
          );
          final done = Completer<void>();
          ws.stream.listen((_) {}, onDone: done.complete);
          await ws.ready;
          await Future<void>.delayed(const Duration(milliseconds: 50));
          expect(app.hub.connectedClients, 1);
          await call(tokens[sarah.id], 'DELETE', 'api/admin/users/${tom.id}');
          await done.future.timeout(const Duration(seconds: 2));
          expect(app.hub.connectedClients, 0);
        } finally {
          await server.close(force: true);
        }
      },
    );

    test('the apps hear of an offered care access and its withdrawal: they '
        'tell who will see an entry (#722)', () async {
      await seed();
      final server = await io.serve(
        app.handler,
        InternetAddress.loopbackIPv4,
        0,
      );
      try {
        final ws = IOWebSocketChannel.connect(
          Uri.parse('ws://localhost:${server.port}/api/ws'),
          headers: {'authorization': 'Bearer ${tokens[tom.id]}'},
        );
        final hints = StreamIterator(
          ws.stream
              .map((m) => (jsonDecode(m as String) as Map)['type'])
              .where((type) => type == 'members')
              .timeout(const Duration(seconds: 2)),
        );
        await ws.ready;
        final heard = hints.moveNext();
        await Future<void>.delayed(const Duration(milliseconds: 50));
        final (status, invite) = await call(
          tokens[sarah.id],
          'POST',
          'api/admin/care',
          {
            'until': instant(now.add(const Duration(days: 1))),
            'childIds': ['mia'],
          },
        );
        expect(status, 201);
        expect(await heard, isTrue);
        final again = hints.moveNext();
        await call(
          tokens[sarah.id],
          'DELETE',
          'api/admin/invites/${invite['id']}',
        );
        expect(await again, isTrue);
        await hints.cancel();
        await ws.sink.close();
      } finally {
        await server.close(force: true);
      }
    });

    test('a care access ends as one also when the admin removes it or '
        'deletes all', () async {
      app.accounts.update(tom.id, isAdmin: true);
      final (token, ute) = await join({
        'memberIds': [lena.id],
      });
      final before = app.notices.latest(tom.id);
      final (deleted, _) = await call(
        tokens[sarah.id],
        'DELETE',
        'api/admin/users/${ute.id}',
      );
      expect(deleted, 200);
      expect((await call(token, 'GET', 'api/me')).$2['error'], 'care_ended');
      expect(
        app.notices.after(tom.id, before).single['title'],
        'Betreuung beendet',
      );
      expect(app.care.isActive(ute.id), isFalse);

      final (again, _) = await join({
        'memberIds': [lena.id],
      });
      final (wiped, json) = await call(
        tokens[sarah.id],
        'POST',
        'api/admin/wipe',
        {'confirm': FamioApi.wipeConfirmation, 'removeMembers': true},
      );
      expect(wiped, 200, reason: '$json');
      final (_, list) = await call(tokens[sarah.id], 'GET', 'api/admin/care');
      expect(list['care'], isEmpty);
      expect((await call(again, 'GET', 'api/me')).$2['error'], 'care_ended');
    });

    test('an admin who is none any more when the body arrives changes '
        'nothing', () async {
      app.accounts.update(tom.id, isAdmin: true);
      await seed();
      Future<int> demotedMeanwhile(
        String method,
        String path,
        Object body,
      ) async {
        app.accounts.update(sarah.id, isAdmin: true);
        final request = pending(method, path, token: tokens[sarah.id]);
        await Future<void>.delayed(const Duration(milliseconds: 20));
        app.accounts.update(sarah.id, isAdmin: false);
        return (await send(request, body)).statusCode;
      }

      expect(
        await demotedMeanwhile('PATCH', 'api/admin/users/${lena.id}', {
          'role': 'adult',
        }),
        403,
      );
      expect(app.accounts.byId(lena.id)!.role, MemberRole.child);
      expect(
        await demotedMeanwhile('POST', 'api/admin/users', {
          'username': 'neu',
          'displayName': 'Neu',
          'password': 'ruhige-wiese-42',
        }),
        403,
      );
      expect(
        app.accounts.members().map((m) => m.username),
        isNot(contains('neu')),
      );
      expect(
        await demotedMeanwhile('PUT', 'api/admin/users/${ben.id}/password', {
          'password': 'ruhige-wiese-99',
        }),
        403,
      );
      expect(
        await demotedMeanwhile('POST', 'api/admin/wipe', {
          'confirm': FamioApi.wipeConfirmation,
        }),
        403,
      );
      expect(app.records.get(Collections.notes, 'note'), isNotNull);
    });
  });
}
