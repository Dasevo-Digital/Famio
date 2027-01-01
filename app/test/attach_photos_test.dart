import 'dart:async';
import 'dart:convert';

import 'package:famio/src/app.dart';
import 'package:famio/src/app_state.dart';
import 'package:famio/src/data/family_data.dart';
import 'package:famio/src/l10n.dart';
import 'package:famio/src/screens/calendar_screen.dart';
import 'package:famio/src/screens/chat_screens.dart';
import 'package:famio/src/screens/event_editor.dart';
import 'package:famio/src/screens/inbox_screen.dart';
import 'package:famio/src/screens/kids_screens.dart';
import 'package:famio/src/screens/tasks_screen.dart';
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
import 'package:image/image.dart' as img;
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A small photo with a mark that tells it from the others, and the place
/// where it was taken.
Uint8List _photo(String mark) {
  final plain = img.encodeJpg(img.Image(width: 8, height: 4));
  Uint8List segment(int marker, List<int> body) => Uint8List.fromList([
    0xff, marker, (body.length + 2) >> 8, (body.length + 2) & 255, ...body, //
  ]);
  return Uint8List.fromList([
    ...plain.take(2),
    ...segment(0xe1, 'http://ns.adobe.com/xap/1.0/\u0000Musterstadt'.codeUnits),
    ...segment(0xfe, 'foto-$mark'.codeUnits),
    ...plain.skip(2),
  ]);
}

/// The phone's gallery: hands over [photos] and notes what it was asked.
class _Gallery extends ImagePickerPlatform {
  var photos = <String>[];
  Object? failure;
  final asked = <ImageOptions>[];
  final limits = <int?>[];

  XFile _file(String mark) => mark == 'gone'
      ? XFile('/gibt/es/nicht.jpg')
      : XFile.fromData(_photo(mark), name: '$mark.jpg', mimeType: 'image/jpeg');

  @override
  Future<List<XFile>> getMultiImageWithOptions({
    MultiImagePickerOptions options = const MultiImagePickerOptions(),
  }) async {
    if (failure case final failure?) throw failure;
    asked.add(options.imageOptions);
    limits.add(options.limit);
    return [for (final p in photos) _file(p)];
  }

  @override
  Future<XFile?> getImageFromSource({
    required ImageSource source,
    ImagePickerOptions options = const ImagePickerOptions(),
  }) async {
    if (failure case final failure?) throw failure;
    limits.add(1);
    return _file(photos.first);
  }
}

final class _Picked extends PlatformFile {
  _Picked(this.name);

  @override
  final String name;
  Uint8List get _bytes => _photo(name);

  @override
  Uri get uri => Uri.parse('memory:$name');
  @override
  String? get path => null;
  @override
  get xFile => throw UnimplementedError();
  @override
  int? lengthSync() => _bytes.length;
  @override
  Future<int?> length() async => _bytes.length;
  @override
  Future<Uint8List> readAsBytes() async => _bytes;
  @override
  Stream<Uint8List> readAsByteStream() => Stream.value(_bytes);
}

/// The computer's file dialog.
class _Files extends FilePickerPlatform {
  var names = <String>[];

  @override
  Future<List<PlatformFile>> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    AndroidOptions androidOptions = const AndroidOptions(),
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async => [for (final n in names) _Picked(n)];
}

