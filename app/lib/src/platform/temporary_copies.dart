import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// A folder where copies of photos, scans and files wait for Famio; with
/// [matching], only its entries of such names are copies.
@immutable
class CopyFolder {
  const CopyFolder(this.path, {this.matching, this.leftover = false});

  final String path;
  final RegExp? matching;

  /// A folder of an older version: emptied, it goes as well.
  final bool leftover;

  @override
  String toString() => 'CopyFolder($path, ${matching?.pattern})';
}

/// Plain copies of photos, scans and files that are not Famio's encrypted
/// cache (#515): what the camera and the file picker hand over (they copy
/// into the app's temporary folder and leave the copy there), the
/// document scanner's PDF on Android, files shared to Famio, what the share
/// sheet copies for another app, calendar files opened with Famio on the
/// iPhone, files dropped onto the window. The copies made for opening a
/// document in another app are the file cache's own (`famio_open`),
/// cleared with it.
///
/// Signing out removes them all; the start removes those older than
/// [startAge] (one made just now may belong to the share that started the
/// app). Exports to a folder the person chose are never in these folders.
abstract final class TemporaryCopies {
  /// How old a copy must be for the start to take it.
  static const startAge = Duration(hours: 1);

  /// Copies made by Famio for reading a text in a picture or PDF.
  static final _ownScratch = RegExp(r'^famio-(text|import)-');

  static const _uuid =
      r'[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-'
      r'[0-9a-fA-F]{12}';

  /// The folders on [platform]: [temp] is path_provider's temporary
  /// folder (Android's cache, the iPhone's Library/Caches), [systemTemp]
  /// the process's (the iPhone's tmp), [documents] the iPhone's Documents,
  /// [support] Linux's application support folder.
  static List<CopyFolder> foldersOf(
    TargetPlatform platform, {
    required String temp,
    required String systemTemp,
    String? documents,
    String? support,
  }) {
    final scratch = CopyFolder(systemTemp, matching: _ownScratch);
    switch (platform) {
      case TargetPlatform.android:
        return [
          CopyFolder(p.join(temp, 'file_picker')),
          // Files shared to Famio (MainActivity.copyShared).
          CopyFolder(p.join(temp, 'shared')),
          // What the share sheet hands to another app (an export, a list).
          CopyFolder(p.join(temp, 'share_plus')),
          // The document scanner's PDF.
          CopyFolder(p.join(temp, 'mlkit_docscan_ui_client')),
          // Photos from the camera and the gallery (one folder each), also
          // made smaller ("scaled_…").
          CopyFolder(
            temp,
            matching: RegExp('^(scaled_.+|$_uuid(\\d*\\.\\w+)?)\$'),
          ),
          scratch,
        ];
      case TargetPlatform.iOS:
        return [
          // What the share extension handed over (ShareInbox), one folder
          // per share: old ones go also while a new one is there.
          CopyFolder(p.join(systemTemp, 'shared')),
          CopyFolder(
            systemTemp,
            matching: RegExp(
              // The camera's photos, the file picker's copies (one folder
              // each), the share extension's folder, the document picker's
              // copies.
              '^(image_picker_.+|$_uuid|shared|.+-Inbox)\$|${_ownScratch.pattern}',
            ),
          ),
          // Calendar files opened with Famio: iOS copies them here.
          if (documents != null) CopyFolder(p.join(documents, 'Inbox')),
        ];
      case TargetPlatform.linux:
        return [
          if (support != null) CopyFolder(p.join(support, 'famio-drop')),
          // Up to 2.0.67 in the temporary folder all users share.
          CopyFolder(p.join(systemTemp, 'famio-drop'), leftover: true),
          scratch,
        ];
      case TargetPlatform.macOS:
      case TargetPlatform.windows:
        return [CopyFolder(p.join(temp, 'famio-drop')), scratch];
      case TargetPlatform.fuchsia:
        return const [];
    }
  }

  /// For tests: these folders instead of the platform's.
  @visibleForTesting
  static Future<List<CopyFolder>> Function()? debugFolders;

  /// The clean-up running now, for tests to wait for.
  @visibleForTesting
  static Future<void>? running;

