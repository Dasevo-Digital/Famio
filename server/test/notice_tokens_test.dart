import 'dart:convert';
import 'dart:io';

import 'package:famio_server/famio_server.dart';
import 'package:famio_shared/famio_shared.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

/// A phone's background service fetches notifications with a token of its
/// own. It belongs to the app's sign-in on that phone and ends with it
/// (#718).
void main() {
  late FamioServerApp app;
  late FamilyMember mama, papa;
  const pixel = 'android (Pixel)', tablet = 'android (Tablet)';

  setUp(() async {
    app = FamioServerApp.inMemory();
    mama = app.accounts.create(
      username: 'mama',
      displayName: 'Mama',
      isAdmin: true,
    );
    papa = app.accounts.create(username: 'papa', displayName: 'Papa');
    await app.accounts.setPassword(papa.id, 'alt-Kennwort-17', check: false);
  });
  tearDown(() async {
    await app.close();
    Directory(app.dataDir).deleteSync(recursive: true);
  });

  Future<(int, Map<String, Object?>)> call(
    String method,
    String token,
    String path, [
    Object? body,
  ]) async {
    final r = await app.handler(
      Request(
        method,
        Uri.parse('http://famio.test/$path'),
        headers: {
          'authorization': 'Bearer $token',
          if (body != null) 'content-type': 'application/json',
        },
        body: body == null ? null : jsonEncode(body),
      ),
    );
    return (
      r.statusCode,
      (jsonDecode(await r.readAsString()) as Map).cast<String, Object?>(),
    );
  }

  String signIn(FamilyMember who, String device) =>
      app.accounts.createSession(who.id, device: device);

  /// The service's token, set up by the app signed in with [session].
  Future<String> notices(String session, String device) async {
    final (status, body) = await call(
      'POST',
      session,
      'api/notifications/device-token',
      {'device': device},
    );
    expect(status, 201);
    return body['token'] as String;
  }

  /// One set up by a server before this.
  String oldNotices(FamilyMember who, String device) =>
      app.accounts.createSession(
        who.id,
        device: '$device · Benachrichtigungen',
        scope: Accounts.noticeScope,
      );

  Future<bool> works(String token) async =>
      (await call('GET', token, 'api/notifications')).$1 == 200;

  Future<List<DeviceSession>> devices(String session) async => [
    for (final s
        in (await call('GET', session, 'api/me/sessions')).$2['sessions']
            as List)
      DeviceSession.fromJson((s as Map).cast()),
  ];

  test(
    'signing a phone out ends its notifications, not those of others',
    () async {
      final laptop = signIn(papa, 'macos (Laptop)');
      final phone = signIn(papa, pixel), other = signIn(papa, pixel);
      final ofPhone = await notices(phone, pixel);
      final ofOther = await notices(other, pixel);
      final list = await devices(laptop);
      expect(
        list.map((s) => s.device),
        unorderedEquals(['macos (Laptop)', pixel, pixel]),
      );

      await call(
        'DELETE',
        laptop,
        'api/me/sessions/${app.accounts.sessionIdOf(phone)}',
      );
      expect(await works(ofPhone), isFalse);
      expect(await works(ofOther), isTrue);

      // By an admin, who sees the same list.
      final admin = signIn(mama, 'Web');
      final (_, body) = await call('GET', admin, 'api/admin/users');
      final user = (body['users'] as List)
          .cast<Map<Object?, Object?>>()
          .firstWhere((u) => (u['sessions'] as List).length == 2);
      expect(
        jsonEncode(user['sessions']),
        isNot(contains('Benachrichtigungen')),
      );
      final (_, done) = await call(
        'DELETE',
        admin,
        'api/admin/users/${papa.id}/sessions/${app.accounts.sessionIdOf(other)}',
      );
      expect(done['signedOut'], 1);
      expect(await works(ofOther), isFalse);
    },
  );

  test('however the sign-in of the app ends', () async {
    // The app itself.
    var phone = signIn(papa, pixel);
    var token = await notices(phone, pixel);
    await call('POST', phone, 'api/auth/logout');
    expect(await works(token), isFalse);

    // Unused for too long, also before the clean-up.
    phone = signIn(papa, pixel);
    token = await notices(phone, pixel);
    app.db.execute(
      'UPDATE sessions SET last_seen = 0 WHERE scope IS NULL AND user_id = ?',
      [papa.id],
    );
    expect(await works(token), isFalse);
    app.accounts.deleteExpiredSessions();
    expect(app.accounts.sessionCount, 0);

    // A new password on another device; that one's own stay.
    phone = signIn(papa, pixel);
    final changing = signIn(papa, tablet);
    token = await notices(phone, pixel);
    final kept = await notices(changing, tablet);
    final old = oldNotices(papa, tablet);
    final (status, body) = await call('PUT', changing, 'api/me/password', {
      'currentPassword': 'alt-Kennwort-17',
      'newPassword': 'Fahrrad-Wolke-93',
    });
    expect(status, 200);
    // The phone and the access nobody claimed; not the phone's twice.
    expect(body['signedOut'], 2);
    expect(await works(token), isFalse);
    expect(await works(kept), isTrue);
    expect(await works(old), isFalse);
  });

  test(
    'one from before shows as what it is, until the app claims it',
    () async {
      final laptop = signIn(papa, 'macos (Laptop)');
      final phone = signIn(papa, pixel);
      final token = oldNotices(papa, pixel);
      var list = await devices(laptop);
      expect(
        list.where((s) => s.notices).single.device,
        '$pixel · Benachrichtigungen',
      );

      expect(
        (await call('POST', phone, 'api/notifications/device-token/link', {
          'token': token,
        })).$1,
        200,
      );
      list = await devices(laptop);
      expect(list, hasLength(2));
      expect(list.any((s) => s.notices), isFalse);
      await call(
        'DELETE',
        laptop,
        'api/me/sessions/${app.accounts.sessionIdOf(phone)}',
      );
      expect(await works(token), isFalse);

      // Nobody claims what is not theirs or is no such token.
      final mamas = signIn(mama, pixel);
      for (final wrong in [oldNotices(papa, tablet), 'made up', laptop, null]) {
        final (status, body) = await call(
          'POST',
          mamas,
          'api/notifications/device-token/link',
          {'token': wrong},
        );
        expect((status, body['error']), (404, 'unknown_token'));
      }
    },
  );

  test('one nobody claimed goes with the device of its name', () async {
    final laptop = signIn(papa, 'macos (Laptop)');
    final phone = signIn(papa, pixel);
    final token = oldNotices(papa, pixel);
    final ofTablet = oldNotices(papa, tablet);
    final mamas = oldNotices(mama, pixel);
    await call(
      'DELETE',
      laptop,
      'api/me/sessions/${app.accounts.sessionIdOf(phone)}',
    );
    expect(await works(token), isFalse);
    expect(await works(ofTablet), isTrue);
    expect(await works(mamas), isTrue);
    // Or by itself.
    await call(
      'DELETE',
      laptop,
      'api/me/sessions/${app.accounts.sessionIdOf(ofTablet)}',
    );
    expect(await works(ofTablet), isFalse);
    expect(await works(mamas), isTrue);
  });
}