/// Several photos at once, in chat and editors, from the phone's gallery and
/// from a computer's file dialog (#729).
void main() {
  setUpAll(() => initializeDateFormatting('de'));

  late _Gallery gallery;
  late _Files files;
  late SyncEngine engine;
  late AppState appState;

  /// What arrived at the server, and how it answers each.
  late List<String> uploads;
  late Future<http.Response?> Function(int number) answer;

  Future<void> open(WidgetTester tester, {bool phone = true}) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({
      'tour.offered': true,
      'tips.off': true,
    });
    FlutterSecureStorage.setMockInitialValues({});
    final beforeFiles = FilePickerPlatform.instance;
    FilePickerPlatform.instance = files = _Files();
    final beforeGallery = ImagePickerPlatform.instance;
    ImagePickerPlatform.instance = gallery = _Gallery();
    debugPhonePicker = phone;
    addTearDown(() {
      FilePickerPlatform.instance = beforeFiles;
      ImagePickerPlatform.instance = beforeGallery;
      debugPhonePicker = null;
    });
    uploads = [];
    answer = (_) async => null;
    final client = MockClient((r) async {
      if (!r.url.path.endsWith('/files')) return http.Response('{}', 503);
      final sent = latin1.decode(r.bodyBytes);
      final name = Uri.decodeComponent(r.url.queryParameters['name'] ?? '');
      final mark = RegExp(r'foto-([\w.]+)').firstMatch(sent)?[1] ?? '?';
      uploads.add('$mark${sent.contains('Musterstadt') ? ' mit Ort' : ''}');
      final number = uploads.length;
      return await answer(number) ??
          http.Response(
            jsonEncode({
              'id': 'file-$mark',
              'name': name,
              'mime': 'image/jpeg',
              'size': r.bodyBytes.length,
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
    });
    final state = AppState();
    await state.init();
    engine = SyncEngine(
      store: LocalStore.open(':memory:')
        ..setMeta(
          'members',
          '[{"id":"m1","username":"mama","displayName":"Mama"}]',
        ),
      api: FamioApiClient('localhost:1', httpClient: client),
      memberId: 'm1',
    );
    appState = state;
    state
      ..me = engine.members.first
      ..engine = engine;
    await tester.pumpWidget(FamioApp(state: state));
    await tester.pump();
  }

  Future<void> push(WidgetTester tester, Widget page) async {
    Navigator.of(
      tester.element(find.byType(Scaffold).first),
    ).push(MaterialPageRoute<void>(builder: (_) => page));
    await tester.pumpAndSettle();
  }

  Future<void> openChat(WidgetTester tester) =>
      push(tester, const ChatScreen(chatId: ChatIds.family, title: 'Familie'));

  Future<void> fromGallery(WidgetTester tester) async {
    await tester.tap(find.text(tr.filesGallery));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  List<ChatMessage> messages() => engine.chatMessages(ChatIds.family);
  http.Response refused(String why) => http.Response(
    jsonEncode({'error': 'storage_full', 'message': why}),
    507,
    headers: {'content-type': 'application/json; charset=utf-8'},
  );

  testWidgets('chat: three photos become three messages', (tester) async {
    await open(tester);
    await openChat(tester);
    gallery.photos = ['a', 'b', 'c'];
    final second = Completer<http.Response?>();
    answer = (number) async => number == 2 ? second.future : null;
    await tester.enterText(find.byType(TextField), 'Unser Ausflug');
    await tester.tap(find.byTooltip(tr.chatSendPhotoFile));
    await tester.pumpAndSettle();
    await fromGallery(tester);

    // The first is there with the text, the second on its way.
    expect(messages().map((m) => m.text), ['Unser Ausflug']);
    expect(find.text('2 von 3'), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      '',
    );
    // Typed meanwhile: the next message, not a caption.
    await tester.enterText(find.byType(TextField), 'Bis gleich');
    second.complete(null);
    await tester.pumpAndSettle();

    expect(uploads, ['a', 'b', 'c'], reason: 'in order, without the place');
    expect(messages().map((m) => m.attachment!.id), [
      'file-a',
      'file-b',
      'file-c',
    ]);
    expect(messages().map((m) => m.text), ['Unser Ausflug', '', '']);
    expect(find.textContaining('von 3'), findsNothing);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      'Bis gleich',
    );
    final options = gallery.asked.single;
    expect((options.maxWidth, options.maxHeight), (2560, 2560));
    expect(options.imageQuality, 85);
    expect(options.requestFullMetadata, isFalse);
    expect(gallery.limits, [maxFilesAtOnce]);
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('one that fails does not keep the others', (tester) async {
    await open(tester);
    await openChat(tester);
    gallery.photos = ['a', 'b', 'c'];
    answer = (number) async => number == 1 ? refused('Speicher voll') : null;
    await tester.enterText(find.byType(TextField), 'Text');
    await tester.tap(find.byTooltip(tr.chatSendPhotoFile));
    await tester.pumpAndSettle();
    await fromGallery(tester);
    await tester.pumpAndSettle();

    expect(messages().map((m) => m.attachment!.id), ['file-b', 'file-c']);
    expect(messages().map((m) => m.text), ['Text', '']);
    expect(
      find.text('Nummer 1 von 3 wurde nicht hochgeladen. Speicher voll'),
      findsOneWidget,
    );
  });

  testWidgets('without a connection it stops and keeps the text', (
    tester,
  ) async {
    await open(tester);
    await openChat(tester);
    gallery.photos = ['a', 'b', 'c'];
    answer = (_) async => throw http.ClientException('offline');
    await tester.enterText(find.byType(TextField), 'Text');
    await tester.tap(find.byTooltip(tr.chatSendPhotoFile));
    await tester.pumpAndSettle();
    await fromGallery(tester);
    await tester.pumpAndSettle();

    expect(uploads, hasLength(1));
    expect(messages(), isEmpty);
    expect(find.textContaining('Nummer 1, 2, 3 von 3'), findsOneWidget);
    await tester.tap(find.text(tr.commonOk));
    await tester.pumpAndSettle();
    expect(find.text('Text'), findsOneWidget);
  });

  testWidgets('a task takes them as attachments, at most ten', (tester) async {
    await open(tester);
    engine.saveTask(Task(id: 't', title: 'Bilder', createdAt: DateTime(2026)));
    await push(tester, const TasksScreen());
    await tester.tap(find.text('Bilder'));
    await tester.pumpAndSettle();
    final more = find.text('Checkliste, Dateien, Sichtbarkeit');
    if (more.evaluate().isNotEmpty) {
      await tester.tap(more);
      await tester.pumpAndSettle();
    }
    gallery.photos = [for (var i = 1; i <= 12; i++) 'n$i'];
    final button = find.byTooltip(tr.tasksAddPhoto);
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();
    await fromGallery(tester);
    // Not every gallery stops at ten: then a word about the rest.
    expect(find.text(tr.filesOnlyFirst(10)), findsOneWidget);
    await tester.tap(find.text(tr.commonOk));
    await tester.pumpAndSettle();
    expect(uploads, [for (var i = 1; i <= 10; i++) 'n$i']);
    await tester.ensureVisible(find.text(tr.commonSave));
    await tester.tap(find.text(tr.commonSave));
    await tester.pumpAndSettle();
    expect(engine.tasks.single.photos.map((f) => f.id), [
      for (var i = 1; i <= 10; i++) 'file-n$i',
    ]);
    expect(engine.tasks.single.photos.first.name, 'Foto 1.jpg');
  });

  testWidgets('a computer picks several in its file dialog', (tester) async {
    await open(tester, phone: false);
    await openChat(tester);
    files.names = ['eins.jpg', 'zwei.jpg'];
    await tester.tap(find.byTooltip(tr.chatSendPhotoFile));
    await tester.pumpAndSettle();
    // No menu, and the originals as they are.
    expect(uploads, ['eins.jpg mit Ort', 'zwei.jpg mit Ort']);
    expect(messages().map((m) => m.attachment!.name), ['eins.jpg', 'zwei.jpg']);
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('the family inbox keeps them in one entry', (tester) async {
    await open(tester);
    await push(tester, const InboxScreen());
    await tester.tap(find.byTooltip(tr.inboxAdd));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'Zettel');
    gallery.photos = ['a', 'b'];
    await tester.tap(find.text(tr.filesChooseFilePhoto));
    await tester.pumpAndSettle();
    await fromGallery(tester);
    await tester.pumpAndSettle();
    expect(find.text(tr.inboxFiles(2)), findsOneWidget);
    answer = (number) async => number == 2 ? refused('Speicher voll') : null;
    await tester.tap(find.text(tr.commonSave));
    await tester.pumpAndSettle();
    final item = engine.inboxItems.single;
    expect(item.title, 'Zettel');
    expect(item.files.map((f) => f.id), ['file-a']);
    expect(
      find.text('Nummer 2 von 2 wurde nicht hochgeladen. Speicher voll'),
      findsOneWidget,
    );
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('a place for one picture takes one', (tester) async {
    await open(tester);
    final context = tester.element(find.byType(Scaffold).first);
    gallery.photos = ['a', 'b'];
    final picked = pickFile(context, imagesOnly: true);
    await tester.pumpAndSettle();
    // No files there, only camera and gallery.
    expect(find.text(tr.filesChooseFile), findsNothing);
    await fromGallery(tester);
    expect((await picked)!.name, 'Foto.jpg');
    expect(gallery.limits, [1]);
  });

  testWidgets('a photo the gallery cannot hand over is told', (tester) async {
    await open(tester);
    final context = tester.element(find.byType(Scaffold).first);
    gallery.failure = PlatformException(code: 'invalid_image');
    unawaited(pickFile(context));
    await tester.pumpAndSettle();
    await fromGallery(tester);
    expect(find.text(ClientTexts.fileUnreadable), findsOneWidget);
  });

  testWidgets('the menu on a phone, also with large letters', (tester) async {
    await open(tester);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    tester.takeException();
    unawaited(chooseFiles(tester.element(find.byType(Scaffold).first)));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    for (final text in [
      tr.importTakePhoto,
      tr.filesGallery,
      tr.filesGalleryHint(10),
      tr.filesChooseFile,
      tr.filesChooseFileHint,
    ]) {
      expect(find.text(text), findsOneWidget, reason: text);
      await tester.ensureVisible(find.text(text));
    }
  });

  testWidgets('memories of a child take several', (tester) async {
    await open(tester);
    final child = Child(id: 'c1', name: 'Ben', birthDate: DateTime(2026));
    engine.saveChild(child);
    unawaited(
      showEntryEditor(
        tester.element(find.byType(Scaffold).first),
        child: child,
        kind: ChildEntryKind.memory,
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'Im Zoo');
    gallery.photos = ['a', 'b'];
    final button = find.byTooltip(tr.kidsAddPhoto);
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pumpAndSettle();
    await fromGallery(tester);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text(tr.commonSave));
    await tester.tap(find.text(tr.commonSave));
    await tester.pumpAndSettle();
    expect(engine.childEntries('c1').single.photos, hasLength(2));
  });

  testWidgets('the text sent by hand meanwhile is no caption any more', (
    tester,
  ) async {
    await open(tester);
    await openChat(tester);
    gallery.photos = ['a'];
    final first = Completer<http.Response?>();
    answer = (number) async => first.future;
    await tester.enterText(find.byType(TextField), 'Bin gleich da');
    await tester.tap(find.byTooltip(tr.chatSendPhotoFile));
    await tester.pumpAndSettle();
    await fromGallery(tester);
    await tester.tap(find.byTooltip(tr.commonSend));
    await tester.pump(const Duration(milliseconds: 100));
    first.complete(null);
    await tester.pumpAndSettle();
    expect(
      {for (final m in messages()) (m.text, m.attachment?.id)},
      {('Bin gleich da', null), ('', 'file-a')},
    );
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('one that is gone does not keep the others', (tester) async {
    await open(tester);
    await openChat(tester);
    gallery.photos = ['a', 'gone', 'c'];
    await tester.tap(find.byTooltip(tr.chatSendPhotoFile));
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(find.text(tr.filesGallery));
      await tester.pump();
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(uploads, ['a', 'c']);
    expect(messages(), hasLength(2));
    expect(find.textContaining(ClientTexts.fileUnreadable), findsOneWidget);
  });

  for (final chat in [true, false]) {
    testWidgets('a notification tapped while ${chat ? 'the chat' : 'an event'} '
        'sends photos asks first', (tester) async {
      await open(tester);
      await tester.pumpAndSettle();
      final day = DateTime(2030, 5, 14);
      engine.saveEvent(
        CalendarEvent(
          id: 'e1',
          title: 'Elternabend',
          start: day.add(const Duration(hours: 10)),
          end: day.add(const Duration(hours: 11)),
        ),
      );
      appState.openRequest.value = chat
          ? NoticeTarget.chat(ChatIds.family)
          : const NoticeTarget.section('calendar');
      await tester.pumpAndSettle();
      final attach = find.byTooltip(
        chat ? tr.chatSendPhotoFile : tr.tasksAddPhoto,
      );
      if (!chat) {
        unawaited(
          showEventEditor(
            tester.element(find.byType(CalendarScreen)),
            day: day,
          ),
        );
        await tester.pumpAndSettle();
        for (var i = 0; i < 12 && attach.evaluate().isEmpty; i++) {
          await tester.drag(find.byType(ListView).last, const Offset(0, -300));
          await tester.pumpAndSettle();
        }
        await tester.ensureVisible(attach);
        await tester.pumpAndSettle();
      }
      gallery.photos = ['a', 'b'];
      final first = Completer<http.Response?>();
      answer = (number) async => first.future;
      await tester.tap(attach);
      await tester.pumpAndSettle();
      await fromGallery(tester);
      expect(find.byType(AlertDialog), findsNothing);
      // Something else in the same section, which would close this page.
      appState.openRequest.value = chat
          ? NoticeTarget.chat('dm-x')
          : NoticeTarget.event('e1', day.add(const Duration(hours: 10)));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byType(AlertDialog), findsOneWidget);
      first.complete(null);
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
    });
  }
}
