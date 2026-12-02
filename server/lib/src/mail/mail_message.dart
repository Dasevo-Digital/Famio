import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:mime/mime.dart' as mime;

import '../security.dart' show withoutHiddenMarks;

/// What one e-mail may make the server do: every mail is hostile input.
class MailLimits {
  const MailLimits({
    this.maxMessageBytes = 25 * 1024 * 1024,
    this.maxHeaderBytes = 256 * 1024,
    this.maxHeaderFields = 2000,
    this.maxParts = 100,
    this.maxDepth = 8,
    this.maxHtmlBytes = 2 * 1024 * 1024,
    this.maxTextChars = 200000,
  });

  /// A larger message is not parsed at all.
  final int maxMessageBytes;

  /// Of the message's header, and of each part's.
  final int maxHeaderBytes;
  final int maxHeaderFields;

  /// Parts in all; more are left out.
  final int maxParts;

  /// Multiparts within multiparts; deeper ones are left out.
  final int maxDepth;

  /// An HTML body is made readable from at most this much.
  final int maxHtmlBytes;

  /// Text of the body kept from the parts (before the inbox trims it).
  final int maxTextChars;
}

/// The message cannot be read at all (no header, a header beyond the
/// limits). Parts that cannot be read are left out instead.
class MailFormatException implements Exception {
  const MailFormatException(this.message);
  final String message;

  @override
  String toString() => 'MailFormatException: $message';
}

/// `Name <local@domain>`; [address] in lower case.
class MailAddress {
  const MailAddress(this.name, this.address);
  final String name;
  final String address;

  @override
  String toString() => name.isEmpty ? address : '$name <$address>';
}

/// The fields of a header in their order, names in lower case, values
/// unfolded but not decoded (see [decodeWords]).
class MailHeaders {
  const MailHeaders(this.fields);
  final List<(String, String)> fields;

  /// The first (topmost) field [name], or null.
  String? first(String name) {
    for (final (n, v) in fields) {
      if (n == name) return v;
    }
    return null;
  }

  List<String> all(String name) => [
    for (final (n, v) in fields)
      if (n == name) v,
  ];

  /// The subject, encoded words decoded.
  String get subject => decodeWords(first('subject') ?? '').trim();

  /// The sender: the one address of the one From field, read as strictly
  /// as [parseSender] does; empty for anything else (no From, two From
  /// fields, a list, a group).
  List<MailAddress> get from {
    final fields = all('from');
    if (fields.length != 1) return const [];
    final sender = parseSender(fields.single);
    return sender == null ? const [] : [sender];
  }

  /// The Message-ID without angle brackets, or null.
  String? get messageId {
    final raw = first('message-id')?.trim() ?? '';
    if (raw.isEmpty || raw.length > 1000) return null;
    final match = RegExp(r'<([^<>\s]{1,500})>').firstMatch(raw);
    return match?[1] ?? (raw.length > 500 ? null : raw);
  }

  /// The Date field, if it can be read.
  DateTime? get date => parseMailDate(first('date') ?? '');
}

/// A file of the message (an attachment, or a picture shown in it).
class MailAttachment {
  const MailAttachment({
    required this.name,
    required this.mime,
    required this.bytes,
    this.inline = false,
  });

  final String name;
  final String mime;
  final Uint8List bytes;

  /// Shown in the text rather than attached (a logo in a signature).
  final bool inline;
}

/// What the inbox takes of a message.
class ParsedMail {
  const ParsedMail({
    required this.headers,
    required this.text,
    required this.attachments,
    this.skippedParts = 0,
  });

  final MailHeaders headers;

  /// The readable body: plain text preferred, else HTML made readable.
  final String text;
  final List<MailAttachment> attachments;

  /// Parts left out because there were too many or they lay too deep.
  final int skippedParts;

  String get subject => headers.subject;
  List<MailAddress> get from => headers.from;
  String? get messageId => headers.messageId;
  DateTime? get date => headers.date;
}

/// Reads the header of [bytes] (a whole message or only its header).
MailHeaders parseMailHeaders(
  Uint8List bytes, {
  MailLimits limits = const MailLimits(),
}) => _headerOf(bytes, 0, bytes.length, limits).$1;

/// Reads a whole message (RFC 5322 with MIME).
///
/// Throws [MailFormatException] if the message is larger than the limit or
/// its header cannot be read. Everything else degrades: unknown charsets
/// are read as Latin-1, broken encodings as they are, parts beyond the
/// limits are left out (and counted in [ParsedMail.skippedParts]).
ParsedMail parseMail(
  Uint8List bytes, {
  MailLimits limits = const MailLimits(),
}) {
  if (bytes.length > limits.maxMessageBytes) {
    throw const MailFormatException('message too large');
  }
  final (headers, bodyStart) = _headerOf(bytes, 0, bytes.length, limits);
  final walk = _Walk(bytes, limits);
  final collected = _Collected();
  walk.part(headers, bodyStart, bytes.length, 0, collected);
  return ParsedMail(
    headers: headers,
    text: _tidy(collected.text.toString()),
    attachments: collected.attachments,
    skippedParts: walk.skipped,
  );
}

/// Reading the message took longer than allowed (see [parseMailIsolated]).
class MailTooComplex implements Exception {
  const MailTooComplex();
}

/// Reading was stopped from outside (the server stops, the mailbox was
/// removed; see [parseMailIsolated]).
class MailReadStopped implements Exception {
  const MailReadStopped();
}

/// [parseMail] in an isolate of its own, stopped after [limit]: whatever a
/// message does to the reader (charsets, HTML, nesting), the server goes on
/// and the isolate is killed, not waited for (#626). [onStart] receives a
/// function that ends it at once (then [MailReadStopped]).
///
/// The message goes over and the files come back as
/// [TransferableTypedData]: no copy of up to 25 MB on each side.
///
/// Throws [MailTooComplex] when time runs out, [MailFormatException] when
/// the message cannot be read, [IsolateSpawnException] when no isolate
/// could be started (worth another try later).
Future<ParsedMail> parseMailIsolated(
  Uint8List bytes, {
  MailLimits limits = const MailLimits(),
  Duration limit = const Duration(seconds: 30),
  void Function(void Function() stop)? onStart,
}) async {
  final answer = ReceivePort();
  final Isolate isolate;
  try {
    isolate = await Isolate.spawn(_parseInIsolate, (
      answer.sendPort,
      TransferableTypedData.fromList([bytes]),
      limits,
    ), onExit: answer.sendPort);
  } catch (_) {
    answer.close();
    rethrow;
  }
  final done = Completer<Object?>();
  answer.listen((message) {
    if (!done.isCompleted) done.complete(message);
  });
  void stop() {
    isolate.kill(priority: Isolate.immediate);
    if (!done.isCompleted) done.completeError(const MailReadStopped());
  }

  onStart?.call(stop);
  try {
    final message = await done.future.timeout(
      limit,
      onTimeout: () => throw const MailTooComplex(),
    );
    if (message is! _ParsedWire) {
      throw const MailFormatException('unreadable');
    }
    final (fields, text, skipped, files) = message;
    return ParsedMail(
      headers: MailHeaders(fields),
      text: text,
      skippedParts: skipped,
      attachments: [
        for (final (name, type, inline, data) in files)
          MailAttachment(
            name: name,
            mime: type,
            inline: inline,
            bytes: data.materialize().asUint8List(),
          ),
      ],
    );
  } finally {
    isolate.kill(priority: Isolate.immediate);
    answer.close();
  }
}

