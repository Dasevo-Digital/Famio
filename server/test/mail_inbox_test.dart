// The e-mail inbox through the real server: an admin sets up a mailbox,
// the server files mails of approved senders in the family inbox in the
// name of their member, and leaves everything else alone.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:famio_server/famio_server.dart';
import 'package:famio_server/src/mail/mail_inbox.dart';
import 'package:famio_server/src/mail/mail_message.dart';
import 'package:famio_shared/famio_shared.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

import 'fake_imap.dart';

const _host = 'imap.example.com';
const _password = 'Postfach-Geheimnis-42';

/// A mail as a family member's mail program would send it, with the
/// header the receiving server adds on top.
String _letter({
  String from = 'Mama <mama@example.org>',
  String subject = 'Elternbrief Klasse 3a',
  String messageId = '<brief-1@example.org>',
  String? results =
      'mx.example.org; dkim=pass header.d=example.org; '
      'spf=pass smtp.mailfrom=mama@example.org; dmarc=pass header.from=example.org',
  String body = 'Bitte bis Freitag unterschreiben.',
}) {
  final logo = base64.encode(List<int>.filled(300, 1));
  final pdf = base64.encode(utf8.encode('%PDF-1.7 Einverständnis'));
  return '${results == null ? '' : 'Authentication-Results: $results\n'}'
      'From: $from\n'
      'To: familie@example.org\n'
      'Subject: $subject\n'
      'Date: Tue, 1 Dec 2026 08:15:00 +0100\n'
      'Message-ID: $messageId\n'
      'MIME-Version: 1.0\n'
      'Content-Type: multipart/mixed; boundary="b1"\n'
      '\n'
      '--b1\n'
      'Content-Type: multipart/related; boundary="r1"\n'
      '\n'
      '--r1\n'
      'Content-Type: text/html; charset=utf-8\n'
      '\n'
      '<p>$body</p><img src="cid:logo">\n'
      '--r1\n'
      'Content-Type: image/png\n'
      'Content-ID: <logo>\n'
      'Content-Transfer-Encoding: base64\n'
      '\n'
      '$logo\n'
      '--r1--\n'
      '--b1\n'
      'Content-Type: application/pdf\n'
      'Content-Disposition: attachment; filename="Einverstaendnis.pdf"\n'
      'Content-Transfer-Encoding: base64\n'
      '\n'
      '$pdf\n'
      '--b1--\n';
}

