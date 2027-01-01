// l10n-file: Wörter, nach denen der Termin-Leser sucht
/// Finds appointments in free text (a letter from school, an invitation, an
/// e-mail) in German, English and Spanish:
///
/// - dates like "12.10.", "12.10.2026", "12. Oktober", "October 12, 2026",
///   "12th October", "12 de octubre", "10/12/2026", "2026-10-12";
/// - ranges like "12.–16.10.", "vom 12. bis 16. Oktober", "October 19 to
///   30", "del 19 al 30 de octubre";
/// - times like "14:30 Uhr", "um 9 Uhr", "8–12 Uhr", "2:30 pm",
///   "10 am – 12 pm", "18:00 h", "de 8 a 12 h", "a las 9 de la mañana".
///
/// What is ambiguous ("10/12/2026", a bare "am" after a number) follows the
/// language the text is written in, else the app's. The title is what is
/// left of the line, else the line before. Everything stays on the device.
library;

import 'package:famio_client/famio_client.dart';

import '../l10n.dart';

class EventSuggestion {
  const EventSuggestion({
    required this.title,
    required this.start,
    required this.end,
    required this.allDay,
    required this.line,
    this.location = '',
  });

  final String title;
  final DateTime start;

  /// Exclusive for all-day suggestions (the day after the last day).
  final DateTime end;
  final bool allDay;

  /// The text line it came from, to show next to the suggestion.
  final String line;

  /// What a line like "Ort: Aula" says near the date.
  final String location;
}

const _months = {
  // German
  'januar': 1,
  'jan': 1,
  'jänner': 1,
  'februar': 2,
  'feb': 2,
  'märz': 3,
  'maerz': 3,
  'mär': 3,
  'mrz': 3,
  'april': 4,
  'apr': 4,
  'mai': 5,
  'juni': 6,
  'jun': 6,
  'juli': 7,
  'jul': 7,
  'august': 8,
  'aug': 8,
  'september': 9,
  'sept': 9,
  'sep': 9,
  'oktober': 10,
  'okt': 10,
  'november': 11,
  'nov': 11,
  'dezember': 12,
  'dez': 12,
  // English
  'january': 1,
  'february': 2,
  'march': 3,
  'mar': 3,
  'may': 5,
  'june': 6,
  'july': 7,
  'october': 10,
  'oct': 10,
  'december': 12,
  'dec': 12,
  // Spanish
  'enero': 1,
  'ene': 1,
  'febrero': 2,
  'marzo': 3,
  'abril': 4,
  'abr': 4,
  'mayo': 5,
  'junio': 6,
  'julio': 7,
  'agosto': 8,
  'ago': 8,
  'septiembre': 9,
  'setiembre': 9,
  'octubre': 10,
  'noviembre': 11,
  'diciembre': 12,
  'dic': 12,
};

final _monthWords =
    (_months.keys.toList()..sort((a, b) => b.length.compareTo(a.length))).join(
      '|',
    );

/// Joins the two ends of a range: "12.–16.", "12 bis 16", "19 to 30",
/// "del 19 al 30".
const _to = r'(?:-|–|—|bis|to|through|until|till|al|a)';

/// "12.10.2026", "12.10.26", "12.10." with an optional range start
/// ("12.–16.10.", "12. bis 16.10.").
final _numeric = RegExp(
  r'(?<!\d)(?:(\d{1,2})\.?\s*(?:-|–|—|bis)\s*)?(\d{1,2})\.(\d{1,2})\.(\d{4}|\d{2})?(?!\d)',
);

/// Words that announce a date, so that the numbers after them are one.
const _announced =
    r'(?:\b(?:am|den|vom|bis|montag|dienstag|mittwoch|donnerstag|freitag'
    r'|samstag|sonntag|mo|di|mi|do|fr|sa|so)\.?|,)';

/// "13. 11. 2026", "13.11. 2026": printed letters and recognised text put
/// spaces into dates. Without a year only after [_announced], because "1. 2.
/// Klasse" is none.
final _spacedDate = RegExp(
  r'(?<![\d.])(\d{1,2})\.[ \t]*(\d{1,2})\.[ \t]*(\d{4})(?!\d)'
  '|(?<=$_announced[ \\t]+)(\\d{1,2})\\.[ \\t]+(\\d{1,2})\\.(?!\\d)',
  caseSensitive: false,
);

/// "Di 24.11": the last dot left out. Only after [_announced] and not before
/// "Uhr": "10.15" alone is a time.
final _bareDate = RegExp(
  '(?<=$_announced[ \\t]+)(\\d{1,2})\\.(\\d{1,2})(?![\\d.:]|[ \\t]*uhr)',
  caseSensitive: false,
);

/// A sentence broken just before its date: "… am Freitag, den" and then
/// "13. November …".
final _brokenBeforeDate = RegExp(
  r'(?:\b(?:am|den|vom)|\b(?:montag|dienstag|mittwoch|donnerstag|freitag'
  r'|samstag|sonntag),)$',
  caseSensitive: false,
);

/// A line that goes on with the time of the line before: "um 19:30 Uhr im
/// Raum 12".
final _startsWithTime = RegExp(
  r'^(?:(?:um|ab|gegen|von)\s+)?\d{1,2}(?:[:.]\d{2})?\s*uhr\b'
  r'|^(?:um|ab|gegen|von)\s+\d{1,2}[:.]\d{2}\b',
  caseSensitive: false,
);

/// "10/12/2026" (day or month first, see [extractEvents]) and
/// "2026-10-12". Without a year only after "on", "el" and the like ("on
/// 10/16", "el 16/10"): "1/2" alone is rather half of something.
final _slashed = RegExp(
  r'(?<![\d/])(\d{1,2})/(\d{1,2})/(\d{4}|\d{2})(?![\d/])'
  r'|(?<!\d)(\d{4})-(\d{2})-(\d{2})(?!\d)'
  r'|(?<=\b(?:on|the|from|to|until|el|del|al|desde|hasta)\s+)(\d{1,2})/(\d{1,2})(?![\d/])',
  caseSensitive: false,
);

/// Day first: "12. Oktober 2026", "vom 12. bis 16. Okt.", "12th of
/// October", "12 de octubre de 2026", "del 19 al 30 de octubre".
final _named = RegExp(
  '(?<!\\d)(?:(\\d{1,2})(?:\\.|st|nd|rd|th)?\\s*$_to\\s*)?'
  '(\\d{1,2})(?:\\.|st|nd|rd|th)?\\s*(?:de\\s+|of\\s+)?'
  '($_monthWords)\\.?(?![a-zäöüß])(?:,?\\s*(?:de\\s+)?(\\d{4}))?',
  caseSensitive: false,
);

/// Month first: "October 12, 2026", "Oct. 12th", "October 19 to 30".
final _monthFirst = RegExp(
  '(?<![a-zäöüß])($_monthWords)\\.?\\s+(\\d{1,2})(?:st|nd|rd|th)?(?![\\d:.]\\d|\\d)'
  '(?:\\s*$_to\\s*(\\d{1,2})(?:st|nd|rd|th)?(?!\\d))?(?:,?\\s*(\\d{4}))?',
  caseSensitive: false,
);

/// The units after an hour: "Uhr", Spanish "h" or "horas".
const _unit = r'(?:Uhr|h\b|hrs?\b|horas?\b)';

/// "2:30 pm", "10 am – 12 pm", "5:30 - 7 pm".
final _meridiem = RegExp(
  r'(?<![\d.:])(\d{1,2})(?:[:.](\d{2}))?\s*(?:([ap])\.?\s?m\b\.?)?'
  r'\s*(?:-|–|—|to|until|till)\s*(\d{1,2})(?:[:.](\d{2}))?\s*([ap])\.?\s?m\b\.?'
  r'|(?<![\d.:])(\d{1,2})(?:[:.](\d{2}))?\s*([ap])\.?\s?m\b\.?',
  caseSensitive: false,
);

/// "8–12 Uhr", "de 8 a 12 h", "14:30", "14.30 Uhr", "von 8:00 bis 12:30",
/// "9 Uhr", "18 h".
final _time = RegExp(
  '(?<![\\d.])(\\d{1,2})(?:[:.](\\d{2}))?\\s*$_unit?\\s*$_to\\s*(\\d{1,2})(?:[:.](\\d{2}))?\\s*$_unit'
  '|(?<![\\d.])(\\d{1,2})[:.](\\d{2})(?!\\.)(?:\\s*$_unit)?(?:\\s*$_to\\s*(\\d{1,2})[:.](\\d{2})(?!\\.))?'
  '|(?<![\\d.])(\\d{1,2})\\s*$_unit',
  caseSensitive: false,
);

