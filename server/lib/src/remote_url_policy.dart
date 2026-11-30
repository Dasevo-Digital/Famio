import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

import 'api_exception.dart';
import 'i18n.dart';

/// Resolves a host name; [InternetAddress.lookup] outside of tests.
typedef HostLookup = Future<List<InternetAddress>> Function(String host);

/// Validates destinations fetched by the server on a member's behalf.
///
/// Calendar URLs otherwise let an authenticated member probe services in the
/// server's home or container network. Private targets are an explicit
/// deployment opt-in for installations that really host a calendar locally.
///
/// [check] says early and in words what is wrong with an address. Where the
/// server then connects, [client] decides again: it resolves the name once
/// per connection, checks every address and connects to exactly those, so a
/// name that points somewhere else a moment later does not lead elsewhere.
class RemoteUrlPolicy {
  const RemoteUrlPolicy({
    this.allowPrivateNetwork = false,
    this.lookup = InternetAddress.lookup,
  });

  final bool allowPrivateNetwork;

  /// Tests answer without the network, so a disturbed resolver cannot make
  /// them hang.
  final HostLookup lookup;

  /// At most this long for the name server.
  static const lookupTimeout = Duration(seconds: 10);

  /// At most this long for a connection, its TLS handshake included.
  static const connectTimeout = Duration(seconds: 20);

  /// [ApiException.code] when a name could not be resolved: the request
  /// may work later (a disturbed name server), the address is not unsafe.
  static const notFound = 'remote_host_not_found';

  Future<void> check(Uri uri) async {
    if ((!(uri.isScheme('https') ||
            allowPrivateNetwork && uri.isScheme('http'))) ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      throw ApiException.badRequest(
        'unsafe_remote_url',
        t(
          'Externe Ziele brauchen eine HTTPS-Adresse ohne Zugangsdaten in der Adresse.',
        ),
      );
    }
    if (allowPrivateNetwork) return;
    await _publicAddresses(uri.host);
  }

  /// An HTTP client that only connects to addresses [check] accepts.
  ///
  /// Without [allowPrivateNetwork], every new connection resolves the name
  /// with [lookup], refuses it when any of its addresses is not public and
  /// connects to one of exactly these addresses; TLS still checks the
  /// certificate against the name. A proxy set up in the environment
  /// (`https_proxy`) connects on its own, as before.
  http.Client client() {
    if (allowPrivateNetwork) return http.Client();
    return IOClient(
      HttpClient()
        ..connectionTimeout = connectTimeout
        ..connectionFactory = _connect,
    );
  }

  Future<ConnectionTask<Socket>> _connect(
    Uri uri,
    String? proxyHost,
    int? proxyPort,
  ) async {
    if (proxyHost != null && proxyPort != null) {
      return Socket.startConnect(proxyHost, proxyPort);
    }
    return connectToAddresses(uri, await _publicAddresses(uri.host));
  }

  /// The addresses of [host]; throws if one of them is not public.
  Future<List<InternetAddress>> _publicAddresses(String host) async {
    var name = host.toLowerCase();
    while (name.endsWith('.')) {
      name = name.substring(0, name.length - 1);
    }
    if (name == 'localhost' || name.endsWith('.localhost')) _blocked(host);
    final literal = InternetAddress.tryParse(name);
    final List<InternetAddress> addresses;
    if (literal != null) {
      addresses = [literal];
    } else {
      try {
        addresses = await lookup(host).timeout(lookupTimeout);
      } on SocketException {
        _notFound(host);
      } on TimeoutException {
        _notFound(host);
      }
    }
    if (addresses.isEmpty) _notFound(host);
    if (!addresses.every(isPublic)) _blocked(host);
    return addresses;
  }

