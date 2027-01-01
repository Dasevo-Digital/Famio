import 'package:famio/src/data/event_extract.dart';
import 'package:flutter_test/flutter_test.dart';

/// Times as people type and write them. Reading them has gone wrong more
/// than once with the next correction (#435, #695): add a line here before
/// changing anything.
void main() {
  // A Sunday.
  final today = DateTime(2026, 12, 27);
  String two(int n) => n.toString().padLeft(2, '0');

  group('typed by hand', () {
    for (final (text, time) in const [
      // One hour: 1 to 5 is in the afternoon.
      ('morgen um 1 Essen', '13:00'),
      ('morgen um 3 Zahnarzt', '15:00'),
      ('morgen 5 Uhr Turnen', '17:00'),
      ('morgen 3:30 Uhr Zahnarzt', '15:30'),
      ('morgen um 6 Abfahrt', '6:00'),
      ('morgen um 8 Zahnarzt', '8:00'),
      ('morgen um 16 Zahnarzt', '16:00'),
      ('morgen 16:45 Zahnarzt', '16:45'),
      // Unless something says otherwise.
      ('morgen 03:30 Uhr Taxi', '3:30'),
      ('morgen früh um 5 Abfahrt', '5:00'),
      ('morgen um 4 Uhr morgens Taxi', '4:00'),
      ('heute Nacht um 3 Taxi', '3:00'),
      ('heute Nacht 2 Uhr Mondfinsternis', '2:00'),
      ('heute Nacht um 11 Abholen', '23:00'),
      // The zero of a date is none of the time.
      ('12.03. um 3 Zahnarzt', '15:00'),
      ('12.3. um 3 Zahnarzt', '15:00'),
      ('05.01. um 5 Zahnarzt', '17:00'),
      ('03.03.2027 3 Uhr Zahnarzt', '15:00'),
      ('12.03. 03:00 Uhr Taxi', '3:00'),
      // Half and quarter hours.
      ('morgen halb 4 Zahnarzt', '15:30'),
      ('morgen halb vier Zahnarzt', '15:30'),
      ('morgen halb 1 Essen', '12:30'),
      ('morgen halb sieben Abfahrt', '6:30'),
      ('morgen halb acht Abfahrt', '7:30'),
      ('morgen Abend halb acht Kino', '19:30'),
      ('morgen Elternabend halb acht', '19:30'),
      ('morgen früh halb 6 Abfahrt', '5:30'),
      ('heute Nacht halb 12 Abholen', '23:30'),
      ('heute Nacht halb 3 Taxi', '2:30'),
      ('morgen Viertel nach 3 Turnen', '15:15'),
      ('morgen Viertel vor 8 Schule', '7:45'),
      ('morgen dreiviertel 4 Turnen', '15:45'),
      // From … to: both move.
      ('morgen 3 bis 5 Uhr Turnen', '15:00-17:00'),
      ('morgen 16-17 Uhr Turnen', '16:00-17:00'),
      ('morgen 8 bis 12 Uhr Basar', '8:00-12:00'),
      ('morgen von 10 bis 2 Uhr Basar', '10:00-14:00'),
      ('Samstag von halb 3 bis 5 Uhr Kindergeburtstag', '14:30-17:00'),
      ('Samstag halb 3 bis 5 Kindergeburtstag', '14:30'),
      ('morgen halb 6 bis halb 8 Training', '17:30-19:30'),
      ('morgen halb 8 bis halb 10 Training', '7:30-9:30'),
      ('morgen Abend halb 8 bis halb 10 Training', '19:30-21:30'),
      ('morgen halb 11 bis halb 1 Frühstück', '10:30-12:30'),
      ('morgen 3 bis halb 5 Turnen', '15:00-16:30'),
      ('morgen 8 bis halb 10 Turnen', '8:00-9:30'),
      ('morgen 11 bis halb 1 Brunch', '11:00-12:30'),
      ('morgen 15 bis halb 7 Fest', '15:00-18:30'),
      ('morgen halb 3 bis 17 Uhr Fest', '14:30-17:00'),
      // An end after noon: written in 24 hours.
      ('morgen 5 bis 14 Uhr Frühschicht', '5:00-14:00'),
      ('morgen 5:30 bis 13 Uhr Dienst', '5:30-13:00'),
      ('morgen halb 6 bis 14 Uhr Dienst', '5:30-14:00'),
      ('morgen 5 bis 9 Uhr Frühdienst', '5:00-9:00'),
      ('morgen 20 bis 2 Uhr Party', '20:00-2:00'),
      ('morgen 22 bis 6 Uhr Nachtschicht', '22:00-6:00'),
      // At night the end is the next morning, also in twelve hours.
      ('morgen Nachtdienst 10 bis 6 Uhr', '22:00-6:00'),
      ('morgen Nacht 11 bis 2 Uhr Umzug', '23:00-2:00'),
      ('morgen Nachtschicht 9 bis 5 Uhr', '21:00-5:00'),
      ('morgen Nachtdienst 7 bis 7 Uhr', '19:00-7:00'),
      ('morgen Nachtdienst 20 bis 8 Uhr', '20:00-8:00'),
      ('morgen Nachtdienst 19:30 bis 7:45 Uhr', '19:30-7:45'),
      ('morgen Nachtdienst 9:30 bis 6:15 Uhr', '21:30-6:15'),
      ('heute Nacht halb 11 bis 3 Uhr Flug', '22:30-3:00'),
      ('heute Nacht 11 bis halb 3 Flug', '23:00-2:30'),
      // … or still before midnight, or early.
      ('heute Nacht 9 bis 11 Uhr Sternschnuppen', '21:00-23:00'),
      ('heute Nacht 10 bis 12 Uhr Sternschnuppen', '22:00-0:00'),
      ('heute Nacht 20 bis 11 Uhr Fest', '20:00-23:00'),
      ('heute Nacht 2 bis 4 Uhr Mondfinsternis', '2:00-4:00'),
      // A night shift needs no "Uhr".
      ('morgen Nachtdienst 22 bis 6', '22:00-6:00'),
      ('morgen Nachtschicht 9 bis 5', '21:00-5:00'),
      ('morgen Nachtschicht von 21:30 bis 6', '21:30-6:00'),
      ('morgen Nachtschicht halb 10 bis 6', '21:30-6:00'),
      ('Montag 22-6 Nachtwache', '22:00-6:00'),
      ('morgen Nachtdienst 3 bis 4 Leute', '-'),
      ('morgen Nachtdienst 8 bis 10 Leute', '-'),
      // Not a time at all.
      ('Viertel vor 8 Jahren', '-'),
      ('halb so wild', '-'),
      ('morgen 3 Eier kaufen', '-'),
    ]) {
      test(text, () => expect(_read(text, today, 'de', two), time));
    }
    for (final (text, lang, time) in const [
      ('tomorrow half past 3 dentist', 'en', '15:30'),
      ('tomorrow at quarter to 9 am dentist', 'en', '8:45'),
      ('tomorrow 3 a.m. taxi', 'en', '3:00'),
      ('tomorrow 3 pm dentist', 'en', '15:00'),
      ('tomorrow 2:30 - 4 pm party', 'en', '14:30-16:00'),
      ('tomorrow half past 5 to 14:00 early shift', 'en', '5:30-14:00'),
      ('tomorrow night shift 10 to 6', 'en', '22:00-6:00'),
      ('tomorrow night shift 10:00 to 6:00', 'en', '22:00-6:00'),
      ('tomorrow 9-5 night shift', 'en', '21:00-5:00'),
      ('tomorrow night shift 22 to 6', 'en', '22:00-6:00'),
      ('tomorrow night shift 10 pm to 6 am', 'en', '22:00-6:00'),
      ('tomorrow night shift 10 to 6 am', 'en', '22:00-6:00'),
      ('tomorrow at night 11:00 to 2:00 move', 'en', '23:00-2:00'),
      ('tomorrow 9 to 9:30 am call', 'en', '9:00-9:30'),
      ('tomorrow 11 to 1 pm brunch', 'en', '11:00-13:00'),
      ('mañana turno de noche 22 a 6', 'es', '22:00-6:00'),
      ('mañana turno de noche de 10 a 6 h', 'es', '22:00-6:00'),
      ('mañana guardia nocturna de 9 a 5', 'es', '21:00-5:00'),
      ('mañana a las tres y media dentista', 'es', '15:30'),
      ('mañana a las 9 menos cuarto dentista', 'es', '8:45'),
      ('mañana a las 7 de la tarde cena', 'es', '19:00'),
    ]) {
      test(text, () => expect(_read(text, today, lang, two), time));
    }
  });

  group('in a letter', () {
    for (final (text, span) in const [
      // As it is written …
      ('Arzt 12.3.2027 um 3 Uhr', '3:00-4:00'),
      ('Ausflug 12.3.2027 um 8 Uhr', '8:00-9:00'),
      ('Basar 12.3.2027 von 10 bis 14 Uhr', '10:00-14:00'),
      ('Basar 12.3.2027 von 10 bis 2 Uhr', '10:00-14:00'),
      ('Party 12.3.2027, 20 bis 2 Uhr', '20:00-+2:00'),
      ('Nachtdienst 12.3.2027 von 10 bis 6 Uhr', '22:00-+6:00'),
      ('Nachtdienst 12.3.2027, 22 bis 7 Uhr', '22:00-+7:00'),
      ('Nachtdienst 12.3.2027, 20 bis 8 Uhr', '20:00-+8:00'),
      ('Nachtdienst, Freitag, 12.3.2027, 10 bis 6 Uhr', '22:00-+6:00'),
      ('12.3.2027, 10 bis 6 Uhr Nachtdienst', '22:00-+6:00'),
      ('Flug in der Nacht am 12. März 2027 von 10 bis 11 Uhr', '22:00-23:00'),
      // Something else in the same line that is at night.
      (
        'Impftermin am 12.3.2027 von 9 bis 11 Uhr, nachts Notdienst 116117',
        '9:00-11:00',
      ),
      (
        'Flohmarkt am 12.3.2027 von 8 bis 12 Uhr, Aufbau in der Nacht',
        '8:00-12:00',
      ),
      (
        'Die Praxis ist nachts zu. Termin am 12.3.2027 von 9 bis 11 Uhr',
        '9:00-11:00',
      ),
      ('Übernachtung in der Nacht 12.3.2027, 11 bis 2 Uhr', '23:00-+2:00'),
      // … and as it is said.
      (
        'Leos Geburtstag\nam Freitag, 12.3.2027\nvon halb 3 bis 5 Uhr',
        '14:30-17:00',
      ),
      ('Training 12.3.2027 von halb 6 bis halb 8 Uhr', '17:30-19:30'),
      ('Turnen 12.3.2027 von 3 bis halb 5', '15:00-16:30'),
      ('Elternabend am 12.3.2027 um halb acht', '19:30-20:30'),
      (
        'Elternabend\nFreitag, 12.3.2027\num halb acht\nin der Aula',
        '19:30-20:30',
      ),
      (
        'Freitag, 12.3.2027\nhalb acht\nElternabend der Klasse 3b',
        '19:30-20:30',
      ),
      ('Ausflug am 12.3.2027, Abfahrt halb acht', '7:30-8:30'),
      ('Ausflug\n12.3.2027\nhalb acht', '7:30-8:30'),
    ]) {
      test(text.replaceAll('\n', ' / '), () {
        final e = extractEvents(text, now: today, language: 'de').single;
        String clock(DateTime d) => '${d.hour}:${two(d.minute)}';
        expect(e.allDay, isFalse);
        expect(e.start, isA<DateTime>().having((d) => d.day, 'day', 12));
        expect(
          '${clock(e.start)}-${e.end.day == e.start.day ? '' : '+'}'
          '${clock(e.end)}',
          span,
        );
      });
    }

    test('the parents\' evening before says nothing about the trip', () {
      final found = extractEvents(
        'Elternabend\n9.3.2027, 19:30 Uhr\nAusflug\n12.3.2027\nhalb acht',
        now: today,
        language: 'de',
      );
      expect(
        [for (final e in found) (e.title, e.start.hour, e.start.minute)],
        [('Elternabend', 19, 30), ('Ausflug', 7, 30)],
      );
    });
  });

  test('an end after midnight is on the next day', () {
    final start = DateTime(2026, 12, 31, 20);
    expect(timeEnd(start, 2, 0), DateTime(2027, 1, 1, 2));
    expect(timeEnd(start, 8, 0), DateTime(2027, 1, 1, 8));
    expect(timeEnd(start, 0, 0), DateTime(2027));
    expect(timeEnd(start, 10, 0), DateTime(2026, 12, 31, 21));
    expect(timeEnd(start, 23, 30), DateTime(2026, 12, 31, 23, 30));
    expect(timeEnd(start, null, null), DateTime(2026, 12, 31, 21));
    expect(
      timeEnd(DateTime(2026, 12, 31, 15), 9, 0),
      DateTime(2026, 12, 31, 16),
    );
  });
}

String _read(
  String text,
  DateTime today,
  String language,
  String Function(int) two,
) => switch (parseQuickEntry(text, today: today, language: language).time) {
  null => '-',
  (final h, final m, null, _) => '$h:${two(m)}',
  (final h, final m, final eh?, final em) => '$h:${two(m)}-$eh:${two(em ?? 0)}',
};