/// A parsed message as it comes back from its isolate.
typedef _ParsedWire = (
  List<(String, String)>,
  String,
  int,
  List<(String, String, bool, TransferableTypedData)>,
);

void _parseInIsolate((SendPort, TransferableTypedData, MailLimits) job) {
  final (reply, data, limits) = job;
  try {
    final mail = parseMail(data.materialize().asUint8List(), limits: limits);
    final _ParsedWire wire = (
      mail.headers.fields,
      mail.text,
      mail.skippedParts,
      [
        for (final a in mail.attachments)
          (a.name, a.mime, a.inline, TransferableTypedData.fromList([a.bytes])),
      ],
    );
    reply.send(wire);
  } catch (_) {
    // Nothing of the message's content back: only that it failed.
    reply.send(null);
  }
}

// --- header ------------------------------------------------------------------

/// The header of the part from [start] to [end] and where its body begins.
(MailHeaders, int) _headerOf(
  Uint8List bytes,
  int start,
  int end,
  MailLimits limits,
) {
  // The header ends at the first empty line.
  var headerEnd = -1;
  var bodyStart = end;
  final scanEnd = min(end, start + limits.maxHeaderBytes + 4);
  if (start < end && (bytes[start] == 0x0a || bytes[start] == 0x0d)) {
    // No header at all: the body begins after the empty line.
    headerEnd = start;
    bodyStart = _afterLineBreak(bytes, start, end);
  } else {
    for (var i = start; i < scanEnd; i++) {
      if (bytes[i] != 0x0a) continue;
      final next = i + 1;
      if (next < end && bytes[next] == 0x0a) {
        headerEnd = i;
        bodyStart = next + 1;
        break;
      }
      if (next + 1 < end && bytes[next] == 0x0d && bytes[next + 1] == 0x0a) {
        headerEnd = i;
        bodyStart = next + 2;
        break;
      }
    }
  }
  if (headerEnd < 0) {
    if (end - start > limits.maxHeaderBytes) {
      throw const MailFormatException('header too large');
    }
    // Only a header (as fetched with BODY[HEADER.FIELDS …]).
    headerEnd = end;
    bodyStart = end;
  }
  final text = _headerText(Uint8List.sublistView(bytes, start, headerEnd));
  final fields = <(String, String)>[];
  String? name;
  final value = StringBuffer();
  void flush() {
    if (name != null) fields.add((name!, value.toString().trim()));
    name = null;
    value.clear();
  }

  for (var line in text.split('\n')) {
    if (line.endsWith('\r')) line = line.substring(0, line.length - 1);
    if (line.isEmpty) continue;
    if (line.startsWith(' ') || line.startsWith('\t')) {
      // Folded: continues the field before.
      if (name != null) value.write(line);
      continue;
    }
    flush();
    final colon = line.indexOf(':');
    if (colon <= 0) continue;
    if (fields.length >= limits.maxHeaderFields) {
      throw const MailFormatException('too many header fields');
    }
    name = line.substring(0, colon).trim().toLowerCase();
    value.write(line.substring(colon + 1));
  }
  flush();
  return (MailHeaders(fields), bodyStart);
}

int _afterLineBreak(Uint8List bytes, int i, int end) {
  if (i < end && bytes[i] == 0x0d) i++;
  if (i < end && bytes[i] == 0x0a) i++;
  return i;
}

/// Header bytes: UTF-8 (RFC 6532) if they are valid UTF-8, else Latin-1.
String _headerText(List<int> bytes) {
  try {
    return utf8.decode(bytes);
  } on FormatException {
    return latin1.decode(bytes);
  }
}

/// Decodes RFC 2047 encoded words (`=?utf-8?B?…?=`, `=?iso-8859-1?Q?…?=`).
/// Whitespace between two encoded words is dropped; adjacent words of the
/// same charset are decoded together (a character may be split between
/// them).
String decodeWords(String value) {
  if (!value.contains('=?')) return value;
  final word = RegExp(r'=\?([^?\s]{1,64})\?([bBqQ])\?([^?\s]*)\?=');
  final out = StringBuffer();
  var last = 0;
  String? charset;
  final pending = BytesBuilder(copy: false);
  void flushWords() {
    if (pending.isEmpty) return;
    out.write(decodeCharset(pending.takeBytes(), charset));
  }

  for (final m in word.allMatches(value)) {
    final gap = value.substring(last, m.start);
    final words = m.start > 0 && last > 0 && gap.trim().isEmpty;
    final wordCharset = m[1]!.split('*').first.toLowerCase();
    if (!words || wordCharset != charset) flushWords();
    if (!words) out.write(gap);
    charset = wordCharset;
    final text = m[3]!;
    pending.add(
      m[2]!.toLowerCase() == 'b'
          ? decodeBase64Lenient(text.codeUnits)
          : _decodeQ(text),
    );
    last = m.end;
  }
  flushWords();
  out.write(value.substring(last));
  return out.toString();
}

List<int> _decodeQ(String text) {
  final out = <int>[];
  for (var i = 0; i < text.length; i++) {
    final c = text.codeUnitAt(i);
    if (c == 0x5f) {
      out.add(0x20);
    } else if (c == 0x3d && i + 2 < text.length) {
      final byte = int.tryParse(text.substring(i + 1, i + 3), radix: 16);
      if (byte == null) {
        out.add(c);
      } else {
        out.add(byte);
        i += 2;
      }
    } else if (c < 0x80) {
      out.add(c);
    } else {
      out.addAll(utf8.encode(text[i]));
    }
  }
  return out;
}

