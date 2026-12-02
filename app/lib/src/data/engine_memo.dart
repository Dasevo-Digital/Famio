import 'package:famio_client/famio_client.dart';

/// Results computed from some collections, kept until one of them changes.
///
/// The start page rebuilds on every change of the many collections it
/// shows – each location report of a family phone among them – and some
/// tiles look through years of data ("Heute vor einem Jahr": 12 ms with 600
/// appointments, more on a phone). Such a result is computed again only
/// when its own collections changed: asked right after a write, already
/// (see [SyncEngine.memo]; told by [SyncEngine.changes], which come a
/// moment later, it was stale until then, #602).
class EngineMemo {
  EngineMemo._(this._engine);

  final SyncEngine _engine;

  static final _memos = Expando<EngineMemo>();

  static EngineMemo of(SyncEngine engine) =>
      _memos[engine] ??= EngineMemo._(engine);

  /// The value for [key] (put the day and anything else it depends on into
  /// it), computed with [compute] unless it is still valid for
  /// [collections].
  T get<T>(String key, Set<String> collections, T Function() compute) =>
      _engine.memo('memo $key', collections.toList()..sort(), compute);
}
