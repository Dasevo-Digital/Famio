import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate' show IsolateSpawnException;
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:famio_shared/famio_shared.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:timezone/timezone.dart' as tz;

import '../background.dart';
import '../accounts.dart';
import '../api_exception.dart';
import '../files/file_store.dart';
import '../i18n.dart';
import '../record_store.dart';
import '../remote_url_policy.dart' show HostLookup;
import '../security.dart' show oneLine, withoutHiddenMarks;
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
    this.authservId = '',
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
        authservId: json['authservId'] as String? ?? '',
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

  /// The receiving mail server whose checks count ("authserv-id" of its
  /// Authentication-Results headers, e.g. `mx.example.org`); '' if not set.
  final String authservId;

  /// The same mailbox: server, user and folder. A hash, so the table of
  /// what was seen holds no names.
  String get mailbox => sha256
      .convert(utf8.encode('$host:$port:${asciiLower(username)}:$folder'))
      .toString()
      .substring(0, 32);

  /// Whether [other] is the same server with the same user: a stored
  /// password is only kept for that one (#626).
  bool sameLogin(MailInboxConfig other) =>
      host == other.host &&
      port == other.port &&
      security == other.security &&
      username == other.username;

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
    'authservId': authservId,
  };
}

/// What the check of a mail's sender found.
enum _Verdict {
  /// Another sender (not approved, or its member may no longer file).
  unknown,

  /// The From cannot be read as one address (a list, a group, two From
  /// fields …): counted on its own, so the admin sees it.
  unreadable,
  unverified,

  /// An approved sender, confirmed by the topmost check, but no checking
  /// mail server is entered: only its checks are trusted (#639). Filed
  /// once the admin enters one (the mail is looked at again then).
  waiting,
  approved,
}

/// What became of a mail looked at.
enum _Step {
  /// Filed (now or before): marked as read.
  filed,

  /// Left as it is: another sender, not confirmed, or tried again later.
  left,

  /// No more mails in this run: the rest follows in the next.
  stop,
}

/// What became of filing a mail.
enum _Filed {
  stored,

  /// The configuration changed meanwhile: the next run takes it.
  later,

  /// The sender's member may no longer file (removed, now a guest): looked
  /// at again when the settings are saved.
  recheck,

  /// The sync refused the entry: not tried again.
  refused,
}

/// Why a mail is filed with a note instead of its content.
enum _Problem { tooLarge, unreadable, tooComplex, notFetched }

/// How the same mail was filed before.
enum _Before {
  /// As a mail: marked as read.
  mail,

  /// Only as a note: the mail stays unread.
  note,
}

/// What one run may still do.
class _Budget {
  var headers = MailInbox.maxHeadersPerRun;
  var bodies = MailInbox.maxPerRun;
  var stopped = false;
}

/// One run: the mailbox, the folder and what it did so far.
class _Run {
  _Run(this.client, this.config, this.validity, this.known, this.generation);

  final ImapClient client;
  final MailInboxConfig config;
  final int validity;

  /// UID → (outcome, attempts) of what was seen before this run.
  final Map<int, (String, int)> known;
  final int generation;
  final budget = _Budget();

  /// UIDs looked at in this run.
  final looked = <int>{};

  /// Up to here every mail of the scan was looked at.
  var progress = 0;

  /// The checking server named topmost on mails of approved senders.
  final authserv = <String>[];
}

/// Reads a whole message: [parseMailIsolated] (tests read otherwise).
typedef MailReader =
    Future<ParsedMail> Function(
      Uint8List bytes,
      MailLimits limits,
      Duration limit,
      void Function(void Function() stop) onStart,
    );

Future<ParsedMail> _readIsolated(
  Uint8List bytes,
  MailLimits limits,
  Duration limit,
  void Function(void Function() stop) onStart,
) => parseMailIsolated(bytes, limits: limits, limit: limit, onStart: onStart);