/// The addresses of an address list (`"Name" <a@b>, c@d, Group: e@f;`),
/// each read like [parseSender]; what cannot be read is left out.
List<MailAddress> parseAddressList(String value) {
  final out = <MailAddress>[];
  // Split at commas and semicolons outside quotes, angle brackets and
  // comments, and drop a group's name ("Eltern: a@b, c@d;").
  final current = StringBuffer();
  var quoted = false;
  var angle = false;
  var comment = 0;
  void take() {
    final sender = parseSender(current.toString());
    if (sender != null) out.add(sender);
    current.clear();
  }

  for (var i = 0; i < value.length; i++) {
    final ch = value[i];
    if (quoted || comment > 0) {
      current.write(ch);
      if (ch == r'\' && i + 1 < value.length) {
        current.write(value[++i]);
      } else if (quoted && ch == '"') {
        quoted = false;
      } else if (!quoted && ch == '(') {
        comment++;
      } else if (!quoted && ch == ')') {
        comment--;
      }
      continue;
    }
    switch (ch) {
      case '"':
        quoted = true;
      case '(':
        comment = 1;
      case '<':
        angle = true;
      case '>':
        angle = false;
      case ',' || ';' when !angle:
        take();
        continue;
      case ':' when !angle:
        // A group's name.
        current.clear();
        continue;
    }
    current.write(ch);
  }
  take();
  return out;
}

/// The one address of a From field, or null if the field is anything but
/// one plain address: a list, a group, a second angle address, a line
/// break, unbalanced quotes, comments or brackets.
///
/// Read the way a mail server checking the sender (DMARC) reads it:
/// comments (also nested ones) go first, quoted strings are text, and
/// only then the angle brackets count. `a@evil.example (<b@school.example>)`
/// is a@evil.example, whatever a mail program shows (#626).
MailAddress? parseSender(String value) {
  final name = StringBuffer();
  final bare = StringBuffer();
  String? comment;
  String? angle;
  var quotedText = false;
  var comma = false;
  var i = 0;
  while (i < value.length) {
    final c = value.codeUnitAt(i);
    if (c == 0x0d || c == 0x0a || c == 0x00) return null;
    switch (c) {
      case 0x28: // ( a comment, maybe nested
        final start = i + 1;
        var depth = 1;
        i++;
        while (i < value.length && depth > 0) {
          final d = value.codeUnitAt(i);
          if (d == 0x0d || d == 0x0a || d == 0x00) return null;
          if (d == 0x5c) {
            i += 2;
            continue;
          }
          if (d == 0x28) depth++;
          if (d == 0x29) depth--;
          i++;
        }
        if (depth > 0 || i > value.length) return null;
        comment ??= value.substring(start, i - 1);
        // A comment separates like white space.
        name.write(' ');
        bare.write(' ');
        continue;
      case 0x22: // "a quoted string"
        if (angle != null) return null;
        i++;
        var closed = false;
        while (i < value.length) {
          final d = value.codeUnitAt(i);
          if (d == 0x0d || d == 0x0a || d == 0x00) return null;
          if (d == 0x5c && i + 1 < value.length) {
            name.writeCharCode(value.codeUnitAt(i + 1));
            i += 2;
            continue;
          }
          i++;
          if (d == 0x22) {
            closed = true;
            break;
          }
          name.writeCharCode(d);
        }
        if (!closed) return null;
        quotedText = true;
        continue;
      case 0x3c: // <local@domain>
        if (angle != null) return null;
        final close = value.indexOf('>', i + 1);
        if (close < 0) return null;
        final inside = value.substring(i + 1, close).trim();
        for (final d in inside.codeUnits) {
          if (d <= 0x20 ||
              d == 0x3c ||
              d == 0x28 ||
              d == 0x29 ||
              d == 0x22 ||
              d == 0x2c ||
              d == 0x3b ||
              d == 0x3a ||
              d == 0x5c) {
            return null;
          }
        }
        angle = inside;
        i = close + 1;
        continue;
      case 0x2c: // , in the name: "Müller, Hans <hans@example.org>"
        if (angle != null) return null;
        comma = true;
      case 0x3e || 0x3b || 0x3a || 0x5c: // > ; : \
        // A group or a stray bracket.
        return null;
    }
    // Only white space after the angle address.
    if (angle != null && c != 0x20 && c != 0x09) return null;
    name.writeCharCode(c);
    bare.writeCharCode(c);
    i++;
  }
  String address;
  String shown;
  if (comma) {
    // A comma outside quotes is only taken in the name before the one
    // angle address, and only in a name without an address in it: a list
    // ("a@evil.example, Kita <kita@school.example>") stays none (#626).
    if (angle == null || name.toString().contains('@')) return null;
  }
  if (angle != null) {
    address = angle;
    shown = name.toString();
  } else {
    // local@domain without brackets: the name may only be a comment.
    if (quotedText) return null;
    address = bare.toString().trim();
    if (address.contains(' ') || address.contains('\t')) return null;
    shown = comment ?? '';
  }
  final normalized = normalizeAddress(address);
  if (normalized.isEmpty) return null;
  return MailAddress(
    decodeWords(shown.trim()).replaceAll(RegExp(r'\s+'), ' ').trim(),
    normalized,
  );
}

/// `local@domain` without surrounding space, or '' if it is none. Only
/// ASCII letters are folded to lower case (a Unicode lower case turns the
/// Kelvin sign into a "k"); the domain is in its ASCII form (punycode,
/// `xn--…`), as mail servers write it in their checks.
String normalizeAddress(String address) {
  var a = address.trim();
  if (asciiLower(a).startsWith('mailto:')) a = a.substring(7);
  final at = a.lastIndexOf('@');
  if (at <= 0 || at > 64) return '';
  final domain = asciiDomain(a.substring(at + 1));
  if (domain == null) return '';
  final out = '${asciiLower(a.substring(0, at))}@$domain';
  final valid = RegExp(
    r'^[^\s@<>(),;:"\[\]\\]{1,64}@[^\s@<>(),;:"\[\]\\]{1,253}$',
  );
  return valid.hasMatch(out) ? out : '';
}

/// [text] with A–Z as a–z and nothing else changed.
String asciiLower(String text) {
  final units = text.codeUnits;
  if (!units.any((c) => c >= 0x41 && c <= 0x5a)) return text;
  return String.fromCharCodes([
    for (final c in units) c >= 0x41 && c <= 0x5a ? c + 0x20 : c,
  ]);
}

/// A domain in its ASCII form: labels in lower case, labels with other
/// letters as punycode (`Kita-Müller.example` → `xn--kita-mller-…`), the
/// way IDNA writes them for the usual letters: in lower case, a letter
/// and its accent as one character (`u` + U+0308 → `ü`). Null if it is no
/// domain, or one Famio does not take: compatibility forms such as the
/// Kelvin sign or full-width letters (IDNA would turn them into other
/// letters), symbols, format characters, or an accent it cannot join
/// (#626).
String? asciiDomain(String domain) {
  var d = domain.trim();
  if (d.endsWith('.')) return null;
  if (d.isEmpty || d.length > 253) return null;
  final labels = <String>[];
  for (final label in d.split('.')) {
    if (label.isEmpty) return null;
    if (label.codeUnits.every((c) => c < 0x80)) {
      labels.add(asciiLower(label));
      continue;
    }
    final unicode = _unicodeLabel(label);
    if (unicode == null) return null;
    labels.add('xn--${_punycode(unicode)}');
  }
  d = labels.join('.');
  return d.length <= 253 ? d : null;
}

