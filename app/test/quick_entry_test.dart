import 'package:famio/src/data/event_extract.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // A Monday.
  final today = DateTime(2026, 11, 2);

  /// "title | days | time", e.g. "Kinderarzt | 5.11. | 16:00".
  String read(String text, {String? language, DateTime? on}) {
    final e = parseQuickEntry(text, today: on ?? today, language: language);
    String two(int n) => n.toString().padLeft(2, '0');
    final days = e.days.map((d) => '${d.day}.${d.month}.').join(' or ');
    final time = switch (e.time) {
      null => '-',
      (final h, final m, null, _) => '$h:${two(m)}',
      (final h, final m, final eh?, final em) =>
        '$h:${two(m)}-$eh:${two(em ?? 0)}',
    };
    return '${e.title} | ${days.isEmpty ? '-' : days} | $time';
  }

  test('a weekday with a time', () {
    expect(read('Donnerstag 16 Uhr Kinderarzt'), 'Kinderarzt | 5.11. | 16:00');
    expect(
      read('Kinderarzt am Donnerstag um 16:30'),
      'Kinderarzt | 5.11. | 16:30',
    );
    expect(read('Do 16 Uhr Kinderarzt'), 'Kinderarzt | 5.11. | 16:00');
    expect(
      read('Donnerstag 16-17 Uhr Kinderarzt'),
      'Kinderarzt | 5.11. | 16:00-17:00',
    );
    // A bare "um 16" counts as well.
    expect(read('Freitag um 9 Friseur'), 'Friseur | 6.11. | 9:00');
  });

  test('"nächsten Donnerstag" can mean two days: both are offered', () {
    expect(
      read('nächsten Donnerstag Elternabend'),
      'Elternabend | 5.11. or 12.11. | -',
    );
    expect(
      parseQuickEntry(
        'nächsten Donnerstag Elternabend',
        today: today,
      ).ambiguous,
      isTrue,
    );
    // "kommenden" is the next one.
    expect(read('kommenden Donnerstag Elternabend'), 'Elternabend | 5.11. | -');
    // Today's weekday: today or in a week.
    expect(read('Montag Turnen'), 'Turnen | 2.11. or 9.11. | -');
    expect(read('nächsten Montag Turnen'), 'Turnen | 9.11. | -');
  });

  test('today, tomorrow, the day after, in a few days', () {
    expect(read('morgen Müll rausbringen'), 'Müll rausbringen | 3.11. | -');
    expect(read('übermorgen um 9 Friseur'), 'Friseur | 4.11. | 9:00');
    // "heute Morgen" is this morning.
    expect(read('heute Morgen Bäcker'), 'Bäcker | 2.11. | -');
    expect(read('in 3 Tagen Paket abholen'), 'Paket abholen | 5.11. | -');
    expect(read('in zwei Wochen Zahnarzt'), 'Zahnarzt | 16.11. | -');
    expect(read('in einer Woche Zahnarzt'), 'Zahnarzt | 9.11. | -');
    // Across the end of a month.
    expect(
      read('morgen Zahnarzt', on: DateTime(2026, 11, 30)),
      'Zahnarzt | 1.12. | -',
    );
  });

  test('dates as in letters', () {
    expect(
      read('12.11. 14:30 Elterngespräch'),
      'Elterngespräch | 12.11. | 14:30',
    );
    final range = parseQuickEntry('Herbstferien 12.–16.11.', today: today);
    expect(range.days, [DateTime(2026, 11, 12)]);
    expect(range.lastDay, DateTime(2026, 11, 16));
    expect(range.title, 'Herbstferien');
  });

  test('English and Spanish', () {
    expect(
      read('next Friday 3 pm dentist', language: 'en'),
      'dentist | 6.11. or 13.11. | 15:00',
    );
    expect(
      read('tomorrow soccer practice', language: 'en'),
      'soccer practice | 3.11. | -',
    );
    expect(
      read('Thursday 4 pm dentist', language: 'en'),
      'dentist | 5.11. | 16:00',
    );
    expect(
      read('mañana a las 9 pediatra', language: 'es'),
      'pediatra | 3.11. | 9:00',
    );
    expect(
      read('jueves a las 16 pediatra', language: 'es'),
      'pediatra | 5.11. | 16:00',
    );
    expect(
      read('en 2 días recoger paquete', language: 'es'),
      'recoger paquete | 4.11. | -',
    );
    // "de la mañana" is the morning, not tomorrow.
    expect(
      read('a las 9 de la mañana desayuno', language: 'es'),
      'desayuno | - | 9:00',
    );
  });

  test('a date that has passed is next year\'s', () {
    final dec12 = DateTime(2026, 12, 12);
    final range = parseQuickEntry(
      'vom 2. bis 4. Dezember Skifreizeit',
      today: dec12,
    );
    expect(range.days, [DateTime(2027, 12, 2)]);
    expect(range.lastDay, DateTime(2027, 12, 4));
    expect(parseQuickEntry('2.12. Zahnarzt', today: dec12).days, [
      DateTime(2027, 12, 2),
    ]);
    expect(
      parseQuickEntry('Dec 2 dentist', today: dec12, language: 'en').days,
      [DateTime(2027, 12, 2)],
    );
    expect(
      parseQuickEntry(
        '2 de diciembre dentista',
        today: dec12,
        language: 'es',
      ).days,
      [DateTime(2027, 12, 2)],
    );
    // Today and later stay this year, as does a range that is still on.
    expect(parseQuickEntry('12.12. Zahnarzt', today: dec12).days, [
      DateTime(2026, 12, 12),
    ]);
    expect(parseQuickEntry('20.12. Zahnarzt', today: dec12).days, [
      DateTime(2026, 12, 20),
    ]);
    expect(parseQuickEntry('10.–14.12. Projektwoche', today: dec12).days, [
      DateTime(2026, 12, 10),
    ]);
    // A year that is written stays.
    expect(parseQuickEntry('2.12.2026 Zahnarzt', today: dec12).days, [
      DateTime(2026, 12, 2),
    ]);
  });

  test('times as people say them (#435)', () {
    for (final (text, title, time) in const [
      ('morgen um 3 Zahnarzt', 'Zahnarzt', (15, 0)),
      ('morgen 3 Uhr Zahnarzt', 'Zahnarzt', (15, 0)),
      ('morgen 3:30 Uhr Zahnarzt', 'Zahnarzt', (15, 30)),
      ('morgen 03:30 Uhr Taxi', 'Taxi', (3, 30)),
      ('morgen früh um 6 Abfahrt', 'früh Abfahrt', (6, 0)),
      ('morgen um 8 Zahnarzt', 'Zahnarzt', (8, 0)),
      // Six can be either: as it is written.
      ('morgen 6 Uhr Abfahrt', 'Abfahrt', (6, 0)),
      ('morgen halb sieben Abfahrt', 'Abfahrt', (6, 30)),
      ('morgen halb vier Zahnarzt', 'Zahnarzt', (15, 30)),
      ('morgen um halb 4 Zahnarzt', 'Zahnarzt', (15, 30)),
      ('morgen halb acht Abfahrt', 'Abfahrt', (7, 30)),
      ('morgen Abend halb acht Kino', 'Abend Kino', (19, 30)),
      ('morgen Viertel nach 3 Turnen', 'Turnen', (15, 15)),
      ('morgen Viertel vor 8 Uhr Schule', 'Schule', (7, 45)),
      ('morgen dreiviertel 4 Turnen', 'Turnen', (15, 45)),
      ('tomorrow half past 3 dentist', 'dentist', (15, 30)),
      ('tomorrow at quarter to 9 am dentist', 'dentist', (8, 45)),
      ('tomorrow 3 a.m. taxi', 'taxi', (3, 0)),
      ('mañana a las tres y media dentista', 'dentista', (15, 30)),
    ]) {
      final q = parseQuickEntry(text, today: DateTime(2026, 12, 27));
      expect(
        (q.title, q.time?.$1, q.time?.$2),
        (title, time.$1, time.$2),
        reason: text,
      );
    }
    // A range moves as a whole.
    expect(
      parseQuickEntry(
        'morgen 3 bis 5 Uhr Turnen',
        today: DateTime(2026, 12, 27),
      ).time,
      (15, 0, 17, 0),
    );
    // No times at all.
    expect(read('halb so wild'), 'halb so wild | - | -');
    expect(read('Viertel vor 8 Jahren'), startsWith('Viertel vor 8 Jahren'));
  });

  test('29 February without a year is in the next leap year (#435)', () {
    expect(
      parseQuickEntry(
        '29.2. Leos Geburtstag',
        today: DateTime(2026, 12, 27),
      ).days,
      [DateTime(2028, 2, 29)],
    );
    expect(
      parseQuickEntry('30.2. nichts', today: DateTime(2026, 12, 27)).days,
      isEmpty,
    );
  });

  test('without a day: only a title and maybe a time', () {
    expect(read('Oma anrufen'), 'Oma anrufen | - | -');
    expect(read('16 Uhr Kinderarzt'), 'Kinderarzt | - | 16:00');
    // "So" and "Sa" inside a title stay words.
    expect(read('Ich mache das So'), 'Ich mache das So | - | -');
    expect(read(''), ' | - | -');
  });
}
