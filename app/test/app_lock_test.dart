import 'dart:io';
import 'dart:async';

import 'package:clock/clock.dart';
import 'package:famio/src/design/theme.dart';
import 'package:famio/src/platform/uptime.dart';
import 'package:famio/src/security/app_lock.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Device implements DeviceUnlock {
  var works = true;
  var exists = true;
  var asked = 0;

  /// What the system's dialog does to the app while it is open.
  void Function()? during;

  @override
  Future<bool> get available async => exists;

  @override
  Future<bool> unlock(String reason) async {
    asked++;
    during?.call();
    return works;
  }
}

void main() {
  setUpAll(() => initializeDateFormatting('de'));

  late DateTime now;
  late _Device device;

  Future<AppLock> lock({
    bool enabled = true,
    TargetPlatform platform = TargetPlatform.android,
    int? delaySeconds,
  }) async {
    now = DateTime(2026, 11, 5, 12);
    device = _Device();
    SharedPreferences.setMockInitialValues({
      'appLock.enabled': enabled,
      'appLock.delay': ?delaySeconds,
    });
    final result = AppLock(
      await SharedPreferences.getInstance(),
      device: device,
      now: () => now,
      platform: platform,
    );
    addTearDown(result.dispose);
    return result;
  }

  /// The way back as Flutter reports it: hidden, inactive, resumed.
  void back(AppLock l) {
    l.didChangeAppLifecycleState(AppLifecycleState.hidden);
    l.didChangeAppLifecycleState(AppLifecycleState.inactive);
    l.didChangeAppLifecycleState(AppLifecycleState.resumed);
  }

  void away(AppLock l, Duration time) {
    l.didChangeAppLifecycleState(AppLifecycleState.inactive);
    l.didChangeAppLifecycleState(AppLifecycleState.paused);
    now = now.add(time);
    l.didChangeAppLifecycleState(AppLifecycleState.resumed);
  }

  test('off by default', () async {
    final l = await lock(enabled: false);
    expect(l.locked, isFalse);
    away(l, const Duration(days: 1));
    expect(l.locked, isFalse);
  });

  test('locked from the start once it is on', () async {
    expect((await lock()).locked, isTrue);
  });

  test('a short trip to the camera needs no second unlock', () async {
    final l = await lock();
    await l.unlock();
    away(l, const Duration(seconds: 59));
    expect(l.locked, isFalse);
    away(l, AppLock.defaultDelay);
    expect(l.locked, isTrue);
  });

  test('the chosen time decides', () async {
    final now0 = await lock(delaySeconds: 0);
    await now0.unlock();
    away(now0, Duration.zero);
    expect(now0.locked, isTrue);

    final five = await lock(delaySeconds: 300);
    expect(five.delay, const Duration(minutes: 5));
    await five.unlock();
    away(five, const Duration(minutes: 4, seconds: 59));
    expect(five.locked, isFalse);
    away(five, const Duration(minutes: 5));
    expect(five.locked, isTrue);
  });

  test('a minute until somebody chooses, and only offered times', () async {
    final l = await lock();
    expect(l.delay, AppLock.defaultDelay);
    final odd = await lock(delaySeconds: 42);
    expect(odd.delay, AppLock.defaultDelay);
    expect(
      () => odd.setDelay(const Duration(seconds: 42)),
      throwsArgumentError,
    );
    await odd.setDelay(const Duration(minutes: 15));
    expect(odd.delay, const Duration(minutes: 15));
    expect(
      (await SharedPreferences.getInstance()).getInt('appLock.delay'),
      900,
    );
  });

  test(
    'at once: no unlock after the camera, the file picker or the scanner',
    () async {
      final l = await lock(delaySeconds: 0);
      await l.unlock();
      final answer = Completer<String?>();
      final picked = AppLock.picking(() => answer.future);
      l.didChangeAppLifecycleState(AppLifecycleState.inactive);
      l.didChangeAppLifecycleState(AppLifecycleState.hidden);
      l.didChangeAppLifecycleState(AppLifecycleState.paused);
      now = now.add(const Duration(seconds: 50));
      // The picker's answer arrives before Famio hears it is back.
      answer.complete('photo.jpg');
      expect(await picked, 'photo.jpg');
      l.didChangeAppLifecycleState(AppLifecycleState.resumed);
      expect(l.locked, isFalse);

      // Longer than a minute in the camera: locked again.
      final slow = AppLock.picking(() async {
        away(l, AppLock.pickerDelay);
        return null;
      });
      await slow;
      expect(l.locked, isTrue);
      await l.unlock();

      // Leaving any other way locks at once.
      away(l, const Duration(seconds: 1));
      expect(l.locked, isTrue);
    },
  );

  test(
    'a picker that never answers stops counting once Famio locks (#568)',
    () async {
      final l = await lock(delaySeconds: 0);
      await l.unlock();
      // Closed without telling Famio, as the iPhone's cover did with the
      // scanner: its answer never comes.
      unawaited(AppLock.picking(() => Completer<void>().future));
      away(l, const Duration(minutes: 2));
      expect(l.locked, isTrue);
      await l.unlock();
      // "At once" again, not only after a minute.
      away(l, const Duration(seconds: 5));
      expect(l.locked, isTrue);
    },
  );

  test(
    'a picker that never answers counts only for its limit (#568)',
    () async {
      final l = await lock(delaySeconds: 0);
      await l.unlock();
      var time = DateTime(2026, 11, 5, 12);
      await withClock(Clock(() => time), () async {
        unawaited(AppLock.picking(() => Completer<void>().future));
        // Within the limit it is a trip to the picker.
        away(l, const Duration(seconds: 30));
        expect(l.locked, isFalse);
        time = time.add(AppLock.pickerLimit);
        away(l, const Duration(seconds: 30));
        expect(l.locked, isTrue);
      });
    },
  );

  test('a longer chosen time also counts for the camera', () async {
    final l = await lock(delaySeconds: 900);
    await l.unlock();
    await AppLock.picking(() async {
      away(l, const Duration(minutes: 10));
    });
    expect(l.locked, isFalse);
  });

  test('a fresh sign-in is proof enough', () async {
    final l = await lock(delaySeconds: 0);
    // Signed out, and on the way back in a trip to the password manager.
    l.signedOut();
    away(l, const Duration(seconds: 30));
    expect(l.locked, isTrue);
    l.signedIn();
    expect(l.locked, isFalse);
    // After that the chosen time applies again.
    away(l, Duration.zero);
    expect(l.locked, isTrue);
  });

  test(
    'a sign-in finished in the background counts from then (#397)',
    () async {
      for (final seconds in [0, 60, 300]) {
        final l = await lock(delaySeconds: seconds);
        l.signedOut();
        // Single sign-on in the browser: Famio polls and signs in meanwhile.
        l.didChangeAppLifecycleState(AppLifecycleState.inactive);
        l.didChangeAppLifecycleState(AppLifecycleState.hidden);
        l.didChangeAppLifecycleState(AppLifecycleState.paused);
        now = now.add(const Duration(seconds: 20));
        l.signedIn();
        expect(l.locked, isFalse);
        // Back soon after: no second question, also with "at once".
        now = now.add(const Duration(seconds: 10));
        back(l);
        expect(l.locked, isFalse, reason: 'back after 10 s ($seconds s)');

        // Three hours more in the browser after signing in: locked.
        l.signedOut();
        away(l, const Duration(seconds: 5));
        l.didChangeAppLifecycleState(AppLifecycleState.inactive);
        l.didChangeAppLifecycleState(AppLifecycleState.hidden);
        l.didChangeAppLifecycleState(AppLifecycleState.paused);
        l.signedIn();
        now = now.add(const Duration(hours: 3));
        back(l);
        expect(l.locked, isTrue, reason: 'back after 3 h ($seconds s)');
      }
    },
  );

  test('the system dialog itself does not lock again', () async {
    final l = await lock();
    device.during = () {
      l.didChangeAppLifecycleState(AppLifecycleState.inactive);
      now = now.add(const Duration(minutes: 5));
      l.didChangeAppLifecycleState(AppLifecycleState.resumed);
    };
    expect(await l.unlock(), isTrue);
    expect(l.locked, isFalse);
  });

  test('a failed attempt stays locked and offers a way out', () async {
    final l = await lock();
    device.works = false;
    expect(await l.unlock(), isFalse);
    expect(l.locked, isTrue);
    expect(l.failed, isTrue);
    l.signedOut();
    expect(l.locked, isFalse);
  });

  test('switching needs the device, and a device that can', () async {
    final l = await lock(enabled: false);
    device.works = false;
    expect(await l.setEnabled(true), isFalse);
    expect(l.enabled, isFalse);
    device.works = true;
    expect(await l.setEnabled(true), isTrue);
    expect(l.enabled, isTrue);
    // No sudden lock right after switching it on.
    expect(l.locked, isFalse);

    final none = await lock(enabled: false);
    device.exists = false;
    final other = AppLock(
      await SharedPreferences.getInstance(),
      device: device,
    );
    addTearDown(other.dispose);
    expect(await other.setEnabled(true), isFalse);
    expect(none.enabled, isFalse);
  });

  test('setting the clock back does not keep it open (#734)', () async {
    final l = await lock(delaySeconds: 300);
    expect(await l.unlock(), isTrue);
    away(l, const Duration(hours: -2));
    expect(l.locked, isTrue);
  });

  test('the running clock counts, not the time of day (#734)', () async {
    now = DateTime(2026, 11, 5, 12);
    Duration? running = const Duration(days: 3);
    SharedPreferences.setMockInitialValues({
      'appLock.enabled': true,
      'appLock.delay': 300,
    });
    final l = AppLock(
      await SharedPreferences.getInstance(),
      device: _Device(),
      now: () => now,
      uptime: () => running,
      platform: TargetPlatform.android,
    );
    addTearDown(l.dispose);
    Future<bool> lockedAfter(Duration day, Duration? Function() clock) async {
      await l.unlock();
      l.didChangeAppLifecycleState(AppLifecycleState.paused);
      now = now.add(day);
      running = clock();
      l.didChangeAppLifecycleState(AppLifecycleState.resumed);
      return l.locked;
    }

    // Six minutes away, the time of day set back by two hours.
    expect(
      await lockedAfter(
        const Duration(hours: -2),
        () => running! + const Duration(minutes: 6),
      ),
      isTrue,
    );
    // Ten seconds away, over a change to summer time.
    expect(
      await lockedAfter(
        const Duration(hours: 1),
        () => running! + const Duration(seconds: 10),
      ),
      isFalse,
    );
    // The device was started anew.
    expect(
      await lockedAfter(
        const Duration(seconds: 10),
        () => const Duration(minutes: 1),
      ),
      isTrue,
    );
    // No running clock any more: the time of day decides.
    expect(await lockedAfter(const Duration(minutes: 6), () => null), isTrue);
  });

  test('the device tells how long it has been running', () async {
    final before = deviceUptime();
    if (Platform.isWindows) return expect(before, isNull);
    expect(before, greaterThan(Duration.zero));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    final later = deviceUptime()! - before!;
    expect(later, greaterThanOrEqualTo(const Duration(milliseconds: 19)));
    expect(later, lessThan(const Duration(seconds: 20)));
  });

  test('only the iPhone covers itself in the background', () async {
    final phone = await lock(platform: TargetPlatform.iOS);
    phone.didChangeAppLifecycleState(AppLifecycleState.inactive);
    expect(phone.covered, isTrue);
    phone.didChangeAppLifecycleState(AppLifecycleState.resumed);
    expect(phone.covered, isFalse);

    final android = await lock();
    android.didChangeAppLifecycleState(AppLifecycleState.inactive);
    expect(android.covered, isFalse);
  });

  testWidgets(
    'settings: the time is chosen in a dialog, also with large text',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      final l = (await tester.runAsync(lock))!;
      await tester.pumpWidget(
        MaterialApp(
          theme: famioTheme(Brightness.light),
          home: Scaffold(
            body: ListenableBuilder(
              listenable: l,
              builder: (_, _) =>
                  ListView(children: [AppLockDelayTile(lock: l)]),
            ),
          ),
        ),
      );
      expect(find.text('Nach 1 Minute'), findsOneWidget);
      await tester.tap(find.text('Sperren'));
      await tester.pumpAndSettle();
      for (final text in [
        'Sofort',
        'Nach 1 Minute',
        'Nach 5 Minuten',
        'Nach 15 Minuten',
      ]) {
        expect(
          find.descendant(
            of: find.byType(SimpleDialog),
            matching: find.text(text),
          ),
          findsOneWidget,
        );
      }
      await tester.tap(find.text('Sofort'));
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();
      expect(find.byType(SimpleDialog), findsNothing);
      expect(l.delay, Duration.zero);
      expect(
        find.text(
          'Sofort\nKamera, Dateiauswahl und Scanner: nach einer Minute',
        ),
        findsOneWidget,
      );
    },
  );

  group('the gate', () {
    Widget gate(
      AppLock l, {
      bool active = true,
      VoidCallback? signOut,
      Future<void> Function(Future<bool> Function(int unsent) proceed)? asking,
      Future<bool> Function()? sharing,
      Future<String?> Function(String code)? endSharing,
    }) => MaterialApp(
      builder: (_, child) => AppLockGate(
        lock: l,
        active: active,
        onSignOut: asking ?? (_) async => signOut?.call(),
        sharingNeedsCode: sharing,
        endSharing: endSharing,
        child: child!,
      ),
      home: const Text('Medikamente'),
    );

    testWidgets('hides everything and asks once by itself', (tester) async {
      final l = await tester.runAsync(lock);
      device.works = false;
      await tester.pumpWidget(gate(l!));
      await tester.pumpAndSettle();
      expect(device.asked, 1);
      expect(find.text('Famio ist gesperrt'), findsOneWidget);
      expect(find.text('Medikamente').hitTestable(), findsNothing);
      expect(tester.getSemantics(find.text('Famio ist gesperrt')), isNotNull);
    });

    testWidgets('opens after unlocking, the page is still there', (
      tester,
    ) async {
      final l = await tester.runAsync(lock);
      await tester.pumpWidget(gate(l!));
      await tester.pumpAndSettle();
      expect(l.locked, isFalse);
      expect(find.text('Famio ist gesperrt'), findsNothing);
      expect(find.text('Medikamente').hitTestable(), findsOneWidget);
    });

    testWidgets('asks again when it locks again', (tester) async {
      final l = await tester.runAsync(lock);
      await tester.pumpWidget(gate(l!));
      await tester.pumpAndSettle();
      expect(device.asked, 1);
      away(l, AppLock.defaultDelay);
      await tester.pumpAndSettle();
      expect(device.asked, 2);
      expect(l.locked, isFalse);
    });

    testWidgets('signing out is offered after a failed attempt', (
      tester,
    ) async {
      final l = await tester.runAsync(lock);
      device.works = false;
      var out = false;
      await tester.pumpWidget(gate(l!, signOut: () => out = true));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Abmelden'));
      expect(out, isTrue);
    });

    testWidgets('signing out there shows that it is busy (#498)', (
      tester,
    ) async {
      final l = await tester.runAsync(lock);
      device.works = false;
      // Offline: the last sync waits for its time-out.
      final done = Completer<void>();
      var calls = 0;
      await tester.pumpWidget(
        gate(
          l!,
          asking: (_) {
            calls++;
            return done.future;
          },
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Abmelden'));
      await tester.pump();
      expect(find.text('Abmelden …'), findsOneWidget);
      await tester.tap(find.text('Abmelden …'));
      await tester.pump();
      expect(calls, 1);
      done.complete();
      await tester.pumpAndSettle();
      expect(find.text('Abmelden'), findsOneWidget);
    });

    testWidgets('signing out there asks about changes it would lose (#337)', (
      tester,
    ) async {
      final l = await tester.runAsync(lock);
      device.works = false;
      final answers = <bool>[];
      await tester.pumpWidget(
        gate(l!, asking: (proceed) async => answers.add(await proceed(2))),
      );
      await tester.pumpAndSettle();
      // No page or dialog shows above the lock: it asks right there.
      await tester.tap(find.text('Abmelden'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('2 Änderungen sind noch nicht auf dem Server'),
        findsOneWidget,
      );
      await tester.tap(find.text('Abbrechen'));
      await tester.pumpAndSettle();
      expect(answers, [false]);
      expect(find.textContaining('noch nicht auf dem Server'), findsNothing);

      await tester.tap(find.text('Abmelden'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Trotzdem abmelden'));
      await tester.pumpAndSettle();
      expect(answers, [false, true]);
    });

    testWidgets('sharing its location, the phone signs out there only with '
        'the parents code (#337)', (tester) async {
      final l = await tester.runAsync(lock);
      device.works = false;
      final answers = <bool>[];
      final codes = <String>[];
      await tester.pumpWidget(
        gate(
          l!,
          asking: (proceed) async => answers.add(await proceed(0)),
          sharing: () async => true,
          endSharing: (code) async {
            codes.add(code);
            return code == '2468' ? null : 'Der Eltern-Code stimmt nicht';
          },
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Abmelden'));
      await tester.pumpAndSettle();
      // Right there, as no dialog shows above the lock.
      expect(find.text('Standortfreigabe beenden'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '1');
      await tester.ensureVisible(find.text('Beenden'));
      await tester.tap(find.text('Beenden'));
      await tester.pumpAndSettle();
      expect(find.text('Der Eltern-Code stimmt nicht'), findsOneWidget);
      expect(answers, isEmpty, reason: 'still signed in');
      await tester.enterText(find.byType(TextField), '2468');
      await tester.ensureVisible(find.text('Beenden'));
      await tester.tap(find.text('Beenden'));
      await tester.pumpAndSettle();
      expect(codes, ['1', '2468']);
      expect(answers, [true]);
      expect(find.text('Standortfreigabe beenden'), findsNothing);
    });

    testWidgets('without the parents code it stays signed in (#337)', (
      tester,
    ) async {
      final l = await tester.runAsync(lock);
      device.works = false;
      final answers = <bool>[];
      await tester.pumpWidget(
        gate(
          l!,
          asking: (proceed) async => answers.add(await proceed(1)),
          sharing: () async => true,
          endSharing: (_) async => fail('no code was entered'),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Abmelden'));
      await tester.pumpAndSettle();
      // First the change it would lose, then the code.
      await tester.tap(find.text('Trotzdem abmelden'));
      await tester.pumpAndSettle();
      expect(find.text('Standortfreigabe beenden'), findsOneWidget);
      await tester.ensureVisible(find.text('Abbrechen'));
      await tester.tap(find.text('Abbrechen'));
      await tester.pumpAndSettle();
      expect(answers, [false]);
      expect(find.text('Abmelden'), findsOneWidget);
    });

    /// Locked, "Abmelden" tapped: the parents' code field shows.
    Future<List<bool>> askCode(
      WidgetTester tester,
      Future<String?> Function(String code) endSharing,
    ) async {
      final l = await tester.runAsync(lock);
      device.works = false;
      final answers = <bool>[];
      await tester.pumpWidget(
        gate(
          l!,
          asking: (proceed) async => answers.add(await proceed(0)),
          sharing: () async => true,
          endSharing: endSharing,
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Abmelden'));
      await tester.pumpAndSettle();
      expect(find.text('Standortfreigabe beenden'), findsOneWidget);
      return answers;
    }

    Future<void> end(WidgetTester tester, String code) async {
      await tester.enterText(find.byType(TextField), code);
      await tester.ensureVisible(find.text('Beenden'));
      await tester.tap(find.text('Beenden'));
    }

    testWidgets('no unlocking while the code is checked (#337)', (
      tester,
    ) async {
      final check = Completer<String?>();
      final answers = await askCode(tester, (_) => check.future);
      await end(tester, '2468');
      await tester.pump();
      final unlock = find.widgetWithText(FilledButton, 'Entsperren');
      expect(tester.widget<FilledButton>(unlock).onPressed, isNull);
      check.complete(null);
      await tester.pumpAndSettle();
      expect(answers, [true]);
      expect(tester.widget<FilledButton>(unlock).onPressed, isNotNull);
    });

    testWidgets('unlocked all the same while the code is checked: the late '
        'answer changes nothing (#337)', (tester) async {
      final check = Completer<String?>();
      final answers = await askCode(tester, (_) => check.future);
      await end(tester, '2468');
      await tester.pump();
      // The system's unlock, from wherever: the screen goes.
      device.works = true;
      final lock = tester.widget<AppLockGate>(find.byType(AppLockGate)).lock;
      await lock.unlock();
      await tester.pumpAndSettle();
      expect(find.text('Famio ist gesperrt'), findsNothing);
      expect(answers, [false], reason: 'unlocking stays signed in');
      check.complete(null);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(answers, [false]);
    });

    testWidgets('the code field has the focus and stays above the keyboard '
        '(#337)', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await askCode(tester, (_) async => 'Der Eltern-Code stimmt nicht');
      final editable = tester.widget<EditableText>(find.byType(EditableText));
      expect(editable.focusNode.hasFocus, isTrue);

      await tester.enterText(find.byType(TextField), '1');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(find.text('Der Eltern-Code stimmt nicht'), findsOneWidget);

      // The keyboard takes the lower 336 of 844 pixels.
      tester.view.viewInsets = const FakeViewPadding(bottom: 336);
      await tester.pumpAndSettle();
      for (final shown in [
        find.byType(TextField),
        find.text('Der Eltern-Code stimmt nicht'),
        find.text('Beenden'),
      ]) {
        final rect = tester.getRect(shown);
        expect(rect.top, greaterThanOrEqualTo(0), reason: '$shown');
        expect(rect.bottom, lessThanOrEqualTo(844 - 336), reason: '$shown');
      }
    });

    testWidgets('the phone failing to stop sharing says so (#337)', (
      tester,
    ) async {
      final answers = await askCode(
        tester,
        (_) async => throw PlatformException(code: 'error'),
      );
      await end(tester, '2468');
      await tester.pumpAndSettle();
      expect(
        find.text(
          'Die Standortfreigabe ließ sich auf diesem Handy nicht beenden. '
          'Bitte noch einmal versuchen.',
        ),
        findsOneWidget,
      );
      expect(answers, isEmpty, reason: 'still signed in');
      expect(find.text('Standortfreigabe beenden'), findsOneWidget);
    });

    testWidgets('nothing that would be lost: it signs out without asking', (
      tester,
    ) async {
      final l = await tester.runAsync(lock);
      device.works = false;
      final answers = <bool>[];
      await tester.pumpWidget(
        gate(l!, asking: (proceed) async => answers.add(await proceed(0))),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Abmelden'));
      await tester.pumpAndSettle();
      expect(answers, [true]);
      expect(find.text('Trotzdem abmelden'), findsNothing);
    });

    testWidgets('nobody signed in: nothing to hide', (tester) async {
      final l = await tester.runAsync(lock);
      await tester.pumpWidget(gate(l!, active: false));
      await tester.pumpAndSettle();
      expect(device.asked, 0);
      expect(find.text('Medikamente').hitTestable(), findsOneWidget);
    });
  });

  test(
    'the iPhone cover hears whether Famio came back locked (#512)',
    () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      const channel = MethodChannel('famio/privacy');
      final calls = <MethodCall>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final l = await lock(platform: TargetPlatform.iOS, delaySeconds: 60);
      await Future<void>.delayed(Duration.zero);
      expect(calls.first.method, 'setSecure');
      expect(calls.first.arguments, isTrue);
      await l.unlock();
      calls.clear();
      // Back after a moment: not locked, the cover goes.
      back(l);
      await Future<void>.delayed(Duration.zero);
      expect(calls.single.method, 'resumed');
      expect(calls.single.arguments, {'locked': false});
      calls.clear();
      // Back after the delay: locked, what iOS shows over Famio closes.
      l.didChangeAppLifecycleState(AppLifecycleState.hidden);
      now = now.add(const Duration(minutes: 2));
      l.didChangeAppLifecycleState(AppLifecycleState.inactive);
      l.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await Future<void>.delayed(Duration.zero);
      expect(calls.single.arguments, {'locked': true});
    },
  );

  test('a preview over Flutter is no time away on the iPhone (#512)', () async {
    final l = await lock(platform: TargetPlatform.iOS, delaySeconds: 0);
    await l.unlock();
    await AppLock.previewing(() async {
      // iOS's preview takes Flutter's view away and gives it back.
      l.didChangeAppLifecycleState(AppLifecycleState.inactive);
      l.didChangeAppLifecycleState(AppLifecycleState.paused);
      now = now.add(const Duration(minutes: 5));
    });
    l.didChangeAppLifecycleState(AppLifecycleState.inactive);
    l.didChangeAppLifecycleState(AppLifecycleState.resumed);
    expect(l.locked, isFalse);
  });

  test(
    'back with a preview up, the iPhone cover asks the lock (#512)',
    () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const codec = StandardMethodCodec();
      messenger.setMockMethodCallHandler(
        const MethodChannel('famio/privacy'),
        (call) async => null,
      );
      addTearDown(
        () => messenger.setMockMethodCallHandler(
          const MethodChannel('famio/privacy'),
          null,
        ),
      );
      Future<Object?> cameBack(int ms) async {
        final answer = await messenger.handlePlatformMessage(
          'famio/privacy',
          codec.encodeMethodCall(MethodCall('cameBack', {'awayMs': ms})),
          null,
        );
        return codec.decodeEnvelope(answer!);
      }

      var l = await lock(platform: TargetPlatform.iOS, delaySeconds: 60);
      await l.unlock();
      expect(await cameBack(30000), isFalse);
      expect(l.locked, isFalse);
      expect(await cameBack(90000), isTrue);
      expect(l.locked, isTrue);

      l = await lock(platform: TargetPlatform.iOS, delaySeconds: 0);
      await l.unlock();
      expect(await cameBack(1), isTrue);

      l = await lock(enabled: false, platform: TargetPlatform.iOS);
      expect(await cameBack(600000), isFalse);
      expect(l.locked, isFalse);
    },
  );
}