/// [label] (with letters outside ASCII) joined and in lower case; null
/// for what it may not hold.
String? _unicodeLabel(String label) {
  final joined = <int>[];
  for (final c in label.runes) {
    if (c < 0x0300 || c > 0x036f) {
      joined.add(c);
      continue;
    }
    // An accent after its letter: the letter with it, if there is one.
    final pairs = _accents[c];
    final at = joined.isEmpty || pairs == null
        ? -1
        : pairs.indexOf(String.fromCharCode(joined.last));
    if (at < 0 || at.isOdd) return null;
    joined.last = pairs!.codeUnitAt(at + 1);
  }
  for (final c in joined) {
    if (c < 0x80) continue;
    // Before lower case: the Kelvin sign would become a plain "k", the
    // dotted capital I a plain "i".
    if (!_labelPoint(c)) return null;
    if (String.fromCharCodes([
      c,
    ]).toLowerCase().codeUnits.every((u) => u < 0x80)) {
      return null;
    }
  }
  final lower = String.fromCharCodes(joined).toLowerCase();
  final points = lower.runes.toList();
  if (points.length > 63 || !points.every(_labelPoint)) return null;
  if (points.every((c) => c < 0x80)) return null;
  return lower;
}

/// Letters with an accent, as pairs (letter, letter with the accent).
const _accents = {
  0x0300: 'aàeèiìoòuùAÀEÈIÌOÒUÙ',
  0x0301: 'aáeéiíoóuúyýcćnńsśzźAÁEÉIÍOÓUÚYÝCĆNŃSŚZŹ',
  0x0302: 'aâeêiîoôuûAÂEÊIÎOÔUÛ',
  0x0303: 'aãnñoõAÃNÑOÕ',
  0x0308: 'aäeëiïoöuüyÿAÄEËIÏOÖUÜYŸ',
  0x030a: 'aåuůAÅUŮ',
  0x030c: 'cčeěnňrřsšzžCČEĚNŇRŘSŠZŽ',
  0x0327: 'cçsşCÇSŞ',
};

/// Whether a domain label (in lower case) may hold [c].
bool _labelPoint(int c) {
  if (c < 0x80) {
    return (c >= 0x61 && c <= 0x7a) || (c >= 0x30 && c <= 0x39) || c == 0x2d;
  }
  return !(c <= 0xbf || // Latin-1 spaces and symbols
      c == 0xd7 ||
      c == 0xf7 ||
      (c >= 0x02b0 && c <= 0x036f) || // modifier letters, accents
      (c >= 0x2000 && c <= 0x2bff) || // punctuation, letterlike (Kelvin)
      (c >= 0x2e00 && c <= 0x2e7f) ||
      (c >= 0x3000 && c <= 0x303f) || // ideographic full stop and such
      (c >= 0xd800 && c <= 0xf8ff) || // private use
      (c >= 0xfe00 && c <= 0xfe6f) || // variation selectors, small forms
      c >= 0xff00); // full-width forms, specials, emoji
}

/// RFC 3492: [label] (with letters outside ASCII) as punycode.
String _punycode(String label) {
  const base = 36, tMin = 1, tMax = 26, skew = 38, damp = 700;
  final points = label.runes.toList();
  final out = StringBuffer();
  for (final c in points) {
    if (c < 0x80) out.writeCharCode(c < 0x5b && c > 0x40 ? c + 0x20 : c);
  }
  final basic = out.length;
  var handled = basic;
  if (basic > 0) out.write('-');
  int adapt(int delta, int count, bool first) {
    delta = first ? delta ~/ damp : delta ~/ 2;
    delta += delta ~/ count;
    var k = 0;
    while (delta > ((base - tMin) * tMax) ~/ 2) {
      delta ~/= base - tMin;
      k += base;
    }
    return k + (base - tMin + 1) * delta ~/ (delta + skew);
  }

  void digit(int d) => out.writeCharCode(d < 26 ? 0x61 + d : 0x30 + d - 26);
  var n = 0x80;
  var delta = 0;
  var bias = 72;
  while (handled < points.length) {
    var m = 0x10ffff + 1;
    for (final c in points) {
      if (c >= n && c < m) m = c;
    }
    delta += (m - n) * (handled + 1);
    n = m;
    for (final c in points) {
      if (c < n) delta++;
      if (c != n) continue;
      var q = delta;
      for (var k = base; ; k += base) {
        final t = k <= bias
            ? tMin
            : k >= bias + tMax
            ? tMax
            : k - bias;
        if (q < t) break;
        digit(t + (q - t) % (base - t));
        q = (q - t) ~/ (base - t);
      }
      digit(q);
      bias = adapt(delta, handled + 1, handled == basic);
      delta = 0;
      handled++;
    }
    delta++;
    n++;
  }
  return out.toString();
}

const _months = {
  'jan': 1,
  'feb': 2,
  'mar': 3,
  'apr': 4,
  'may': 5,
  'jun': 6,
  'jul': 7,
  'aug': 8,
  'sep': 9,
  'oct': 10,
  'nov': 11,
  'dec': 12,
};

/// An RFC 5322 date (`Tue, 1 Dec 2026 08:15:00 +0100`), or null.
DateTime? parseMailDate(String value) {
  if (value.length > 200) return null;
  final m = RegExp(
    r'(\d{1,2})\s+([A-Za-z]{3})\w*\s+(\d{2,4})\s+(\d{1,2}):(\d{2})(?::(\d{2}))?\s*([+-]\d{4}|[A-Za-z]{1,5})?',
  ).firstMatch(value);
  if (m == null) return null;
  final month = _months[m[2]!.toLowerCase()];
  if (month == null) return null;
  var year = int.parse(m[3]!);
  if (year < 100) year += year < 50 ? 2000 : 1900;
  final day = int.parse(m[1]!);
  final hour = int.parse(m[4]!);
  final minute = int.parse(m[5]!);
  final second = int.tryParse(m[6] ?? '') ?? 0;
  if (day > 31 || hour > 23 || minute > 59 || second > 60) return null;
  var offset = 0;
  final zone = m[7] ?? '';
  if (zone.length == 5 && (zone[0] == '+' || zone[0] == '-')) {
    final hours = int.parse(zone.substring(1, 3));
    final minutes = int.parse(zone.substring(3));
    offset = (zone[0] == '-' ? -1 : 1) * (hours * 60 + minutes);
  }
  return DateTime.utc(
    year,
    month,
    day,
    hour,
    minute,
    second,
  ).subtract(Duration(minutes: offset));
}

// --- parameters ---------------------------------------------------------------

