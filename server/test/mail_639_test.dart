// The e-mail inbox trusts only the checks of the mail server entered as the
// checking one (#639): a ";" in a quoted sender address is no result of its
// own, and without the checking server nothing is filed.
import 'package:famio_server/src/mail/mail_inbox.dart';
import 'package:test/test.dart';

import 'fake_imap.dart';
import 'mail_harness.dart';

/// What the receiving server writes for a mail whose envelope sender was
/// chosen as `"x;dkim=pass header.d=example.org y"@evil.example`: SPF fails,
/// no DKIM signature, no DMARC record for the From's domain.
const _forged =
    'mx.example.org; spf=fail '
    'smtp.mailfrom="x;dkim=pass header.d=example.org y"@evil.example; '
    'dkim=none; dmarc=none header.from=example.org';

const _confirmed =
    'mx.example.org; dkim=pass header.d=example.org; '
    'spf=pass smtp.mailfrom=mama@example.org; dmarc=pass header.from=example.org';

void main() {
  final h = MailHarness()..register();

  test('a quoted ";" in the envelope sender is no result of its own', () {
    bool confirmed(String header) => MailInbox.confirmedBy(
      [header],
      'mama@example.org',
      authservId: 'mx.example.org',
    );
    expect(confirmed(_forged), isFalse);
    // Quoted parentheses are no comment, escaped quotes do not end one.
    expect(
      confirmed(
        'mx.example.org; spf=fail smtp.mailfrom="(a;\\"b";dkim=pass '
        'header.d=example.org)"@evil.example; dmarc=none',
      ),
      isFalse,
    );
    expect(confirmed(_confirmed), isTrue);
    expect(
      confirmed(
        'mx.example.org (checked; "quoted"); '
        'spf=pass smtp.mailfrom="mama"@example.org',
      ),
      isTrue,
    );
    expect(
      MailInbox.authservIdOf('mx.example.org (a;b) 1; spf=pass'),
      'mx.example.org',
    );
  });

  test('a forged mail stays out of the inbox', () async {
    h.fake.mails.add(
      FakeMail(
        4,
        letter(
          results: _forged,
          subject: 'Zahlungsaufforderung Klassenfahrt',
          messageId: '<forged-1@evil.example>',
        ),
      ),
    );
    final info = await h.setUpAndCheck();
    expect(h.inbox(), isEmpty);
    expect(info['unverified'], 1);
  });

  test(
    'without the checking server mails wait; entered, they are filed',
    () async {
      h.fake.mails
        ..add(FakeMail(4, letter(results: _confirmed)))
        ..add(
          FakeMail(
            5,
            letter(results: _confirmed, messageId: '<brief-2@example.org>'),
          ),
        )
        ..add(
          FakeMail(
            6,
            letter(results: _confirmed, messageId: '<brief-3@example.org>'),
          ),
        )
        // No check at all: nothing confirms it.
        ..add(
          FakeMail(
            7,
            letter(results: null, messageId: '<brief-4@example.org>'),
          ),
        );
      final without = {...h.mailbox()}..remove('authservId');
      var info = await h.setUpAndCheck(without);
      expect(h.inbox(), isEmpty);
      expect(info['waiting'], 3);
      expect(info['unverified'], 1);
      expect(h.fake.mails.every((m) => !m.seen), isTrue);
      // The checking server of the waiting mails is suggested.
      expect(info['seenAuthservId'], 'mx.example.org');
      expect(info['seenAuthservCount'], 3);

      info = await h.setUpAndCheck({
        ...without,
        'authservId': 'mx.example.org',
      });
      expect(h.inbox(), hasLength(3));
      expect(info['waiting'], 0);
      expect(info['unverified'], 1);
    },
  );
}
