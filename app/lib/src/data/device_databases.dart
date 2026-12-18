import 'dart:io';

import 'package:famio_client/famio_client.dart';
import 'package:path/path.dart' as p;

/// The databases of this device carry the id of their member in the name.
/// That id comes from a server's answer or out of a backup someone was
/// handed: one like `x/../../y` would lead out of the app's folder (#647).
/// Every name is made here, and only of ids that stay within it.
abstract final class DeviceDatabases {
  /// No path separator, dot or drive letter. Servers hand out UUIDs.
  static final _member = RegExp(r'^[A-Za-z0-9_-]{1,64}$');

  static const _localPrefix = 'local-';
  static const _uuid =
      '[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}';
  static final _local = RegExp('^$_localPrefix$_uuid\$');

  /// A database of Famio without a server, with what belongs to it (journal
  /// files, copies set aside, what a restore left behind).
  static final _localFile = RegExp(
    '^(?:famio|files)_$_localPrefix$_uuid\\.db(?:[.-].*)?\$',
  );
  static final _localRecords = RegExp('^famio_($_localPrefix$_uuid)\\.db\$');

  /// An id for the profile of Famio without a server (#635).
  static String newLocalId() => '$_localPrefix${newId()}';

  /// Whether [id] is one of [newLocalId].
  static bool isLocalId(String id) => _local.hasMatch(id);

  /// Whether a server may name its account [id]: usable in a file name, and
  /// not the id of a profile without a server.
  static bool isAccountId(String id) =>
      _member.hasMatch(id) && !id.toLowerCase().startsWith(_localPrefix);

  static String _checked(String id) => _member.hasMatch(id)
      ? id
      : throw const FormatException('Not the id of a member');

  /// The entries of [memberId].
  static String records(String memberId) => 'famio_${_checked(memberId)}.db';

  /// Their downloaded files.
  static String files(String memberId) => 'files_${_checked(memberId)}.db';

  /// Whether the file [name] belongs to Famio without a server.
  static bool isLocal(String name) => _localFile.hasMatch(name);

  /// The profiles without a server that have entries in [dir], the one
  /// used last first.
  static List<String> localIds(String dir) {
    final folder = Directory(dir);
    if (!folder.existsSync()) return const [];
    DateTime used(File file) {
      // While open, and after a crash, the latest writes are in the log.
      final log = File('${file.path}-wal');
      final own = file.lastModifiedSync();
      if (!log.existsSync()) return own;
      final latest = log.lastModifiedSync();
      return latest.isAfter(own) ? latest : own;
    }

    final found = <(String, DateTime)>[
      for (final entry in folder.listSync())
        if (entry is File)
          if (_localRecords.firstMatch(p.basename(entry.path)) case final m?)
            (m.group(1)!, used(entry)),
    ]..sort((a, b) => b.$2.compareTo(a.$2));
    return [for (final (id, _) in found) id];
  }

  /// Deletes everything of Famio without a server in [dir], also of
  /// profiles the app had lost sight of (#641).
  static void deleteLocal(String dir) {
    final folder = Directory(dir);
    if (!folder.existsSync()) return;
    for (final entry in folder.listSync()) {
      if (entry is File && isLocal(p.basename(entry.path))) entry.deleteSync();
    }
  }
}