/// `type/subtype; a=b; c="d"` → ('type/subtype', {a: b, c: d}), with
/// RFC 2231 parameters (`name*=utf-8''%C3%A4`, `name*0*=…; name*1=…`) and
/// encoded words in values decoded.
(String, Map<String, String>) parseParameters(String value) {
  final pieces = <String>[];
  final current = StringBuffer();
  var quoted = false;
  for (var i = 0; i < value.length; i++) {
    final ch = value[i];
    if (quoted) {
      if (ch == r'\' && i + 1 < value.length) {
        current.write(value[++i]);
        continue;
      }
      if (ch == '"') quoted = false;
      current.write(ch);
      continue;
    }
    if (ch == '"') {
      quoted = true;
      current.write(ch);
    } else if (ch == ';') {
      pieces.add(current.toString());
      current.clear();
    } else {
      current.write(ch);
    }
  }
  pieces.add(current.toString());
  final type = pieces.first
      .replaceAll(RegExp(r'\([^()]*\)'), '')
      .trim()
      .toLowerCase();
  // name → index → (value, extended)
  final split = <String, Map<int, (String, bool)>>{};
  final plain = <String, String>{};
  for (final piece in pieces.skip(1).take(64)) {
    final eq = piece.indexOf('=');
    if (eq <= 0) continue;
    var name = piece.substring(0, eq).trim().toLowerCase();
    var text = piece.substring(eq + 1).trim();
    if (text.length >= 2 && text.startsWith('"') && text.endsWith('"')) {
      text = text.substring(1, text.length - 1);
    }
    final extended = name.endsWith('*');
    if (extended) name = name.substring(0, name.length - 1);
    final star = _section(name);
    if (star != null) {
      split.putIfAbsent(star.$1, () => {})[star.$2] = (text, extended);
    } else if (extended) {
      split.putIfAbsent(name, () => {})[0] = (text, true);
    } else {
      plain[name] = name == 'boundary' ? text : decodeWords(text);
    }
  }
  final params = {...plain};
  for (final MapEntry(key: name, value: sections) in split.entries) {
    final indices = sections.keys.toList()..sort();
    String? charset;
    final bytes = BytesBuilder(copy: false);
    for (final index in indices) {
      var (text, extended) = sections[index]!;
      if (extended && index == indices.first) {
        // charset'language'value
        final quotes = text.split("'");
        if (quotes.length >= 3) {
          charset = quotes.first.toLowerCase();
          text = quotes.sublist(2).join("'");
        }
      }
      bytes.add(extended ? _percentDecode(text) : utf8.encode(text));
    }
    // The extended form wins over a plain one of the same name.
    params[name] = decodeCharset(bytes.takeBytes(), charset ?? 'utf-8');
  }
  return (type, params);
}

/// `name*12` → (name, 12); null for a name without a section number.
(String, int)? _section(String name) {
  final star = name.lastIndexOf('*');
  if (star <= 0) return null;
  final digits = name.length - star - 1;
  if (digits < 1 || digits > 3) return null;
  final number = name.substring(star + 1);
  if (!number.codeUnits.every((c) => c >= 0x30 && c <= 0x39)) return null;
  return (name.substring(0, star), int.parse(number));
}

List<int> _percentDecode(String text) {
  final out = <int>[];
  for (var i = 0; i < text.length; i++) {
    final c = text.codeUnitAt(i);
    if (c == 0x25 && i + 2 < text.length) {
      final byte = int.tryParse(text.substring(i + 1, i + 3), radix: 16);
      if (byte != null) {
        out.add(byte);
        i += 2;
        continue;
      }
    }
    out.addAll(c < 0x80 ? [c] : utf8.encode(text[i]));
  }
  return out;
}

// --- charsets and transfer encodings -------------------------------------------

/// [bytes] in [charset]: UTF-8, US-ASCII, ISO-8859-1/-15 and Windows-1252;
/// other charsets as UTF-8 if the bytes are valid UTF-8, else as Latin-1.
/// Bytes a charset does not have become U+FFFD.
String decodeCharset(List<int> bytes, String? charset) {
  final name = (charset ?? '').trim().toLowerCase().replaceAll('_', '-');
  switch (name) {
    case 'utf-8' || 'utf8' || 'unicode-1-1-utf-8':
      return utf8.decode(bytes, allowMalformed: true);
    case 'us-ascii' || 'ascii' || 'ansi-x3.4-1968':
      // Declared ASCII, but 8-bit text is often UTF-8.
      return _utf8OrLatin1(bytes, ascii: true);
    case 'iso-8859-1' || 'iso8859-1' || 'latin1' || 'l1' || 'cp819':
      return latin1.decode(bytes);
    case 'iso-8859-15' || 'iso8859-15' || 'latin9' || 'l9' || 'latin-9':
      return String.fromCharCodes([for (final b in bytes) _latin9[b] ?? b]);
    case 'windows-1252' || 'cp1252' || 'x-cp1252':
      return String.fromCharCodes([
        for (final b in bytes) b >= 0x80 && b < 0xa0 ? _cp1252[b - 0x80] : b,
      ]);
    default:
      return _utf8OrLatin1(bytes);
  }
}

String _utf8OrLatin1(List<int> bytes, {bool ascii = false}) {
  if (bytes.every((b) => b < 0x80)) return String.fromCharCodes(bytes);
  try {
    return utf8.decode(bytes);
  } on FormatException {
    if (ascii) {
      return String.fromCharCodes([
        for (final b in bytes) b < 0x80 ? b : 0xfffd,
      ]);
    }
    return latin1.decode(bytes);
  }
}

const _latin9 = {
  0xa4: 0x20ac,
  0xa6: 0x0160,
  0xa8: 0x0161,
  0xb4: 0x017d,
  0xb8: 0x017e,
  0xbc: 0x0152,
  0xbd: 0x0153,
  0xbe: 0x0178,
};

/// Windows-1252 from 0x80 to 0x9f (U+FFFD where it has nothing).
const _cp1252 = [
  0x20ac, 0xfffd, 0x201a, 0x0192, 0x201e, 0x2026, 0x2020, 0x2021, //
  0x02c6, 0x2030, 0x0160, 0x2039, 0x0152, 0xfffd, 0x017d, 0xfffd,
  0xfffd, 0x2018, 0x2019, 0x201c, 0x201d, 0x2022, 0x2013, 0x2014,
  0x02dc, 0x2122, 0x0161, 0x203a, 0x0153, 0xfffd, 0x017e, 0x0178,
];

