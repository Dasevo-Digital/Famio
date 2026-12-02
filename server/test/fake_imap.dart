// A small IMAP server for the tests of the mail inbox: on loopback, with
// TLS from the start or STARTTLS, a few mails in INBOX and switches for
// the ways a real server goes wrong.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// A mail in the fake mailbox.
class FakeMail {
  FakeMail(this.uid, String text, {DateTime? received, this.seen = false})
    : bytes = Uint8List.fromList(utf8.encode(text.replaceAll('\n', '\r\n'))),
      received = received ?? DateTime.now();

  FakeMail.bytes(this.uid, this.bytes, {DateTime? received, this.seen = false})
    : received = received ?? DateTime.now();

  final int uid;
  final Uint8List bytes;
  final DateTime received;
  bool seen;
}

class FakeImap {
  FakeImap({
    this.user = 'familie@example.org',
    this.password = 'geheim',
    this.tls,
    this.startTls = false,
    this.offerStartTls = true,
    Set<String>? capabilities,
  }) : capabilities = capabilities ?? {'IMAP4rev1', 'AUTH=PLAIN'};

  final String user;
  final String password;

  /// The server's certificate; null: no TLS at all.
  final SecurityContext? tls;

  /// Plain greeting, then STARTTLS (else TLS from the start, if [tls]).
  final bool startTls;
  final bool offerStartTls;
  final Set<String> capabilities;

  final mails = <FakeMail>[];
  int uidValidity = 7;

  /// Folders other than INBOX that exist.
  final folders = <String>{};

  /// Command names received, in order (never arguments: passwords).
  final commands = <String>[];

  /// Whether LOGIN or AUTHENTICATE came over a connection without TLS.
  var plainLogin = false;
  var connections = 0;
  var open = 0;

  /// Answers LOGIN with NO.
  var refuseLogin = false;

  /// The response code of a refused login (none if null).
  String? loginCode = 'AUTHENTICATIONFAILED';

  /// Answers a header fetch that includes this UID with NO.
  int? refuseHeader;

  /// Says nothing at all after the connection (a tarpit).
  var silent = false;

  /// Ends the connection halfway through the body of this UID.
  int? dropDuringBody;

  /// Never answers the fetch of this UID's body.
  int? stallBody;

  /// Answers UID STORE with NO (a read-only mailbox).
  var refuseStore = false;

  /// Answers the fetch of this UID's body with NO.
  int? refuseBody;

  /// Called when the body of a UID is asked for, before the answer.
  void Function(int uid)? onBody;

  /// Answers STARTTLS with NO.
  var refuseStartTls = false;

  /// A first line of its own instead of the IMAP greeting.
  String? greeting;

  /// Sends a line of its own right after "begin TLS", still in plain text
  /// (as an attacker in between would, STARTTLS injection).
  var injectAfterStartTls = false;

  RawServerSocket? _plain;
  RawSecureServerSocket? _secure;
  final _sockets = <RawSocket>{};

  int get port => _plain?.port ?? _secure!.port;

  Future<void> start() async {
    if (tls != null && !startTls) {
      _secure = await RawSecureServerSocket.bind(
        InternetAddress.loopbackIPv4,
        0,
        tls,
      );
      _secure!.listen(_accept, onError: (Object _) {});
    } else {
      _plain = await RawServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      _plain!.listen(_accept);
    }
  }

  Future<void> stop() async {
    for (final s in _sockets.toList()) {
      s.close().ignore();
    }
    await _plain?.close();
    await _secure?.close();
  }

  void _accept(RawSocket socket) {
    connections++;
    open++;
    _sockets.add(socket);
    final connection = _Connection(socket, () {
      if (_sockets.remove(socket)) open--;
    });
    unawaited(_serve(connection, secure: _secure != null));
  }

