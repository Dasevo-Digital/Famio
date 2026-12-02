import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import '../remote_url_policy.dart' show HostLookup;

/// How the connection is encrypted: TLS from the start (port 993) or
/// STARTTLS after a plain greeting (port 143). There is no third way: the
/// client never logs in without TLS.
enum ImapSecurity { tls, startTls }

/// Why talking to the mail server failed.
enum ImapFailure {
  /// The name was not found, nothing answers, the connection was refused.
  unreachable,

  /// TLS failed: an untrusted certificate, a broken handshake.
  tls,

  /// The server offers no STARTTLS, or greeted as already signed in.
  noTls,

  /// The login was refused: name or password, or the account (any NO but
  /// one for now).
  login,

  /// Signing in is not possible for now (`NO [UNAVAILABLE]`, `[INUSE]`,
  /// `[LIMIT]`, `[SERVERBUG]`): no word about the password.
  unavailable,

  /// The folder does not exist or cannot be opened.
  folder,

  /// No answer in time.
  timeout,

  /// An answer this client does not understand (or BAD, or too much).
  protocol,

  /// A command was refused (NO).
  refused,

  /// The server ended the connection.
  closed,

  /// Stopped from here ([ImapClient.abort]).
  aborted,
}

class ImapException implements Exception {
  ImapException(this.failure, [String detail = '']) : detail = _oneLine(detail);

  final ImapFailure failure;

  /// What the server or the system said; never what was sent (no
  /// passwords).
  final String detail;

  @override
  String toString() =>
      'ImapException(${failure.name}${detail.isEmpty ? '' : ': $detail'})';
}

/// At most 200 characters on one line.
String _oneLine(String text) {
  final line = text
      .replaceAll(RegExp(r'[\x00-\x1f\x7f]+'), ' ')
      .replaceAll(RegExp(r' {2,}'), ' ')
      .trim();
  return line.length > 200 ? '${line.substring(0, 200)}…' : line;
}

/// The selected folder.
class ImapFolder {
  const ImapFolder({
    required this.uidValidity,
    required this.exists,
    this.uidNext,
  });

  /// Changes when the server renumbered the folder's UIDs.
  final int uidValidity;
  final int exists;
  final int? uidNext;
}

/// What a UID FETCH returned for one message.
class ImapMessage {
  ImapMessage(this.uid);

  final int uid;
  int? size;

  /// `BODY[…]` sections by their name in upper case.
  final sections = <String, Uint8List?>{};

  /// The first section whose name starts with [prefix] (`BODY[]`,
  /// `BODY[HEADER`).
  Uint8List? section(String prefix) {
    for (final MapEntry(:key, :value) in sections.entries) {
      if (key.startsWith(prefix)) return value;
    }
    return null;
  }
}

/// A small IMAP4rev1 client (RFC 3501) for exactly what the mail inbox
/// needs: TLS or STARTTLS, LOGIN or AUTHENTICATE PLAIN, SELECT,
/// UID SEARCH, UID FETCH, UID STORE and LOGOUT.
///
/// It never sends the password over a connection without TLS, checks the
/// certificate as usual (no pinning, no exceptions) and limits what it
/// takes: line length, literal size, response size. [abort] ends a
/// connection at any point, also during the TLS handshake.
class ImapClient {
  ImapClient({
    required this.host,
    required this.port,
    this.security = ImapSecurity.tls,
    this.context,
    this.lookup = InternetAddress.lookup,
    this.connectTimeout = const Duration(seconds: 30),
    this.idleTimeout = const Duration(seconds: 60),
    this.maxLiteral = 26 * 1024 * 1024,
  });

  final String host;
  final int port;
  final ImapSecurity security;

  /// Trusted certificates other than the system's (tests).
  final SecurityContext? context;
  final HostLookup lookup;

  /// For the name, the connection and the TLS handshake together.
  final Duration connectTimeout;

  /// At most this long without a byte from the server while waiting.
  final Duration idleTimeout;

  /// The largest literal (a message) taken; a larger one ends the
  /// connection.
  final int maxLiteral;

  static const _maxLine = 64 * 1024;
  static const _maxResponseText = 4 * 1024 * 1024;

  /// The UIDs of a search come on one line: 200,000 of them fit (unread
  /// mails of unknown senders stay in the mailbox and add up).
  static const _maxSearchLine = 4 * 1024 * 1024;
  static const _maxSearchResults = 200000;

