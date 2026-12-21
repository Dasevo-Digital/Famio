import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:famio_server/famio_server.dart';
import 'package:image/image.dart' as img;
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

/// Previews that are ready do not wait behind new photos being converted,
/// smaller ones are made from a larger one, and still only one photo is
/// converted at a time (#664).
void main() {
  late FamioServerApp app;
  late Database blobs;
  late String owner;

  setUp(() {
    app = FamioServerApp.inMemory();
    blobs = sqlite3.openInMemory();
    owner = app.accounts.create(username: 'mama', displayName: 'Mama').id;
  });
  tearDown(() async {
    blobs.close();
    await app.close();
    Directory(app.dataDir).deleteSync(recursive: true);
  });

  FileStore store([ThumbnailRenderer? render]) => FileStore(
    app.db,
    blobs: blobs,
    dataDir: app.dataDir,
    records: app.records,
    renderThumbnail: render,
  );

  Future<StoredFile> photo(FileStore files, List<int> bytes) => files.save(
    owner: owner,
    name: 'foto.jpg',
    mime: 'image/jpeg',
    body: Stream.value(bytes),
  );

  Uint8List text(String s) => Uint8List.fromList(s.codeUnits);

  group('which conversions run', () {
    late FileStore files;
    // Each one: what it is made from, the size, and when it may finish.
    late List<(String, int, Completer<Uint8List?>)> runs;
    var active = 0;
    var most = 0;

    setUp(() {
      runs = [];
      active = most = 0;
      files = store((bytes, size) async {
        final done = Completer<Uint8List?>();
        runs.add((String.fromCharCodes(bytes), size, done));
        active++;
        if (active > most) most = active;
        try {
          return await done.future;
        } finally {
          active--;
        }
      });
    });

    /// Lets the conversion [n] begin.
    Future<void> begun(int n) async {
      while (runs.length <= n) {
        await Future<void>.delayed(Duration.zero);
      }
    }

    Future<Uint8List?> make(StoredFile file, int size, String result) async {
      final n = runs.length;
      final made = files.thumbnail(file, size);
      await begun(n);
      runs[n].$3.complete(text(result));
      return made;
    }

    test('a ready preview comes while another photo is converted', () async {
      final old = await photo(files, text('alt'));
      await make(old, 480, 'alt 480');
      final fresh = await photo(files, text('neu'));
      var finished = false;
      final converting = files.thumbnail(fresh, 480).whenComplete(() {
        finished = true;
      });
      await begun(1);
      expect(await files.thumbnail(old, 480), text('alt 480'));
      expect(await files.thumbnail(old, 300), text('alt 480'));
      expect(finished, isFalse);
      expect(runs, hasLength(2));
      runs[1].$3.complete(text('neu 480'));
      expect(await converting, text('neu 480'));
    });

    test('one at a time, and the same preview only once', () async {
      final a = await photo(files, text('a'));
      final b = await photo(files, text('b'));
      final asked = [
        files.thumbnail(a, 480),
        files.thumbnail(b, 480),
        files.thumbnail(a, 480),
        files.thumbnail(b, 1920),
      ];
      for (var n = 0; n < 3; n++) {
        await begun(n);
        // Nothing else begins while it runs.
        await Future<void>.delayed(const Duration(milliseconds: 5));
        expect(runs, hasLength(n + 1));
        runs[n].$3.complete(text('$n'));
      }
      expect(await Future.wait(asked), [
        text('0'),
        text('1'),
        text('0'),
        text('2'),
      ]);
      expect(runs, hasLength(3));
      expect(most, 1);
    });

    test(
      'from the largest preview there is, never from a smaller one',
      () async {
        final file = await photo(files, text('Original'));
        await make(file, 480, '480');
        await make(file, 1920, '1920');
        await make(file, 1280, '1280');
        await make(file, 160, '160');
        expect(
          [for (final (from, size, _) in runs) (from, size)],
          [
            ('Original', 480),
            ('Original', 1920),
            ('1920', 1280),
            ('1920', 160),
          ],
        );
      },
    );

    test('a preview that cannot be read is no dead end', () async {
      final file = await photo(files, text('Original'));
      await make(file, 1920, 'kaputt');
      final small = files.thumbnail(file, 480);
      await begun(1);
      runs[1].$3.completeError(const FormatException('kaputt'));
      await begun(2);
      expect(runs[2].$1, 'Original');
      runs[2].$3.complete(text('480'));
      expect(await small, text('480'));
      // Nor is one the decoder gives up on.
      final other = await photo(files, text('kein Bild'));
      final none = files.thumbnail(other, 480);
      await begun(3);
      runs[3].$3.complete(null);
      expect(await none, isNull);
    });
  });

  test('made from another preview it looks the same, upright', () async {
    final files = store();
    // Lying on its side as phones store it, red on top once upright.
    final sideways = img.Image(width: 1000, height: 2000);
    img.fill(sideways, color: img.ColorRgb8(20, 20, 230));
    img.fillRect(
      sideways,
      x1: 0,
      y1: 0,
      x2: 499,
      y2: 1999,
      color: img.ColorRgb8(230, 20, 20),
    );
    sideways.exif.imageIfd.orientation = 6;
    final bytes = img.encodeJpg(sideways, quality: 90);
    final direct = await files.thumbnail(await photo(files, bytes), 160);
    final file = await photo(files, bytes);
    expect(img.decodeJpg((await files.thumbnail(file, 1920))!)!.width, 1920);
    final derived = await files.thumbnail(file, 160);
    for (final jpeg in [direct, derived]) {
      final image = img.decodeJpg(jpeg!)!;
      expect((image.width, image.height), (160, 80));
    }
    final a = img.decodeJpg(direct!)!, b = img.decodeJpg(derived!)!;
    for (final (x, y) in [(20, 20), (140, 20), (20, 60), (140, 60)]) {
      final p = a.getPixel(x, y), q = b.getPixel(x, y);
      expect((p.r - q.r).abs(), lessThan(12));
      expect((p.b - q.b).abs(), lessThan(12));
    }
  });
}
