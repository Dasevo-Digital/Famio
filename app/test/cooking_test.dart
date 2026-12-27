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

  // Recipes from the web often lack the blank, and Thermomix recipes put
  // everything between slashes (#700).
  for (final (step, minutes) in const [
    ('Bei 180 Grad ca.30 Min. backen.', [30.0]),
    ('Den Teig mind.20 Minuten ruhen lassen.', [20.0]),
    ('Umluft 160 °C/30 Minuten backen', [30.0]),
    ('100°C/Stufe 1/10 Min. garen', [10.0]),
    ('10 Min./100°C/Stufe 1', [10.0]),
    ('5 Sek./Stufe 5 zerkleinern', [5 / 60]),
    ('Alles 10/12 Min. kochen', [10.0]),
    ('(20 Min.)', [20.0]),
    ('1/2 Std. ziehen lassen', [30.0]),
    ('3/4 Stunde backen', [45.0]),
    ('1 1/2 Std. schmoren', [90.0]),
    ('1/2 bis 3/4 Stunde', [30.0]),
  ]) {
    test('"$step"', () {
      expect(stepTimers(step), [
        for (final m in minutes) Duration(seconds: (m * 60).round()),
      ]);
    });
  }

  test('amounts and temperatures are no timers', () {
    expect(stepTimers('200 g Mehl, 4 Stück Butter, 3 Hände voll'), isEmpty);
    expect(stepTimers('Auf 180 °C vorheizen'), isEmpty);
    expect(stepTimers('Über Nacht, 48 Stunden marinieren'), isEmpty);
  });
}