/// "halb vier", "Viertel nach 3", "half past 3", "a las 3 y media": times
/// as people say them, written as the patterns above expect them. [evening]:
/// what stands around [text] says that it is in the evening.
String _spokenTimes(String text, {bool evening = false}) {
  int? hour(String word) => int.tryParse(word) ?? _hours[word.toLowerCase()];
  String said(int minutes, Match m, String after) => _spoken(
    minutes,
    text,
    after,
    evening: evening,
    until: _goesUntil.matchAsPrefix(m.input, m.end),
  );
  return text
      // "von 3 bis halb 5": then the three is as loosely said.
      .replaceAllMapped(_untilSpoken, (m) {
        final h = int.parse(m[1]!);
        return h < 1 || h > 11
            ? m[0]!
            : '${_spoken(h * 60, text, ' Uhr', evening: evening)}${m[2]}';
      })
      .replaceAllMapped(_spokenGerman, (m) {
        final h = hour(m[2]!);
        if (h == null || h < 1 || h > 24) return m[0]!;
        final minutes = switch (m[1]!.toLowerCase().replaceAll(' ', '')) {
          'halb' => -30,
          'dreiviertel' || 'viertelvor' => -15,
          _ => 15,
        };
        return said(h * 60 + minutes, m, ' Uhr');
      })
      .replaceAllMapped(_spokenEnglish, (m) {
        final h = hour(m[2]!);
        if (h == null || h < 1 || h > 12) return m[0]!;
        final minutes = switch (m[1]!.toLowerCase().split(' ').first) {
          'half' => 30,
          _ => m[1]!.toLowerCase().endsWith('past') ? 15 : -15,
        };
        return said(h * 60 + minutes, m, m[3] ?? '');
      })
      .replaceAllMapped(_spokenSpanish, (m) {
        final h = hour(m[1]!);
        if (h == null || h < 1 || h > 24) return m[0]!;
        final minutes = switch (m[2]!.toLowerCase().split(' ').last) {
          'media' => 30,
          _ => m[2]!.toLowerCase().startsWith('y') ? 15 : -15,
        };
        return 'a las ${said(h * 60 + minutes, m, '')}';
      })
      .replaceAllMapped(_shiftThenHours, _withUnit)
      .replaceAllMapped(_hoursThenShift, _withUnit);
}

/// The hours of a night shift with the "h" [_time] looks for, if they go on
/// past midnight ("Nachtdienst 22 bis 6", not "Nachtdienst 3 bis 4 Leute").
String _withUnit(Match m) {
  int at(int group) =>
      int.parse(m[group]!) * 60 + int.parse(m[group + 1] ?? '0');
  final (start, end) = (at(1), at(3));
  final over = start >= 17 * 60 && start < 24 * 60
      ? end <= _noon
      : start >= 6 * 60 && start < _noon && end <= start;
  return over ? '${m[0]} h' : m[0]!;
}

/// "15:30" for [minutes] after midnight or noon: half past three is in the
/// afternoon, half past seven in the morning, unless [text] or [evening] say
/// otherwise, or the hour it goes on [until] ("halb 5 bis 14 Uhr"). From six
/// on it can be either; written "6" means the morning.
String _spoken(
  int minutes,
  String text,
  String after, {
  bool evening = false,
  Match? until,
}) {
  var at = minutes < 0 ? minutes + 24 * 60 : minutes;
  final marked = RegExp(
    r'\s*[ap]\.?\s?m\b',
    caseSensitive: false,
  ).hasMatch(after);
  if (!marked && at < _noon) {
    final later = _night.hasMatch(text)
        ? at >= 8 * 60
        : (at < 6 * 60 && !_morning.hasMatch(text)) ||
              _evening.hasMatch(text) ||
              (evening && !_morning.hasMatch(text));
    if (later) at += _noon;
    if (until != null) {
      final end = int.parse(until[1]!) * 60 + int.parse(until[2] ?? '0');
      if (later && end >= _noon && at >= end && at - _noon < end) at -= _noon;
    }
  }
  return '${at ~/ 60}:${(at % 60).toString().padLeft(2, '0')}$after';
}

const _noon = 12 * 60;

const _shift =
    r'(?<![a-zäöüßáéíóúñ])(?:nacht(?:schicht|dienst|wache)|night (?:shift|duty)'
    r'|turno (?:de noche|nocturno)|guardia (?:de noche|nocturna))'
    r'(?![a-zäöüßáéíóúñ])';
const _shiftRange =
    '(\\d{1,2})(?:[:.](\\d{2}))?(?:\\s*$_unit)?\\s*$_to'
    '\\s*(\\d{1,2})(?:[:.](\\d{2}))?';

/// "Nachtdienst 22 bis 6", "9-5 night shift": hours without "Uhr" (#695).
final _shiftThenHours = RegExp(
  '$_shift[:,]?\\s*(?:(?:von|from|de)\\s+)?$_shiftRange'
  '(?![\\d:.]|\\s*(?:$_unit|[ap]\\.?\\s?m\\b))',
  caseSensitive: false,
);
final _hoursThenShift = RegExp(
  '(?<![\\d.:])$_shiftRange(?=\\s+$_shift)',
  caseSensitive: false,
);

/// What a time said in words goes on until: "bis 14 Uhr", "to 17:00".
final _goesUntil = RegExp(
  '(?:\\s*uhr)?\\s*$_to\\s*(?:las?\\s+)?(\\d{1,2})(?:[:.](\\d{2}))?(?!\\d)',
  caseSensitive: false,
);

/// "3 bis" before "halb 5": the hour and what follows it.
final _untilSpoken = RegExp(
  r'(?<![\d.:/])(?<!(?:halb|viertel|nach|vor)\s+)([1-9]|1[01])(?:\s*uhr)?'
  r'(\s*(?:bis|-|–|—)\s*)'
  r'(?=(?:halb|dreiviertel|viertel nach|viertel vor)\s)',
  caseSensitive: false,
);

const _hours = {
  'ein': 1, 'eins': 1, 'zwei': 2, 'drei': 3, 'vier': 4, 'fünf': 5, //
  'sechs': 6, 'sieben': 7, 'acht': 8, 'neun': 9, 'zehn': 10, //
  'elf': 11, 'zwölf': 12, //
  'one': 1, 'two': 2, 'three': 3, 'four': 4, 'five': 5, 'six': 6, //
  'seven': 7, 'eight': 8, 'nine': 9, 'ten': 10, 'eleven': 11, //
  'twelve': 12, //
  'una': 1, 'dos': 2, 'tres': 3, 'cuatro': 4, 'cinco': 5, 'seis': 6, //
  'siete': 7, 'ocho': 8, 'nueve': 9, 'diez': 10, 'once': 11, 'doce': 12, //
};

final _spokenGerman = RegExp(
  r'(?<![a-zäöüß])(halb|dreiviertel|viertel nach|viertel vor)\s+'
  r'(\d{1,2}(?![\d:.]|\s*(?:stunden?|jahren?|jahre|l|kg)\b)'
  r'|eins|zwei|drei|vier|fünf|sechs|sieben|acht|neun|zehn|elf|zwölf)'
  r'(?:\s*uhr\b)?(?![a-zäöüß])',
  caseSensitive: false,
);
final _spokenEnglish = RegExp(
  r'\b(half past|(?:a\s+)?quarter past|(?:a\s+)?quarter to)\s+'
  r'(\d{1,2}(?![\d:.])'
  r'|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve)\b'
  r'(\s*[ap]\.?\s?m\b\.?)?',
  caseSensitive: false,
);
final _spokenSpanish = RegExp(
  r'\ba las? (\d{1,2}'
  r'|una|dos|tres|cuatro|cinco|seis|siete|ocho|nueve|diez|once|doce)'
  r'\s+(y media|y cuarto|menos cuarto)\b',
  caseSensitive: false,
);

/// Words that put a time before noon or after it.
final _morning = RegExp(
  r'(?<![a-zäöüßñ])(?:früh(?:s|schicht|dienst)?|morgens|vormittags?'
  r'|heute morgen|(?:early|morning) shift|in the morning|de la mañana'
  r'|madrugada)(?![a-zäöüßñ])',
  caseSensitive: false,
);

/// Eight to twelve is late then, one to six early.
final _night = RegExp(
  r'(?<![a-zäöüßñ])(?:(?:heute|morgen|in der|diese)\s+nacht|nachts'
  r'|nachtschicht|nachtdienst|nachtwache|at night|night (?:shift|duty)'
  r'|turno (?:de noche|nocturno)|guardia (?:de noche|nocturna))'
  r'(?![a-zäöüßñ])',
  caseSensitive: false,
);
final _evening = RegExp(
  r'abend|nachmittag|in the (?:evening|afternoon)|tonight|de la (?:tarde|noche)',
  caseSensitive: false,
);

/// Spanish "a las 6 de la tarde".
final _aLas = RegExp(
  '\\ba las? (\\d{1,2})(?:[:.](\\d{2}))?(?:\\s*$_unit)?'
  '(?:\\s*(?:de|por) la (mañana|tarde|noche))?',
  caseSensitive: false,
);

final _weekday = RegExp(
  r'(?<![a-zäöüßáéíóúñ])(?:montag|dienstag|mittwoch|donnerstag|freitag|samstag|sonntag'
  r'|monday|tuesday|wednesday|thursday|friday|saturday|sunday'
  r'|lunes|martes|miércoles|miercoles|jueves|viernes|sábado|sabado|domingo)'
  r'(?![a-zäöüßáéíóúñ])\.?,?',
  caseSensitive: false,
);

