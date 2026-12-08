import 'dart:io';
import 'package:famio_client/famio_client.dart';
import 'dart:ui';
import 'package:file_picker/file_picker.dart';
import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';
import '../security/app_lock.dart';

/// Writes exclusively to a new file; failures leave no partial archive.
Future<void> writeExportFile(
  File file,
  Future<void> Function(IOSink) write, {
  void Function()? onFailure,
}) async {
  await file.create(exclusive: true);
  final sink = file.openWrite();
  var complete = false;
  // Observe disk errors even while the network is waiting for the next chunk.
  final failure = sink.done.then<void>(
    (_) {},
    onError: (Object e, StackTrace s) => Error.throwWithStackTrace(e, s),
  );
  Future<void>? writing;
  try {
    writing = write(sink);
    await Future.any([writing, failure]);
    await sink.flush();
    await sink.close();
    complete = true;
  } catch (_) {
    onFailure?.call();
    try {
      await writing;
    } catch (_) {}
    rethrow;
  } finally {
    if (!complete) {
      try {
        await sink.close();
      } catch (_) {}
      if (await file.exists()) await file.delete();
    }
  }
}

Future<bool> saveExport({
  required FamioApiClient api,
  required String password,
  required bool family,
  required String tempDir,
  required String fileName,
  required String dialogTitle,
  required TransferCancellation cancellation,
  Rect? sharePositionOrigin,
  required void Function(int, int?) onProgress,
}) async {
  final mobile = Platform.isAndroid || Platform.isIOS;
  final directory = mobile
      ? tempDir
      : _folderPath(
          await AppLock.picking(
            () => FilePicker.pickDirectory(dialogTitle: dialogTitle),
          ),
        );
  if (directory == null || cancellation.cancelled) return false;
  await Directory(directory).create(recursive: true);
  final file = File(
    p.join(
      directory,
      '${p.basenameWithoutExtension(fileName)}-${newId().substring(0, 8)}.zip',
    ),
  );
  var handedOff = false;
  try {
    await writeExportFile(
      file,
      (sink) => api.exportDataToSink(
        sink,
        password: password,
        family: family,
        cancellation: cancellation,
        onProgress: onProgress,
      ),
      onFailure: cancellation.cancel,
    );
    if (cancellation.cancelled) return false;
    if (mobile) {
      final result = await AppLock.picking(
        () => SharePlus.instance.share(
          ShareParams(
            files: [XFile(file.path, mimeType: 'application/zip')],
            sharePositionOrigin: sharePositionOrigin,
          ),
        ),
      );
      handedOff = result.status != ShareResultStatus.dismissed;
      return handedOff;
    }
    handedOff = true;
    return true;
  } catch (_) {
    cancellation.cancel();
    rethrow;
  } finally {
    // Shared files remain until the account's next startup/sign-out cleanup.
    if (!handedOff && await file.exists()) await file.delete();
  }
}

/// The chosen folder as a path: desktop pickers answer with a file URI.
String? _folderPath(Uri? folder) =>
    folder != null && folder.isScheme('file') ? folder.toFilePath() : null;

/// Famio without a server (#635): a backup file, written by [write] to the
/// path it is given. Phones hand it to the share sheet (Files, iCloud
/// Drive, a USB stick), computers write it into a chosen folder. Returns
/// whether it was saved.
Future<bool> saveBackupFile({
  required Future<void> Function(String path) write,
  required String tempDir,
  required String fileName,
  required String dialogTitle,
  Rect? sharePositionOrigin,
}) async {
  final mobile = Platform.isAndroid || Platform.isIOS;
  final directory = mobile
      ? tempDir
      : _folderPath(
          await AppLock.picking(
            () => FilePicker.pickDirectory(dialogTitle: dialogTitle),
          ),
        );
  if (directory == null) return false;
  await Directory(directory).create(recursive: true);
  var path = p.join(directory, fileName);
  if (!mobile && File(path).existsSync()) {
    // Never over an older backup.
    path = p.join(
      directory,
      '${p.basenameWithoutExtension(fileName)}-${newId().substring(0, 6)}'
      '${p.extension(fileName)}',
    );
  }
  await write(path);
  if (!mobile) return true;
  try {
    final result = await AppLock.picking(
      () => SharePlus.instance.share(
        ShareParams(
          files: [XFile(path, mimeType: 'application/octet-stream')],
          sharePositionOrigin: sharePositionOrigin,
        ),
      ),
    );
    return result.status != ShareResultStatus.dismissed;
  } finally {
    // The share sheet has made its own copy by now.
    final file = File(path);
    if (file.existsSync()) file.deleteSync();
  }
}

/// A backup file chosen by the member: its path, null when cancelled.
Future<String?> pickBackupFile({required String dialogTitle}) async {
  final result = await AppLock.picking(
    () => FilePicker.pickFiles(dialogTitle: dialogTitle),
  );
  return result.singleOrNull?.path;
}
