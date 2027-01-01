import 'dart:async';
import 'dart:io';

import 'package:famio/src/widgets/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';

class _Refusing extends ImagePicker {
  _Refusing(this.code);

  final String code;

  @override
  Future<XFile?> pickImage({
    required ImageSource source,
    double? maxWidth,
    double? maxHeight,
    int? imageQuality,
    CameraDevice preferredCameraDevice = CameraDevice.rear,
    bool requestFullMetadata = true,
  }) => throw PlatformException(code: code);
}

class _Taken extends ImagePicker {
  _Taken(this.path);

  final String path;

  @override
  Future<XFile?> pickImage({
    required ImageSource source,
    double? maxWidth,
    double? maxHeight,
    int? imageQuality,
    CameraDevice preferredCameraDevice = CameraDevice.rear,
    bool requestFullMetadata = true,
  }) async => XFile(path);
}

/// A refused camera says how to allow it instead of doing nothing (#498).
void main() {
  Future<BuildContext> open(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: Builder(builder: (c) => Text('x'))),
      ),
    );
    return tester.element(find.text('x'));
  }

  testWidgets('refused: a hint with the way to the settings', (tester) async {
    final context = await open(tester);
    XFile? photo = XFile('nicht');
    unawaited(
      takePhoto(
        context,
        picker: _Refusing('camera_access_denied'),
      ).then((p) => photo = p),
    );
    await tester.pumpAndSettle();
    expect(find.text('Kein Zugriff auf die Kamera'), findsOneWidget);
    expect(find.text('Einstellungen öffnen'), findsOneWidget);
    await tester.tap(find.text('Schließen'));
    await tester.pumpAndSettle();
    expect(photo, isNull);
  });

  testWidgets('a photo does not tell where it was taken (#729)', (
    tester,
  ) async {
    final context = await open(tester);
    await tester.runAsync(() async {
      final folder = Directory.systemTemp.createTempSync('famio-camera');
      addTearDown(() => folder.deleteSync(recursive: true));
      final image = img.Image(width: 8, height: 4);
      image.exif.imageIfd.orientation = 6;
      image.exif.gpsIfd[0x1d] = img.IfdValueAscii('Musterstadt');
      final file = File('${folder.path}/foto.jpg')
        ..writeAsBytesSync(img.encodeJpg(image));
      bool place() =>
          String.fromCharCodes(file.readAsBytesSync()).contains('Musterstadt');
      expect(place(), isTrue);
      final photo = await takePhoto(context, picker: _Taken(file.path));
      expect(photo!.path, file.path);
      expect(place(), isFalse);
      expect(
        img.decodeJpgExif(file.readAsBytesSync())!.imageIfd.orientation,
        6,
      );
    });
  });

  testWidgets('other camera errors stay errors', (tester) async {
    final context = await open(tester);
    await expectLater(
      takePhoto(context, picker: _Refusing('no_available_camera')),
      throwsA(isA<PlatformException>()),
    );
  });
}