/// "Fr, 16.10.", "Mo. 3.11.", "Fri, Oct 16": short weekdays only before
/// a date, so "to do" stays in a title.
final _shortWeekday = RegExp(
  r'(?<![A-Za-zäöüß])(?:Mo|Di|Mi|Do|Fr|Sa|So|Mon|Tue|Tues|Wed|Thu|Thurs|Fri|Sat|Sun)'
  r'(?:\.,?|,|(?=\s+\d))',
);

/// Small words left around a title once the date is gone.
const _fillers = {
  'on',
  'at',
  'from',
  'to',
  'until',
  'the',
  'of',
  'and',
  'el',
  'la',
  'las',
  'los',
  'del',
  'al',
  'de',
  'desde',
  'hasta',
  'a',
  'y',
  'und',
};

/// What stands in front of the facts of an invitation: never its title.
const _labels = [
  // German
  'einlass',
  'datum', 'termin', 'wann', 'tag', 'zeit', 'uhrzeit', 'beginn', 'start',
  'ende', 'wo', 'ort', 'treffpunkt',
  // English
  'date', 'when', 'time', 'where', 'starts', 'venue', 'place',
  // Spanish
  'fecha', 'cuándo', 'cuando', 'hora', 'día', 'dia', 'dónde', 'donde',
  'lugar',
];

/// Labels that say what the event is, and where.
const _titleLabels =
    'was|veranstaltung|anlass|thema|betreff|titel|what|event|subject|qué'
    '|evento|asunto|título';
const _placeLabels = 'ort|wo|treffpunkt|where|venue|place|lugar|dónde|donde';

/// After a label: a colon the recognition may have read as another mark, or
/// the gap to the next column of a form.
const _afterLabel = r'(?:\s*[:.;]\s*|\s{2,})';

/// "Ort: Aula", also without its colon: a line that is no title.
final _labelled = RegExp(
  '^(?:${_labels.join('|')}|$_titleLabels)$_afterLabel'
  r'|^(?:ort|wo|was|wann|datum|uhrzeit)\s',
  caseSensitive: false,
);

/// "Was: Sommerfest", "Veranstaltung   Sommerfest", "Was Sommerfest".
final _titleLine = RegExp(
  '^(?:$_titleLabels)$_afterLabel(.+)\$|^was\\s+(.+)\$',
  caseSensitive: false,
);

/// "Ort: Aula", "Ort   Aula", "Ort Aula": where it takes place.
final _placeLine = RegExp(
  '^(?:$_placeLabels)$_afterLabel(.+)\$'
  r'|^(?:ort|wo)\s+(?!ist\b|sind\b)(.+)$',
  caseSensitive: false,
);

/// "Hauptstraße 12", "12345 Musterstadt".
final _address = RegExp(
  r'(?<!\d)\d{5}\s+\p{L}'
  r'|(?:straße|strasse|str\.|weg|allee|gasse|platz|ring|damm)\s*\d+',
  unicode: true,
  caseSensitive: false,
);

/// Phone, mail, web and bank details.
final _contact = RegExp(
  r'^(?:tel|telefon|fax|mobil|handy|e-?mail|www|web|iban|bic)\b'
  r'|https?://|\S@\S|(?<!\d)0\d{2,5}[ /-]?\d{4,}',
  caseSensitive: false,
);

final _greeting = RegExp(
  r'^(?:liebe|lieber|sehr geehrte|hallo|guten tag|dear|hello|hi\b|querid'
  r'|estimad|hola)',
  caseSensitive: false,
);

/// Words that tell a line is about an event ...
final _eventWord = RegExp(
  r'fest|feier|geburtstag|abend|umzug|basar|markt|ausflug|fahrt|treffen'
  r'|training|turnier|konzert|aufführung|vorstellung|sprechtag|sprechstunde'
  r'|versammlung|konferenz|kurs|party|einladung|termin|untersuchung|impfung'
  r'|praxis|\bdr\.|invitation|meeting|appointment|birthday|trip|outing'
  r'|festival|concert|recital|excursi|reunión|cita|cumpleaños|fiesta'
  r'|concierto',
  caseSensitive: false,
);

/// ... or a place, also when nothing labels it.
final _placeWord = RegExp(
  r'schule|kita|kindergarten|aula|halle|saal|zentrum|schulhof|klinik'
  r'|haus\b|heim\b|gasthof|gaststätte|restaurant|hotel|museum|bibliothek'
  r'|bücherei|schwimmbad|hallenbad|freibad|spielplatz|sportplatz|stadtpark'
  r'|kirche|stadion|school|hall\b|escuela|colegio|centro\b|sala\b',
  caseSensitive: false,
);

/// Whether [text] is about an event. Only what comes before "am", "im" … :
/// the "Festhalle am Markt" is no market. German compounds are what they end
/// in: a "Festhalle" is a hall, a "Kindergartenfest" a party.
bool _namesEvent(String text) => text
    .split(RegExp(r'\s(?:am|im|in|an|auf|at|en)\s', caseSensitive: false))
    .first
    .split(RegExp(r'[\s-]+'))
    .any((word) {
      int last(RegExp r) => r.allMatches(word).lastOrNull?.start ?? -1;
      return last(_eventWord) > last(_placeWord);
    });

/// "Ihr nächster Termin:" announces a date and says nothing about it.
final _justADate = RegExp(
  r'^(?:(?:ihr|ihre|dein|deine|unser|unsere|der|die|nächste[rns]?|neue[rns]?'
  r'|folgende[rns]?|your|our|next|new|the|su|tu|próxim[oa]|nuev[oa])\s+)*'
  r'(?:termin|termine|datum|appointment|date|event|cita|fecha|evento)$',
  caseSensitive: false,
);

/// A line that ends like a sentence tells something, it names nothing.
final _statement = RegExp(r'[.!?]\s*$');

/// "Auf dem Schulhof am 13.11." says where, not what.
final _placeStart = RegExp(
  r'^(?:im|in der|in dem|auf dem|auf der|an der|at the|en el|en la)\s',
  caseSensitive: false,
);

/// What ends a line of a sentence but no title: "findet statt", "ist".
final _trailingVerb = RegExp(
  r'(?:\s+(?:findet|finden|statt|ist|sind|beginnt|startet'
  r'|is|are|starts|será|serán|es|son))+$',
  caseSensitive: false,
);

/// The same at the start: "findet der Elternabend statt".
final _leadingVerb = RegExp(r'^(?:findet|finden)\s+', caseSensitive: false);

/// The first sentence when another follows. Short words before the dot are
/// rather abbreviations ("Dr. Muster").
final _firstSentence = RegExp(
  r'^(.*?[\p{L}\d]{4,})[.!?]\s+\p{Lu}',
  unicode: true,
);

/// The language [text] is most likely written in (de, en or es), else
/// [fallback]: by small words every letter uses.
String guessLanguage(String text, {required String fallback}) {
  const words = {
    'de': {
      'der',
      'die',
      'das',
      'und',
      'uhr',
      'am',
      'um',
      'vom',
      'bis',
      'mit',
      'für',
      'ist',
      'findet',
      'statt',
      'liebe',
      'wir',
      'ihr',
      'eltern',
    },
    'en': {
      'the',
      'and',
      'at',
      'on',
      'from',
      'with',
      'for',
      'is',
      'will',
      'be',
      'dear',
      'we',
      'you',
      'parents',
      'pm',
    },
    'es': {
      'el',
      'la',
      'los',
      'las',
      'del',
      'y',
      'con',
      'para',
      'es',
      'será',
      'queridos',
      'queridas',
      'padres',
      'familias',
      'horas',
      'nos',
    },
  };
  final counts = {for (final l in words.keys) l: 0};
  for (final w in text.toLowerCase().split(RegExp(r'[^a-zäöüßáéíóúñ]+'))) {
    for (final MapEntry(key: l, value: set) in words.entries) {
      if (set.contains(w)) counts[l] = counts[l]! + 1;
    }
  }
  final best = counts.entries.reduce((a, b) => b.value > a.value ? b : a);
  final tie = counts.values.where((c) => c == best.value).length > 1;
  return best.value == 0 || tie ? fallback : best.key;
}

/// One action extracted from a letter. An ambiguous deadline stays unset.
class LetterTaskSuggestion {
  const LetterTaskSuggestion(this.title, this.line, this.due);

  final String title;
  final String line;
  final DateTime? due;
}

/// Word edges for the letter patterns: `\b` only knows ASCII letters, so
/// "überweisen" would never start a word.
const _letterWordStart = r'(?<![a-zäöüßáéíóúñ0-9_])';
const _letterWordEnd = r'(?![a-zäöüßáéíóúñ0-9_])';

final _letterAction = RegExp(
  '$_letterWordStart(?:einverständnis(?:erklärung)?|rückmeldung'
  '|anmeldeschluss|abgabefrist|abgeben|zurückgeben|zurücksenden|einreichen'
  '|unterschreiben|überweisen|bezahlen|anmelden|bestätigen|mitteilen'
  r'|geben\s+sie|senden\s+sie'
  '|return|submit|sign|pay|register|reply|respond|rsvp'
  '|entregar|devolver|firmar|pagar|inscribirse|confirmar|responder'
  '|autorización|plazo de entrega)$_letterWordEnd',
  caseSensitive: false,
);