void main() {
  late Directory dir;
  late TlsIdentity identity;
  late SecurityContext trusted;
  late FamioServerApp app;
  late FakeImap fake;
  late FamilyMember mama, papa, kid, guest, wall;
  late Map<String, String> tokens;

  setUpAll(() {
    dir = Directory.systemTemp.createTempSync('famio_mail_test_');
    identity = TlsIdentity.loadOrCreate(dir.path, names: [_host]);
    trusted = SecurityContext(withTrustedRoots: false)
      ..setTrustedCertificatesBytes(utf8.encode(identity.caPem!));
  });
  tearDownAll(() => dir.deleteSync(recursive: true));

  setUp(() async {
    fake = FakeImap(tls: identity.context, password: _password);
    await fake.start();
    app = FamioServerApp.inMemory(
      hostLookup: (host) async => [
        host == _host
            ? InternetAddress.loopbackIPv4
            : InternetAddress('203.0.113.10'),
      ],
      mailTlsContext: trusted,
    );
    mama = app.accounts.create(
      username: 'mama',
      displayName: 'Mama',
      isAdmin: true,
    );
    papa = app.accounts.create(username: 'papa', displayName: 'Papa');
    kid = app.accounts.create(
      username: 'kid',
      displayName: 'Kid',
      role: MemberRole.child,
    );
    guest = app.accounts.create(
      username: 'oma',
      displayName: 'Oma',
      role: MemberRole.guest,
    );
    wall = app.accounts.create(
      username: 'wand',
      displayName: 'Wand',
      role: MemberRole.service,
    );
    tokens = {
      for (final m in [mama, papa, kid, guest, wall])
        m.id: app.accounts.createSession(m.id),
    };
  });
  tearDown(() async {
    await app.close();
    await fake.stop();
    Directory(app.dataDir).deleteSync(recursive: true);
  });

  Future<(int, String)> call(
    String method,
    String path, {
    FamilyMember? as,
    Object? body,
  }) async {
    final response = await app.handler(
      Request(
        method,
        Uri.parse('http://famio.test$path'),
        headers: {
          'authorization': 'Bearer ${tokens[(as ?? mama).id]}',
          'content-type': 'application/json',
        },
        body: body == null ? null : jsonEncode(body),
      ),
    );
    return (response.statusCode, await response.readAsString());
  }

  Future<Map<String, Object?>> json(
    String method,
    String path, {
    FamilyMember? as,
    Object? body,
    int status = 200,
  }) async {
    final (code, text) = await call(method, path, as: as, body: body);
    expect(code, status, reason: text);
    return (jsonDecode(text) as Map).cast();
  }

  Map<String, Object?> mailbox({
    List<Map<String, Object?>>? senders,
    String? password = _password,
  }) => {
    'host': _host,
    'port': fake.port,
    'security': 'tls',
    'username': 'familie@example.org',
    'password': ?password,
    'address': 'familie@example.org',
    'authservId': 'mx.example.org',
    'senders':
        senders ??
        [
          {'address': 'MAMA@example.org', 'memberId': mama.id},
        ],
  };

  /// Saves [body] and checks the mailbox; returns the admin's view.
  Future<Map<String, Object?>> setUpAndCheck([
    Map<String, Object?>? body,
  ]) async {
    await json('PUT', '/api/admin/mail', body: body ?? mailbox());
    return json('POST', '/api/admin/mail/check');
  }

  List<SyncRecord> inbox() => app.records.all(Collections.inbox);

  Future<SyncResponse> sync(FamilyMember who) async {
    final (code, text) = await call(
      'POST',
      '/api/sync',
      as: who,
      body: const SyncRequest(since: 0).toJson(),
    );
    expect(code, 200, reason: text);
    return SyncResponse.fromJson((jsonDecode(text) as Map).cast());
  }

  test('a mail of an approved sender lands in the inbox', () async {
    fake.mails.add(FakeMail(4, _letter()));
    final info = await setUpAndCheck();
    expect(info['lastError'], isNull);
    expect(info['imported'], 1);

    final record = inbox().single;
    final item = InboxItem.fromRecord(record);
    expect(item.title, 'Elternbrief Klasse 3a');
    expect(item.createdBy, mama.id);
    expect(record.updatedBy, mama.id);
    expect(item.forChildren, isFalse);
    expect(item.text, startsWith('Bitte bis Freitag unterschreiben.'));
    expect(
      item.text,
      contains('Von: Mama <mama@example.org>, 1.12.2026, 08:15'),
    );
    // The logo of the signature is left out, and said so.
    expect(item.text, contains('1 kleine Bilder im Text'));
    expect(item.files.single.name, 'Einverstaendnis.pdf');
    expect(item.files.single.mime, 'application/pdf');
    final stored = app.files.get(item.files.single.id)!;
    expect(stored.owner, mama.id);
    // Filed, so read; it stays in the mailbox.
    expect(fake.mails.single.seen, isTrue);

    // Adults receive it, children (not shared with them), guests and
    // service accounts do not.
    bool has(SyncResponse r) =>
        r.changes.any((c) => c.id == record.id && !c.deleted);
    expect(has(await sync(papa)), isTrue);
    expect(has(await sync(kid)), isFalse);
    expect(has(await sync(guest)), isFalse);
    expect(has(await sync(wall)), isFalse);
    final (papaFile, _) = await call(
      'GET',
      '/api/files/${stored.id}',
      as: papa,
    );
    expect(papaFile, 200);
    final (kidFile, _) = await call('GET', '/api/files/${stored.id}', as: kid);
    expect(kidFile, 404);
  });

  test('another sender: nothing filed, the mail stays unread', () async {
    fake.mails.add(
      FakeMail(
        4,
        _letter(
          from: 'Werbung <angebot@example.net>',
          results: 'mx.example.org; dmarc=pass header.from=example.net',
        ),
      ),
    );
    var info = await setUpAndCheck();
    expect(inbox(), isEmpty);
    expect(fake.mails.single.seen, isFalse);
    expect(info['unknown'], 1);
    // The next check does not even fetch it again.
    final fetches = fake.commands.where((c) => c == 'UID FETCH').length;
    info = await json('POST', '/api/admin/mail/check');
    expect(fake.commands.where((c) => c == 'UID FETCH').length, fetches);
    expect(info['unknown'], 1);
    expect(fake.mails.single.seen, isFalse);

    // Approved later: its mail is looked at again and filed.
    info = await setUpAndCheck(
      mailbox(
        senders: [
          {'address': 'angebot@example.net', 'memberId': papa.id},
        ],
      ),
    );
    expect(info['unknown'], 0);
    expect(InboxItem.fromRecord(inbox().single).createdBy, papa.id);
  });

  test('a sender the receiving server could not confirm', () async {
    fake.mails.addAll([
      // DMARC failed: the From was forged.
      FakeMail(
        4,
        _letter(
          results:
              'mx.example.org; spf=pass smtp.mailfrom=example.org; '
              'dmarc=fail (p=reject) header.from=example.org',
        ),
      ),
      // Signed, but by somebody else's domain.
      FakeMail(
        5,
        _letter(
          messageId: '<brief-2@example.org>',
          results:
              'mx.example.org; dkim=pass header.d=evil.example; '
              'spf=pass smtp.mailfrom=bounce@evil.example; dmarc=none',
        ),
      ),
      // Nothing passed.
      FakeMail(
        6,
        _letter(
          messageId: '<brief-3@example.org>',
          results: 'mx.example.org; spf=softfail; dkim=none',
        ),
      ),
    ]);
    final info = await setUpAndCheck();
    expect(inbox(), isEmpty);
    expect(info['unverified'], 3);
    expect(fake.mails.every((m) => !m.seen), isTrue);
  });

  test('the sender check reads the receiving server header', () {
    bool ok(String header) =>
        MailInbox.senderConfirmed(header, 'eltern@schule.example');
    expect(ok('mx; dmarc=pass header.from=schule.example'), isTrue);
    expect(ok('mx; dmarc=pass header.from=SCHULE.example'), isTrue);
    expect(ok('mx; dkim=pass header.d=schule.example'), isTrue);
    expect(ok('mx; dkim=pass header.i=@mail.schule.example'), isTrue);
    // A pass for the parent domain counts, a top-level domain never does.
    expect(
      MailInbox.senderConfirmed(
        'mx; spf=pass smtp.mailfrom=schule.example',
        'info@post.schule.example',
      ),
      isTrue,
    );
    expect(ok('mx; dkim=pass header.d=example'), isFalse);
    expect(
      ok(
        'mx; spf=pass (sender IP is 192.0.2.1) smtp.mailfrom=x@schule.example',
      ),
      isTrue,
    );
    expect(ok('mx; spf=pass smtp.mailfrom=bad.example'), isFalse);
    expect(ok('mx; dkim=pass header.d=example.org.evil.net'), isFalse);
    expect(ok('mx; dkim=pass header.d=schule.example; dmarc=fail'), isFalse);
    expect(ok('mx; dkim=fail; spf=neutral'), isFalse);
    expect(ok('mx; none'), isFalse);
    // Without the name of the checking server, as some providers write it.
    expect(
      ok(
        'spf=pass (sender IP is 192.0.2.1) smtp.mailfrom=schule.example; '
        'dkim=none (message not signed) header.d=none;dmarc=bestguesspass',
      ),
      isTrue,
    );
    expect(ok('spf=fail smtp.mailfrom=schule.example'), isFalse);
    // No authentication-results header at all: the From decides.
    final parsed = parseMailHeaders(
      utf8.encode('From: eltern@schule.example\r\n\r\n'),
    );
    expect(parsed.first('authentication-results'), isNull);
  });

  test('each mail once: again, unread again, renumbered folder', () async {
    fake.mails.add(FakeMail(4, _letter()));
    await setUpAndCheck();
    await json('POST', '/api/admin/mail/check');
    expect(inbox(), hasLength(1));
    // Somebody marks it unread in their mail program.
    fake.mails.single.seen = false;
    await json('POST', '/api/admin/mail/check');
    expect(inbox(), hasLength(1));
    // The server renumbers the folder: same mail, new UID.
    fake.uidValidity = 8;
    fake.mails
      ..clear()
      ..add(FakeMail(1, _letter()));
    final info = await json('POST', '/api/admin/mail/check');
    expect(inbox(), hasLength(1));
    expect(fake.mails.single.seen, isTrue);
    expect(info['imported'], 1);
    // A second, different mail of the sender is filed.
    fake.mails.add(
      FakeMail(2, _letter(messageId: '<brief-9@example.org>', subject: 'Neu')),
    );
    await json('POST', '/api/admin/mail/check');
    expect(inbox(), hasLength(2));
  });

  test('the password stays on the server', () async {
    fake.mails.add(FakeMail(4, _letter()));
    await setUpAndCheck();
    final (code, text) = await call('GET', '/api/admin/mail');
    expect(code, 200);
    expect(text, isNot(contains(_password)));
    final info = (jsonDecode(text) as Map).cast<String, Object?>();
    expect(info['passwordSet'], isTrue);
    expect(info['senders'], [
      {'address': 'mama@example.org', 'memberId': mama.id},
    ]);
    for (final who in [mama, papa, kid]) {
      final (_, synced) = await call(
        'POST',
        '/api/sync',
        as: who,
        body: const SyncRequest(since: 0).toJson(),
      );
      expect(synced, isNot(contains(_password)));
      final (_, config) = await call('GET', '/api/config', as: who);
      expect(config, isNot(contains(_password)));
    }
    // Members who file into the inbox learn the address, others nothing.
    final config = await json('GET', '/api/config', as: kid);
    expect(config['mailInbox'], {'address': 'familie@example.org'});
    expect((await json('GET', '/api/config', as: guest))['mailInbox'], isNull);
    // Only admins see the mailbox.
    final (denied, _) = await call('GET', '/api/admin/mail', as: papa);
    expect(denied, 403);

    // Saving without a password keeps it: the next check still signs in.
    fake.mails.add(
      FakeMail(5, _letter(messageId: '<brief-2@example.org>', subject: 'Zwei')),
    );
    final saved = await setUpAndCheck(mailbox(password: null));
    expect(saved['lastError'], isNull);
    expect(inbox(), hasLength(2));
  });

  test('a refused password and an unreachable server in plain words', () async {
    var info = await setUpAndCheck({...mailbox(), 'password': 'falsch'});
    expect(info['lastError'], contains('Benutzername oder Passwort'));
    expect(info['lastSuccess'], isNull);
    // Nobody listens on this port.
    final closed = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = closed.port;
    await closed.close();
    info = await setUpAndCheck({...mailbox(), 'port': port});
    expect(
      info['lastError'],
      startsWith('Der Mailserver imap.example.com ist nicht erreichbar'),
    );
    // Translated in the apps like every stored server text.
    expect(
      sharedTranslation(
        'en',
        'Server|Der Mailserver {host} ist nicht erreichbar ({error}).',
      ),
      contains('{host}'),
    );
    expect(inbox(), isEmpty);
  });

  test('a child as sender; guests and service accounts cannot be', () async {
    fake.mails.add(FakeMail(4, _letter(from: 'kid@example.org')));
    await setUpAndCheck(
      mailbox(
        senders: [
          {'address': 'kid@example.org', 'memberId': kid.id},
        ],
      ),
    );
    final record = inbox().single;
    expect(InboxItem.fromRecord(record).createdBy, kid.id);
    // A child receives what it filed itself.
    expect((await sync(kid)).changes.any((c) => c.id == record.id), isTrue);

    for (final member in [guest, wall]) {
      final (code, text) = await call(
        'PUT',
        '/api/admin/mail',
        body: mailbox(
          senders: [
            {'address': 'x@example.org', 'memberId': member.id},
          ],
        ),
      );
      expect(code, 400, reason: text);
    }
  });

  test('what the admin enters is checked', () async {
    for (final wrong in [
      {...mailbox(), 'host': 'imaps://imap.example.com'},
      {...mailbox(), 'host': 'imap.example.com/inbox'},
      {...mailbox(), 'port': 0},
      {...mailbox(), 'username': ''},
      {...mailbox(), 'password': null},
      {...mailbox(), 'address': 'keine adresse'},
      {
        ...mailbox(),
        'senders': [
          {'address': 'kaputt', 'memberId': mama.id},
        ],
      },
      {
        ...mailbox(),
        'senders': [
          {'address': 'a@example.org', 'memberId': mama.id},
          {'address': 'A@example.org', 'memberId': papa.id},
        ],
      },
    ]) {
      final (code, text) = await call('PUT', '/api/admin/mail', body: wrong);
      expect(code, 400, reason: '$wrong: $text');
    }
    expect((await json('GET', '/api/admin/mail'))['configured'], isFalse);
  });

  test('stopping the server during a run writes nothing more', () async {
    fake
      ..mails.add(FakeMail(4, _letter()))
      ..stallBody = 4;
    await json('PUT', '/api/admin/mail', body: mailbox());
    final clock = Stopwatch()..start();
    while (fake.commands.where((c) => c == 'UID FETCH').length < 2) {
      if (clock.elapsed > const Duration(seconds: 5)) fail('no body fetch');
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    app.mailInbox.stop();
    await app.mailInbox.idle.timeout(const Duration(seconds: 2));
    expect(inbox(), isEmpty);
    while (fake.open > 0) {
      if (clock.elapsed > const Duration(seconds: 5)) fail('still open');
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  });

  test('a large mail and attachments over the upload limit', () async {
    await json('PATCH', '/api/admin/settings', body: {'maxUploadMb': 1});
    final big = base64.encode(List<int>.generate(1200 * 1024, (i) => i % 256));
    fake.mails.add(
      FakeMail(
        4,
        'Authentication-Results: mx.example.org; '
        'dmarc=pass header.from=example.org\n'
        'From: mama@example.org\n'
        'Subject: Fotos\n'
        'Content-Type: multipart/mixed; boundary=b\n\n'
        '--b\nContent-Type: text/plain\n\nDie Fotos vom Fest.\n'
        '--b\nContent-Type: image/jpeg\n'
        'Content-Disposition: attachment; filename=fest.jpg\n'
        'Content-Transfer-Encoding: base64\n\n$big\n--b--\n',
      ),
    );
    await setUpAndCheck();
    final item = InboxItem.fromRecord(inbox().single);
    expect(item.files, isEmpty);
    expect(item.text, contains('Nicht übernommen: fest.jpg (größer als 1 MB)'));

    // A whole mail above the limit of the inbox: filed with a note.
    final small = MailInbox(
      db: app.db,
      records: app.records,
      accounts: app.accounts,
      files: app.files,
      onChanged: () {},
      location: () => app.location,
      lookup: (_) async => [InternetAddress.loopbackIPv4],
      tlsContext: trusted,
      limits: const MailLimits(maxMessageBytes: 1000),
    );
    fake.mails.add(
      FakeMail(5, _letter(messageId: '<gross@example.org>', subject: 'Groß')),
    );
    await small.check();
    small.stop();
    final large = inbox()
        .map(InboxItem.fromRecord)
        .firstWhere((i) => i.title == 'Groß');
    expect(large.text, contains('Die E-Mail ist zu groß'));
    // Only a note: the mail stays unread in the mailbox (#626).
    expect(fake.mails.last.seen, isFalse);
  });

  test('removing the mailbox and deleting all data', () async {
    fake.mails.add(FakeMail(4, _letter()));
    await setUpAndCheck();
    final removed = await json('DELETE', '/api/admin/mail');
    expect(removed['configured'], isFalse);
    expect(inbox(), hasLength(1));
    await setUpAndCheck();
    await json(
      'POST',
      '/api/admin/wipe',
      body: {'confirm': FamioApi.wipeConfirmation},
    );
    expect((await json('GET', '/api/admin/mail'))['configured'], isFalse);
    expect(inbox(), isEmpty);
  });
}
