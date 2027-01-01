import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:typed_data';

import 'package:shelf/shelf.dart';

import 'api_exception.dart';
import 'i18n.dart';

/// Reading what a request brings along, within limits (#713): parsed, a
/// body takes many times its size in memory, and all others wait meanwhile.

/// How long a body may pause, and how long it may take altogether. The apps
/// give up after 20 seconds themselves.
class BodyPatience {
  const BodyPatience({
    this.pause = const Duration(seconds: 30),
    this.total = const Duration(minutes: 2),
    this.uploadPause = const Duration(minutes: 2),
  });

  final Duration pause;
  final Duration total;

  /// For files, which may take as long as they need: a phone on a train is
  /// without a connection now and then, and goes on afterwards.
  final Duration uploadPause;
}

ApiException _tooLarge() =>
    ApiException(413, 'too_large', t('Anfrage ist zu groß'));

ApiException requestTimedOut() => ApiException(
  408,
  'request_timeout',
  t('Die Anfrage kam nicht vollständig an. Bitte noch einmal versuchen.'),
);

/// Whoever sent the request has gone before its end: nobody is there for an
/// answer, and nothing went wrong here (#720).
class RequestAborted extends ApiException {
  RequestAborted() : super(clientGone, 'aborted', '');

  /// What nginx calls it in its log.
  static const clientGone = 499;
}

/// The body of [request], at most [limit] bytes: refused by its announced
/// length, else as soon as it goes over. A large one waits for its [turn];
/// [bounds] looks at the bytes as they come.
Future<Uint8List> readBody(
  Request request, {
  required int limit,
  LargeTurn? turn,
  JsonBounds? bounds,
  BodyPatience patience = const BodyPatience(),
}) async {
  final length = request.contentLength ?? 0;
  if (length > limit) throw _tooLarge();
  if (length > LargeRequests.from) await turn?.take();
  final bytes = BytesBuilder(copy: false);
  final done = Completer<Uint8List>();
  final watch = Stopwatch()..start();
  late final StreamSubscription<List<int>> body;
  Timer? pause;
  void fail(Object error, [StackTrace? stack]) {
    pause?.cancel();
    if (done.isCompleted) return;
    // Not cancelled: dart:io would close the connection before the answer
    // went out. It does so afterwards, the body being unread.
    body.pause();
    done.completeError(error, stack);
  }

  void wait() {
    pause?.cancel();
    pause = Timer(patience.pause, () => fail(requestTimedOut()));
  }

  body = request.read().listen(
    (chunk) {
      wait();
      try {
        if (bytes.length + chunk.length > limit) throw _tooLarge();
        if (watch.elapsed > patience.total) throw requestTimedOut();
        bounds?.add(chunk);
      } on ApiException catch (e, stack) {
        return fail(e, stack);
      }
      bytes.add(chunk);
      if (bytes.length > LargeRequests.from && turn != null && !turn.taken) {
        pause?.cancel();
        watch.stop();
        body.pause(
          turn.take().then((_) {
            watch.start();
            wait();
          }),
        );
      }
    },
    onError: (Object _) => fail(RequestAborted()),
    onDone: () {
      pause?.cancel();
      if (!done.isCompleted) done.complete(bytes.takeBytes());
    },
  );
  wait();
  return done.future;
}

/// The bytes of an uploaded file as they come; ends the request when none do
/// for a while.
Stream<List<int>> readUpload(Request request, BodyPatience patience) => request
    .read()
    .handleError((Object _) => throw RequestAborted())
    .timeout(
      patience.uploadPause,
      onTimeout: (sink) => sink
        ..addError(requestTimedOut())
        ..close(),
    );

/// How many values a JSON body holds and how deep they nest, counted in the
/// bytes before anything is parsed: an empty object of two bytes takes
/// hundreds in memory.
class JsonBounds {
  JsonBounds({this.maxValues = 300000, this.maxDepth = 64});

  /// The most the apps send are 500 entries at once, with some 50 values
  /// each; this is ten times as much.
  final int maxValues;

  /// A sync nests about ten deep.
  final int maxDepth;

  var _values = 0;
  var _depth = 0;
  var _inString = false;
  var _escaped = false;

  /// Throws if the body goes beyond with [chunk]. Every byte of UTF-8
  /// beyond ASCII is above 0x7f, so none of it looks like a quote.
  void add(List<int> chunk) {
    for (var i = 0; i < chunk.length; i++) {
      final c = chunk[i];
      if (_inString) {
        if (_escaped) {
          _escaped = false;
        } else if (c == 0x5c /* \ */ ) {
          _escaped = true;
        } else if (c == 0x22 /* " */ ) {
          _inString = false;
        }
        continue;
      }
      switch (c) {
        case 0x22: // "
          _inString = true;
        case 0x2c: // ,
          _values++;
        case 0x5b || 0x7b: // [ {
          _values++;
          _depth++;
          if (_depth > maxDepth) throw _tooLarge();
        case 0x5d || 0x7d: // ] }
          _depth--;
      }
    }
    if (_values > maxValues) throw _tooLarge();
  }
}

/// The large requests the server works on at the same time: [atOnce], the
/// others wait for their turn. Those up to [from] bytes never wait.
class LargeRequests {
  LargeRequests({this.atOnce = 2});

  final int atOnce;

  static const from = 256 * 1024;

  var _running = 0;
  final _waiting = Queue<Completer<void>>();

  /// Runs [work], which takes its turn if the body turns out large (see
  /// [readBody]) and keeps it until it is done.
  Future<T> run<T>(Future<T> Function(LargeTurn turn) work) async {
    final turn = LargeTurn._(this);
    try {
      return await work(turn);
    } finally {
      turn._leave();
    }
  }
}

class LargeTurn {
  LargeTurn._(this._requests);

  final LargeRequests _requests;

  bool get taken => _taken;
  var _taken = false;

  Future<void> take() async {
    if (_taken) return;
    if (_requests._running >= _requests.atOnce) {
      final next = Completer<void>();
      _requests._waiting.add(next);
      // Whoever leaves hands over its place.
      await next.future;
    } else {
      _requests._running++;
    }
    _taken = true;
  }

  void _leave() {
    if (!_taken) return;
    _taken = false;
    if (_requests._waiting.isEmpty) {
      _requests._running--;
    } else {
      _requests._waiting.removeFirst().complete();
    }
  }
}

/// Parses the UTF-8 [bytes] without making one long text of them first.
Object? decodeJsonBytes(
  List<int> bytes, {
  Object? Function(Object? key, Object? value)? reviver,
}) => const Utf8Decoder().fuse(JsonDecoder(reviver)).convert(bytes);
