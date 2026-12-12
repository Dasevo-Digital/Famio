// The e-mail inbox through the real server, with a fake mail server on
// loopback: what the tests of #626 share.
import 'dart:convert';
import 'dart:io';

import 'package:famio_server/famio_server.dart';
import 'package:famio_shared/famio_shared.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

import 'fake_imap.dart';

const mailHost = 'imap.example.com';
const mailPassword = 'Postfach-Geheimnis-42';

/// A mail as a family member's mail program would send it, with the
/// header the receiving server adds on top.
String letter({
  String from = 'Mama <mama@example.org>',
  String subject = 'Elternbrief Klasse 3a',
  String messageId = '<brief-1@example.org>',
  String? results =
      'mx.example.org; dkim=pass header.d=example.org; '
      'spf=pass smtp.mailfrom=mama@example.org; dmarc=pass header.from=example.org',
  String body = 'Bitte bis Freitag unterschreiben.',
}) {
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
      'Content-Type: text/plain; charset=utf-8\n'
      '\n'
      '$body\n'
      '--b1\n'
      'Content-Type: application/pdf\n'
      'Content-Disposition: attachment; filename="Einverstaendnis.pdf"\n'
      'Content-Transfer-Encoding: base64\n'
      '\n'
      '$pdf\n'
      '--b1--\n';
}

/// A server with an admin (Mama), an adult (Papa), a child, a guest and a
/// service account, and a fake mail server with TLS.
class MailHarness {
  late Directory dir;
  late TlsIdentity identity;
  late SecurityContext trusted;
  late FamioServerApp app;
  late FakeImap fake;
  late FamilyMember mama, papa, kid, guest;
  late Map<String, String> tokens;

  void register() {
    setUpAll(() {
      dir = Directory.systemTemp.createTempSync('famio_mail_626_');
      identity = TlsIdentity.loadOrCreate(dir.path, names: [mailHost]);
      trusted = SecurityContext(withTrustedRoots: false)
        ..setTrustedCertificatesBytes(utf8.encode(identity.caPem!));
    });
    tearDownAll(() => dir.deleteSync(recursive: true));
    setUp(() async {
      fake = FakeImap(tls: identity.context, password: mailPassword);
      await fake.start();
      app = newApp();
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
      tokens = {
        for (final m in [mama, papa, kid, guest])
          m.id: app.accounts.createSession(m.id),
      };
    });
    tearDown(() async {
      await app.close();
      await fake.stop();
      Directory(app.dataDir).deleteSync(recursive: true);
    });
  }

  /// A server whose mail server names resolve to the fake.
  FamioServerApp newApp({void Function(String line)? auditLog}) =>
      FamioServerApp.inMemory(
        hostLookup: (host) async => [
          host == mailHost
              ? InternetAddress.loopbackIPv4
              : InternetAddress('203.0.113.10'),
        ],
        mailTlsContext: trusted,
        auditLog: auditLog,
      );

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
    String? password = mailPassword,
  }) => {
    'host': mailHost,
    'port': fake.port,
    'security': 'tls',
    'username': 'familie@example.org',
    'password': ?password,
    'address': 'familie@example.org',
    'authservId': 'mx.example.org',
    'senders':
        senders ??
        [
          {'address': 'mama@example.org', 'memberId': mama.id},
        ],
  };

  /// Saves [body] and checks the mailbox; returns the admin's view.
  Future<Map<String, Object?>> setUpAndCheck([
    Map<String, Object?>? body,
  ]) async {
    await json('PUT', '/api/admin/mail', body: body ?? mailbox());
    return check();
  }

  Future<Map<String, Object?>> check() => json('POST', '/api/admin/mail/check');

  List<InboxItem> inbox() => [
    for (final r in app.records.all(Collections.inbox))
      if (!r.deleted) InboxItem.fromRecord(r),
  ];

  /// Waits until [done] holds; fails after [within].
  Future<void> until(
    bool Function() done, {
    Duration within = const Duration(seconds: 5),
  }) async {
    final clock = Stopwatch()..start();
    while (!done()) {
      if (clock.elapsed > within) fail('not within $within');
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  }

  /// Rows of what was seen, as if earlier runs had written them.
  void seen(
    String mailbox,
    Iterable<int> uids,
    String outcome, {
    int validity = 7,
    DateTime? at,
  }) {
    final time = (at ?? DateTime.now()).millisecondsSinceEpoch;
    app.db.execute('BEGIN');
    for (final uid in uids) {
      app.db.execute(
        'INSERT INTO mail_seen (mailbox, validity, uid, message_id, outcome, at)'
        ' VALUES (?, ?, ?, NULL, ?, ?)',
        [mailbox, validity, uid, outcome, time],
      );
    }
    app.db.execute('COMMIT');
  }
}
