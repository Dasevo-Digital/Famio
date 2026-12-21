import 'package:famio_client/famio_client.dart' show daysBetween;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'l10n.dart';

/// "Heute", "Morgen", "Gestern" or e.g. "Fr, 2. Okt." (with year if not
/// the current one).
String dayLabel(DateTime day, {DateTime? now}) {
  final today = DateUtils.dateOnly(now ?? DateTime.now());
  final diff = daysBetween(today, day);
  return switch (diff) {
    0 => tr.commonToday,
    1 => tr.commonTomorrow,
    -1 => tr.commonYesterday,
    _ when day.year == today.year => DateFormat.MMMEd(appLanguage).format(day),
    _ => DateFormat.yMMMEd(appLanguage).format(day),
  };
}

String timeLabel(DateTime t) => DateFormat.jm(appLanguage).format(t);

String dateTimeLabel(DateTime t) => '${dayLabel(t)}, ${timeLabel(t)}';

/// [value] with [digits] decimals and the decimal mark of the app's
/// language ("1,5" in German and Spanish, "1.5" in English).
String decimal(num value, [int digits = 1]) {
  final text = value.toStringAsFixed(digits);
  return appLanguage == 'en' ? text : text.replaceAll('.', ',');
}

/// [value] as it is, with at most [digits] decimals and none that are zero
/// ("3,45", "20"): for input fields, whose text is saved again, and for
/// measurements (#653).
String exact(num value, [int digits = 3]) {
  final text = value.toStringAsFixed(digits);
  return decimalMark(
    text.contains('.') ? text.replaceFirst(RegExp(r'\.?0+$'), '') : text,
  );
}

/// The number typed in a field: digits with at most one decimal separator.
/// Null for anything else ("20 Stück", "-3"), to be told, not dropped.
double? plainNumber(String text) =>
    RegExp(r'^\d+([.,]\d+)?$').hasMatch(text.trim())
    ? double.parse(text.trim().replaceAll(',', '.'))
    : null;

/// Short name of the ISO [weekday] (1 = Monday) in the app's language,
/// without the abbreviation dot ("Mo", "Mon", "lun").
String weekdayShort(int weekday) => DateFormat.E(
  appLanguage,
).format(DateTime(2024, 1, weekday)).replaceAll('.', '');

/// Full name of the ISO [weekday] (1 = Monday) in the app's language.
String weekdayLong(int weekday) =>
    DateFormat.EEEE(appLanguage).format(DateTime(2024, 1, weekday));

/// Short names of Monday to Sunday (or the first [count] days).
List<String> weekdaysShort([int count = 7]) => [
  for (var d = 1; d <= count; d++) weekdayShort(d),
];

/// [number] (as Dart writes it) with the decimal mark of the app's
/// language.
String decimalMark(String number) =>
    appLanguage == 'en' ? number : number.replaceAll('.', ',');
