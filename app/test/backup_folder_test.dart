// The ways into the folder for automatic backups (#711): the channel of
// phones and Macs, and plain paths on Windows and Linux.
import 'dart:io';

import 'package:famio/src/platform/backup_folder.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('each platform has its own', () {
    final of = {
      for (final platform in TargetPlatform.values)
        platform: () {
          debugDefaultTargetPlatformOverride = platform;
          return BackupFolders() is ChannelBackupFolders;
        }(),
    };
    debugDefaultTargetPlatformOverride = null;
    expect(
      {
        for (final MapEntry(:key, :value) in of.entries)
          if (value) key,
      },
      {TargetPlatform.android, TargetPlatform.iOS, TargetPlatform.macOS},
    );
  });

  test('the channel: what is asked, and errors by their name', () async {
    const channel = MethodChannel('famio/backup_folder');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <List<Object?>>[];
    Object? answer;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add([call.method, call.arguments]);
      if (answer case final PlatformException error) throw error;
      return answer;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    const folders = ChannelBackupFolders();

    expect(await folders.pick(title: 'Ordner'), isNull);
    answer = {'folder': 'neu', 'name': 'iCloud Drive'};
    final chosen = (await folders.pick(title: 'Ordner'))!;
    expect((chosen.token, chosen.name), ('neu', 'iCloud Drive'));
    expect((await folders.open('alt')).token, 'neu');
    answer = ['a', 'b'];
    expect(await folders.list('neu'), ['a', 'b']);
    answer = null;
    await folders.write('neu', '/von', 'name');
    await folders.read('neu', 'name', '/nach');
    await folders.delete('neu', 'name');
    await folders.release('neu');
    expect(calls.skip(3), [
      [
        'list',
        {'folder': 'neu'},
      ],
      [
        'write',
        {'folder': 'neu', 'source': '/von', 'name': 'name'},
      ],
      [
        'read',
        {'folder': 'neu', 'name': 'name', 'target': '/nach'},
      ],
      [
        'delete',
        {'folder': 'neu', 'name': 'name'},
      ],
      [
        'release',
        {'folder': 'neu'},
      ],
    ]);

    for (final (code, matcher) in [
      ('gone', isA<BackupFolderGone>()),
      ('full', isA<BackupFolderFull>()),
      ('failed', isA<PlatformException>()),
    ]) {
      answer = PlatformException(code: code);
      await expectLater(folders.open('neu'), throwsA(matcher));
      await expectLater(folders.write('neu', 'a', 'b'), throwsA(matcher));
    }
  });

  group('paths', () {
    late Directory root, folder;
    late File source;
    const folders = PathBackupFolders();
    setUp(() {
      root = Directory.systemTemp.createTempSync('famio_folder_');
      folder = Directory(p.join(root.path, 'Sicherungen'))..createSync();
      source = File(p.join(root.path, 'neu'))..writeAsStringSync('ganz');
    });
    tearDown(() => root.deleteSync(recursive: true));

    test('in and out again, never over an older one', () async {
      final opened = await folders.open(folder.path);
      expect((opened.token, opened.name), (folder.path, 'Sicherungen'));
      Directory(p.join(folder.path, 'Unterordner')).createSync();
      await folders.write(folder.path, source.path, 'a');
      expect(await folders.list(folder.path), ['a']);
      final back = p.join(root.path, 'back');
      await folders.read(folder.path, 'a', back);
      expect(File(back).readAsStringSync(), 'ganz');
      source.writeAsStringSync('anders');
      await expectLater(
        folders.write(folder.path, source.path, 'a'),
        throwsA(isA<FileSystemException>()),
      );
      expect(File(p.join(folder.path, 'a')).readAsStringSync(), 'ganz');
      // A copy that fails leaves no half behind, also at the last step.
      Directory(p.join(folder.path, 'c')).createSync();
      await expectLater(
        folders.write(folder.path, source.path, 'c'),
        throwsA(isA<FileSystemException>()),
      );
      await expectLater(
        folders.write(folder.path, p.join(root.path, 'fehlt'), 'b'),
        throwsA(isA<FileSystemException>()),
      );
      expect(await folders.list(folder.path), ['a']);
      await folders.delete(folder.path, 'a');
      expect(await folders.list(folder.path), isEmpty);
    });

    test('a folder that is gone is not made anew', () async {
      folder.deleteSync();
      for (final call in <Future<void> Function()>[
        () => folders.open(folder.path),
        () => folders.list(folder.path),
        () => folders.write(folder.path, source.path, 'a'),
        () => folders.read(folder.path, 'a', p.join(root.path, 'back')),
        () => folders.delete(folder.path, 'a'),
      ]) {
        await expectLater(call(), throwsA(isA<BackupFolderGone>()));
      }
      expect(folder.existsSync(), isFalse);
    });
  });
}