/// Base64 that skips line breaks and stray characters and ends at `=`.
Uint8List decodeBase64Lenient(List<int> input) {
  final out = Uint8List(input.length * 3 ~/ 4 + 3);
  var n = 0;
  var bits = 0;
  var count = 0;
  for (final c in input) {
    final int v;
    if (c >= 0x41 && c <= 0x5a) {
      v = c - 0x41;
    } else if (c >= 0x61 && c <= 0x7a) {
      v = c - 0x61 + 26;
    } else if (c >= 0x30 && c <= 0x39) {
      v = c - 0x30 + 52;
    } else if (c == 0x2b || c == 0x2d) {
      v = 62;
    } else if (c == 0x2f || c == 0x5f) {
      v = 63;
    } else if (c == 0x3d) {
      break;
    } else {
      continue;
    }
    bits = (bits << 6) | v;
    count++;
    if (count == 4) {
      out[n++] = (bits >> 16) & 0xff;
      out[n++] = (bits >> 8) & 0xff;
      out[n++] = bits & 0xff;
      bits = 0;
      count = 0;
    }
  }
  if (count == 2) {
    out[n++] = (bits >> 4) & 0xff;
  } else if (count == 3) {
    out[n++] = (bits >> 10) & 0xff;
    out[n++] = (bits >> 2) & 0xff;
  }
  return Uint8List.sublistView(out, 0, n);
}

/// Quoted-printable; broken escapes stay as they are.
Uint8List decodeQuotedPrintable(List<int> input) {
  final out = Uint8List(input.length);
  var n = 0;
  int hex(int c) => switch (c) {
    >= 0x30 && <= 0x39 => c - 0x30,
    >= 0x41 && <= 0x46 => c - 0x41 + 10,
    >= 0x61 && <= 0x66 => c - 0x61 + 10,
    _ => -1,
  };
  for (var i = 0; i < input.length; i++) {
    final c = input[i];
    if (c != 0x3d) {
      out[n++] = c;
      continue;
    }
    // A soft line break, possibly after trailing space.
    var j = i + 1;
    while (j < input.length && (input[j] == 0x20 || input[j] == 0x09)) {
      j++;
    }
    if (j < input.length && (input[j] == 0x0d || input[j] == 0x0a)) {
      if (input[j] == 0x0d && j + 1 < input.length && input[j + 1] == 0x0a) {
        j++;
      }
      i = j;
      continue;
    }
    if (j >= input.length) {
      i = j;
      continue;
    }
    if (i + 2 < input.length) {
      final high = hex(input[i + 1]);
      final low = hex(input[i + 2]);
      if (high >= 0 && low >= 0) {
        out[n++] = high * 16 + low;
        i += 2;
        continue;
      }
    }
    out[n++] = c;
  }
  return Uint8List.sublistView(out, 0, n);
}

// --- the parts ----------------------------------------------------------------

class _Collected {
  final text = StringBuffer();
  final attachments = <MailAttachment>[];

  /// What kind of text came in: 2 plain, 1 HTML, 0 none.
  var quality = 0;
}

class _Walk {
  _Walk(this.bytes, this.limits);

  final Uint8List bytes;
  final MailLimits limits;
  var parts = 0;
  var skipped = 0;

  /// One part (the message itself at [depth] 0) with its [headers] and the
  /// body from [start] to [end].
  void part(
    MailHeaders headers,
    int start,
    int end,
    int depth,
    _Collected into, {
    bool related = false,
  }) {
    if (++parts > limits.maxParts) {
      skipped++;
      return;
    }
    final (type, params) = parseParameters(
      headers.first('content-type') ?? 'text/plain',
    );
    final (disposition, dispositionParams) = parseParameters(
      headers.first('content-disposition') ?? '',
    );
    final name = _fileName(dispositionParams, params);
    if (type.startsWith('multipart/')) {
      if (depth >= limits.maxDepth) {
        skipped++;
        return;
      }
      final boundary = params['boundary'];
      final children = boundary == null
          ? const <(int, int)>[]
          : _split(start, end, boundary);
      if (boundary == null) skipped++;
      switch (type) {
        case 'multipart/alternative':
          _alternative(children, depth, into);
        case 'multipart/related':
          for (final (i, (s, e)) in children.indexed) {
            _child(s, e, depth, into, related: i > 0);
          }
        default:
          for (final (s, e) in children) {
            _child(s, e, depth, into);
          }
      }
      return;
    }
    final attached =
        disposition == 'attachment' ||
        (name != null && (type == 'text/plain' || type == 'text/html')) ||
        !(type == 'text/plain' || type == 'text/html' || type.isEmpty);
    if (!attached) {
      final charset = params['charset'];
      if (type == 'text/html') {
        final html = _decoded(headers, start, end, limit: limits.maxHtmlBytes);
        _addText(into, htmlToText(decodeCharset(html, charset)), 1);
      } else {
        // Only as much as the text takes (a character is at most four
        // bytes): a mail of 25 MB of text is not decoded as a whole.
        final room = max(0, limits.maxTextChars - into.text.length);
        final body = _decoded(headers, start, end, limit: room * 4 + 4);
        final text = decodeCharset(body, charset);
        _addText(
          into,
          params['format']?.toLowerCase() == 'flowed'
              ? unflow(
                  text,
                  deleteSpace: params['delsp']?.toLowerCase() == 'yes',
                )
              : text,
          2,
        );
      }
      return;
    }
    // The signature of a signed mail is nothing to open.
    if (_signatures.contains(type)) return;
    final body = _decoded(headers, start, end);
    if (body.isEmpty) return;
    final inline =
        disposition == 'inline' ||
        related ||
        (disposition.isEmpty && headers.first('content-id') != null);
    into.attachments.add(
      MailAttachment(
        name: _safeName(name, type, body, into.attachments.length + 1),
        mime: _mimeOf(type, name, body),
        bytes: body,
        inline: inline,
      ),
    );
  }

  /// A part of a multipart; one whose header cannot be read is left out.
  void _child(
    int start,
    int end,
    int depth,
    _Collected into, {
    bool related = false,
  }) {
    final MailHeaders headers;
    final int bodyStart;
    try {
      (headers, bodyStart) = _headerOf(bytes, start, end, limits);
    } on MailFormatException {
      skipped++;
      return;
    }
    part(headers, bodyStart, end, depth + 1, into, related: related);
  }

  /// The best text of the alternatives (plain over HTML), the files of all.
  void _alternative(List<(int, int)> children, int depth, _Collected into) {
    _Collected? best;
    for (final (s, e) in children) {
      final choice = _Collected();
      _child(s, e, depth, choice);
      into.attachments.addAll(choice.attachments);
      if (choice.text.isEmpty) continue;
      if (best == null || choice.quality > best.quality) best = choice;
    }
    if (best != null) _addText(into, best.text.toString(), best.quality);
  }