  /// Whether [a] is an address on the internet. Not: this network
  /// (0.0.0.0/8), loopback, link-local, private and shared (CGNAT)
  /// networks, IETF protocol and benchmark ranges, multicast, reserved and
  /// broadcast addresses; IPv6 unspecified, loopback, unique local,
  /// link-local, site-local, multicast, discard, Teredo and local NAT64.
  /// IPv6 forms that carry an IPv4 address (mapped, compatible, NAT64,
  /// 6to4) count as that IPv4 address, in every way of writing them.
  static bool isPublic(InternetAddress a) {
    final b = a.rawAddress;
    if (a.type == InternetAddressType.IPv4) return _publicV4(b);
    if (a.type != InternetAddressType.IPv6 || b.length != 16) return false;
    bool zeros(int from, int to) => b.sublist(from, to).every((x) => x == 0);
    // ::/96 (unspecified, loopback, IPv4-compatible) and ::ffff:0:0/96.
    if (zeros(0, 10) &&
        ((b[10] == 0 && b[11] == 0) || (b[10] == 0xff && b[11] == 0xff))) {
      return _publicV4(b.sublist(12));
    }
    // NAT64 (64:ff9b::/96) reaches the IPv4 address in its last bytes;
    // the local-use prefix 64:ff9b:1::/48 stays in the operator's network.
    if (b[0] == 0x00 && b[1] == 0x64 && b[2] == 0xff && b[3] == 0x9b) {
      if (zeros(4, 12)) return _publicV4(b.sublist(12));
      if (b[4] == 0x00 && b[5] == 0x01) return false;
    }
    // 6to4 (2002::/16): the IPv4 address follows the prefix.
    if (b[0] == 0x20 && b[1] == 0x02) return _publicV4(b.sublist(2, 6));
    // Teredo (2001::/32) tunnels to an address nobody here can check.
    if (b[0] == 0x20 && b[1] == 0x01 && b[2] == 0 && b[3] == 0) return false;
    // Discard-only (100::/64).
    if (b[0] == 0x01 && b[1] == 0 && zeros(2, 8)) return false;
    if ((b[0] & 0xfe) == 0xfc) return false; // fc00::/7, unique local
    if (b[0] == 0xfe && (b[1] & 0x80) == 0x80) return false; // fe80::/9
    if (b[0] == 0xff) return false; // multicast
    return true;
  }

  static bool _publicV4(List<int> b) {
    final (x, y, z) = (b[0], b[1], b[2]);
    return !(x == 0 || // this network
        x == 10 ||
        x == 127 ||
        (x == 100 && y >= 64 && y <= 127) || // shared (CGNAT), Tailscale
        (x == 169 && y == 254) ||
        (x == 172 && y >= 16 && y <= 31) ||
        (x == 192 && y == 0 && z == 0) || // IETF protocol assignments
        (x == 192 && y == 168) ||
        (x == 198 && (y == 18 || y == 19)) || // benchmarking
        x >= 224); // multicast, reserved, broadcast
  }

  Never _blocked(String host) => throw ApiException.badRequest(
    'unsafe_remote_url',
    t(
      'Die Adresse {host} zeigt in ein privates Netzwerk. Lokale Ziele müssen vom Server ausdrücklich freigegeben werden.',
      {'host': host},
    ),
  );

  Never _notFound(String host) => throw ApiException(
    502,
    notFound,
    t('Die Adresse {host} wurde nicht gefunden.', {'host': host}),
  );
}

/// Starts a TCP connection for `http`; [Socket.startConnect] outside of
/// tests.
typedef StartConnect =
    Future<ConnectionTask<Socket>> Function(InternetAddress address, int port);

/// Starts a TCP connection that TLS then runs on (`https`);
/// [RawSocket.startConnect] outside of tests.
typedef StartRawConnect =
    Future<ConnectionTask<RawSocket>> Function(
      InternetAddress address,
      int port,
    );

/// How long an address may stay silent before the next one is tried as
/// well, as the SDK does for the names it resolves itself (RFC 8305).
const connectionStagger = Duration(milliseconds: 250);