  /// What one command may bring beyond [maxLiteral] (headers of several
  /// mails at once).
  static const _maxExtra = 4 * 1024 * 1024;

  _Wire? _wire;
  ConnectionTask<RawSocket>? _connecting;
  Completer<RawSecureSocket>? _handshake;
  RawSocket? _raw;
  var _aborted = false;
  var _secure = false;
  var _preauth = false;
  var _tag = 0;
  Set<String>? _caps;

  /// Bytes of literals received for the current command: all of them
  /// together may not be much more than one message.
  var _commandBytes = 0;

  /// The capabilities the server announced (upper case).
  Set<String> get capabilities => {...?_caps};

  /// Whether the connection is encrypted.
  bool get secure => _secure;

  /// Connects, encrypts and reads the greeting.
  Future<void> connect() async {
    final deadline = DateTime.now().add(connectTimeout);
    Duration left() {
      final rest = deadline.difference(DateTime.now());
      return rest.isNegative ? Duration.zero : rest;
    }

    final raw = await _connectRaw(left);
    _check();
    if (security == ImapSecurity.tls) {
      final socket = await _secureSocket(raw, null, left());
      _secure = true;
      _wire = _Wire(socket, idleTimeout, maxLiteral + 2 * _maxLine);
      await _greeting();
      return;
    }
    // STARTTLS: greeting and capabilities in plain text, nothing else.
    final wire = _wire = _Wire(raw, idleTimeout, 4 * _maxLine);
    await _greeting();
    if (_preauth) {
      // Signed in without asking over plain text: STARTTLS is not allowed
      // any more, and someone may have rewritten the greeting.
      throw ImapException(ImapFailure.noTls, 'PREAUTH without TLS');
    }
    final caps = _caps ?? await capability();
    if (!caps.contains('STARTTLS')) {
      throw ImapException(ImapFailure.noTls, 'no STARTTLS');
    }
    await _command(['STARTTLS']);
    // What came with the plain text before the handshake must not be read
    // as if it came encrypted (STARTTLS injection).
    if (wire.buffered > 0) {
      throw ImapException(ImapFailure.protocol, 'data after STARTTLS');
    }
    final (socket, subscription) = wire.detach();
    final secure = await _secureSocket(socket, subscription, left());
    _secure = true;
    _wire = _Wire(secure, idleTimeout, maxLiteral + 2 * _maxLine);
    // Capabilities from before TLS do not count (RFC 3501, 6.2.1).
    _caps = null;
    await capability();
  }

  Future<RawSocket> _connectRaw(Duration Function() left) async {
    final List<InternetAddress> addresses;
    final literal = InternetAddress.tryParse(host);
    if (literal != null) {
      addresses = [literal];
    } else {
      try {
        addresses = await lookup(host).timeout(left());
      } on TimeoutException {
        throw ImapException(ImapFailure.unreachable, 'name lookup timed out');
      } on SocketException catch (e) {
        throw ImapException(ImapFailure.unreachable, e.message);
      }
    }
    _check();
    if (addresses.isEmpty) {
      throw ImapException(ImapFailure.unreachable, 'name not found');
    }
    Object? lastError;
    for (final address in addresses) {
      if (left() == Duration.zero) break;
      try {
        final task = _connecting = await RawSocket.startConnect(address, port);
        _check();
        final socket = await task.socket.timeout(
          left(),
          onTimeout: () {
            task.cancel();
            throw TimeoutException('connect');
          },
        );
        _connecting = null;
        if (_aborted) {
          socket.close().ignore();
          _check();
        }
        return _raw = socket;
      } on ImapException {
        rethrow;
      } catch (e) {
        _connecting = null;
        _check();
        lastError = e;
      }
    }
    if (lastError is TimeoutException || lastError == null) {
      throw ImapException(ImapFailure.timeout, 'connect');
    }
    throw ImapException(
      ImapFailure.unreachable,
      lastError is SocketException
          ? lastError.osError?.message ?? lastError.message
          : 'connection failed',
    );
  }