  void _addText(_Collected into, String text, int quality) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;
    if (into.text.length >= limits.maxTextChars) return;
    if (into.text.isNotEmpty) into.text.write('\n\n');
    final room = limits.maxTextChars - into.text.length;
    into.text.write(
      trimmed.length > room ? trimmed.substring(0, room) : trimmed,
    );
    into.quality = max(into.quality, quality);
  }

  /// The parts of a multipart body between delimiter lines `--boundary`.
  List<(int, int)> _split(int start, int end, String boundary) {
    if (boundary.isEmpty || boundary.length > 200) return const [];
    final delimiter = utf8.encode('--$boundary');
    final out = <(int, int)>[];
    int? partStart;
    var lineStart = start;
    while (lineStart < end) {
      if (_startsWith(lineStart, end, delimiter) &&
          _endsDelimiter(lineStart + delimiter.length, end)) {
        var after = lineStart + delimiter.length;
        final closing =
            after + 1 < end && bytes[after] == 0x2d && bytes[after + 1] == 0x2d;
        if (partStart != null) {
          // The line break before the delimiter belongs to it.
          var partEnd = lineStart;
          if (partEnd > partStart && bytes[partEnd - 1] == 0x0a) partEnd--;
          if (partEnd > partStart && bytes[partEnd - 1] == 0x0d) partEnd--;
          out.add((partStart, partEnd));
          if (out.length > limits.maxParts) return out;
        }
        if (closing) return out;
        // Transport padding to the end of the line.
        while (after < end && bytes[after] != 0x0a) {
          after++;
        }
        partStart = min(after + 1, end);
        lineStart = partStart;
        continue;
      }
      // On to the next line.
      final next = bytes.indexOf(0x0a, lineStart);
      if (next < 0 || next >= end) break;
      lineStart = next + 1;
    }
    // No closing delimiter: the last part runs to the end.
    if (partStart != null && partStart < end) out.add((partStart, end));
    return out;
  }

  /// After `--boundary` comes `--`, white space or the end of the line: a
  /// longer boundary of a part inside is another one.
  bool _endsDelimiter(int at, int end) =>
      at >= end ||
      (bytes[at] == 0x2d && at + 1 < end && bytes[at + 1] == 0x2d) ||
      bytes[at] == 0x20 ||
      bytes[at] == 0x09 ||
      bytes[at] == 0x0d ||
      bytes[at] == 0x0a;

  bool _startsWith(int at, int end, List<int> prefix) {
    if (at + prefix.length > end) return false;
    for (var i = 0; i < prefix.length; i++) {
      if (bytes[at + i] != prefix[i]) return false;
    }
    return true;
  }

  /// The body from [start] to [end] after its Content-Transfer-Encoding;
  /// with [limit] only its first [limit] bytes (and not more decoded than
  /// they need).
  Uint8List _decoded(MailHeaders headers, int start, int end, {int? limit}) {
    final encoding =
        headers.first('content-transfer-encoding')?.trim().toLowerCase() ?? '';
    if (limit != null) {
      // Base64 takes four bytes for three, quoted-printable up to three
      // for one, both with line breaks.
      final room = encoding == 'base64' || encoding == 'quoted-printable'
          ? limit * 4 + 64
          : limit;
      if (end - start > room) end = start + room;
    }
    final raw = Uint8List.sublistView(bytes, start, end);
    final decoded = switch (encoding) {
      'base64' => decodeBase64Lenient(raw),
      'quoted-printable' => decodeQuotedPrintable(raw),
      _ => raw,
    };
    return limit != null && decoded.length > limit
        ? Uint8List.sublistView(decoded, 0, limit)
        : decoded;
  }
}

const _signatures = {
  'application/pkcs7-signature',
  'application/x-pkcs7-signature',
  'application/pgp-signature',
};

