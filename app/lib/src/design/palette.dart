import 'dart:math';

import 'package:flutter/material.dart';
import 'app_icons.dart';

// l10n-begin: Namen im Code und in Tests, angezeigt wird SectionTitle.title
/// The app's areas. Each has its own pastel color and icon, so children
/// (and tired parents) find their way by color.
enum FamioSection {
  home('Start', AppIcons.house, Color(0xFFFFEDB3), Color(0xFFE89B1A)),
  tasks(
    'Aufgaben',
    AppIcons.checkSquareOffset,
    Color(0xFFC9F0DD),
    Color(0xFF2A9D6E),
  ),
  shopping('Einkauf', AppIcons.basket, Color(0xFFFFDCC8), Color(0xFFE8703A)),
  calendar(
    'Kalender',
    AppIcons.calendarHeart,
    Color(0xFFE4DAFF),
    Color(0xFF7B5BE0),
  ),
  chat('Chat', AppIcons.chatsCircle, Color(0xFFD3EBFF), Color(0xFF3587D6)),
  documents(
    'Dokumente',
    AppIcons.folderSimpleStar,
    Color(0xFFF4E4CF),
    Color(0xFFB07A3C),
  ),
  kids('Kinder', AppIcons.baby, Color(0xFFFFD6E4), Color(0xFFDB4A7E)),
  timetable(
    'Stundenplan',
    AppIcons.backpack,
    Color(0xFFF5D9F1),
    Color(0xFFA8479E),
  ),
  location(
    'Standort',
    AppIcons.mapPinned,
    Color(0xFFCCEFEA),
    Color(0xFF16927F),
  ),
  chores('Ämter', AppIcons.trophy, Color(0xFFFFE2B5), Color(0xFFD9820B)),
  meals('Essen', AppIcons.cookingPot, Color(0xFFE6F2C4), Color(0xFF6E8F12)),
  budget('Finanzen', AppIcons.wallet, Color(0xFFD9F0E4), Color(0xFF1F8A5B)),
  health('Medizin', AppIcons.pill, Color(0xFFFFDADA), Color(0xFFD2475A)),
  contacts('Kontakte', AppIcons.bookUser, Color(0xFFDDE3FF), Color(0xFF4F5BD5)),
  settings(
    'Einstellungen',
    AppIcons.gearSix,
    Color(0xFFE6E8F0),
    Color(0xFF636A8A),
  );

  // l10n-end
  const FamioSection(this.label, this.icon, this.tint, this.strong);

  final String label;
  final IconData icon;

  /// Soft background color (light mode).
  final Color tint;

  /// Saturated accent for icons, color dots and selection. As text or as a
  /// button behind white text it is darkened as far as needed, see
  /// [FamioColors.text] and [FamioColors.fill].
  final Color strong;
}

/// Neutral colors of the design, available via `FamioColors.of(context)`.
@immutable
class FamioColors extends ThemeExtension<FamioColors> {
  const FamioColors({
    required this.background,
    required this.surface,
    required this.surfaceSoft,
    required this.ink,
    required this.inkSoft,
    required this.line,
    required this.shadow,
    required this.dark,
    this.highContrast = false,
  });

  static const light = FamioColors(
    background: Color(0xFFFFF8F1),
    surface: Colors.white,
    surfaceSoft: Color(0xFFFFF0E3),
    ink: Color(0xFF2D3150),
    // Darker than it looks necessary: 4.5:1 even on grey cards (WCAG AA).
    inkSoft: Color(0xFF646988),
    line: Color(0xFFF0E5DA),
    shadow: Color(0x1A8A5A3C),
    dark: false,
  );

  static const darkColors = FamioColors(
    background: Color(0xFF1B1D2B),
    surface: Color(0xFF262A3D),
    surfaceSoft: Color(0xFF30354F),
    ink: Color(0xFFF4F1FA),
    inkSoft: Color(0xFFA9ADC6),
    line: Color(0xFF383E5A),
    shadow: Color(0x40000000),
    dark: true,
  );

  final Color background;
  final Color surface;
  final Color surfaceSoft;
  final Color ink;
  final Color inkSoft;
  final Color line;
  final Color shadow;
  final bool dark;

  /// "Hoher Kontrast" (setting or system): accents and grey text are
  /// darkened (light) or brightened (dark) until text reaches
  /// [contrastTarget] (WCAG AAA), and cards get visible outlines.
  final bool highContrast;

  /// These colors with [highContrast] switched on.
  FamioColors withHighContrast() => FamioColors(
    background: background,
    surface: surface,
    surfaceSoft: surfaceSoft,
    ink: ink,
    inkSoft: dark ? const Color(0xFFD0D3E4) : const Color(0xFF3E4259),
    // Outlines instead of soft shadows: at least 3:1 to the page.
    line: dark ? const Color(0xFF8E94B8) : const Color(0xFF7D8199),
    shadow: shadow,
    dark: dark,
    highContrast: true,
  );

  static FamioColors of(BuildContext context) =>
      Theme.of(context).extension<FamioColors>()!;