  /// TLS on [raw], ended by [abort] or after [timeout] also when the
  /// other side never answers: the handshake does not end when its
  /// connection is closed, so its result is not waited for then (#613).
  Future<RawSecureSocket> _secureSocket(
    RawSocket raw,
    StreamSubscription<RawSocketEvent>? subscription,
    Duration timeout,
  ) async {
    final done = _handshake = Completer<RawSecureSocket>();
    Future.sync(
      () => RawSecureSocket.secure(
        raw,
        subscription: subscription,
        host: host,
        context: context,
      ),
    ).then(
      (secure) {
        if (done.isCompleted) {
          secure.close().ignore();
        } else {
          done.complete(secure);
        }
      },
      onError: (Object error, StackTrace _) {
        raw.close().ignore();
        if (!done.isCompleted) {
          done.completeError(
            error is ImapException
                ? error
                : ImapException(
                    ImapFailure.tls,
                    error is TlsException
                        ? error.osError?.message ?? error.message
                        : 'handshake failed',
                  ),
          );
        }
      },
    );
    final timer = Timer(timeout, () {
      raw.close().ignore();
      if (!done.isCompleted) {
        done.completeError(ImapException(ImapFailure.timeout, 'TLS'));
      }
    });
    try {
      final secure = await done.future;
      _raw = secure;
      return secure;
    } finally {
      timer.cancel();
      _handshake = null;
    }
  }

  /// Ends the connection at once: every waiting call fails with
  /// [ImapFailure.aborted].
  void abort() {
    if (_aborted) return;
    _aborted = true;
    _connecting?.cancel();
    final handshake = _handshake;
    if (handshake != null && !handshake.isCompleted) {
      handshake.completeError(ImapException(ImapFailure.aborted));
    }
    _raw?.close().ignore();
    _wire?.fail(ImapException(ImapFailure.aborted));
  }

  /// Closes the connection without a word.
  void close() {
    _wire?.fail(ImapException(ImapFailure.closed, 'closed'));
    _raw?.close().ignore();
  }

  void _check() {
    if (_aborted) throw ImapException(ImapFailure.aborted);
  }

  // --- commands --------------------------------------------------------------

  Future<Set<String>> capability() async {
    await _command(['CAPABILITY']);
    return _caps ??= const <String>{};
  }

  /// Signs in. Refused without TLS.
  Future<void> login(String user, String password) async {
    if (!_secure) throw ImapException(ImapFailure.noTls, 'not encrypted');
    if (_preauth) return;
    final caps = _caps ?? await capability();
    final plain = caps.contains('AUTH=PLAIN');
    final simple = _quotable(user) && _quotable(password);
    try {
      if (caps.contains('LOGINDISABLED') || (!simple && plain)) {
        if (!plain) {
          throw ImapException(ImapFailure.protocol, 'no way to sign in');
        }
        final response = base64.encode(
          utf8.encode('\u0000$user\u0000$password'),
        );
        if (caps.contains('SASL-IR')) {
          await _command(['AUTHENTICATE PLAIN $response']);
        } else {
          await _command(['AUTHENTICATE PLAIN'], onContinue: (_) => response);
        }
      } else {
        await _command(['LOGIN ', _astring(user), ' ', _astring(password)]);
      }
    } on _Refused catch (e) {
      // Without the server's words: what it says about a login may quote it.
      // Only a NO that says "for now" (RFC 5530) is not counted as refused;
      // every other one is, also one without a code (RFC 3501: name or
      // password rejected) or with [ALERT]: three of them stop fetching
      // instead of trying a refused login for ever (#626).
      final code = e.code?.split(' ').first.toUpperCase();
      if (code != null && _forNow.contains(code)) {
        throw ImapException(ImapFailure.unavailable, code);
      }
      throw ImapException(ImapFailure.login);
    }
  }

  /// Opens [folder] for reading and writing flags.
  Future<ImapFolder> select(String folder) async {
    int? validity;
    int? next;
    var exists = 0;
    try {
      await _command(
        ['SELECT ', _mailbox(folder)],
        untagged: (r) {
          if (r.kind == 'EXISTS') exists = r.number ?? exists;
          final code = r.code;
          if (code == null) return;
          final words = code.split(' ');
          if (words.length < 2) return;
          switch (words.first.toUpperCase()) {
            case 'UIDVALIDITY':
              validity = int.tryParse(words[1]);
            case 'UIDNEXT':
              next = int.tryParse(words[1]);
          }
        },
      );
    } on _Refused catch (e) {
      throw ImapException(ImapFailure.folder, e.text);
    }
    final uidValidity = validity;
    if (uidValidity == null) {
      throw ImapException(ImapFailure.protocol, 'no UIDVALIDITY');
    }
    return ImapFolder(uidValidity: uidValidity, exists: exists, uidNext: next);
  }