/// Opens a connection for [uri] to the first of [addresses] that answers,
/// for `https` with TLS for the name of [uri] (certificate check and SNI).
///
/// Only [addresses] are used, in their order. The next one starts when the
/// attempt before it fails or has not answered after [stagger]; the first
/// TCP connection wins and every other attempt is cancelled, so an address
/// that never answers (a broken IPv6 route) does not use up the time for
/// the connection. TLS runs on the winner only. When all fail, the first
/// failure is thrown. Cancelling the returned task stops every attempt.
///
/// Cancelling also ends a TLS handshake the other side never answers and
/// closes its connection (#613); [HttpClient] cancels the task when its
/// `connectionTimeout` runs out. For that the handshake runs on a
/// [RawSocket] kept here, opened by [startRawConnect]: once
/// [SecureSocket.secure] has taken a [Socket] over, nothing closes the
/// connection before the handshake ends. [startConnect] opens the
/// connections for `http`.
///
/// [context]: trusted certificates other than the system's (tests).
Future<ConnectionTask<Socket>> connectToAddresses(
  Uri uri,
  List<InternetAddress> addresses, {
  SecurityContext? context,
  Duration stagger = connectionStagger,
  StartConnect startConnect = Socket.startConnect,
  StartRawConnect startRawConnect = RawSocket.startConnect,
}) async {
  if (!uri.isScheme('https')) {
    final race = _FirstConnection<Socket>(
      addresses,
      uri.port,
      stagger,
      startConnect,
      (socket) => socket.destroy(),
    );
    return ConnectionTask.fromSocket(race.socket(), race.cancel);
  }
  final port = uri.port;
  final race = _FirstConnection<RawSocket>(
    addresses,
    port,
    stagger,
    startRawConnect,
    (socket) => socket.close().ignore(),
  );
  var cancelled = false;
  var delivered = false;
  Completer<RawSecureSocket>? handshake;
  SocketException stopped() =>
      SocketException('Connection cancelled', port: port);

  Future<Socket> connect() async {
    final raw = await race.socket();
    if (cancelled) {
      raw.close().ignore();
      throw stopped();
    }
    final done = handshake = Completer<RawSecureSocket>();
    Future.sync(
      () => RawSecureSocket.secure(raw, host: uri.host, context: context),
    ).then(
      (secure) {
        // Cancelled meanwhile: nobody takes it any more.
        if (done.isCompleted) {
          secure.close().ignore();
        } else {
          done.complete(secure);
        }
      },
      onError: (Object error, StackTrace stackTrace) {
        raw.close().ignore();
        if (!done.isCompleted) done.completeError(error, stackTrace);
      },
    );
    final secure = await done.future;
    if (cancelled) {
      secure.close().ignore();
      throw stopped();
    }
    delivered = true;
    return _TlsSocket(secure);
  }

  return ConnectionTask.fromSocket(connect(), () {
    // A connection handed out is the caller's, as with the SDK's tasks.
    if (cancelled || delivered) return;
    cancelled = true;
    // Stops the attempts and closes the connection that won, also while
    // TLS is being negotiated on it. The handshake itself does not end
    // when its connection is closed, so the task ends here.
    race.cancel();
    final done = handshake;
    if (done != null && !done.isCompleted) done.completeError(stopped());
  });
}

/// The race of [connectToAddresses]: the first of [_addresses] that
/// answers wins, every other attempt is cancelled or closed.
class _FirstConnection<S extends Object> {
  _FirstConnection(
    this._addresses,
    this._port,
    this._stagger,
    this._start,
    this._close,
  ) {
    // Cancelling after [socket] gave up (no address) completes [_won] with
    // nobody waiting; that must not surface as an uncaught error.
    _won.future.ignore();
  }

  final List<InternetAddress> _addresses;
  final int _port;
  final Duration _stagger;
  final Future<ConnectionTask<S>> Function(InternetAddress address, int port)
  _start;
  final void Function(S socket) _close;

  final _won = Completer<S>();
  final _pending = <ConnectionTask<S>>{};
  var _next = 0;
  var _running = 0;
  var _cancelled = false;
  Timer? _timer;
  (Object, StackTrace)? _failure;
  S? _open;

  bool get _over => _cancelled || _won.isCompleted;

  void _stopAttempts() {
    _timer?.cancel();
    for (final task in _pending.toList()) {
      task.cancel();
    }
    _pending.clear();
  }

  void _failed(Object error, StackTrace trace) {
    _running--;
    _failure ??= (error, trace);
    if (_over) return;
    if (_next < _addresses.length) {
      _startNext();
    } else if (_running == 0) {
      _won.completeError(_failure!.$1, _failure!.$2);
    }
  }

  void _attempt(ConnectionTask<S> task) {
    if (_over) {
      // Not needed any more.
      _running--;
      task.cancel();
      task.socket.then(_close, onError: (_) {});
      return;
    }
    _pending.add(task);
    task.socket.then(
      (socket) {
        _pending.remove(task);
        _running--;
        if (_over) {
          _close(socket);
          return;
        }
        _open = socket;
        _stopAttempts();
        _won.complete(socket);
      },
      onError: (Object e, StackTrace s) {
        _pending.remove(task);
        _failed(e, s);
      },
    );
  }

