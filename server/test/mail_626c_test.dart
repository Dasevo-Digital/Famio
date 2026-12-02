// Findings of the third review of the e-mail inbox (#626). Only what
// existed before these fixes is used, so every test can also be run
// against the code before them.
import 'package:famio_server/src/mail/mail_message.dart';
import 'package:test/test.dart';

import 'fake_imap.dart';
import 'mail_harness.dart';

void main() {
  final h = MailHarness()..register();

  String tooLarge() => letter(body: 'x' * (MailLimits().maxMessageBytes + 10));

  test('a note is not filed again after the folder is renumbered', () async {
    h.fake.mails.add(FakeMail(4, tooLarge()));
    await h.setUpAndCheck();
    expect(h.inbox().single.text, contains('zu groß'));
    // Same mail, new numbering: the note is there, the mail stays unread.
    h.fake
      ..uidValidity = 8
      ..mails.clear()
      ..mails.add(FakeMail(1, tooLarge()));
    var info = await h.check();
    expect(h.inbox(), hasLength(1));
    expect(h.fake.mails.single.seen, isFalse);
    expect(info['failed'], 1);
    info = await h.check();
    expect(h.inbox(), hasLength(1));
    expect(h.fake.mails.single.seen, isFalse);
  });

  test('a year on, what is still unread is not forgotten', () async {
    h.fake.mails.addAll([
      // Filed as a note, left unread.
      FakeMail(4, tooLarge()),
      // Of another sender; read later in a mail program.
      FakeMail(5, 'From: werbung@example.net\nSubject: Fünf\n\nKaufen'),
      FakeMail(6, 'From: werbung@example.net\nSubject: Sechs\n\nKaufen'),
    ]);
    await h.setUpAndCheck();
    expect(h.inbox(), hasLength(1));
    h.fake.mails[1].seen = true;
    // A year passes.
    h.app.db.execute('UPDATE mail_seen SET at = ?', [
      DateTime.now().subtract(const Duration(days: 400)).millisecondsSinceEpoch,
    ]);
    await h.check();
    expect(h.fake.mails.first.seen, isFalse);
    expect(h.inbox(), hasLength(1));
    // The read mail is forgotten, the unread ones are kept.
    expect(
      h.app.db
          .select('SELECT uid, outcome FROM mail_seen ORDER BY uid')
          .map((r) => '${r['uid']}:${r['outcome']}'),
      ['4:noted', '6:unknown'],
    );
    await h.check();
    expect(h.fake.mails.first.seen, isFalse);
    expect(h.inbox(), hasLength(1));
  });

  group('a refused login', () {
    Future<int> logins(String? code) async {
      h.fake
        ..refuseLogin = true
        ..loginCode = code;
      await h.json('PUT', '/api/admin/mail', body: h.mailbox());
      await h.app.mailInbox.idle;
      for (var i = 0; i < 3; i++) {
        await h.app.mailInbox.check();
      }
      return h.fake.commands.where((c) => c == 'LOGIN').length;
    }

    List<Object?> stopped() => [
      for (final n in h.app.notices.after(h.mama.id, 0))
        if ('${n['title']}' == 'E-Mail-Eingang angehalten') n,
    ];

    test('with another code than one for now stops fetching', () async {
      expect(await logins('ALERT'), 3);
      expect(stopped(), hasLength(1));
    });

    test('without a code stops fetching', () async {
      expect(await logins(null), 3);
      expect(stopped(), hasLength(1));
    });

    test('for now does not', () async {
      expect(await logins('SERVERBUG'), 4);
      expect(stopped(), isEmpty);
    });
  });

  group('the suggested checking server', () {
    test('only mails it confirms count', () async {
      // Mails that only claim an approved sender.
      const failed =
          'mx.forged.example; spf=fail smtp.mailfrom=mama@example.org; '
          'dmarc=fail header.from=example.org';
      h.fake.mails.addAll([
        for (var uid = 4; uid <= 7; uid++)
          FakeMail(
            uid,
            letter(
              results: failed,
              messageId: '<f$uid@example.org>',
              subject: 'F$uid',
            ),
          ),
      ]);
      final info = await h.setUpAndCheck();
      expect(info['unverified'], 4);
      expect(info['seenAuthservId'], isNull);
    });

    test('is the entered one when it confirmed them', () async {
      h.fake.mails.addAll([
        for (var uid = 4; uid <= 6; uid++)
          FakeMail(
            uid,
            'Authentication-Results: relay.example.org; none\n'
            '${letter(messageId: '<r$uid@example.org>', subject: 'R$uid')}',
          ),
      ]);
      final info = await h.setUpAndCheck({
        ...h.mailbox(),
        'authservId': 'mx.example.org',
      });
      expect(h.inbox(), hasLength(3));
      // Nothing to take over instead of the one entered.
      expect(info['seenAuthservId'], 'mx.example.org');
    });
  });
}
