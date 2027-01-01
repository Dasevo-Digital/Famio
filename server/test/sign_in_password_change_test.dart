import 'dart:convert';
import 'dart:io';

import 'package:famio_server/famio_server.dart';
import 'package:famio_shared/famio_shared.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

/// A sign-in and a password that changes at the same time, the work behind
/// a sign-in that fails, and what the two-factor policy covers (#731).
void main() {
  const old = 'tulpe-regal-7', fresh = 'Fahrrad-Wolke-93';

  /// Enough rounds that checking a password outlasts storing another one.
  const slow = 400000;
  late FamioServerApp app;
  late FamilyMember mama;

  setUp(() {
    app = FamioServerApp.inMemory();
    mama = app.accounts.create(
      username: 'mama',
      displayName: 'Mama',
      isAdmin: true,
    );
  });
  tearDown(() async {
    await app.close();
    Directory(app.dataDir).deleteSync(recursive: true);
  });

  /// [password] as an account of a server with [rounds] keeps it.
  Future<void> keep(FamilyMember who, String password, int rounds) => Accounts(
    app.db,
    iterations: rounds,
  ).setPassword(who.id, password, check: false);

  Future<(int, Map<String, Object?>)> call(
    String method,
    String path, {
    Map<String, Object?>? body,
    String? token,
  }) async {
    final r = await app.handler(
      Request(
        method,
        Uri.parse('http://famio.test/$path'),
        headers: {
          'content-type': 'application/json',
          if (token != null) 'authorization': 'Bearer $token',
        },
        body: body == null ? null : jsonEncode(body),
      ),
    );
    return (
      r.statusCode,
      (jsonDecode(await r.readAsString()) as Map).cast<String, Object?>(),
    );
  }

  Future<(int, Map<String, Object?>)> signIn(String password) => call(
    'POST',
    'api/auth/login',
    body: {'username': 'mama', 'password': password},
  );

  test('a sign-in on its way does not outlive the old password', () async {
    await keep(mama, old, slow);
    final onItsWay = signIn(old);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    await app.accounts.setPassword(mama.id, fresh);
    final (status, body) = await onItsWay;
    expect((status, body['error']), (401, 'invalid_credentials'));
    expect(app.accounts.sessionCount, 0);
    expect((await signIn(fresh)).$1, 200);
  });

  test('nor does one that waits for the second factor', () async {
    await app.accounts.setPassword(mama.id, old, check: false);
    app.mfa.begin(mama.id);
    app.db.execute(
      'UPDATE users SET totp_secret = totp_pending, totp_pending = NULL',
    );
    Future<(int, Map<String, Object?>)> second(Object? challenge) => call(
      'POST',
      'api/auth/login/two-factor',
      body: {
        'challenge': challenge,
        'code': app.mfa.newRecoveryCodes(mama.id).first,
      },
    );
    final (_, first) = await signIn(old);
    await app.accounts.setPassword(mama.id, fresh);
    final (status, body) = await second(first['challenge']);
    expect((status, body['error']), (401, 'challenge_expired'));
    expect(app.accounts.sessionCount, 0);
    final (_, again) = await signIn(fresh);
    expect((await second(again['challenge'])).$1, 200);
  });

  test('a renewed hash never brings the old password back', () async {
    await app.accounts.setPassword(mama.id, old, check: false);
    // A server with more rounds renews it while another password is set.
    final renewing = Accounts(app.db, iterations: slow).verify('mama', old);
    await Future<void>.delayed(const Duration(milliseconds: 60));
    await app.accounts.setPassword(mama.id, fresh);
    await renewing;
    expect(await app.accounts.verify('mama', fresh), isNotNull);
    expect(await app.accounts.verify('mama', old), isNull);
  });

  test('with more rounds the hash is renewed at the next sign-in', () async {
    await app.accounts.setPassword(mama.id, old, check: false);
    final later = Accounts(app.db, iterations: 5000);
    expect((await later.verify('mama', old))?.id, mama.id);
    final hash = app.db.select('SELECT password_hash FROM users').single;
    expect(hash['password_hash'], startsWith(r'pbkdf2_sha256$5000$'));
    expect(later.passwordEpoch(mama.id), 0);
  });

  test('a failed sign-in takes the same work for every name', () async {
    await app.accounts.setPassword(mama.id, old, check: false);
    app.accounts.create(username: 'sso', displayName: 'Nur SSO');
    final kid = app.accounts.create(username: 'kind', displayName: 'Kind');
    await keep(kid, old, 300);
    final work = <String, int>{};
    for (final name in ['mama', 'sso', 'kind', 'niemand']) {
      final before = app.accounts.roundsDone;
      expect(await app.accounts.verify(name, 'falsch!!'), isNull);
      work[name] = app.accounts.roundsDone - before;
    }
    expect(work.values.toSet(), {app.accounts.iterations}, reason: '$work');
  });

  test('positions: the app needs the second factor, the background '
      'service does not', () async {
    final plain = app.accounts.createSession(mama.id, method: 'password');
    final strong = app.accounts.createSession(mama.id, method: 'totp');
    final service = app.accounts.createSession(
      mama.id,
      scope: Accounts.locationScope,
    );
    Future<int> report(String token) async => (await call(
      'POST',
      'api/location/report',
      body: {'fixes': <Object?>[]},
      token: token,
    )).$1;
    expect(await report(plain), 200);
    final (set, _) = await call(
      'PATCH',
      'api/admin/settings',
      body: {'twoFactorRequired': 'all'},
      token: strong,
    );
    expect(set, 200);
    expect(await report(plain), 403);
    expect(await report(strong), 200);
    expect(await report(service), 200);
  });
}
