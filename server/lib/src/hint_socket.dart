import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:shelf/shelf.dart';
import 'package:stream_channel/stream_channel.dart';

/// [webSocket] for connections on which only the server has something to
/// say: once more than [bytes] came in, they are closed (#716). dart:io puts
/// a message together however long it gets; the apps send nothing but the
/// answers to pings, some 35 KB a day, and connect again.
Handler listenOnly(Handler webSocket, {required int bytes}) => (request) async {
  final connection = Completer<StreamChannel<List<int>>>();
  try {
    return await webSocket(
      Request(
        request.method,
        request.requestedUri,
        protocolVersion: request.protocolVersion,
        headers: request.headersAll,
        onHijack: (callback) => connection.future.then(callback),
      ),
    );
  } on HijackException {
    // It took the connection: here is the real one.
    request.hijack((channel) {
      if (channel.sink case final Socket socket) {
        final counted = _CountedSocket(socket, channel.stream, bytes);
        connection.complete(StreamChannel(counted, counted));
      } else {
        connection.complete(channel);
      }
    });
  }
};

/// A [Socket] whose connection ends after [_left] bytes from outside.
class _CountedSocket extends StreamView<Uint8List> implements Socket {
  _CountedSocket(this._socket, Stream<List<int>> incoming, int bytes)
    : super(_count(_socket, incoming, bytes));

  final Socket _socket;

  static Stream<Uint8List> _count(
    Socket socket,
    Stream<List<int>> incoming,
    int bytes,
  ) {
    var left = bytes;
    return incoming
        .takeWhile((chunk) {
          left -= chunk.length;
          if (left >= 0) return true;
          socket.destroy();
          return false;
        })
        .map((c) => c is Uint8List ? c : Uint8List.fromList(c));
  }

  @override
  Encoding get encoding => _socket.encoding;
  @override
  set encoding(Encoding value) => _socket.encoding = value;
  @override
  InternetAddress get address => _socket.address;
  @override
  int get port => _socket.port;
  @override
  InternetAddress get remoteAddress => _socket.remoteAddress;
  @override
  int get remotePort => _socket.remotePort;
  @override
  Future<void> get done => _socket.done;
  @override
  void add(List<int> data) => _socket.add(data);
  @override
  void addError(Object error, [StackTrace? stackTrace]) =>
      _socket.addError(error, stackTrace);
  @override
  Future<void> addStream(Stream<List<int>> stream) => _socket.addStream(stream);
  @override
  Future<void> flush() => _socket.flush();
  @override
  Future<void> close() => _socket.close();
  @override
  void destroy() => _socket.destroy();
  @override
  bool setOption(SocketOption option, bool enabled) =>
      _socket.setOption(option, enabled);
  @override
  Uint8List getRawOption(RawSocketOption option) =>
      _socket.getRawOption(option);
  @override
  void setRawOption(RawSocketOption option) => _socket.setRawOption(option);
  @override
  void write(Object? object) => _socket.write(object);
  @override
  void writeAll(Iterable<Object?> objects, [String separator = '']) =>
      _socket.writeAll(objects, separator);
  @override
  void writeCharCode(int charCode) => _socket.writeCharCode(charCode);
  @override
  void writeln([Object? object = '']) => _socket.writeln(object);
}
