// The start shows the family's data as soon as it is open (#663): the
// notification plugin and the rest are set up after it. What started the
// app is not lost for that, and the app lock is there from the first frame.
import 'dart:async';
import 'dart:io';

import 'package:famio/src/app.dart';
import 'package:famio/src/app_state.dart';
import 'package:famio/src/data/family_data.dart';
import 'package:famio/src/home_widget/widget_sync.dart';
import 'package:famio/src/screens/connect_screen.dart';
import 'package:famio/src/screens/home_shell.dart';
import 'package:famio_client/famio_client.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:local_auth_platform_interface/local_auth_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The device's unlock: asked at the start, answered by the test.
class _Owner extends LocalAuthPlatform {
  final answer = Completer<bool>();
  var asked = 0;

  @override
  Future<bool> isDeviceSupported() async => true;

  @override
  Future<bool> authenticate({
    required String localizedReason,
    required Iterable<AuthMessages> authMessages,
    AuthenticationOptions options = const AuthenticationOptions(),
  }) {
    asked++;
    return answer.future;
  }
}

void main() {
  setUpAll(() => initializeDateFormatting('de'));

  late Directory dir;
  final states = <AppState>[];
  setUp(() {
    dir = Directory.systemTemp.createTempSync('famio_start_');
    AppState.debugSupportDir = dir.path;
    SharedPreferences.setMockInitialValues({'language': 'de'});
    FlutterSecureStorage.setMockInitialValues({});
  });
  tearDown(() async {
    for (final state in states) {
      await state.debugClose();
    }
    states.clear();
    AppState.debugSupportDir = null;
    dir.deleteSync(recursive: true);
  });

  AppState created() {
    final state = AppState();
    states.add(state);
    return state;
  }

  /// The notification plugin answers once [ready] is; a tapped reminder of
  /// the task t1 has started the app.
  void plugin(Completer<void> ready) {
    AndroidFlutterLocalNotificationsPlugin.registerWith();
    const channel = MethodChannel('dexterous.com/flutter/local_notifications');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      await ready.future;
      return switch (call.method) {
        'getNotificationAppLaunchDetails' => {
          'notificationLaunchedApp': true,
          'notificationResponse': {
            'notificationId': 1,
            'payload': 'task:t1',
            'notificationResponseType': 0,
          },
        },
        'pendingNotificationRequests' || 'getActiveNotifications' => <Object>[],
        _ => true,
      };
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  }

  testWidgets('the data shows before the notifications are set up, locked, '
      'and the tapped reminder still opens its task', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view.physicalSize = const Size(1000, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final owner = LocalAuthPlatform.instance = _Owner();

    // Set up in an earlier run, with the app lock on.
    await tester.runAsync(() async {
      final before = created();
      await before.init();
      await before.startLocal(displayName: 'Marie');
      before.engine!.saveTask(Task(id: 't1', title: 'Zahnarzt anrufen'));
      await before.debugClose();
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('appLock.enabled', true);
      await prefs.setBool('tips.off', true);
    });

    // Does not wait for the plugin, which has not answered yet. (Made in
    // real time, which is the only one their futures then complete in.)
    final (state, ready) = (await tester.runAsync(() async {
      final ready = Completer<void>();
      plugin(ready);
      final state = created();
      await state.start().timeout(const Duration(seconds: 20));
      return (state, ready);
    }))!;
    expect(state.signedIn, isTrue);
    expect(state.reminders, isNull);
    final requests = <NoticeTarget>[];
    // Before the app shell, which takes them.
    state.openRequest.addListener(() {
      if (state.openRequest.value case final target?) requests.add(target);
    });

    // The very first frame: Famio locked, nothing of the data to see.
    await tester.pumpWidget(FamioApp(state: state));
    void locked() {
      expect(state.lock.locked, isTrue);
      expect(find.text('Famio ist gesperrt'), findsOneWidget);
      expect(find.text('Zahnarzt anrufen').hitTestable(), findsNothing);
    }

    locked();
    await tester.pump(const Duration(seconds: 1));
    locked();
    expect(owner.asked, 1);

    // Then the plugin answers: what was tapped waits for the unlock.
    await tester.runAsync(() async {
      ready.complete();
      for (var i = 0; i < 500 && requests.isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    expect(state.reminders, isNotNull);
    expect(requests, [const NoticeTarget.task('t1')]);
    await tester.pump(const Duration(seconds: 1));
    locked();
    final editor = find.widgetWithText(TextField, 'Zahnarzt anrufen');
    expect(editor, findsNothing);

    owner.answer.complete(true);
    // What the plugin's answer began goes on in real time, too.
    for (var i = 0; i < 200 && editor.evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pumpAndSettle();
    expect(state.lock.locked, isFalse);
    expect(find.byType(HomeShell), findsOneWidget);
    expect(editor, findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('a session that ends meanwhile fills no widget afterwards', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    HomeWidgetSync.debugSupported = true;
    addTearDown(() => HomeWidgetSync.debugSupported = null);
    final widget = <String>[];
    const channel = MethodChannel('famio/widget');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      widget.add(call.method);
      return call.method == 'placed' ? true : null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    await tester.runAsync(() async {
      final before = created();
      await before.init();
      await before.startLocal(displayName: 'Marie');
      before.engine!.saveTask(Task(id: 't1', title: 'Zahnarzt anrufen'));
      await before.debugClose();
      await HomeWidgetSync.clear();
      widget.clear();

      final ready = Completer<void>();
      plugin(ready);
      final state = created();
      await state.start();
      expect(state.signedIn, isTrue);
      // Signed out from another device, before the setup is through.
      await state.debugClose();
      ready.complete();
      // Longer than a change rests before the widget is written.
      await Future<void>.delayed(const Duration(milliseconds: 2500));
      await HomeWidgetSync.clear();
    });
    expect(widget, isNot(contains('save')));
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('without a session: the sign-in page, as before', (tester) async {
    final state = (await tester.runAsync(() async {
      final state = created();
      await state.start();
      return state;
    }))!;
    expect(state.signedIn, isFalse);
    await tester.pumpWidget(FamioApp(state: state));
    expect(find.byType(ConnectScreen), findsOneWidget);
  });
}
