import 'package:famio/src/design/components.dart';
import 'package:famio/src/design/palette.dart';
import 'package:famio/src/design/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

/// Text buttons on tinted cards reach WCAG AA in every section's color
/// (#709): the accent is chosen for white cards.
void main() {
  for (final brightness in Brightness.values) {
    for (final high in [false, true]) {
      testWidgets('${brightness.name}${high ? ', high contrast' : ''}', (
        tester,
      ) async {
        final theme = famioTheme(brightness, highContrast: high);
        final c = theme.extension<FamioColors>()!;
        final tints = [
          for (final s in FamioSection.values) c.tint(s),
          theme.colorScheme.secondaryContainer,
          theme.colorScheme.error.withValues(alpha: 0.14),
        ];
        for (final tint in tints) {
          await tester.pumpWidget(
            MaterialApp(
              theme: theme,
              home: SoftCard(
                color: tint,
                child: TextButton(
                  onPressed: () {},
                  child: const Text('Weiter'),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final color = tester
              .renderObject<RenderParagraph>(find.text('Weiter'))
              .text
              .style!
              .color!;
          expect(
            FamioColors.contrast(color, Color.alphaBlend(tint, c.surface)),
            greaterThanOrEqualTo(4.5),
            reason: '$color on $tint',
          );
        }
      });
    }
  }

  testWidgets('the rest of the button stays as in the theme', (tester) async {
    final theme = famioTheme(Brightness.light);
    late ButtonStyle inside;
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: SoftCard(
          color: const Color(0xFFE6E8F0),
          child: Builder(
            builder: (context) {
              inside = TextButtonTheme.of(context).style!;
              return const SizedBox();
            },
          ),
        ),
      ),
    );
    final outside = theme.textButtonTheme.style!;
    expect(inside.shape, outside.shape);
    expect(inside.padding, outside.padding);
    expect(inside.textStyle, outside.textStyle);
  });
}