  /// UIDs of the messages matching [criteria] (built by the caller, never
  /// from input), in ascending order.
  Future<List<int>> uidSearch(String criteria) async {
    final uids = <int>{};
    await _refusable(
      () => _command(
        ['UID SEARCH $criteria'],
        lineLimit: _maxSearchLine,
        untagged: (r) {
          if (r.kind != 'SEARCH') return;
          for (final word in r.text.split(' ')) {
            final uid = int.tryParse(word);
            if (uid != null && uid > 0) uids.add(uid);
          }
          if (uids.length > _maxSearchResults) {
            throw ImapException(ImapFailure.protocol, 'too many results');
          }
        },
      ),
    );
    return uids.toList()..sort();
  }

  /// UID FETCH of [items] (e.g. `UID RFC822.SIZE BODY.PEEK[]`) for [uids].
  Future<List<ImapMessage>> uidFetch(List<int> uids, String items) async {
    if (uids.isEmpty) return const [];
    final wanted = uids.toSet();
    final found = <int, ImapMessage>{};
    await _refusable(
      () => _command(
        ['UID FETCH ${_uidSet(uids)} ($items)'],
        untagged: (r) {
          if (r.kind != 'FETCH') return;
          final data = r.data();
          if (data.isEmpty || data.first is! List) return;
          final list = data.first as List<Object?>;
          final pairs = <String, Object?>{};
          for (var i = 0; i + 1 < list.length; i += 2) {
            final key = list[i];
            if (key is String) pairs[key.toUpperCase()] = list[i + 1];
          }
          final uid = int.tryParse('${_text(pairs['UID'])}');
          if (uid == null || !wanted.contains(uid)) return;
          final message = found.putIfAbsent(uid, () => ImapMessage(uid));
          message.size ??= int.tryParse('${_text(pairs['RFC822.SIZE'])}');
          for (final MapEntry(:key, :value) in pairs.entries) {
            if (key.startsWith('BODY[')) {
              message.sections[key] = value is Uint8List ? value : null;
            }
          }
        },
      ),
    );
    return [for (final uid in uids) ?found[uid]];
  }

  /// Marks [uids] as read.
  Future<void> markSeen(List<int> uids) async {
    if (uids.isEmpty) return;
    await _refusable(
      () => _command(['UID STORE ${_uidSet(uids)} +FLAGS.SILENT (\\Seen)']),
    );
  }

  /// Says goodbye and closes; never fails.
  Future<void> logout() async {
    try {
      if (_wire != null && !_aborted) {
        await _command([
          'LOGOUT',
        ], logout: true).timeout(const Duration(seconds: 5));
      }
    } catch (_) {
      // Closed below anyway.
    } finally {
      close();
    }
  }

  Future<T> _refusable<T>(Future<T> Function() call) async {
    try {
      return await call();
    } on _Refused catch (e) {
      throw ImapException(ImapFailure.refused, e.text);
    }
  }

  // --- the protocol -----------------------------------------------------------

  Future<void> _greeting() async {
    final r = await _read();
    if (r.tag != '*') {
      throw ImapException(ImapFailure.protocol, 'no IMAP greeting');
    }
    switch (r.status) {
      case 'OK':
        _codeCapabilities(r);
      case 'PREAUTH':
        _preauth = true;
        _codeCapabilities(r);
      // Not what the server said: what answers on a port in the home
      // network that is no mail server must not be shown (#626).
      case 'BYE':
        throw ImapException(ImapFailure.closed, 'BYE');
      default:
        throw ImapException(ImapFailure.protocol, 'no IMAP greeting');
    }
  }

  void _codeCapabilities(_Response r) {
    final code = r.code;
    if (code != null && code.toUpperCase().startsWith('CAPABILITY ')) {
      _caps = _capabilitySet(code.substring('CAPABILITY '.length));
    }
  }

  static Set<String> _capabilitySet(String text) => {
    for (final word in text.split(' '))
      if (word.isNotEmpty) word.toUpperCase(),
  };

