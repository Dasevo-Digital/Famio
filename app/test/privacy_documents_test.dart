import 'dart:io';

import 'package:famio/src/environment.dart';
import 'package:flutter_test/flutter_test.dart';

/// The privacy information (#502) and the page for those who run Famio for
/// other families, in German, English and Spanish.
void main() {
  test('the app links the privacy information in its language', () {
    expect(AppEnv.privacyUrlFor('de'), AppEnv.privacyUrl);
    expect(AppEnv.privacyUrlFor('en'), endsWith('/docs/datenschutz.en.md'));
    expect(AppEnv.privacyUrlFor('es'), endsWith('/docs/datenschutz.es.md'));
    expect(AppEnv.privacyUrlFor('fr'), AppEnv.privacyUrl);
    for (final language in ['de', 'en', 'es']) {
      final name = AppEnv.privacyUrlFor(language).split('/').last;
      expect(File('../docs/$name').existsSync(), isTrue, reason: name);
    }
  });

  // A paragraph added to the German version only shows up here.
  test('the translations have the same parts as the German version', () {
    ({int sections, int bullets, int topics, int rows}) parts(String name) {
      final lines = File('../docs/$name').readAsLinesSync();
      return (
        sections: lines.where((l) => l.startsWith('## ')).length,
        bullets: lines.where((l) => l.startsWith('- ')).length,
        topics: lines.where((l) => l.startsWith('**')).length,
        rows: lines.where((l) => l.startsWith('| ')).length,
      );
    }

    for (final page in ['datenschutz', 'betrieb-fuer-andere']) {
      final german = parts('$page.md');
      expect(german.sections, greaterThan(4), reason: page);
      expect(parts('$page.en.md'), german, reason: page);
      expect(parts('$page.es.md'), german, reason: page);
    }
  });
}
