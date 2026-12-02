// Findings of the security review of the e-mail inbox (#626), each as it
// shows from outside: through the reader, the IMAP client and the server.
// Only what existed before the fixes is used here, so every test can also
// be run against the code before them (and fails there).
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:famio_server/src/files/file_store.dart';
import 'package:famio_server/src/mail/imap_client.dart';
import 'package:famio_server/src/mail/mail_inbox.dart';
import 'package:famio_server/src/mail/mail_message.dart';
import 'package:famio_shared/famio_shared.dart';
import 'package:test/test.dart';

import 'fake_imap.dart';
import 'mail_harness.dart';

Uint8List _mail(String text) =>
    Uint8List.fromList(utf8.encode(text.replaceAll('\n', '\r\n')));

void main() {
  final h = MailHarness()..register();

  group('the reader', () {
    MailHeaders head(String text) => parseMailHeaders(_mail('$text\n\n'));
    String? sender(String from) {
      final list = head('From: $from').from;
      return list.isEmpty ? null : list.single.address;
    }

    test('reads the sender as a checking mail server does', () {
      // Comments first: angle brackets in one do not count.
      expect(
        sender('attacker@evil.example (<kita@school.example>)'),
        'attacker@evil.example',
      );
      expect(
        sender('(a (nested) <kita@school.example>) attacker@evil.example'),
        'attacker@evil.example',
      );
      // Quoted text is a name, not an address.
      expect(
        sender('"kita@school.example" <attacker@evil.example>'),
        'attacker@evil.example',
      );
      expect(
        sender('Kita <info@school.example> (Büro)'),
        'info@school.example',
      );
      expect(sender('Kita\n <info@school.example>'), 'info@school.example');
    });

    test('a group, a list, a second address or a CR: no sender', () {
      expect(sender('attacker@evil.example: kita@school.example'), isNull);
      expect(sender('Eltern: kita@school.example;'), isNull);
      expect(sender('a@evil.example, kita@school.example'), isNull);
      // A list whose first part is an address, even before one name.
      expect(sender('a@evil.example, Kita <kita@school.example>'), isNull);
      expect(sender('"a@evil.example", Kita <kita@school.example>'), isNull);
      expect(sender('Kita <kita@school.example>, a@evil.example'), isNull);
      expect(sender('<a@evil.example> <kita@school.example>'), isNull);
      expect(sender('a@evil.example\rkita@school.example'), isNull);
      expect(sender('"unclosed <kita@school.example>'), isNull);
      expect(sender('(unclosed kita@school.example'), isNull);
      // Two From fields: no sender either.
      expect(
        head('From: kita@school.example\nFrom: a@evil.example').from,
        isEmpty,
      );
    });

    test('folds only ASCII letters; domains in their ASCII form', () {
      // The Kelvin sign is no "k" (a Unicode lower case makes it one).
      expect(
        normalizeAddress('\u212Aita@example.org'),
        isNot('kita@example.org'),
      );
      expect(normalizeAddress('KITA@Example.ORG'), 'kita@example.org');
      expect(
        normalizeAddress('Info@Kita-Müller.example'),
        'info@xn--kita-mller-feb.example',
      );
      expect(
        normalizeAddress('info@xn--kita-mller-feb.example'),
        'info@xn--kita-mller-feb.example',
      );
    });

    test('long runs of white space take linear time', () {
      final spaces = ' ' * 40000;
      final clock = Stopwatch()..start();
      final plain = parseMail(
        _mail('From: a@example.org\nContent-Type: text/plain\n\nA${spaces}B\n'),
      );
      expect(plain.text, 'A${spaces}B');
      final html = parseMail(
        _mail(
          'From: a@example.org\nContent-Type: text/html\n\n'
          '<p>A${'&#32;' * 40000}<br>${'&nbsp;' * 40000}x</p>\n',
        ),
      );
      expect(html.text, startsWith('A'));
      expect(clock.elapsed, lessThan(const Duration(seconds: 2)));
    });

    test('marks that turn a file name around are taken out', () {
      final mail = parseMail(
        _mail(
          'From: a@example.org\nContent-Type: multipart/mixed; boundary=b\n\n'
          '--b\nContent-Type: application/octet-stream\n'
          'Content-Disposition: attachment; filename="rechnung\u202Efdp.exe"\n'
          '\nXXX\n--b--\n',
        ),
      );
      expect(mail.attachments.single.name, 'rechnungfdp.exe');
    });

    test('only as much text as is kept is decoded', () {
      final mail = parseMail(
        _mail(
          'From: a@example.org\nContent-Type: text/plain\n'
          'Content-Transfer-Encoding: base64\n\n'
          '${base64.encode(utf8.encode('ä' * 300000))}\n',
        ),
        limits: const MailLimits(maxTextChars: 1000),
      );
      expect(mail.text, 'ä' * 1000);
    });
  });

  group('the IMAP client', () {
    ImapClient client(FakeImap fake, ImapSecurity security) {
      final c = ImapClient(
        host: mailHost,
        port: fake.port,
        security: security,
        context: h.trusted,
        lookup: (_) async => [InternetAddress.loopbackIPv4],
        connectTimeout: const Duration(seconds: 5),
        idleTimeout: const Duration(seconds: 5),
      );
      addTearDown(c.close);
      return c;
    }

    Future<FakeImap> starting(void Function(FakeImap) change) async {
      final fake = FakeImap(tls: h.identity.context, startTls: true);
      change(fake);
      await fake.start();
      addTearDown(fake.stop);
      return fake;
    }

    test('a NO to STARTTLS is a refusal like any other', () async {
      final fake = await starting((f) => f.refuseStartTls = true);
      Object? error;
      try {
        await client(fake, ImapSecurity.startTls).connect();
      } catch (e) {
        error = e;
      }
      expect(error, isA<ImapException>());
      expect((error! as ImapException).failure, ImapFailure.refused);
    });

    test('what answers instead of a mail server is not repeated', () async {
      for (final greeting in [
        '* BANNER OpenSSH_9.6 ready\r\n',
        '* BYE OpenSSH_9.6 says goodbye\r\n',
      ]) {
        final fake = await starting((f) => f.greeting = greeting);
        try {
          await client(fake, ImapSecurity.startTls).connect();
          fail('connected to $greeting');
        } on ImapException catch (e) {
          expect('${e.detail} $e', isNot(contains('OpenSSH')));
        }
      }
    });

    test('a search with 12,000 results on one line', () async {
      h.fake.mails.addAll([
        for (var uid = 100001; uid <= 112000; uid++)
          FakeMail(uid, 'From: x@example.net\nSubject: $uid\n\nText'),
      ]);
      final imap = client(h.fake, ImapSecurity.tls);
      await imap.connect();
      await imap.login('familie@example.org', mailPassword);
      await imap.select('INBOX');
      expect(await imap.uidSearch('UNSEEN'), hasLength(12000));
    });
  });

  group('the sender check', () {
    bool ok(String header) =>
        MailInbox.senderConfirmed(header, 'eltern@schule.example');

    test('a DMARC pass counts only for the domain of the From', () {
      expect(ok('mx; dmarc=pass header.from=evil.example'), isFalse);
      expect(ok('mx; dmarc=pass'), isFalse);
      expect(ok('mx; dmarc=pass header.from=mail.schule.example'), isFalse);
      expect(ok('mx; dmarc=pass header.from=schule.example'), isTrue);
    });

    test('a pass without the domain it is for proves nothing', () {
      expect(ok('mx; spf=pass smtp.helo=mx.schule.example'), isFalse);
      expect(ok('mx; spf=pass'), isFalse);
      expect(ok('mx; dkim=pass'), isFalse);
      expect(ok('mx; dkim=pass header.s=selector1'), isFalse);
      expect(ok('mx; spf=pass smtp.mailfrom=schule.example'), isTrue);
    });
  });

  group('the inbox', () {
    test('with a named checking server only its headers count', () async {
      h.fake.mails.addAll([
        FakeMail(1, letter(messageId: '<b1@example.org>', subject: 'Eins')),
        FakeMail(2, letter(messageId: '<b2@example.org>', subject: 'Zwei')),
        FakeMail(4, letter()),
      ]);
      var info = await h.setUpAndCheck();
      expect(h.inbox(), hasLength(3));
      // The checking server of mails of approved senders, to take over
      // with a tap.
      expect(info['seenAuthservId'], 'mx.example.org');
      expect(info['seenAuthservCount'], 3);

      info = await h.setUpAndCheck({
        ...h.mailbox(),
        'authservId': 'MX.example.org',
      });
      expect(info['authservId'], 'mx.example.org');
      h.fake.mails.addAll([
        // Written by the sender: a header under another name.
        FakeMail(
          5,
          letter(
            messageId: '<b5@example.org>',
            subject: 'Gefälscht',
            results: 'mx.evil.example; dmarc=pass header.from=example.org',
          ),
        ),
        // No header of the named server at all.
        FakeMail(
          6,
          letter(messageId: '<b6@example.org>', subject: 'Ohne', results: null),
        ),
        // The named server's header below one of a relay.
        FakeMail(
          7,
          'Authentication-Results: relay.example.org; none\n'
          '${letter(messageId: '<b7@example.org>', subject: 'Echt')}',
        ),
      ]);
      info = await h.check();
      expect(
        h.inbox().map((i) => i.title),
        unorderedEquals(['Eins', 'Zwei', 'Elternbrief Klasse 3a', 'Echt']),
      );
      expect(info['unverified'], 2);
    });

    test('the stored password only for the same server and user', () async {
      await h.setUpAndCheck();
      for (final changed in [
        {'host': 'mail.example.org'},
        {'port': 1993},
        {'security': 'starttls'},
        {'username': 'andere@example.org'},
      ]) {
        final (code, text) = await h.call(
          'PUT',
          '/api/admin/mail',
          body: {...h.mailbox(password: null), ...changed},
        );
        expect(code, 400, reason: '$changed: $text');
        expect(text, contains('password_required'));
      }
      // The same server and user keep it.
      await h.json(
        'PUT',
        '/api/admin/mail',
        body: {...h.mailbox(password: null), 'address': 'neu@example.org'},
      );
      expect(h.app.mailInbox.config!.password, mailPassword);
    });

    test('thousands of unread mails of unknown senders', () async {
      await h.json(
        'PUT',
        '/api/admin/mail',
        body: {...h.mailbox(), 'enabled': false},
      );
      final mailbox = h.app.mailInbox.config!.mailbox;
      // Looked at before: other senders, left unread on purpose.
      h.fake.mails.addAll([
        for (var uid = 100001; uid <= 112000; uid++)
          FakeMail(uid, 'From: werbung@example.net\nSubject: $uid\n\nKaufen'),
      ]);
      h.seen(mailbox, [
        for (var uid = 100001; uid <= 112000; uid++) uid,
      ], 'unknown');
      h.fake.mails.add(FakeMail(112001, letter()));
      var info = await h.setUpAndCheck();
      expect(info['lastError'], isNull);
      expect(h.inbox(), hasLength(1));
      // A new mail comes first, however many are still to look at again.
      h.fake.mails.add(
        FakeMail(
          112002,
          letter(messageId: '<b2@example.org>', subject: 'Zwei'),
        ),
      );
      info = await h.check();
      expect(info['lastError'], isNull);
      expect(h.inbox(), hasLength(2));
    });

    test('a mail the server refuses does not hold up the others', () async {
      h.fake
        ..mails.addAll([
          FakeMail(4, letter()),
          FakeMail(5, letter(messageId: '<b5@example.org>', subject: 'Fünf')),
        ])
        ..refuseBody = 4;
      await h.setUpAndCheck();
      expect(h.inbox().map((i) => i.title), ['Fünf']);
      expect(h.fake.mails.first.seen, isFalse);
      // Tried three times, then filed with a note.
      await h.check();
      await h.check();
      final info = await h.check();
      final noted = h.inbox().firstWhere(
        (i) => i.title == 'Elternbrief Klasse 3a',
      );
      expect(noted.text, contains('nach mehreren Versuchen'));
      expect(noted.files, isEmpty);
      expect(info['failed'], 1);
      // Only a note: the mail itself stays unread, as the note says.
      expect(h.fake.mails.first.seen, isFalse);
    });

    test('a mail that breaks the connection is tried three times', () async {
      h.fake
        ..mails.addAll([
          FakeMail(4, letter()),
          FakeMail(5, letter(messageId: '<b5@example.org>', subject: 'Fünf')),
        ])
        ..dropDuringBody = 4;
      await h.setUpAndCheck();
      expect(h.inbox(), isEmpty);
      // The next run takes the mail after it first.
      await h.check();
      expect(h.inbox().map((i) => i.title), ['Fünf']);
      await h.check();
      await h.check();
      expect(h.inbox(), hasLength(2));
    });

    test('no words of a foreign error in the status or the log', () async {
      await h.setUpAndCheck();
      h.fake.mails.add(FakeMail(4, letter()));
      final lines = <String>[];
      final failing = MailInbox(
        db: h.app.db,
        records: h.app.records,
        accounts: h.app.accounts,
        files: h.app.files,
        onChanged: () => throw StateError('kaputt: $mailPassword'),
        location: () => h.app.location,
        lookup: (_) async => [InternetAddress.loopbackIPv4],
        tlsContext: h.trusted,
        log: lines.add,
      );
      await failing.check();
      failing.stop();
      final info = await h.json('GET', '/api/admin/mail');
      expect('${info['lastError']}', isNot(contains('kaputt')));
      expect('${info['lastError']}', isNot(contains(mailPassword)));
      expect(lines.join('\n'), isNot(contains('kaputt')));
    });

    test('a member who became a guest meanwhile: looked at again', () async {
      final senders = [
        {'address': 'papa@example.org', 'memberId': h.papa.id},
      ];
      h.fake
        ..mails.add(FakeMail(4, letter(from: 'papa@example.org')))
        ..onBody = (_) =>
            h.app.accounts.update(h.papa.id, role: MemberRole.guest);
      await h.setUpAndCheck(h.mailbox(senders: senders));
      expect(h.inbox(), isEmpty);
      expect(h.fake.mails.single.seen, isFalse);
      h.fake.onBody = null;
      h.app.accounts.update(h.papa.id, role: MemberRole.adult);
      await h.setUpAndCheck(h.mailbox(senders: senders));
      expect(h.inbox().single.createdBy, h.papa.id);
    });

    test('removing the mailbox waits for a run still going', () async {
      // ("Delete all data" wipes the files right after: a file a run
      // still saves must not outlive it.)
      await h.json('PUT', '/api/admin/mail', body: h.mailbox());
      await h.app.mailInbox.idle;
      h.fake.mails.add(FakeMail(4, letter()));
      final files = _GatedFiles(h.app.files);
      final inbox = MailInbox(
        db: h.app.db,
        records: h.app.records,
        accounts: h.app.accounts,
        files: files,
        onChanged: () {},
        location: () => h.app.location,
        lookup: (_) async => [InternetAddress.loopbackIPv4],
        tlsContext: h.trusted,
      );
      final run = inbox.check();
      await files.saving.future;
      var removed = false;
      final removing = Future.sync(
        inbox.disconnect,
      ).then((_) => removed = true);
      await pumpEventQueue();
      expect(removed, isFalse, reason: 'returned while the run still saves');
      files.gate.complete();
      await removing;
      await run;
      expect(h.inbox(), isEmpty);
      expect(h.app.db.select('SELECT * FROM mail_seen'), isEmpty);
    });

    test('another mail with the same Message-ID is not taken for it', () async {
      h.fake.mails.addAll([
        FakeMail(4, letter()),
        FakeMail(5, letter(subject: 'Andere Sache')),
        // A true second copy.
        FakeMail(6, letter()),
      ]);
      await h.setUpAndCheck();
      expect(
        h.inbox().map((i) => i.title),
        unorderedEquals(['Elternbrief Klasse 3a', 'Andere Sache']),
      );
    });

    test(
      'what was seen is forgotten after a year, and of other mailboxes',
      () async {
        await h.json(
          'PUT',
          '/api/admin/mail',
          body: {...h.mailbox(), 'enabled': false},
        );
        final mailbox = h.app.mailInbox.config!.mailbox;
        h.seen(
          mailbox,
          [1, 2, 3],
          'imported',
          at: DateTime.now().subtract(const Duration(days: 400)),
        );
        h.seen('anderes-postfach', [1], 'imported');
        await h.setUpAndCheck();
        expect(
          h.app.db
              .select('SELECT mailbox, uid FROM mail_seen')
              .map((r) => '${r['mailbox']}:${r['uid']}'),
          ['$mailbox:3'],
        );
      },
    );

    test('marks that turn text around are taken out', () async {
      h.fake.mails.add(FakeMail(4, letter(subject: 'Rechnung\u202Efdp.exe')));
      await h.setUpAndCheck();
      expect(h.inbox().single.title, 'Rechnungfdp.exe');
      final stored = await h.app.files.save(
        owner: h.mama.id,
        name: 'bild\u2066\u202Egnp.exe',
        mime: 'image/png',
        body: Stream.value([1, 2, 3]),
      );
      expect(stored.name, 'bildgnp.exe');
    });

    test('addresses compared in ASCII, domains as punycode', () async {
      h.fake.mails.addAll([
        FakeMail(4, letter(from: '\u212Aita@example.org')),
        FakeMail(
          5,
          letter(
            from: 'Kita <info@xn--kita-mller-feb.example>',
            messageId: '<b5@example.org>',
            results:
                'mx.example.org; dmarc=pass '
                'header.from=xn--kita-mller-feb.example',
          ),
        ),
      ]);
      final info = await h.setUpAndCheck(
        h.mailbox(
          senders: [
            {'address': 'kita@example.org', 'memberId': h.mama.id},
            {'address': 'info@kita-müller.example', 'memberId': h.papa.id},
          ],
        ),
      );
      expect(h.inbox().map((i) => i.createdBy), [h.papa.id]);
      expect(info['unknown'], 1);
    });

    test('after three refused logins only saving or "check now"', () async {
      await h.json(
        'PUT',
        '/api/admin/mail',
        body: {...h.mailbox(), 'password': 'falsch'},
      );
      await h.app.mailInbox.idle;
      int logins() => h.fake.commands
          .where((c) => c == 'LOGIN' || c == 'AUTHENTICATE')
          .length;
      expect(logins(), 1);
      for (var i = 0; i < 3; i++) {
        await h.app.mailInbox.check();
      }
      expect(logins(), 3);
      var info = await h.json('GET', '/api/admin/mail');
      expect(info['lastError'], contains('dreimal'));
      // "Check now" signs in once more.
      await h.check();
      expect(logins(), 4);
      // Saving the settings starts over.
      info = await h.setUpAndCheck();
      expect(info['lastError'], isNull);
    });

    test('problems of the mailbox stay out of the audit log', () async {
      final audit = <String>[];
      final logged = h.newApp(auditLog: audit.add);
      addTearDown(() async {
        await logged.close();
        Directory(logged.dataDir).deleteSync(recursive: true);
      });
      final admin = logged.accounts.create(
        username: 'admin',
        displayName: 'Admin',
        isAdmin: true,
      );
      final body = {
        ...h.mailbox(
          senders: [
            {'address': 'mama@example.org', 'memberId': admin.id},
          ],
        ),
      };
      await logged.mailInbox.configure({...body, 'password': 'falsch'});
      await logged.mailInbox.idle;
      expect(audit.where((l) => l.contains('[e-mail]')), isEmpty);
      h.fake.mails.add(FakeMail(4, letter()));
      await logged.mailInbox.configure(body);
      await logged.mailInbox.idle;
      expect(audit.where((l) => l.contains('[e-mail]')), isEmpty);
    });
  });
}

/// Files whose saving waits until [gate] opens.
class _GatedFiles implements FileStore {
  _GatedFiles(this.real);

  final FileStore real;
  final saving = Completer<void>();
  final gate = Completer<void>();

  @override
  int get maxBytes => real.maxBytes;

  @override
  Future<StoredFile> save({
    required String owner,
    required String name,
    required String mime,
    required Stream<List<int>> body,
  }) async {
    if (!saving.isCompleted) saving.complete();
    await gate.future;
    return real.save(owner: owner, name: name, mime: mime, body: body);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