final _letterDeadline = RegExp(
  r'\b(?:bis(?:\s+spätestens)?|spätestens(?:\s+am)?'
  r'|no later than|due(?:\s+by|\s+on)?|by|antes\s+del?|hasta)\b',
  caseSensitive: false,
);

/// The small words between "bis" and its day: "bis zum 20.11.".
final _letterDueFiller = RegExp(
  r'\s*(?:(?:zum|zur|den|dem|the)\s+)*',
  caseSensitive: false,
);

/// An "am" date is a deadline only with a definite hand-in action.
final _letterHandIn = RegExp(
  r'\b(?:abgeben|einreichen|zurückgeben|zurücksenden)\b'
  r'|\bgeben\s+sie\b.*\b(?:ab|zurück)\b'
  r'|\breichen\s+sie\b.*\bein\b'
  r'|\b(?:senden|schicken)\s+sie\b.*\bzurück\b',
  caseSensitive: false,
);

final _letterOn = RegExp(r'\bam\b', caseSensitive: false);
final _letterOptional = RegExp(
  r'\b(?:kann|können|könnt|könnte|könnten)\b',
  caseSensitive: false,
);
final _letterDayPrefix = RegExp(r'^(?:am|on|el)\s+', caseSensitive: false);

/// What may join a weekday to its date: "Freitag, den 20.11.2026".
final _letterDayJoin = RegExp(
  r',?\s*(?:(?:den|dem|the|el)\s+)?',
  caseSensitive: false,
);

/// A comma can introduce a request as well as belong to a date.
final _letterClause = RegExp(
  r';[ \t]+|[,!.?][ \t]+(?=(?:bitte|please|por favor|geben\s+sie'
  r'|reichen\s+sie|senden\s+sie|einverständnis(?:erklärung)?|rückmeldung'
  r'|return|submit|reply|rsvp|entregar|devolver)\b)',
  caseSensitive: false,
);

/// Where the deadline after "bis" ends and the line goes on: a reason
/// ("damit", "so that"), a colon, a comma, "und" before another date or the
/// end of a sentence.
final _letterStop = RegExp(
  r'(?<why>(?:\s*,)?\s+(?:damit|sodass|so\s+dass|weil|so\s+that|because'
  '|para\\s+que|porque)$_letterWordEnd\\s*)'
  // Not inside "12:00" or "12,50".
  r'|(?<hard>\s*;\s*|\s*:(?!\d)\s*)'
  r'|(?<comma>\s*,(?!\d)\s*|(?<!\d),\s*)'
  r'|(?<and>\s+(?:und|and|y|sowie)\s+)'
  r'|(?<end>(?<=[a-zäöüßáéíóúñ]{4})[.!?]\s*)',
  caseSensitive: false,
);

final _letterAlternatives = RegExp(
  r'\s+(?:oder|or|o|u)\s+',
  caseSensitive: false,
);

final _letterPolite = RegExp(
  r'^(?:bitte|please|por favor)[,\s]+',
  caseSensitive: false,
);

/// Where the day [text] starts with ends ("20.11.", "Freitag", "Freitag,
/// den 20.11.2026"), or null when it starts with none.
int? _letterDayEnd(String text, DateTime today, String language) {
  final line = text.trimLeft();
  final offset = text.length - line.length;
  final prefixEnd = _letterDayPrefix.matchAsPrefix(line)?.end ?? 0;
  final dates = _dates(line, today, language).toList();
  int? dateAt(int index) =>
      dates.where((date) => date.startIndex == index).firstOrNull?.endIndex;
  final day = line.substring(prefixEnd);
  final end =
      dateAt(prefixEnd) ??
      [_quickWeekday, _quickShortDay, _quickRelative, _quickIn]
          .map((pattern) => pattern.matchAsPrefix(day)?.end)
          .nonNulls
          .map((end) => prefixEnd + end)
          .map(
            (end) =>
                dateAt(_letterDayJoin.matchAsPrefix(line, end)!.end) ?? end,
          )
          .firstOrNull;
  return end == null ? null : offset + end;
}

/// An alternative starts with a day. An "or" between two actions does
/// not make a date elsewhere in the clause an alternative deadline.
bool _startsWithLetterDay(String text, DateTime today, String language) =>
    _letterDayEnd(text, today, language) != null;

/// A piece of the line after a deadline; [why] when a reason introduced it.
typedef _LetterPiece = ({String text, bool why});

/// [due], the text after "bis" that starts with its day, cut where the
/// deadline ends. The first piece is the deadline, the others go on with
/// the line: "bis Freitag ab, damit wir den Ausflug am 27.11. planen".
List<_LetterPiece> _letterPieces(String due, DateTime today, String language) {
  bool dated(String text) => _dates(text, today, language).isNotEmpty;
  final dayEnd = _letterDayEnd(due, today, language) ?? 0;
  final dates = _dates(due, today, language).toList();
  bool inDate(Match stop) => dates.any(
    (date) => stop.start < date.endIndex && stop.end > date.startIndex,
  );
  final pieces = <_LetterPiece>[];
  var from = 0;
  var why = false;
  for (final stop in _letterStop.allMatches(due)) {
    if (stop.start < dayEnd || inDate(stop)) continue;
    final next = due.substring(stop.end);
    final cut = switch (stop) {
      // "und am 27.11. zum Ausflug kommen": another appointment.
      _ when stop.namedGroup('and') != null => dated(
        next.split(_letterStop).first,
      ),
      _ when stop.namedGroup('end') != null =>
        next.isEmpty || next[0] != next[0].toLowerCase(),
      _ => true,
    };
    if (!cut) continue;
    pieces.add((text: due.substring(from, stop.start), why: why));
    why = stop.namedGroup('why') != null;
    from = stop.end;
  }
  pieces.add((text: due.substring(from), why: why));
  return pieces;
}

