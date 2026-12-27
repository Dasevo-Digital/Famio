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
  void failed(Object error, StackTrace stack) =>
      (log ?? _toStderr)('[$name] ${_plain(error)} ${_where(stack)}');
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
/// names the statement and its values.
String _plain(Object error) => error is SqliteException
    ? 'SqliteException(${error.extendedResultCode}): ${error.message}'
    : '${error.runtimeType}';

/// The first line of Famio's own code in [stack].
String _where(StackTrace stack) =>
    RegExp(r'\((package:famio_server/[^)]*)\)').firstMatch('$stack')?[1] ?? '';

void _toStderr(String line) =>
    stderr.writeln('${DateTime.now().toIso8601String()} $line');
