import 'dart:async';
import 'dart:io';

import 'package:sqlite3/sqlite3.dart' show SqliteException;

/// Runs jobs one after the other. One that fails tells whoever asked for
/// it; the next one runs all the same (#334).
class SerialQueue {
  Future<void> _tail = Future.value();

  Future<T> run<T>(FutureOr<T> Function() job) {
    final result = _tail.then((_) => job());
    _tail = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }
}

/// Runs [work] nobody waits for: a timer's tick, something started on the
/// side. An error there would end the whole server (Dart ends the process on
/// an error nobody catches), so it is logged under [name], and the next tick
/// tries again.
void inBackground(
  String name,
  FutureOr<void> Function() work, {
  void Function(String line)? log,
}) {
  void failed(Object error, StackTrace stack) => (log ?? _toStderr)(
    '[$name] ${errorWithoutContents(error)} ${famioFrames(stack, 1)}',
  );
  try {
    final done = work();
    if (done is Future<void>) done.then<void>((_) {}, onError: failed);
  } catch (e, stack) {
    failed(e, stack);
  }
}

/// Lets requests be answered during long work: [pause] gives time away once
/// the last pause was a moment ago.
class Breather {
  Breather([this.after = const Duration(milliseconds: 15)]);

  final Duration after;
  final _since = Stopwatch()..start();

  Future<void> pause() async {
    if (_since.elapsed < after) return;
    await Future<void>.delayed(Duration.zero);
    _since.reset();
  }
}

/// What went wrong without the data it went wrong with: a database error
/// names the statement and its values, one of a file its path, one of a
/// request its address (#720).
String errorWithoutContents(Object error) => switch (error) {
  SqliteException(:final extendedResultCode, :final message) =>
    'SqliteException($extendedResultCode): $message',
  FileSystemException(:final osError) => _system(error, osError),
  SocketException(:final osError) => _system(error, osError),
  TlsException(:final osError) => _system(error, osError),
  _ => '${error.runtimeType}',
};

String _system(Object error, OSError? cause) =>
    cause == null ? '${error.runtimeType}' : '${error.runtimeType}: $cause';

/// The first [most] places of Famio's own code in [stack], e.g.
/// `package:famio_server/src/files/file_store.dart:12:3`.
String famioFrames(StackTrace stack, [int most = 4]) => RegExp(
  r'package:famio_(?:server|shared)/\S+?[: ]\d+:\d+',
).allMatches('$stack').take(most).map((m) => m[0]).join(' < ');

void _toStderr(String line) =>
    stderr.writeln('${DateTime.now().toIso8601String()} $line');
