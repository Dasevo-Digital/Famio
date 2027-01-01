import 'package:image_picker/image_picker.dart';
import 'package:image_picker_android/image_picker_android.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';

import '../security/app_lock.dart';

/// Photos from the phone's gallery, in the order they were tapped, at most
/// [max]. Like those from the camera they are made smaller on the phone: an
/// original takes four times the room on the server and every device, and
/// for some (HEIC, more than 30 megapixels) the server has no preview
/// (#729).
///
/// Needs no permission: iOS and Android show their own picker and hand over
/// only what was chosen.
Future<List<XFile>> pickFromGallery({required int max}) {
  final platform = ImagePickerPlatform.instance;
  if (platform is ImagePickerAndroid) platform.useAndroidPhotoPicker = true;
  return AppLock.picking(
    () => ImagePicker().pickMultiImage(
      limit: max,
      maxWidth: 2560,
      maxHeight: 2560,
      imageQuality: 85,
      requestFullMetadata: false,
    ),
  );
}
