import 'dart:io';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';

import '../security/app_lock.dart';
import '../widgets/save_file.dart';

/// What became of a PDF handed over.
enum PdfHandover { shared, saved, cancelled }

/// Hands a PDF of health data ([bytes]) to the person: on phones the share
/// sheet (to the practice's mail, a messenger, Files …), from a copy in
/// [tempDir], the folder of plain copies for other apps that Famio empties
/// after an hour, at the next start and at signing out; elsewhere a dialog
/// to save it. Nothing is written to a shared folder of the device.
Future<PdfHandover> handOverPdf({
  required Uint8List bytes,
  required String fileName,
  required String dialogTitle,
  String? tempDir,
  Rect? sharePositionOrigin,
}) async {
  final phone =
      defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.iOS;
  if (!phone || tempDir == null) {
    final saved = await saveBytes(
      dialogTitle: dialogTitle,
      fileName: fileName,
      bytes: bytes,
      mimeType: 'application/pdf',
    );
    return saved ? PdfHandover.saved : PdfHandover.cancelled;
  }
  await Directory(tempDir).create(recursive: true);
  final file = File(p.join(tempDir, fileName));
  var handedOff = false;
  try {
    await file.writeAsBytes(bytes, flush: true);
    final result = await AppLock.picking(
      () => SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path, mimeType: 'application/pdf')],
          sharePositionOrigin: sharePositionOrigin,
        ),
      ),
    );
    handedOff = result.status != ShareResultStatus.dismissed;
    return handedOff ? PdfHandover.shared : PdfHandover.cancelled;
  } finally {
    // What another app took stays until the clean-up of the copies.
    if (!handedOff && await file.exists()) await file.delete();
  }
}