/// Separates actions with deadlines from appointments so a deadline is
/// never also offered as an appointment. The deadline is what directly
/// follows "bis", "by" or "hasta"; other dates on its line stay
/// appointments.
({List<EventSuggestion> events, List<LetterTaskSuggestion> tasks})
extractLetter(String text, {DateTime? now, String? timeZone}) {
  final calendar = FamilyCalendar(timeZone);
  final today = inCalendarZone(now ?? DateTime.now(), timeZone);
  final language = guessLanguage(text, fallback: appLanguage);
  final lines = _lines(
    text
        .replaceAllMapped(
          _letterClause,
          (match) => '${match[0]!.trimRight()}\n',
        )
        .replaceAllMapped(
          RegExp(r'\b(bis|by|hasta)[ \t]*\r?\n[ \t]*', caseSensitive: false),
          (match) => '${match[1]} ',
        ),
  );
  QuickEntry parse(String text) =>
      _parseQuickEntry(text, today: today, language: language, pastDays: 30);
  bool startsWithDay(String text) =>
      _startsWithLetterDay(text, today, language);
  bool dated(String text) => _dates(text, today, language).isNotEmpty;

  /// The day [text] starts with; dates after it are something else.
  QuickEntry dueOf(String text) {
    final dayEnd = _letterDayEnd(text, today, language);
    var days = text;
    if (dayEnd != null) {
      for (final date in _dates(text, today, language)) {
        if (date.startIndex < dayEnd) continue;
        days = days.replaceRange(
          date.startIndex,
          date.endIndex,
          ' ' * (date.endIndex - date.startIndex),
        );
      }
    }
    final entry = parse(days);
    return QuickEntry(
      title: parse(text).title,
      days: entry.days,
      lastDay: entry.lastDay,
      time: entry.time,
    );
  }

  /// Where the deadline after [marker] starts, or null when no day
  /// directly follows it ("Pay by card").
  int? dueStart(String line, Match marker) {
    final start =
        _letterDueFiller.matchAsPrefix(line, marker.end)?.end ?? marker.end;
    return startsWithDay(line.substring(start)) ? start : null;
  }

  final tasks = <LetterTaskSuggestion>[];
  final seen = <(String, DateTime?)>{};
  final reasons = <String>{};
  final eventLines = [
    for (final line in lines) [line],
  ];
  for (final (index, line) in lines.indexed) {
    final Match? marker;
    if (_letterAction.hasMatch(line) && _letterDeadline.hasMatch(line)) {
      marker = _letterDeadline
          .allMatches(line)
          .where((m) => dueStart(line, m) != null)
          .firstOrNull;
    } else if (_letterHandIn.hasMatch(line) &&
        !_letterOptional.hasMatch(line)) {
      marker = _letterOn
          .allMatches(line)
          .where((m) => startsWithDay(line.substring(m.end)))
          .firstOrNull;
    } else {
      marker = null;
    }
    if (marker == null) continue;
    final pieces = _letterPieces(
      line.substring(dueStart(line, marker) ?? marker.end),
      today,
      language,
    );
    final after = pieces.first.text;
    final options = <QuickEntry>[];
    var offset = 0;
    for (final split in _letterAlternatives.allMatches(after)) {
      if (!startsWithDay(after.substring(split.end))) continue;
      options.add(dueOf(after.substring(offset, split.start)));
      offset = split.end;
    }
    options.add(dueOf(after.substring(offset)));
    final alternatives =
        options.length > 1 && options.every((option) => option.days.isNotEmpty);
    final deadline = alternatives
        ? null
        : options.length == 1
        ? options.single
        : dueOf(after);
    if (deadline != null && deadline.days.isEmpty) continue;
    final before = line.substring(0, marker.start);
    final rest = [
      deadline?.title ?? options.map((option) => option.title).join(' '),
      // What goes on without a date still says what to do; a reason
      // ("damit wir planen können") does not.
      for (final piece in pieces.skip(1))
        if (!piece.why && !dated(piece.text)) parse(piece.text).title,
    ].join(' ');
    final title = '${dated(before) ? _clean(before) : before} $rest'
        .trim()
        .replaceFirst(_letterPolite, '')
        .replaceFirst(RegExp(r'[.!?;,:]+$'), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (title.isEmpty) continue;
    final due = deadline == null || deadline.ambiguous
        ? null
        : deadline.lastDay ?? deadline.days.single;
    final shortTitle = title.length > 120
        ? '${title.substring(0, 117)}…'
        : title;
    if (seen.add((shortTitle, due))) {
      tasks.add(LetterTaskSuggestion(shortTitle, line, due));
    }
    // The other dates of the line are appointments.
    eventLines[index] = [
      if (dated(before)) before,
      for (final piece in pieces.skip(1))
        if (dated(piece.text)) piece.text,
    ];
    reasons.addAll([
      for (final piece in pieces.skip(1))
        if (piece.why && dated(piece.text)) piece.text,
    ]);
  }
  final events = _extractEvents(
    tasks.isEmpty ? _lines(text) : [for (final l in eventLines) ...l],
    calendar,
    today,
    language,
  );
  return (
    events: [
      for (final event in events)
        if (reasons.contains(event.line)) _namedAfterEvent(event) else event,
    ],
    tasks: tasks,
  );
}

/// A reason ("damit wir den Ausflug am 27.11. planen können") is named
/// after the event it mentions.
EventSuggestion _namedAfterEvent(EventSuggestion event) {
  final word = event.line
      .split(RegExp(r'[^\p{L}-]+', unicode: true))
      .where((word) => word.length > 2 && _namesEvent(word))
      .firstOrNull;
  if (word == null) return event;
  return EventSuggestion(
    title: '${word[0].toUpperCase()}${word.substring(1)}',
    start: event.start,
    end: event.end,
    allDay: event.allDay,
    line: event.line,
    location: event.location,
  );
}

/// Appointments in [text]. Dates and times are the family's: with
/// [timeZone] (the family's zone, see `SyncEngine.familyTimeZone`) they are
/// instants of that zone, also when the device is elsewhere (#296). [now]
/// is the moment the letter is read in (its year completes dates without
/// one).
List<EventSuggestion> extractEvents(
  String text, {
  DateTime? now,
  String? language,
  String? timeZone,
}) {
  final calendar = FamilyCalendar(timeZone);
  final today = inCalendarZone(now ?? DateTime.now(), timeZone);
  final lang = language ?? guessLanguage(text, fallback: appLanguage);
  return _extractEvents(_lines(text), calendar, today, lang);
}

List<EventSuggestion> _extractEvents(
  List<String> lines,
  FamilyCalendar calendar,
  DateTime today,
  String lang,
) {
  final found = <EventSuggestion>[];
  final seen = <String>{};
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    if (line.isEmpty) continue;
    for (final date in _dates(line, today, lang)) {
      final time =
          _firstTime(
            line.substring(date.endIndex),
            lang,
            letter: (line, date.endIndex),
          ) ??
          _firstTime(
            line.substring(0, date.startIndex),
            lang,
            letter: (line, 0),
          ) ??
          (date.lastDay == null ? _timeNearby(lines, i, today, lang) : null);
      final (:title, :place) = _titleAndPlace(lines, i, today, lang);
      final DateTime start;
      final DateTime end;
      final bool allDay;
      if (time != null && date.lastDay == null) {
        start = calendar.date(
          date.day.year,
          date.day.month,
          date.day.day,
          time.$1,
          time.$2,
        );
        end = timeEnd(start, time.$3, time.$4);
        allDay = false;
      } else {
        start = calendar.day(date.day);
        final last = date.lastDay ?? date.day;
        end = calendar.date(last.year, last.month, last.day + 1);
        allDay = true;
      }
      if (!end.isAfter(start)) continue;
      final key = '${start.toIso8601String()}|$title';
      if (!seen.add(key)) continue;
      found.add(
        EventSuggestion(
          title: title,
          start: start,
          end: end,
          allDay: allDay,
          line: line,
          location: place,
        ),
      );
    }
  }
  found.sort((a, b) => a.start.compareTo(b.start));
  return found;
}

/// [text] line by line, with dates as the patterns above expect them and
/// sentences broken before their date made whole.
List<String> _lines(String text) {
  final lines = <String>[];
  final written = text.split('\n');
  final repaired =
      [
            for (final (i, line) in written.indexed)
              _spokenTimes(line, evening: _inTheEvening(written, i)),
          ]
          .join('\n')
          .replaceAllMapped(
            _spacedDate,
            (m) => '${m[1] ?? m[4]}.${m[2] ?? m[5]}.${m[3] ?? ''}',
          )
          .replaceAllMapped(
            _bareDate,
            (m) => int.parse(m[2]!) > 12 ? m[0]! : '${m[1]}.${m[2]}.',
          );
  for (final raw in repaired.split(RegExp(r'\r?\n'))) {
    final line = raw.trim();
    final goesOn =
        lines.isNotEmpty &&
        _brokenBeforeDate.hasMatch(lines.last) &&
        line.startsWith(RegExp(r'\d{1,2}\.'));
    if (goesOn) {
      lines.last = '${lines.last} $line';
    } else {
      lines.add(line);
    }
  }
  return lines;
}

/// Whether the line at [index] belongs to a "Elternabend" or
/// "Spielenachmittag" beside it: invitations have one fact per line, "um
/// halb acht" below the date. Up to the date before the line's own, and to
/// the next one.
bool _inTheEvening(List<String> lines, int index) {
  bool dated(String line) =>
      _numeric.hasMatch(line) ||
      _named.hasMatch(line) ||
      _slashed.hasMatch(line);
  var ownDate = dated(lines[index]);
  for (final line in _nextLines(lines, index, -1).take(3)) {
    if (dated(line)) {
      if (ownDate) break;
      ownDate = true;
    }
    if (_eveningEvent.hasMatch(line)) return true;
  }
  for (final line in _nextLines(lines, index, 1).take(2)) {
    if (dated(line)) break;
    if (_eveningEvent.hasMatch(line)) return true;
  }
  return false;
}

final _eveningEvent = RegExp(
  r'\p{L}(?:abend|nachmittag)(?!\p{L})',
  caseSensitive: false,
  unicode: true,
);

typedef _Date = ({
  DateTime day,
  DateTime? lastDay,
  int startIndex,
  int endIndex,
});

/// [pastDays]: a date without a year that lies at most this many days back
/// stays in this year; an older one is next year's.
Iterable<_Date> _dates(
  String line,
  DateTime today,
  String lang, {
  int pastDays = 30,
}) sync* {
  final taken = <(int, int)>[];
  bool overlaps(Match m) => taken.any((t) => m.start < t.$2 && m.end > t.$1);
  _Date? take(Match m, _Date? date) {
    if (date != null) taken.add((m.start, m.end));
    return date;
  }

  for (final m in _named.allMatches(line)) {
    final month = _months[m[3]!.toLowerCase()];
    if (month == null) continue;
    final date = take(
      m,
      _build(
        int.parse(m[2]!),
        month,
        m[4],
        m[1],
        today,
        pastDays,
        m.start,
        m.end,
      ),
    );
    if (date != null) yield date;
  }
  for (final m in _monthFirst.allMatches(line)) {
    if (overlaps(m)) continue;
    final month = _months[m[1]!.toLowerCase()];
    if (month == null) continue;
    final last = m[3] ?? m[2]!;
    final date = take(
      m,
      _build(
        int.parse(last),
        month,
        m[4],
        m[3] == null ? null : m[2],
        today,
        pastDays,
        m.start,
        m.end,
      ),
    );
    if (date != null) yield date;
  }
  for (final m in _slashed.allMatches(line)) {
    if (overlaps(m)) continue;
    final _Date? date;
    if (m[4] != null) {
      date = _build(
        int.parse(m[6]!),
        int.parse(m[5]!),
        m[4],
        null,
        today,
        pastDays,
        m.start,
        m.end,
      );
    } else {
      final year = m[1] != null;
      var (day, month) = (
        int.parse(m[year ? 1 : 7]!),
        int.parse(m[year ? 2 : 8]!),
      );
      // English writes the month first; a number above 12 settles it.
      if ((lang == 'en' && day <= 12) || month > 12) {
        (day, month) = (month, day);
      }
      date = _build(day, month, m[3], null, today, pastDays, m.start, m.end);
    }
    if (take(m, date) case final d?) yield d;
  }
  for (final m in _numeric.allMatches(line)) {
    if (overlaps(m)) continue;
    // "12.30 Uhr" is a time, not the 12th of a 30th month.
    final after = line.substring(m.end).trimLeft().toLowerCase();
    if (m[4] == null && after.startsWith('uhr')) continue;
    final date = _build(
      int.parse(m[2]!),
      int.parse(m[3]!),
      m[4],
      m[1],
      today,
      pastDays,
      m.start,
      m.end,
    );
    if (date != null) yield date;
  }
}

