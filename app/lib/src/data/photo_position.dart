import 'dart:typed_data';

/// [photo] without the place where it was taken (#729). Phones note it in
/// every picture, and it stays when a photo is made smaller; the family sees
/// the picture, not where it was. What turns the picture upright and when it
/// was taken stay.
///
/// Knows JPEG and PNG, the only formats the camera and the gallery hand
/// over; anything else comes back as it is.
Uint8List photoWithoutPosition(Uint8List photo) {
  if (photo.length > 4 && photo[0] == 0xff && photo[1] == 0xd8) {
    return _jpeg(photo);
  }
  if (_startsWith(photo, 0, const [0x89, 0x50, 0x4e, 0x47])) return _png(photo);
  return photo;
}

bool _startsWith(Uint8List data, int at, List<int> start) {
  if (at + start.length > data.length) return false;
  for (var i = 0; i < start.length; i++) {
    if (data[at + i] != start[i]) return false;
  }
  return true;
}

/// Adobe's notes, a second place for the position.
final _xmp = 'http://ns.adobe.com/'.codeUnits;
final _exif = 'Exif\u0000\u0000'.codeUnits;

Uint8List _jpeg(Uint8List photo) {
  final view = ByteData.sublistView(photo);
  final out = BytesBuilder(copy: false)..add(photo.sublist(0, 2));
  var at = 2;
  var changed = false;
  while (at + 4 <= photo.length && photo[at] == 0xff) {
    final marker = photo[at + 1];
    // The picture itself starts here (or a marker without a length).
    if (marker == 0xda || marker == 0xff || marker < 0xc0) break;
    final end = at + 2 + view.getUint16(at + 2);
    if (end > photo.length || end < at + 4) break;
    var segment = photo.sublist(at, end);
    if (marker == 0xe1 && _startsWith(segment, 4, _exif)) {
      final cleaned = _withoutGps(segment);
      changed |= cleaned == null || cleaned.$2;
      segment = cleaned?.$1 ?? Uint8List(0);
    } else if (marker == 0xed ||
        marker == 0xe1 && _startsWith(segment, 4, _xmp)) {
      // IPTC (city, country) and XMP.
      changed = true;
      segment = Uint8List(0);
    }
    out.add(segment);
    at = end;
  }
  if (!changed) return photo;
  out.add(photo.sublist(at));
  return out.takeBytes();
}

/// The EXIF [segment] with an empty GPS block, and whether there was one;
/// null if it cannot be read, then it goes as a whole.
(Uint8List, bool)? _withoutGps(Uint8List segment) {
  const base = 10; // FF E1, two bytes of length, "Exif\0\0"
  const gpsTag = 0x8825, entrySize = 12;
  final data = Uint8List.fromList(segment);
  final view = ByteData.sublistView(data);
  try {
    final endian = switch (view.getUint16(base)) {
      0x4949 => Endian.little,
      0x4d4d => Endian.big,
      _ => throw const FormatException(),
    };
    int u16(int offset) => view.getUint16(base + offset, endian);
    int u32(int offset) => view.getUint32(base + offset, endian);
    final main = u32(4);
    final count = u16(main);
    for (var i = 0; i < count; i++) {
      final entry = main + 2 + i * entrySize;
      if (u16(entry) != gpsTag) continue;
      final gps = u32(entry + 8);
      // Every value of the block, those kept outside of it as well.
      final values = u16(gps);
      for (var v = 0; v < values; v++) {
        final value = gps + 2 + v * entrySize;
        final size = _typeSizes[u16(value + 2)]! * u32(value + 4);
        if (size > 4) {
          final from = base + u32(value + 8);
          data.fillRange(from, from + size, 0);
        }
      }
      data.fillRange(base + gps, base + gps + 2 + values * entrySize, 0);
      // The entries behind move up, with the link to the next block.
      final behind = base + entry + entrySize;
      final end = base + main + 2 + count * entrySize + 4;
      data
        ..setRange(base + entry, end - entrySize, data.sublist(behind, end))
        ..fillRange(end - entrySize, end, 0);
      view.setUint16(base + main, count - 1, endian);
      return (data, true);
    }
    return (data, false);
  } catch (_) {
    // Broken, or not as the standard has it.
    return null;
  }
}

/// Bytes per value of the types EXIF knows.
const _typeSizes = {
  1: 1, 2: 1, 3: 2, 4: 4, 5: 8, 6: 1, 7: 1, 8: 2, 9: 4, 10: 8, 11: 4, 12: 8, //
};

/// Notes about the picture, none of them needed to show it.
const _pngNotes = {'eXIf', 'iTXt', 'tEXt', 'zTXt'};

Uint8List _png(Uint8List photo) {
  final view = ByteData.sublistView(photo);
  final out = BytesBuilder(copy: false)..add(photo.sublist(0, 8));
  var at = 8;
  var changed = false;
  while (at + 12 <= photo.length) {
    final end = at + 12 + view.getUint32(at);
    if (end > photo.length) break;
    if (_pngNotes.contains(String.fromCharCodes(photo, at + 4, at + 8))) {
      changed = true;
    } else {
      out.add(photo.sublist(at, end));
    }
    at = end;
  }
  if (!changed) return photo;
  out.add(photo.sublist(at));
  return out.takeBytes();
}
