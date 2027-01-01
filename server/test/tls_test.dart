import 'dart:convert';
import 'dart:io';

import 'package:basic_utils/basic_utils.dart';
import 'package:crypto/crypto.dart';
import 'package:famio_server/famio_server.dart';
import 'package:famio_shared/famio_shared.dart';
import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as io;
import 'package:test/test.dart';
import 'package:timezone/timezone.dart' as tz;

void main() {
  test('own identity serves HTTPS and pins by key fingerprint', () async {
    final dir = Directory.systemTemp.createTempSync('famio_tls_');
    final identity = TlsIdentity.loadOrCreate(dir.path);
    // Stable across restarts.
    expect(
      TlsIdentity.loadOrCreate(dir.path).fingerprint,
      identity.fingerprint,
    );
    final server = await io.serve(
      (Request r) => Response.ok('ok'),
      InternetAddress.loopbackIPv4,
      0,
      securityContext: identity.context,
    );
    addTearDown(() => server.close(force: true));

    String? seen;
    final client = HttpClient()
      ..badCertificateCallback = (cert, host, port) {
        seen = formatFingerprint(
          sha256.convert(subjectPublicKeyInfo(cert.der)).bytes,
        );
        return seen == identity.fingerprint;
      };
    final request = await client.getUrl(
      Uri.parse('https://localhost:${server.port}/'),
    );
    final response = await request.close();
    expect(response.statusCode, 200);
    expect(seen, identity.fingerprint);

    // A client pinned to another certificate refuses the connection.
    final strict = HttpClient()..badCertificateCallback = (_, _, _) => false;
    expect(
      () async => (await strict.getUrl(
        Uri.parse('https://localhost:${server.port}/'),
      )).close(),
      throwsA(isA<HandshakeException>()),
    );
  });

  test('renewal keeps the key, so pins stay valid', () async {
    final dir = Directory.systemTemp.createTempSync('famio_tls_');
    final first = TlsIdentity.loadOrCreate(dir.path);
    final cert = first.certPem;
    expect(first.caPem, isNotNull);

    // Unchanged while valid.
    expect(TlsIdentity.loadOrCreate(dir.path).certPem, cert);

    // New host name: new certificate, same key and authority.
    final named = TlsIdentity.loadOrCreate(dir.path, names: ['10.0.0.7']);
    expect(named.certPem, isNot(cert));
    expect(named.fingerprint, first.fingerprint);
    expect(named.caPem, first.caPem);

    // Shortly before expiry it is renewed.
    final later = TlsIdentity.loadOrCreate(
      dir.path,
      names: ['10.0.0.7'],
      now: DateTime.now().add(const Duration(days: TlsIdentity.certDays - 30)),
    );
    expect(later.certPem, isNot(named.certPem));
    expect(later.fingerprint, first.fingerprint);

    // Apple limits server certificates to 825 days and needs host names.
    final data = X509Utils.x509CertificateFromPem(later.certPem);
    final validity = data.tbsCertificate!.validity;
    expect(
      validity.notAfter.difference(validity.notBefore).inDays,
      lessThanOrEqualTo(825),
    );
    expect(
      data.tbsCertificate!.extensions!.subjectAlternativNames,
      contains('localhost'),
    );
  });

  test('an older self-signed certificate is replaced, keeping its key', () {
    final dir = Directory.systemTemp.createTempSync('famio_tls_');
    final first = TlsIdentity.loadOrCreate(dir.path);
    for (final f in ['tls-ca.pem', 'tls-ca-key.pem', 'tls-cert.json']) {
      File('${dir.path}/$f').deleteSync();
    }
    final migrated = TlsIdentity.loadOrCreate(dir.path);
    expect(migrated.fingerprint, first.fingerprint);
    expect(migrated.certPem, isNot(first.certPem));
  });

  test(
    'Apple profile trusts the own certificate for the used address',
    () async {
      FamioServerApp.initTimeZones();
      final dir = Directory.systemTemp.createTempSync('famio_tls_');
      final tls = ServerTls(dir.path);
      final renewals = <TlsIdentity>[];
      tls.renewed.listen(renewals.add);
      final app = FamioServerApp(
        db: openFamioDatabase(':memory:'),
        location: tz.getLocation('Europe/Berlin'),
        dataDir: dir.path,
        tls: tls,
        tlsPort: 8766,
      );
      addTearDown(app.close);
      final server = await io.serve(
        app.handler,
        InternetAddress.loopbackIPv4,
        0,
      );
      addTearDown(() => server.close(force: true));
      final client = HttpClient();
      Future<({int statusCode, String body})> send(
        String method,
        String path, {
        Object? body,
        Map<String, String> headers = const {},
      }) async {
        final request = await client.open(
          method,
          'localhost',
          server.port,
          path,
        );
        headers.forEach(request.headers.set);
        if (body != null) {
          request.headers.contentType = ContentType.json;
          request.write(jsonEncode(body));
        }
        final response = await request.close();
        return (
          statusCode: response.statusCode,
          body: await utf8.decodeStream(response),
        );
      }

      Future<({int statusCode, String body})> post(
        String path,
        Object body, [
        String? token,
      ]) => send(
        'POST',
        path,
        body: body,
        headers: {'authorization': ?(token == null ? null : 'Bearer $token')},
      );
      final setup = await post('/api/auth/setup', {
        'username': 'mama',
        'password': 'tulpe-regal-7',
        'setupCode': app.setupCode,
      });
      final token = (jsonDecode(setup.body) as Map)['token'];

      final fingerprint = tls.fingerprint;
      expect(tls.covers('192.168.1.9'), isFalse);
      final response = await post('/api/me/apple-profile', {
        'password': 'tulpe-regal-7',
        'url': 'http://192.168.1.9:8765/',
      }, token as String);
      expect(response.statusCode, 201);
      final profile = (jsonDecode(response.body) as Map)['profile'] as String;
      expect(
        profile,
        contains('https://192.168.1.9:8766/dav/principals/mama/'),
      );
      expect(profile, contains('com.apple.security.root'));
      expect(profile, contains('<integer>8766</integer>'));
      // The certificate now names the address; the key (pin) is unchanged.
      expect(tls.covers('192.168.1.9'), isTrue);
      await Future<void>.delayed(Duration.zero);
      expect(renewals, hasLength(1));
      expect(tls.fingerprint, fingerprint);
      // Survives a restart.
      expect(ServerTls(dir.path).covers('192.168.1.9'), isTrue);

      // The password in the profile opens CalDAV.
      final secret = RegExp(
        r'<key>CalDAVPassword</key>\s*<string>([^<]+)</string>',
      ).firstMatch(profile)!.group(1)!;
      final dav = await send(
        'PROPFIND',
        '/dav/principals/mama/',
        headers: {
          'depth': '0',
          'authorization':
              'Basic ${base64.encode(utf8.encode('mama:$secret'))}',
        },
      );
      expect(dav.statusCode, 207);

      if (Platform.isMacOS) {
        final file = File('${dir.path}/p.mobileconfig')
          ..writeAsStringSync(profile);
        final lint = await Process.run('plutil', ['-lint', file.path]);
        expect(lint.exitCode, 0, reason: '${lint.stdout}');
      }
    },
  );

  test(
    'the keys are for the server alone, whatever the folder allows (#732)',
    () {
      final dir = Directory.systemTemp.createTempSync('famio_tls_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final keys = [
        File('${dir.path}/tls-key.pem'),
        File('${dir.path}/tls-ca-key.pem'),
      ];
      List<String> rights() => [
        for (final k in keys) (k.statSync().mode & 0x1ff).toRadixString(8),
      ];
      final identity = TlsIdentity.loadOrCreate(dir.path);
      expect(rights(), ['600', '600']);

      // Those of an older version, or back from a copy.
      Process.runSync('chmod', ['644', for (final k in keys) k.path]);
      expect(
        TlsIdentity.loadOrCreate(dir.path).fingerprint,
        identity.fingerprint,
      );
      expect(rights(), ['600', '600']);
    },
    testOn: '!windows',
  );

  group('names in the certificate (#714)', () {
    late Directory dir;
    final log = <String>[];
    setUp(() {
      dir = Directory.systemTemp.createTempSync('famio_tls_');
      log.clear();
    });
    tearDown(() => dir.deleteSync(recursive: true));
    File names() => File('${dir.path}/tls-names.json');
    ServerTls start([List<String> configured = const []]) =>
        ServerTls(dir.path, names: configured, log: log.add);
    List<String> certified(ServerTls tls) => X509Utils.x509CertificateFromPem(
      tls.identity.certPem,
    ).tbsCertificate!.extensions!.subjectAlternativNames!;

    test('are host names and addresses', () {
      for (final good in [
        'famio',
        'Famio.Home.arpa',
        'famio.local.',
        'xn--fmio-5qa.example',
        '192.168.1.9',
        'fd00::9',
        '[fd00::9]',
        '${'a' * 63}.${'b' * 63}.${'c' * 63}.${'d' * 61}',
      ]) {
        expect(ServerTls.validName(good), isTrue, reason: good);
      }
      for (final bad in [
        '',
        '.',
        'a..b',
        '-a',
        'a-',
        'fämio',
        'f%C3%A4mio',
        'a b',
        'a_b',
        'fe80::1%en0',
        'a' * 64,
        '${'a' * 63}.${'b' * 63}.${'c' * 63}.${'d' * 62}',
      ]) {
        expect(ServerTls.validName(bad), isFalse, reason: bad);
      }
    });

    test('another one is kept only once the certificate has it', () {
      final tls = start();
      final cert = tls.identity.certPem;
      expect(() => tls.addName('fämio'), throwsArgumentError);
      expect(names().existsSync(), isFalse);
      expect(tls.identity.certPem, cert);

      tls.addName('famio.home.arpa');
      expect(certified(tls), contains('famio.home.arpa'));
      expect(start().identity.certPem, tls.identity.certPem);
      expect(log, isEmpty);
    });

    test('at most twenty are learned', () {
      final tls = start();
      for (var i = 1; i <= ServerTls.maxLearned; i++) {
        expect(tls.full, isFalse);
        tls.addName('10.0.0.$i');
      }
      expect(tls.full, isTrue);
      expect(() => tls.addName('10.0.0.99'), throwsStateError);
      tls.addName('10.0.0.7'); // Known already.
      expect(jsonDecode(names().readAsStringSync()), hasLength(20));
    });

    test('what cannot be used does not keep the server from starting', () {
      start().addName('192.168.1.9');
      names().writeAsStringSync(
        jsonEncode(['192.168.1.9', 'a' * 70000, 'fämio', 7, 'mein_server']),
      );
      final tls = start(['Küche.local', '*.home.arpa', '10.0.0.5']);
      expect(
        certified(tls),
        allOf(
          containsAll(['mein_server', '*.home.arpa']),
          isNot(contains('fämio')),
        ),
      );
      expect(tls.covers('192.168.1.9'), isTrue);
      expect(tls.covers('10.0.0.5'), isTrue);
      expect(log, hasLength(4));
      expect(log.every((l) => l.length < 160), isTrue);
      expect(jsonDecode(names().readAsStringSync()), [
        '192.168.1.9',
        'mein_server',
      ]);

      log.clear();
      start();
      expect(log, isEmpty, reason: 'put right');

      names().writeAsStringSync('{"nicht": fertig');
      expect(start().covers('localhost'), isTrue);
      expect(log.single, contains('tls-names.json'));
    });
  });

  test('only adults add a name to the certificate (#714)', () async {
    final dir = Directory.systemTemp.createTempSync('famio_tls_');
    FamioServerApp.initTimeZones();
    final tls = ServerTls(dir.path);
    final app = FamioServerApp(
      db: openFamioDatabase(':memory:'),
      location: tz.getLocation('Europe/Berlin'),
      dataDir: dir.path,
      tls: tls,
      tlsPort: 8766,
    );
    addTearDown(app.close);
    final mama = app.accounts.create(username: 'mama', displayName: 'Mama');
    final kid = app.accounts.create(
      username: 'kid',
      displayName: 'Kid',
      role: MemberRole.child,
    );
    Future<(int, String)> profile(FamilyMember who, String host) async {
      final r = await app.handler(
        Request(
          'POST',
          Uri.parse('http://localhost/api/me/apple-profile'),
          headers: {
            'content-type': 'application/json',
            'authorization': 'Bearer ${app.accounts.createSession(who.id)}',
          },
          body: jsonEncode({'url': 'http://$host:8765/'}),
        ),
      );
      final answer = jsonDecode(await r.readAsString()) as Map;
      return (r.statusCode, '${answer['error']}');
    }

    expect(await profile(kid, '192.168.1.9'), (403, 'name_not_covered'));
    expect(tls.covers('192.168.1.9'), isFalse);
    expect((await profile(mama, '192.168.1.9')).$1, 201);
    expect((await profile(kid, '192.168.1.9')).$1, 201);

    // Too long a name is refused, and the next start goes well.
    expect(await profile(mama, 'a' * 300), (400, 'invalid_url'));
    expect(app.accounts.appPasswords(mama.id), hasLength(1));
    expect(ServerTls(dir.path).covers('192.168.1.9'), isTrue);
    for (var i = 1; i < ServerTls.maxLearned; i++) {
      tls.addName('10.0.0.$i');
    }
    expect(await profile(mama, '10.0.0.99'), (400, 'too_many_names'));
  });
}