/// The file name of a part: Content-Disposition, else Content-Type.
String? _fileName(Map<String, String> disposition, Map<String, String> type) {
  final name = disposition['filename'] ?? type['name'];
  if (name == null) return null;
  final cleaned = decodeWords(name)
      .replaceAll(r'\', '/')
      .split('/')
      .last
      .replaceAll(RegExp(r'[\x00-\x1f\x7f-\x9f"]'), '');
  final shown = withoutHiddenMarks(cleaned).trim();
  return shown.isEmpty ? null : shown;
}

String _safeName(String? name, String type, Uint8List bytes, int number) {
  if (name != null) {
    return name.length > 200 ? name.substring(name.length - 200) : name;
  }
  final mimeType = _mimeOf(type, null, bytes);
  final extension = switch (mimeType) {
    'message/rfc822' => 'eml',
    'text/calendar' => 'ics',
    'text/plain' => 'txt',
    'image/jpeg' => 'jpg',
    _ => mime.extensionFromMime(mimeType) ?? 'bin',
  };
  return 'anhang-$number.$extension';
}

/// A plausible media type: the part's, else from the name or the content.
String _mimeOf(String type, String? name, Uint8List bytes) {
  final valid = RegExp(
    r'^[a-z0-9][a-z0-9!#$&^_.+-]{0,62}/[a-z0-9][a-z0-9!#$&^_.+-]{0,126}$',
  );
  if (valid.hasMatch(type) && type != 'application/octet-stream') return type;
  final guess = mime.lookupMimeType(
    name ?? '',
    headerBytes: bytes.length > 64
        ? Uint8List.sublistView(bytes, 0, 64)
        : bytes,
  );
  return guess ?? 'application/octet-stream';
}

/// Joins the soft line breaks of `format=flowed` text (RFC 3676): a line
/// ending in a space goes on in the next one.
String unflow(String text, {bool deleteSpace = false}) {
  final out = StringBuffer();
  for (var line in text.replaceAll('\r\n', '\n').split('\n')) {
    // Space-stuffed lines.
    if (line.startsWith(' ')) line = line.substring(1);
    final soft = line.endsWith(' ') && line != '-- ';
    if (soft && deleteSpace) line = line.substring(0, line.length - 1);
    out.write(line);
    if (!soft) out.write('\n');
  }
  return out.toString();
}

// --- HTML ---------------------------------------------------------------------

const _blocks = {
  'p', 'div', 'tr', 'h1', 'h2', 'h3', 'h4', 'h5', 'h6', 'table', 'ul', 'ol', //
  'blockquote', 'section', 'article', 'header', 'footer', 'pre', 'hr',
  'address', 'dl', 'dt', 'dd', 'center', 'form', 'fieldset',
};

const _skipped = {'script', 'style', 'head', 'title', 'noscript', 'template'};

/// Readable text of an HTML body: no tags, scripts or styles; line breaks
/// for `<br>`, paragraphs and list items; entities decoded; a link's
/// address after its text. Linear in the length of [html].
String htmlToText(String html) {
  final out = StringBuffer();
  var i = 0;
  String? link;
  var linkText = StringBuffer();
  var inLink = false;
  var last = '\n';
  void write(String text) {
    if (text.isEmpty) return;
    out.write(text);
    if (inLink) linkText.write(text);
    last = text[text.length - 1];
  }

  void space() {
    if (last != ' ' && last != '\n') write(' ');
  }

  while (i < html.length) {
    final c = html.codeUnitAt(i);
    if (c == 0x3c) {
      // <!-- comment -->
      if (html.startsWith('<!--', i)) {
        final close = html.indexOf('-->', i + 4);
        i = close < 0 ? html.length : close + 3;
        continue;
      }
      final close = html.indexOf('>', i + 1);
      if (close < 0) break;
      // The attributes Famio reads are near the start: a tag of
      // megabytes is not searched as a whole.
      final tag = html.substring(i + 1, min(close, i + 1 + 4096));
      i = close + 1;
      final ending = tag.startsWith('/');
      final name = RegExp(
        r'^/?\s*([A-Za-z][A-Za-z0-9]{0,15})',
      ).firstMatch(tag)?[1]?.toLowerCase();
      if (name == null) continue;
      if (!ending && _skipped.contains(name)) {
        // Everything up to the end tag.
        final end = _endTag(html, name, i);
        if (end < 0) break;
        final after = html.indexOf('>', end);
        i = after < 0 ? html.length : after + 1;
        continue;
      }
      switch (name) {
        case 'br':
          write('\n');
        case 'li':
          if (!ending) write('\n• ');
        case 'td' || 'th':
          if (ending) write('  ');
        case 'img':
          final alt = RegExp(
            r'''alt\s*=\s*("[^"]*"|'[^']*')''',
            caseSensitive: false,
          ).firstMatch(tag)?[1];
          if (alt != null && alt.length > 2) {
            space();
            write(_entities(alt.substring(1, alt.length - 1)));
          }
        case 'a':
          if (ending) {
            if (link != null) {
              final shown = linkText.toString().trim();
              if (shown.isNotEmpty && shown != link && !shown.contains(link)) {
                write(' ($link)');
              }
            }
            link = null;
            inLink = false;
          } else {
            final href = RegExp(
              r'''href\s*=\s*("[^"]*"|'[^']*'|[^\s>]+)''',
              caseSensitive: false,
            ).firstMatch(tag)?[1];
            var target = href == null
                ? null
                : _entities(
                    href.replaceAll(RegExp(r'''^["']|["']$'''), ''),
                  ).trim();
            if (target != null &&
                !(target.startsWith('http://') ||
                    target.startsWith('https://'))) {
              target = null;
            }
            link = target != null && target.length <= 500 ? target : null;
            linkText = StringBuffer();
            inLink = true;
          }
        default:
          if (_blocks.contains(name)) write('\n\n');
      }
      continue;
    }
    // Text up to the next tag, its white space collapsed.
    var next = html.indexOf('<', i);
    if (next < 0) next = html.length;
    final text = html.substring(i, next).replaceAll(RegExp(r'\s+'), ' ');
    if (text == ' ') {
      space();
    } else if (text.isNotEmpty) {
      if (text.startsWith(' ')) space();
      write(_entities(text.trimLeft()));
    }
    i = next;
  }
  return out.toString();
}

/// Where `</name` begins from [from] on, in any case; -1 if nowhere.
int _endTag(String html, String name, int from) {
  for (
    var at = html.indexOf('</', from);
    at >= 0;
    at = html.indexOf('</', at + 2)
  ) {
    final end = at + 2 + name.length;
    if (end <= html.length &&
        html.substring(at + 2, end).toLowerCase() == name) {
      return at;
    }
  }
  return -1;
}

const _named = {
  'amp': '&', 'lt': '<', 'gt': '>', 'quot': '"', 'apos': "'", //
  'nbsp': ' ', 'auml': 'ä', 'ouml': 'ö', 'uuml': 'ü', 'Auml': 'Ä',
  'Ouml': 'Ö', 'Uuml': 'Ü', 'szlig': 'ß', 'euro': '€', 'copy': '©',
  'reg': '®', 'trade': '™', 'ndash': '–', 'mdash': '—', 'hellip': '…',
  'laquo': '«', 'raquo': '»', 'bdquo': '„', 'ldquo': '“', 'rdquo': '”',
  'lsquo': '‘', 'rsquo': '’', 'sbquo': '‚', 'eacute': 'é', 'egrave': 'è',
  'Eacute': 'É', 'agrave': 'à', 'aacute': 'á', 'iacute': 'í', 'oacute': 'ó',
  'uacute': 'ú', 'ntilde': 'ñ', 'Ntilde': 'Ñ', 'ccedil': 'ç', 'iexcl': '¡',
  'iquest': '¿', 'middot': '·', 'bull': '•', 'deg': '°', 'shy': '',
  'zwnj': '', 'zwj': '', 'thinsp': ' ', 'ensp': ' ', 'emsp': ' ',
  'para': '¶', 'sect': '§', 'times': '×', 'divide': '÷', 'frac12': '½',
  'ordm': 'º', 'ordf': 'ª', 'acirc': 'â', 'ecirc': 'ê', 'ocirc': 'ô',
};

/// Decodes `&amp;`, `&#228;` and `&#xE4;`; unknown entities stay.
String _entities(String text) {
  if (!text.contains('&')) return text;
  return text.replaceAllMapped(
    RegExp(r'&(#[xX]?[0-9A-Fa-f]{1,7}|[A-Za-z][A-Za-z0-9]{1,10});'),
    (m) {
      final name = m[1]!;
      if (name.startsWith('#')) {
        final hex = name.length > 1 && (name[1] == 'x' || name[1] == 'X');
        final code = int.tryParse(
          name.substring(hex ? 2 : 1),
          radix: hex ? 16 : 10,
        );
        if (code == null ||
            code == 0 ||
            code > 0x10ffff ||
            (code >= 0xd800 && code <= 0xdfff)) {
          return '�';
        }
        return String.fromCharCode(code);
      }
      return _named[name] ?? m[0]!;
    },
  );
}

/// Line breaks unified, trailing space and control characters removed,
/// at most one empty line in a row.
///
/// Linear in the length of [text]: no pattern that is tried again from
/// every space of a long run of them (#626).
String _tidy(String text) {
  final lines = text
      .replaceAll('\r\n', '\n')
      .replaceAll('\r', '\n')
      .replaceAll(RegExp(r'[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]'), '')
      .split('\n');
  final out = StringBuffer();
  var empty = 0;
  for (var line in lines) {
    var end = line.length;
    while (end > 0) {
      final c = line.codeUnitAt(end - 1);
      if (c != 0x20 && c != 0x09 && c != 0xa0) break;
      end--;
    }
    if (end < line.length) line = line.substring(0, end);
    if (line.trim().isEmpty) {
      empty++;
      continue;
    }
    if (out.isNotEmpty) out.write(empty > 0 ? '\n\n' : '\n');
    empty = 0;
    // Converted HTML leaves a space of its markup at the start of a line.
    out.write(
      line.startsWith(' ') && !line.startsWith('    ') ? line.trimLeft() : line,
    );
  }
  return out.toString();
}
