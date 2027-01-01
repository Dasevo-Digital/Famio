import 'dart:convert';
import 'dart:io';

import 'package:famio_server/famio_server.dart';
import 'package:http/http.dart' as http;
import 'package:shelf/shelf_io.dart' as io;
import 'package:test/test.dart';
import 'package:timezone/timezone.dart' as tz;

/// Protections for sensitive (health) data: transport of credentials,
/// session lifetime, file delivery, CSRF and resource limits.
void main() {
  late FamioServerApp app;
  late HttpServer server;
  late Uri base;
  late String token;
  final audit = <String>[];

  Future<http.Response> send(
    String method,
    String path, {
    Object? body,
    String? auth,
    Map<String, String> headers = const {'content-type': 'application/json'},
  }) async {
    final request = http.Request(method, base.resolve(path))
      ..headers.addAll(headers);
    if (auth != null) request.headers['authorization'] = 'Bearer $auth';
    if (body is List<int>) {
      request.bodyBytes = body;
    } else if (body is String) {
      request.body = body;
    } else if (body != null) {
      request.body = jsonEncode(body);
    }
    return http.Response.fromStream(await request.send());
  }

  Map<String, Object?> json(http.Response r) =>
      (jsonDecode(r.body) as Map).cast();

  Future<String> login(String user, String password) async {
    final r = await send(
      'POST',
      'api/auth/login',
      body: {'username': user, 'password': password},
    );
    expect(r.statusCode, 200, reason: r.body);
    return json(r)['token'] as String;
  }

  setUp(() async {
    audit.clear();
    FamioServerApp.initTimeZones();
    app = FamioServerApp(
      db: openFamioDatabase(':memory:'),
      location: tz.getLocation('Europe/Berlin'),
      dataDir: Directory.systemTemp.createTempSync('famio_hard_').path,
      auditLog: audit.add,
    );
    server = await io.serve(app.handler, InternetAddress.loopbackIPv4, 0);
    base = Uri.parse('http://localhost:${server.port}/');
    final r = await send(
      'POST',
      'api/auth/setup',
      body: {
        'username': 'mama',
        'password': 'tulpe-regal-7',
        'setupCode': app.setupCode,
      },
    );
    token = json(r)['token'] as String;
  });

  tearDown(() => server.close(force: true));

  test('tokens are only accepted in the Authorization header', () async {
    expect((await send('GET', 'api/me', auth: token)).statusCode, 200);
    expect((await send('GET', 'api/me?token=$token')).statusCode, 401);
  });

  test('JSON endpoints refuse other content types (CSRF)', () async {
    final r = await send(
      'PUT',
      'api/me/password',
      auth: token,
      headers: {'content-type': 'text/plain'},
      body: jsonEncode({
        'currentPassword': 'tulpe-regal-7',
        'newPassword': 'x',
      }),
    );
    expect(r.statusCode, 415);
  });

  test('oversized JSON bodies are refused', () async {
    final r = await send(
      'POST',
      'api/sync',
      auth: token,
      body: '{"x":"${'a' * (FamioApi.maxLargeJsonBytes + 10)}"}',
    );
    expect(r.statusCode, 413);
  });

  test('security headers and no caching of API data', () async {
    final r = await send('GET', 'api/me', auth: token);
    expect(r.headers['x-content-type-options'], 'nosniff');
    expect(r.headers['referrer-policy'], 'no-referrer');
    expect(r.headers['cache-control'], 'no-store');
    expect(r.headers['strict-transport-security'], isNull);
  });

  test('uploaded HTML is never rendered by a browser', () async {
    Future<http.Response> upload(String name, String mime, List<int> data) =>
        send(
          'POST',
          'api/files?name=$name',
          auth: token,
          headers: {'content-type': mime},
          body: data,
        );
    final html = json(
      await upload(
        'x.html',
        'text/html',
        utf8.encode('<script>alert(1)</script>'),
      ),
    );
    final r = await send('GET', 'api/files/${html['id']}', auth: token);
    expect(r.headers['content-type'], 'application/octet-stream');
    expect(r.headers['content-disposition'], startsWith('attachment'));
    expect(r.headers['content-security-policy'], contains('sandbox'));

    final png = json(await upload('a.png', 'image/png', [137, 80, 78, 71]));
    final p = await send('GET', 'api/files/${png['id']}', auth: token);
    expect(p.headers['content-type'], 'image/png');
    expect(p.headers['content-disposition'], startsWith('inline'));
  });

  test('changing the own password signs out other devices', () async {
    final phone = await login('mama', 'tulpe-regal-7');
    final r = await send(
      'PUT',
      'api/me/password',
      auth: token,
      body: {'currentPassword': 'tulpe-regal-7', 'newPassword': 'neu-geheim-9'},
    );
    expect(json(r)['signedOut'], 1);
    expect((await send('GET', 'api/me', auth: phone)).statusCode, 401);
    expect((await send('GET', 'api/me', auth: token)).statusCode, 200);
  });

  test('guessing the current password with a session is throttled', () async {
    for (var i = 0; i < 5; i++) {
      await send(
        'PUT',
        'api/me/password',
        auth: token,
        body: {'currentPassword': 'falsch-$i', 'newPassword': 'neu-geheim-9'},
      );
    }
    final r = await send(
      'PUT',
      'api/me/password',
      auth: token,
      body: {'currentPassword': 'tulpe-regal-7', 'newPassword': 'neu-geheim-9'},
    );
    expect(r.statusCode, 429);
  });

  test('idle sessions expire', () async {
    final old = DateTime.now()
        .subtract(Accounts.sessionIdleTimeout + const Duration(days: 1))
        .millisecondsSinceEpoch;
    app.db.execute('UPDATE sessions SET last_seen = ?', [old]);
    expect((await send('GET', 'api/me', auth: token)).statusCode, 401);
    expect(app.accounts.deleteExpiredSessions(), 1);
  });

  test('old password hashes are upgraded at login', () async {
    // A real server, unlike a test server (see below), hashes with the
    // full rounds.
    expect(app.accounts.iterations, Accounts.defaultIterations);
    final stored =
        app.db.select('SELECT password_hash FROM users').first.columnAt(0)
            as String;
    expect(stored, contains('\$${Accounts.defaultIterations}\$'));
    // Simulate a hash from an older version with fewer rounds.
    final id = app.accounts.members().single.id;
    app.db.execute('UPDATE users SET password_hash = ? WHERE id = ?', [
      _legacyHash,
      id,
    ]);
    // The old hash is of a password today's rules would refuse: in use
    // already, it keeps working and is only hashed again.
    await login('mama', 'geheim123');
    final upgraded =
        app.db.select('SELECT password_hash FROM users').first.columnAt(0)
            as String;
    expect(upgraded, contains('\$${Accounts.defaultIterations}\$'));
    await login('mama', 'geheim123');

    // Several devices at once.
    app.db.execute('UPDATE users SET password_hash = ?', [_legacyHash]);
    await Future.wait([for (var i = 0; i < 4; i++) login('mama', 'geheim123')]);
    await login('mama', 'geheim123');
  });

  test('an upgrade never brings back a password changed meanwhile', () async {
    final id = app.accounts.members().single.id;
    app.db.execute('UPDATE users SET password_hash = ?', [_legacyHash]);
    final signingIn = app.accounts.verify('mama', 'geheim123');
    app.db.execute("UPDATE users SET password_hash = 'neu' WHERE id = ?", [id]);
    await signingIn;
    expect(
      app.db.select('SELECT password_hash FROM users').first.columnAt(0),
      'neu',
    );
  });

  test('the parents code outlives a raise of the rounds', () async {
    final old = Accounts(app.db, iterations: 310000);
    final code = await old.hashSecret('4711');
    expect(await app.accounts.matchesSecret('4711', code), isTrue);
    expect(await app.accounts.matchesSecret('4712', code), isFalse);
  });

  // #616: test servers hash with far fewer rounds, so that the tests do
  // not spend their time on it; a real server never does.
  test('only a test server hashes passwords with fewer rounds', () async {
    expect(Accounts.defaultIterations, greaterThanOrEqualTo(600000));
    expect(
      FamioServerApp.testPasswordRounds,
      lessThan(Accounts.defaultIterations),
    );
    final testServer = FamioServerApp.inMemory();
    addTearDown(() async {
      await testServer.close();
      Directory(testServer.dataDir).deleteSync(recursive: true);
    });
    expect(testServer.accounts.iterations, FamioServerApp.testPasswordRounds);
    final oma = testServer.accounts.create(username: 'oma', displayName: 'Oma');
    await testServer.accounts.setPassword(oma.id, 'birke-anker-41');
    final hash =
        testServer.db
                .select('SELECT password_hash FROM users WHERE id = ?', [
                  oma.id,
                ])
                .first
                .columnAt(0)
            as String;
    expect(hash, contains('\$${FamioServerApp.testPasswordRounds}\$'));
    expect(
      await testServer.accounts.checkPassword(oma.id, 'birke-anker-41'),
      isTrue,
    );
    // A server started by bin/server.dart keeps the full rounds, the
    // default of [FamioServerApp] (checked above).
    expect(
      File('bin/server.dart').readAsStringSync(),
      isNot(contains('passwordRounds')),
    );
  });

  test('admin actions are audited', () async {
    final r = await send(
      'POST',
      'api/admin/users',
      auth: token,
      body: {'username': 'kind', 'password': 'kind-wolke-5'},
    );
    final id = json(r)['id'];
    await send(
      'PUT',
      'api/admin/users/$id/password',
      auth: token,
      body: {'password': 'kind-neu-123'},
    );
    await send('DELETE', 'api/admin/users/$id', auth: token);
    expect(audit.join('\n'), contains('@mama hat @kind angelegt'));
    expect(audit.join('\n'), contains('Passwort von @kind zurückgesetzt'));
    expect(audit.join('\n'), contains('@mama hat @kind entfernt'));
  });

  test('HSTS is sent behind a TLS-terminating proxy only', () async {
    final behindProxy = FamioServerApp(
      db: openFamioDatabase(':memory:'),
      location: app.location,
      dataDir: Directory.systemTemp.createTempSync('famio_hsts_').path,
      trustProxy: true,
    );
    final s = await io.serve(
      behindProxy.handler,
      InternetAddress.loopbackIPv4,
      0,
    );
    final r = await http.get(
      Uri.parse('http://localhost:${s.port}/api/health'),
      headers: {'x-forwarded-proto': 'https'},
    );
    expect(r.headers['strict-transport-security'], contains('max-age'));
    await s.close(force: true);
  });
}

/// "geheim123" hashed with 120 000 rounds (Famio 0.4).
const _legacyHash =
    r'pbkdf2_sha256$120000$AAAAAAAAAAAAAAAAAAAAAA==$0AEeuWOKiPUP5Fk9iH+E/3qaV5m8+vXEkhxF1rW30UE=';
