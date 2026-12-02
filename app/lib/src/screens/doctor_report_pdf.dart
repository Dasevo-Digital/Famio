import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../data/doctor_report.dart';

// Its own library: the web app fetches the PDF package only when someone
// makes a report (see deferred_sections.dart).

/// Pages a report may have: far more than a year of a full log needs.
const maxReportPages = 1000;

/// The report for the doctor (#342) as an A4 document: who and when on
/// top, then a table per part. Black and grey only, so that it prints well
/// in black and white; tables go on over pages with their column titles.
Future<pw.Document> doctorReportDocument(ReportText report) async {
  Future<pw.Font> font(String name) async =>
      pw.Font.ttf(await rootBundle.load('assets/fonts/$name.ttf'));
  final regular = await font('Nunito-400');
  final bold = await font('Nunito-800');
  final title = await font('Fredoka-600');
  const ink = PdfColors.black;
  const grey = PdfColors.grey700;
  const line = PdfColors.grey500;
  const head = PdfColors.grey200;
  const cellText = pw.TextStyle(fontSize: 8.5);
  final small = pw.TextStyle(fontSize: 7.5, color: grey);

  pw.Widget cell(ReportCell c, {bool header = false}) => pw.Padding(
    padding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 3),
    child: pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.RichText(
          text: pw.TextSpan(
            style: header
                ? pw.TextStyle(font: bold, fontSize: 8.5, color: ink)
                : cellText,
            children: [
              for (final s in c.spans)
                pw.TextSpan(
                  text: s.text,
                  style: s.strong ? pw.TextStyle(font: bold) : null,
                ),
            ],
          ),
        ),
        if (c.note.isNotEmpty) pw.Text(c.note, style: small),
      ],
    ),
  );

  pw.Widget table(ReportTable t) {
    final widths = {
      for (final (i, w) in t.widths.indexed) i: pw.FlexColumnWidth(w),
    };
    return pw.Table(
      border: pw.TableBorder.all(color: line, width: 0.5),
      columnWidths: widths,
      children: [
        if (t.columns.isNotEmpty)
          pw.TableRow(
            repeat: true,
            decoration: const pw.BoxDecoration(color: head),
            children: [
              for (final c in t.columns) cell(ReportCell(c), header: true),
            ],
          ),
        for (final row in t.rows)
          pw.TableRow(children: [for (final c in row) cell(c)]),
      ],
    );
  }

  final doc = pw.Document(
    title: '${report.title} – ${report.child}',
    creator: 'Famio',
  );
  doc.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      // A year of a baby's log fills far more than the package's 20 pages.
      maxPages: maxReportPages,
      margin: const pw.EdgeInsets.fromLTRB(36, 32, 36, 28),
      theme: pw.ThemeData.withFont(base: regular, bold: bold),
      header: (context) => context.pageNumber == 1
          ? pw.SizedBox()
          : pw.Padding(
              padding: const pw.EdgeInsets.only(bottom: 8),
              child: pw.Text(report.running, style: small),
            ),
      footer: (context) => pw.Padding(
        padding: const pw.EdgeInsets.only(top: 6),
        child: pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.end,
          children: [
            pw.Expanded(child: pw.Text(report.footer, style: small)),
            pw.SizedBox(width: 8),
            pw.Text(
              '${context.pageNumber}/${context.pagesCount}',
              style: small,
            ),
          ],
        ),
      ),
      build: (context) => [
        pw.Text(
          report.title,
          style: pw.TextStyle(font: title, fontSize: 20, color: ink),
        ),
        pw.SizedBox(height: 4),
        pw.Text(
          report.child,
          style: pw.TextStyle(font: bold, fontSize: 15, color: ink),
        ),
        for (final a in report.about)
          pw.Text(a, style: const pw.TextStyle(fontSize: 10, color: grey)),
        for (final t in report.tables) ...[
          pw.Padding(
            padding: const pw.EdgeInsets.only(top: 14, bottom: 5),
            child: pw.Text(
              t.title,
              style: pw.TextStyle(font: bold, fontSize: 12, color: ink),
            ),
          ),
          table(t),
        ],
      ],
    ),
  );
  return doc;
}

/// The report's bytes.
Future<Uint8List> doctorReportPdf(ReportText report) async =>
    (await doctorReportDocument(report)).save();