_Date? _build(
  int day,
  int month,
  String? yearText,
  String? fromDay,
  DateTime today,
  int pastDays,
  int start,
  int end,
) {
  if (month < 1 || month > 12 || day < 1 || day > 31) return null;
  int year;
  if (yearText != null) {
    year = int.parse(yearText);
    if (year < 100) year += 2000;
  } else {
    // Without a year: the next such day. In letters a few weeks back still
    // count (a letter about an event that just passed is rare).
    year = today.year;
    if (DateTime(
      year,
      month,
      day,
    ).isBefore(DateTime(today.year, today.month, today.day - pastDays))) {
      year++;
    }
  }
  // 29 February without a year, entered by hand: in the next leap year.
  while (yearText == null &&
      pastDays == 0 &&
      month == 2 &&
      day == 29 &&
      DateTime(year, 2, 29).month != 2) {
    year++;
  }
  final last = DateTime(year, month, day);
  if (last.month != month) return null; // 31.2.
  if (fromDay == null) {
    return (day: last, lastDay: null, startIndex: start, endIndex: end);
  }
  final first = int.parse(fromDay);
  if (first < 1 || first >= day) return null;
  return (
    day: DateTime(year, month, first),
    lastDay: last,
    startIndex: start,
    endIndex: end,
  );
}

typedef _Time = (int, int, int?, int?);

/// Whether the time at [at] in the [line] of a letter is at night. A letter
/// says more than one thing in a line ("9 bis 11 Uhr, nachts Notdienst"): the
/// word stands before the time in the same part of it, or right behind. A
/// night shift may stand anywhere, if the hours go past midnight.
bool _atNight(String line, int at, _Time time) {
  final before = _night.allMatches(line.substring(0, at)).lastOrNull;
  if (before != null && !line.substring(before.end, at).contains(_newPart)) {
    return true;
  }
  if (_nightBehind.hasMatch(line.substring(at))) return true;
  final (hour, minute, endHour, endMinute) = time;
  return endHour != null &&
      endHour * 60 + (endMinute ?? 0) <= hour * 60 + minute &&
      _shiftWord.hasMatch(line);
}

/// A comma (not the one right before the time), or the end of a sentence (not
/// the point of "12. März").
final _newPart = RegExp(
  r'[,;](?!\s*(?:(?:von|ab|from|de)\s+)?$)|(?<!\d)[.!?]\s',
  caseSensitive: false,
);
final _shiftWord = RegExp(_shift, caseSensitive: false);
final _nightBehind = RegExp(
  '^(?:(?<!\\d)\\d{1,2}(?:[:.]\\d{2})?(?!\\d)|\\s|$_unit|$_to)+'
  '(?:${_night.pattern})',
  caseSensitive: false,
);

/// (hour, minute, end hour?, end minute?) of the first time in [text]. In a
/// [letter], the line it is from and where it begins there: see [_atNight].
_Time? _firstTime(String text, String lang, {(String, int)? letter}) {
  final candidates = <(int, _Time)>[];
  for (final m in _meridiem.allMatches(text)) {
    if (_twelveHour(m, lang) case final t?) candidates.add((m.start, t));
  }
  for (final m in _aLas.allMatches(text)) {
    var hour = int.parse(m[1]!);
    final part = m[3]?.toLowerCase();
    if ((part == 'tarde' || part == 'noche') && hour < 12) hour += 12;
    candidates.add((m.start, (hour, int.parse(m[2] ?? '0'), null, null)));
  }
  for (final m in _time.allMatches(text)) {
    int? n(int g) => m[g] == null ? null : int.parse(m[g]!);
    final _Time t;
    if (m[1] != null) {
      t = (n(1)!, n(2) ?? 0, n(3), n(4) ?? 0);
    } else if (m[5] != null) {
      t = (n(5)!, n(6)!, n(7), n(8));
    } else {
      t = (n(9)!, 0, null, null);
    }
    candidates.add((m.start, t));
  }
  candidates.sort((a, b) => a.$1.compareTo(b.$1));
  // "Einlass 18 Uhr, Beginn 19 Uhr": it begins with the latter.
  if (_arrival.hasMatch(text)) {
    final begins = _begins.allMatches(text).map((m) => m.end);
    final from = candidates.indexWhere(
      (c) => begins.any(
        (end) =>
            c.$1 >= end &&
            RegExp(
              r'^[\s:.]*(?:(?:ist|um|at|a las?)\s*)?$',
              caseSensitive: false,
            ).hasMatch(text.substring(end, c.$1)),
      ),
    );
    if (from > 0) candidates.removeRange(0, from);
  }
  for (final (at, t) in candidates) {
    var result = t;
    if (result.$1 > 23 || result.$2 > 59) continue;
    if (result.$3 != null && (result.$3! > 23 || (result.$4 ?? 0) > 59)) {
      result = (result.$1, result.$2, null, null);
    }
    final night =
        !_meridiem.hasMatch(text) &&
        switch (letter) {
          (final line, final from) => _atNight(line, from + at, result),
          null => _night.hasMatch(text),
        };
    return (night ? _overNight(result) : null) ?? _sameHalf(result);
  }
  return null;
}

/// A span at night: "10 bis 6 Uhr" begins at ten in the evening and ends the
/// next morning, "9 bis 11" is over before midnight (#695). Null when it
/// says nothing of that kind, "2 bis 4 Uhr" at night stays as it is.
_Time? _overNight(_Time time) {
  final (hour, minute, endHour, endMinute) = time;
  if (endHour == null || endHour > 12) return null;
  final start = hour * 60 + minute;
  final end = endHour * 60 + (endMinute ?? 0);
  if (start >= 17 * 60) {
    return endHour == 12
        ? (hour, minute, 0, endMinute)
        : endHour <= 8
        ? time
        : null;
  }
  if (start < 6 * 60 || start >= _noon) return null;
  if (end <= start) return (hour + 12, minute, endHour, endMinute);
  if (start < 8 * 60) return null;
  return (hour + 12, minute, (endHour + 12) % 24, endMinute);
}

/// An end before the start is meant after it, twelve hours on: "von halb 3
/// bis 5 Uhr", "10 bis 2 Uhr" (#695). "20 bis 2 Uhr" stays (see [timeEnd]).
_Time _sameHalf(_Time time) {
  final (hour, minute, endHour, endMinute) = time;
  if (endHour == null || endHour >= 12) return time;
  final start = hour * 60 + minute;
  final end = endHour * 60 + (endMinute ?? 0);
  return end <= start && end + _noon > start
      ? (hour, minute, endHour + 12, endMinute)
      : time;
}

/// When what begins at [start] and goes on until [hour]:[minute] is over:
/// after midnight on the next day ("20 bis 2 Uhr"); an hour later when no end
/// is given or it makes no sense.
DateTime timeEnd(DateTime start, int? hour, int? minute) {
  final anHour = start.add(const Duration(hours: 1));
  if (hour == null) return anHour;
  DateTime on(int day) =>
      calendarDate(start, start.year, start.month, day, hour, minute ?? 0);
  final today = on(start.day);
  if (today.isAfter(start)) return today;
  // Up to nine: a night shift goes on until seven or eight (#695).
  return start.hour >= 17 && hour <= 9 ? on(start.day + 1) : anHour;
}

/// When people come, before it begins.
final _arrival = RegExp(
  r'\b(?:einlass|treffpunkt|treffen|ankunft|doors(?: open)?|arrival'
  r'|apertura(?: de puertas)?)\b',
  caseSensitive: false,
);
final _begins = RegExp(
  r'\b(?:beginn|start|anfang|begins?|starts?|comienzo|inicio)\b',
  caseSensitive: false,
);

