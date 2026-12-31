import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../security/app_lock.dart';

/// A folder the person chose for the automatic backups (#711). [token] is
/// how this device finds it again: a path on Windows and Linux, a bookmark
/// on iPhones, iPads and Macs, the granted address on Android.
@immutable
class BackupFolder {
  const BackupFolder(this.token, this.name);

  final String token;

  /// What the person knows it by.
  final String name;
}

/// The folder is not there (any more), or this device may not use it: moved
/// to the bin, a drive that is not connected, another device's bookmark.
class BackupFolderGone implements Exception {
  const BackupFolderGone();
}

/// No room left for the copy.
class BackupFolderFull implements Exception {
  const BackupFolderFull();
}

/// Reaches into a folder outside the app, which phones and Macs only allow
/// through the system's own ways. All of them throw [BackupFolderGone],
/// [BackupFolderFull] or another error.
abstract interface class BackupFolders {
  /// Those of this platform; the browser has none.
  factory BackupFolders() => switch (defaultTargetPlatform) {
    TargetPlatform.iOS ||
    TargetPlatform.macOS ||
    TargetPlatform.android => const ChannelBackupFolders(),
    _ => const PathBackupFolders(),
  };

  /// Lets the person choose one; null when they did not.
  Future<BackupFolder?> pick({required String title});

  /// The folder of [token], checked to be there, with the token to keep from
  /// now on (a Mac renews its bookmarks).
  Future<BackupFolder> open(String token);

  /// The names of the files in it.
  Future<List<String>> list(String token);

  /// Copies the file [source] into it as [name], which it must not have
  /// yet. Under that name only once it is complete.
  Future<void> write(String token, String source, String name);

  /// Copies [name] out of it to the path [target].
  Future<void> read(String token, String name, String target);

  Future<void> delete(String token, String name);

  /// Gives the permission for [token] back: another folder is used now, or
  /// none.
  Future<void> release(String token);
}

/// The end of a copy under way: never taken for a backup.
const partialSuffix = '.partial';

/// Android's document trees, and the security-scoped bookmarks of Apple's
/// systems (`famio/backup_folder`).
class ChannelBackupFolders implements BackupFolders {
  const ChannelBackupFolders();

  static const _channel = MethodChannel('famio/backup_folder');

  static Future<T> _checked<T>(Future<T> Function() call) async {
    try {
      return await call();
    } on PlatformException catch (e) {
      throw switch (e.code) {
        'gone' => const BackupFolderGone(),
        'full' => const BackupFolderFull(),
        _ => e,
      };
    }
  }

  static BackupFolder _folder(Map<Object?, Object?> answer) =>
      BackupFolder(answer['folder']! as String, answer['name']! as String);

  @override
  Future<BackupFolder?> pick({required String title}) => _checked(() async {
    final answer = await AppLock.picking(
      () => _channel.invokeMethod<Map<Object?, Object?>>('pick', {
        'title': title,
      }),
    );
    return answer == null ? null : _folder(answer);
  });

  @override
  Future<BackupFolder> open(String token) => _checked(
    () async => _folder(
      (await _channel.invokeMethod<Map<Object?, Object?>>('open', {
        'folder': token,
      }))!,
    ),
  );

  @override
  Future<List<String>> list(String token) => _checked(
    () async =>
        await _channel.invokeListMethod<String>('list', {'folder': token}) ??
        const [],
  );

  @override
  Future<void> write(String token, String source, String name) => _checked(
    () => _channel.invokeMethod<void>('write', {
      'folder': token,
      'source': source,
      'name': name,
    }),
  );

  @override
  Future<void> read(String token, String name, String target) => _checked(
    () => _channel.invokeMethod<void>('read', {
      'folder': token,
      'name': name,
      'target': target,
    }),
  );

  @override
  Future<void> delete(String token, String name) => _checked(
    () =>
        _channel.invokeMethod<void>('delete', {'folder': token, 'name': name}),
  );

  @override
  Future<void> release(String token) =>
      _checked(() => _channel.invokeMethod<void>('release', {'folder': token}));
}

/// Plain paths (Windows, Linux). A folder that is not there is never made:
/// it may be on a drive that is not connected, and the copy would land on
/// this computer's own disk.
class PathBackupFolders implements BackupFolders {
  const PathBackupFolders();

  /// "No space left" and "disk full" of Linux and macOS, and of Windows.
  static const _full = {28, 39, 112};

  static Future<T> _in<T>(String token, Future<T> Function() work) async {
    if (!await Directory(token).exists()) throw const BackupFolderGone();
    try {
      return await work();
    } on FileSystemException catch (e) {
      if (!await Directory(token).exists()) throw const BackupFolderGone();
      if (_full.contains(e.osError?.errorCode)) throw const BackupFolderFull();
      rethrow;
    }
  }

  static BackupFolder _folder(String path) {
    final name = p.basename(path);
    return BackupFolder(path, name.isEmpty ? path : name);
  }

  @override
  Future<BackupFolder?> pick({required String title}) async {
    final folder = await AppLock.picking(
      () => FilePicker.pickDirectory(dialogTitle: title),
    );
    return folder != null && folder.isScheme('file')
        ? _folder(p.normalize(folder.toFilePath()))
        : null;
  }

  @override
  Future<BackupFolder> open(String token) =>
      _in(token, () async => _folder(token));

  @override
  Future<List<String>> list(String token) => _in(
    token,
    () async => [
      await for (final entry in Directory(token).list(followLinks: false))
        if (entry is File) p.basename(entry.path),
    ],
  );

  @override
  Future<void> write(String token, String source, String name) =>
      _in(token, () async {
        final target = p.join(token, name);
        if (await File(target).exists()) {
          throw FileSystemException('Exists already', target);
        }
        final partial = File('$target$partialSuffix');
        try {
          await File(source).copy(partial.path);
          await partial.rename(target);
        } catch (_) {
          if (await partial.exists()) await partial.delete();
          rethrow;
        }
      });

  @override
  Future<void> read(String token, String name, String target) =>
      _in(token, () => File(p.join(token, name)).copy(target));

  @override
  Future<void> delete(String token, String name) =>
      _in(token, () => File(p.join(token, name)).delete());

  @override
  Future<void> release(String token) async {}
}