  /// Background tint of [section], toned down in dark mode.
  Color tint(FamioSection section) => dark
      ? Color.alphaBlend(section.strong.withValues(alpha: 0.22), surface)
      : section.tint;

  /// Accent of [section], slightly brighter in dark mode for contrast.
  Color strong(FamioSection section) => readable(
    dark ? Color.lerp(section.strong, Colors.white, 0.18)! : section.strong,
    on: tint(section),
  );

  /// Destructive actions and errors, in a friendly red.
  Color get danger =>
      text(dark ? const Color(0xFFFF8F8F) : const Color(0xFFD64545));

  /// Contrast of text in [highContrast] mode (WCAG AAA; AA would be 4.5).
  static const contrastTarget = 7.0;

  /// Contrast of text otherwise (WCAG AA).
  static const textTarget = 4.5;

  /// Head room above a target: rendering (anti-aliasing, blending) shifts
  /// measured contrast by a few hundredths.
  static const _margin = 0.15;

  /// [color] as text, or as an icon or line read on its own: darkened
  /// (brightened in dark mode) just until it reaches [textTarget] on the
  /// page, on cards and on [on]. Icons and fills keep the brighter accent,
  /// so sections stay colorful; with [highContrast] as [readable].
  Color text(Color color, {Color? on}) {
    if (highContrast) return readable(color, on: on);
    final grounds = [background, surface, surfaceSoft, ?on];
    return _toward(
      color,
      dark ? Colors.white : Colors.black,
      (c) => grounds.every((g) => contrast(c, g) >= textTarget + _margin),
      'text${on?.toARGB32()}',
    );
  }

  /// [color] as the fill behind [onStrong] text (buttons, chosen chips):
  /// darkened until the text on it reaches [target], 4.5:1 for text or 3:1
  /// for an icon alone; with [highContrast] as [readable].
  Color fill(Color color, {double target = textTarget}) {
    if (highContrast) return readable(color);
    return _toward(
      color,
      Colors.black,
      (c) => contrast(onStrong, c) >= target + _margin,
      'fill$target',
    );
  }

  /// The text tone of [section] (see [text]).
  Color sectionText(FamioSection section, {Color? on}) =>
      text(strong(section), on: on);

  static final _tones = <String, Color>{};

  /// The first step from [color] towards [target] that is [ok]; cached,
  /// since every text in a list asks.
  Color _toward(
    Color color,
    Color target,
    bool Function(Color) ok,
    String kind,
  ) => _tones.putIfAbsent('$dark|$kind|${color.toARGB32()}', () {
    for (var t = 0.0; t <= 1; t += 0.02) {
      final c = Color.lerp(color, target, t)!;
      if (ok(c)) return c;
    }
    return target;
  });

  /// Outline for cards, chips and round buttons in [highContrast] mode.
  BorderSide? get outline =>
      highContrast ? BorderSide(color: line, width: 1.5) : null;

  /// [color] as text or icon: unchanged normally; with [highContrast]
  /// darkened (or brightened in dark mode) until it reaches
  /// [contrastTarget] on the page, on cards and on [on] – and white text
  /// on it does too.
  Color readable(Color color, {Color? on}) {
    if (!highContrast) return color;
    final grounds = [background, surface, surfaceSoft, ?on];
    final target = dark ? Colors.white : Colors.black;
    var result = color;
    for (var t = 0.0; t <= 1; t += 0.04) {
      result = Color.lerp(color, target, t)!;
      if (grounds.every((g) => contrast(result, g) >= contrastTarget) &&
          (dark || contrast(result, Colors.white) >= contrastTarget)) {
        break;
      }
    }
    return result;
  }

  /// Text and icons on a [strong] fill: white, but near-black in dark
  /// mode with [highContrast], where the fills are bright.
  Color get onStrong =>
      highContrast && dark ? const Color(0xFF12131C) : Colors.white;

  /// WCAG contrast ratio of two colors (1 … 21).
  static double contrast(Color a, Color b) {
    final la = a.computeLuminance(), lb = b.computeLuminance();
    return (max(la, lb) + 0.05) / (min(la, lb) + 0.05);
  }

  List<BoxShadow> get softShadow => [
    BoxShadow(color: shadow, blurRadius: 24, offset: const Offset(0, 8)),
  ];

  @override
  FamioColors copyWith() => this;

  @override
  FamioColors lerp(FamioColors? other, double t) =>
      t < 0.5 ? this : (other ?? this);
}

/// Colors for people and categories picked by users.
const famioPalette = [
  0xFF3587D6,
  0xFFE8703A,
  0xFF2A9D6E,
  0xFFDB4A7E,
  0xFF7B5BE0,
  0xFFE89B1A,
  0xFF1AA3A3,
  0xFFB07A3C,
];

/// Fixed-width text (addresses, codes, fingerprints): "monospace" names such
/// a font on Android, Linux and the web; iPhone, iPad and Mac know Menlo.
const monoFallback = ['Menlo', 'Courier New', 'Courier'];
