import 'collections.dart';
import 'notice_target.dart';
import 'sync_record.dart';

/// The first year of an appointment: Apple writes birthdays without a year as
/// those of 1604, one on 31 December ends in 1605, and a memorial day may be
/// older than anybody in the family.
const firstAppointmentYear = 1600;

/// Whether the dates of an appointment or a task are in years a calendar
/// knows (#717): one at the edge of what a date can hold broke the calendar
/// for everybody who saw it. Dates that cannot be read count as none, as in
/// the models.
bool datesInRange(SyncRecord record) {
  final data = record.data;
  switch (record.collection) {
    case Collections.events:
      final rule = data['recurrence'];
      return _appointment(data['start']) &&
          _appointment(data['end']) &&
          // Calendar apps write 9999 for a series without an end.
          (rule is! Map ||
              _year(rule['until'], from: firstAppointmentYear, to: 9999)) &&
          switch (data['exceptions']) {
            final List<Object?> days => days.every(_appointment),
            _ => true,
          };
    case Collections.externalEvents:
      // From calendars elsewhere, which Famio only shows: all it can count.
      return _year(data['start'], from: 1, to: 9999) &&
          _year(data['end'], from: 1, to: 9999);
    case Collections.tasks:
      return [
        'due',
        'remindAt',
        'completedAt',
        'createdAt',
      ].every((field) => _year(data[field]));
    default:
      return true;
  }
}

bool _appointment(Object? value) => _year(value, from: firstAppointmentYear);

bool _year(
  Object? value, {
  int from = NoticeTarget.firstYear,
  int to = NoticeTarget.lastYear,
}) {
  final date = value is String ? DateTime.tryParse(value) : null;
  return date == null || (date.year >= from && date.year <= to);
}
