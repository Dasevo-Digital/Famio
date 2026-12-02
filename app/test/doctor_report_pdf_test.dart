import 'package:famio/src/data/doctor_report.dart';
import 'package:famio/src/l10n.dart';
import 'package:famio/src/screens/doctor_report_pdf.dart';
import 'package:famio_client/famio_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

/// The report for the doctor as a PDF (#342): made in every language, one
/// page for a day, more pages for a long period with the tables going
/// on.
void main() {
  setUpAll(initializeDateFormatting);
  tearDown(() => useLanguage('de'));

  final mia = Child(
    id: 'c1',
    name: 'Mia 🌸',
    birthDate: DateTime(2026, 3, 1),
    emergency: const EmergencyInfo(allergies: 'Erdnüsse'),
  );

  /// [days] days up to 29 November 2026 with fever readings, doses,
  /// diapers, sleep, feedings and notes.
  DoctorReport report(int days) {
    final last = DateTime(2026, 11, 29);
    var n = 0;
    ChildLog log(LogKind kind, DateTime start, {DateTime? end}) => ChildLog(
      id: 'l${n++}',
      childId: 'c1',
      kind: kind,
      start: start,
      end: end,
      temperatureC: kind == LogKind.temperature ? 37.5 + n % 20 / 10 : null,
      medication: kind == LogKind.medication ? 'Ibuprofen' : '',
      dose: kind == LogKind.medication ? '2,5 ml' : '',
      diaper: kind == LogKind.diaper ? DiaperKind.both : null,
      stool: kind == LogKind.diaper ? StoolKind.soft : null,
      amountMl: kind == LogKind.bottle ? 120 : null,
      note: kind == LogKind.bottle ? 'Hat gut getrunken, etwas gespuckt.' : '',
    );
    final logs = [
      for (var d = 0; d < days; d++) ...[
        for (final h in [6, 10, 14, 18, 22])
          log(LogKind.temperature, DateTime(last.year, 11, 29 - d, h)),
        for (final h in [7, 15, 23])
          log(LogKind.medication, DateTime(last.year, 11, 29 - d, h)),
        for (final h in [8, 12, 16, 20]) ...[
          log(LogKind.diaper, DateTime(last.year, 11, 29 - d, h)),
          log(LogKind.bottle, DateTime(last.year, 11, 29 - d, h, 30)),
        ],
        log(
          LogKind.sleep,
          DateTime(last.year, 11, 29 - d, 19),
          end: DateTime(last.year, 11, 30 - d, 6),
        ),
      ],
    ];
    return buildDoctorReport(
      child: mia,
      logs: logs,
      period: ReportPeriod.lastDays(days, last),
      now: DateTime(2026, 11, 30, 9),
    );
  }

  Future<int> pages(WidgetTester tester, ReportText text) async {
    final pages = await tester.runAsync(() async {
      final doc = await doctorReportDocument(text);
      final bytes = await doc.save();
      expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
      expect(bytes.length, greaterThan(1000));
      return doc.document.pdfPageList.pages.length;
    });
    return pages!;
  }

  for (final language in ['de', 'en', 'es']) {
    testWidgets('a day on one page ($language)', (tester) async {
      useLanguage(language);
      final text = reportText(report(1), ReportSection.values.toSet());
      expect(text.tables, isNotEmpty);
      expect(await pages(tester, text), 1);
    });
  }

  testWidgets('a long period goes on over pages', (tester) async {
    final r = report(60);
    final all = reportText(r, ReportSection.values.toSet());
    // 300 readings in 60 rows, 180 doses, 240 notes …
    expect(r.doses, hasLength(180));
    final long = await pages(tester, all);
    expect(long, inInclusiveRange(14, 20));
    // Fewer parts, fewer pages.
    final fever = await pages(tester, reportText(r, {ReportSection.fever}));
    expect(fever, 2);
    expect(fever, lessThan(long));
  });

  testWidgets('a year fills more than the 20 pages the PDF package allows '
      'by default', (tester) async {
    final all = reportText(report(365), ReportSection.values.toSet());
    expect(await pages(tester, all), greaterThan(20));
  });

  testWidgets('very long texts are cut so that a row fits on a page', (
    tester,
  ) async {
    final text = ReportText(
      title: 'Bericht für den Arzt',
      child: 'Mia',
      about: const [],
      footer: 'Erstellt mit Famio',
      running: 'Mia',
      tables: [
        ReportTable(
          section: ReportSection.notes,
          columns: const ['Zeit', 'Eintrag', 'Notiz'],
          widths: const [1, 1, 3],
          rows: [
            for (var i = 0; i < 3; i++)
              [ReportCell('Mo'), ReportCell('Windel'), ReportCell('x' * 600)],
          ],
        ),
      ],
    );
    expect(await pages(tester, text), inInclusiveRange(1, 2));
    // What the report itself writes is cut before.
    final noted = buildDoctorReport(
      child: mia,
      logs: [
        ChildLog(
          id: 'long',
          childId: 'c1',
          kind: LogKind.diaper,
          start: DateTime(2026, 11, 24, 8),
          note: 'Sehr lange Notiz. ' * 1000,
        ),
      ],
      period: ReportPeriod.lastDays(7, DateTime(2026, 11, 29)),
      now: DateTime(2026, 11, 30),
    );
    final cell = reportText(noted, {
      ReportSection.notes,
    }).tables.single.rows.single.last;
    expect(cell.text.length, lessThan(700));
    expect(cell.text, endsWith('…'));
    expect(await pages(tester, reportText(noted, {ReportSection.notes})), 1);
  });
}
