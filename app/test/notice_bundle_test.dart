// Android: several notifications are Famio's own bundle (#667). A tap on it
// lets the person choose, or opens at once what all of them are about; what
// was opened leaves the shade, the rest stays. Those the plugin shows join
// it, an emergency never does.
import 'package:famio/src/app.dart';
import 'package:famio/src/app_state.dart';
import 'package:famio/src/data/family_data.dart';
import 'package:famio/src/platform/shown_notices.dart';
import 'package:famio/src/reminders/reminder_service.dart';
import 'package:famio/src/screens/chat_screens.dart';
import 'package:famio_client/famio_client.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _members =
    '[{"id":"m1","username":"bea","displayName":"Bea","isAdmin":true},'
    '{"id":"m2","username":"tom","displayName":"Tom"}]';

const _channel = MethodChannel('famio/notices');
const _bundle = NoticeTarget.page(NoticeTarget.shown);

Map<String, Object?> _notice(
  int id,
  String title,
  String text, [
  NoticeTarget? target,
]) => {
  'id': id,
  'title': title,
  'text': text,
  'at': DateTime(2026, 12, 22, 10, id).millisecondsSinceEpoch,
  'target': target?.encode(),
};

void main() {
  setUpAll(() => initializeDateFormatting('de'));

  group('a tap on the bundle', () {
    late AppState state;
    late List<Map<String, Object?>> shade;
    late List<MethodCall> calls;

    Future<void> run(WidgetTester tester, {Size? size, double text = 1}) async {
      tester.view.physicalSize = size ?? const Size(1400, 1000);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = text;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      calls = [];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(_channel, (call) async {
        if (call.method == 'list') return shade;
        calls.add(call);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(_channel, null));
      SharedPreferences.setMockInitialValues({'tips.off': true});
      FlutterSecureStorage.setMockInitialValues({});
      state = AppState();
      await state.init();
      final engine = SyncEngine(
        store: LocalStore.open(':memory:')..setMeta('members', _members),
        api: FamioApiClient('localhost:1'),
        memberId: 'm1',
      );
      engine
        ..saveTask(
          Task(id: 't1', title: 'Rezept abholen', assigneeIds: const ['m1']),
        )
        ..saveTask(
          Task(id: 't2', title: 'Müll raus', assigneeIds: const ['m1']),
        );
      state
        ..me = engine.members.firstWhere((m) => m.id == 'm1')
        ..engine = engine;
      await tester.pumpWidget(FamioApp(state: state));
      await tester.pumpAndSettle();
      state.openRequest.value = _bundle;
      // Also what the engine still waits with.
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
    }

    final title = find.text('Welche Mitteilung öffnen?');

    testWidgets('shows them to choose from; only the chosen one goes', (
      tester,
    ) async {
      shade = [
        _notice(
          3,
          'Tom (Familie)',
          'Bin da',
          const NoticeTarget.chat('family'),
        ),
        _notice(2, 'Neue Aufgabe', 'Müll raus!', const NoticeTarget.task('t2')),
        _notice(1, 'Termin', 'Zahnarzt um 10', const NoticeTarget.event('e1')),
      ];
      await run(tester);
      expect(title, findsOneWidget);
      expect(find.text('Bin da'), findsOneWidget);
      expect(find.text('Zahnarzt um 10'), findsOneWidget);
      expect(find.textContaining('10:02'), findsOneWidget);
      await tester.tap(find.text('Müll raus!'));
      await tester.pumpAndSettle();
      expect(title, findsNothing);
      expect(find.widgetWithText(TextField, 'Müll raus'), findsOneWidget);
      expect(calls.single.method, 'take');
      expect(calls.single.arguments, {
        'ids': [2],
      });
    });

    testWidgets('all about the same opens that at once', (tester) async {
      shade = [
        for (final n in [3, 2, 1])
          _notice(n, 'Tom', 'Nachricht $n', const NoticeTarget.chat('family')),
      ];
      await run(tester);
      expect(title, findsNothing);
      expect(find.byType(ChatScreen), findsOneWidget);
      expect(calls.single.arguments, {
        'ids': [3, 2, 1],
      });
    });

    testWidgets('one the plugin shows is tapped in its place', (tester) async {
      shade = [
        _notice(2, 'Famio', 'Mia ist angekommen'),
        _notice(1, 'Neue Aufgabe', 'Müll raus!', const NoticeTarget.task('t2')),
      ];
      await run(tester);
      await tester.tap(find.text('Mia ist angekommen'));
      await tester.pumpAndSettle();
      expect(calls.single.method, 'tap');
      expect(calls.single.arguments, {'id': 2});
      expect(find.byType(BottomSheet), findsNothing);
    });

    testWidgets('closed without choosing, all stay', (tester) async {
      shade = [
        _notice(2, 'A', 'eins', const NoticeTarget.task('t1')),
        _notice(1, 'B', 'zwei', const NoticeTarget.task('t2')),
      ];
      await run(tester);
      await tester.tapAt(const Offset(4, 4));
      await tester.pumpAndSettle();
      expect(title, findsNothing);
      expect(calls, isEmpty);
    });

    testWidgets('nothing left in the shade opens only Famio', (tester) async {
      shade = [];
      await run(tester);
      expect(find.byType(BottomSheet), findsNothing);
      expect(calls, isEmpty);
    });

    testWidgets('many of them fit a small phone with large text', (
      tester,
    ) async {
      shade = [
        for (var n = 20; n > 0; n--)
          _notice(
            n,
            'Eine ziemlich lange Überschrift Nummer $n',
            'Ein langer Text, der über mehrere Zeilen geht und dann endet. ' *
                3,
            NoticeTarget.task('x$n'),
          ),
      ];
      await run(tester, size: const Size(390, 844), text: 2);
      expect(tester.takeException(), isNull);
      expect(title, findsOneWidget);
    });

    testWidgets('elsewhere there is no bundle', (tester) async {
      shade = [
        _notice(2, 'A', 'eins', const NoticeTarget.task('t1')),
        _notice(1, 'B', 'zwei', const NoticeTarget.task('t2')),
      ];
      await run(tester);
      expect(find.byType(BottomSheet), findsNothing);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
  });

  group('shown through the plugin', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const plugin = MethodChannel('dexterous.com/flutter/local_notifications');
    late List<(int, String?)> shown;
    late List<Object?> posted;

    setUp(() {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      AndroidFlutterLocalNotificationsPlugin.registerWith();
      SharedPreferences.setMockInitialValues({'reminders.native': true});
      shown = [];
      posted = [];
      messenger
        ..setMockMethodCallHandler(plugin, (call) async {
          if (call.method == 'show') {
            final about = call.arguments as Map;
            final how = about['platformSpecifics'] as Map;
            shown.add((about['id'] as int, how['groupKey'] as String?));
          }
          return true;
        })
        ..setMockMethodCallHandler(_channel, (call) async {
          posted.add((call.arguments as Map)['id']);
          return null;
        });
    });
    tearDown(() {
      debugDefaultTargetPlatformOverride = null;
      messenger
        ..setMockMethodCallHandler(plugin, null)
        ..setMockMethodCallHandler(_channel, null);
    });

    test('they join the bundle, an emergency stands on its own', () async {
      final prefs = await SharedPreferences.getInstance();
      final reminders = (await ReminderService.create(prefs))!;
      Notice notice(int id, {bool alarm = false, bool quiet = false}) => Notice(
        id: id,
        at: DateTime.now(),
        title: 'Titel',
        body: 'Text',
        brief: 'Kurz',
        tag: 'bell',
        alarm: alarm,
        quiet: quiet,
      );
      await reminders.showNotice(notice(1), details: true);
      await reminders.showNotice(notice(2, quiet: true), details: true);
      await reminders.showNotice(notice(3, alarm: true), details: true);
      expect(shown, [
        (800001, ShownNotices.group),
        (800002, ShownNotices.group),
        (800003, null),
      ]);
      expect(posted, [800001, 800002]);
    });
  });
}
