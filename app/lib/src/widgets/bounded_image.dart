import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:image/image.dart' as img;

/// [image] decoded at most [side] pixels wide and high, never larger than it
/// is. Its shape and the turn the camera noted (EXIF) stay as they are.
///
/// A photo of 48 megapixels takes 186 MB of memory when it is decoded as it
/// is, also for a tile of the size of a thumb (#723). Every picture that
/// may be an original goes through here.
ImageProvider atMost(ImageProvider image, int side) => ResizeImage(
  image,
  width: side,
  height: side,
  policy: ResizeImagePolicy.fit,
  allowUpscaling: false,
);

/// [photo] as a JPEG at most [side] pixels wide and high, for a place that
/// cannot decode smaller itself (a PDF). Throws if this device cannot read
/// the format.
Future<Uint8List> shrunk(Uint8List photo, int side) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(photo);
  final codec = await ui.instantiateImageCodecWithSize(
    buffer,
    getTargetSize: (width, height) {
      if (width <= side && height <= side) {
        return ui.TargetImageSize(width: width, height: height);
      }
      // One side is enough: the other follows from the picture's shape.
      return width >= height
          ? ui.TargetImageSize(width: side)
          : ui.TargetImageSize(height: side);
    },
  );
  try {
    final image = (await codec.getNextFrame()).image;
    try {
      final pixels = await image.toByteData();
      return img.encodeJpg(
        img.Image.fromBytes(
          width: image.width,
          height: image.height,
          bytes: pixels!.buffer,
          numChannels: 4,
        ),
        quality: 85,
      );
    } finally {
      image.dispose();
    }
  } finally {
    codec.dispose();
  }
}