  /// Sends a command made of [parts] (text, and [_Literal]s for strings
  /// that cannot be quoted) and reads until its tagged answer. Untagged
  /// answers go to [untagged]; a NO throws [_Refused], a BAD
  /// [ImapException].
  Future<_Response> _command(
    List<Object> parts, {
    void Function(_Response r)? untagged,
    String Function(String challenge)? onContinue,
    bool logout = false,
    int lineLimit = _maxLine,
  }) async {
    _check();
    final wire = _wire ?? (throw ImapException(ImapFailure.closed));
    final tag = 'F${++_tag}';
    _commandBytes = 0;
    final out = BytesBuilder(copy: false)..add(ascii.encode('$tag '));
    for (final part in parts) {
      if (part is String) {
        out.add(utf8.encode(part));
        continue;
      }
      final bytes = (part as _Literal).bytes;
      final synchronising = !(_caps?.contains('LITERAL+') ?? false);
      out.add(ascii.encode('{${bytes.length}${synchronising ? '' : '+'}}\r\n'));
      await wire.write(out.takeBytes());
      if (synchronising) {
        // Wait for "+ go ahead" before the bytes.
        while (true) {
          final r = await _read();
          if (r.tag == '+') break;
          if (r.tag == '*') {
            _untagged(r, untagged, logout);
            continue;
          }
          _tagged(r, tag);
          throw ImapException(ImapFailure.protocol, 'literal not accepted');
        }
      }
      out.add(bytes);
    }
    out.add(const [13, 10]);
    await wire.write(out.takeBytes());
    while (true) {
      final r = await _read(lineLimit);
      if (r.tag == '*') {
        _untagged(r, untagged, logout);
        continue;
      }
      if (r.tag == '+') {
        if (onContinue == null) {
          throw ImapException(ImapFailure.protocol, 'unexpected "+"');
        }
        await wire.write(utf8.encode('${onContinue(r.text)}\r\n'));
        // Answered once; another challenge ends it.
        onContinue = (_) => '*';
        continue;
      }
      return _tagged(r, tag);
    }
  }

  _Response _tagged(_Response r, String tag) {
    if (r.tag != tag) {
      throw ImapException(ImapFailure.protocol, 'unexpected tag ${r.tag}');
    }
    switch (r.status) {
      case 'OK':
        _codeCapabilities(r);
        return r;
      case 'NO':
        throw _Refused(r.text, r.code);
      default:
        throw ImapException(ImapFailure.protocol, r.text);
    }
  }

  void _untagged(
    _Response r,
    void Function(_Response r)? handler,
    bool logout,
  ) {
    if (r.kind == 'CAPABILITY') _caps = _capabilitySet(r.text);
    if (r.status == 'OK') _codeCapabilities(r);
    if (r.status == 'BYE' && !logout) {
      throw ImapException(ImapFailure.closed, r.text);
    }
    handler?.call(r);
  }

  /// One response: its lines and the literals between them.
  Future<_Response> _read([int lineLimit = _maxLine]) async {
    final wire = _wire ?? (throw ImapException(ImapFailure.closed));
    final segments = <Uint8List>[];
    final literals = <Uint8List>[];
    var total = 0;
    while (true) {
      final line = await wire.readLine(lineLimit);
      total += line.length;
      if (total > max(_maxResponseText, lineLimit) || literals.length > 10000) {
        throw ImapException(ImapFailure.protocol, 'response too large');
      }
      final literal = _literalAtEnd(line);
      if (literal == null) {
        segments.add(line);
        break;
      }
      final (at, length) = literal;
      _commandBytes += length;
      if (length > maxLiteral || _commandBytes > maxLiteral + _maxExtra) {
        throw ImapException(ImapFailure.protocol, 'literal too large');
      }
      segments.add(Uint8List.sublistView(line, 0, at));
      literals.add(await wire.readBytes(length));
    }
    return _Response.parse(segments, literals);
  }

  /// `… {123}` at the end of [line]: where `{` is and the length.
  static (int, int)? _literalAtEnd(Uint8List line) {
    if (line.isEmpty || line.last != 0x7d) return null;
    var i = line.length - 2;
    if (i >= 0 && line[i] == 0x2b) i--; // {123+}
    final end = i + 1;
    while (i >= 0 && line[i] >= 0x30 && line[i] <= 0x39) {
      i--;
    }
    if (i < 0 || line[i] != 0x7b || end - (i + 1) == 0 || end - i > 11) {
      return null;
    }
    return (i, int.parse(ascii.decode(line.sublist(i + 1, end))));
  }

