// Findings of the security review of the e-mail inbox (#626) that need
// what the fixes added: the reader in an isolate, the sender parser, the
// checking server, "check now" and the separate logs.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:famio_server/src/mail/mail_inbox.dart';
import 'package:famio_server/src/mail/mail_message.dart';
import 'package:famio_server/src/security.dart' show withoutHiddenMarks;
import 'package:test/test.dart';

import 'fake_imap.dart';
import 'mail_harness.dart';

Uint8List _mail(String text) =>
    Uint8List.fromList(utf8.encode(text.replaceAll('\n', '\r\n')));

void main() {
  final h = MailHarness()..register();

  test('reading in an isolate ends after the time limit', () async {
    final bytes = _mail(
      'From: a@example.org\nSubject: Hallo\nContent-Type: text/plain\n\nText\n',
    );
    final mail = await parseMailIsolated(bytes);
    expect(mail.subject, 'Hallo');
    expect(mail.text, 'Text');
    // Longer than allowed: the isolate is ended, not waited for.
    final large = _mail(
      'From: a@example.org\nContent-Type: multipart/mixed; boundary=b\n\n'
      '--b\nContent-Type: application/pdf\n'
      'Content-Transfer-Encoding: base64\n\n'
      '${base64.encode(List<int>.filled(15 * 1024 * 1024, 7))}\n--b--\n',
    );
    final clock = Stopwatch()..start();
    await expectLater(
      parseMailIsolated(large, limit: const Duration(milliseconds: 1)),
      throwsA(isA<MailTooComplex>()),
    );
    expect(clock.elapsed, lessThan(const Duration(seconds: 2)));
    await expectLater(
      parseMailIsolated(
        _mail('From: a@example.org\n'),
        limits: const MailLimits(maxMessageBytes: 4),
      ),
      throwsA(isA<MailFormatException>()),
    );
  });

  test('a mail that takes too long to read: filed with a note, once', () async {
    await h.setUpAndCheck();
    h.fake.mails.add(FakeMail(4, letter()));
    final slow = MailInbox(
      db: h.app.db,
      records: h.app.records,
      accounts: h.app.accounts,
      files: h.app.files,
      onChanged: () {},
      location: () => h.app.location,
      lookup: (_) async => [InternetAddress.loopbackIPv4],
      tlsContext: h.trusted,
      parseLimit: const Duration(seconds: 3),
      // The real reader against a limit of nothing won now and then; that
      // it gives up in time is tested above.
      read: (_, _, limit, _) async {
        expect(limit, const Duration(seconds: 3));
        throw const MailTooComplex();
      },
    );
    addTearDown(slow.stop);
    await slow.check();
    await slow.check();
    final item = h.inbox().single;
    expect(item.text, contains('nicht in angemessener Zeit'));
    expect(h.fake.mails.single.seen, isFalse);
    expect(slow.info()['failed'], 1);
  });

  test('the sender parser and the ASCII form of domains', () {
    expect(parseSender('Kita <INFO@School.Example>')!.name, 'Kita');
    expect(parseSender('info@school.example (Kita)')!.name, 'Kita');
    expect(parseSender('"A \\"B\\"" <a@school.example>')!.name, 'A "B"');
    expect(parseSender('a@school.example\u0000'), isNull);
    expect(asciiDomain('münchen.example'), 'xn--mnchen-3ya.example');
    expect(asciiDomain('bücher.example'), 'xn--bcher-kva.example');
    expect(asciiDomain('a..example'), isNull);
    expect(asciiDomain('example.'), isNull);
    expect(asciiLower('ÄBC\u212A'), 'Äbc\u212A');
  });

  test('hidden marks: bidirectional ones and invisible spaces', () {
    expect(
      withoutHiddenMarks('a\u2066b\u200Fc\uFEFFd\u202Ee\u200Bf'),
      'abcdef',
    );
    // Joiners stay: emoji need them.
    expect(
      withoutHiddenMarks('\u{1F468}\u200D\u{1F467}'),
      '\u{1F468}\u200D\u{1F467}',
    );
  });

  test('the checking server of a header', () {
    bool confirmed(List<String> headers) => MailInbox.confirmedBy(
      headers,
      'eltern@schule.example',
      authservId: 'mx.example.org',
    );
    const pass = 'dmarc=pass header.from=schule.example';
    expect(confirmed(['mx.evil.example; $pass']), isFalse);
    expect(confirmed([pass]), isFalse);
    expect(confirmed(const []), isFalse);
    expect(
      confirmed(['relay.example.org; none', 'mx.example.org 1; $pass']),
      isTrue,
    );
    expect(confirmed(['MX.example.org (checked); $pass']), isTrue);
    // A DMARC failure in any of its headers wins.
    expect(
      confirmed([
        'mx.example.org; dmarc=fail header.from=schule.example',
        'mx.example.org; $pass',
      ]),
      isFalse,
    );
    // Without a named server nothing confirms: the topmost header, or none
    // at all, may come from the sender (#639).
    expect(MailInbox.confirmedBy(const [], 'eltern@schule.example'), isFalse);
    expect(
      MailInbox.confirmedBy(['mx.example.org; $pass'], 'eltern@schule.example'),
      isFalse,
    );
    expect(MailInbox.authservIdOf('mx.example.org 1; none'), 'mx.example.org');
    expect(MailInbox.authservIdOf('spf=pass smtp.mailfrom=a.example'), isNull);
  });

  test('"check now" answers in time while the run goes on', () async {
    h.fake
      ..mails.add(FakeMail(4, letter()))
      ..stallBody = 4;
    await h.json('PUT', '/api/admin/mail', body: h.mailbox());
    final quick = MailInbox(
      db: h.app.db,
      records: h.app.records,
      accounts: h.app.accounts,
      files: h.app.files,
      onChanged: () {},
      location: () => h.app.location,
      lookup: (_) async => [InternetAddress.loopbackIPv4],
      tlsContext: h.trusted,
      checkWait: const Duration(milliseconds: 300),
    );
    final clock = Stopwatch()..start();
    await quick.checkNow();
    expect(clock.elapsed, lessThan(const Duration(seconds: 2)));
    expect(quick.info()['running'], isTrue);
    quick.stop();
    await quick.idle;
  });

  test('problems to the server log, filed mails to the audit log', () async {
    final audit = <String>[];
    final problems = <String>[];
    final inbox = MailInbox(
      db: h.app.db,
      records: h.app.records,
      accounts: h.app.accounts,
      files: h.app.files,
      onChanged: () {},
      location: () => h.app.location,
      lookup: (_) async => [InternetAddress.loopbackIPv4],
      tlsContext: h.trusted,
      log: problems.add,
      audit: audit.add,
    );
    addTearDown(inbox.stop);
    await h.json(
      'PUT',
      '/api/admin/mail',
      body: {...h.mailbox(), 'password': 'falsch', 'enabled': false},
    );
    await h.app.mailInbox.idle;
    await inbox.configure({...h.mailbox(), 'password': 'falsch'});
    await inbox.idle;
    expect(problems, [contains('[e-mail] Postfach nicht abrufbar (login)')]);
    expect(audit, isEmpty);
    h.fake.mails.add(FakeMail(4, letter()));
    await inbox.configure(h.mailbox());
    await inbox.idle;
    expect(audit.single, contains('@mama'));
    expect(audit.single, isNot(contains('mama@example.org')));
  });
}