/// The family's e-mail inbox: the server fetches new mails from a mailbox
/// the admin set up (IMAP) and files each mail of an approved sender in the
/// family inbox (collection `inbox`), in the name of the member the sender
/// belongs to: subject as title, the text, the attachments as files.
///
/// Mails stay in the mailbox; filed ones are marked as read. Mails of other
/// senders, and mails whose sender the receiving mail server could not
/// confirm, are left untouched and only counted. Every mail is looked at
/// once ([_seenTable]): each run only searches above the highest UID seen,
/// so unread mails of unknown senders piling up cost nothing (#626).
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
    this.audit,
    this.interval = const Duration(minutes: 5),
    this.runLimit = const Duration(minutes: 10),
    this.checkWait = const Duration(minutes: 2),
    this.parseLimit = const Duration(seconds: 30),
    this.connectTimeout = const Duration(seconds: 30),
    this.idleTimeout = const Duration(seconds: 60),
    this.limits = const MailLimits(),
    this.onLoginBlocked,
    MailReader? read,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now,
       _read = read ?? _readIsolated;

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

  /// Operational problems for the server log; each once, not per run, and
  /// never with words of the mail server or of a foreign error.
  final void Function(String line)? log;

  /// The audit log: mails filed in a member's name.
  final void Function(String line)? audit;
  final Duration interval;

  /// A run that takes longer is stopped.
  final Duration runLimit;

  /// How long "check now" waits for the run before it answers (the run
  /// goes on); below the apps' time limit for the request.
  final Duration checkWait;

  /// Reading one mail in its isolate may take this long.
  final Duration parseLimit;
  final Duration connectTimeout;
  final Duration idleTimeout;
  final MailLimits limits;

  /// Automatic fetching stopped after refused logins: the admins are told
  /// once.
  final void Function()? onLoginBlocked;
  final MailReader _read;
  final DateTime Function() _clock;

  static const _key = 'mailInbox';
  static const _statusKey = 'mailInbox.status';
  static const _seenTable = 'mail_seen';

  /// Whole mails fetched in one run; the rest follow in the next.
  static const maxPerRun = 50;

  /// Headers looked at in one run (cheap: a few fields each).
  static const maxHeadersPerRun = 1000;

  /// Headers fetched in one command.
  static const _batch = 20;

  /// A mail whose fetch broke off this often is filed with a note.
  static const maxAttempts = 3;

  /// Refused logins in a row after which only saving the settings or
  /// "check now" tries again (no locked account at the provider).
  static const maxLoginFailures = 3;

  /// What was seen is kept this long (the newest row of a folder always).
  static const keepSeen = Duration(days: 365);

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

  static const _headerItems =
      'UID RFC822.SIZE BODY.PEEK[HEADER.FIELDS (FROM SUBJECT DATE '
      'MESSAGE-ID AUTHENTICATION-RESULTS)]';

  Timer? _timer;
  Future<void>? _running;

  /// Ends the isolate reading a mail right now, if one does.
  void Function()? _stopReading;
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
    _timer ??= Timer.periodic(
      interval,
      (_) => inBackground('e-mail', _scheduled, log: log),
    );
    if (config?.enabled ?? false) inBackground('e-mail', check, log: log);
  }

  void stop() {
    _stopped = true;
    _timer?.cancel();
    _timer = null;
    // A run still going ends without writing: the database may be closed
    // by then. A mail being read is not waited for.
    _generation++;
    _client?.abort();
    _stopReading?.call();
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
    inBackground('e-mail', check, log: log);
  }

  MailInboxConfig? get config {
    final raw = _setting(_key);
    return raw is Map
        ? MailInboxConfig.fromJson(raw.cast<String, Object?>())
        : null;
  }

  Map<String, Object?> get _status =>
      (_setting(_statusKey) as Map?)?.cast<String, Object?>() ?? {};

  void _putStatus(Map<String, Object?> changes) =>
      _put(_statusKey, {..._status, ...changes});

  int get _loginFailures => (_status['loginFailures'] as num?)?.toInt() ?? 0;

  /// Approved senders whose member may still file into the inbox (adults
  /// and children; not guests, service accounts or removed members).
  List<MailSender> _validSenders(MailInboxConfig c) => [
    for (final s in c.senders)
      if (_mayFile(accounts.byId(s.memberId))) s,
  ];

  static bool _mayFile(FamilyMember? m) =>
      m != null && (m.isAdult || m.isChild);

  /// The checking mail server to suggest: the one named topmost on at
  /// least three of the last mails of approved senders, and how often
  /// (#626). Spam or a forged mail alone cannot put a name there.
  (String, int)? get _suggestedAuthserv {
    final seen = (_status['authservSeen'] as List?)?.cast<String>() ?? [];
    final counts = <String, int>{};
    for (final id in seen) {
      counts[id] = (counts[id] ?? 0) + 1;
    }
    final best = counts.entries.fold<MapEntry<String, int>?>(
      null,
      (a, e) => a == null || e.value > a.value ? e : a,
    );
    return best == null || best.value < 3 ? null : (best.key, best.value);
  }

  /// How many of the last mails of approved senders count for the
  /// suggestion.
  static const _authservWindow = 10;

  /// What the admin screen shows; never the password.
  Map<String, Object?> info() {
    final c = config;
    final status = _status
      ..remove('authservSeen')
      ..remove('prunedAt')
      ..remove('completeValidity');
    final suggested = _suggestedAuthserv;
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
        'authservId': c.authservId,
        'senders': [for (final s in _validSenders(c)) s.toJson()],
        'imported': _count(c.mailbox, 'imported'),
        'unknown': _count(c.mailbox, 'unknown'),
        'unverified': _count(c.mailbox, 'unverified'),
        'waiting': _count(c.mailbox, 'waiting'),
        'unreadable': _count(c.mailbox, 'unreadable'),
        'failed': _count(c.mailbox, 'failed') + _count(c.mailbox, 'noted'),
      },
      'running': _running != null,
      ...status,
      'seenAuthservId': suggested?.$1,
      'seenAuthservCount': suggested?.$2 ?? 0,
    };
  }

  /// What every member who may file into the inbox learns: that mails
  /// arrive there, and the address if the admin gave one. Null if off.
  Map<String, Object?>? publicInfo(FamilyMember member) {
    final c = config;
    if (c == null || !c.enabled || !_mayFile(member)) return null;
    return {'address': c.address};
  }

  /// Saves the mailbox and checks it right away in the background; null
  /// removes it. The stored password is kept when none is given, but only
  /// for the same server, port, encryption and user: else an admin
  /// session could send it to a server of its own (#626).
  Future<Map<String, Object?>> configure(Map<String, Object?>? body) async {
    if (body == null) {
      _forget();
      await idle;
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
    final given = body['password'] is String ? body['password'] as String : '';
    final login = MailInboxConfig(
      host: host,
      port: port,
      security: security,
      username: username,
      password: given,
    );
    final String password;
    if (given.isNotEmpty) {
      password = given;
    } else if (old == null) {
      throw ApiException.badRequest(
        'password_required',
        t('Bitte das Passwort des Postfachs eintragen.'),
      );
    } else if (!old.sameLogin(login)) {
      throw ApiException.badRequest(
        'password_required',
        t(
          'Server, Port, Verschlüsselung oder Benutzername sind geändert: '
          'bitte das Passwort des Postfachs erneut eintragen.',
        ),
      );
    } else {
      password = old.password;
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
    final authservId = _authservId('${body['authservId'] ?? ''}');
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
      authservId: authservId,
    );
    _generation++;
    _client?.abort();
    try {
      _put(_key, c.toJson());
      // What was seen of another mailbox is of no use any more.
      db.execute('DELETE FROM $_seenTable WHERE mailbox <> ?', [c.mailbox]);
      // Senders and connection may now be fine: look again at what was
      // left, also at mails that could not be filed (the next run, after
      // new mails). Mails filed with a note stay as they are.
      db.execute(
        'UPDATE $_seenTable SET outcome = ?, attempts = 0 '
        'WHERE mailbox = ? AND outcome IN (?, ?, ?, ?, ?)',
        [
          'recheck',
          c.mailbox,
          'unknown',
          'unverified',
          'waiting',
          'unreadable',
          'failed',
        ],
      );
      if (same) {
        // A new password, perhaps: signing in is tried again.
        _putStatus({'loginFailures': 0});
      } else {
        db.execute('DELETE FROM settings WHERE key = ?', [_statusKey]);
      }
    } catch (_) {
      // Never the database's words: they would name the password.
      log?.call('[e-mail] Einstellungen nicht gespeichert');
      throw ApiException(
        500,
        'not_saved',
        t('Die Einstellungen ließen sich nicht speichern.'),
      );
    }
    _failures = 0;
    _retryAt = null;
    if (c.enabled) unawaited(check());
    return info();
  }

  /// Removes the mailbox, waits for a run still going and forgets what was
  /// seen ("delete all data").
  Future<void> disconnect() async {
    _forget();
    await idle;
    db.execute('DELETE FROM $_seenTable');
  }

  void _forget() {
    _generation++;
    _client?.abort();
    _stopReading?.call();
    db.execute('DELETE FROM settings WHERE key IN (?, ?)', [_key, _statusKey]);
    _failures = 0;
    _retryAt = null;
  }

  /// A host name or address, without scheme, port or path.
  static String _host(String input) {
    var host = asciiLower(input.trim());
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

  /// The checking mail server as it appears in the headers, or ''.
  static String _authservId(String input) {
    final id = asciiLower(input.trim());
    final valid = id.length <= 255 && id.codeUnits.every(_hostChar);
    if (!valid) {
      throw ApiException.badRequest(
        'invalid_authserv_id',
        t(
          'Den prüfenden Mailserver bitte so eintragen, wie er in den '
          'E-Mails steht, z. B. mx.example.org.',
        ),
      );
    }
    return id;
  }

  /// Fetches and files new mails; runs never overlap, and a check never
  /// fails (what went wrong is in the status). After [maxLoginFailures]
  /// refused logins only a [manual] check ("check now") signs in again.
  /// A run of a configuration changed since is not waited for as if it
  /// were this one: the new run follows it.
  Future<void> check({bool manual = false}) {
    final running = _running;
    if (running != null && _runningGeneration == _generation) return running;
    _runningGeneration = _generation;
    late final Future<void> run;
    run = (running ?? Future<void>.value())
        .then((_) {}, onError: (Object _) {})
        .then((_) => _run(manual))
        .then(
          (_) {},
          onError: (Object e) {
            // Not even the status could be written: the server goes on.
            log?.call('[e-mail] Abruf abgebrochen (${e.runtimeType})');
          },
        )
        .whenComplete(() {
          if (identical(_running, run)) _running = null;
        });
    return _running = run;
  }

  /// "Check now": a check that also signs in after refused logins, waited
  /// for at most [checkWait].
  Future<void> checkNow() =>
      check(manual: true).timeout(checkWait, onTimeout: () {});

  Future<void> _run(bool manual) async {
    if (_stopped) return;
    final c = config;
    if (c == null || !c.enabled) return;
    if (!manual && _loginFailures >= maxLoginFailures) return;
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
      try {
        await client.login(c.username, c.password);
      } on ImapException catch (e) {
        if (e.failure != ImapFailure.login) rethrow;
        if (generation == _generation) _loginRefused();
        return;
      }
      final folder = await client.select(c.folder);
      await _fetchNew(client, c, folder, generation);
      await client.logout();
      if (generation == _generation) _succeeded();
    } on ImapException catch (e) {
      if (generation == _generation) _failed(_describe(e, c), e.failure.name);
    } catch (e) {
      // Never the words of a foreign error: a database error names the
      // values it was given, the text of a mail among them (#626).
      if (generation == _generation) {
        _failed(t('Das Postfach ließ sich nicht abrufen.'), '${e.runtimeType}');
      }
    } finally {
      deadline.cancel();
      client.close();
      if (identical(_client, client)) _client = null;
    }
  }

  /// The failure in plain words. What the mail server said is never part
  /// of it: an answer of something else in the home network would show
  /// what runs there (#626).
  String _describe(ImapException e, MailInboxConfig c) {
    final error = e.detail.isEmpty ? e.failure.name : e.detail;
    return switch (e.failure) {
      // From this computer (the name, the connection, the certificate).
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
      ImapFailure.unavailable => t(
        'Der Mailserver nimmt die Anmeldung gerade nicht an; Famio versucht '
        'es später wieder.',
      ),
      ImapFailure.folder => t('Den Ordner „{folder}“ gibt es nicht.', {
        'folder': c.folder,
      }),
      ImapFailure.timeout => t('Der Mailserver antwortet nicht.'),
      ImapFailure.aborted => t(
        'Der Abruf hat zu lange gedauert und wurde abgebrochen.',
      ),
      ImapFailure.protocol ||
      ImapFailure.refused ||
      ImapFailure.closed => t('Der Mailserver hat unerwartet geantwortet.'),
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
    _putStatus({
      'lastRun': now,
      'lastSuccess': now,
      'lastError': null,
      'loginFailures': 0,
    });
  }

  void _failed(String error, String kind) {
    _failures++;
    _retryAt = _clock().add(_backoff[min(_failures, _backoff.length) - 1]);
    if (kind != _loggedError) {
      // Once per kind of failure, not every five minutes.
      log?.call('[e-mail] Postfach nicht abrufbar ($kind)');
      _loggedError = kind;
    }
    _putStatus({
      'lastRun': _clock().toUtc().toIso8601String(),
      'lastError': error,
    });
  }

  /// The mail server refused the login. After [maxLoginFailures] in a row
  /// no run signs in until the settings are saved or "check now": many
  /// providers lock an account after a few wrong passwords.
  void _loginRefused() {
    final count = _loginFailures + 1;
    _failed(
      count >= maxLoginFailures
          ? t(
              'Der Mailserver hat Benutzername oder Passwort dreimal '
              'nacheinander abgelehnt. Famio versucht es erst wieder, wenn '
              'die Einstellungen gespeichert werden oder jemand „Jetzt '
              'prüfen“ wählt.',
            )
          : t('Der Mailserver hat Benutzername oder Passwort abgelehnt.'),
      'login',
    );
    _putStatus({'loginFailures': count});
    // Once, when fetching stops (not again for each "check now").
    if (count == maxLoginFailures) onLoginBlocked?.call();
  }

  // --- fetching ---------------------------------------------------------------

  bool _same(_Run run) => run.generation == _generation;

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
    final window = 'UNSEEN SINCE ${ImapClient.searchDate(since)}';
    final known = _seen(mailbox, validity);
    final status = _status;
    // Up to where every mail was looked at (or, before that was kept, the
    // highest one seen).
    final scanned = status['scannedValidity'] == validity
        ? (status['scannedUid'] as num?)?.toInt() ?? 0
        : known.keys.fold(0, max);
    final run = _Run(client, c, validity, known, generation);

    // First the mails of approved senders, wherever they are: unread mails
    // of others piling up must not hold them up (#626).
    final approved = await _approvedUids(client, c, window);
    if (!_same(run)) return;
    final complete = await _lookAt(run, [
      for (final uid in approved)
        if (!known.containsKey(uid)) uid,
    ]);

    // Then everything new above the last scan, in order ("n:*" also finds
    // the last mail when there is none above).
    if (complete && _same(run)) {
      run.progress = scanned;
      final fresh = [
        for (final uid in await client.uidSearch(
          'UID ${scanned + 1}:* $window',
        ))
          if (!known.containsKey(uid) && !run.looked.contains(uid)) uid,
      ];
      final done = await _lookAt(run, fresh, scan: true);
      if (_same(run)) {
        _putStatus({
          'scannedValidity': validity,
          'scannedUid': run.progress,
          // Every unread mail of this numbering was looked at once: rows
          // of an earlier one are no longer needed to know them.
          if (done) 'completeValidity': validity,
        });
      }

      // Then those to look at again: after new settings, or whose fetch
      // broke off.
      final pending = [
        for (final MapEntry(:key, :value) in known.entries)
          if ((value.$1 == 'recheck' || value.$1 == 'retry') &&
              !run.looked.contains(key))
            key,
      ]..sort();
      if (done && _same(run) && pending.isNotEmpty) {
        final still = (await client.uidSearch(
          'UID 1:${pending.last} $window',
        )).toSet();
        if (!_same(run)) return;
        for (final uid in pending) {
          // Read in a mail program, deleted or moved while it waited for
          // another try: nothing left to do, it is not filed (whoever read
          // it has seen it).
          if (!still.contains(uid)) {
            _remember(mailbox, validity, uid, null, 'gone');
          }
        }
        await _lookAt(run, [
          for (final uid in pending)
            if (still.contains(uid)) uid,
        ]);
      }
    }
    if (_same(run) && run.authserv.isNotEmpty) {
      final seen = [
        ...?(status['authservSeen'] as List?)?.cast<String>(),
        ...run.authserv,
      ];
      _putStatus({
        'authservSeen': seen.sublist(max(0, seen.length - _authservWindow)),
      });
    }
    if (_same(run)) await _prune(run, window);
  }

  /// Unread mails in the window of approved senders, as the mail server
  /// finds them (a FROM search; the sender check follows as for any mail).
  Future<List<int>> _approvedUids(
    ImapClient client,
    MailInboxConfig c,
    String window,
  ) async {
    final addresses = [
      for (final s in _validSenders(c))
        // A search for other characters would need a charset.
        if (s.address.codeUnits.every((u) => u > 0x20 && u < 0x7f)) s.address,
    ];
    final found = <int>{};
    for (var i = 0; i < addresses.length; i += 20) {
      final some = addresses.sublist(i, min(i + 20, addresses.length));
      found.addAll(await client.uidSearch('$window ${_anyFrom(some)}'));
    }
    return found.toList()..sort();
  }

  /// `OR FROM "a" OR FROM "b" FROM "c"`.
  static String _anyFrom(List<String> addresses) => addresses.length == 1
      ? 'FROM "${addresses.single}"'
      : 'OR FROM "${addresses.first}" ${_anyFrom(addresses.sublist(1))}';

  /// Looks at [uids] in ascending order; false if it stopped before the
  /// end (no budget left, or the configuration changed). With [scan],
  /// [_Run.progress] says up to where every mail was looked at.
  Future<bool> _lookAt(_Run run, List<int> uids, {bool scan = false}) async {
    final budget = run.budget;
    for (var i = 0; i < uids.length; i += _batch) {
      if (!_same(run) || budget.stopped) return false;
      if (budget.headers <= 0) {
        budget.stopped = true;
        return false;
      }
      final batch = uids.sublist(
        i,
        min(i + min(_batch, budget.headers), uids.length),
      );
      budget.headers -= batch.length;
      final heads = await _heads(run, batch);
      final filed = <int>[];
      var stopped = false;
      for (final head in heads) {
        if (!_same(run)) return false;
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
        final step = await _handle(run, head, headers);
        if (!_same(run)) return false;
        if (step == _Step.stop) {
          stopped = budget.stopped = true;
          break;
        }
        run.looked.add(head.uid);
        if (scan) run.progress = head.uid;
        if (step == _Step.filed) filed.add(head.uid);
      }
      if (filed.isNotEmpty) {
        try {
          await run.client.markSeen(filed);
        } on ImapException catch (e) {
          // Read-only folder: filed anyway, and never again (the table).
          if (e.failure != ImapFailure.refused) rethrow;
        }
      }
      if (stopped) return false;
      // Mails gone between search and fetch count as looked at.
      if (scan) run.progress = max(run.progress, batch.last);
    }
    return true;
  }

  /// The headers of [batch]. When the mail server refuses the batch (one
  /// damaged message, `NO [SERVERBUG]`), one by one: the others go on, the
  /// refused one is counted like a fetch that broke off (#626).
  Future<List<ImapMessage>> _heads(_Run run, List<int> batch) async {
    try {
      return await run.client.uidFetch(batch, _headerItems);
    } on ImapException catch (e) {
      if (e.failure != ImapFailure.refused) rethrow;
    }
    final heads = <ImapMessage>[];
    for (final uid in batch) {
      if (!_same(run)) break;
      try {
        heads.addAll(await run.client.uidFetch([uid], _headerItems));
      } on ImapException catch (e) {
        if (e.failure != ImapFailure.refused) rethrow;
        final attempts = (run.known[uid]?.$2 ?? 0) + 1;
        _remember(
          run.config.mailbox,
          run.validity,
          uid,
          null,
          attempts >= maxAttempts ? 'failed' : 'retry',
          attempts: attempts,
        );
        run.looked.add(uid);
      }
    }
    return heads;
  }

  /// Looks at one mail.
  Future<_Step> _handle(_Run run, ImapMessage head, MailHeaders headers) async {
    final c = run.config;
    final mailbox = c.mailbox;
    final validity = run.validity;
    final (verdict, sender) = _check(headers, c);
    final fingerprint = _fingerprint(mailbox, headers);
    if (verdict == _Verdict.approved || verdict == _Verdict.waiting) {
      // The checking server that confirmed a mail of an approved sender
      // (the one entered, or the topmost): suggested to the admin once it
      // is the same on several. A mail that only claims such a sender and
      // is not confirmed does not count (#626).
      final topmost = headers.first('authentication-results');
      final id = c.authservId.isNotEmpty
          ? c.authservId
          : topmost == null
          ? null
          : authservIdOf(topmost);
      if (id != null) run.authserv.add(id);
    }
    if (verdict != _Verdict.approved) {
      _remember(mailbox, validity, head.uid, fingerprint, verdict.name);
      return _Step.left;
    }
    final (from, member) = sender!;
    final id = _recordId(mailbox, validity, head.uid);
    final before = fingerprint == null
        ? null
        : _filedBefore(mailbox, fingerprint);
    if (before == _Before.note) {
      // Only a note was filed for it (renumbered folder, a second copy):
      // the note is there, and the mail stays unread as it says (#626).
      _remember(mailbox, validity, head.uid, fingerprint, 'duplicate-note');
      return _Step.left;
    }
    if (before == _Before.mail || records.get(Collections.inbox, id) != null) {
      // Filed before: renumbered folder, or a second copy of the mail.
      _remember(mailbox, validity, head.uid, fingerprint, 'duplicate');
      return _Step.filed;
    }
    final attempts = run.known[head.uid]?.$2 ?? 0;
    ParsedMail? mail;
    _Problem? problem;
    final size = head.size ?? 0;
    if (attempts >= maxAttempts) {
      // Its fetch broke off three times: filed with a note, so it no
      // longer holds up the others (#626).
      problem = _Problem.notFetched;
    } else if (size > limits.maxMessageBytes) {
      problem = _Problem.tooLarge;
    } else {
      if (run.budget.bodies <= 0) return _Step.stop;
      run.budget.bodies--;
      // Counted before the fetch: one that ends the connection is counted
      // too.
      _remember(
        mailbox,
        validity,
        head.uid,
        fingerprint,
        'retry',
        attempts: attempts + 1,
      );
      final List<ImapMessage> full;
      try {
        full = await run.client.uidFetch([head.uid], 'UID BODY.PEEK[]');
      } on ImapException catch (e) {
        // A NO for this one mail: the others go on, this one comes again.
        if (e.failure == ImapFailure.refused) return _Step.left;
        rethrow;
      }
      if (!_same(run)) return _Step.left;
      final bytes = full.firstOrNull?.section('BODY[]');
      if (bytes == null) return _Step.left;
      try {
        // In an isolate of its own: whatever the mail does to the reader,
        // the server goes on, and stopping it does not wait (#626).
        mail = await _read(bytes, limits, parseLimit, (stop) {
          _stopReading = stop;
          if (!_same(run)) stop();
        });
      } on MailReadStopped {
        return _Step.left;
      } on IsolateSpawnException {
        // No isolate now: tried again in the next run (counted above).
        return _Step.left;
      } on MailTooComplex {
        problem = _Problem.tooComplex;
      } catch (_) {
        problem = _Problem.unreadable;
      } finally {
        _stopReading = null;
      }
      if (!_same(run)) return _Step.left;
    }
    final filed = await _file(
      id: id,
      member: member,
      from: from,
      headers: mail?.headers ?? headers,
      mail: mail,
      problem: problem,
      size: size,
      generation: run.generation,
    );
    switch (filed) {
      case _Filed.later:
        return _Step.left;
      case _Filed.recheck:
        _remember(mailbox, validity, head.uid, fingerprint, 'unknown');
        return _Step.left;
      case _Filed.refused:
        _remember(mailbox, validity, head.uid, fingerprint, 'failed');
        return _Step.left;
      case _Filed.stored:
        if (problem != null) {
          // Only a note in the inbox: the mail itself stays unread, as the
          // note says (#626).
          _remember(mailbox, validity, head.uid, fingerprint, 'noted');
          return _Step.left;
        }
        _remember(mailbox, validity, head.uid, fingerprint, 'imported');
        return _Step.filed;
    }
  }

  /// Whether the sender is approved and, where the receiving mail server
  /// checked it, confirmed.
  (_Verdict, (MailAddress, FamilyMember)?) _check(
    MailHeaders headers,
    MailInboxConfig c,
  ) {
    // Exactly one From field with exactly one address (see [parseSender]);
    // anything else is counted as a sender that cannot be read.
    final from = headers.from;
    if (from.length != 1) return (_Verdict.unreadable, null);
    final address = from.single;
    final sender = _validSenders(
      c,
    ).where((s) => s.address == address.address).firstOrNull;
    final member = sender == null ? null : accounts.byId(sender.memberId);
    if (member == null) return (_Verdict.unknown, null);
    final results = headers.all('authentication-results');
    if (c.authservId.isEmpty) {
      // Without the checking mail server the topmost check may come from
      // the sender (a provider that adds none): nothing is filed (#639).
      return results.isNotEmpty &&
              senderConfirmed(results.first, address.address)
          ? (_Verdict.waiting, null)
          : (_Verdict.unverified, null);
    }
    if (!confirmedBy(results, address.address, authservId: c.authservId)) {
      return (_Verdict.unverified, null);
    }
    return (_Verdict.approved, (address, member));
  }

  /// Whether the Authentication-Results headers [results] (topmost first)
  /// confirm [from].
  ///
  /// The topmost header of [authservId] counts: the receiving server puts
  /// its own above whatever the sender wrote, also under the same name
  /// (#626). Without one of its headers the sender is not confirmed, nor
  /// without [authservId]: then any header may come from the sender (#639).
  static bool confirmedBy(
    List<String> results,
    String from, {
    String authservId = '',
  }) {
    if (authservId.isEmpty) return false;
    final header = results
        .where((h) => authservIdOf(h) == authservId)
        .firstOrNull;
    return header != null && senderConfirmed(header, from);
  }

  /// Whether one Authentication-Results [header] confirms [from]: no DMARC
  /// failure, and DMARC passed for the domain of [from] or SPF or DKIM
  /// passed for that domain (or one of its subdomains, or the other way
  /// round). A pass for a domain that has nothing to do with the sender's
  /// proves nothing: anyone can send for their own domain. A pass without
  /// the domain it is for neither (#626).
  static bool senderConfirmed(String header, String from) {
    final (fail, pass) = _results(header, from);
    return !fail && pass;
  }

  /// The server that wrote [header] (its "authserv-id", in lower case), or
  /// null if it is not named.
  static String? authservIdOf(String header) {
    final first = _parts(_withoutComments(header)).first.trim();
    if (first.isEmpty || first.contains('=')) return null;
    final space = first.indexOf(RegExp(r'\s'));
    final id = asciiLower(space < 0 ? first : first.substring(0, space));
    // A host name only: what is shown to the admin to take over.
    return id.isEmpty || id.length > 255 || !id.codeUnits.every(_hostChar)
        ? null
        : id;
  }

  static bool _hostChar(int c) =>
      (c >= 0x61 && c <= 0x7a) ||
      (c >= 0x30 && c <= 0x39) ||
      c == 0x2e ||
      c == 0x2d ||
      c == 0x5f;

  /// (a DMARC failure, a pass that confirms [from]) in [header].
  static (bool, bool) _results(String header, String from) {
    final domain = asciiDomain(from.substring(from.lastIndexOf('@') + 1));
    if (domain == null) return (false, false);
    bool aligned(String? other) {
      if (other == null) return false;
      final d = asciiDomain(other.substring(other.lastIndexOf('@') + 1));
      if (d == null) return false;
      // A parent domain only with at least two labels: nobody can sign
      // or send for a whole top-level domain.
      return d == domain ||
          d.endsWith('.$domain') ||
          (d.contains('.') && domain.endsWith('.$d'));
    }

    // Comments are no results ("(sender IP is …)").
    final text = _withoutComments(header);
    var spf = false;
    var dkim = false;
    var dmarc = false;
    // The first part names the server that checked; it has no "=" and is
    // passed over below (some servers leave it out).
    for (final part in _parts(text)) {
      final words = _words(part);
      if (words.isEmpty) continue;
      final result = RegExp(
        r'^([a-z0-9_-]+)\s*=\s*([a-z]+)$',
        caseSensitive: false,
      ).firstMatch(words.first);
      if (result == null) continue;
      final method = asciiLower(result[1]!);
      final value = asciiLower(result[2]!);
      String? property(String name) {
        for (final word in words.skip(1)) {
          final eq = word.indexOf('=');
          if (eq > 0 && asciiLower(word.substring(0, eq)) == name) {
            return _unquoted(word.substring(eq + 1));
          }
        }
        return null;
      }

      switch (method) {
        case 'dmarc':
          if (value == 'fail') return (true, false);
          // Only a pass for the domain of this From.
          final checked = property('header.from');
          if (value == 'pass' &&
              checked != null &&
              asciiDomain(checked) == domain) {
            dmarc = true;
          }
        case 'spf':
          // The envelope sender only; HELO names a server, not a sender.
          if (value == 'pass' && aligned(property('smtp.mailfrom'))) {
            spf = true;
          }
        case 'dkim':
          if (value == 'pass' &&
              aligned(property('header.d') ?? property('header.i'))) {
            dkim = true;
          }
      }
    }
    return (false, dmarc || spf || dkim);
  }

  /// [text] without its comments, "(…)" outside quoted strings, nested
  /// ones too; a quoted string stays as it is (RFC 5322, 3.2.2).
  static String _withoutComments(String text) {
    final out = StringBuffer();
    var depth = 0;
    var quoted = false;
    for (var i = 0; i < text.length; i++) {
      final c = text[i];
      if (c == r'\' && (quoted || depth > 0)) {
        if (depth == 0) out.write(text.substring(i, min(i + 2, text.length)));
        i++;
      } else if (depth == 0 && c == '"') {
        quoted = !quoted;
        out.write(c);
      } else if (!quoted && c == '(') {
        depth++;
      } else if (!quoted && depth > 0 && c == ')') {
        depth--;
        if (depth == 0) out.write(' ');
      } else if (depth == 0) {
        out.write(c);
      }
    }
    return out.toString();
  }

  /// [text] split at the ";" outside quoted strings: a sender address like
  /// `"x;dkim=pass header.d=…"@…` is no result of its own (#639).
  static List<String> _parts(String text) => _split(text, (c) => c == ';');

  /// The words of one result, quoted strings kept whole.
  static List<String> _words(String part) => [
    for (final word in _split(part, (c) => c.trim().isEmpty))
      if (word.isNotEmpty) word,
  ];

  static List<String> _split(String text, bool Function(String) at) {
    final parts = <String>[];
    final current = StringBuffer();
    var quoted = false;
    for (var i = 0; i < text.length; i++) {
      final c = text[i];
      if (quoted && c == r'\' && i + 1 < text.length) {
        current.write(text.substring(i, i + 2));
        i++;
      } else if (c == '"') {
        quoted = !quoted;
        current.write(c);
      } else if (!quoted && at(c)) {
        parts.add(current.toString());
        current.clear();
      } else {
        current.write(c);
      }
    }
    parts.add(current.toString());
    return parts;
  }

  /// A property value without its quotes and escapes.
  static String _unquoted(String value) => value
      .replaceAllMapped(RegExp(r'\\(.)'), (m) => m[1]!)
      .replaceAll('"', '');

  /// Whether [member] may still file mails of [from]: still an adult or a
  /// child, and still the member the sender is approved for.
  bool _stillFiles(FamilyMember member, MailAddress from) {
    final c = config;
    return c != null &&
        _mayFile(accounts.byId(member.id)) &&
        c.senders.any(
          (s) => s.address == from.address && s.memberId == member.id,
        );
  }

  /// Files the mail as an inbox entry by [member]. Without [mail] with a
  /// note about the [problem] instead.
  Future<_Filed> _file({
    required String id,
    required FamilyMember member,
    required MailAddress from,
    required MailHeaders headers,
    required ParsedMail? mail,
    required _Problem? problem,
    required int size,
    required int generation,
  }) async {
    if (!_stillFiles(member, from)) return _Filed.recheck;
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
    final subject = withoutHiddenMarks(
      headers.subject,
    ).replaceAll(RegExp(r'\s+'), ' ').trim();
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
        problem: switch (problem) {
          _Problem.tooLarge => t(
            'Die E-Mail ist zu groß ({mb} MB) und liegt weiter im Postfach.',
            {'mb': (size / (1024 * 1024)).ceil()},
          ),
          _Problem.unreadable => t(
            'Die E-Mail ließ sich nicht lesen und liegt weiter im Postfach.',
          ),
          _Problem.tooComplex => t(
            'Die E-Mail ließ sich nicht in angemessener Zeit lesen und liegt '
            'weiter im Postfach.',
          ),
          _Problem.notFetched => t(
            'Die E-Mail ließ sich nach mehreren Versuchen nicht abrufen und '
            'liegt weiter im Postfach.',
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
    // Once more, with nothing waited for until the entry is written: the
    // member may have become a guest while the files were saved.
    if (!_stillFiles(member, from)) return _Filed.recheck;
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
    audit?.call(
      oneLine(
        '[audit] E-Mail-Eingang: eine E-Mail im Namen von '
        '@${member.username} abgelegt',
      ),
    );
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

  /// The same mail again (a second copy, a renumbered folder): Message-ID,
  /// sender, date and subject. The Message-ID alone would let another
  /// mail with the same one pass for it (#626).
  static String? _fingerprint(String mailbox, MailHeaders headers) {
    final messageId = headers.messageId;
    if (messageId == null) return null;
    return _hash(
      [
        mailbox,
        messageId,
        headers.first('from') ?? '',
        headers.first('date') ?? '',
        headers.first('subject') ?? '',
      ].join('\n'),
    );
  }

  /// UID → (outcome, attempts) of the folder.
  Map<int, (String, int)> _seen(String mailbox, int validity) => {
    for (final row in db.select(
      'SELECT uid, outcome, attempts FROM $_seenTable'
      ' WHERE mailbox = ? AND validity = ?',
      [mailbox, validity],
    ))
      row['uid'] as int: (row['outcome'] as String, row['attempts'] as int),
  };

  /// How the mail with [fingerprint] was filed before, if it was: as a
  /// mail, or only as a note while the mail stayed unread.
  _Before? _filedBefore(String mailbox, String fingerprint) {
    final outcomes = {
      for (final row in db.select(
        'SELECT DISTINCT outcome FROM $_seenTable'
        ' WHERE mailbox = ? AND message_id = ?'
        " AND outcome IN ('imported', 'duplicate', 'noted', 'duplicate-note')",
        [mailbox, fingerprint],
      ))
        row['outcome'] as String,
    };
    if (outcomes.contains('imported') || outcomes.contains('duplicate')) {
      return _Before.mail;
    }
    return outcomes.isEmpty ? null : _Before.note;
  }

  void _remember(
    String mailbox,
    int validity,
    int uid,
    String? fingerprint,
    String outcome, {
    int attempts = 0,
  }) => db.execute(
    'INSERT OR REPLACE INTO $_seenTable'
    ' (mailbox, validity, uid, message_id, outcome, at, attempts)'
    ' VALUES (?, ?, ?, ?, ?, ?, ?)',
    [
      mailbox,
      validity,
      uid,
      fingerprint,
      outcome,
      _clock().millisecondsSinceEpoch,
      attempts,
    ],
  );

  /// Forgets what was seen more than [keepSeen] ago, but only what no
  /// search finds again: a mail of this numbering no longer unread in the
  /// [window] (read, deleted, moved), and rows of an earlier numbering once
  /// every unread mail of this one was looked at. Otherwise a note would be
  /// filed again for a mail left unread, or such a mail marked read (#626).
  /// The newest row of the folder stays, the next search begins there. The
  /// mail server is asked at most once a day.
  Future<void> _prune(_Run run, String window) async {
    final mailbox = run.config.mailbox;
    final validity = run.validity;
    final now = _clock().millisecondsSinceEpoch;
    final before = _clock().subtract(keepSeen).millisecondsSinceEpoch;
    final status = _status;
    if (status['completeValidity'] == validity) {
      db.execute(
        'DELETE FROM $_seenTable WHERE mailbox = ? AND validity != ?'
        ' AND at < ?',
        [mailbox, validity, before],
      );
    }
    final asked = (status['prunedAt'] as num?)?.toInt() ?? 0;
    if (now - asked < const Duration(days: 1).inMilliseconds) return;
    final old = [
      for (final row in db.select(
        'SELECT uid FROM $_seenTable WHERE mailbox = ? AND validity = ?'
        ' AND at < ? AND uid < (SELECT MAX(uid) FROM $_seenTable'
        ' WHERE mailbox = ? AND validity = ?) ORDER BY uid',
        [mailbox, validity, before, mailbox, validity],
      ))
        row['uid'] as int,
    ];
    if (old.isEmpty) return;
    final still = (await run.client.uidSearch(
      'UID 1:${old.last} $window',
    )).toSet();
    if (!_same(run)) return;
    final gone = [
      for (final uid in old)
        if (!still.contains(uid)) uid,
    ];
    for (var i = 0; i < gone.length; i += 500) {
      final some = gone.sublist(i, min(i + 500, gone.length));
      db.execute(
        'DELETE FROM $_seenTable WHERE mailbox = ? AND validity = ?'
        ' AND uid IN (${List.filled(some.length, '?').join(', ')})',
        [mailbox, validity, ...some],
      );
    }
    _putStatus({'prunedAt': now});
  }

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