  void _startNext() {
    _timer?.cancel();
    if (_over || _next >= _addresses.length) return;
    final address = _addresses[_next++];
    _running++;
    if (_next < _addresses.length) _timer = Timer(_stagger, _startNext);
    Future.sync(() => _start(address, _port)).then(_attempt, onError: _failed);
  }

  /// The connection that won.
  Future<S> socket() async {
    if (_addresses.isEmpty) {
      throw SocketException('No address to connect to', port: _port);
    }
    _startNext();
    final socket = await _won.future;
    if (_cancelled) {
      _close(socket);
      throw SocketException('Connection cancelled', port: _port);
    }
    return socket;
  }

  /// Stops every attempt and closes the connection that won.
  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    _stopAttempts();
    final open = _open;
    if (open != null) _close(open);
    if (!_won.isCompleted) {
      _won.completeError(SocketException('Connection cancelled', port: _port));
    }
  }
}

/// A [SecureSocket] on a [RawSecureSocket] whose handshake
/// [connectToAddresses] ran itself: the SDK makes these only for the
/// handshakes it runs. As the SDK's own socket, it hands data on as it
/// comes, reads only while somebody listens and writes no faster than the
/// connection takes it.
class _TlsSocket extends Stream<Uint8List> implements SecureSocket {
  _TlsSocket(RawSecureSocket raw) : _raw = raw {
    _controller
      ..onListen = _listenersChanged
      ..onCancel = _listenersChanged
      ..onPause = _pausedChanged
      ..onResume = _pausedChanged;
    _consumer = _TlsWriter(this);
    _sink = IOSink(_consumer);
    // Read events wait for a listener, write events for pending data.
    raw.readEventsEnabled = false;
    raw.writeEventsEnabled = false;
  }

  /// Null once destroyed.
  RawSecureSocket? _raw;
  final _controller = StreamController<Uint8List>(sync: true);
  var _controllerClosed = false;
  late final _TlsWriter _consumer;
  late final IOSink _sink;
  StreamSubscription<RawSocketEvent>? _events;

  RawSecureSocket get _live => _raw ?? (throw const SocketException.closed());