  // --- strings ----------------------------------------------------------------

  /// Response codes of a login refused only for now (RFC 5530).
  static const _forNow = {'UNAVAILABLE', 'INUSE', 'LIMIT', 'SERVERBUG'};

  static bool _quotable(String value) =>
      value.codeUnits.every((c) => c > 0 && c < 0x80 && c != 13 && c != 10);

  /// A quoted string, or a literal for what cannot be quoted.
  static Object _astring(String value) {
    if (_quotable(value)) {
      return '"${value.replaceAll(r'\', r'\\').replaceAll('"', r'\"')}"';
    }
    return _Literal(utf8.encode(value));
  }

  /// A folder name: INBOX as it is, others in modified UTF-7.
  static Object _mailbox(String folder) => folder.toUpperCase() == 'INBOX'
      ? 'INBOX'
      : _astring(modifiedUtf7(folder));

  static String _uidSet(List<int> uids) {
    final sorted = uids.toSet().toList()..sort();
    final out = <String>[];
    for (var i = 0; i < sorted.length; i++) {
      var j = i;
      while (j + 1 < sorted.length && sorted[j + 1] == sorted[j] + 1) {
        j++;
      }
      out.add(j == i ? '${sorted[i]}' : '${sorted[i]}:${sorted[j]}');
      i = j;
    }
    return out.join(',');
  }

  static String? _text(Object? token) => switch (token) {
    final String s => s,
    final Uint8List b => utf8.decode(b, allowMalformed: true),
    _ => null,
  };

  /// `1-Dec-2026`, as SEARCH SINCE takes it.
  static String searchDate(DateTime day) {
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    return '${day.day}-${months[day.month - 1]}-${day.year}';
  }
}

/// Folder names outside of ASCII in modified UTF-7 (RFC 3501, 5.1.3).
String modifiedUtf7(String name) {
  final out = StringBuffer();
  final pending = <int>[];
  void flush() {
    if (pending.isEmpty) return;
    final bytes = <int>[
      for (final c in pending) ...[c >> 8, c & 0xff],
    ];
    final encoded = base64
        .encode(bytes)
        .replaceAll('=', '')
        .replaceAll('/', ',');
    out.write('&$encoded-');
    pending.clear();
  }

  for (final c in name.codeUnits) {
    if (c >= 0x20 && c <= 0x7e) {
      flush();
      out.write(c == 0x26 ? '&-' : String.fromCharCode(c));
    } else {
      pending.add(c);
    }
  }
  flush();
  return out.toString();
}

/// A NO from the server: an [ImapException] of its own, so one that is
/// not caught on the way reads as "refused" like every other.
class _Refused extends ImapException {
  _Refused(String text, [this.code]) : super(ImapFailure.refused, text);

  /// The response code (`AUTHENTICATIONFAILED`, `UNAVAILABLE` …).
  final String? code;

  String get text => detail;
}

/// A string sent as a literal.
class _Literal {
  const _Literal(this.bytes);
  final List<int> bytes;
}

/// One response of the server.
class _Response {
  _Response._(this.segments, this.literals, this.head);

  factory _Response.parse(List<Uint8List> segments, List<Uint8List> literals) {
    final head = utf8.decode(segments.first, allowMalformed: true);
    final r = _Response._(segments, literals, head);
    final space = head.indexOf(' ');
    r.tag = space < 0 ? head : head.substring(0, space);
    var rest = space < 0 ? '' : head.substring(space + 1);
    if (r.tag == '+') {
      r.text = rest;
      return r;
    }
    String word() {
      final end = rest.indexOf(' ');
      final w = end < 0 ? rest : rest.substring(0, end);
      rest = end < 0 ? '' : rest.substring(end + 1);
      return w.toUpperCase();
    }

    var first = word();
    final number = int.tryParse(first);
    if (number != null && r.tag == '*') {
      r.number = number;
      first = word();
    }
    if (const {'OK', 'NO', 'BAD', 'BYE', 'PREAUTH'}.contains(first)) {
      r.status = first;
      if (rest.startsWith('[')) {
        final close = rest.indexOf(']');
        if (close > 0) {
          r.code = rest.substring(1, close);
          rest = rest.substring(close + 1).trimLeft();
        }
      }
    } else {
      r.kind = first;
    }
    r.text = rest;
    // The data begins where [rest] does, counted in bytes of the line.
    r._dataOffset = utf8
        .encode(head.substring(0, head.length - rest.length))
        .length;
    return r;
  }

