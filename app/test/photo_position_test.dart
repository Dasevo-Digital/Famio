import 'dart:convert';
import 'dart:typed_data';

import 'package:famio/src/data/photo_position.dart';
import 'package:famio/src/widgets/files.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

/// Names that only stand where a photo notes its place.
const _place = 'GPSPLACE';
const _city = 'Musterstadt';

/// An EXIF block as a camera writes it: orientation, date, a GPS block with
/// a value of its own and one kept behind it, and a tag after them.
Uint8List _exif(Endian endian) {
  final data = ByteData(200);
  void u16(int at, int v) => data.setUint16(at, v, endian);
  void u32(int at, int v) => data.setUint32(at, v, endian);
  void entry(int at, int tag, int type, int count, int value) {
    u16(at, tag);
    u16(at + 2, type);
    u32(at + 4, count);
    type == 3 && count == 1 ? u16(at + 8, value) : u32(at + 8, value);
  }

  void text(int at, String s) {
    for (final (i, c) in latin1.encode(s).indexed) {
      data.setUint8(at + i, c);
    }
  }

  u16(0, endian == Endian.little ? 0x4949 : 0x4d4d);
  u16(2, 42);
  u32(4, 8);
  u16(8, 4); // four entries
  entry(10, 0x0112, 3, 1, 6); // turned
  entry(22, 0x0132, 2, 20, 64); // date, at 64
  entry(34, 0x8825, 4, 1, 90); // GPS block, at 90
  entry(46, 0x9286, 2, 20, 160); // a comment, at 160
  u32(58, 0); // no further block
  text(64, '2026:12:31 10:11:12\u0000');
  u16(90, 2);
  entry(92, 0x0001, 2, 2, 0x4e000000); // "N"
  entry(104, 0x001b, 7, 8, 130); // at 130
  u32(116, 0);
  text(130, _place);
  text(160, 'Ein Kommentar bleibt');
  return data.buffer.asUint8List();
}

Uint8List _segment(int marker, List<int> body) {
  final length = body.length + 2;
  return Uint8List.fromList([0xff, marker, length >> 8, length & 255, ...body]);
}

/// A JPEG with [segments] right after its start.
Uint8List _jpeg(List<Uint8List> segments) {
  final plain = img.encodeJpg(img.Image(width: 8, height: 4));
  return Uint8List.fromList([
    ...plain.take(2),
    for (final s in segments) ...s,
    ...plain.skip(2),
  ]);
}

Uint8List _png(List<(String, List<int>)> chunks) {
  final plain = img.encodePng(img.Image(width: 8, height: 4));
  // Behind the header chunk: 8 bytes of signature, 25 of IHDR.
  return Uint8List.fromList([
    ...plain.take(33),
    for (final (name, body) in chunks) ...[
      ...(ByteData(4)..setUint32(0, body.length)).buffer.asUint8List(),
      ...name.codeUnits,
      ...body,
      0, 0, 0, 0, //
    ],
    ...plain.skip(33),
  ]);
}

/// A photo goes to the family without the place where it was taken (#729).
void main() {
  for (final endian in [Endian.little, Endian.big]) {
    test('EXIF, ${endian == Endian.little ? 'little' : 'big'} endian', () {
      final photo = _jpeg([
        _segment(0xe1, [...'Exif\u0000\u0000'.codeUnits, ..._exif(endian)]),
      ]);
      expect(latin1.decode(photo), contains(_place));
      final sent = photoWithoutPosition(photo);
      expect(latin1.decode(sent), isNot(contains(_place)));
      final exif = img.decodeJpgExif(sent)!;
      expect(exif.gpsIfd.isEmpty, isTrue);
      // Upright as before, with its date and what stood behind the place.
      expect(exif.imageIfd.orientation, 6);
      expect(latin1.decode(sent), contains('2026:12:31 10:11:12'));
      expect(latin1.decode(sent), contains('Ein Kommentar bleibt'));
      expect(exif.imageIfd.keys, containsAll([0x0112, 0x0132, 0x9286]));
      expect(exif.imageIfd.keys, isNot(contains(0x8825)));
      expect(img.decodeJpg(sent), isNotNull);
      // The one handed in is not touched.
      expect(latin1.decode(photo), contains(_place));
    });
  }

  test('the other two places a JPEG has for it', () {
    final icc = _segment(0xe2, 'ICC_PROFILE\u0000farben'.codeUnits);
    final photo = _jpeg([
      _segment(0xe1, 'http://ns.adobe.com/xap/1.0/\u0000$_place'.codeUnits),
      _segment(0xed, 'Photoshop 3.0\u0000$_city'.codeUnits),
      icc,
    ]);
    final sent = photoWithoutPosition(photo);
    expect(latin1.decode(sent), isNot(contains(_place)));
    expect(latin1.decode(sent), isNot(contains(_city)));
    expect(latin1.decode(sent), contains('farben'));
    expect(img.decodeJpg(sent), isNotNull);
  });

  test('a PNG', () {
    final photo = _png([
      ('eXIf', _exif(Endian.big)),
      ('iTXt', 'XML:com.adobe.xmp\u0000$_city'.codeUnits),
    ]);
    final sent = photoWithoutPosition(photo);
    expect(latin1.decode(sent), isNot(contains(_place)));
    expect(latin1.decode(sent), isNot(contains(_city)));
    expect(sent, img.encodePng(img.Image(width: 8, height: 4)));
  });

  test('EXIF that cannot be read goes as a whole', () {
    final broken = _exif(Endian.little)..fillRange(4, 8, 0xee);
    final sent = photoWithoutPosition(
      _jpeg([
        _segment(0xe1, [...'Exif\u0000\u0000'.codeUnits, ...broken]),
      ]),
    );
    expect(latin1.decode(sent), isNot(contains(_place)));
    expect(img.decodeJpg(sent), isNotNull);
  });

  test('what has no place in it stays as it is', () {
    for (final data in [
      img.encodeJpg(img.Image(width: 8, height: 4)),
      img.encodePng(img.Image(width: 8, height: 4)),
      Uint8List.fromList(utf8.encode('GIF89a und mehr')),
      Uint8List.fromList([0xff, 0xd8]),
      Uint8List.fromList([0xff, 0xd8, 0xff, 0xe1, 0xff]),
      Uint8List(0),
    ]) {
      expect(identical(photoWithoutPosition(data), data), isTrue);
    }
  });

  test('a photo as large as a camera makes them', () async {
    final photo = Uint8List.fromList([
      ..._jpeg([
        _segment(0xe1, [...'Exif\u0000\u0000'.codeUnits, ..._exif(Endian.big)]),
      ]),
      ...Uint8List(9 * 1024 * 1024),
    ]);
    final picked = await pickedFromSource(
      name: 'zettel.jpg',
      length: () async => photo.length,
      openRead: () => Stream.value(photo),
      maxBytes: 100 * 1024 * 1024,
    );
    expect(picked.bytes, isNull, reason: 'read while it is sent');
    final sent = (await picked.withoutPositionAtAnySize()).bytes!;
    expect(latin1.decode(photo.sublist(0, 2000)), contains(_place));
    expect(latin1.decode(sent.sublist(0, 2000)), isNot(contains(_place)));
  });
}
