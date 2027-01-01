import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:shelf/shelf.dart';

/// Set on requests that arrived on Famio's own HTTPS port (see [overTls]).
/// The scheme of a request cannot tell: dart:io takes it from an
/// `X-Forwarded-Proto` header when there is one, whoever sent it.
const tlsConnectionKey = 'famio.tls';

/// [handler] for a listener with TLS: its requests are encrypted.
Handler overTls(Handler handler) =>
    (request) => handler(request.change(context: {tlsConnectionKey: true}));

/// Determines the client address, honouring `X-Forwarded-For` only when the
/// server runs behind a trusted reverse proxy (e.g. Nginx Proxy Manager).
class ClientAddress {
  const ClientAddress({
    required this.trustProxy,
    this.proxies = const [],
    this.onIgnored,
  });

  final bool trustProxy;

  /// The proxies whose forwarded headers count (`FAMIO_TRUSTED_PROXIES`).
  /// Empty: [nearby], i.e. this computer and Docker's networks. A proxy
  /// elsewhere in the home network has to be named: otherwise anyone there
  /// who reaches the port could claim any address or HTTPS (#608).
  final List<AddressRange> proxies;

  /// Where a proxy counts without being named: this computer and the
  /// networks Docker hands out (172.16.0.0/12, also Home Assistant's add-on
  /// network). Home networks practically never use these.
  static final nearby = [
    for (final range in ['127.0.0.0/8', '::1', '172.16.0.0/12'])
      AddressRange.tryParse(range)!,
  ];

  /// Told about forwarded headers from a peer that is no trusted proxy
  /// (they are ignored), for a hint in the log.
  final void Function(String peer)? onIgnored;

  /// Whether [request] came through a trusted reverse proxy, so its
  /// `X-Forwarded-*` headers count. Requests without a peer (only within
  /// the process, never over the network) do not.
  bool viaProxy(Request request) {
    if (!trustProxy) return false;
    final peer = _peer(request);
    if (peer == null) return false;
    final trusted = (proxies.isEmpty ? nearby : proxies).any(
      (r) => r.contains(peer),
    );
    if (!trusted && _forwards(request)) onIgnored?.call(peer.address);
    return trusted;
  }

  /// Whether a proxy in front of Famio says the client connected with
  /// HTTPS (`X-Forwarded-Proto: https`). With [trustProxy] only the
  /// [viaProxy] ones count; without it only a [nearby] one (Home Assistant
  /// with the Nginx Proxy Manager add-on), never another machine: what it
  /// claims proves nothing (#608).
  bool forwardedHttps(Request request) {
    if (request.headers['x-forwarded-proto']?.toLowerCase() != 'https') {
      return false;
    }
    if (trustProxy) return viaProxy(request);
    final peer = _peer(request);
    if (peer == null) return false;
    if (nearby.any((r) => r.contains(peer))) return true;
    onIgnored?.call(peer.address);
    return false;
  }

  /// Behind the proxy, the address is the *last* `X-Forwarded-For` entry:
  /// the proxy appends the peer it saw, while everything before it comes
  /// from the client and may be made up. `X-Real-IP` is only a fallback,
  /// as some proxies pass a client's own value through unchanged.
  String of(Request request) {
    if (viaProxy(request)) {
      final hops = [
        for (final hop
            in request.headers['x-forwarded-for']?.split(',') ??
                const <String>[])
          if (hop.trim().isNotEmpty) hop.trim(),
      ];
      if (hops.isNotEmpty) return hops.last;
      final real = request.headers['x-real-ip']?.trim();
      if (real != null && real.isNotEmpty) return real;
    }
    return _peer(request)?.address ?? 'unknown';
  }

  /// True for requests from the local network that did not pass a proxy.
  bool isLocalDirect(Request request) {
    if (_forwards(request)) return false;
    final peer = _peer(request);
    return peer != null && isPrivate(peer);
  }

  static bool _forwards(Request request) =>
      request.headers.containsKey('x-forwarded-for') ||
      request.headers.containsKey('x-forwarded-proto') ||
      request.headers.containsKey('x-real-ip') ||
      request.headers.containsKey('forwarded');

  static InternetAddress? _peer(Request request) =>
      (request.context['shelf.io.connection_info'] as HttpConnectionInfo?)
          ?.remoteAddress;

  static bool isPrivate(InternetAddress a) {
    if (a.isLoopback || a.isLinkLocal) return true;
    final b = a.rawAddress;
    if (a.type == InternetAddressType.IPv4) {
      return b[0] == 10 ||
          (b[0] == 172 && b[1] >= 16 && b[1] <= 31) ||
          (b[0] == 192 && b[1] == 168) ||
          (b[0] == 100 && b[1] >= 64 && b[1] <= 127); // CGNAT, e.g. Tailscale
    }
    // IPv6 unique local (fc00::/7) and IPv4-mapped private addresses.
    if ((b[0] & 0xfe) == 0xfc) return true;
    final mapped =
        b.sublist(0, 12).every((x) => x == 0) ||
        (b.sublist(0, 10).every((x) => x == 0) &&
            b[10] == 0xff &&
            b[11] == 0xff);
    return mapped && isPrivate(InternetAddress.fromRawAddress(b.sublist(12)));
  }
}