  final List<Uint8List> segments;
  final List<Uint8List> literals;
  final String head;
  String tag = '';
  String? status;
  String? kind;
  int? number;
  String? code;
  String text = '';
  int _dataOffset = 0;

  /// The data after the keyword as tokens: atoms as [String], quoted
  /// strings and literals as [Uint8List], NIL as null, lists as [List].
  List<Object?> data() => _Tokens(segments, literals, _dataOffset).all();
}

/// Reads tokens across the lines of a response and its literals.
class _Tokens {
  _Tokens(this.segments, this.literals, this.offset);

  final List<Uint8List> segments;
  final List<Uint8List> literals;
  int offset;
  var segment = 0;

  List<Object?> all() {
    final root = <Object?>[];
    final stack = <List<Object?>>[root];
    while (true) {
      final line = segments[segment];
      // Spaces between tokens.
      while (offset < line.length && line[offset] == 0x20) {
        offset++;
      }
      if (offset >= line.length) {
        // The end of a line: a literal follows, or the response ends.
        if (segment >= literals.length) break;
        stack.last.add(literals[segment]);
        segment++;
        offset = 0;
        continue;
      }
      final c = line[offset];
      if (c == 0x28) {
        offset++;
        final list = <Object?>[];
        stack.last.add(list);
        if (stack.length > 32) {
          throw ImapException(ImapFailure.protocol, 'nested too deep');
        }
        stack.add(list);
      } else if (c == 0x29) {
        offset++;
        if (stack.length > 1) stack.removeLast();
      } else if (c == 0x22) {
        stack.last.add(_quoted(line));
      } else {
        final atom = _atom(line);
        stack.last.add(atom.toUpperCase() == 'NIL' ? null : atom);
      }
    }
    return root;
  }

  Uint8List _quoted(Uint8List line) {
    offset++;
    final out = BytesBuilder(copy: false);
    while (offset < line.length) {
      final c = line[offset++];
      if (c == 0x5c && offset < line.length) {
        out.addByte(line[offset++]);
      } else if (c == 0x22) {
        break;
      } else {
        out.addByte(c);
      }
    }
    return out.takeBytes();
  }

  /// Up to a space or parenthesis; brackets (`BODY[HEADER.FIELDS (A B)]`)
  /// belong to the atom.
  String _atom(Uint8List line) {
    final start = offset;
    var brackets = 0;
    while (offset < line.length) {
      final c = line[offset];
      if (c == 0x5b) brackets++;
      if (c == 0x5d && brackets > 0) brackets--;
      if (brackets == 0 && (c == 0x20 || c == 0x28 || c == 0x29)) break;
      offset++;
    }
    return utf8.decode(line.sublist(start, offset), allowMalformed: true);
  }
}

/// Bytes in, lines and literals out, over a [RawSocket] (plain or TLS).
class _Wire {
  _Wire(this._socket, this.idleTimeout, this.maxBuffered) {
    _subscription = _socket.listen(
      _onEvent,
      onError: (Object e, StackTrace _) =>
          fail(ImapException(ImapFailure.closed, 'connection error')),
      onDone: () {
        _ended = true;
        _wake();
      },
    );
  }

  final RawSocket _socket;
  final Duration idleTimeout;
  final int maxBuffered;
  StreamSubscription<RawSocketEvent>? _subscription;
  var _buffer = Uint8List(16 * 1024);
  var _start = 0;
  var _end = 0;

  /// Bytes from [_start] known to hold no line end.
  var _scanned = 0;
  var _ended = false;
  ImapException? _error;
  Completer<void>? _waiting;
  final _out = BytesBuilder(copy: false);
  Uint8List? _writing;
  var _written = 0;
  Completer<void>? _drained;

  int get buffered => _end - _start;

  /// Hands the socket and its subscription over (to TLS).
  (RawSocket, StreamSubscription<RawSocketEvent>) detach() {
    final subscription = _subscription!;
    _subscription = null;
    return (_socket, subscription);
  }

