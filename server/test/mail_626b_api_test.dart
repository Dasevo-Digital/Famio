// Findings of the second review of the e-mail inbox (#626) that need what
// the fixes added: stopping a mail being read, and the reader of a mail
// as a parameter.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:famio_server/src/mail/mail_inbox.dart';
import 'package:famio_server/src/mail/mail_message.dart';
import 'package:test/test.dart';

import 'fake_imap.dart';
import 'mail_harness.dart';

Uint8List _mail(String text) =>
    Uint8List.fromList(utf8.encode(text.replaceAll('\n', '\r\n')));

void main() {
  final h = MailHarness()..register();

  MailInbox inbox(MailReader read) => MailInbox(
    db: h.app.db,
    records: h.app.records,
    accounts: h.app.accounts,
    files: h.app.files,
    onChanged: () {},
    location: () => h.app.location,
    lookup: (_) async => [InternetAddress.loopbackIPv4],
    tlsContext: h.trusted,
    read: read,
  );

  test('N7: a mail being read is stopped at once', () async {
    final large = _mail(
      'From: a@example.org\nContent-Type: multipart/mixed; boundary=b\n\n'
      '--b\nContent-Type: application/pdf\n'
      'Content-Disposition: attachment; filename=a.pdf\n'
      'Content-Transfer-Encoding: base64\n\n'
      '${base64.encode(List<int>.filled(15 * 1024 * 1024, 7))}\n--b--\n',
    );
    void Function()? stop;
    final reading = parseMailIsolated(large, onStart: (s) => stop = s);
    final clock = Stopwatch()..start();
    while (stop == null) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
    stop!();
    await expectLater(reading, throwsA(isA<MailReadStopped>()));
    expect(clock.elapsed, lessThan(const Duration(seconds: 2)));
    // Read to the end, the files come back whole.
    final mail = await parseMailIsolated(large);
    expect(mail.attachments.single.bytes, hasLength(15 * 1024 * 1024));
    expect(mail.attachments.single.bytes.last, 7);
  });

  test('N7: stopping the server does not wait for a mail being read', () async {
    await h.setUpAndCheck();
    h.fake.mails.add(FakeMail(4, letter()));
    final started = Completer<void>();
    final slow = inbox((bytes, limits, limit, onStart) {
      final result = Completer<ParsedMail>();
      onStart(() {
        if (!result.isCompleted) result.completeError(const MailReadStopped());
      });
      started.complete();
      return result.future;
    });
    final run = slow.check();
    await started.future;
    slow.stop();
    await run.timeout(const Duration(seconds: 2));
    expect(h.inbox(), isEmpty);
  });

  test('N7: no isolate for now is another try, not unreadable', () async {
    await h.setUpAndCheck();
    h.fake.mails.add(FakeMail(4, letter()));
    var calls = 0;
    final flaky = inbox((bytes, limits, limit, onStart) {
      if (calls++ == 0) throw IsolateSpawnException('no isolate');
      return parseMailIsolated(bytes, limits: limits, onStart: onStart);
    });
    addTearDown(flaky.stop);
    await flaky.check();
    expect(h.inbox(), isEmpty);
    expect(h.fake.mails.single.seen, isFalse);
    await flaky.check();
    final item = h.inbox().single;
    expect(item.text, startsWith('Bitte bis Freitag'));
    expect(item.files.single.name, 'Einverstaendnis.pdf');
    expect(h.fake.mails.single.seen, isTrue);
  });
}