/// One address or a network in CIDR notation (`192.168.10.50`,
/// `172.16.0.0/12`, `fd00::/8`), as in `FAMIO_TRUSTED_PROXIES`.
class AddressRange {
  AddressRange._(this._bytes, this.prefix);

  final List<int> _bytes;

  /// The number of leading bits that must match.
  final int prefix;

  /// The range, or null if [text] is none.
  static AddressRange? tryParse(String text) {
    final parts = text.trim().split('/');
    if (parts.length > 2) return null;
    final address = InternetAddress.tryParse(parts.first);
    if (address == null) return null;
    var bytes = address.rawAddress;
    final bits = bytes.length * 8;
    var prefix = parts.length == 2 ? int.tryParse(parts[1]) : bits;
    if (prefix == null || prefix < 0 || prefix > bits) return null;
    // `::ffff:192.168.10.50` is the IPv4 address as a dual-stack socket
    // shows it: kept as IPv4, so it matches both forms.
    if (bytes.length == 16 && _mapped(bytes) && prefix >= 96) {
      bytes = bytes.sublist(12);
      prefix -= 96;
    }
    return AddressRange._(bytes, prefix);
  }

  /// The ranges in a list separated by commas or spaces, and the entries
  /// that are none.
  static (List<AddressRange>, List<String>) parseList(String? text) {
    final ranges = <AddressRange>[];
    final invalid = <String>[];
    for (final entry in (text ?? '').split(RegExp(r'[,\s]+'))) {
      if (entry.isEmpty) continue;
      switch (tryParse(entry)) {
        case final range?:
          ranges.add(range);
        case null:
          invalid.add(entry);
      }
    }
    return (ranges, invalid);
  }

  bool contains(InternetAddress address) {
    var b = address.rawAddress;
    // An IPv4 peer on a dual-stack socket arrives as ::ffff:a.b.c.d.
    if (b.length == 16 && _bytes.length == 4 && _mapped(b)) {
      b = b.sublist(12);
    }
    if (b.length != _bytes.length) return false;
    for (var bit = 0; bit < prefix; bit += 8) {
      final left = prefix - bit;
      final mask = left >= 8 ? 0xff : (0xff << (8 - left)) & 0xff;
      if ((b[bit ~/ 8] & mask) != (_bytes[bit ~/ 8] & mask)) return false;
    }
    return true;
  }

  static bool _mapped(List<int> b) =>
      b.sublist(0, 10).every((x) => x == 0) && b[10] == 0xff && b[11] == 0xff;

  @override
  String toString() {
    final address = InternetAddress.fromRawAddress(Uint8List.fromList(_bytes));
    return prefix == _bytes.length * 8
        ? address.address
        : '${address.address}/$prefix';
  }
}