/// A time with am or pm in 24 hours. A bare lower case "am" only counts
/// in English text: in German "9 am Freitag" means something else.
_Time? _twelveHour(Match m, String lang) {
  final range = m[6] != null;
  final marks = range ? [m[3], m[6]] : [m[9]];
  final written = m[0]!;
  final plainAm = RegExp(r'\d\s*am\b').hasMatch(written);
  if (plainAm && lang != 'en') return null;
  int h(String hour, String? period) {
    final v = int.parse(hour) % 12;
    return period?.toLowerCase() == 'p' ? v + 12 : v;
  }

  if (int.parse(range ? m[1]! : m[7]!) > 12) return null;
  if (!range) return (h(m[7]!, m[9]), int.parse(m[8] ?? '0'), null, null);
  if (int.parse(m[4]!) > 12) return null;
  final endHour = h(m[4]!, marks[1]);
  var startHour = h(m[1]!, marks[0] ?? marks[1]);
  // "11 – 1 pm": the start without its own mark is in the morning, and
  // "10 – 6 am" begins the evening before.
  final (minute, endMinute) = (int.parse(m[2] ?? '0'), int.parse(m[5] ?? '0'));
  if (marks[0] == null) {
    if (startHour >= 12) {
      if (startHour >= endHour) startHour -= 12;
    } else if (startHour * 60 + minute > endHour * 60 + endMinute) {
      startHour += 12;
    }
  }
  return (startHour, minute, endHour, endMinute);
}

/// The time beside the date at [index] for letters and invitations with one
/// fact per line: up to two lines below, stopping at the next date, else the
/// line above.
_Time? _timeNearby(List<String> lines, int index, DateTime today, String lang) {
  var seen = 0;
  _Time? arrival;
  for (var i = index + 1; i < lines.length && seen < 2; i++) {
    if (lines[i].isEmpty) continue;
    if (_dates(lines[i], today, lang).isNotEmpty) break;
    seen++;
    final begins = _begins.hasMatch(lines[i]);
    if (arrival != null && !begins) continue;
    if (_timeOfLine(lines[i], today, lang) case final time?) {
      // "Einlass: 18 Uhr", and below it "Beginn: 19 Uhr".
      if (begins || !_arrival.hasMatch(lines[i])) return time;
      arrival = time;
    }
  }
  if (arrival != null) return arrival;
  // Above only what no date before it claims.
  final above = _nextLines(lines, index, -1).take(3).toList();
  if (above.isEmpty) return null;
  final claimed = above.skip(1).any((l) => _dates(l, today, lang).isNotEmpty);
  return claimed ? null : _timeOfLine(above.first, today, lang);
}

/// The lines around [index] that say something, nearest first.
Iterable<String> _nextLines(List<String> lines, int index, int step) sync* {
  for (var i = index + step; i >= 0 && i < lines.length; i += step) {
    if (lines[i].isNotEmpty) yield lines[i];
  }
}

/// The time of a line that says little else: "Uhrzeit: 19:30 Uhr", "von 14
/// bis 17 Uhr", "10:15". A sentence that mentions an hour is about something
/// else ("bitte bis 12 Uhr anmelden").
_Time? _timeOfLine(String line, DateTime today, String lang) {
  if (_dates(line, today, lang).isNotEmpty) return null;
  final words = _clean(line).split(' ').where((w) => w.isNotEmpty);
  return words.length > 2 && !_startsWithTime.hasMatch(line)
      ? null
      : _firstTime(line, lang, letter: (line, 0));
}

/// What the date at [index] is about and where. Most lines around a date
/// are something else: labels, addresses, phone numbers, a greeting. What is
/// said outright counts first, then the line of the date, then the nearest
/// line that names an event, above before below, then the nearest that is
/// no place. A place is never the title: without one the appointment is
/// just an appointment there. What stands between two dates belongs to the
/// first.
({String title, String place}) _titleAndPlace(
  List<String> lines,
  int index,
  DateTime today,
  String lang,
) {
  bool dated(String line) => _dates(line, today, lang).isNotEmpty;
  bool fits(String title) =>
      title.length >= 3 &&
      !_labels.contains(title.toLowerCase()) &&
      !_justADate.hasMatch(title);
  String titleIn(String line) => _sentence(_clean(line));
  String? value(RegExp label, String line) {
    final match = label.firstMatch(line);
    return (match?[1] ?? match?[2])?.trim();
  }

  bool plain(String line) =>
      !_labelled.hasMatch(line) &&
      !_address.hasMatch(line) &&
      !_contact.hasMatch(line) &&
      !_greeting.hasMatch(line);
  bool place(String title) =>
      !_namesEvent(title) &&
      (_placeWord.hasMatch(title) || _placeStart.hasMatch(title));

  final up = _nextLines(lines, index, -1).toList();
  final above = up.takeWhile((l) => !dated(l)).take(5).toList();
  final below = _nextLines(
    lines,
    index,
    1,
  ).takeWhile((l) => !dated(l)).take(4).toList();
  final around = [...below, if (!up.any(dated)) ...above];

  final said = around
      .map((l) => value(_titleLine, l))
      .nonNulls
      .where((t) => t.split(' ').length <= 8)
      .firstOrNull;
  var where = around.map((l) => value(_placeLine, l)).nonNulls.firstOrNull;

  final titles = above.where(plain).map(titleIn).where(fits).toList();
  final next = below
      .take(2)
      .where((l) => plain(l) && !_statement.hasMatch(l))
      .map(titleIn)
      .where(fits)
      .toList();
  bool noPlace(String title) => !place(title);
  final own = titleIn(lines[index]);
  final ownIsPlace = fits(own) && place(own);
  final t =
      said ??
      (fits(own) && !ownIsPlace ? own : null) ??
      titles.where(_namesEvent).firstOrNull ??
      next.where(_namesEvent).firstOrNull ??
      titles.where(noPlace).firstOrNull ??
      next.where(noPlace).firstOrNull ??
      below
          .where(plain)
          .map(titleIn)
          .where((t) => fits(t) && noPlace(t))
          .firstOrNull ??
      tr.commonEvent;

  if (where == null && ownIsPlace) where = own;
  where ??= [
    ...next,
    if (!up.any(dated)) ...titles,
  ].where((n) => n != t && place(n)).firstOrNull;
  if (where == null) {
    final addresses = [
      ...above.reversed,
      ...below,
    ].where(_address.hasMatch).take(2);
    if (addresses.isNotEmpty) where = addresses.join(', ');
  }

  final title = '${t[0].toUpperCase()}${t.substring(1)}';
  return (
    title: title.length > 60 ? '${title.substring(0, 57)}…' : title,
    place: where ?? '',
  );
}

/// What a sentence is about, once the date is out of it: "Der Elternabend
/// ist am 19.11." leaves "Der Elternabend ist".
String _sentence(String text) {
  final first = _firstSentence.firstMatch(text)?[1] ?? text;
  return first
      .replaceFirst(_trailingVerb, '')
      .replaceFirst(_leadingVerb, '')
      .trim();
}

/// [line] without its dates, times and the small words around them.
String _clean(String line) {
  // Where a date stood, for the small words that led up to it.
  const date = '\u0000';
  // Short weekdays first: they are only recognised before a date.
  var t = line
      .replaceAll(_shortWeekday, date)
      .replaceAll(_weekday, date)
      .replaceAll(_named, date)
      .replaceAll(_monthFirst, date)
      .replaceAll(_slashed, date)
      .replaceAll(_numeric, date)
      .replaceAll(_meridiem, date)
      .replaceAll(_aLas, date)
      .replaceAll(_time, date)
      .replaceAll(_timeLabel, date)
      .replaceAll(_beforeDate, '')
      .replaceAll(date, ' ')
      .replaceAll(_allDay, ' ')
      .replaceAll(RegExp(r'[\s,;:–—\-|•*.]+$'), '')
      .replaceAll(RegExp(r'[\s,;:–—\-|•*]+'), ' ')
      .trim();
  // Small words only at the edges: inside they belong to the title
  // ("Fiesta de otoño", "Fest am See").
  var words = t.split(' ');
  bool filler(String word) =>
      _fillers.contains(word.toLowerCase()) ||
      _germanFillers.contains(word.toLowerCase());
  while (words.isNotEmpty && filler(words.first)) {
    words = words.sublist(1);
  }
  while (words.isNotEmpty && filler(words.last)) {
    words = words.sublist(0, words.length - 1);
  }
  return words.join(' ');
}

const _germanFillers = {'am', 'um', 'vom', 'von', 'bis', 'ab', 'den'};

/// "Einlass: ", "Beginn " directly before a time.
final _timeLabel = RegExp(
  r'\b(?:einlass|beginn|uhrzeit|doors(?: open)?|begins?|starts?|comienzo|inicio)'
  '\\b[\\s:]*(?:(?:ist|um|ab|gegen|von|at|from)\\s+)?(?=\u0000)',
  caseSensitive: false,
);

/// "am ", ", den " and the like directly before a date.
final _beforeDate = RegExp(
  '(?:\\b(?:${_germanFillers.join('|')})\\b[\\s,]*)+(?=\u0000)',
  caseSensitive: false,
);

final _allDay = RegExp(
  r'\b(?:ganztägig|all day|todo el día)\b',
  caseSensitive: false,
);

/// What a quick entry names: "Donnerstag 16 Uhr Kinderarzt", "morgen Müll
/// rausbringen", "next Friday 3 pm dentist", "mañana a las 9 pediatra".
class QuickEntry {
  const QuickEntry({
    required this.title,
    this.days = const [],
    this.lastDay,
    this.time,
  });

  /// What is left once the day and time are taken out (may be empty).
  final String title;

