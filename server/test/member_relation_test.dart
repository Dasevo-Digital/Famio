// How the family calls a member („Oma“) is kept per member, set by an
// administrator, and shown with the name, also in notices (#623). It
// changes no rights.
import 'dart:convert';
import 'dart:io';

import 'package:famio_server/famio_server.dart';
import 'package:famio_shared/famio_shared.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shelf/shelf_io.dart' as io;
import 'package:test/test.dart';

void main() {
  late FamioServerApp app;
  late HttpServer server;
  late Uri base;
  final pushed = <Map<String, Object?>>[];

  setUp(() async {
    pushed.clear();
    app = FamioServerApp.inMemory(
      httpClient: MockClient((request) async {
        pushed.add((jsonDecode(request.body) as Map).cast());
        return http.Response('{}', 200);
      }),
    );
    server = await io.serve(app.handler, InternetAddress.loopbackIPv4, 0);
    base = Uri.parse('http://localhost:${server.port}');
  });

  tearDown(() async {
    await server.close(force: true);
    await app.close();
  });

  Future<(int, Map<String, Object?>)> call(
    String method,
    String path, {
    Object? body,
    String? token,
  }) async {
    final request = http.Request(method, base.resolve(path))
      ..headers['content-type'] = 'application/json';
    if (token != null) request.headers['authorization'] = 'Bearer $token';
    if (body != null) request.body = jsonEncode(body);
    final response = await http.Response.fromStream(await request.send());
    return (
      response.statusCode,
      (jsonDecode(response.body) as Map).cast<String, Object?>(),
    );
  }

  /// Admin "mama" and guest "ute"; returns (adminToken, uteToken, uteId).
  Future<(String, String, String)> family() async {
    final (_, setup) = await call(
      'POST',
      '/api/auth/setup',
      body: {
        'username': 'mama',
        'displayName': 'Mama',
        'password': 'tulpe-regal-7',
        'setupCode': app.setupCode,
      },
    );
    final admin = setup['token'] as String;
    final (status, ute) = await call(
      'POST',
      '/api/admin/users',
      token: admin,
      body: {
        'username': 'ute',
        'displayName': 'Ute',
        'password': 'ute-wolke-5',
        'role': 'guest',
      },
    );
    expect(status, 201, reason: '$ute');
    final (_, login) = await call(
      'POST',
      '/api/auth/login',
      body: {'username': 'ute', 'password': 'ute-wolke-5'},
    );
    return (admin, login['token'] as String, ute['id'] as String);
  }

  Future<FamilyMember> member(String token, String id) async {
    final (status, body) = await call('GET', '/api/members', token: token);
    expect(status, 200);
    return [
      for (final m in body['members'] as List)
        FamilyMember.fromJson((m as Map).cast()),
    ].firstWhere((m) => m.id == id);
  }

  test('an administrator sets it, everyone sees it with the name', () async {
    final (admin, ute, uteId) = await family();
    final (status, body) = await call(
      'PATCH',
      '/api/admin/users/$uteId',
      token: admin,
      body: {'relation': '  Oma  '},
    );
    expect(status, 200, reason: '$body');
    expect(body['relation'], 'Oma');
    final seen = await member(ute, uteId);
    expect(seen.relation, 'Oma');
    expect(seen.name, 'Oma Ute');
    // Only a label: still a guest, still no administrator.
    expect(seen.role, MemberRole.guest);
    expect(seen.isAdmin, isFalse);

    // Other changes keep it; an empty text removes it.
    await call(
      'PATCH',
      '/api/admin/users/$uteId',
      token: admin,
      body: {'displayName': 'Ute M.'},
    );
    expect((await member(admin, uteId)).name, 'Oma Ute M.');
    await call(
      'PATCH',
      '/api/admin/users/$uteId',
      token: admin,
      body: {'relation': ''},
    );
    expect((await member(admin, uteId)).relation, isNull);
  });

  test('wrong values are refused, members cannot set their own', () async {
    final (admin, ute, uteId) = await family();
    final (long, longBody) = await call(
      'PATCH',
      '/api/admin/users/$uteId',
      token: admin,
      body: {'relation': 'x' * 31},
    );
    expect(long, 400);
    expect(longBody['error'], 'invalid_relation');
    final (number, _) = await call(
      'PATCH',
      '/api/admin/users/$uteId',
      token: admin,
      body: {'relation': 7},
    );
    expect(number, 400);
    final (own, _) = await call(
      'PATCH',
      '/api/me',
      token: ute,
      body: {'relation': 'Chefin'},
    );
    expect(own, 200);
    expect((await member(admin, uteId)).relation, isNull);
  });

  test('notices name the member with the relation', () async {
    final (admin, _, uteId) = await family();
    await call(
      'PATCH',
      '/api/admin/users/$uteId',
      token: admin,
      body: {'relation': 'Oma'},
    );
    final mama = app.accounts.members().firstWhere((m) => m.username == 'mama');
    await app.push.add(
      mama.id,
      name: 'Handy',
      url: 'https://push.example/famio-mama',
      details: true,
    );
    pushed.clear();
    app.push.stored(uteId, [
      (
        SyncRecord(
          collection: Collections.chatMessages,
          id: 'm1',
          data: {
            'chatId': 'family',
            'authorId': uteId,
            'text': 'Ich hole die Kinder ab',
            'sentAt': '2026-11-30T10:00:00.000Z',
          },
          updatedAt: DateTime.now().millisecondsSinceEpoch,
        ),
        null,
      ),
    ]);
    await app.push.idle;
    expect(pushed, hasLength(1));
    expect(pushed.single['title'], 'Oma Ute · Familie');
  });
}
