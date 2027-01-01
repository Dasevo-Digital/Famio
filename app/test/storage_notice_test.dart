// ignore_for_file: implementation_imports

import 'dart:async';

import 'package:famio/src/app.dart';
import 'package:famio/src/app_state.dart';
import 'package:famio/src/data/family_data.dart';
import 'package:famio/src/data/family_extras.dart';
import 'package:famio/src/data/loans.dart';
import 'package:famio/src/l10n.dart';
import 'package:famio/src/screens/chat_screens.dart';
import 'package:famio/src/screens/chores_screens.dart';
import 'package:famio/src/screens/documents_screen.dart';
import 'package:famio/src/screens/inbox_screen.dart';
import 'package:famio/src/screens/loans_screen.dart';
import 'package:famio/src/screens/tasks_screen.dart';
import 'package:famio/src/screens/wishes_screen.dart';
import 'package:famio_client/famio_client.dart';
import 'package:famio_client/src/platform/platform.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart'
    show FlutterSecureStorage;
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The device's database, without room for another entry while [full].
class _Device implements RecordBackend {
  final _db = openRecordBackend(':memory:');
  var full = false;
  var code = 13; // SQLITE_FULL

  void _room() {
    if (full) throw DeviceStorageException(code);
  }

  @override
  void put(SyncRecord record, {required bool dirty}) {
    _room();
    _db.put(record, dirty: dirty);
  }

  @override
  void setMeta(String key, String? value) {
    _room();
    _db.setMeta(key, value);
  }

  @override
  Iterable<(SyncRecord, bool)> load() => _db.load();
  @override
  void markClean(String collection, String id) => _db.markClean(collection, id);
  @override
  void remove(String collection, String id) => _db.remove(collection, id);
  @override
  void removeCleanDeleted() => _db.removeCleanDeleted();
  @override
  void begin() => _db.begin();
  @override
  void commit() => _db.commit();
  @override
  void rollback() => _db.rollback();
  @override
  String? getMeta(String key) => _db.getMeta(key);
  @override
  void compact() => _db.compact();
  @override
  void keepCopy(bool keep) {}
  @override
  void close() => _db.close();
}