  /// The days it can mean, as dates without a time, the nearest first:
  /// none (no day named), one, or two to choose from ("nächsten
  /// Donnerstag" on a Monday: this week's or the next).
  final List<DateTime> days;

  /// The last day of a range ("12.–16.10."), else null.
  final DateTime? lastDay;

  /// Start hour and minute, with end hour and minute when given.
  final (int, int, int?, int?)? time;

  bool get ambiguous => days.length > 1;
}

const _weekdayNumbers = {
  'montag': 1, 'dienstag': 2, 'mittwoch': 3, 'donnerstag': 4,
  'freitag': 5, 'samstag': 6, 'sonntag': 7, //
  'monday': 1, 'tuesday': 2, 'wednesday': 3, 'thursday': 4,
  'friday': 5, 'saturday': 6, 'sunday': 7, //
  'lunes': 1, 'martes': 2, 'miércoles': 3, 'miercoles': 3, 'jueves': 4,
  'viernes': 5, 'sábado': 6, 'sabado': 6, 'domingo': 7,
};

/// "nächsten Donnerstag", "next Thursday", "el próximo jueves": this week's
/// or the next week's (people mean both).
const _nextWords =
    r'nächsten|nächste|nächster|naechsten|next|próximo|proximo|próxima|proxima';

/// "kommenden Donnerstag", "this Thursday", "este jueves": the next one.
const _thisWords =
    r'kommenden|kommende|diesen|diese|dieser|this|coming|este|esta';

final _quickWeekday = RegExp(
  '(?<![a-zäöüßáéíóúñ])(?:(?:am|on|el)\\s+)?(?:($_nextWords|$_thisWords)\\s+)?'
  '(${_weekdayNumbers.keys.join('|')})(?:\\s+(que viene))?(?![a-zäöüßáéíóúñ])',
  caseSensitive: false,
);

/// "Do 16 Uhr …", "Thu 4 pm …": a short weekday, only at the start (inside
/// a title "So" and "Sa" are words).
final _quickShortDay = RegExp(
  r'^(Mo|Di|Mi|Do|Fr|Sa|So|Mon|Tue|Wed|Thu|Fri|Sat|Sun)\.?(?=\s|$)',
);

const _shortDayNumbers = {
  'Mo': 1, 'Di': 2, 'Mi': 3, 'Do': 4, 'Fr': 5, 'Sa': 6, 'So': 7, //
  'Mon': 1, 'Tue': 2, 'Wed': 3, 'Thu': 4, 'Fri': 5, 'Sat': 6, 'Sun': 7,
};

/// "heute", "morgen", "übermorgen" and their English and Spanish words;
/// "mañana" after "la" is the morning ("a las 9 de la mañana").
final _quickRelative = RegExp(
  r'(?<![a-zäöüßáéíóúñ])(?:(übermorgen|uebermorgen|day after tomorrow|pasado mañana)'
  r'|(heute|today|hoy)|(morgen|tomorrow|(?<!la\s)mañana))(?![a-zäöüßáéíóúñ])',
  caseSensitive: false,
);

/// "in 3 Tagen", "in einer Woche", "in two weeks", "en 3 días".
final _quickIn = RegExp(
  r'(?<![a-zäöüßáéíóúñ])(?:in|en)\s+(\d{1,3}|einem|einer|zwei|drei|vier|a|one|two|three|four|un|una|dos|tres|cuatro)\s+'
  r'(tag|tagen|woche|wochen|day|days|week|weeks|día|días|dia|dias|semana|semanas)(?![a-zäöüßáéíóúñ])',
  caseSensitive: false,
);

/// A bare German "um 16" (with "Uhr" the general times find it).
final _quickUm = RegExp(r'\bum\s+(\d{1,2})(?![\d:.])', caseSensitive: false);

const _smallNumbers = {
  'einem': 1,
  'einer': 1,
  'a': 1,
  'one': 1,
  'un': 1,
  'una': 1,
  'zwei': 2,
  'two': 2,
  'dos': 2,
  'drei': 3,
  'three': 3,
  'tres': 3,
  'vier': 4,
  'four': 4,
  'cuatro': 4,
};

/// Reads a quick entry. [today] is the family's day (its time is ignored);
/// days without a year are the next such day: a date that has passed is
/// next year's ("2. Dezember" typed on 12 December).
QuickEntry parseQuickEntry(
  String text, {
  required DateTime today,
  String? language,
}) => _parseQuickEntry(text, today: today, language: language, pastDays: 0);

/// [pastDays] as in [_dates]: a letter keeps a few weeks back in this year.
QuickEntry _parseQuickEntry(
  String text, {
  required DateTime today,
  String? language,
  required int pastDays,
}) {
  final line = _spokenTimes(text.replaceAll(RegExp(r'\s+'), ' ').trim());
  final lang = language ?? guessLanguage(line, fallback: appLanguage);
  final base = DateTime(today.year, today.month, today.day);
  DateTime plus(int days) => DateTime(base.year, base.month, base.day + days);
  // What is taken out becomes spaces of the same length, so the places of
  // the other matches in [line] stay right.
  var rest = line;
  var days = <DateTime>[];
  DateTime? lastDay;

  final dates = _dates(line, base, lang, pastDays: pastDays).toList();
  if (dates.isNotEmpty) {
    days = [dates.first.day];
    lastDay = dates.first.lastDay;
  } else if (_quickIn.firstMatch(line) case final m?) {
    final n = int.tryParse(m[1]!) ?? _smallNumbers[m[1]!.toLowerCase()]!;
    final unit = m[2]!.toLowerCase();
    final week =
        unit.startsWith('woche') ||
        unit.startsWith('week') ||
        unit.startsWith('semana');
    days = [plus(week ? 7 * n : n)];
    rest = _blank(rest, m);
  } else if (_quickRelative.firstMatch(line) case final m?) {
    // "heute Morgen" is this morning: the day stays today.
    final saysToday = RegExp(
      r'(?<![a-zäöüß])(heute|today|hoy)(?![a-zäöüß])',
      caseSensitive: false,
    ).hasMatch(line);
    days = [plus(saysToday ? 0 : (m[1] != null ? 2 : (m[2] != null ? 0 : 1)))];
    rest = rest.replaceAllMapped(_quickRelative, (m) => ' ' * m[0]!.length);
  } else if (_quickWeekday.firstMatch(line) ?? _quickShortDay.firstMatch(line)
      case final m?) {
    final long = m.pattern == _quickWeekday;
    final wanted = long
        ? _weekdayNumbers[m[2]!.toLowerCase()]!
        : _shortDayNumbers[m[1]!]!;
    final ahead = (wanted - base.weekday) % 7;
    final word = long ? m[1]?.toLowerCase() ?? '' : '';
    final next =
        RegExp('^($_nextWords)\$').hasMatch(word) || (long && m[3] != null);
    final upcoming = RegExp('^($_thisWords)\$').hasMatch(word);
    if (ahead == 0) {
      // Today's weekday: today, or the same day next week.
      days = next ? [plus(7)] : (upcoming ? [plus(7)] : [plus(0), plus(7)]);
    } else {
      days = next ? [plus(ahead), plus(ahead + 7)] : [plus(ahead)];
    }
    rest = _blank(rest, m);
  }

  var time = _firstTime(line, lang);
  final um = time == null ? _quickUm.firstMatch(line) : null;
  if (um != null && int.parse(um[1]!) <= 23) {
    time = (int.parse(um[1]!), 0, null, null);
    rest = _blank(rest, um);
  }
  // Typed by hand "um 3" is in the afternoon; "03:00" and "3 am" say more,
  // and so does an end after noon ("5 bis 14 Uhr"). The zero of a date
  // ("12.03.") is none of the time.
  bool withZero(int hour) {
    final undated = dates.fold(
      line,
      (text, d) => text.replaceRange(
        d.startIndex,
        d.endIndex,
        ' ' * (d.endIndex - d.startIndex),
      ),
    );
    return undated.contains(RegExp('(?<!\\d)0$hour(?!\\d)'));
  }

  if (time case (final from, final minute, final to, final end)?
      when pastDays == 0 && !_meridiem.hasMatch(line)) {
    final later = _night.hasMatch(line)
        // A span is settled ([_overNight]).
        ? to == null && from >= 8 && from <= 11
        : from >= 1 &&
              from <= 5 &&
              (to == null || to < 12) &&
              !_morning.hasMatch(line) &&
              !withZero(from);
    if (later) {
      time = (from + 12, minute, to != null && to < 12 ? to + 12 : to, end);
    }
  }
  // Leftover words of the day ("am", "el", "next") go with it.
  final title = _clean(rest)
      .replaceAll(
        RegExp(
          '(?<![a-zäöüßáéíóúñ])($_nextWords|$_thisWords|que viene)(?![a-zäöüßáéíóúñ])',
          caseSensitive: false,
        ),
        ' ',
      )
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  return QuickEntry(
    title: title.length > 120 ? '${title.substring(0, 117)}…' : title,
    days: days,
    lastDay: lastDay,
    time: time,
  );
}

String _blank(String text, Match m) =>
    text.replaceRange(m.start, m.end, ' ' * (m.end - m.start));
