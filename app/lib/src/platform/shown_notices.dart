import 'package:famio_client/famio_client.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// One notification of Famio in Android's shade.
class ShownNotice {
  const ShownNotice({
    required this.id,
    required this.title,
    required this.text,
    required this.at,
    this.target,
  });

  final int id;
  final String title;
  final String text;
  final DateTime at;

  /// What it opens; null for one the plugin shows (only its own tap knows)
  /// or one that opens nothing more than Famio.
  final NoticeTarget? target;
}

/// The bundle of Famio's notifications on Android (#667, see the app's
/// `NoticeBundle.kt`): Android would bundle several itself, and a tap on
/// its bundle only starts the app. Elsewhere there is none.
abstract final class ShownNotices {
  static const _channel = MethodChannel('famio/notices');

  /// Notifications shown through the plugin join the bundle with it.
  static const group = 'famio';

  static bool get _supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// Those in the bundle now, the newest first.
  static Future<List<ShownNotice>> list() async {
    if (!_supported) return const [];
    final found = await _quietly(
      () => _channel.invokeListMethod<Map<Object?, Object?>>('list'),
    );
    return [
      for (final n in found ?? const <Map<Object?, Object?>>[])
        if (n['id'] case final int id)
          ShownNotice(
            id: id,
            title: n['title'] as String? ?? '',
            text: n['text'] as String? ?? '',
            at: DateTime.fromMillisecondsSinceEpoch(n['at'] as int? ?? 0),
            target: NoticeTarget.decode(n['target'] as String?),
          ),
    ];
  }

  /// Famio opened what these are about: they leave the shade.
  static Future<void> take(Iterable<ShownNotice> notices) => _call('take', {
    'ids': [for (final n in notices) n.id],
  });

  /// As if [notice] had been tapped in the shade.
  static Future<void> tap(ShownNotice notice) =>
      _call('tap', {'id': notice.id});

  /// The plugin showed the notification [id] in [group].
  static Future<void> posted(int id) => _call('posted', {'id': id});

  static Future<void> _call(
    String method,
    Map<String, Object?> arguments,
  ) async {
    if (!_supported) return;
    await _quietly(() => _channel.invokeMethod<void>(method, arguments));
  }

  static Future<T?> _quietly<T>(Future<T?> Function() call) async {
    try {
      return await call();
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }
}