/// No room left on the device: Famio says so, and a form stays open with
/// what was entered (#733).
void main() {
  setUpAll(() => initializeDateFormatting('de'));

  late _Device device;
  late SyncEngine engine;

  Future<BuildContext> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(900, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({
      'tour.offered': true,
      'tips.off': true,
    });
    FlutterSecureStorage.setMockInitialValues({});
    device = _Device();
    final state = AppState();
    await state.init();
    engine = SyncEngine(
      store: LocalStore.fromBackend(device)
        ..setMeta(
          'members',
          '[{"id":"m1","username":"mama","displayName":"Mama"},'
              '{"id":"m2","username":"papa","displayName":"Papa"}]',
        ),
      api: FamioApiClient('localhost:1'),
      memberId: 'm1',
    );
    state
      ..me = engine.members.first
      ..engine = engine;
    await tester.pumpWidget(FamioApp(state: state));
    await tester.pumpAndSettle();
    return tester.element(find.byType(Scaffold).first);
  }

  /// Taps "Speichern": the error goes on as it did, but names no contents.
  Future<void> saveInVain(WidgetTester tester, String typed) async {
    await tester.ensureVisible(find.text(tr.commonSave).last);
    await tester.tap(find.text(tr.commonSave).last);
    await tester.pumpAndSettle();
    final error = tester.takeException();
    expect(error, isA<DeviceStorageException>());
    expect('$error', isNot(contains(typed)));
  }

  Future<void> close(WidgetTester tester, String title) async {
    expect(find.text(title), findsOneWidget);
    await tester.tap(find.text(tr.commonOk));
    await tester.pumpAndSettle();
    expect(find.text(title), findsNothing);
  }

  testWidgets('the task editor stays open and saves later', (tester) async {
    final context = await open(tester);
    unawaited(showTaskEditor(context));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'Steuer abgeben');
    device.full = true;
    await saveInVain(tester, 'Steuer');
    await close(tester, tr.storageFullTitle);
    expect(find.text('Steuer abgeben'), findsOneWidget);
    expect(engine.tasks, isEmpty);

    // Told again when it still does not fit.
    await saveInVain(tester, 'Steuer');
    await close(tester, tr.storageFullTitle);

    device.full = false;
    await tester.tap(find.text(tr.commonSave).last);
    await tester.pumpAndSettle();
    expect(engine.tasks.single.title, 'Steuer abgeben');
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('another error of the database is told differently', (
    tester,
  ) async {
    final context = await open(tester);
    unawaited(showTaskEditor(context));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'Steuer abgeben');
    device
      ..code = 10
      ..full = true;
    await saveInVain(tester, 'Steuer');
    await close(tester, tr.storageFailedTitle);
  });

  testWidgets('wishes and loans: the dialog stays', (tester) async {
    final context = await open(tester);
    Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => const WishesScreen()));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(tr.wishesAddWish).first);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'Ein Fahrrad');
    device.full = true;
    await saveInVain(tester, 'Fahrrad');
    await close(tester, tr.storageFullTitle);
    expect(find.text('Ein Fahrrad'), findsOneWidget);
    await tester.tap(find.text(tr.commonCancel));
    await tester.pumpAndSettle();

    unawaited(
      showLoanEditor(tester.element(find.byType(WishesScreen)), engine),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'Bohrmaschine');
    await saveInVain(tester, 'Bohr');
    await close(tester, tr.storageFullTitle);
    expect(find.text('Bohrmaschine'), findsOneWidget);
    device.full = false;
    await tester.tap(find.text(tr.commonSave));
    await tester.pumpAndSettle();
    expect(engine.loans.single.title, 'Bohrmaschine');
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('reading a chat is no reason for a message', (tester) async {
    final context = await open(tester);
    engine.store.put(
      SyncRecord(
        collection: Collections.chatMessages,
        id: 'c1',
        data: ChatMessage(
          id: 'c1',
          chatId: ChatIds.family,
          authorId: 'm2',
          text: 'Bis gleich',
          sentAt: DateTime.now(),
        ).toData(),
        updatedAt: 1,
      ),
      dirty: false,
    );
    device.full = true;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            const ChatScreen(chatId: ChatIds.family, title: 'Familie'),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Bis gleich'), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('a document can be saved again once there is room', (
    tester,
  ) async {
    final context = await open(tester);
    final pass = FamilyDocument(
      id: 'd1',
      title: 'Pass',
      category: DocumentCategory.identity,
      file: null,
      createdAt: DateTime(2026),
    );
    engine.saveDocument(pass);
    unawaited(
      Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => DocumentEditor(existing: pass)),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'Reisepass');
    device.full = true;
    await tester.ensureVisible(find.text(tr.commonSave).last);
    await tester.tap(find.text(tr.commonSave).last);
    await tester.pumpAndSettle();
    await close(tester, tr.storageFullTitle);
    device.full = false;
    await tester.tap(find.text(tr.commonSave).last);
    await tester.pumpAndSettle();
    expect(find.byType(DocumentEditor), findsNothing);
    expect(engine.documents.single.title, 'Reisepass');
  });

  testWidgets('an absence and what the inbox takes stay as well', (
    tester,
  ) async {
    final context = await open(tester);
    final today = DateUtils.dateOnly(DateTime.now());
    engine.saveAbsence(
      MemberAbsence(id: 'a1', memberId: 'm1', from: today, to: today),
    );
    unawaited(
      Navigator.of(
        context,
      ).push(MaterialPageRoute<void>(builder: (_) => absencesPage())),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Mama').last);
    await tester.pumpAndSettle();
    final labels = MaterialLocalizations.of(
      tester.element(find.byType(DateRangePickerDialog)),
    );
    await tester.tap(find.text(labels.saveButtonLabel).last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'Reha');
    device.full = true;
    await saveInVain(tester, 'Reha');
    await close(tester, tr.storageFullTitle);
    expect(find.text('Reha'), findsOneWidget);
    device.full = false;
    await tester.tap(find.text(tr.commonSave).last);
    await tester.pumpAndSettle();
    expect(engine.absences.single.title, 'Reha');

    unawaited(
      Navigator.of(
        tester.element(find.byType(Scaffold).first),
      ).push(MaterialPageRoute<void>(builder: (_) => const InboxScreen())),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(tr.inboxAdd).last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'Elternbrief');
    await tester.pump();
    device.full = true;
    await tester.tap(find.text(tr.commonSave).last);
    await tester.pumpAndSettle();
    await close(tester, tr.storageFullTitle);
    expect(find.text('Elternbrief'), findsOneWidget);
    device.full = false;
    await tester.tap(find.text(tr.commonSave).last);
    await tester.pumpAndSettle();
    expect(engine.inboxItems.single.title, 'Elternbrief');
  });
}
