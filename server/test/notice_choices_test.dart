import 'dart:convert';
import 'dart:io';

import 'package:famio_server/famio_server.dart';
import 'package:famio_server/src/push/push_service.dart';
import 'package:famio_server/src/push/web_push_crypto.dart';
import 'package:famio_shared/famio_shared.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

/// A member switches kinds of notifications off (#344): none of them goes
/// out on any channel – Famio's own push (also the Android service), ntfy,
/// browsers. Emergencies and the account's security always do.
void main() {
  late FamioServerApp app;
  late FamilyMember mama, papa, kid, guest;
  late List<http.Request> sent;
  late Map<String, String> tokens;

  setUp(() async {
    sent = [];
    app = FamioServerApp.inMemory(
      httpClient: MockClient((request) async {
        sent.add(request);
        return http.Response('', 201);
      }),
    );
    mama = app.accounts.create(
      username: 'mama',
      displayName: 'Mama',
      isAdmin: true,
    );
    papa = app.accounts.create(username: 'papa', displayName: 'Papa');
    kid = app.accounts.create(
      username: 'mia',
      displayName: 'Mia',
      role: MemberRole.child,
    );
    guest = app.accounts.create(
      username: 'oma',
      displayName: 'Oma',
      role: MemberRole.guest,
    );
    tokens = {
      for (final m in [mama, papa, kid, guest])
        m.id: app.accounts.createSession(m.id),
    };
    await app.push.add(papa.id, name: 'Handy', url: 'https://ntfy.example/b');
    await app.push.web!.subscribe(
      papa.id,
      endpoint: 'https://fcm.googleapis.com/fcm/send/papa',
      p256dh: b64(VapidKeys.generate().publicKey),
      auth: b64(List.generate(16, (i) => i)),
    );
  });
  tearDown(() async {
    await app.close();
    Directory(app.dataDir).deleteSync(recursive: true);
  });

  Future<(int, Map<String, Object?>)> call(
    FamilyMember who,
    String method,
    String path, [
    Object? body,
  ]) async {
    final response = await app.handler(
      Request(
        method,
        Uri.parse('http://famio.test/$path'),
        headers: {
          'authorization': 'Bearer ${tokens[who.id]}',
          'content-type': 'application/json',
        },
        body: body == null ? null : jsonEncode(body),
      ),
    );
    final text = await response.readAsString();
    await app.push.idle;
    return (
      response.statusCode,
      text.isEmpty
          ? const <String, Object?>{}
          : (jsonDecode(text) as Map).cast<String, Object?>(),
    );
  }

  Future<void> sync(FamilyMember who, List<SyncRecord> changes) async {
    final (status, _) = await call(
      who,
      'POST',
      'api/sync',
      SyncRequest(since: 0, changes: changes).toJson(),
    );
    expect(status, 200);
  }

  Future<void> switchOff(FamilyMember who, List<String> off) async {
    final (status, body) = await call(who, 'PUT', 'api/me/notice-kinds', {
      'off': off,
    });
    expect(status, 200);
    expect(body['off'], off);
  }

  /// What reached Papa: on ntfy, in browsers, in Famio's own push.
  ({int ntfy, int web, int own}) papas() => (
    ntfy: sent.where((r) => r.url.host == 'ntfy.example').length,
    web: sent.where((r) => r.url.host == 'fcm.googleapis.com').length,
    own:
        app.db.select('SELECT COUNT(*) AS n FROM notices WHERE member_id = ?', [
              papa.id,
            ]).first['n']
            as int,
  );

  var n = 0;
  SyncRecord rec(String collection, Map<String, Object?> data, {String? id}) =>
      SyncRecord(
        collection: collection,
        id: id ?? 'r${n++}',
        data: data,
        updatedAt: DateTime.now().millisecondsSinceEpoch + n,
      );

  /// Something that tells Papa of each kind.
  final triggers = <NoticeCategory, Future<void> Function()>{
    NoticeCategory.chat: () => sync(kid, [
      rec(Collections.chatMessages, {
        'chatId': ChatIds.family,
        'authorId': kid.id,
        'text': 'Hallo',
        'sentAt': DateTime.now().toUtc().toIso8601String(),
      }),
    ]),
    NoticeCategory.tasks: () => sync(mama, [
      rec(Collections.tasks, {
        'title': 'Müll',
        'done': false,
        'assigneeId': papa.id,
      }),
    ]),
    NoticeCategory.events: () {
      final start = DateTime.now().add(const Duration(days: 2));
      final id = 'e${n++}';
      return sync(mama, [
        rec(
          Collections.events,
          CalendarEvent(
            id: id,
            title: 'Elternabend',
            start: start,
            end: start.add(const Duration(hours: 1)),
            memberIds: [papa.id],
          ).toData(),
          id: id,
        ),
      ]);
    },
    NoticeCategory.chores: () {
      final id = 'p${n++}';
      return sync(kid, [
        rec(
          Collections.pointEntries,
          PointEntry(
            id: id,
            memberId: kid.id,
            points: 5,
            title: 'Zimmer aufgeräumt',
            kind: PointKind.chore,
            at: DateTime.now(),
            status: PointStatus.pending,
          ).toData(),
          id: id,
        ),
      ]);
    },
    NoticeCategory.places: () async {
      final start = DateTime.now();
      await sync(kid, [
        rec(
          Collections.trips,
          Trip(
            memberId: kid.id,
            placeId: 'school',
            placeName: 'Schule',
            eta: start.add(Duration(minutes: 20 + n++)),
            startedAt: start,
          ).toData(),
          id: kid.id,
        ),
      ]);
    },
    // Mia checks in (#344: "Sicherheit", not "Orte und Standort").
    NoticeCategory.safety: () async {
      final (status, _) = await call(kid, 'POST', 'api/checkin', {
        'note': 'Alles ok ${n++}',
      });
      expect(status, 201);
    },
    NoticeCategory.shopping: () async {
      await sync(mama, [
        rec(Collections.shoppingLists, {'name': 'Einkauf'}, id: 'l1'),
        rec(Collections.shoppingItems, {
          'listId': 'l1',
          'name': 'Milch',
          'checked': false,
        }, id: 'i1'),
      ]);
      app.push.shopArrival(
        papa.id,
        Place(
          id: 'shop${n++}',
          name: 'Markt',
          latitude: 53.5,
          longitude: 10,
          shop: true,
        ),
      );
      await app.push.idle;
    },
    // As the notice of a new version is built (see UpdateNotices).
    NoticeCategory.family: () async {
      app.push.deliver(
        () => PushNotice(
          to: {papa.id},
          title: 'Famio 9.9.9 ist da',
          body: 'Auf einem deiner Geräte läuft noch eine ältere Version.',
          brief: 'Famio 9.9.9 ist da',
          category: NoticeCategory.family,
        ),
        null,
      );
      await app.push.idle;
    },
  };

  test('all kinds are on to begin with', () async {
    final (status, body) = await call(papa, 'GET', 'api/me/notice-kinds');
    expect(status, 200);
    expect(body, {'off': <Object?>[]});
    for (final category in NoticeCategory.values) {
      final before = papas();
      await triggers[category]!();
      final after = papas();
      expect(after.ntfy, greaterThan(before.ntfy), reason: '$category');
      expect(after.web, greaterThan(before.web), reason: '$category');
      expect(after.own, greaterThan(before.own), reason: '$category');
    }
  });

  for (final category in NoticeCategory.values) {
    test('${category.name} switched off: nothing on any channel, the '
        'others still come', () async {
      await switchOff(papa, [category.name]);
      final before = papas();
      await triggers[category]!();
      expect(papas(), before);
      // Another kind still comes.
      final other = NoticeCategory.values.firstWhere((c) => c != category);
      await triggers[other]!();
      final after = papas();
      expect(after.ntfy, greaterThan(before.ntfy));
      expect(after.web, greaterThan(before.web));
      expect(after.own, greaterThan(before.own));
      // On again: it comes again.
      await switchOff(papa, []);
      final again = papas();
      await triggers[category]!();
      expect(papas().own, greaterThan(again.own));
    });
  }

  test('emergencies and the account\'s security always come', () async {
    await switchOff(papa, [for (final c in NoticeCategory.values) c.name]);
    final titles = <String>[];
    final store = app.push.onNotice;
    app.push.onNotice = (ids, notice, quiet) {
      if (ids.contains(papa.id)) titles.add(notice.title);
      store?.call(ids, notice, quiet);
    };
    // Mia's emergency, and its end.
    final (raised, alert) = await call(kid, 'POST', 'api/sos', {
      'latitude': 53.5,
      'longitude': 10.0,
    });
    expect(raised, 201);
    expect(
      (await call(mama, 'POST', 'api/sos/${alert['id']}/resolve')).$1,
      200,
    );
    // Mama rings and asks for a check-in.
    expect((await call(mama, 'POST', 'api/members/${papa.id}/ring')).$1, 200);
    expect(
      (await call(mama, 'POST', 'api/members/${papa.id}/checkin-request')).$1,
      200,
    );
    // A second device signs in as Papa.
    await app.accounts.setPassword(papa.id, 'Gartenzwerg-Laterne-91');
    final login = await app.handler(
      Request(
        'POST',
        Uri.parse('http://famio.test/api/auth/login'),
        headers: {'content-type': 'application/json'},
        body: jsonEncode({
          'username': 'papa',
          'password': 'Gartenzwerg-Laterne-91',
          'device': 'Laptop',
        }),
      ),
    );
    expect(login.statusCode, 200);
    await app.push.idle;
    for (final title in [
      'SOS von Mia',
      'Notfall beendet',
      'sucht dich',
      'Check-in',
      'Neue Anmeldung bei Famio',
    ]) {
      expect(titles, contains(contains(title)));
    }
    final reached = papas();
    expect(reached.ntfy, greaterThanOrEqualTo(5));
    expect(reached.web, greaterThanOrEqualTo(5));
    expect(reached.own, titles.length);
    // But nothing of a kind switched off.
    await triggers[NoticeCategory.chat]!();
    expect(papas().own, reached.own);
  });

  test('arrivals switched off: check-ins, a quiet phone and the battery '
      'still come (#344)', () async {
    await switchOff(papa, ['places']);
    final titles = <String>[];
    final store = app.push.onNotice;
    app.push.onNotice = (ids, notice, quiet) {
      if (ids.contains(papa.id)) titles.add(notice.body);
      store?.call(ids, notice, quiet);
    };
    await triggers[NoticeCategory.safety]!();
    app.sos.deviceSilent(kid, DateTime.now().subtract(const Duration(days: 3)));
    app.sos.batteryReported(kid, 9);
    await app.push.idle;
    expect(titles, [
      contains('Alles ok'),
      contains('kommt kein Standort'),
      contains('Bald kann Famio'),
    ]);
    // An arrival at a place does not.
    await triggers[NoticeCategory.places]!();
    expect(titles, hasLength(3));
  });

  test('"Bitte abholen" always comes, in every language; other check-ins '
      'follow "Sicherheit"', () async {
    await switchOff(papa, ['places', 'safety']);
    final bodies = <String>[];
    final store = app.push.onNotice;
    app.push.onNotice = (ids, notice, quiet) {
      if (ids.contains(papa.id)) bodies.add(notice.body);
      store?.call(ids, notice, quiet);
    };
    for (final note in [
      'Alles ok',
      'Bitte abholen',
      'Please pick me up',
      ' recógeme, por favor ',
      'Bitte abholen, bin am Bahnhof',
    ]) {
      final (status, _) = await call(kid, 'POST', 'api/checkin', {
        'note': note,
      });
      expect(status, 201);
    }
    expect(bodies, [
      'Mia: Bitte abholen',
      'Mia: Please pick me up',
      'Mia: recógeme, por favor',
    ]);
  });

  test(
    'kinds switched off do not count against the notices of a sync',
    () async {
      await switchOff(papa, [NoticeCategory.tasks.name]);
      await sync(mama, [
        for (var i = 0; i < 25; i++)
          rec(Collections.tasks, {
            'title': 'Aufgabe $i',
            'done': false,
            'assigneeId': papa.id,
          }),
      ]);
      // Not even "Weitere Änderungen in Famio".
      expect(papas(), (ntfy: 0, web: 0, own: 0));
    },
  );

  test('everybody changes only their own choice', () async {
    await switchOff(mama, ['chat']);
    // Naming somebody else changes nothing for them.
    final (status, body) = await call(guest, 'PUT', 'api/me/notice-kinds', {
      'off': ['events'],
      'memberId': papa.id,
    });
    expect(status, 200);
    expect(body['off'], ['events']);
    expect((await call(papa, 'GET', 'api/me/notice-kinds')).$2['off'], isEmpty);
    expect((await call(mama, 'GET', 'api/me/notice-kinds')).$2['off'], [
      'chat',
    ]);
    expect((await call(guest, 'GET', 'api/me/notice-kinds')).$2['off'], [
      'events',
    ]);
    expect(app.push.noticeChoices(kid.id).off, isEmpty);
    // Without signing in: nothing.
    final anonymous = await app.handler(
      Request(
        'PUT',
        Uri.parse('http://famio.test/api/me/notice-kinds'),
        headers: {'content-type': 'application/json'},
        body: jsonEncode({'off': <String>[]}),
      ),
    );
    expect(anonymous.statusCode, 401);
  });

  test('unknown kinds are left out', () async {
    final (status, body) = await call(papa, 'PUT', 'api/me/notice-kinds', {
      'off': ['chat', 'sos', 'security', 'bogus', 42, null],
    });
    expect(status, 200);
    expect(body, {
      'off': ['chat'],
    });
    expect((await call(papa, 'GET', 'api/me/notice-kinds')).$2, body);
    // Not a list: all on.
    expect(
      (await call(papa, 'PUT', 'api/me/notice-kinds', {'off': 'chat'})).$2,
      {'off': <Object?>[]},
    );
  });

  test('the choice survives a restart of the service', () async {
    await switchOff(papa, ['places', 'family']);
    final fresh = PushService(
      db: app.db,
      records: app.records,
      accounts: app.accounts,
      location: () => app.location,
    );
    expect(fresh.noticeChoices(papa.id).off, {
      NoticeCategory.places,
      NoticeCategory.family,
    });
    fresh.close();
  });
}
