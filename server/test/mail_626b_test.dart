// Findings of the second review of the e-mail inbox (#626). Only what
// existed before these fixes is used, so every test can also be run
// against the code before them (and fails there).
import 'package:famio_server/src/mail/mail_inbox.dart';
import 'package:famio_server/src/mail/mail_message.dart';
import 'package:famio_shared/famio_shared.dart';
import 'package:test/test.dart';

import 'fake_imap.dart';
import 'mail_harness.dart';

void main() {
  final h = MailHarness()..register();

  test('N1: only the topmost header of the named server counts', () async {
    const real =
        'mx.example.org; spf=softfail smtp.mailfrom=mama@example.org; '
        'dmarc=none';
    // Written by the sender under the same name, below the real one.
    const forged =
        'mx.example.org; spf=pass smtp.mailfrom=mama@example.org; '
        'dmarc=pass header.from=example.org';
    expect(
      MailInbox.confirmedBy(
        [real, forged],
        'mama@example.org',
        authservId: 'mx.example.org',
      ),
      isFalse,
    );
    expect(
      MailInbox.confirmedBy(
        ['relay.example.org; none', forged, real],
        'mama@example.org',
        authservId: 'mx.example.org',
      ),
      isTrue,
    );
    h.fake.mails.add(
      FakeMail(4, 'Authentication-Results: $real\n${letter(results: forged)}'),
    );
    final info = await h.setUpAndCheck({
      ...h.mailbox(),
      'authservId': 'mx.example.org',
    });
    expect(h.inbox(), isEmpty);
    expect(info['unverified'], 1);
  });

  test('N2: the checking server is suggested from approved senders', () async {
    String spam(int n) =>
        'Authentication-Results: mx.evil.example; dmarc=pass '
        'header.from=example.net\n'
        'From: angebot@example.net\nSubject: Angebot $n\n\nKaufen';
    h.fake.mails.addAll([
      FakeMail(4, letter(messageId: '<b4@example.org>', subject: 'Vier')),
      FakeMail(5, letter(messageId: '<b5@example.org>', subject: 'Fünf')),
      for (var uid = 6; uid <= 10; uid++) FakeMail(uid, spam(uid)),
    ]);
    var info = await h.setUpAndCheck();
    // Two approved mails are not enough, spam names nothing.
    expect(info['seenAuthservId'], isNull);
    h.fake.mails.add(
      FakeMail(11, letter(messageId: '<b11@example.org>', subject: 'Elf')),
    );
    info = await h.check();
    expect(info['seenAuthservId'], 'mx.example.org');
    expect(info['seenAuthservCount'], 3);
  });

  test('N3, N10: a refused header fetch holds up only that mail', () async {
    h.fake
      ..mails.addAll([
        FakeMail(4, letter()),
        FakeMail(5, letter(messageId: '<b5@example.org>', subject: 'Fünf')),
      ])
      ..refuseHeader = 4;
    var info = await h.setUpAndCheck();
    expect(info['lastError'], isNull);
    expect(h.inbox().map((i) => i.title), ['Fünf']);
    await h.check();
    info = await h.check();
    expect(info['failed'], 1);
    expect(h.inbox(), hasLength(1));
    // Saving the settings tries it again.
    h.fake.refuseHeader = null;
    await h.setUpAndCheck();
    expect(h.inbox(), hasLength(2));
  });

  test('N4: a mail of an approved sender before 12,000 others', () async {
    h.fake.mails.addAll([
      for (var uid = 100001; uid <= 112000; uid++)
        FakeMail(uid, 'From: werbung@example.net\nSubject: $uid\n\nKaufen'),
      FakeMail(112001, letter()),
    ]);
    final info = await h.setUpAndCheck();
    expect(info['lastError'], isNull);
    expect(h.inbox(), hasLength(1));
    // The others are looked at bit by bit, a new approved mail first.
    h.fake.mails.add(
      FakeMail(112002, letter(messageId: '<b2@example.org>', subject: 'Zwei')),
    );
    await h.check();
    expect(h.inbox(), hasLength(2));
  });

  test('N5: a mail filed only as a note stays unread', () async {
    final big = 'x' * (MailLimits().maxMessageBytes + 10);
    h.fake.mails.add(FakeMail(4, letter(body: big)));
    await h.setUpAndCheck();
    expect(h.inbox().single.text, contains('zu groß'));
    expect(h.fake.mails.single.seen, isFalse);
    // And it is not filed again.
    await h.check();
    expect(h.inbox(), hasLength(1));
  });

  test('N6: a login refused for now does not stop fetching', () async {
    h.fake
      ..refuseLogin = true
      ..loginCode = 'UNAVAILABLE';
    await h.json('PUT', '/api/admin/mail', body: h.mailbox());
    await h.app.mailInbox.idle;
    for (var i = 0; i < 3; i++) {
      await h.app.mailInbox.check();
    }
    int logins() => h.fake.commands.where((c) => c == 'LOGIN').length;
    expect(logins(), 4);
    final info = await h.json('GET', '/api/admin/mail');
    expect(info['lastError'], contains('gerade nicht an'));
    expect(h.app.notices.after(h.mama.id, 0), isEmpty);
  });

  test('N6: the admins hear once that fetching stopped', () async {
    await h.json(
      'PUT',
      '/api/admin/mail',
      body: {...h.mailbox(), 'password': 'falsch'},
    );
    await h.app.mailInbox.idle;
    for (var i = 0; i < 3; i++) {
      await h.app.mailInbox.check();
    }
    await h.check();
    List<Object?> stopped(FamilyMember m) => [
      for (final n in h.app.notices.after(m.id, 0))
        if ('${n['title']}' == 'E-Mail-Eingang angehalten') n,
    ];
    expect(stopped(h.mama), hasLength(1));
    expect(stopped(h.papa), isEmpty);
  });

  test('N8: domains in lower case and composed, look-alikes refused', () {
    const approved = 'xn--kita-mller-feb.example';
    expect(asciiDomain('kita-müller.example'), approved);
    expect(asciiDomain('KITA-MÜLLER.example'), approved);
    // u + U+0308 is ü.
    expect(asciiDomain('kita-mu\u0308ller.example'), approved);
    expect(normalizeAddress('Info@KITA-MÜLLER.Example'), 'info@$approved');
    // The Kelvin sign, a full-width letter, a dotted capital I, an accent
    // without its letter: no domain.
    expect(asciiDomain('\u212Aita-müller.example'), isNull);
    expect(asciiDomain('\u212Aita.example'), isNull);
    expect(asciiDomain('\uFF4Bita-müller.example'), isNull);
    expect(asciiDomain('\u0130stanbul.example'), isNull);
    expect(asciiDomain('kita-m\u0308ller.example'), isNull);
    expect(normalizeAddress('kita@\u212Aita.example'), '');
  });

  test('N9: unreadable senders counted, a comma in the name read', () async {
    h.fake.mails.addAll([
      FakeMail(4, letter(from: 'Müller, Hans <mama@example.org>')),
      FakeMail(
        5,
        letter(
          from: 'Hans: Müller <mama@example.org>',
          messageId: '<b5@example.org>',
        ),
      ),
      FakeMail(
        6,
        letter(
          from: 'Kita <mama@example.org>, x@example.net',
          messageId: '<b6@example.org>',
        ),
      ),
    ]);
    final info = await h.setUpAndCheck();
    expect(h.inbox().single.text, contains('Müller, Hans'));
    expect(info['unreadable'], 2);
    expect(info['unknown'], 0);
  });
}
