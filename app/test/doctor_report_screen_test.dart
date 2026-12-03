// The report for the doctor (#342) on the screen: who is offered it, the
// period and the parts, and how the PDF leaves the device.
import 'dart:convert';
import 'dart:io';

import 'package:famio/src/app.dart';
import 'package:famio/src/app_state.dart';
import 'package:famio/src/data/family_data.dart';
import 'package:famio/src/design/app_icons.dart';
import 'package:famio/src/l10n.dart';
import 'package:famio/src/platform/pdf_handover.dart';
import 'package:famio/src/screens/doctor_report_screen.dart';
import 'package:famio/src/screens/kids_log_screens.dart';
import 'package:famio/src/screens/kids_screens.dart';
import 'package:famio_client/famio_client.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart'
    show FlutterSecureStorage;
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

const mama = FamilyMember(id: 'm1', username: 'mama', displayName: 'Mama');
const kid = FamilyMember(
  id: 'k1',
  username: 'lina',
  displayName: 'Lina',
  role: MemberRole.child,
);
const guest = FamilyMember(
  id: 'g1',
  username: 'oma',
  displayName: 'Oma',
  role: MemberRole.guest,
);

const _share = MethodChannel('dev.fluttercommunity.plus/share');

/// Where the save dialog would have saved.
class _Picker extends FilePickerPlatform {
  final saved = <(String, Uint8List, String)>[];

  @override
  Future<Uri?> saveFile({
    required String fileName,
    required Uint8List bytes,
    required String mimeType,
    String? dialogTitle,
    String? initialDirectory,
    Function(FilePickerStatus)? onFileSaving,
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    saved.add((fileName, bytes, mimeType));
    return Uri.file('/tmp/$fileName');
  }
}

void main() {
  setUpAll(() => initializeDateFormatting('de'));

  late SyncEngine engine;
  late AppState state;
  final today = DateUtils.dateOnly(DateTime.now());
  final emil = Child(
    id: 'c1',
    name: 'Emil',
    birthDate: DateUtils.addDaysToDate(today, -150),
  );

  Future<void> boot(WidgetTester tester, {FamilyMember me = mama}) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final store = LocalStore.open(':memory:')
      ..setMeta(
        'members',
        jsonEncode([
          for (final m in [mama, kid, guest]) m.toJson(),
        ]),
      );
    engine = SyncEngine(
      store: store,
      api: FamioApiClient('localhost:1'),
      memberId: me.id,
    );
    engine
      ..saveChild(emil)
      ..saveChildLog(
        ChildLog(
          id: 'fever',
          childId: 'c1',
          kind: LogKind.temperature,
          start: today.add(const Duration(hours: 8)),
          temperatureC: 38.6,
        ),
      )
      ..saveChildLog(
        ChildLog(
          id: 'old',
          childId: 'c1',
          kind: LogKind.symptom,
          start: DateUtils.addDaysToDate(today, -10),
          symptom: 'Husten',
        ),
      );
    state = AppState();
    await state.init();
    state
      ..me = me
      ..engine = engine;
    await tester.pumpWidget(FamioApp(state: state));
    await tester.pump();
  }

  Future<void> open(WidgetTester tester, Widget page) async {
    tester
        .state<NavigatorState>(find.byType(Navigator).first)
        .push(MaterialPageRoute<void>(builder: (_) => page));
    await tester.pumpAndSettle();
  }

  /// Lets the sync debounce run out.
  Future<void> done(WidgetTester tester) =>
      tester.pump(const Duration(seconds: 5));

  group('who is offered the report in the log', () {
    for (final (me, offered) in [(mama, true), (kid, false), (guest, false)]) {
      testWidgets('${me.displayName}: ${offered ? 'yes' : 'no'}', (
        tester,
      ) async {
        await boot(tester, me: me);
        await open(tester, const ChildScreen(childId: 'c1'));
        // A baby's page opens on the log.
        expect(find.byType(ChildLogView), findsOneWidget);
        final card = find.byType(DoctorReportCard);
        expect(card, offered ? findsOneWidget : findsNothing);
        expect(
          find.text(tr.reportTitle),
          offered ? findsOneWidget : findsNothing,
        );
        if (offered) {
          await tester.ensureVisible(card);
          await tester.tap(card);
          await tester.pumpAndSettle();
          expect(find.byType(DoctorReportScreen), findsOneWidget);
          expect(find.text('Emil'), findsOneWidget);
        }
        await done(tester);
      });
    }
  });

