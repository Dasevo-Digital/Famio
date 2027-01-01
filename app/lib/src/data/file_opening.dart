import 'package:famio_client/famio_client.dart';

/// What happens when someone taps an attachment that Famio does not show
/// itself (#721).
enum FileOpening {
  /// A document, picture, sound or video: straight to the system's app.
  open,

  /// An archive: only ever saved, nobody reads one where it is.
  save,

  /// Everything else: Famio asks, and then only saves it.
  ask,
}

/// What Windows, Linux and macOS open directly. They choose the app by the
/// ending of the name, so that alone decides here too; the type the file
/// was uploaded with is only what the sender said.
///
/// Left out on purpose: what runs or may run something when it is opened,
/// also Office files that can carry macros (the old .doc, .xls and .ppt do
/// not tell whether they do), web pages and drawings with scripts (.svg),
/// and lists that only point elsewhere (.m3u, .url).
const _documents = {
  'pdf',
  // Pictures
  'jpg', 'jpeg', 'jfif', 'png', 'gif', 'webp', 'bmp', 'heic', 'heif', 'avif',
  'tif', 'tiff',
  // Sound
  'mp3', 'm4a', 'aac', 'wav', 'ogg', 'oga', 'opus', 'flac', 'amr', 'aif',
  'aiff', 'caf',
  // Video
  'mp4', 'm4v', 'mov', 'webm', 'mkv', 'avi', 'mpg', 'mpeg', '3gp', '3g2',
  'mts', 'm2ts', 'ogv',
  // Text
  'txt', 'csv', 'tsv', 'md',
  // Office without macros, OpenDocument, Apple's
  'docx', 'xlsx', 'pptx', 'odt', 'ods', 'odp', 'odg', 'pages', 'numbers',
  'key',
  // Contacts and calendars
  'vcf', 'vcard', 'ics', 'ical',
};

const _archives = {'zip'};

/// Endings a name must not hide in front of its last one ("Brief.exe.pdf").
/// Only those nobody has there by chance: "node.js.pdf" and a web address
/// saved as a PDF are fine.
const _programs = {
  'exe', 'bat', 'cmd', 'scr', 'pif', 'msi', 'msix', 'vbs', 'vbe', 'jse',
  'wsf', 'hta', 'lnk', 'ps1', 'jar', 'apk', 'dmg', 'pkg', 'reg', 'cpl',
  'desktop', 'appimage', 'deb', 'rpm', //
  'docm', 'xlsm', 'pptm',
};

/// Control characters and those that turn the writing direction around: a
/// name with them looks different from what the system reads.
final _disguise = RegExp(
  '[\u0000-\u001f\u007f-\u009f\u202a-\u202e\u2066-\u2069]',
);

/// What a computer does with an attachment called [name].
FileOpening openingOf(String name) {
  // As the copy for the other app is called, not as it was sent.
  final endings = FileCache.plainName(name).toLowerCase().split('.');
  if (endings.length < 2 || _disguise.hasMatch(name)) return FileOpening.ask;
  if (endings.length > 2 &&
      _programs.contains(endings[endings.length - 2].trim())) {
    return FileOpening.ask;
  }
  final ending = endings.last;
  if (_documents.contains(ending)) return FileOpening.open;
  return _archives.contains(ending) ? FileOpening.save : FileOpening.ask;
}

/// Android installs an app package that is opened (#519). It goes by the
/// type as well as by the name.
bool isAppPackage(FileRef file) =>
    file.mime.toLowerCase().contains('android.package-archive') ||
    const {
      'apk',
      'apks',
      'apkm',
      'xapk',
      'aab',
    }.contains(FileCache.plainName(file.name).toLowerCase().split('.').last);

/// What a tap on [file] does outside Famio's own picture viewer: computers
/// go by the name, Android asks for app packages only, and an iPhone shows
/// every file in its own preview.
FileOpening openingOn(FileRef file, {bool android = false, bool ios = false}) {
  if (ios) return FileOpening.open;
  if (android) return isAppPackage(file) ? FileOpening.ask : FileOpening.open;
  return openingOf(file.name);
}

/// [name] to show and to suggest when saving: without characters that
/// disguise it or that Windows refuses in a file name.
String honestName(String name) {
  final cleaned = name
      .replaceAll(_disguise, '_')
      .replaceAll(RegExp(r'[/\\:*?"<>|]'), '_')
      .trim();
  return cleaned.isEmpty ? 'datei' : cleaned;
}
