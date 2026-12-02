import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:famio_shared/famio_shared.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:timezone/timezone.dart' as tz;

import '../accounts.dart';
import '../api_exception.dart';
import '../files/file_store.dart';
import '../i18n.dart';
import '../record_store.dart';
import '../remote_url_policy.dart' show HostLookup;
import 'imap_client.dart';
import 'mail_message.dart';

/// An approved sender: mails from [address] are filed by [memberId].
class MailSender {
  const MailSender(this.address, this.memberId);

  factory MailSender.fromJson(Map<String, Object?> json) => MailSender(
    json['address'] as String? ?? '',
    json['memberId'] as String? ?? '',
  );

  final String address;
  final String memberId;

  Map<String, Object?> toJson() => {'address': address, 'memberId': memberId};
}

/// The family's mailbox, set by an admin. The password stays in the
/// server's (encrypted) database and is never sent to an app.
class MailInboxConfig {
  const MailInboxConfig({
    required this.host,
    required this.port,
    required this.security,
    required this.username,
    required this.password,
    this.folder = 'INBOX',
    this.address = '',
    this.senders = const [],
    this.enabled = true,
    this.connectedAt = 0,
  });

  factory MailInboxConfig.fromJson(Map<String, Object?> json) =>
      MailInboxConfig(
        host: json['host'] as String? ?? '',
        port: json['port'] as int? ?? 993,
        security: json['security'] == 'starttls'
            ? ImapSecurity.startTls
            : ImapSecurity.tls,
        username: json['username'] as String? ?? '',
        password: json['password'] as String? ?? '',
        folder: json['folder'] as String? ?? 'INBOX',
        address: json['address'] as String? ?? '',
        senders: [
          for (final s in json['senders'] as List? ?? const [])
            if (s is Map) MailSender.fromJson(s.cast()),
        ],
        enabled: json['enabled'] as bool? ?? true,
        connectedAt: json['connectedAt'] as int? ?? 0,
      );

  final String host;
  final int port;
  final ImapSecurity security;
  final String username;
  final String password;
  final String folder;

  /// The address to write to, shown in the inbox (optional).
  final String address;
  final List<MailSender> senders;
  final bool enabled;

  /// When this mailbox was set up (ms): mails from a week before on count.
  final int connectedAt;

  /// The same mailbox: server, user and folder. A hash, so the table of
  /// what was seen holds no names.
  String get mailbox => sha256
      .convert(utf8.encode('$host:$port:${username.toLowerCase()}:$folder'))
      .toString()
      .substring(0, 32);

  Map<String, Object?> toJson() => {
    'host': host,
    'port': port,
    'security': security == ImapSecurity.startTls ? 'starttls' : 'tls',
    'username': username,
    'password': password,
    'folder': folder,
    'address': address,
    'senders': [for (final s in senders) s.toJson()],
    'enabled': enabled,
    'connectedAt': connectedAt,
  };
}

/// What the check of a mail's sender found.
enum _Verdict { unknown, unverified, approved }

/// What became of filing a mail.
enum _Filed {
  stored,

  /// The configuration changed meanwhile: the next run takes it.
  later,

  /// The sync refused the entry: not tried again.
  refused,
}

