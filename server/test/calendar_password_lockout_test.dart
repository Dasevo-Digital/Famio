import 'dart:convert';
import 'dart:io';

import 'package:famio_server/famio_server.dart';
import 'package:famio_shared/famio_shared.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

/// A calendar app that goes on asking with a password that no longer holds
/// must not keep the household out (#719). All requests come from one
/// address here.
void main() {
  const password = 'tulpe-regal-7';
  late DateTime now;
  late FamioServerApp app;
  late FamilyMember papa;

  setUp(() async {
    now = DateTime(2027, 1, 4, 6);
    app = FamioServerApp.inMemory(throttle: LoginThrottle(clock: () => now));
    papa = app.accounts.create(
      username: 'papa',
      displayName: 'Papa',
      isAdmin: true,
    );
    await app.accounts.setPassword(papa.id, password, check: false);
  });
  tearDown(() async {
    await app.close();
    Directory(app.dataDir).deleteSync(recursive: true);
  });

  Future<int> calendar(String user, String secret) async => (await app.handler(
    Request(
      'PROPFIND',
      Uri.parse('http://famio.test/dav/'),
      headers: {
        'authorization': 'Basic ${base64.encode(utf8.encode('$user:$secret'))}',
      },
    ),
  )).statusCode;

  Future<(int, Map<String, Object?>)> post(
    String method,
    String path,
    Map<String, Object?> body, {
    String? session,
  }) async {
    final r = await app.handler(
      Request(
        method,
        Uri.parse('http://famio.test/$path'),
        headers: {
          'content-type': 'application/json',
          if (session != null) 'authorization': 'Bearer $session',
        },
        body: jsonEncode(body),
      ),
    );
    return (
      r.statusCode,
      (jsonDecode(await r.readAsString()) as Map).cast<String, Object?>(),
    );
  }

  Future<int> signIn(String user, String password) async => (await post(
    'POST',
    'api/auth/login',
    {'username': user, 'password': password},
  )).$1;

  test('two stale calendars for a day: nobody is kept out', () async {
    for (final name in ['mama', 'oma']) {
      app.accounts.create(username: name, displayName: name);
    }
    final aunt = app.accounts.create(username: 'tante', displayName: 'Tante');
    await app.accounts.setPassword(aunt.id, password, check: false);
    final session = app.accounts.createSession(papa.id);
    final (_, good) = app.accounts.createAppPassword(papa.id, name: 'Kalender');
    var refused = 0, tries = 0;
    for (var minute = 0; minute < 24 * 60; minute += 5) {
      now = now.add(const Duration(minutes: 5));
      for (final name in ['mama', 'oma']) {
        // Ended before the server remembered them.
        for (var i = 0; i < 2; i++) {
          expect(await calendar(name, 'altes-app-passwort'), 401);
        }
      }
      if (minute % 10 != 5) continue;
      tries++;
      if (await signIn('papa', password) != 200) refused++;
      final (confirmed, _) = await post('POST', 'api/me/app-passwords', {
        'name': 'x',
        'password': password,
      }, session: session);
      if (confirmed != 201) refused++;
      if (await calendar('papa', good) == 401) refused++;
    }
    expect(tries, 144);
    expect(refused, 0);
    // Nor somebody who signs in from here for the first time.
    expect(await signIn('tante', password), 200);
  });

  test('a password that was once right does not count at all', () async {
    final kid = app.accounts.create(username: 'kind', displayName: 'Kind');
    final (one, first) = app.accounts.createAppPassword(papa.id, name: 'a');
    final (_, second) = app.accounts.createAppPassword(papa.id, name: 'b');
    final (_, gone) = app.accounts.createAppPassword(kid.id, name: 'c');
    app.accounts.deleteAppPassword(papa.id, one.id);
    final session = app.accounts.createSession(papa.id);
    final (status, body) = await post('PUT', 'api/me/password', {
      'currentPassword': password,
      'newPassword': 'Fahrrad-Wolke-93',
    }, session: session);
    expect((status, body['appPasswords']), (200, 1));
    app.accounts.delete(kid.id);
    for (final (user, secret) in [
      ('papa', first),
      ('papa', second),
      ('kind', gone),
    ]) {
      for (var i = 0; i < 8; i++) {
        now = now.add(const Duration(days: 2));
        expect(await calendar(user, secret), 401);
      }
      expect(app.accounts.wasAppPassword(secret), isTrue);
      expect(app.api.throttle.blockedFor('unknown', '#dav:$user'), isNull);
    }
    expect(app.accounts.wasAppPassword('was-ganz-anderes'), isFalse);
    // Several devices at once neither.
    final old = [
      for (var i = 0; i < 6; i++)
        app.accounts.createAppPassword(papa.id, name: 'Gerät $i').$2,
    ];
    app.accounts.deleteAppPasswords(papa.id);
    for (final secret in old) {
      expect(await calendar('papa', secret), 401);
    }
    expect(app.api.throttle.blockedFor('unknown', '#dav:papa'), isNull);
    // Only for a while, and only as a digest.
    final kept = app.db.select('SELECT * FROM ended_app_passwords');
    expect(kept, hasLength(9));
    expect('$kept', isNot(contains(first)));
    app.db.execute('UPDATE ended_app_passwords SET at = at - ?', [
      const Duration(days: 181).inMilliseconds,
    ]);
    app.accounts.deleteExpiredSessions();
    expect(app.accounts.wasAppPassword(first), isFalse);
  });

  test('trying different ones is slowed down as before', () async {
    for (var i = 0; i < 5; i++) {
      expect(await calendar('papa', 'geraten-$i'), 401);
    }
    expect(app.api.throttle.blockedFor('unknown', '#dav:papa'), isNotNull);
    // Also with the right one, until the wait is over.
    final (_, good) = app.accounts.createAppPassword(papa.id, name: 'a');
    expect(await calendar('papa', good), 401);
    now = now.add(const Duration(seconds: 31));
    expect(await calendar('papa', good), 207);
  });
}
