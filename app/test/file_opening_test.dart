import 'dart:io';

import 'package:famio/src/app.dart';
import 'package:famio/src/app_state.dart';
import 'package:famio/src/data/file_opening.dart';
import 'package:famio/src/l10n.dart';
import 'package:famio/src/widgets/files.dart';
import 'package:famio_client/famio_client.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart'
    show FlutterSecureStorage;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher_platform_interface/link.dart';
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';

/// What the system is asked to open.
class _System extends UrlLauncherPlatform {
  final opened = <String>[];

  @override
  LinkDelegate? get linkDelegate => null;
  @override
  Future<bool> canLaunch(String url) async => true;
  @override
  Future<bool> launchUrl(String url, LaunchOptions options) async {
    opened.add(url);
    return true;
  }
}

/// The save dialog: always answers with [target].
class _SaveDialog extends FilePickerPlatform {
  _SaveDialog(this.target);

  final String? target;
  final names = <String>[];

  @override
  Future<Uri?> saveFile({
    required String fileName,
    required Uint8List bytes,
    String mimeType = 'application/octet-stream',
    String? dialogTitle,
    String? initialDirectory,
    Function(FilePickerStatus)? onFileSaving,
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    names.add(fileName);
    final path = target;
    if (path == null) return null;
    File(path).writeAsBytesSync(bytes);
    return Uri.file(path);
  }
}

FileRef _ref(String name, [String mime = 'application/octet-stream']) =>
    FileRef(id: 'f1', name: name, mime: mime, size: 4);

/// A computer opens documents, pictures, sound and video straight from
/// Famio; anything else it only saves, after a question (#721).
void main() {
  setUpAll(() => initializeDateFormatting('de'));

  group('by the ending of the name', () {
    for (final name in [
      'Rechnung.pdf',
      'RECHNUNG.PDF',
      'Übersicht März.pdf',
      'Brief v1.2 vom 31.12.2026.pdf',
      'IMG_0001.HEIC',
      'foto.jpeg',
      'sprachnachricht.m4a',
      'aufführung.mp4',
      'liste.txt',
      'umsätze.csv',
      'elternbrief.docx',
      'tabelle.xlsx',
      'folien.odp',
      'tante.vcf',
      'termin.ics',
      'example.com.pdf',
      'node.js.pdf',
      '👨‍👩‍👧 Ausflug.jpg',
    ]) {
      test('$name opens', () => expect(openingOf(name), FileOpening.open));
    }

    for (final name in [
      'setup.exe',
      'elternbrief.bat',
      'brief.js',
      'foto.lnk',
      'seite.html',
      'zeichnung.svg',
      'makro.docm',
      'alt.doc',
      'skript.sh',
      'programm.dmg',
      'unbekannt.xyz',
    ]) {
      test('$name is asked about', () {
        expect(openingOf(name), FileOpening.ask);
      });
    }

    test('with two endings', () {
      expect(openingOf('Rechnung.pdf.exe'), FileOpening.ask);
      expect(openingOf('Rechnung.exe.pdf'), FileOpening.ask);
    });

    test('without an ending', () {
      expect(openingOf('Rechnung'), FileOpening.ask);
      expect(openingOf('Rechnung.'), FileOpening.ask);
      expect(openingOf('Rechnung.pdf.'), FileOpening.ask);
      expect(openingOf(''), FileOpening.ask);
      expect(openingOf('.exe'), FileOpening.ask);
    });

    test('with characters that disguise the ending', () {
      expect(openingOf('Rechnung\u202Efdp.exe'), FileOpening.ask);
      expect(openingOf('Rechnung\u202Etxt.pdf'), FileOpening.ask);
      expect(openingOf('Rechnung.pd\u200Bf'), FileOpening.ask);
      expect(openingOf('Rechnung.pdf      .exe'), FileOpening.ask);
      expect(openingOf('Rechnung\n.pdf'), FileOpening.ask);
      expect(honestName('Rechnung\u202Efdp.exe'), 'Rechnung_fdp.exe');
    });

    test('an archive is only saved', () {
      expect(openingOf('Fotos.zip'), FileOpening.save);
    });

    test('whatever type the sender gave it', () {
      expect(openingOn(_ref('a.exe', 'application/pdf')), FileOpening.ask);
      expect(openingOn(_ref('a.pdf', 'text/html')), FileOpening.open);
    });
  });

  test('phones open as before, except app packages on Android', () {
    for (final name in ['a.pdf', 'a.html', 'a', 'a.xyz']) {
      expect(openingOn(_ref(name), android: true), FileOpening.open);
      expect(openingOn(_ref(name), ios: true), FileOpening.open);
    }
    expect(openingOn(_ref('Spiel.APK'), android: true), FileOpening.ask);
    expect(
      openingOn(
        _ref('Spiel', 'application/vnd.android.package-archive'),
        android: true,
      ),
      FileOpening.ask,
    );
    expect(openingOn(_ref('Spiel.apk'), ios: true), FileOpening.open);
  });

  group('on a tap', () {
    late Directory folder;
    late _System system;

    setUp(() {
      folder = Directory.systemTemp.createTempSync('famio-opening');
      final before = UrlLauncherPlatform.instance;
      UrlLauncherPlatform.instance = system = _System();
      addTearDown(() => UrlLauncherPlatform.instance = before);
    });
    tearDown(() => folder.deleteSync(recursive: true));

    Future<BuildContext> start(WidgetTester tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({'tour.offered': true});
      FlutterSecureStorage.setMockInitialValues({});
      final api = FamioApiClient(
        'https://famio.test',
        token: 't',
        httpClient: MockClient(
          (r) async => r.url.path.startsWith('/api/files/')
              ? http.Response.bytes(
                  const [1, 2, 3, 4],
                  200,
                  headers: {'content-length': '4'},
                )
              : http.Response('{}', 404),
        ),
      );
      final state = AppState();
      await state.init();
      state
        ..me = const FamilyMember(
          id: 'm1',
          username: 'mama',
          displayName: 'Mama',
        )
        ..engine = SyncEngine(
          store: LocalStore.open(':memory:'),
          api: api,
          memberId: 'm1',
        )
        ..files = FileCache.open(
          ':memory:',
          api,
          tempDir: p.join(folder.path, 'open'),
        );
      addTearDown(() => state.files!.close());
      await tester.pumpWidget(FamioApp(state: state));
      await tester.pumpAndSettle();
      return tester.element(find.byType(Scaffold).first);
    }

    /// Lets real file access and the screen take turns until [done].
    Future<void> settle(WidgetTester tester, [Future<void>? done]) async {
      var finished = false;
      done?.then((_) => finished = true);
      for (var i = 0; i < (done == null ? 10 : 200) && !finished; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 50));
      }
      if (done != null) expect(finished, isTrue);
    }

    List<String> copies() {
      final dir = Directory(p.join(folder.path, 'open'));
      return dir.existsSync()
          ? [for (final f in dir.listSync()) p.basename(f.path)]
          : const [];
    }

    testWidgets('a PDF goes to the system', (tester) async {
      final context = await start(tester);
      final open = openFileRef(context, _ref('Brief.pdf', 'application/pdf'));
      await settle(tester, open);
      expect(system.opened, hasLength(1));
      expect(system.opened.single, endsWith('_Brief.pdf'));
      expect(find.byType(AlertDialog), findsNothing);
    });

    testWidgets('anything else is asked about and only saved', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final target = p.join(folder.path, 'gewählt.exe');
      final before = FilePickerPlatform.instance;
      final dialog = _SaveDialog(target);
      FilePickerPlatform.instance = dialog;
      addTearDown(() => FilePickerPlatform.instance = before);
      final context = await start(tester);

      var open = openFileRef(context, _ref('Brief.pdf.exe', 'application/pdf'));
      await settle(tester);
      expect(find.text(tr.filesNotOpenedTitle), findsOneWidget);
      expect(tester.takeException(), isNull);
      // Nothing of it lies on the device before the answer.
      expect(copies(), isEmpty);
      await tester.tap(find.text(tr.commonCancel));
      await settle(tester, open);
      expect(File(target).existsSync(), isFalse);
      expect(dialog.names, isEmpty);

      open = openFileRef(context, _ref('Brief.pdf.exe', 'application/pdf'));
      await settle(tester);
      await tester.tap(find.text(tr.filesSaveAs));
      await settle(tester, open);
      expect(system.opened, isEmpty);
      expect(dialog.names, ['Brief.pdf.exe']);
      expect(File(target).readAsBytesSync(), [1, 2, 3, 4]);
      expect(copies(), isEmpty, reason: 'the copy on the way is gone');
      expect(find.text(tr.filesSavedAs('Brief.pdf.exe')), findsOneWidget);
    });

    testWidgets('a picture is asked about when another app shall open it', (
      tester,
    ) async {
      final context = await start(tester);
      final open = openFileExternally(context, _ref('Bild.scr', 'image/png'));
      await settle(tester);
      expect(find.text(tr.filesNotOpenedTitle), findsOneWidget);
      await tester.tap(find.text(tr.commonCancel));
      await settle(tester, open);
      expect(system.opened, isEmpty);
    });

    testWidgets('an archive goes straight to the save dialog', (tester) async {
      final target = p.join(folder.path, 'Fotos.zip');
      final before = FilePickerPlatform.instance;
      FilePickerPlatform.instance = _SaveDialog(target);
      addTearDown(() => FilePickerPlatform.instance = before);
      final context = await start(tester);
      final open = openFileRef(context, _ref('Fotos.zip', 'application/zip'));
      await settle(tester, open);
      expect(system.opened, isEmpty);
      expect(File(target).readAsBytesSync(), [1, 2, 3, 4]);
    });
  }, skip: Platform.isAndroid || Platform.isIOS);
}