/// Slows down password guessing with doubling waits (max 1 hour) after
/// repeated failures, counted three ways:
///
/// * per address and username ([freeAttempts]) – someone mistyping,
/// * per address over all usernames ([addressAttempts]) – trying many
///   accounts ("password spraying"),
/// * per username over all addresses ([accountAttempts]) – guessing one
///   account from many machines.
///
/// The last two counts would let others lock a member out: whoever knows
/// the username, and whoever shares the address (a household seen from
/// outside, #719). An account is therefore exempt from them at addresses it
/// signed in from successfully within [trustFor]; the first one still
/// applies there.
class LoginThrottle {
  LoginThrottle({
    this.freeAttempts = 5,
    this.addressAttempts = 20,
    this.accountAttempts = 20,
    this.trustFor = const Duration(days: 30),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final int freeAttempts;
  final int addressAttempts;
  final int accountAttempts;
  final Duration trustFor;
  final DateTime Function() _clock;
  final _failures = <String, _Failures>{};

  /// Attempts still being checked, per key (see [attempt]).
  final _checking = <String, int>{};
  var _checked = Completer<void>();

  /// Last successful login per address and username.
  final _trusted = <String, DateTime>{};

  /// Digests of wrong credentials and when they were counted, see
  /// [failedOnce].
  final _refused = <String, DateTime>{};

  /// How long the same wrong credentials count only once.
  static const countOnceFor = Duration(hours: 24);

  static const _maxBlock = Duration(hours: 1);

  /// Failures are forgotten this long after the last one.
  static const _forgetAfter = Duration(hours: 1);

  /// Bound on remembered keys; blocked ones are never dropped.
  static const _maxEntries = 10000;

  /// How often what is forgotten is also taken out of memory.
  static const _sweepEvery = Duration(minutes: 10);
  DateTime? _swept;

  /// How much is kept in memory, for the tests. The keys are digests of a
  /// fixed size, never what somebody typed (#730).
  int get remembered => _failures.length + _trusted.length + _refused.length;
  int get rememberedChars => [
    ..._failures.keys,
    ..._trusted.keys,
    ..._refused.keys,
  ].fold(0, (sum, key) => sum + key.length);

  /// Remaining block time, or null if a login may be attempted.
  Duration? blockedFor(String address, String username) {
    final now = _clock();
    Duration? longest;
    final trusted = _isTrusted(address, username, now);
    for (final key in _keys(address, username).take(trusted ? 1 : 3)) {
      final until = _failures[key]?.blockedUntil;
      if (until == null || !until.isAfter(now)) continue;
      final left = until.difference(now);
      if (longest == null || left > longest) longest = left;
    }
    return longest;
  }

  /// Runs [check], which takes its time (a password hash), as one attempt:
  /// what it returns, or null for a wrong password or code. It holds its
  /// place among the free attempts from the start, so many at once get no
  /// further than the same ones after each other (#478): those beyond wait
  /// for the ones being checked and are refused if these fail. Throws
  /// [TooManyAttempts] while blocked. An error of [check] counts as neither.
  Future<T?> attempt<T extends Object>(
    String address,
    String username,
    Future<T?> Function() check, {
    bool forgive = true,
  }) async {
    final keys = _keys(address, username);
    while (true) {
      if (blockedFor(address, username) case final wait?) {
        throw TooManyAttempts(wait);
      }
      if (_hasRoom(address, username)) break;
      await _checked.future;
    }
    for (final key in keys) {
      _checking[key] = (_checking[key] ?? 0) + 1;
    }
    final T? result;
    try {
      result = await check();
      if (result == null) {
        failed(address, username);
      } else if (forgive) {
        succeeded(address, username);
      }
    } finally {
      for (final key in keys) {
        final left = _checking[key]! - 1;
        left == 0 ? _checking.remove(key) : _checking[key] = left;
      }
      final done = _checked;
      _checked = Completer();
      done.complete();
    }
    return result;
  }

  /// Whether another attempt may start now: were all being checked to fail,
  /// it would still be a free one. After a block one at a time.
  bool _hasRoom(String address, String username) {
    final now = _clock();
    final keys = _keys(address, username);
    final trusted = _isTrusted(address, username, now);
    for (var i = 0; i < (trusted ? 1 : keys.length); i++) {
      final checking = _checking[keys[i]] ?? 0;
      if (checking > 0 && _count(keys[i], now) + checking >= _limits[i]) {
        return false;
      }
    }
    return true;
  }

  List<int> get _limits => [freeAttempts, addressAttempts, accountAttempts];

  /// Failures of [key] not forgotten yet.
  int _count(String key, DateTime now) {
    final f = _failures[key];
    return f == null || _forgotten(f, now) ? 0 : f.count;
  }

  static bool _blocked(_Failures f, DateTime now) =>
      f.blockedUntil?.isAfter(now) ?? false;

  static bool _forgotten(_Failures f, DateTime now) =>
      now.difference(f.last) > _forgetAfter && !_blocked(f, now);

  /// Takes out what no longer counts, now and then.
  void _sweep(DateTime now) {
    final last = _swept;
    if (last != null && now.difference(last).abs() < _sweepEvery) return;
    _swept = now;
    _failures.removeWhere((_, f) => _forgotten(f, now));
    _trusted.removeWhere((_, at) => now.difference(at) > trustFor);
    _refused.removeWhere((_, at) => now.difference(at) >= countOnceFor);
  }

  void failed(String address, String username) {
    final now = _clock();
    final keys = _keys(address, username);
    final limits = _limits;
    for (var i = 0; i < keys.length; i++) {
      final count = _count(keys[i], now) + 1;
      DateTime? until;
      if (count >= limits[i]) {
        final seconds = min(
          30 * pow(2, min(count - limits[i], 12)).toInt(),
          _maxBlock.inSeconds,
        );
        until = now.add(Duration(seconds: seconds));
      }
      _failures[keys[i]] = _Failures(count, until, now);
    }
    _sweep(now);
    if (_failures.length > _maxEntries) _prune(now);
  }

  /// [failed] for a program that asks again and again with what it was once
  /// given, a calendar app say: the same [credential] for [username] counts
  /// once in [countOnceFor]. Trying others counts every time (#719).
  void failedOnce(String address, String username, String credential) {
    final now = _clock();
    final key = _digest(
      jsonEncode([username.trim().toLowerCase(), credential]),
    );
    final counted = _refused[key];
    if (counted != null && now.difference(counted) < countOnceFor) return;
    _refused
      ..remove(key) // The newest last.
      ..[key] = now;
    _keepNewest(_refused);
    failed(address, username);
  }

  static String _digest(String text) =>
      base64.encode(sha256.convert(utf8.encode(text)).bytes);

  /// A successful login forgives this address's mistakes with this
  /// account (not the counts over all accounts or addresses).
  void succeeded(String address, String username) {
    final key = _keys(address, username).first;
    _failures.remove(key);
    final now = _clock();
    _trusted
      ..remove(key) // The newest last.
      ..[key] = now;
    _sweep(now);
    _keepNewest(_trusted);
  }

  /// At most [_maxEntries] of [entries], which are in the order they came.
  static void _keepNewest(Map<String, DateTime> entries) {
    if (entries.length <= _maxEntries) return;
    entries.keys
        .take(entries.length - _maxEntries)
        .toList()
        .forEach(entries.remove);
  }

  bool _isTrusted(String address, String username, DateTime now) {
    final at = _trusted[_keys(address, username).first];
    return at != null && now.difference(at) <= trustFor;
  }

  /// Drops forgotten entries, then the oldest unblocked ones – never an
  /// active block, so flooding with made-up names cannot lift one. Some more
  /// than needed, so this is not due again with the next failure.
  void _prune(DateTime now) {
    _failures.removeWhere((_, f) => _forgotten(f, now));
    const keep = _maxEntries * 9 ~/ 10;
    if (_failures.length <= keep) return;
    final unblocked =
        _failures.entries.where((e) => !_blocked(e.value, now)).toList()
          ..sort((a, b) => a.value.last.compareTo(b.value.last));
    for (final e in unblocked.take(_failures.length - keep)) {
      _failures.remove(e.key);
    }
  }

  /// Per address and username, per address, per username (see the class).
  static List<String> _keys(String address, String username) {
    final name = username.trim().toLowerCase();
    return [
      _digest(jsonEncode([address, name])),
      _digest('address|$address'),
      _digest('account|$name'),
    ];
  }
}

/// [LoginThrottle.attempt] refused: blocked for [wait].
class TooManyAttempts implements Exception {
  const TooManyAttempts(this.wait);

  final Duration wait;
}

class _Failures {
  _Failures(this.count, this.blockedUntil, this.last);

  final int count;
  final DateTime? blockedUntil;
  final DateTime last;
}

/// One-time code for creating the first account through a proxy.
String newSetupCode() {
  const alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789'; // no 0/O, 1/I
  final random = Random.secure();
  return List.generate(
    8,
    (_) => alphabet[random.nextInt(alphabet.length)],
  ).join();
}

/// Characters that break a line or reorder text: control characters, the
/// Unicode line and paragraph separators and the bidirectional overrides.
final _unsafeText = RegExp(
  r'[\u0000-\u001F\u007F-\u009F\u2028\u2029\u202A-\u202E\u2066-\u2069'
  r'\u200B\u200E\u200F\u061C\u2060\uFEFF]',
);

/// Marks nobody sees that turn text around or hide in it: the
/// bidirectional embeddings, overrides, isolates and marks (U+202A–U+202E,
/// U+2066–U+2069, U+200E/U+200F, U+061C) and the invisible spaces
/// (U+200B, U+2060, U+FEFF). Joiners (U+200C/U+200D) stay: emoji and some
/// scripts need them. In names of files and subjects of mails
/// `rechnung\u202Efdp.exe` would read as "rechnungexe.pdf" (#626).
final _hiddenMarks = RegExp(
  r'[\u202A-\u202E\u2066-\u2069\u200E\u200F\u061C\u200B\u2060\uFEFF]',
);

/// [text] without [_hiddenMarks].
String withoutHiddenMarks(String text) => text.replaceAll(_hiddenMarks, '');

/// [text] on one line: a name from a device must not start a new line in
/// the log, nor turn text around (#615).
String oneLine(String text) =>
    text.replaceAll(_unsafeText, ' ').replaceAll(RegExp(r'\s+'), ' ').trim();

/// [text] without any of [characters] at its end. A pattern for that
/// (`/+$`) starts anew at each of them, which takes very long with many.
String trimEnd(String text, String characters) {
  var end = text.length;
  while (end > 0 && characters.contains(text[end - 1])) {
    end--;
  }
  return text.substring(0, end);
}

/// A device name as the client sent it, ready to keep and show: on one
/// line ([oneLine]), at most [maxDeviceName] characters, null when empty or
/// no text.
String? cleanDeviceName(Object? value) {
  if (value is! String) return null;
  final text = oneLine(value);
  if (text.isEmpty) return null;
  return text.length <= maxDeviceName
      ? text
      : text.substring(0, maxDeviceName).trimRight();
}

/// The longest device name Famio keeps.
const maxDeviceName = 80;
