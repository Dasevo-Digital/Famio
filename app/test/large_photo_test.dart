import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:famio/src/app.dart';
import 'package:famio/src/app_state.dart';
import 'package:famio/src/data/year_review.dart';
import 'package:famio/src/screens/year_review_screen.dart';
import 'package:famio/src/widgets/bounded_image.dart';
import 'package:famio/src/widgets/files.dart';
import 'package:famio/src/widgets/photo_viewer.dart';
import 'package:famio_client/famio_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart'
    show FlutterSecureStorage;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A black PNG with one bit per pixel: small as a file, large in memory.
Uint8List _png(int width, int height) {
  final table = List<int>.generate(256, (n) {
    var c = n;
    for (var k = 0; k < 8; k++) {
      c = c & 1 == 1 ? 0xEDB88320 ^ (c >> 1) : c >> 1;
    }
    return c;
  });
  final out = BytesBuilder()..add([137, 80, 78, 71, 13, 10, 26, 10]);
  void chunk(String type, List<int> data) {
    final body = [...type.codeUnits, ...data];
    var crc = 0xFFFFFFFF;
    for (final b in body) {
      crc = table[(crc ^ b) & 0xff] ^ (crc >> 8);
    }
    out
      ..add((ByteData(4)..setUint32(0, data.length)).buffer.asUint8List())
      ..add(body)
      ..add((ByteData(4)..setUint32(0, crc ^ 0xFFFFFFFF)).buffer.asUint8List());
  }

  final head = ByteData(13)
    ..setUint32(0, width)
    ..setUint32(4, height)
    ..setUint8(8, 1);
  chunk('IHDR', head.buffer.asUint8List());
  chunk('IDAT', zlib.encode(Uint8List((width ~/ 8 + 1) * height)));
  chunk('IEND', const []);
  return out.toBytes();
}

/// What the camera writes when the phone was held upright: a picture lying
/// on its side and the note to turn it.
Uint8List _turned(int width, int height) {
  final image = img.Image(width: width, height: height);
  image.exif.imageIfd.orientation = 6;
  return img.encodeJpg(image);
}

FileRef _ref(Uint8List bytes, [String id = 'f1']) =>
    FileRef(id: id, name: 'foto.png', mime: 'image/png', size: bytes.length);