  testWidgets('the period and the parts decide what is in it', (tester) async {
    await boot(tester);
    await open(tester, const DoctorReportScreen(childId: 'c1'));
    // Seven days up to today: today's fever, not the cough ten days ago.
    final week =
        '${DateFormat.yMd('de').format(DateUtils.addDaysToDate(today, -6))}'
        ' – ${DateFormat.yMd('de').format(today)}';
    expect(find.text(week), findsOneWidget);
    expect(
      find.widgetWithText(CheckboxListTile, tr.reportSectionFever),
      findsOneWidget,
    );
    Finder subtitleOf(String section) => find.descendant(
      of: find.widgetWithText(CheckboxListTile, section),
      matching: find.text(tr.reportEntries(1)),
    );
    expect(subtitleOf(tr.reportSectionFever), findsOneWidget);
    expect(subtitleOf(tr.reportSectionSymptoms), findsNothing);
    await tester.tap(find.text(tr.reportLastDays(14)));
    await tester.pumpAndSettle();
    expect(subtitleOf(tr.reportSectionSymptoms), findsOneWidget);
    // Without the parts that have something, there is nothing to make.
    for (final s in [tr.reportSectionFever, tr.reportSectionSymptoms]) {
      await tester.tap(find.text(s));
      await tester.pumpAndSettle();
    }
    expect(find.text(tr.reportNothing), findsOneWidget);
    // Dates of one's own: the picker, then the chosen dates to change again.
    await tester.tap(find.text(tr.reportOwnPeriod));
    await tester.pumpAndSettle();
    expect(find.byType(DateRangePickerDialog), findsOneWidget);
    await tester.tap(
      find.text(
        MaterialLocalizations.of(
          tester.element(find.byType(DateRangePickerDialog)),
        ).saveButtonLabel,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text(week), findsOneWidget);
    expect(find.byIcon(AppIcons.pencilSimple), findsOneWidget);
    final button = tester.widget<ButtonStyleButton>(
      find.ancestor(
        of: find.text(tr.reportCreate),
        matching: find.bySubtype<ButtonStyleButton>(),
      ),
    );
    expect(button.onPressed, isNull);
    await done(tester);
  });

  testWidgets('on a phone the PDF goes to the share sheet from the copies '
      'Famio cleans up', (tester) async {
    await boot(tester);
    final temp = Directory.systemTemp.createTempSync('famio-report-');
    addTearDown(() => temp.deleteSync(recursive: true));
    state.files = FileCache.open(
      ':memory:',
      engine.api,
      tempDir: p.join(temp.path, 'famio_open'),
    );
    final shared = <Map<Object?, Object?>>[];
    final sharedFiles = <String, String>{};
    var answer = '';
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(_share, (
      call,
    ) async {
      final args = call.arguments as Map<Object?, Object?>;
      shared.add(args);
      final path = (args['paths']! as List).single as String;
      sharedFiles[path] = String.fromCharCodes(
        File(path).readAsBytesSync().take(5),
      );
      return answer;
    });
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        _share,
        null,
      ),
    );
    await open(tester, const DoctorReportScreen(childId: 'c1'));

    Future<void> create() async {
      await tester.runAsync(() async {
        final before = shared.length;
        await tester.tap(find.text(tr.reportCreate));
        for (var i = 0; i < 300 && shared.length == before; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
        // The copy is checked or deleted after the answer.
        await Future<void>.delayed(const Duration(milliseconds: 200));
      });
      await tester.pumpAndSettle();
    }

    // Dismissed: the copy goes at once.
    await create();
    expect(shared, hasLength(1));
    final path = (shared.single['paths']! as List).single as String;
    final day =
        '${today.year}-${today.month.toString().padLeft(2, '0')}-'
        '${today.day.toString().padLeft(2, '0')}';
    expect(
      path,
      p.join(temp.path, 'famio_open', 'Famio-Bericht-Emil-$day.pdf'),
    );
    expect(shared.single['mimeTypes'], ['application/pdf']);
    expect(sharedFiles[path], '%PDF-');
    expect(File(path).existsSync(), isFalse);

    // Taken by another app: the copy stays for it, until the clean-up of
    // the folder (an hour, the next start, signing out).
    answer = 'com.example.mail';
    await create();
    expect(shared, hasLength(2));
    expect(File(path).existsSync(), isTrue);
    expect(find.text(tr.reportFailed), findsNothing);
    state.files!.clearTemp();
    expect(File(path).existsSync(), isFalse);
    await done(tester);
  });

  testWidgets('on a computer the PDF is saved where the person picks', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    final picker = _Picker();
    final before = FilePickerPlatform.instance;
    FilePickerPlatform.instance = picker;
    addTearDown(() => FilePickerPlatform.instance = before);
    try {
      final result = await handOverPdf(
        bytes: Uint8List.fromList(utf8.encode('%PDF-1.4')),
        fileName: 'Famio-Bericht-Emil-2026-12-02.pdf',
        dialogTitle: tr.reportTitle,
        tempDir: '/should/not/be/used',
      );
      expect(result, PdfHandover.saved);
      expect(picker.saved.single.$1, 'Famio-Bericht-Emil-2026-12-02.pdf');
      expect(picker.saved.single.$3, 'application/pdf');
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