  @override
  StreamSubscription<Uint8List> listen(
    void Function(Uint8List event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => _controller.stream.listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );

  @override
  Encoding get encoding => _sink.encoding;

  @override
  set encoding(Encoding value) => _sink.encoding = value;

  @override
  void write(Object? object) => _sink.write(object);

  @override
  void writeln([Object? object = '']) => _sink.writeln(object);

  @override
  void writeCharCode(int charCode) => _sink.writeCharCode(charCode);

  @override
  void writeAll(Iterable<Object?> objects, [String separator = '']) =>
      _sink.writeAll(objects, separator);

  @override
  void add(List<int> data) => _sink.add(data);

  @override
  void addError(Object error, [StackTrace? stackTrace]) =>
      throw UnsupportedError('Cannot send errors on sockets');

  @override
  Future<void> addStream(Stream<List<int>> stream) => _sink.addStream(stream);

  @override
  Future<void> flush() => _sink.flush();

  @override
  Future<void> close() => _sink.close();

  @override
  Future<void> get done => _sink.done;

  @override
  void destroy() {
    final raw = _raw;
    if (raw == null) return;
    _consumer.stop();
    _raw = null;
    raw.close().ignore();
    _controllerClosed = true;
    _controller.close().ignore();
  }

  @override
  bool setOption(SocketOption option, bool enabled) =>
      _live.setOption(option, enabled);

  @override
  Uint8List getRawOption(RawSocketOption option) => _live.getRawOption(option);

  @override
  void setRawOption(RawSocketOption option) => _live.setRawOption(option);

  @override
  int get port => _live.port;

  @override
  InternetAddress get address => _live.address;

  @override
  int get remotePort => _live.remotePort;

  @override
  InternetAddress get remoteAddress => _live.remoteAddress;

  @override
  X509Certificate? get peerCertificate => _live.peerCertificate;

  @override
  String? get selectedProtocol => _live.selectedProtocol;

  /// Not implemented by the SDK either.
  @override
  void renegotiate({
    bool useSessionCache = true,
    bool requestClientCertificate = false,
    bool requireClientCertificate = false,
  }) {}

  void _listen() {
    final raw = _raw;
    if (_events == null && raw != null) {
      _events = raw.listen(
        _onEvent,
        onError: _onError,
        onDone: _onDone,
        cancelOnError: true,
      );
    }
  }

  void _listenersChanged() {
    final raw = _raw;
    if (_controller.hasListener) {
      _listen();
      raw?.readEventsEnabled = true;
    } else {
      _controllerClosed = true;
      raw?.shutdown(SocketDirection.receive);
    }
  }

  void _pausedChanged() {
    _raw?.readEventsEnabled = !_controller.isPaused;
  }

  void _onEvent(RawSocketEvent event) {
    if (event == RawSocketEvent.read) {
      final data = _raw?.read();
      if (data != null) _controller.add(data);
    } else if (event == RawSocketEvent.write) {
      _consumer.write();
    } else if (event == RawSocketEvent.readClosed) {
      _controllerClosed = true;
      _controller.close().ignore();
    }
  }

  void _onDone() {
    if (!_controllerClosed) {
      _controllerClosed = true;
      _controller.close().ignore();
    }
    _consumer.done();
  }

  void _onError(Object error, StackTrace stackTrace) {
    if (!_controllerClosed) {
      _controllerClosed = true;
      _controller.addError(error, stackTrace);
      _controller.close().ignore();
    }
    _consumer.done(error, stackTrace);
  }

  int _write(List<int> data, int offset, int length) =>
      _raw?.write(data, offset, length) ?? 0;

  void _writeEvents(bool enabled) => _raw?.writeEventsEnabled = enabled;

  void _writerClosed() {
    final raw = _raw;
    if (raw == null) return;
    raw.shutdown(SocketDirection.send);
    _writeEvents(false);
  }
}

/// What [_TlsSocket.add] and [_TlsSocket.addStream] write: a chunk at a
/// time, the next one when the connection took the last.
class _TlsWriter implements StreamConsumer<List<int>> {
  _TlsWriter(this._socket);

  final _TlsSocket _socket;
  StreamSubscription<List<int>>? _subscription;
  List<int>? _buffer;
  var _offset = 0;
  var _paused = false;
  Completer<Socket>? _completer;

  @override
  Future<Socket> addStream(Stream<List<int>> stream) {
    _socket._listen();
    final completer = _completer = Completer<Socket>();
    if (_socket._raw == null) {
      done();
      return completer.future;
    }
    _subscription = stream.listen(
      (data) {
        _buffer = data;
        _offset = 0;
        try {
          write();
        } catch (e, s) {
          _buffer = null;
          _offset = 0;
          _socket.destroy();
          stop();
          done(e, s);
        }
      },
      onError: (Object error, StackTrace stackTrace) {
        _socket.destroy();
        done(error, stackTrace);
      },
      // Only comes while not paused, so never with data still pending.
      onDone: done,
      cancelOnError: true,
    );
    return completer.future;
  }

  @override
  Future<Socket> close() {
    _socket._writerClosed();
    return Future.value(_socket);
  }

  void write() {
    final subscription = _subscription;
    final buffer = _buffer;
    if (subscription == null || buffer == null) return;
    if (_offset < buffer.length) {
      _offset += _socket._write(buffer, _offset, buffer.length - _offset);
    }
    if (_offset < buffer.length) {
      // The rest when the connection takes more.
      if (!_paused) {
        _paused = true;
        subscription.pause();
      }
      _socket._writeEvents(true);
    } else {
      _buffer = null;
      if (_paused) {
        _paused = false;
        subscription.resume();
      }
    }
  }

  void done([Object? error, StackTrace? stackTrace]) {
    final completer = _completer;
    if (completer == null) return;
    _completer = null;
    if (error != null) {
      completer.completeError(error, stackTrace);
    } else {
      completer.complete(_socket);
    }
  }

  void stop() {
    final subscription = _subscription;
    if (subscription == null) return;
    subscription.cancel();
    _subscription = null;
    _paused = false;
    _socket._writeEvents(false);
  }
}