  static Future<List<CopyFolder>> _folders() async {
    if (debugFolders case final folders?) return folders();
    if (kIsWeb) return const [];
    final platform = defaultTargetPlatform;
    return foldersOf(
      platform,
      temp: (await getTemporaryDirectory()).path,
      systemTemp: Directory.systemTemp.path,
      documents: platform == TargetPlatform.iOS
          ? (await getApplicationDocumentsDirectory()).path
          : null,
      support: platform == TargetPlatform.linux
          ? (await getApplicationSupportDirectory()).path
          : null,
    );
  }

  /// Removes the copies: [all] at signing out, otherwise those older than
  /// [startAge]. Never fails; a copy in use stays for the next time.
  static Future<void> clean({required bool all}) {
    final previous = running ?? Future<void>.value();
    final next = previous.then((_) async {
      try {
        final now = DateTime.now();
        final folders = await _folders();
        final before = all ? null : now.subtract(startAge);
        if (folders.isEmpty) return;
        if (debugFolders != null) {
          sweep(folders, before: before);
        } else {
          await sweepElsewhere([
            for (final f in folders) (f.path, f.matching?.pattern, f.leftover),
          ], before);
        }
      } catch (_) {
        // No such folders here (tests, an unusual platform).
      }
    });
    running = next;
    return next;
  }

  /// [sweep] on another isolate: listing a folder many apps share (the
  /// temporary folder on Windows and Linux) can take a while, and the app
  /// must not stand still meanwhile, at the start or while signing out.
  @visibleForTesting
  static Future<void> sweepElsewhere(
    List<(String, String?, bool)> folders,
    DateTime? before,
  ) => Isolate.run(
    () => sweep([
      for (final (path, pattern, leftover) in folders)
        CopyFolder(
          path,
          matching: pattern == null ? null : RegExp(pattern),
          leftover: leftover,
        ),
    ], before: before),
  );

  /// Deletes the copies in [folders]; with [before], only those changed
  /// before it.
  @visibleForTesting
  static void sweep(List<CopyFolder> folders, {DateTime? before}) {
    for (final folder in folders) {
      final directory = Directory(folder.path);
      final List<FileSystemEntity> entries;
      try {
        if (!directory.existsSync()) continue;
        entries = directory.listSync(followLinks: false);
      } on FileSystemException {
        continue;
      }
      for (final entry in entries) {
        if (folder.matching case final names?
            when !names.hasMatch(p.basename(entry.path))) {
          continue;
        }
        try {
          if (before != null && !_changedBefore(entry, before)) continue;
          entry.deleteSync(recursive: true);
        } on FileSystemException {
          // In use (Windows), or another user's (Linux).
        }
      }
      if (folder.leftover) {
        try {
          directory.deleteSync();
        } on FileSystemException {
          // Not empty, or another user's.
        }
      }
    }
  }

  /// Whether nothing in [entry] changed since [time]. A copy keeps the
  /// time of its original, the folder it was copied into does not: the
  /// newest time of anything inside counts.
  static bool _changedBefore(FileSystemEntity entry, DateTime time) {
    final type = FileSystemEntity.typeSync(entry.path, followLinks: false);
    // A link is not a copy; it goes only with everything.
    if (type == FileSystemEntityType.link) return false;
    if (!entry.statSync().modified.isBefore(time)) return false;
    if (type != FileSystemEntityType.directory) return true;
    for (final inner in (entry as Directory).listSync(
      recursive: true,
      followLinks: false,
    )) {
      if (inner is Link) continue;
      if (!inner.statSync().modified.isBefore(time)) return false;
    }
    return true;
  }

  /// Where files dropped onto the window wait (desktop). Linux's temporary
  /// folder is shared by all users of the computer: there it is the user's
  /// own folder, which only they may open.
  static Future<Directory> dropFolder() async {
    final base = Platform.isLinux
        ? await getApplicationSupportDirectory()
        : await getTemporaryDirectory();
    final dir = Directory(p.join(base.path, 'famio-drop'))
      ..createSync(recursive: true);
    await keepPrivate(dir.path, folder: true);
    return dir;
  }

  /// Linux: only the user may read it (folders 700, files 600). Phones keep
  /// each app's files apart, Windows and macOS each user's.
  static Future<void> keepPrivate(String path, {bool folder = false}) async {
    if (kIsWeb || !Platform.isLinux) return;
    try {
      await Process.run('chmod', [folder ? '700' : '600', path]);
    } on ProcessException {
      // Without chmod the folder in the user's home protects it.
    }
  }
}
