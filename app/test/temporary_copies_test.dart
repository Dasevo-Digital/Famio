import 'dart:io';

import 'package:famio/src/platform/temporary_copies.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

/// Photos, scans and files the pickers, the scanner and the share sheet
/// copy for Famio stay as plain files in temporary folders, also of health
/// letters: they go at signing out, and the start takes the old ones
/// (#515).
void main() {
  late Directory root;
  setUp(() => root = Directory.systemTemp.createTempSync('famio_copies_'));
  tearDown(() => root.deleteSync(recursive: true));

  final twoHoursAgo = DateTime.now().subtract(const Duration(hours: 2));

  File file(String path, {DateTime? changed}) {
    final f = File(p.join(root.path, path))
      ..createSync(recursive: true)
      ..writeAsStringSync('x');
    if (changed != null) f.setLastModifiedSync(changed);
    return f;
  }

  /// Whether [folder] counts [name] as one of its copies.
  bool takes(CopyFolder folder, String name) =>
      folder.matching?.hasMatch(name) ?? true;

  group('the folders', () {
    test('Android: the pickers, the scanner, shares and the camera', () {
      final folders = TemporaryCopies.foldersOf(
        TargetPlatform.android,
        temp: '/data/cache',
        systemTemp: '/data/cache',
      );
      final whole = {
        for (final f in folders)
          if (f.matching == null) f.path,
      };
      expect(whole, {
        p.join('/data/cache', 'file_picker'),
        p.join('/data/cache', 'shared'),
        p.join('/data/cache', 'share_plus'),
        p.join('/data/cache', 'mlkit_docscan_ui_client'),
      });
      final camera = folders.firstWhere(
        (f) => f.path == '/data/cache' && f.matching != null,
      );
      for (final name in [
        '0f8b7f3c-6c1e-4a8e-9f00-1a2b3c4d5e6f4815162342.jpg',
        'scaled_0f8b7f3c-6c1e-4a8e-9f00-1a2b3c4d5e6f4815162342.jpg',
        // From the gallery: a folder per photo, and the smaller one.
        '0f8b7f3c-6c1e-4a8e-9f00-1a2b3c4d5e6f',
        'scaled_1000012345.jpg',
      ]) {
        expect(takes(camera, name), isTrue, reason: name);
      }
      // Famio's own: its copies for other apps, the siren, an update.
      for (final name in ['famio_open', 'sos-siren.wav', 'famio-2.0.apk']) {
        expect(
          folders.any((f) => f.path == '/data/cache' && takes(f, name)),
          isFalse,
          reason: name,
        );
      }
    });

    test('iPhone: the temporary folder and the opened calendar files', () {
      final folders = TemporaryCopies.foldersOf(
        TargetPlatform.iOS,
        temp: '/app/Library/Caches',
        systemTemp: '/app/tmp',
        documents: '/app/Documents',
      );
      expect(
        folders.map((f) => f.path),
        contains(p.join('/app/Documents', 'Inbox')),
      );
      expect(
        folders.map((f) => f.path),
        contains(p.join('/app/tmp', 'shared')),
      );
      final tmp = folders.firstWhere((f) => f.path == '/app/tmp');
      for (final name in [
        'image_picker_6E7F0A1B-2C3D-4E5F-8091-A2B3C4D5E6F7.jpg',
        '6E7F0A1B-2C3D-4E5F-8091-A2B3C4D5E6F7',
        'shared',
        'de.dasevo.famio-Inbox',
        'famio-text-1764000000000.pdf',
        'famio-import-1764000000000.pdf',
      ]) {
        expect(takes(tmp, name), isTrue, reason: name);
      }
      for (final name in ['.hidden', 'WebKit', 'com.apple.thing']) {
        expect(takes(tmp, name), isFalse, reason: name);
      }
      // Nothing of the caches, where Famio keeps its own.
      expect(folders.any((f) => f.path.contains('Caches')), isFalse);
    });

    test('Linux: dropped files in the user\'s own folder, the old shared '
        'one goes', () {
      final folders = TemporaryCopies.foldersOf(
        TargetPlatform.linux,
        temp: '/tmp',
        systemTemp: '/tmp',
        support: '/home/u/.local/share/famio',
      );
      expect(
        folders.map((f) => f.path),
        containsAll([
          p.join('/home/u/.local/share/famio', 'famio-drop'),
          p.join('/tmp', 'famio-drop'),
        ]),
      );
      expect(
        folders
            .firstWhere((f) => f.path == p.join('/tmp', 'famio-drop'))
            .leftover,
        isTrue,
      );
    });
  });

  group('the clean-up', () {
    test('at signing out takes every copy, nothing else', () {
      final photo = file('cache/file_picker/1/brief.pdf');
      final shot = file('cache/0f8b7f3c-6c1e-4a8e-9f00-1a2b3c4d5e6f1.jpg');
      final own = file('cache/famio_open/doc.pdf');
      final export = file('Export/famio-export.zip');
      TemporaryCopies.sweep(
        TemporaryCopies.foldersOf(
          TargetPlatform.android,
          temp: p.join(root.path, 'cache'),
          systemTemp: p.join(root.path, 'cache'),
        ),
      );
      expect(photo.existsSync(), isFalse);
      expect(shot.existsSync(), isFalse);
      expect(own.existsSync(), isTrue);
      expect(export.existsSync(), isTrue);
    });

    test('at the start takes only what is older than an hour', () {
      final folder = CopyFolder(p.join(root.path, 'copies'));
      final old = file('copies/old.jpg', changed: twoHoursAgo);
      final fresh = file('copies/new.jpg');
      // A copy keeps its original's time; the folder it went into is new.
      final copied = file('copies/share/brief.pdf', changed: twoHoursAgo);
      final stale = file('copies/stale/brief.pdf', changed: twoHoursAgo);
      // Folders keep no time of their own on Windows' dart:io: old folders
      // are tried where `touch` sets it.
      final oldFolder = !Platform.isWindows;
      if (oldFolder) {
        final stamp =
            '${twoHoursAgo.year}${_two(twoHoursAgo.month)}'
            '${_two(twoHoursAgo.day)}${_two(twoHoursAgo.hour)}'
            '${_two(twoHoursAgo.minute)}';
        Process.runSync('touch', ['-m', '-t', stamp, p.dirname(stale.path)]);
      }
      TemporaryCopies.sweep([
        folder,
      ], before: DateTime.now().subtract(TemporaryCopies.startAge));
      expect(old.existsSync(), isFalse);
      expect(fresh.existsSync(), isTrue);
      expect(copied.existsSync(), isTrue);
      expect(stale.existsSync(), !oldFolder);
    });

    test('takes a link, never what it points to', () {
      // Windows makes links only with developer rights.
      if (Platform.isWindows) return;
      final target = file('elsewhere/kept.pdf');
      final link = Link(p.join(root.path, 'copies', 'link'))
        ..createSync(target.path, recursive: true);
      final folder = CopyFolder(p.join(root.path, 'copies'));
      TemporaryCopies.sweep([folder], before: DateTime.now());
      expect(link.existsSync(), isTrue);
      TemporaryCopies.sweep([folder]);
      expect(link.existsSync(), isFalse);
      expect(target.existsSync(), isTrue);
    });

    test('an emptied folder of an older version goes', () {
      file('old/famio-drop/brief.pdf');
      final folder = CopyFolder(
        p.join(root.path, 'old', 'famio-drop'),
        leftover: true,
      );
      TemporaryCopies.sweep([folder]);
      expect(Directory(folder.path).existsSync(), isFalse);
    });

    test('a missing folder is no failure', () {
      TemporaryCopies.sweep([CopyFolder(p.join(root.path, 'none'))]);
    });
  });

  test('Linux keeps dropped files to the user', () async {
    if (!Platform.isLinux) return;
    final copy = file('drop/brief.pdf');
    await TemporaryCopies.keepPrivate(copy.path);
    await TemporaryCopies.keepPrivate(p.dirname(copy.path), folder: true);
    expect(copy.statSync().mode & 0x1ff, 0x180); // 600
    expect(
      Directory(p.dirname(copy.path)).statSync().mode & 0x1ff,
      0x1c0,
    ); // 700
  });

  test('the sweep runs on another isolate with the same rules', () async {
    final root = Directory.systemTemp.createTempSync('famio-sweep-');
    addTearDown(() => root.deleteSync(recursive: true));
    final copies = Directory(p.join(root.path, 'copies'))..createSync();
    File(p.join(copies.path, 'photo.jpg')).writeAsStringSync('x');
    File(p.join(root.path, 'famio-text-1')).writeAsStringSync('x');
    File(p.join(root.path, 'someone-else')).writeAsStringSync('x');
    await TemporaryCopies.sweepElsewhere([
      (copies.path, null, false),
      (root.path, r'^famio-(text|import)-', false),
    ], null);
    expect(copies.listSync(), isEmpty);
    expect(File(p.join(root.path, 'famio-text-1')).existsSync(), isFalse);
    expect(File(p.join(root.path, 'someone-else')).existsSync(), isTrue);
  });
}

String _two(int n) => n.toString().padLeft(2, '0');
