import 'dart:convert';

import 'package:famio/src/app.dart';
import 'package:famio/src/app_state.dart';
import 'package:famio/src/reminders/reminder_service.dart';
import 'package:famio/src/screens/push_settings_screen.dart';
import 'package:famio_client/famio_client.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _members =
    '[{"id":"m1","username":"mama","displayName":"Mama","isAdmin":true},'
    '{"id":"k1","username":"mia","displayName":"Mia","role":"child"}]';

/// The app's own fonts: what phones show, not the test font.
Future<void> _loadFonts() async {
  Future<void> load(String family, List<String> assets) async {
    final loader = FontLoader(family);
    for (final a in assets) {
      loader.addFont(rootBundle.load(a));
    }
    await loader.load();
  }

  await load('Nunito', [
    for (final w in [400, 600, 700, 800]) 'assets/fonts/Nunito-$w.ttf',
  ]);
  await load('Fredoka', [
    'assets/fonts/Fredoka-500.ttf',
    'assets/fonts/Fredoka-600.ttf',
  ]);
  await load('Lucide', ['assets/fonts/Lucide.ttf']);
  await load('MaterialIcons', ['fonts/MaterialIcons-Regular.otf']);
}

/// Notifications by kind (#344): the switches in the settings, what the
/// server is told, and what this device shows itself.
void main() {
  setUpAll(() async {
    await initializeDateFormatting('de');
    await _loadFonts();
  });

  group('settings', () {
    late List<Object?> saved;
    late List<String> serverOff;
    late AppState state;

    http.Client api() => MockClient((request) async {
      http.Response json(Object body) => http.Response(
        jsonEncode(body),
        200,
        headers: {'content-type': 'application/json'},
      );
      switch (request.url.path) {
        case '/api/me/notice-kinds':
          if (request.method == 'PUT') {
            final body = jsonDecode(request.body) as Map;
            saved.add(body['off']);
            serverOff = [...(body['off'] as List).cast<String>()];
          }
          return json({'off': serverOff});
        case '/api/me/push':
          return json({'targets': <Object>[]});
        case '/api/me/quiet-hours':
          return json(const QuietHours().toJson());
      }
      return http.Response('{"error":"offline"}', 503);
    });

    Future<void> open(WidgetTester tester) async {
      tester.view.physicalSize = const Size(390, 844) * 2;
      tester.view.devicePixelRatio = 2;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      SharedPreferences.setMockInitialValues({
        'tour.offered': true,
        'tips.off': true,
      });
      FlutterSecureStorage.setMockInitialValues({});
      saved = [];
      serverOff = ['chat'];
      state = AppState();
      await state.init();
      final engine = SyncEngine(
        store: LocalStore.open(':memory:')..setMeta('members', _members),
        api: FamioApiClient('localhost:1', httpClient: api()),
        memberId: 'm1',
      );
      state
        ..me = engine.members.first
        ..engine = engine;
      await tester.pumpWidget(FamioApp(state: state));
      await tester.pumpAndSettle();
      Navigator.of(tester.element(find.byType(Scaffold).first)).push(
        MaterialPageRoute<void>(builder: (_) => const PushSettingsScreen()),
      );
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Welche Mitteilungen?'),
        300,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.pumpAndSettle();
    }

    SwitchListTile tile(WidgetTester tester, String title) =>
        tester.widget(find.widgetWithText(SwitchListTile, title));

    Future<void> show(WidgetTester tester, String title) async {
      await tester.scrollUntilVisible(
        find.widgetWithText(SwitchListTile, title),
        200,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.ensureVisible(find.widgetWithText(SwitchListTile, title));
      await tester.pumpAndSettle();
    }

    testWidgets('one switch per kind, as the server keeps them; '
        'emergencies fixed on', (tester) async {
      await open(tester);
      for (final (title, on) in [
        ('Chat-Nachrichten', false),
        ('Aufgaben', true),
        ('Termine', true),
        ('Ämter und Punkte', true),
        ('Orte und Standort', true),
        ('Einkauf', true),
        ('Familie und Famio', true),
      ]) {
        await show(tester, title);
        expect(tile(tester, title).value, on, reason: title);
        expect(tile(tester, title).onChanged, isNotNull, reason: title);
      }
      await show(tester, 'Notfälle und Sicherheit');
      final always = tile(tester, 'Notfälle und Sicherheit');
      expect(always.value, isTrue);
      expect(always.onChanged, isNull);
      expect(find.textContaining('Immer an'), findsOneWidget);
      expect(
        find.textContaining('Erinnerungen, die du selbst einstellst'),
        findsOneWidget,
      );

      // Switched off here: the server is told, this device keeps it.
      await show(tester, 'Termine');
      await tester.tap(find.widgetWithText(SwitchListTile, 'Termine'));
      await tester.pumpAndSettle();
      expect(saved.last, ['chat', 'events']);
      expect(tile(tester, 'Termine').value, isFalse);
      expect(state.noticeChoices.off, {
        NoticeCategory.chat,
        NoticeCategory.events,
      });

      // And on again.
      await show(tester, 'Chat-Nachrichten');
      await tester.tap(find.widgetWithText(SwitchListTile, 'Chat-Nachrichten'));
      await tester.pumpAndSettle();
      expect(saved.last, ['events']);
      await tester.pump(const Duration(seconds: 1));
    });
  });

  group('what this device shows itself', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const plugin = MethodChannel('dexterous.com/flutter/local_notifications');
    late List<String> shown;

    setUp(() {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      AndroidFlutterLocalNotificationsPlugin.registerWith();
      SharedPreferences.setMockInitialValues({'reminders.native': true});
      shown = [];
      messenger.setMockMethodCallHandler(plugin, (call) async {
        if (call.method == 'show') {
          shown.add((call.arguments as Map)['body'] as String);
        }
        return switch (call.method) {
          'pendingNotificationRequests' || 'getActiveNotifications' => [],
          _ => true,
        };
      });
      messenger.setMockMethodCallHandler(
        const MethodChannel('famio/reminders'),
        (_) async => true,
      );
    });
    tearDown(() {
      debugDefaultTargetPlatformOverride = null;
      TestWidgetsFlutterBinding.instance.handleAppLifecycleStateChanged(
        AppLifecycleState.resumed,
      );
      messenger.setMockMethodCallHandler(plugin, null);
      messenger.setMockMethodCallHandler(
        const MethodChannel('famio/reminders'),
        null,
      );
    });

    test('chat messages without Famio\'s own push follow the switch', () async {
      final prefs = await SharedPreferences.getInstance();
      final reminders = (await ReminderService.create(prefs))!;
      var choices = const NoticeChoices(off: {NoticeCategory.chat});
      reminders.noticeChoices = () => choices;
      final engine = SyncEngine(
        store: LocalStore.open(':memory:')..setMeta('members', _members),
        api: FamioApiClient('localhost:1'),
        memberId: 'm1',
      );
      reminders.attach(engine);
      // The app in the background.
      TestWidgetsFlutterBinding.instance.handleAppLifecycleStateChanged(
        AppLifecycleState.paused,
      );
      void message(String id, String text) => engine.put(
        Collections.chatMessages,
        id,
        ChatMessage(
          id: id,
          chatId: ChatIds.family,
          authorId: 'k1',
          text: text,
          sentAt: DateTime.now().add(const Duration(seconds: 1)),
        ).toData(),
      );
      message('c1', 'Hallo Mama');
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(shown, isEmpty);

      choices = const NoticeChoices();
      message('c2', 'Bin da');
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(shown, ['Bin da']);
      reminders.detach();
    });
  });
}