  void _onEvent(RawSocketEvent event) {
    if (event == RawSocketEvent.read) {
      _read();
    } else if (event == RawSocketEvent.write) {
      _flush();
    } else if (event == RawSocketEvent.readClosed ||
        event == RawSocketEvent.closed) {
      _read();
      _ended = true;
      _wake();
    }
  }

  void _read() {
    if (_error != null) return;
    try {
      // Only what is there: reading an empty plain socket fails on some
      // systems.
      while (_socket.available() > 0) {
        final data = _socket.read();
        if (data == null || data.isEmpty) break;
        _append(data);
        if (buffered > maxBuffered) {
          fail(ImapException(ImapFailure.protocol, 'too much data'));
          return;
        }
      }
    } on SocketException catch (e) {
      fail(ImapException(ImapFailure.closed, e.message));
      return;
    }
    _wake();
  }

  void _append(Uint8List data) {
    if (_buffer.length - _end < data.length) {
      final needed = buffered + data.length;
      final grown = needed > _buffer.length
          ? Uint8List(needed > _buffer.length * 2 ? needed : _buffer.length * 2)
          : _buffer;
      grown.setRange(0, buffered, _buffer, _start);
      _buffer = grown;
      _end = buffered;
      _start = 0;
    }
    _buffer.setRange(_end, _end + data.length, data);
    _end += data.length;
  }

  void _wake() {
    final waiting = _waiting;
    _waiting = null;
    if (waiting != null && !waiting.isCompleted) waiting.complete();
  }

  /// Fails every waiting and later call with [error] and closes.
  void fail(ImapException error) {
    _error ??= error;
    _subscription?.cancel().ignore();
    _subscription = null;
    _socket.close().ignore();
    _wake();
    final drained = _drained;
    _drained = null;
    if (drained != null && !drained.isCompleted) drained.completeError(error);
  }

  Future<void> _more() async {
    if (_error case final error?) throw error;
    if (_ended) throw ImapException(ImapFailure.closed, 'connection closed');
    final waiting = _waiting = Completer<void>();
    await waiting.future.timeout(
      idleTimeout,
      onTimeout: () => throw ImapException(ImapFailure.timeout, 'no answer'),
    );
    if (_error case final error?) throw error;
  }

  /// The next line without its line end.
  Future<Uint8List> readLine(int maxLength) async {
    while (true) {
      for (var i = _start + _scanned; i < _end; i++) {
        if (_buffer[i] != 0x0a) continue;
        var lineEnd = i;
        if (lineEnd > _start && _buffer[lineEnd - 1] == 0x0d) lineEnd--;
        final line = Uint8List.fromList(
          Uint8List.sublistView(_buffer, _start, lineEnd),
        );
        _start = i + 1;
        _scanned = 0;
        return line;
      }
      _scanned = buffered;
      if (buffered > maxLength) {
        throw ImapException(ImapFailure.protocol, 'line too long');
      }
      await _more();
    }
  }

  /// The next [count] bytes.
  Future<Uint8List> readBytes(int count) async {
    while (buffered < count) {
      await _more();
    }
    final bytes = Uint8List.fromList(
      Uint8List.sublistView(_buffer, _start, _start + count),
    );
    _start += count;
    _scanned = 0;
    if (_start == _end) _start = _end = 0;
    return bytes;
  }

  Future<void> write(List<int> data) async {
    if (_error case final error?) throw error;
    _out.add(data);
    _flush();
    if (_writing == null && _out.isEmpty) return;
    final drained = _drained ??= Completer<void>();
    await drained.future.timeout(
      idleTimeout,
      onTimeout: () => throw ImapException(ImapFailure.timeout, 'not sent'),
    );
  }

  void _flush() {
    if (_error != null) return;
    try {
      while (true) {
        if (_writing == null) {
          if (_out.isEmpty) break;
          _writing = _out.takeBytes();
          _written = 0;
        }
        final writing = _writing!;
        _written += _socket.write(writing, _written);
        if (_written < writing.length) {
          _socket.writeEventsEnabled = true;
          return;
        }
        _writing = null;
      }
    } on SocketException catch (e) {
      fail(ImapException(ImapFailure.closed, e.message));
      return;
    }
    final drained = _drained;
    _drained = null;
    if (drained != null && !drained.isCompleted) drained.complete();
  }
}
