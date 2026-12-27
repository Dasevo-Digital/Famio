/// Times in a recipe step, e.g. "10 Minuten köcheln", "1,5 Std. backen" or
/// "1 Stunde 30 Minuten": the cooking mode offers each as a kitchen timer. A
/// range ("10–12 Min.") counts from its lower end, so nothing burns while
/// waiting.
List<Duration> stepTimers(String step) {
  final text = _inFigures(step);
  final found = <Duration>[];
  void add(Duration d) {
    // Longer than a day is no kitchen timer ("2 Stunden ziehen lassen" is).
    if (d > Duration.zero &&
        d <= const Duration(hours: 24) &&
        !found.contains(d)) {
      found.add(d);
    }
  }

  // Hours that minutes may still follow, and where they end.
  (Duration, int)? hours;
  for (final m in _time.allMatches(text)) {
    final amount = _number(m[1]!);
    if (amount == null) continue;
    final unit = m[3]!.toLowerCase();
    final isHours = unit.startsWith(RegExp('st|h'));
    final seconds = unit.startsWith(RegExp('se[kcg]'))
        ? amount // Sekunden, seconds, segundos
        : isHours
        ? amount *
              3600 // Stunden, hours, horas
        : amount * 60; // Minuten, minutes, minutos
    final d = Duration(seconds: seconds.round());
    if (hours case (final h, final end)?) {
      hours = null;
      final together =
          !isHours &&
          d < const Duration(hours: 1) &&
          _and.hasMatch(text.substring(end, m.start));
      add(together ? h + d : h);
      if (together) continue;
    }
    if (isHours && m[2] == null) {
      hours = (d, m.end);
    } else {
      add(d);
    }
  }
  if (hours case (final h, _)?) add(h);
  return found;
}

/// What stands between "1 Stunde" and "30 Minuten" when both are one time.
final _and = RegExp(r'^\s*(?:(?:und|and|y)\s+)?$', caseSensitive: false);

const _fractions = {'½': 0.5, '¼': 0.25, '¾': 0.75, '⅓': 1 / 3, '⅔': 2 / 3};

/// "10", "1,5", "1/2", "1 1/2", "½" or "1½".
double? _number(String text) {
  final glyph = _fractions[text[text.length - 1]];
  if (glyph != null) {
    final whole = text.substring(0, text.length - 1).trim();
    return whole.isEmpty ? glyph : (double.tryParse(whole) ?? 0) + glyph;
  }
  final parts = RegExp(r'^(?:(\d+)\s+)?(\d+)/(\d+)$').firstMatch(text);
  if (parts != null) {
    final below = int.parse(parts[3]!);
    return below == 0
        ? null
        : int.parse(parts[1] ?? '0') + int.parse(parts[2]!) / below;
  }
  return double.tryParse(text.replaceAll(',', '.'));
}

/// [step] with times in words as figures: "eine halbe Stunde" → "30 Min.".
String _inFigures(String step) {
  var text = step;
  for (final (words, figures) in _words) {
    text = text.replaceAll(words, figures);
  }
  return text.replaceAllMapped(_slash, (m) {
    final a = int.parse(m[1]!), b = int.parse(m[2]!);
    // "3/4 Std." is one, "10/12 Min." are two.
    if (a < b && const {2, 3, 4, 8}.contains(b)) return m[0]!;
    if (a < b && b <= 2 * a) return '$a–$b';
    // "Stufe 1/10 Min.": the first has nothing to do with the time.
    return '$a; $b';
  });
}

final _slash = RegExp(r'(?<![\d/])(\d+)\s*/\s*(\d+)(?![\d/])');

final _words = [
  for (final (words, figures) in const [
    (r'(?:einer?\s+)?dreiviertel\s*stunde', '45 Min.'),
    (r'(?:einer?\s+)?viertel\s*stunde', '15 Min.'),
    (r'(?:einer?\s+)?halben?\s+stunde', '30 Min.'),
    (r'(?:anderthalb|eineinhalb)(?=\s)', '1,5'),
    (r'zweieinhalb(?=\s)', '2,5'),
    (r'einer?(?=\s+(?:stunde|minute))', '1'),
    (r'(?:an|one)\s+hour\s+and\s+a\s+half', '90 min.'),
    (r'one\s+and\s+a\s+half(?=\s+hours)', '1.5'),
    (r'three[\s-]quarters\s+of\s+an\s+hour', '45 min.'),
    (r'(?:a\s+)?quarter\s+of\s+an\s+hour', '15 min.'),
    (r'half\s+an?\s+hour', '30 min.'),
    (r'(?:an|one)(?=\s+hour)', '1'),
    (r'(?:una|1)\s+hora\s+y\s+media', '90 min.'),
    (r'tres\s+cuartos\s+de\s+hora', '45 min.'),
    (r'(?:un\s+)?cuarto\s+de\s+hora', '15 min.'),
    (r'media\s+hora', '30 min.'),
    (r'una(?=\s+hora)', '1'),
  ])
    (
      RegExp(
        '(?<![a-zäöüßáéíóúñ0-9])$words(?![a-zäöüßáéíóúñ])',
        caseSensitive: false,
      ),
      figures,
    ),
];

// "10", "1,5", "1 1/2", "½", "10–12", "10-12", "10 bis 12", "10 to 12",
// "10 a 12", then the unit. "Std."/"h" for hours, "Min."/"min" for minutes.
const _figure = r'(?:\d+\s*[½¼¾⅓⅔]|[½¼¾⅓⅔]|(?:\d+\s+)?\d+/\d+|\d+(?:[.,]\d+)?)';
final _time = RegExp(
  // Not inside a number ("1.30"), but right after a word or a unit: "ca.30
  // Min.", "160 °C/30 Minuten" (#700).
  '(?<!\\d)(?<!\\d[.,/])($_figure)(\\s*(?:-|–|bis|to|a)\\s*$_figure)?\\s*'
  r'(sekunden|sekunde|sek\.?|seconds?|secs?|segundos?|seg\.?|'
  r'stunden|stunde|std\.?|hours?|hrs?|horas?|h|'
  r'minuten|minute|minutes|minutos?|mins?\.?|min\.?)'
  r'(?![a-zäöüß])',
  caseSensitive: false,
);
