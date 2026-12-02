// The MIME reader of the e-mail inbox: real mails in their usual shapes,
// and hostile ones that must neither crash nor hang the server.
import 'dart:convert';
import 'dart:typed_data';

import 'package:famio_server/src/mail/mail_message.dart';
import 'package:test/test.dart';

Uint8List _mail(String text) =>
    Uint8List.fromList(utf8.encode(text.replaceAll('\n', '\r\n')));

Uint8List _latin1Mail(String text) =>
    Uint8List.fromList(latin1.encode(text.replaceAll('\n', '\r\n')));

void main() {
  test('plain UTF-8 text', () {
    final mail = parseMail(
      _mail('''From: "Grundschule Am Park" <sekretariat@schule.example>
To: familie@example.org
Subject: Elternabend am Donnerstag
Date: Tue, 1 Dec 2026 08:15:00 +0100
Message-ID: <abc.123@schule.example>
Content-Type: text/plain; charset=utf-8
Content-Transfer-Encoding: 8bit

Liebe Eltern,

der Elternabend ist am Donnerstag um 19:30 Uhr in Raum 12.
Grüße, Frau Müller
'''),
    );
    expect(mail.subject, 'Elternabend am Donnerstag');
    expect(mail.from.single.address, 'sekretariat@schule.example');
    expect(mail.from.single.name, 'Grundschule Am Park');
    expect(mail.messageId, 'abc.123@schule.example');
    expect(mail.date, DateTime.utc(2026, 12, 1, 7, 15));
    expect(mail.text, startsWith('Liebe Eltern,\n\nder Elternabend'));
    expect(mail.text, contains('Grüße, Frau Müller'));
    expect(mail.attachments, isEmpty);
  });

  test('quoted-printable in Latin-1 with folded header and soft breaks', () {
    final mail = parseMail(
      _latin1Mail('''From: Kita Sonnenschein
 <info@kita.example>
Subject: =?ISO-8859-1?Q?Schlie=DFtage_im_Dezember?=
Content-Type: text/plain; charset="ISO-8859-1"
Content-Transfer-Encoding: quoted-printable

Die Kita ist vom 23.12. bis 2.1. geschlossen. Bitte denken Sie an die M=FC=
tzen und Handschuhe f=FCr den Ausflug=3D Spa=DF.
'''),
    );
    expect(mail.from.single.address, 'info@kita.example');
    expect(mail.from.single.name, 'Kita Sonnenschein');
    expect(mail.subject, 'Schließtage im Dezember');
    expect(mail.text, contains('Mützen und Handschuhe für den Ausflug= Spaß.'));
  });

  test('Windows-1252 and ISO-8859-15 bytes', () {
    expect(decodeCharset([0x80, 0x20, 0x84, 0x93], 'windows-1252'), '€ „“');
    expect(decodeCharset([0xa4, 0xe4], 'iso-8859-15'), '€ä');
    expect(decodeCharset([0xe4], 'ISO_8859-1'), 'ä');
    // Unknown charset: UTF-8 if it is, else Latin-1.
    expect(decodeCharset(utf8.encode('Grüße'), 'x-unknown'), 'Grüße');
    expect(decodeCharset([0x47, 0x72, 0xfc], 'x-unknown'), 'Grü');
    // Declared ASCII with 8-bit garbage: replacement characters.
    expect(decodeCharset([0x41, 0xff], 'us-ascii'), 'A�');
  });

  test('multipart/alternative prefers the plain text', () {
    final mail = parseMail(
      _mail('''From: verein@example.org
Subject: Training
MIME-Version: 1.0
Content-Type: multipart/alternative; boundary="ALT"

--ALT
Content-Type: text/plain; charset=utf-8

Training fällt aus.
--ALT
Content-Type: text/html; charset=utf-8

<p>Training <b>fällt</b> aus.</p>
--ALT--
'''),
    );
    expect(mail.text, 'Training fällt aus.');
  });

  test('an HTML-only mail becomes readable text', () {
    final mail = parseMail(
      _mail('''From: praxis@example.org
Subject: Termin
Content-Type: text/html; charset=utf-8

<html><head><title>x</title><style>p { color: red }</style>
<script>alert("hi")</script></head><body>
<h1>Ihr Termin</h1><p>Am <b>Montag</b>,&nbsp;10:00&nbsp;Uhr.<br>Bitte mitbringen:</p>
<ul><li>Versichertenkarte</li><li>Impfpass &amp; Heft</li></ul>
<p><a href="https://praxis.example.org/absagen">Termin absagen</a></p>
<!-- <p>versteckt</p> -->
<p>Gr&uuml;&szlig;e &#8211; Ihr Team &#x2764;</p>
</body></html>
'''),
    );
    expect(mail.text, isNot(contains('alert')));
    expect(mail.text, isNot(contains('color')));
    expect(mail.text, isNot(contains('versteckt')));
    expect(mail.text, contains('Ihr Termin'));
    expect(mail.text, contains('Am Montag, 10:00 Uhr.\nBitte mitbringen:'));
    expect(mail.text, contains('• Versichertenkarte\n• Impfpass & Heft'));
    expect(
      mail.text,
      contains('Termin absagen (https://praxis.example.org/absagen)'),
    );
    expect(mail.text, contains('Grüße – Ihr Team ❤'));
  });

  test('multipart/mixed with a PDF and a photo', () {
    final pdf = utf8.encode('%PDF-1.7 Einverständniserklärung');
    final photo = List<int>.generate(80 * 1024, (i) => i % 251);
    final mail = parseMail(
      _mail('''From: Klassenlehrerin <lehrerin@schule.example>
Subject: Ausflug Zoo
Content-Type: multipart/mixed; boundary="==MIX=="

This is a multi-part message in MIME format.
--==MIX==
Content-Type: multipart/alternative; boundary="inner"

--inner
Content-Type: text/plain; charset=us-ascii

Bitte die Erklaerung unterschreiben.
--inner
Content-Type: text/html; charset=us-ascii

<p>Bitte die Erklaerung unterschreiben.</p>
--inner--

--==MIX==
Content-Type: application/pdf; name="Erklaerung.pdf"
Content-Disposition: attachment; filename="Erklaerung.pdf"
Content-Transfer-Encoding: base64

${base64.encode(pdf).replaceAllMapped(RegExp('.{1,60}'), (m) => '${m[0]}\n')}
--==MIX==
Content-Type: image/jpeg
Content-Disposition: attachment; filename=zoo.jpg
Content-Transfer-Encoding: base64

${base64.encode(photo)}
--==MIX==--
Epilog
'''),
    );
    expect(mail.text, 'Bitte die Erklaerung unterschreiben.');
    expect(mail.attachments, hasLength(2));
    final first = mail.attachments.first;
    expect(first.name, 'Erklaerung.pdf');
    expect(first.mime, 'application/pdf');
    expect(first.bytes, pdf);
    expect(first.inline, isFalse);
    expect(mail.attachments.last.name, 'zoo.jpg');
    expect(mail.attachments.last.bytes, photo);
  });

  test('multipart/related: the HTML root and its pictures', () {
    final logo = List<int>.filled(600, 7);
    final mail = parseMail(
      _mail('''From: arzt@example.org
Subject: Befund
Content-Type: multipart/alternative; boundary=a1

--a1
Content-Type: multipart/related; boundary=r1

--r1
Content-Type: text/html; charset=utf-8

<p>Befund liegt bei.</p><img src="cid:logo" alt="">
--r1
Content-Type: image/png
Content-ID: <logo>
Content-Transfer-Encoding: base64

${base64.encode(logo)}
--r1--
--a1--
'''),
    );
    expect(mail.text, 'Befund liegt bei.');
    expect(mail.attachments.single.inline, isTrue);
    expect(mail.attachments.single.mime, 'image/png');
    expect(mail.attachments.single.name, 'anhang-1.png');
  });

  test('encoded words: B and Q, adjacent and split in a character', () {
    expect(decodeWords('=?UTF-8?B?w5xiZXJyYXNjaHVuZw==?='), 'Überraschung');
    expect(decodeWords('=?utf-8?q?Sch=C3=B6ne_Ferien?='), 'Schöne Ferien');
    // The space between two encoded words goes.
    expect(decodeWords('=?UTF-8?Q?Gr=C3=BC?= =?UTF-8?Q?=C3=9Fe?='), 'Grüße');
    // "ü" split between two words (C3 | BC).
    expect(decodeWords('=?UTF-8?B?R3LD?= =?UTF-8?B?vA==?='), 'Grü');
    expect(
      decodeWords('Re: =?iso-8859-1?q?K=FCndigung?= ok'),
      'Re: Kündigung ok',
    );
    // Not an encoded word.
    expect(decodeWords('a =? b ?= c'), 'a =? b ?= c');
  });

  test('RFC 2231 file names, also continued, and encoded words in them', () {
    final (_, single) = parseParameters(
      "attachment; filename*=utf-8''Zeugnis%20M%C3%A4rz.pdf",
    );
    expect(single['filename'], 'Zeugnis März.pdf');
    final (_, continued) = parseParameters(
      "attachment; filename*0*=iso-8859-1'de'Sch%F6ne; "
      'filename*1=" Ferien"; filename*2*=%2Epdf',
    );
    expect(continued['filename'], 'Schöne Ferien.pdf');
    final (type, words) = parseParameters(
      'application/pdf; name="=?UTF-8?Q?Anmeldung_M=C3=BCller.pdf?="',
    );
    expect(type, 'application/pdf');
    expect(words['name'], 'Anmeldung Müller.pdf');

    final mail = parseMail(
      _mail("""From: a@example.org
Subject: x
Content-Type: multipart/mixed; boundary=b

--b
Content-Type: application/octet-stream
Content-Disposition: attachment; filename*=UTF-8''..%2F..%2Fetc%2Fpasswd

data
--b--
"""),
    );
    // No way out of the directory; the content decides the type.
    expect(mail.attachments.single.name, 'passwd');
  });

  test('a boundary inside that begins like the one outside', () {
    final mail = parseMail(
      _mail('''From: a@example.org
Content-Type: multipart/mixed; boundary=b

--b
Content-Type: multipart/alternative; boundary=b-inner

--b-inner
Content-Type: text/plain

Innen.
--b-inner--
--b
Content-Type: text/plain; name=notiz.txt
Content-Disposition: attachment; filename=notiz.txt

Datei
--b--
'''),
    );
    expect(mail.text, 'Innen.');
    expect(mail.attachments.single.name, 'notiz.txt');
  });

  test('the signature of a signed mail is no attachment', () {
    final mail = parseMail(
      _mail('''From: a@example.org
Content-Type: multipart/signed; protocol="application/pkcs7-signature"; boundary=s

--s
Content-Type: text/plain

Unterschrieben.
--s
Content-Type: application/pkcs7-signature; name=smime.p7s
Content-Transfer-Encoding: base64

AAEC
--s--
'''),
    );
    expect(mail.text, 'Unterschrieben.');
    expect(mail.attachments, isEmpty);
  });

  test('format=flowed text is joined', () {
    final mail = parseMail(
      _mail(
        'From: a@example.org\n'
        'Content-Type: text/plain; charset=utf-8; format=flowed\n\n'
        // A line ending in a space goes on in the next one.
        'Das ist ein langer Satz, der umgebrochen \n'
        'wurde.\n\nNeuer Absatz.\n',
      ),
    );
    expect(
      mail.text,
      'Das ist ein langer Satz, der umgebrochen wurde.\n\nNeuer Absatz.',
    );
  });

  test('address lists', () {
    expect(
      parseAddressList('Max <MAX@Example.ORG>').single.address,
      'max@example.org',
    );
    expect(
      parseAddressList(
        '"Müller, Anna" <anna@example.org>, b@example.org',
      ).map((a) => '${a.name}|${a.address}'),
      ['Müller, Anna|anna@example.org', '|b@example.org'],
    );
    expect(parseAddressList('c@example.org (Clara)').single.name, 'Clara');
    expect(
      parseAddressList('Eltern: a@example.org, b@example.org;'),
      hasLength(2),
    );
    expect(parseAddressList('kaputt'), isEmpty);
    expect(parseAddressList('undisclosed-recipients:;'), isEmpty);
  });

  group('hostile input fails safely', () {
    test('a multipart without boundary has no parts', () {
      final mail = parseMail(
        _mail('''From: a@example.org
Content-Type: multipart/mixed

--x
Content-Type: text/plain

Text
--x--
'''),
      );
      expect(mail.text, isEmpty);
      expect(mail.attachments, isEmpty);
      expect(mail.skippedParts, 1);
    });

    test('a boundary that never comes', () {
      final mail = parseMail(
        _mail('''From: a@example.org
Content-Type: multipart/mixed; boundary=nie

nur Text ohne Grenze
'''),
      );
      expect(mail.text, isEmpty);
    });

    test('a header beyond the limit is refused', () {
      final huge = 'X-Junk: ${'a' * 300 * 1024}\n\nBody';
      expect(
        () => parseMail(_mail('From: a@example.org\n$huge')),
        throwsA(isA<MailFormatException>()),
      );
      expect(
        () =>
            parseMail(_mail('From: a@example.org\n${'X-A: b\n' * 3000}\nBody')),
        throwsA(isA<MailFormatException>()),
      );
    });

    test('a message beyond the limit is not parsed', () {
      expect(
        () => parseMail(
          _mail('From: a@example.org\n\n${'x' * 2000}'),
          limits: const MailLimits(maxMessageBytes: 1000),
        ),
        throwsA(isA<MailFormatException>()),
      );
    });

    test('deep nesting stops at the limit', () {
      final open = StringBuffer();
      final close = StringBuffer();
      for (var i = 0; i < 50; i++) {
        open.write('Content-Type: multipart/mixed; boundary=b$i\n\n--b$i\n');
        close.write('\n--b$i--');
      }
      final mail = parseMail(
        _mail(
          'From: a@example.org\n$open'
          'Content-Type: text/plain\n\ntief unten$close\n',
        ),
      );
      expect(mail.text, isEmpty);
      expect(mail.skippedParts, greaterThan(0));
    });

    test('many parts stop at the limit', () {
      final parts = StringBuffer();
      for (var i = 0; i < 500; i++) {
        parts.write('--p\nContent-Type: text/plain\n\nTeil $i\n');
      }
      final mail = parseMail(
        _mail(
          'From: a@example.org\n'
          'Content-Type: multipart/mixed; boundary=p\n\n$parts--p--\n',
        ),
      );
      expect(mail.skippedParts, greaterThan(0));
      expect(mail.text, contains('Teil 0'));
      expect(mail.text, isNot(contains('Teil 499')));
    });

    test('broken encodings stay readable', () {
      final mail = parseMail(
        _mail('''From: a@example.org
Content-Type: text/plain; charset=utf-8
Content-Transfer-Encoding: quoted-printable

kaputt =ZZ und =
'''),
      );
      expect(mail.text, 'kaputt =ZZ und');
      expect(
        decodeBase64Lenient(utf8.encode('SGFsbG8!!\n*')),
        utf8.encode('Hallo'),
      );
    });

    test('nasty HTML is linear and drops what is not text', () {
      final html = StringBuffer();
      for (var i = 0; i < 20000; i++) {
        html.write('<script>x</script><p>a');
      }
      html.write('<script>never closed');
      final clock = Stopwatch()..start();
      final text = htmlToText(html.toString());
      expect(clock.elapsed, lessThan(const Duration(seconds: 2)));
      expect(text, isNot(contains('x')));
      expect(text, isNot(contains('never')));
      expect(htmlToText('<a href="javascript:alert(1)">klick</a>'), 'klick');
      expect(htmlToText('a < b and &#0; &#xD800;'), 'a ');
    });

    test('no header at all', () {
      final mail = parseMail(_mail('\nnur ein Text'));
      expect(mail.from, isEmpty);
      expect(mail.text, 'nur ein Text');
    });
  });
}
