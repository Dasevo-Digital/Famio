import 'package:famio/src/data/cooking.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('times in a step become timers', () {
    expect(stepTimers('Nudeln 10 Minuten kochen'), [
      const Duration(minutes: 10),
    ]);
    expect(stepTimers('Bei 180 °C 1,5 Std. backen'), [
      const Duration(minutes: 90),
    ]);
    expect(stepTimers('10–12 Min. ziehen lassen, dann 30 Sekunden rühren'), [
      const Duration(minutes: 10),
      const Duration(seconds: 30),
    ]);
    expect(stepTimers('Simmer for 20 minutes, rest 2 h'), [
      const Duration(minutes: 20),
      const Duration(hours: 2),
    ]);
    expect(stepTimers('Hornear 25 minutos'), [const Duration(minutes: 25)]);
    expect(stepTimers('Ruhen lassen: 1 Stunde'), [const Duration(hours: 1)]);
  });

  test('fractions, words and two units for one time (#407)', () {
    const half = Duration(minutes: 30), quarter = Duration(minutes: 15);
    const more = Duration(minutes: 90);
    for (final (step, times) in const [
      ('1/2 Stunde ziehen lassen', [half]),
      ('½ Stunde kochen', [half]),
      ('Eine halbe Stunde ruhen lassen', [half]),
      ('Eine Viertelstunde köcheln', [quarter]),
      ('eine dreiviertel Stunde backen', [Duration(minutes: 45)]),
      ('Mindestens eine Stunde kühlen', [Duration(hours: 1)]),
      ('1 ½ Stunden schmoren', [more]),
      ('1 1/2 Std. schmoren', [more]),
      ('Anderthalb Stunden schmoren', [more]),
      ('1 Stunde 30 Minuten backen', [more]),
      ('1 Std. und 30 Min. backen', [more]),
      ('bake 1 hour and 30 minutes', [more]),
      ('Bake for an hour and a half', [more]),
      ('Simmer half an hour', [half]),
      ('Cocer media hora', [half]),
      ('Hornear una hora y media', [more]),
      // Two times stay two.
      (
        '1 Stunde ruhen lassen, dann 30 Minuten backen',
        [Duration(hours: 1), half],
      ),
      ('1–2 Stunden garen, 30 Minuten ruhen', [Duration(hours: 1), half]),
      ('30 Minuten backen, 1 Stunde kühlen', [half, Duration(hours: 1)]),
    ]) {
      expect(stepTimers(step), times, reason: step);
    }
  });

  test('amounts and temperatures are no timers', () {
    expect(stepTimers('200 g Mehl, 4 Stück Butter, 3 Hände voll'), isEmpty);
    expect(stepTimers('Auf 180 °C vorheizen'), isEmpty);
    expect(stepTimers('Über Nacht, 48 Stunden marinieren'), isEmpty);
  });
}