  Future<void> _serve(_Connection c, {required bool secure}) async {
    try {
      if (silent) {
        await c.closed;
        return;
      }
      String caps() => [
        ...capabilities,
        if (startTls && !secure && offerStartTls) 'STARTTLS',
        if (!secure && startTls) 'LOGINDISABLED',
      ].join(' ');
      c.send(greeting ?? '* OK [CAPABILITY ${caps()}] Fake IMAP ready\r\n');
      var selected = false;
      while (true) {
        final line = await c.line();
        if (line == null) return;
        final space = line.indexOf(' ');
        if (space < 0) continue;
        final tag = line.substring(0, space);
        var rest = line.substring(space + 1);
        final upper = rest.toUpperCase();
        final name = upper.startsWith('UID ')
            ? 'UID ${upper.substring(4).split(' ').first}'
            : upper.split(' ').first;
        commands.add(name);
        switch (name) {
          case 'CAPABILITY':
            c.send('* CAPABILITY ${caps()}\r\n$tag OK done\r\n');
          case 'NOOP':
            c.send('$tag OK done\r\n');
          case 'STARTTLS':
            if (refuseStartTls) {
              c.send('$tag NO [UNAVAILABLE] not today\r\n');
              continue;
            }
            if (!startTls || secure || !offerStartTls || tls == null) {
              c.send('$tag BAD no\r\n');
              continue;
            }
            c.send(
              '$tag OK begin TLS\r\n'
              '${injectAfterStartTls ? '* OK [CAPABILITY IMAP4rev1] injected\r\n' : ''}',
            );
            if (injectAfterStartTls) {
              await c.drained();
              // Whatever the client does now, it gets no further.
              await c.closed;
              return;
            }
            await c.upgrade(tls!);
            secure = true;
          case 'LOGIN':
            if (!secure) plainLogin = true;
            rest = await c.literals(rest);
            final args = _strings(rest.substring('LOGIN '.length));
            if (!refuseLogin &&
                args.length == 2 &&
                args[0] == user &&
                args[1] == password) {
              c.send('$tag OK [CAPABILITY IMAP4rev1] logged in\r\n');
            } else {
              c.send(
                '$tag NO ${loginCode == null ? '' : '[$loginCode] '}Invalid credentials\r\n',
              );
            }
          case 'AUTHENTICATE':
            if (!secure) plainLogin = true;
            final parts = rest.split(' ');
            String encoded;
            if (parts.length > 2) {
              encoded = parts[2];
            } else {
              c.send('+ \r\n');
              encoded = await c.line() ?? '';
            }
            final decoded = utf8.decode(base64.decode(encoded)).split('\u0000');
            if (!refuseLogin &&
                decoded.length == 3 &&
                decoded[1] == user &&
                decoded[2] == password) {
              c.send('$tag OK logged in\r\n');
            } else {
              c.send(
                '$tag NO ${loginCode == null ? '' : '[$loginCode] '}Invalid credentials\r\n',
              );
            }
          case 'SELECT':
            final folder = _strings(rest.substring('SELECT '.length)).first;
            if (folder.toUpperCase() != 'INBOX' && !folders.contains(folder)) {
              c.send('$tag NO [NONEXISTENT] Unknown Mailbox\r\n');
              continue;
            }
            selected = true;
            final next = mails.isEmpty ? 1 : mails.last.uid + 1;
            c.send(
              '* FLAGS (\\Answered \\Flagged \\Deleted \\Seen \\Draft)\r\n'
              '* ${mails.length} EXISTS\r\n'
              '* 0 RECENT\r\n'
              '* OK [UIDVALIDITY $uidValidity] UIDs valid\r\n'
              '* OK [UIDNEXT $next] Predicted next UID\r\n'
              '$tag OK [READ-WRITE] Select completed\r\n',
            );
          case 'UID SEARCH':
            if (!selected) {
              c.send('$tag BAD not selected\r\n');
              continue;
            }
            final since = RegExp(r'SINCE (\S+)').firstMatch(upper)?[1];
            final from = since == null ? null : _searchDate(since);
            final set = RegExp(r'SEARCH UID (\S+)').firstMatch(upper)?[1];
            final last = mails.isEmpty ? 0 : mails.last.uid;
            final inSet = set == null ? null : _uidRanges(set, last);
            // FROM "a" (ORed, as the inbox asks): the From line holds one.
            final senders = [
              for (final m in RegExp(r'FROM "([^"]*)"').allMatches(upper))
                m[1]!,
            ];
            final found = [
              for (final m in mails)
                if ((!upper.contains('UNSEEN') || !m.seen) &&
                    (from == null || !m.received.isBefore(from)) &&
                    (inSet == null || inSet(m.uid)) &&
                    (senders.isEmpty ||
                        senders.any(_fromLine(m.bytes).contains)))
                  m.uid,
            ];
            c.send('* SEARCH ${found.join(' ')}\r\n$tag OK done\r\n');
          case 'UID FETCH':
            final words = rest.split(' ');
            final uids = _uidSet(words[2]);
            final items = rest.substring(rest.indexOf('(') + 1);
            var refused = false;
            if (!items.contains('BODY.PEEK[]') &&
                refuseHeader != null &&
                uids.contains(refuseHeader)) {
              c.send('$tag NO [SERVERBUG] cannot read a message\r\n');
              continue;
            }
            for (final (i, m) in mails.indexed) {
              if (!uids.contains(m.uid)) continue;
              if (items.contains('BODY.PEEK[]')) {
                onBody?.call(m.uid);
                if (refuseBody == m.uid) {
                  // Answered after the loop: NO for the whole command.
                  c.send('$tag NO [UNAVAILABLE] cannot read it\r\n');
                  refused = true;
                  break;
                }
                if (stallBody == m.uid) {
                  await c.closed;
                  return;
                }
                if (dropDuringBody == m.uid) {
                  c.send(
                    '* ${i + 1} FETCH (UID ${m.uid} BODY[] '
                    '{${m.bytes.length}}\r\n',
                  );
                  c.sendBytes(m.bytes.sublist(0, m.bytes.length ~/ 2));
                  await c.drained();
                  await Future<void>.delayed(const Duration(milliseconds: 50));
                  c.close();
                  return;
                }
                c.send('* ${i + 1} FETCH (UID ${m.uid} BODY[] ');
                c.send('{${m.bytes.length}}\r\n');
                c.sendBytes(m.bytes);
                c.send(')\r\n');
                continue;
              }
              final fields = RegExp(
                r'HEADER\.FIELDS \(([^)]*)\)',
              ).firstMatch(items.toUpperCase())?[1];
              final header = utf8.encode(
                _headerFields(m.bytes, fields?.split(' ') ?? const []),
              );
              c.send(
                '* ${i + 1} FETCH (UID ${m.uid} RFC822.SIZE ${m.bytes.length} '
                'BODY[HEADER.FIELDS ($fields)] {${header.length}}\r\n',
              );
              c.sendBytes(header);
              c.send(')\r\n');
            }
            if (!refused) c.send('$tag OK Fetch completed\r\n');
          case 'UID STORE':
            if (refuseStore) {
              c.send('$tag NO [READ-ONLY] Mailbox is read-only\r\n');
              continue;
            }
            final uids = _uidSet(rest.split(' ')[2]);
            for (final m in mails) {
              if (uids.contains(m.uid)) m.seen = true;
            }
            c.send('$tag OK Store completed\r\n');
          case 'LOGOUT':
            c.send('* BYE Logging out\r\n$tag OK done\r\n');
            await c.drained();
            c.close();
            return;
          default:
            c.send('$tag BAD unknown command\r\n');
        }
      }
    } catch (_) {
      c.close();
    }
  }

