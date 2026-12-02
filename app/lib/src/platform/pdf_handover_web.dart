import 'dart:typed_data';
import 'dart:ui';

import '../widgets/save_file.dart';

/// What became of a PDF handed over.
enum PdfHandover { shared, saved, cancelled }

/// In the browser the PDF is downloaded.
Future<PdfHandover> handOverPdf({
  required Uint8List bytes,
  required String fileName,
  required String dialogTitle,
  String? tempDir,
  Rect? sharePositionOrigin,
}) async {
  final saved = await saveBytes(
    dialogTitle: dialogTitle,
    fileName: fileName,
    bytes: bytes,
    mimeType: 'application/pdf',
  );
  return saved ? PdfHandover.saved : PdfHandover.cancelled;
}
