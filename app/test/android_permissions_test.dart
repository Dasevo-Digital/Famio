// What the Android package may ask for (#734): tool/release.sh stops for a
// permission that is not on the list of tool/android_permissions.sh.
@TestOn('!windows')
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('permissions'));
  tearDown(() => dir.deleteSync(recursive: true));

  /// The check for a package asking for [names]; aapt2 is a stand-in.
  ProcessResult check(List<String> names) {
    final aapt = File(p.join(dir.path, 'aapt2'))
      ..writeAsStringSync(
        '#!/bin/sh\n'
        "echo 'package: de.status403.famio'\n"
        '${[for (final n in names) 'echo "uses-permission: name=\'$n\' maxSdkVersion=\'32\'"\n'].join()}',
      );
    Process.runSync('chmod', ['+x', aapt.path]);
    return Process.runSync('bash', [
      p.join('..', 'tool', 'android_permissions.sh'),
      aapt.path,
      'famio.apk',
    ]);
  }

  final manifest = File(
    p.join('android', 'app', 'src', 'main', 'AndroidManifest.xml'),
  ).readAsStringSync();
  final entries = [
    for (final m in RegExp(
      r'<uses-permission[^>]*android:name="([^"]+)"[^>]*>',
    ).allMatches(manifest))
      (name: m[1]!, removed: m[0]!.contains('tools:node="remove"')),
  ];

  test('what Famio asks for itself is on the list', () {
    final asked = [
      for (final e in entries)
        if (!e.removed) e.name,
    ];
    expect(asked, contains('android.permission.READ_CALENDAR'));
    final result = check([
      ...asked,
      'de.status403.famio.DYNAMIC_RECEIVER_NOT_EXPORTED_PERMISSION',
    ]);
    expect(result.exitCode, 0, reason: '${result.stderr}');
  });

  test('no access to all photos, videos, music and files', () {
    const media = [
      'android.permission.READ_EXTERNAL_STORAGE',
      'android.permission.READ_MEDIA_IMAGES',
      'android.permission.READ_MEDIA_VIDEO',
      'android.permission.READ_MEDIA_AUDIO',
    ];
    expect([
      for (final e in entries)
        if (e.removed) e.name,
    ], media);
    for (final name in media) {
      final result = check(['android.permission.INTERNET', name]);
      expect(result.exitCode, 1, reason: name);
      expect(result.stderr, contains(name));
    }
  });

  test('one that only looks like a known one stops, and so does no list', () {
    expect(check(['android.permission.READ']).exitCode, 1);
    expect(check(['com.example.permission.INTERNET']).exitCode, 1);
    expect(check([]).exitCode, 2);
  });
}