  static Set<int> _uidSet(String text) {
    final out = <int>{};
    for (final part in text.split(',')) {
      final range = part.split(':');
      final from = int.parse(range.first);
      final to = range.length > 1 ? int.parse(range.last) : from;
      for (var i = from; i <= to; i++) {
        out.add(i);
      }
    }
    return out;
  }

  /// The From line of a mail, in upper case.
  static String _fromLine(Uint8List bytes) {
    final head = latin1.decode(
      bytes.length > 4096 ? bytes.sublist(0, 4096) : bytes,
    );
    for (final line in head.split('\r\n')) {
      if (line.toUpperCase().startsWith('FROM:')) return line.toUpperCase();
    }
    return '';
  }

  /// Whether a UID is in a set with ranges and `*` (the highest UID).
  static bool Function(int) _uidRanges(String text, int last) {
    final ranges = <(int, int)>[];
    for (final part in text.split(',')) {
      final ends = [
        for (final end in part.split(':')) end == '*' ? last : int.parse(end),
      ];
      final a = ends.first;
      final b = ends.last;
      ranges.add(a <= b ? (a, b) : (b, a));
    }
    return (uid) => ranges.any((r) => uid >= r.$1 && uid <= r.$2);
  }

  static DateTime _searchDate(String text) {
    const months = [
      'JAN', 'FEB', 'MAR', 'APR', 'MAY', 'JUN', //
      'JUL', 'AUG', 'SEP', 'OCT', 'NOV', 'DEC',
    ];
    final parts = text.split('-');
    return DateTime(
      int.parse(parts[2]),
      months.indexOf(parts[1].toUpperCase()) + 1,
      int.parse(parts[0]),
    );
  }