/// The family's e-mail inbox: the server fetches new mails from a mailbox
/// the admin set up (IMAP) and files each mail of an approved sender in the
/// family inbox (collection `inbox`), in the name of the member the sender
/// belongs to: subject as title, the text, the attachments as files.
///
/// Mails stay in the mailbox; filed ones are marked as read. Mails of other
/// senders, and mails whose sender the receiving mail server could not
/// confirm, are left untouched and only counted. Every mail is filed once
/// ([_seenTable]), also when marking it fails or the folder is renumbered.
class MailInbox {
  MailInbox({
    required this.db,
    required this.records,
    required this.accounts,
    required this.files,
    required this.onChanged,
    required this.location,
    this.lookup = InternetAddress.lookup,
    this.tlsContext,
    this.log,
    this.interval = const Duration(minutes: 5),
    this.runLimit = const Duration(minutes: 10),
    this.connectTimeout = const Duration(seconds: 30),
    this.idleTimeout = const Duration(seconds: 60),
    this.limits = const MailLimits(),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final Database db;
  final RecordStore records;
  final Accounts accounts;
  final FileStore files;

  /// Called after the inbox changed, to notify connected apps.
  final void Function() onChanged;

  /// The family's time zone (the date in the text).
  final tz.Location Function() location;

  /// Names resolve here (tests answer without the network).
  final HostLookup lookup;

  /// Trusted certificates other than the system's (tests).
  final SecurityContext? tlsContext;

  /// Operational problems for the server log; each once, not per run.
  final void Function(String line)? log;
  final Duration interval;

  /// A run that takes longer is stopped.
  final Duration runLimit;
  final Duration connectTimeout;
  final Duration idleTimeout;
  final MailLimits limits;
  final DateTime Function() _clock;

  static const _key = 'mailInbox';
  static const _statusKey = 'mailInbox.status';
  static const _seenTable = 'mail_seen';

  /// Mails looked at in one run; the rest follow in the next.
  static const maxPerRun = 50;

  /// Headers fetched in one command.
  static const _batch = 20;

  /// Text of a mail kept in its inbox entry.
  static const maxText = 20000;

  /// Files taken from one mail.
  static const maxFiles = 20;

  /// Pictures in the text below this size are left out: logos of
  /// signatures, social media buttons.
  static const smallInlineImage = 50 * 1024;

  /// After failed runs: the next try after 5, 30, then 60 minutes.
  static const _backoff = [
    Duration(minutes: 5),
    Duration(minutes: 30),
    Duration(minutes: 60),
  ];

  /// How many senders may be approved.
  static const maxSenders = 200;

  Timer? _timer;
  Future<void>? _running;
  int? _runningGeneration;
  ImapClient? _client;
  var _failures = 0;
  DateTime? _retryAt;
  String? _loggedError;

  /// Counts changes of the configuration: a run that began before one
  /// writes nothing more.
  var _generation = 0;

  /// After [stop] no run begins any more (a check waiting behind one that
  /// was stopped included).
  var _stopped = false;

  void start() {
    _stopped = false;
    _timer ??= Timer.periodic(interval, (_) => _scheduled());
    if (config?.enabled ?? false) unawaited(check());
  }

  void stop() {
    _stopped = true;
    _timer?.cancel();
    _timer = null;
    // A run still going ends without writing: the database may be closed
    // by then.
    _generation++;
    _client?.abort();
  }

  /// Completes when no run is going (after [stop], before the database is
  /// closed).
  Future<void> get idle async {
    try {
      await _running;
    } catch (_) {
      // Reported in the status.
    }
  }

  void _scheduled() {
    final retry = _retryAt;
    if (retry != null && _clock().isBefore(retry)) return;
    unawaited(check());
  }

  MailInboxConfig? get config {
    final raw = _setting(_key);
    return raw is Map
        ? MailInboxConfig.fromJson(raw.cast<String, Object?>())
        : null;
  }

  /// Approved senders whose member may still file into the inbox (adults
  /// and children; not guests, service accounts or removed members).
  List<MailSender> _validSenders(MailInboxConfig c) => [
    for (final s in c.senders)
      if (_mayFile(accounts.byId(s.memberId))) s,
  ];

  static bool _mayFile(FamilyMember? m) =>
      m != null && (m.isAdult || m.isChild);

  /// What the admin screen shows; never the password.
  Map<String, Object?> info() {
    final c = config;
    final status = (_setting(_statusKey) as Map?)?.cast<String, Object?>();
    return {
      'configured': c != null,
      if (c != null) ...{
        'enabled': c.enabled,
        'host': c.host,
        'port': c.port,
        'security': c.security == ImapSecurity.startTls ? 'starttls' : 'tls',
        'username': c.username,
        'passwordSet': c.password.isNotEmpty,
        'folder': c.folder,
        'address': c.address,
        'senders': [for (final s in _validSenders(c)) s.toJson()],
        'imported': _count(c.mailbox, 'imported'),
        'unknown': _count(c.mailbox, 'unknown'),
        'unverified': _count(c.mailbox, 'unverified'),
      },
      'running': _running != null,
      ...?status,
    };
  }

  /// What every member who may file into the inbox learns: that mails
  /// arrive there, and the address if the admin gave one. Null if off.
  Map<String, Object?>? publicInfo(FamilyMember member) {
    final c = config;
    if (c == null || !c.enabled || !_mayFile(member)) return null;
    return {'address': c.address};
  }

  /// Saves the mailbox (keeping the stored password if none is given) and
  /// checks it right away in the background; null removes it.
  Future<Map<String, Object?>> configure(Map<String, Object?>? body) async {
    if (body == null) {
      _forget();
      return info();
    }
    final old = config;
    final host = _host('${body['host'] ?? ''}');
    final security = switch (body['security']) {
      'starttls' => ImapSecurity.startTls,
      'tls' => ImapSecurity.tls,
      _ => body['port'] == 143 ? ImapSecurity.startTls : ImapSecurity.tls,
    };
    final port = switch (body['port']) {
      null => security == ImapSecurity.startTls ? 143 : 993,
      final int p when p > 0 && p < 65536 => p,
      _ => throw ApiException.badRequest(
        'invalid_port',
        t('Der Port liegt zwischen 1 und 65535.'),
      ),
    };
    final username = '${body['username'] ?? ''}'.trim();
    if (username.isEmpty || username.length > 320) {
      throw ApiException.badRequest(
        'username_required',
        t('Bitte den Benutzernamen des Postfachs eintragen.'),
      );
    }
    final password =
        body['password'] is String && (body['password'] as String).isNotEmpty
        ? body['password'] as String
        : old?.password ?? '';
    if (password.isEmpty) {
      throw ApiException.badRequest(
        'password_required',
        t('Bitte das Passwort des Postfachs eintragen.'),
      );
    }
    if (password.length > 1000) {
      throw ApiException.badRequest(
        'invalid_password',
        t('Das Passwort ist zu lang.'),
      );
    }
    final folder = switch ('${body['folder'] ?? ''}'.trim()) {
      '' => 'INBOX',
      final f when f.length <= 200 && !f.contains(RegExp(r'[\x00-\x1f]')) => f,
      _ => throw ApiException.badRequest(
        'invalid_folder',
        t('Dieser Ordnername geht nicht.'),
      ),
    };
    final addressText = '${body['address'] ?? ''}'.trim();
    final address = addressText.isEmpty ? '' : normalizeAddress(addressText);
    if (addressText.isNotEmpty && address.isEmpty) {
      throw ApiException.badRequest(
        'invalid_address',
        t('„{address}“ ist keine E-Mail-Adresse.', {'address': addressText}),
      );
    }
    final senders = <MailSender>[];
    for (final s in body['senders'] as List? ?? const []) {
      if (s is! Map) continue;
      final text = '${s['address'] ?? ''}'.trim();
      final sender = normalizeAddress(text);
      if (sender.isEmpty) {
        throw ApiException.badRequest(
          'invalid_address',
          t('„{address}“ ist keine E-Mail-Adresse.', {'address': text}),
        );
      }
      if (senders.any((o) => o.address == sender)) {
        throw ApiException.badRequest(
          'duplicate_sender',
          t('Der Absender {address} steht doppelt in der Liste.', {
            'address': sender,
          }),
        );
      }
      final memberId = '${s['memberId'] ?? ''}';
      if (!_mayFile(accounts.byId(memberId))) {
        throw ApiException.badRequest(
          'invalid_member',
          t('Absender lassen sich nur Erwachsenen und Kindern zuordnen.'),
        );
      }
      senders.add(MailSender(sender, memberId));
    }
    if (senders.length > maxSenders) {
      throw ApiException.badRequest(
        'too_many_senders',
        t('Höchstens {count} Absender.', {'count': maxSenders}),
      );
    }
    final draft = MailInboxConfig(
      host: host,
      port: port,
      security: security,
      username: username,
      password: password,
      folder: folder,
    );
    final same = old != null && old.mailbox == draft.mailbox;
    final c = MailInboxConfig(
      host: host,
      port: port,
      security: security,
      username: username,
      password: password,
      folder: folder,
      address: address,
      senders: senders,
      enabled: body['enabled'] as bool? ?? true,
      // A new mailbox: from a week before on.
      connectedAt: same ? old.connectedAt : _clock().millisecondsSinceEpoch,
    );
    _generation++;
    _client?.abort();
    _put(_key, c.toJson());
    // Senders and connection may now be fine: look again at what was left.
    db.execute(
      'DELETE FROM $_seenTable WHERE mailbox = ? AND outcome IN (?, ?)',
      [c.mailbox, 'unknown', 'unverified'],
    );
    if (!same) db.execute('DELETE FROM settings WHERE key = ?', [_statusKey]);
    _failures = 0;
    _retryAt = null;
    if (c.enabled) unawaited(check());
    return info();
  }

  /// Removes the mailbox (on "delete all data" also what was seen).
  void disconnect() {
    _forget();
    db.execute('DELETE FROM $_seenTable');
  }

  void _forget() {
    _generation++;
    _client?.abort();
    db.execute('DELETE FROM settings WHERE key IN (?, ?)', [_key, _statusKey]);
    _failures = 0;
    _retryAt = null;
  }

  /// A host name or address, without scheme, port or path.
  static String _host(String input) {
    var host = input.trim().toLowerCase();
    if (host.startsWith('[') && host.endsWith(']')) {
      host = host.substring(1, host.length - 1);
    }
    final valid =
        host.isNotEmpty &&
        host.length <= 253 &&
        (RegExp(
              r'^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)*$',
            ).hasMatch(host) ||
            InternetAddress.tryParse(host) != null);
    if (!valid) {
      throw ApiException.badRequest(
        'invalid_host',
        t(
          'Bitte nur den Server des Postfachs eintragen, z. B. imap.example.com.',
        ),
      );
    }
    return host;
  }

  /// Fetches and files new mails; runs never overlap. [check] is also the
  /// admin's "check now": it does not wait for the next try after failures.
  /// A run of a configuration changed since is not waited for as if it were
  /// this one: the new run follows it.
  Future<void> check() {
    final running = _running;
    if (running != null && _runningGeneration == _generation) return running;
    _runningGeneration = _generation;
    late final Future<void> run;
    run = (running ?? Future<void>.value())
        .then((_) {}, onError: (Object _) {})
        .then((_) => _run())
        .whenComplete(() {
          if (identical(_running, run)) _running = null;
        });
    return _running = run;
  }

  Future<void> _run() async {
    if (_stopped) return;
    final c = config;
    if (c == null || !c.enabled) return;
    final generation = _generation;
    // Like Paperless-ngx, the mailbox is set by an admin: addresses in the
    // home network are fine (RemoteUrlPolicy guards what members enter).
    // TLS with a valid certificate for the name is required in any case.
    final client = _client = ImapClient(
      host: c.host,
      port: c.port,
      security: c.security,
      context: tlsContext,
      lookup: lookup,
      connectTimeout: connectTimeout,
      idleTimeout: idleTimeout,
      maxLiteral: limits.maxMessageBytes + 1024 * 1024,
    );
    final deadline = Timer(runLimit, client.abort);
    try {
      await client.connect();
      await client.login(c.username, c.password);
      final folder = await client.select(c.folder);
      await _fetchNew(client, c, folder, generation);
      await client.logout();
      if (generation == _generation) _succeeded();
    } on ImapException catch (e) {
      if (generation == _generation) _failed(_describe(e, c));
    } catch (e) {
      // Whatever else went wrong stays in the status: the server goes on.
      if (generation == _generation) {
        _failed(
          t('Das Postfach ließ sich nicht abrufen ({error}).', {'error': '$e'}),
        );
      }
    } finally {
      deadline.cancel();
      client.close();
      if (identical(_client, client)) _client = null;
    }
  }

  /// The failure in plain words.
  String _describe(ImapException e, MailInboxConfig c) {
    final error = e.detail.isEmpty ? e.failure.name : e.detail;
    return switch (e.failure) {
      ImapFailure.unreachable => t(
        'Der Mailserver {host} ist nicht erreichbar ({error}).',
        {'host': c.host, 'error': error},
      ),
      ImapFailure.tls => t(
        'Die verschlüsselte Verbindung zu {host} kam nicht zustande, etwa '
        'weil das Zertifikat nicht gültig ist ({error}).',
        {'host': c.host, 'error': error},
      ),
      ImapFailure.noTls => t(
        'Der Mailserver bietet keine Verschlüsselung an; ohne meldet sich '
        'Famio nicht an.',
      ),
      ImapFailure.login => t(
        'Der Mailserver hat Benutzername oder Passwort abgelehnt.',
      ),
      ImapFailure.folder => t('Den Ordner „{folder}“ gibt es nicht.', {
        'folder': c.folder,
      }),
      ImapFailure.timeout => t('Der Mailserver antwortet nicht.'),
      ImapFailure.aborted => t(
        'Der Abruf hat zu lange gedauert und wurde abgebrochen.',
      ),
      ImapFailure.protocol || ImapFailure.refused || ImapFailure.closed => t(
        'Der Mailserver hat unerwartet geantwortet ({error}).',
        {'error': error},
      ),
    };
  }

  void _succeeded() {
    if (_loggedError != null) {
      log?.call('[e-mail] Postfach wieder erreichbar');
      _loggedError = null;
    }
    _failures = 0;
    _retryAt = null;
    final now = _clock().toUtc().toIso8601String();
    _put(_statusKey, {'lastRun': now, 'lastSuccess': now, 'lastError': null});
  }

  void _failed(String error) {
    _failures++;
    _retryAt = _clock().add(_backoff[min(_failures, _backoff.length) - 1]);
    if (error != _loggedError) {
      // Once per kind of failure, not every five minutes.
      log?.call('[e-mail] Postfach nicht abrufbar: $error');
      _loggedError = error;
    }
    _put(_statusKey, {
      ...?(_setting(_statusKey) as Map?)?.cast<String, Object?>(),
      'lastRun': _clock().toUtc().toIso8601String(),
      'lastError': error,
    });
  }

  // --- fetching ---------------------------------------------------------------

  Future<void> _fetchNew(
    ImapClient client,
    MailInboxConfig c,
    ImapFolder folder,
    int generation,
  ) async {
    final mailbox = c.mailbox;
    final validity = folder.uidValidity;
    // From a week before the mailbox was set up on: an old mailbox does not
    // flood the inbox with years of unread mail.
    final since = DateTime.fromMillisecondsSinceEpoch(
      c.connectedAt,
      isUtc: true,
    ).subtract(const Duration(days: 7));
    final uids = await client.uidSearch(
      'UNSEEN SINCE ${ImapClient.searchDate(since)}',
    );
    final seen = _seenUids(mailbox, validity);
    final fresh = [
      for (final uid in uids)
        if (!seen.contains(uid)) uid,
    ].take(maxPerRun).toList();
    for (var i = 0; i < fresh.length; i += _batch) {
      final batch = fresh.sublist(i, min(i + _batch, fresh.length));
      final heads = await client.uidFetch(
        batch,
        'UID RFC822.SIZE BODY.PEEK[HEADER.FIELDS (FROM SUBJECT DATE '
        'MESSAGE-ID AUTHENTICATION-RESULTS)]',
      );
      final filed = <int>[];
      for (final head in heads) {
        if (generation != _generation) return;
        final bytes = head.section('BODY[HEADER');
        MailHeaders headers;
        try {
          headers = bytes == null
              ? const MailHeaders([])
              : parseMailHeaders(bytes, limits: limits);
        } catch (_) {
          // Unreadable: nobody known sent it.
          headers = const MailHeaders([]);
        }
        if (await _handle(client, c, validity, head, headers, generation)) {
          filed.add(head.uid);
        }
      }
      if (generation != _generation) return;
      if (filed.isNotEmpty) {
        try {
          await client.markSeen(filed);
        } on ImapException catch (e) {
          // Read-only folder: filed anyway, and never again (the table).
          if (e.failure != ImapFailure.refused) rethrow;
        }
      }
    }
  }

  /// Looks at one mail; true if it was filed (or was filed before) and so
  /// is to be marked as read.
  Future<bool> _handle(
    ImapClient client,
    MailInboxConfig c,
    int validity,
    ImapMessage head,
    MailHeaders headers,
    int generation,
  ) async {
    final mailbox = c.mailbox;
    final (verdict, sender) = _check(headers, c);
    final messageId = headers.messageId == null
        ? null
        : _hash('$mailbox:${headers.messageId}');
    if (verdict != _Verdict.approved) {
      _remember(mailbox, validity, head.uid, messageId, verdict.name);
      return false;
    }
    final (from, member) = sender!;
    final id = _recordId(mailbox, validity, head.uid);
    if (records.get(Collections.inbox, id) != null ||
        (messageId != null && _importedBefore(mailbox, messageId))) {
      // Filed before: renumbered folder, or a second copy of the mail.
      _remember(mailbox, validity, head.uid, messageId, 'duplicate');
      return true;
    }
    ParsedMail? mail;
    final size = head.size ?? 0;
    if (size <= limits.maxMessageBytes) {
      final full = await client.uidFetch([head.uid], 'UID BODY.PEEK[]');
      if (generation != _generation) return false;
      final bytes = full.firstOrNull?.section('BODY[]');
      try {
        if (bytes != null) mail = parseMail(bytes, limits: limits);
      } catch (_) {
        // Whatever the mail does to the reader: filed with a note, it stays
        // in the mailbox, and the next run does not try it again.
      }
    }
    if (generation != _generation) return false;
    final filed = await _file(
      id: id,
      member: member,
      from: from,
      headers: mail?.headers ?? headers,
      mail: mail,
      tooLarge: size > limits.maxMessageBytes ? size : null,
      generation: generation,
    );
    switch (filed) {
      case _Filed.later:
        return false;
      case _Filed.refused:
        _remember(mailbox, validity, head.uid, messageId, 'failed');
        return false;
      case _Filed.stored:
        _remember(mailbox, validity, head.uid, messageId, 'imported');
        return true;
    }
  }

  /// Whether the sender is approved and, where the receiving mail server
  /// checked it, confirmed.
  (_Verdict, (MailAddress, FamilyMember)?) _check(
    MailHeaders headers,
    MailInboxConfig c,
  ) {
    final from = headers.from;
    if (from.length != 1) return (_Verdict.unknown, null);
    final address = from.single;
    final sender = _validSenders(
      c,
    ).where((s) => s.address == address.address).firstOrNull;
    final member = sender == null ? null : accounts.byId(sender.memberId);
    if (member == null) return (_Verdict.unknown, null);
    final results = headers.first('authentication-results');
    if (results != null && !senderConfirmed(results, address.address)) {
      return (_Verdict.unverified, null);
    }
    return (_Verdict.approved, (address, member));
  }

  /// Whether the receiving server's Authentication-Results header confirms
  /// [from]: no DMARC failure, and DMARC passed or SPF or DKIM passed for
  /// the domain of [from] (or one of its subdomains, or the other way
  /// round). A pass for a domain that has nothing to do with the sender's
  /// proves nothing: anyone can send for their own domain.
  static bool senderConfirmed(String header, String from) {
    final domain = from.substring(from.lastIndexOf('@') + 1).toLowerCase();
    bool aligned(String? other) {
      if (other == null) return true;
      var d = other.toLowerCase();
      d = d.substring(d.lastIndexOf('@') + 1);
      // A parent domain only with at least two labels: nobody can sign
      // or send for a whole top-level domain.
      return d == domain ||
          d.endsWith('.$domain') ||
          (d.contains('.') && domain.endsWith('.$d'));
    }

    // Comments are no results ("(sender IP is …)").
    var text = header;
    for (var i = 0; i < 5 && text.contains('('); i++) {
      text = text.replaceAll(RegExp(r'\([^()]*\)'), ' ');
    }
    var spf = false;
    var dkim = false;
    var dmarcPass = false;
    // The first part names the server that checked; it has no "=" and is
    // passed over below (some servers leave it out).
    for (final part in text.split(';')) {
      final words = part.trim().split(RegExp(r'\s+'));
      if (words.isEmpty) continue;
      final result = RegExp(
        r'^([a-z0-9_-]+)\s*=\s*([a-z]+)$',
        caseSensitive: false,
      ).firstMatch(words.first);
      if (result == null) continue;
      final method = result[1]!.toLowerCase();
      final value = result[2]!.toLowerCase();
      String? property(List<String> names) {
        for (final word in words.skip(1)) {
          final eq = word.indexOf('=');
          if (eq > 0 && names.contains(word.substring(0, eq).toLowerCase())) {
            return word.substring(eq + 1).replaceAll('"', '');
          }
        }
        return null;
      }

      switch (method) {
        case 'dmarc':
          if (value == 'fail') return false;
          if (value == 'pass') dmarcPass = true;
        case 'spf':
          if (value == 'pass' &&
              aligned(property(['smtp.mailfrom', 'smtp.from']))) {
            spf = true;
          }
        case 'dkim':
          if (value == 'pass' && aligned(property(['header.d', 'header.i']))) {
            dkim = true;
          }
      }
    }
    return dmarcPass || spf || dkim;
  }

  /// Files the mail as an inbox entry by [member]. Without [mail] (too
  /// large: [tooLarge] bytes, or not readable) with a note instead.
  Future<_Filed> _file({
    required String id,
    required FamilyMember member,
    required MailAddress from,
    required MailHeaders headers,
    required ParsedMail? mail,
    required int? tooLarge,
    required int generation,
  }) async {
    final refs = <Map<String, Object?>>[];
    final left = <String>[];
    var smallPictures = 0;
    final language = accounts.languageOf(member.id);
    for (final file in mail?.attachments ?? const <MailAttachment>[]) {
      if (generation != _generation) return _Filed.later;
      if (file.inline &&
          file.mime.startsWith('image/') &&
          file.bytes.length < smallInlineImage) {
        smallPictures++;
        continue;
      }
      if (refs.length >= maxFiles) {
        left.add(
          inLanguage(
            language,
            () => t('{name} (mehr als {count} Anhänge)', {
              'name': file.name,
              'count': maxFiles,
            }),
          ),
        );
        continue;
      }
      if (file.bytes.length > files.maxBytes) {
        left.add(
          inLanguage(
            language,
            () => t('{name} (größer als {mb} MB)', {
              'name': file.name,
              'mb': files.maxBytes ~/ (1024 * 1024),
            }),
          ),
        );
        continue;
      }
      try {
        final stored = await files.save(
          owner: member.id,
          name: file.name,
          mime: file.mime,
          body: Stream.value(file.bytes),
        );
        refs.add(stored.toJson());
      } on ApiException catch (e) {
        left.add(
          '${file.name} '
          '(${inLanguage(language, () => localizeServerText(e.message))})',
        );
      }
    }
    if (generation != _generation) return _Filed.later;
    final name = from.name.isNotEmpty ? from.name : from.address;
    final subject = headers.subject.replaceAll(RegExp(r'\s+'), ' ').trim();
    final title = subject.isNotEmpty
        ? _cut(subject, 200)
        : inLanguage(language, () => t('E-Mail von {name}', {'name': name}));
    final text = inLanguage(
      language,
      () => _text(
        body: mail?.text ?? '',
        from: from,
        date: headers.date,
        language: language,
        problem: switch (tooLarge) {
          final size? => t(
            'Die E-Mail ist zu groß ({mb} MB) und liegt weiter im Postfach.',
            {'mb': (size / (1024 * 1024)).ceil()},
          ),
          null when mail == null => t(
            'Die E-Mail ließ sich nicht lesen und liegt weiter im Postfach.',
          ),
          null => null,
        },
        left: left,
        smallPictures: smallPictures,
        incomplete: (mail?.skippedParts ?? 0) > 0,
      ),
    );
    final now = _clock();
    final item = InboxItem(
      id: id,
      title: title,
      text: text,
      files: [for (final r in refs) FileRef.fromJson(r)!],
      createdAt: now,
      createdBy: member.id,
    );
    // Through the members' own way in: as if they had filed it themselves,
    // with every rule of the sync (who sees it, files, sizes).
    try {
      records.sync(
        SyncRequest(
          since: records.currentRev,
          changes: [
            SyncRecord(
              collection: Collections.inbox,
              id: id,
              data: item.toData(),
              updatedAt: now.millisecondsSinceEpoch,
            ),
          ],
        ),
        member.id,
      );
    } on ApiException catch (e) {
      log?.call('[e-mail] Eingang abgelehnt: ${e.code}');
      return _Filed.refused;
    }
    final stored = records.get(Collections.inbox, id);
    if (stored == null || stored.deleted) return _Filed.refused;
    onChanged();
    return _Filed.stored;
  }

  String _text({
    required String body,
    required MailAddress from,
    required DateTime? date,
    required String language,
    required String? problem,
    required List<String> left,
    required int smallPictures,
    required bool incomplete,
  }) {
    final lines = <String>[
      ?problem,
      if (body.trim().isNotEmpty) _cut(body.trim(), maxText),
      if (incomplete) t('Teile der E-Mail wurden ausgelassen.'),
      if (left.isNotEmpty)
        t('Nicht übernommen: {files}', {'files': left.join(', ')}),
      if (smallPictures > 0)
        t('{count} kleine Bilder im Text (etwa Logos) ausgelassen.', {
          'count': smallPictures,
        }),
      date == null
          ? t('Von: {sender}', {'sender': '$from'})
          : t('Von: {sender}, {date}', {
              'sender': '$from',
              'date': _date(date, language),
            }),
    ];
    return lines.join('\n\n');
  }

  String _date(DateTime date, String language) {
    final d = tz.TZDateTime.from(date, location());
    String two(int n) => n.toString().padLeft(2, '0');
    final time = '${two(d.hour)}:${two(d.minute)}';
    return switch (language) {
      'en' => '${d.year}-${two(d.month)}-${two(d.day)} $time',
      'es' => '${d.day}/${d.month}/${d.year} $time',
      _ => '${d.day}.${d.month}.${d.year}, $time',
    };
  }

  static String _cut(String text, int max) =>
      text.length <= max ? text : '${text.substring(0, max - 1).trimRight()}…';

  // --- the table of what was seen -------------------------------------------

  static String _hash(String text) =>
      sha256.convert(utf8.encode(text)).toString().substring(0, 32);

  /// The inbox entry of a mail: the same each time, so a mail cannot be
  /// filed twice even when the table of what was seen is not written.
  static String _recordId(String mailbox, int validity, int uid) =>
      'mail-${_hash('$mailbox:$validity:$uid')}';

  Set<int> _seenUids(String mailbox, int validity) => {
    for (final row in db.select(
      'SELECT uid FROM $_seenTable WHERE mailbox = ? AND validity = ?',
      [mailbox, validity],
    ))
      row['uid'] as int,
  };

  bool _importedBefore(String mailbox, String messageId) => db.select(
    'SELECT 1 FROM $_seenTable WHERE mailbox = ? AND message_id = ?'
    ' AND outcome = ? LIMIT 1',
    [mailbox, messageId, 'imported'],
  ).isNotEmpty;

  void _remember(
    String mailbox,
    int validity,
    int uid,
    String? messageId,
    String outcome,
  ) => db.execute(
    'INSERT OR REPLACE INTO $_seenTable'
    ' (mailbox, validity, uid, message_id, outcome, at)'
    ' VALUES (?, ?, ?, ?, ?, ?)',
    [
      mailbox,
      validity,
      uid,
      messageId,
      outcome,
      _clock().millisecondsSinceEpoch,
    ],
  );

  int _count(String mailbox, String outcome) =>
      db
              .select(
                'SELECT COUNT(*) FROM $_seenTable WHERE mailbox = ? AND outcome = ?',
                [mailbox, outcome],
              )
              .first
              .columnAt(0)
          as int;

  // --- settings ---------------------------------------------------------------

  Object? _setting(String key) {
    final row = db.select('SELECT value FROM settings WHERE key = ?', [
      key,
    ]).firstOrNull;
    return row == null ? null : jsonDecode(row['value'] as String);
  }

  void _put(String key, Object? value) => db.execute(
    'INSERT INTO settings (key, value) VALUES (?, ?)'
    ' ON CONFLICT(key) DO UPDATE SET value = excluded.value',
    [key, jsonEncode(value)],
  );
}
