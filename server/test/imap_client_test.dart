// The IMAP client of the e-mail inbox against a fake server on loopback:
// TLS or STARTTLS, never a password without TLS, literals, and the ways a
// server fails (refusals, dropped connections, silence).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:famio_server/famio_server.dart';
import 'package:famio_server/src/mail/imap_client.dart';
import 'package:test/test.dart';

import 'fake_imap.dart';

const _host = 'imap.example.com';

void main() {
  late Directory dir;
  late TlsIdentity identity;
  late SecurityContext trusted;

  setUpAll(() {
    dir = Directory.systemTemp.createTempSync('famio_imap_test_');
    identity = TlsIdentity.loadOrCreate(dir.path, names: [_host]);
    trusted = SecurityContext(withTrustedRoots: false)
      ..setTrustedCertificatesBytes(utf8.encode(identity.caPem!));
  });
  tearDownAll(() => dir.deleteSync(recursive: true));

  Future<FakeImap> server({
    bool tls = true,
    bool startTls = false,
    bool offerStartTls = true,
    String password = 'geheim',
    Set<String>? capabilities,
  }) async {
    final fake = FakeImap(
      tls: tls ? identity.context : null,
      startTls: startTls,
      offerStartTls: offerStartTls,
      password: password,
      capabilities: capabilities,
    );
    fake.mails.addAll([
      FakeMail(
        3,
        'From: Schule <schule@example.org>\n'
        'Subject: Elternbrief\n'
        'Message-ID: <a@example.org>\n'
        'X-Other: nicht gefragt\n\n'
        'Hallo {5}\nEnde\n',
      ),
      FakeMail(5, 'From: b@example.org\nSubject: Zwei\n\nText', seen: true),
      FakeMail(9, 'From: c@example.org\nSubject: Drei\n\nText'),
    ]);
    await fake.start();
    addTearDown(fake.stop);
    return fake;
  }

  ImapClient client(
    FakeImap fake, {
    ImapSecurity security = ImapSecurity.tls,
    SecurityContext? context,
    Duration connectTimeout = const Duration(seconds: 5),
    Duration idleTimeout = const Duration(seconds: 5),
    int maxLiteral = 1024 * 1024,
  }) {
    final c = ImapClient(
      host: _host,
      port: fake.port,
      security: security,
      context: context ?? trusted,
      lookup: (_) async => [InternetAddress.loopbackIPv4],
      connectTimeout: connectTimeout,
      idleTimeout: idleTimeout,
      maxLiteral: maxLiteral,
    );
    addTearDown(c.close);
    return c;
  }

  Future<ImapFailure> failure(Future<void> Function() call) async {
    try {
      await call();
    } on ImapException catch (e) {
      return e.failure;
    }
    fail('no ImapException');
  }

  /// Waits until [done] holds; fails after [within].
  Future<void> until(
    bool Function() done, {
    Duration within = const Duration(seconds: 3),
  }) async {
    final clock = Stopwatch()..start();
    while (!done()) {
      if (clock.elapsed > within) fail('not within $within');
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  }

  test('TLS: sign in, select, search, fetch, mark as read', () async {
    final fake = await server();
    final imap = client(fake);
    await imap.connect();
    expect(imap.secure, isTrue);
    await imap.login('familie@example.org', 'geheim');
    final folder = await imap.select('INBOX');
    expect(folder.uidValidity, 7);
    expect(folder.exists, 3);
    expect(folder.uidNext, 10);

    final unseen = await imap.uidSearch('UNSEEN');
    expect(unseen, [3, 9]);

    final heads = await imap.uidFetch(
      unseen,
      'UID RFC822.SIZE BODY.PEEK[HEADER.FIELDS (FROM SUBJECT MESSAGE-ID)]',
    );
    expect(heads.map((m) => m.uid), [3, 9]);
    final header = utf8.decode(heads.first.section('BODY[HEADER')!);
    expect(header, contains('Subject: Elternbrief'));
    expect(header, isNot(contains('X-Other')));
    expect(heads.first.size, fake.mails.first.bytes.length);

    // A literal that looks like one inside the body stays text.
    final body = await imap.uidFetch([3], 'UID BODY.PEEK[]');
    expect(body.single.section('BODY[]'), fake.mails.first.bytes);
    expect(utf8.decode(body.single.section('BODY[]')!), contains('Hallo {5}'));

    await imap.markSeen([3]);
    expect(fake.mails.first.seen, isTrue);
    expect(await imap.uidSearch('UNSEEN'), [9]);
    await imap.logout();
    expect(fake.commands, contains('LOGOUT'));
    await until(() => fake.open == 0);
  });

  test('passwords that cannot be quoted go as literal or PLAIN', () async {
    for (final caps in [
      {'IMAP4rev1'},
      {'IMAP4rev1', 'AUTH=PLAIN'},
      {'IMAP4rev1', 'AUTH=PLAIN', 'SASL-IR'},
    ]) {
      for (final password in ['a"b\\c', 'Grüße-2026']) {
        final fake = await server(password: password, capabilities: caps);
        final imap = client(fake);
        await imap.connect();
        await imap.login('familie@example.org', password);
        expect((await imap.select('INBOX')).exists, 3);
        await imap.logout();
      }
    }
  });

  test('a wrong password is a login failure', () async {
    final fake = await server();
    final imap = client(fake);
    await imap.connect();
    expect(
      await failure(() => imap.login('familie@example.org', 'falsch')),
      ImapFailure.login,
    );
  });

  test('STARTTLS: greeting in plain text, then TLS before LOGIN', () async {
    final fake = await server(startTls: true);
    final imap = client(fake, security: ImapSecurity.startTls);
    await imap.connect();
    expect(imap.secure, isTrue);
    // LOGINDISABLED came before TLS and does not count after it.
    expect(imap.capabilities, isNot(contains('LOGINDISABLED')));
    await imap.login('familie@example.org', 'geheim');
    expect((await imap.select('INBOX')).exists, 3);
    expect(fake.plainLogin, isFalse);
    expect(fake.commands.take(3), ['STARTTLS', 'CAPABILITY', 'LOGIN']);
  });

  test('plain text after STARTTLS is not taken as encrypted', () async {
    final fake = await server(startTls: true)
      ..injectAfterStartTls = true;
    final imap = client(fake, security: ImapSecurity.startTls);
    expect(
      await failure(imap.connect),
      anyOf(ImapFailure.protocol, ImapFailure.tls),
    );
    expect(fake.commands, isNot(contains('LOGIN')));
    expect(fake.plainLogin, isFalse);
  });

  test('no STARTTLS offered: no password over plain text', () async {
    final fake = await server(startTls: true, offerStartTls: false);
    final imap = client(fake, security: ImapSecurity.startTls);
    expect(await failure(imap.connect), ImapFailure.noTls);
    expect(fake.plainLogin, isFalse);
    expect(fake.commands, isNot(contains('LOGIN')));
    // And without connecting securely, login is refused here too.
    final other = client(fake, security: ImapSecurity.startTls);
    expect(
      await failure(() => other.login('familie@example.org', 'geheim')),
      ImapFailure.noTls,
    );
    expect(fake.commands, isNot(contains('LOGIN')));
  });

  test('a server without TLS on the TLS port', () async {
    final fake = await server(tls: false);
    final imap = client(fake);
    expect(await failure(imap.connect), ImapFailure.tls);
    expect(fake.plainLogin, isFalse);
  });

  test('an untrusted certificate is refused', () async {
    final fake = await server();
    final imap = client(
      fake,
      context: SecurityContext(withTrustedRoots: false),
    );
    expect(await failure(imap.connect), ImapFailure.tls);
    expect(fake.commands, isEmpty);
  });

  test('a certificate for another name is refused', () async {
    final fake = await server();
    final imap = ImapClient(
      host: 'other.example.com',
      port: fake.port,
      context: trusted,
      lookup: (_) async => [InternetAddress.loopbackIPv4],
    );
    addTearDown(imap.close);
    expect(await failure(imap.connect), ImapFailure.tls);
  });

  test('nobody there', () async {
    final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = socket.port;
    await socket.close();
    final imap = ImapClient(
      host: _host,
      port: port,
      lookup: (_) async => [InternetAddress.loopbackIPv4],
    );
    expect(await failure(imap.connect), ImapFailure.unreachable);
    final unknown = ImapClient(
      host: _host,
      port: port,
      lookup: (_) async => throw const SocketException('Failed host lookup'),
    );
    expect(await failure(unknown.connect), ImapFailure.unreachable);
  });

  test('silence ends after the time limit and the connection closes', () async {
    // Takes the connection, never answers TLS (a tarpit).
    final fake = await server(tls: false)
      ..silent = true;
    final imap = client(
      fake,
      connectTimeout: const Duration(milliseconds: 300),
    );
    final clock = Stopwatch()..start();
    expect(await failure(imap.connect), ImapFailure.timeout);
    expect(clock.elapsed, lessThan(const Duration(seconds: 2)));
    await until(() => fake.open == 0);
  });

  test('a body that never comes ends after the idle limit', () async {
    final fake = await server()
      ..stallBody = 3;
    final imap = client(fake, idleTimeout: const Duration(milliseconds: 300));
    await imap.connect();
    await imap.login('familie@example.org', 'geheim');
    await imap.select('INBOX');
    expect(
      await failure(() => imap.uidFetch([3], 'UID BODY.PEEK[]')),
      ImapFailure.timeout,
    );
  });

  test('a connection dropped in the middle of a mail', () async {
    final fake = await server()
      ..dropDuringBody = 3;
    final imap = client(fake);
    await imap.connect();
    await imap.login('familie@example.org', 'geheim');
    await imap.select('INBOX');
    expect(
      await failure(() => imap.uidFetch([3], 'UID BODY.PEEK[]')),
      ImapFailure.closed,
    );
  });

  test('abort ends a waiting fetch and the connection', () async {
    final fake = await server()
      ..stallBody = 3;
    final imap = client(fake, idleTimeout: const Duration(seconds: 30));
    await imap.connect();
    await imap.login('familie@example.org', 'geheim');
    await imap.select('INBOX');
    final fetch = failure(() => imap.uidFetch([3], 'UID BODY.PEEK[]'));
    await Future<void>.delayed(const Duration(milliseconds: 100));
    imap.abort();
    expect(await fetch, ImapFailure.aborted);
    await until(() => fake.open == 0);
  });

  test('abort during the TLS handshake', () async {
    final fake = await server(tls: false)
      ..silent = true;
    final imap = client(fake, connectTimeout: const Duration(seconds: 30));
    final connect = failure(imap.connect);
    await until(() => fake.connections == 1);
    imap.abort();
    expect(await connect, ImapFailure.aborted);
    await until(() => fake.open == 0);
  });

  test('a missing folder, a read-only mailbox, too large a mail', () async {
    final fake = await server()
      ..refuseStore = true;
    final imap = client(fake, maxLiteral: 64);
    await imap.connect();
    await imap.login('familie@example.org', 'geheim');
    expect(await failure(() => imap.select('Famio')), ImapFailure.folder);
    await imap.select('INBOX');
    expect(await failure(() => imap.markSeen([3])), ImapFailure.refused);
    expect(
      await failure(() => imap.uidFetch([3], 'UID BODY.PEEK[]')),
      ImapFailure.protocol,
    );
  });

  test('folder names in modified UTF-7', () {
    expect(modifiedUtf7('Entwürfe'), 'Entw&APw-rfe');
    expect(modifiedUtf7('A&B'), 'A&-B');
    expect(modifiedUtf7('日本語'), '&ZeVnLIqe-');
    expect(ImapClient.searchDate(DateTime(2026, 12, 1)), '1-Dec-2026');
  });
}