/// A photo is decoded as large as it is shown, never as large as it was
/// taken (#723).
void main() {
  setUpAll(() => initializeDateFormatting('de'));

  /// Famio where the server has only the original of every photo.
  Future<(AppState, BuildContext)> start(
    WidgetTester tester,
    Uint8List original, {
    double ratio = 3,
  }) async {
    tester.view.devicePixelRatio = ratio;
    tester.view.physicalSize = Size(390 * ratio, 844 * ratio);
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({'tour.offered': true});
    FlutterSecureStorage.setMockInitialValues({});
    final api = FamioApiClient(
      'https://famio.test',
      token: 't',
      httpClient: MockClient((r) async {
        if (!r.url.path.startsWith('/api/files/') ||
            r.url.queryParameters.containsKey('thumb')) {
          return http.Response(
            '{"error":"not_found","message":"-"}',
            404,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        return http.Response.bytes(original, 200);
      }),
    );
    final state = AppState();
    await state.init();
    state
      ..me = const FamilyMember(id: 'm1', username: 'mama', displayName: 'Mama')
      ..engine = SyncEngine(
        store: LocalStore.open(':memory:'),
        api: api,
        memberId: 'm1',
      )
      ..files = FileCache.open(':memory:', api, tempDir: '');
    addTearDown(() {
      PaintingBinding.instance.imageCache
        ..clear()
        ..clearLiveImages();
    });
    await tester.pumpWidget(FamioApp(state: state));
    await tester.pumpAndSettle();
    return (state, tester.element(find.byType(Scaffold).first));
  }

  /// The pictures decoded for [where], once they are there.
  Future<List<ui.Image>> decoded(WidgetTester tester, Finder where) async {
    for (var i = 0; i < 100; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 50));
      final images = [
        for (final raw in tester.widgetList<RawImage>(
          find.descendant(of: where, matching: find.byType(RawImage)),
        ))
          ?raw.image,
      ];
      if (images.isNotEmpty) return images;
    }
    return const [];
  }

  for (final (width, height) in const [
    (6000, 4000),
    (8064, 6048),
    (9000, 12000),
  ]) {
    final megapixels = width * height ~/ 1000000;
    testWidgets('a tile of a photo with $megapixels megapixels', (
      tester,
    ) async {
      final original = _png(width, height);
      final (_, context) = await start(tester, original);
      unawaited(
        Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => Center(
              child: SizedBox.square(
                dimension: 72,
                child: CachedImage(_ref(original), thumb: 160),
              ),
            ),
          ),
        ),
      );
      final tile = (await decoded(tester, find.byType(CachedImage))).single;
      // The preview's 160 at three pixels per point, in the photo's shape.
      expect(tile.width > tile.height ? tile.width : tile.height, 480);
      expect(tile.width / tile.height, closeTo(width / height, 0.01));
    });
  }

  testWidgets('the whole screen stays sharp when zoomed, within limits', (
    tester,
  ) async {
    final original = _png(12000, 9000);
    final (_, context) = await start(tester, original);
    unawaited(showPhotoViewer(context, [_ref(original)]));
    final sizes = <int>{};
    for (var i = 0; i < 60 && !sizes.contains(PhotoViewer.maxSide); i++) {
      for (final image in await decoded(tester, find.byType(PhotoViewer))) {
        sizes.add(image.width);
        expect(image.width / image.height, closeTo(4 / 3, 0.01));
      }
    }
    // The stand-in for the missing preview and the picture itself.
    expect(
      sizes.difference({PhotoViewer.previewSize, PhotoViewer.maxSide}),
      isEmpty,
    );
    expect(sizes, contains(PhotoViewer.maxSide));
  });

  testWidgets('a photo taken upright keeps its shape', (tester) async {
    final original = _turned(400, 200);
    final (_, context) = await start(tester, original, ratio: 1);
    unawaited(
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => Center(child: CachedImage(_ref(original), thumb: 80)),
        ),
      ),
    );
    final tile = (await decoded(tester, find.byType(CachedImage))).single;
    expect((tile.width, tile.height), (40, 80));
  });

  testWidgets('made smaller for a PDF', (tester) async {
    await tester.runAsync(() async {
      final small = img.decodeJpg(await shrunk(_turned(1600, 800), 640))!;
      expect((small.width, small.height), (320, 640));
      // One that is small already stays as large as it is.
      final same = img.decodeJpg(await shrunk(_turned(300, 200), 640))!;
      expect((same.width, same.height), (200, 300));
    });
  });

  testWidgets('the year in review takes large photos along, made small', (
    tester,
  ) async {
    // Noise, which no format can pack: 2000 x 1500 are some megabytes.
    final noise = img.Image(width: 2000, height: 1500);
    var seed = 1;
    for (final pixel in noise) {
      seed = (seed * 1103515245 + 12345) & 0x7fffffff;
      pixel.setRgb(seed >> 8 & 255, seed >> 12 & 255, seed >> 16 & 255);
    }
    final original = img.encodeJpg(noise);
    expect(original.length, greaterThan(2000000));
    final (state, _) = await start(tester, original);
    final now = DateTime.now();
    state.engine!.store.put(
      SyncRecord(
        collection: Collections.chatMessages,
        id: 'm',
        data: ChatMessage(
          id: 'm',
          chatId: 'family',
          authorId: 'm1',
          text: '',
          sentAt: now,
          attachment: _ref(original),
        ).toData(),
        updatedAt: 1,
      ),
      dirty: false,
    );
    final review = yearReview(state.engine!, now.year);
    expect(review.photos, hasLength(1));
    await tester.runAsync(() async {
      final without = await yearReviewPdf(review);
      final pdf = await yearReviewPdf(review, files: state.files);
      expect(pdf.length - without.length, inInclusiveRange(20000, 500000));
    });
  });
}