  /// Quoted strings and atoms of an argument list.
  static List<String> _strings(String text) {
    final out = <String>[];
    var i = 0;
    while (i < text.length) {
      if (text[i] == ' ') {
        i++;
        continue;
      }
      if (text[i] == '"') {
        final value = StringBuffer();
        i++;
        while (i < text.length && text[i] != '"') {
          if (text[i] == r'\') i++;
          value.write(text[i++]);
        }
        i++;
        out.add(value.toString());
        continue;
      }
      final end = text.indexOf(' ', i);
      out.add(text.substring(i, end < 0 ? text.length : end));
      i = end < 0 ? text.length : end;
    }
    return out;
  }

  /// The fields [names] of the header of [bytes], in their order.
  static String _headerFields(Uint8List bytes, List<String> names) {
    final text = latin1.decode(bytes);
    final end = text.indexOf('\r\n\r\n');
    final header = end < 0 ? text : text.substring(0, end);
    final out = StringBuffer();
    var keep = false;
    for (final line in header.split('\r\n')) {
      if (line.startsWith(' ') || line.startsWith('\t')) {
        if (keep) out.write('$line\r\n');
        continue;
      }
      final colon = line.indexOf(':');
      keep =
          colon > 0 &&
          names.contains(line.substring(0, colon).trim().toUpperCase());
      if (keep) out.write('$line\r\n');
    }
    out.write('\r\n');
    // Back to the bytes as they were (UTF-8 in headers stays UTF-8).
    return utf8.decode(latin1.encode(out.toString()), allowMalformed: true);
  }
}

/// Lines and bytes over a raw socket, which STARTTLS can take over.
class _Connection {
  _Connection(this.socket, this._gone) {
    _listen(socket.listen(_event, onError: (Object _) => close()));
  }

  RawSocket socket;
  final void Function() _gone;
  late StreamSubscription<RawSocketEvent> _subscription;
  final _buffer = <int>[];
  final _done = Completer<void>();
  Completer<void>? _waiting;
  var _closed = false;

  Future<void> get closed => _done.future;

  void _listen(StreamSubscription<RawSocketEvent> subscription) {
    _subscription = subscription;
  }

  void _event(RawSocketEvent event) {
    if (event == RawSocketEvent.write) {
      _flush();
      return;
    }
    if (event == RawSocketEvent.read) {
      final data = socket.available() > 0 ? socket.read() : null;
      if (data != null) _buffer.addAll(data);
    } else if (event == RawSocketEvent.readClosed ||
        event == RawSocketEvent.closed) {
      close();
    }
    final waiting = _waiting;
    _waiting = null;
    waiting?.complete();
  }

  Future<String?> line() async {
    while (true) {
      final i = _buffer.indexOf(10);
      if (i >= 0) {
        final bytes = _buffer.sublist(0, i);
        _buffer.removeRange(0, i + 1);
        if (bytes.isNotEmpty && bytes.last == 13) bytes.removeLast();
        return utf8.decode(bytes, allowMalformed: true);
      }
      if (_closed) return null;
      await (_waiting = Completer<void>()).future;
    }
  }

  /// [first] with its literals (`{n}`) read in, answering "+" to each.
  Future<String> literals(String first) async {
    final out = StringBuffer();
    var current = first;
    while (true) {
      final m = RegExp(r'\{(\d+)\+?\}$').firstMatch(current);
      if (m == null) {
        out.write(current);
        return out.toString();
      }
      out.write(current.substring(0, m.start));
      if (!current.endsWith('+}')) send('+ go ahead\r\n');
      final length = int.parse(m[1]!);
      while (_buffer.length < length) {
        if (_closed) throw StateError('closed');
        await (_waiting = Completer<void>()).future;
      }
      final value = utf8.decode(_buffer.sublist(0, length));
      _buffer.removeRange(0, length);
      out.write('"${value.replaceAll(r'\', r'\\').replaceAll('"', r'\"')}"');
      current = await line() ?? '';
    }
  }

  void send(String text) => sendBytes(utf8.encode(text));

  final _out = <int>[];

  /// Queued and written as fast as the client reads.
  void sendBytes(List<int> bytes) {
    if (_closed) return;
    _out.addAll(bytes);
    _flush();
  }

  void _flush() {
    if (_closed || _out.isEmpty) return;
    final written = socket.write(_out);
    _out.removeRange(0, written);
    if (_out.isNotEmpty) socket.writeEventsEnabled = true;
  }

  /// Waits until everything queued went out.
  Future<void> drained() async {
    while (_out.isNotEmpty && !_closed) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
  }

  Future<void> upgrade(SecurityContext context) async {
    final secure = await RawSecureSocket.secureServer(
      socket,
      context,
      subscription: _subscription,
    );
    socket = secure;
    _listen(secure.listen(_event, onError: (Object _) => close()));
  }

  void close() {
    if (_closed) return;
    _closed = true;
    socket.close().ignore();
    _gone();
    if (!_done.isCompleted) _done.complete();
    final waiting = _waiting;
    _waiting = null;
    waiting?.complete();
  }
}
