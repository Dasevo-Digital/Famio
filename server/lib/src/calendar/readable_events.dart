import 'package:famio_shared/famio_shared.dart';

/// The appointments among [records], with their record, in [timeZone]. One
/// that cannot be read – stored before the server looked at the years
/// (#717), or with a field of another kind – is left out: it must not take
/// the whole calendar with it.
Iterable<(CalendarEvent, SyncRecord)> readableEvents(
  Iterable<SyncRecord> records, {
  String? timeZone,
}) sync* {
  for (final r in records) {
    final event = readableEvent(r, timeZone: timeZone);
    if (event != null) yield (event, r);
  }
}

/// The appointment [r], or null if it cannot be read.
CalendarEvent? readableEvent(SyncRecord r, {String? timeZone}) {
  if (!datesInRange(r)) return null;
  try {
    return CalendarEvent.fromRecord(r).inTimeZone(timeZone);
    // What a wrong field leads to, whichever it is.
    // ignore: avoid_catching_errors
  } on TypeError {
    return null;
    // ignore: avoid_catching_errors
  } on ArgumentError {
    return null;
  } on FormatException {
    return null;
  }
}
