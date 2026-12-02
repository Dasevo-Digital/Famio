import 'package:clock/clock.dart';
import 'package:famio_client/famio_client.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../app_state.dart';
import '../data/doctor_report.dart';
import '../data/family_data.dart';
import '../design/app_icons.dart';
import '../design/components.dart';
import '../design/palette.dart';
import '../l10n.dart';
import '../platform/pdf_handover.dart';
import '../widgets/data_builder.dart';
import 'deferred_sections.dart';

const _collections = {
  Collections.children,
  Collections.childEntries,
  Collections.childLogs,
  Collections.medications,
  Collections.medicationIntakes,
  'members',
};

/// The periods offered: the last days up to today, or dates of one's own.
enum _Range {
  days3(3),
  days7(7),
  days14(14),
  days30(30),
  custom(null);

  const _Range(this.days);

  final int? days;
}

/// Opens the report for the doctor (#342) for [child].
Future<void> showDoctorReport(BuildContext context, Child child) =>
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => DoctorReportScreen(childId: child.id),
      ),
    );

/// Where the log offers the report: a card under the latest entries.
class DoctorReportCard extends StatelessWidget {
  const DoctorReportCard({super.key, required this.child});

  final Child child;

  @override
  Widget build(BuildContext context) {
    final c = FamioColors.of(context);
    final theme = Theme.of(context);
    return SoftCard(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
      onTap: () => showDoctorReport(context, child),
      child: Row(
        children: [
          IconBlob(AppIcons.stethoscope, color: c.strong(FamioSection.kids)),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(tr.reportTitle, style: theme.textTheme.titleSmall),
                Text(tr.reportCardHint, style: theme.textTheme.bodySmall),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Icon(AppIcons.caretRight, color: c.inkSoft),
        ],
      ),
    );
  }
}

/// A summary of a child's log for a visit to the doctor: a period, the
/// parts to include, then a PDF made on this device to share or save.
class DoctorReportScreen extends StatefulWidget {
  const DoctorReportScreen({super.key, required this.childId});

  final String childId;

  @override
  State<DoctorReportScreen> createState() => _DoctorReportScreenState();
}

class _DoctorReportScreenState extends State<DoctorReportScreen> {
  var _range = _Range.days7;
  DateTimeRange? _custom;
  final _chosen = {...ReportSection.values};
  var _busy = false;

  ReportPeriod _period(DateTime today) => switch (_range) {
    _Range.custom when _custom != null => ReportPeriod(
      _custom!.start,
      _custom!.end,
    ),
    _ => ReportPeriod.lastDays(_range.days ?? 7, today),
  };

  Future<void> _pickRange(Child child, DateTime today) async {
    final initial =
        _custom ??
        DateTimeRange(start: DateUtils.addDaysToDate(today, -6), end: today);
    final (first, last) = datePickerRange(
      initial.start,
      child.birthDate,
      today,
      initial.end,
    );
    final range = await showDateRangePicker(
      context: context,
      firstDate: first,
      lastDate: last,
      initialDateRange: initial,
      helpText: tr.reportPickPeriod,
    );
    if (range == null || !mounted) return;
    setState(() {
      _custom = DateTimeRange(
        start: DateUtils.dateOnly(range.start),
        end: DateUtils.dateOnly(range.end),
      );
      _range = _Range.custom;
    });
  }

  Future<void> _create(BuildContext button, DoctorReport report) async {
    final messenger = ScaffoldMessenger.of(context);
    final files = AppScope.read(context).files;
    // The iPad anchors the share sheet to the button.
    final box = button.findRenderObject() as RenderBox?;
    final origin = box == null
        ? null
        : box.localToGlobal(Offset.zero) & box.size;
    setState(() => _busy = true);
    try {
      final bytes = await doctorReportPdf(reportText(report, _chosen));
      final done = await handOverPdf(
        bytes: bytes,
        fileName: reportFileName(report.child, report.made),
        dialogTitle: tr.reportTitle,
        tempDir: files?.tempDir,
        sharePositionOrigin: origin,
      );
      if (done == PdfHandover.saved) {
        messenger.showSnackBar(SnackBar(content: Text(tr.reportSaved)));
      }
    } on Object {
      // In the browser offline, the PDF part could not be fetched; or the
      // device could not write the copy.
      messenger.showSnackBar(SnackBar(content: Text(tr.reportFailed)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = FamioColors.of(context).strong(FamioSection.kids);
    final date = DateFormat.yMd(appLanguage);
    return DataBuilder(
      collections: _collections,
      builder: (context, engine) {
        final child = engine.child(widget.childId);
        if (child == null) {
          return SectionPage(
            section: FamioSection.kids,
            title: tr.reportTitle,
            body: Center(child: Text(tr.kidsChildNoLongerExists)),
          );
        }
        final now = clock.now();
        final today = DateUtils.dateOnly(engine.calendar.today(now));
        final period = _period(today);
        final report = doctorReportOf(engine, child, period, now: now);
        final empty = report.isEmptyFor(_chosen);
        return SectionPage(
          section: FamioSection.kids,
          title: tr.reportTitle,
          subtitle: child.name,
          maxBodyWidth: 720,
          body: ListView(
            padding: EdgeInsets.only(bottom: listBottomPadding(context)),
            children: [
              Text(tr.reportIntro),
              ListHeading(tr.reportPeriod),
              RadioGroup<_Range>(
                groupValue: _range,
                onChanged: (r) {
                  if (r == null) return;
                  if (r == _Range.custom) {
                    _pickRange(child, today);
                  } else {
                    setState(() => _range = r);
                  }
                },
                child: Column(
                  children: [
                    for (final r in _Range.values)
                      RadioListTile<_Range>(
                        contentPadding: EdgeInsets.zero,
                        value: r,
                        title: Text(
                          r.days == null
                              ? tr.reportOwnPeriod
                              : tr.reportLastDays(r.days!),
                        ),
                      ),
                  ],
                ),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(AppIcons.calendarRange),
                title: Text(
                  '${date.format(period.first)} – ${date.format(period.last)}',
                ),
                subtitle: Text(tr.reportDays(period.days)),
                // Dates of one's own can be changed again.
                trailing: _range == _Range.custom
                    ? const Icon(AppIcons.pencilSimple)
                    : null,
                onTap: _range == _Range.custom
                    ? () => _pickRange(child, today)
                    : null,
              ),
              ListHeading(tr.reportContents),
              for (final s in ReportSection.values)
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _chosen.contains(s),
                  title: Text(s.label),
                  subtitle: Text(tr.reportEntries(report.count(s))),
                  onChanged: (on) => setState(
                    () => on ?? false ? _chosen.add(s) : _chosen.remove(s),
                  ),
                ),
              const SizedBox(height: 12),
              if (empty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text(tr.reportNothing),
                ),
              if (_busy)
                const Padding(
                  padding: EdgeInsets.only(bottom: 12),
                  child: LinearProgressIndicator(),
                ),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: Builder(
                  builder: (button) => ColorButton(
                    label: tr.reportCreate,
                    icon: AppIcons.filePdf,
                    color: color,
                    onPressed: _busy || empty
                        ? null
                        : () => _create(button, report),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Text(tr.reportPrivacy, style: theme.textTheme.bodySmall),
            ],
          ),
        );
      },
    );
  }
}
