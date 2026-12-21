import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:famio/src/app.dart';
import 'package:famio/src/app_state.dart';
import 'package:famio/src/data/family_data.dart';
import 'package:famio/src/platform/live_activities.dart';
import 'package:famio/src/push/own_push.dart';
import 'package:famio/src/screens/cooking_mode.dart';
import 'package:famio/src/security/app_lock.dart';
import 'package:famio/src/sos/sos_controller.dart';
import 'package:famio/src/design/palette.dart';
import 'package:famio_client/famio_client.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _members =
    '[{"id":"m1","username":"mama","displayName":"Mama","isAdmin":true},'
    '{"id":"m2","username":"papa","displayName":"Papa"}]';

/// The phone's side of `famio/live`: what it shows, what was asked.
class _Phone {
  final calls = <MethodCall>[];
  final shown = <String, Map<Object?, Object?>>{};

  /// iOS refuses to start one while Famio is in the background.
  var starts = true;

  /// What the phone says of them: `on`, `off` or `unsupported`.
  var status = 'on';

  Future<Object?> handle(MethodCall call) async {
    calls.add(call);
    final args = call.arguments as Map?;
    final id = args?['id'] as String?;
    switch (call.method) {
      case 'supported':
        return true;
      case 'status':
        return status;
      case 'active':
        return shown.keys.toList();
      case 'start':
        if (!starts) return false;
        shown[id!] = args!;
        return true;
      case 'update':
        if (!shown.containsKey(id)) return false;
        shown[id!] = args!;
        return true;
      case 'end':
        shown.remove(id);
        return true;
      case 'endAll':
        shown.clear();
        return true;
    }
    return null;
  }

  Iterable<MethodCall> named(String method) =>
      calls.where((c) => c.method == method);
}

/// The device's unlock, always its owner.
class _Unlock implements DeviceUnlock {
  @override
  Future<bool> get available async => true;

  @override
  Future<bool> unlock(String reason) async => true;
}

/// What runs right now on the lock screen (#629): Live Activities on
/// iPhones, Live Updates on Android.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => initializeDateFormatting('de'));

  late _Phone phone;
  late SharedPreferences prefs;
  late List<SyncRecord> fromServer;
  final engines = <SyncEngine>[];

  setUp(() async {
    phone = _Phone();
    fromServer = [];
    // Names switched on, as the tests of what they say want them; off by
    // default (see below).
    SharedPreferences.setMockInitialValues({LiveActivities.namesKey: true});
    prefs = await SharedPreferences.getInstance();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(LiveActivities.channel, phone.handle);
    LiveActivities.debugSupported = true;
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(LiveActivities.channel, null);
    LiveActivities.debugSupported = null;
    LiveActivities.kitchenTimers.value = const [];
    LiveActivities.sos.value = null;
    for (final e in engines) {
      await e.dispose();
    }
    engines.clear();
  });

  /// A family with Lena; the server sends what is in [fromServer].
  SyncEngine family() {
    var rev = 1;
    final engine = SyncEngine(
      store: LocalStore.open(':memory:')..setMeta('members', _members),
      api: FamioApiClient(
        'localhost:1',
        httpClient: MockClient((request) async {
          if (!request.url.path.endsWith('api/sync')) {
            return http.Response('{}', 200);
          }
          final changes = [for (final r in fromServer) r.toJson()];
          fromServer = [];
          return http.Response(
            jsonEncode({
              'rev': ++rev,
              'serverTime': DateTime.now().millisecondsSinceEpoch,
              'changes': changes,
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }),
      ),
      memberId: 'm1',
    );
    engines.add(engine);
    final now = DateTime.now();
    engine.saveChild(
      Child(
        id: 'k1',
        name: 'Lena',
        birthDate: DateTime(now.year - 1, 3, 3),
        guardianIds: const ['m1', 'm2'],
      ),
    );
    return engine;
  }

  ChildLog sleeping({String id = 'l1', String child = 'k1', int minutes = 30}) {
    final start = DateTime.now().subtract(Duration(minutes: minutes));
    return ChildLog(
      id: id,
      childId: child,
      kind: LogKind.sleep,
      // Whole seconds, as the records keep them.
      start: DateTime.fromMillisecondsSinceEpoch(
        start.millisecondsSinceEpoch ~/ 1000 * 1000,
      ),
      by: 'm1',
    );
  }

  LiveActivities live({AppLock? lock, ValueNotifier<Set<String>>? hidden}) =>
      LiveActivities(
        prefs,
        lock: lock ?? AppLock(prefs, device: _Unlock()),
        hidden: hidden,
        debounce: Duration.zero,
      );

  /// No name, no kind: only that something runs.
  void neutral(Map<Object?, Object?> args) {
    for (final value in args.values) {
      if (value is String) {
        expect(value, isNot(contains('Lena')));
        expect(value, isNot(contains('schläft')));
      }
    }
    expect(args['title'], 'Famio');
    expect(args['look'], 'timer');
    expect(args['subtitle'], startsWith('Timer läuft seit '));
  }

  test('a running sleep timer starts one, with its start', () async {
    final engine = family();
    final log = sleeping();
    engine.saveChildLog(log);
    final service = live()..attach(engine);
    await service.settled;
    final start = phone.named('start').single.arguments as Map;
    expect(start['id'], 'log:l1');
    expect(start['look'], 'sleep');
    expect(start['title'], 'Lena schläft');
    expect(start['subtitle'], startsWith('seit '));
    expect(start['start'], log.start.millisecondsSinceEpoch);
    expect(start['end'], isNull);
    expect(
      start['stale'],
      log.start.add(LiveActivities.maxAge).millisecondsSinceEpoch,
    );
    expect(start['link'], const NoticeTarget.child('k1').link);
    expect(start['target'], 'child:k1');
    // The lock screen of Android shows only this.
    expect(start['publicTitle'], 'Famio');
    expect(start['publicText'], startsWith('Timer läuft seit '));
    // Nothing changed: nothing is sent again.
    service.refresh();
    await service.settled;
    expect(phone.named('start'), hasLength(1));
    expect(phone.named('update'), isEmpty);
    await service.detach();
  });

  test('stopped here, it ends', () async {
    final engine = family();
    final log = sleeping();
    engine.saveChildLog(log);
    final service = live()..attach(engine);
    await service.settled;
    expect(phone.shown.keys, ['log:l1']);
    engine.saveChildLog(log.copyWith(end: DateTime.now()));
    await service.settled;
    expect(phone.named('end').single.arguments, {'id': 'log:l1'});
    expect(phone.shown, isEmpty);
    await service.detach();
  });

  test('stopped on another phone, the next sync ends it', () async {
    final engine = family();
    final log = sleeping();
    engine.saveChildLog(log);
    await engine.sync();
    final service = live()..attach(engine);
    await service.settled;
    expect(phone.shown.keys, ['log:l1']);
    // Papa stops the timer on his phone.
    fromServer = [
      SyncRecord(
        collection: Collections.childLogs,
        id: 'l1',
        data: log.copyWith(end: DateTime.now()).toData(),
        updatedAt: DateTime.now().millisecondsSinceEpoch + 60000,
        updatedBy: 'm2',
        rev: 9,
      ),
    ];
    await engine.sync();
    await service.settled;
    expect(engine.childLogs('k1').single.running, isFalse);
    expect(phone.named('end').single.arguments, {'id': 'log:l1'});
    expect(phone.shown, isEmpty);
    await service.detach();
  });

  test('by default no names: the lock screen is for anyone who holds the '
      'phone', () async {
    await prefs.remove(LiveActivities.namesKey);
    final engine = family()..saveChildLog(sleeping());
    final service = live()..attach(engine);
    expect(service.names, isFalse);
    await service.settled;
    neutral(phone.named('start').single.arguments as Map);
    // Switched on: Lena's name.
    await service.setNames(true);
    await service.settled;
    expect(
      (phone.named('update').single.arguments as Map)['title'],
      'Lena schläft',
    );
    // Off again: neutral again.
    await service.setNames(false);
    await service.settled;
    neutral(phone.shown['log:l1']!);
    await service.detach();
  });

  test('a section the server hides ends its timers, also with no change '
      'of the data', () async {
    final hidden = ValueNotifier<Set<String>>(const {});
    final engine = family()..saveChildLog(sleeping());
    final service = live(hidden: hidden)..attach(engine);
    await service.settled;
    expect(phone.shown.keys, ['log:l1']);
    hidden.value = {FamioSection.kids.name};
    await service.settled;
    expect(phone.named('end').single.arguments, {'id': 'log:l1'});
    expect(phone.shown, isEmpty);
    hidden.value = const {};
    await service.settled;
    expect(phone.shown.keys, ['log:l1']);
    await service.detach();
    // Not listened to any more.
    hidden.value = {FamioSection.kids.name};
    await service.settled;
    expect(phone.named('start'), hasLength(2));
  });

  test('available, off in the settings, or none on this device', () async {
    final service = live();
    expect(await service.availability(), LiveAvailability.on);
    phone.status = 'off';
    expect(await service.availability(), LiveAvailability.off);
    phone.status = 'unsupported';
    expect(await service.availability(), LiveAvailability.unsupported);
  });

  test('without "Inhalte anzeigen" it says only that a timer runs', () async {
    await prefs.setBool(OwnPush.detailsKey, false);
    final engine = family()..saveChildLog(sleeping());
    final service = live()..attach(engine);
    await service.settled;
    neutral(phone.named('start').single.arguments as Map);
    await service.detach();
  });

  test('with the app lock it says only that a timer runs', () async {
    final lock = AppLock(prefs, device: _Unlock());
    final engine = family()..saveChildLog(sleeping());
    final service = live(lock: lock)..attach(engine);
    await service.settled;
    expect(
      (phone.named('start').single.arguments as Map)['title'],
      'Lena schläft',
    );
    // The lock switched on: the lock screen no longer names Lena.
    expect(await lock.setEnabled(true), isTrue);
    await service.settled;
    neutral(phone.named('update').single.arguments as Map);
    neutral(phone.shown['log:l1']!);
    await service.detach();
  });

  test('switched off, all end; on again, they come back', () async {
    final engine = family()
      ..saveChildLog(sleeping())
      ..saveChildLog(sleeping(id: 'l2', minutes: 5));
    final service = live()..attach(engine);
    await service.settled;
    expect(phone.shown, hasLength(2));
    await service.setEnabled(false);
    await service.settled;
    expect(phone.named('endAll'), hasLength(1));
    expect(phone.shown, isEmpty);
    // Nothing starts while it is off.
    engine.saveChildLog(sleeping(id: 'l3', minutes: 1));
    await service.settled;
    expect(phone.named('start'), hasLength(2));
    await service.setEnabled(true);
    await service.settled;
    expect(phone.shown.keys, unorderedEquals(['log:l1', 'log:l2', 'log:l3']));
    await service.detach();
  });

  test('swiped away, it stays away while it runs on', () async {
    final engine = family()..saveChildLog(sleeping());
    final service = live()..attach(engine);
    await service.settled;
    phone.shown.clear(); // The user swiped it away.
    engine.saveChildLog(sleeping(id: 'l2', minutes: 2));
    await service.settled;
    expect(phone.shown.keys, ['log:l2']);
    expect(phone.named('start').map((c) => (c.arguments as Map)['id']), [
      'log:l1',
      'log:l2',
    ]);
    await service.detach();
  });

  test('iOS refused while Famio was away: started when it is back', () async {
    final engine = family()..saveChildLog(sleeping());
    phone.starts = false;
    final service = live()..attach(engine);
    await service.settled;
    expect(phone.shown, isEmpty);
    phone.starts = true;
    TestWidgetsFlutterBinding.instance
      ..handleAppLifecycleStateChanged(AppLifecycleState.hidden)
      ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
      ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await service.settled;
    expect(phone.shown.keys, ['log:l1']);
    await service.detach();
  });

  test(
    'an old one of an earlier run ends, a forgotten timer shows not',
    () async {
      phone.shown['log:gone'] = const {'id': 'log:gone'};
      final engine = family()
        ..saveChildLog(sleeping(minutes: 13 * 60)); // Nobody stopped it.
      final service = live()..attach(engine);
      await service.settled;
      expect(phone.named('end').single.arguments, {'id': 'log:gone'});
      expect(phone.named('start'), isEmpty);
      expect(phone.shown, isEmpty);
      await service.detach();
    },
  );

  test('a kitchen timer counts down to its end', () async {
    final engine = family();
    final service = live()..attach(engine);
    await service.settled;
    final start = DateTime.now();
    final end = start.add(const Duration(minutes: 10));
    LiveActivities.kitchenTimers.value = [
      KitchenTimerLive(
        slot: 0,
        recipe: 'Pfannkuchen',
        step: 'Schritt 2 von 4',
        start: start,
        end: end,
      ),
    ];
    await service.settled;
    final args = phone.named('start').single.arguments as Map;
    expect(args['id'], 'cook:0');
    expect(args['title'], 'Pfannkuchen');
    expect(args['end'], end.millisecondsSinceEpoch);
    expect(args['stale'], end.millisecondsSinceEpoch);
    LiveActivities.kitchenTimers.value = const [];
    await service.settled;
    expect(phone.shown, isEmpty);
    await service.detach();
  });

  test('the own emergency alarm, until it is over', () async {
    final engine = family();
    final service = live()..attach(engine);
    await service.settled;
    final since = DateTime.now();
    LiveActivities.sos.value = SosLive(alertId: 'a1', since: since);
    await service.settled;
    var args = phone.shown['sos']!;
    expect(args['title'], 'SOS-Alarm läuft');
    expect(args['link'], const NoticeTarget.sos('a1').link);
    // Papa is on his way.
    engine.put(Collections.sosAlerts, 'a1', {
      ...SosAlert(
        id: 'a1',
        memberId: 'm1',
        startedAt: since,
        state: SosState.coming,
        comingBy: 'm2',
      ).toData(),
    });
    await service.settled;
    args = phone.shown['sos']!;
    expect(args['subtitle'], 'Papa kommt');
    // Ended on another phone.
    engine.put(Collections.sosAlerts, 'a1', {
      ...SosAlert(
        id: 'a1',
        memberId: 'm1',
        startedAt: since,
        state: SosState.resolved,
      ).toData(),
    });
    await service.settled;
    expect(phone.shown, isEmpty);
    await service.detach();
  });

  test('the alarm of the phone that pressed the button', () async {
    final channel = const MethodChannel('famio/sos');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async => null);
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );
    final engine = SyncEngine(
      store: LocalStore.open(':memory:')..setMeta('members', _members),
      api: FamioApiClient(
        'localhost:1',
        httpClient: MockClient(
          (request) async => http.Response(
            request.url.path.endsWith('api/sos') ? '{"id":"a7"}' : '{}',
            200,
            headers: {'content-type': 'application/json'},
          ),
        ),
      ),
      memberId: 'm1',
    );
    engines.add(engine);
    final sos = SosController(engine);
    await sos.trigger(call: false);
    expect(LiveActivities.sos.value?.alertId, 'a7');
    sos.stop();
    expect(LiveActivities.sos.value, isNull);
    sos.dispose();
  });

  testWidgets('the cooking mode tells its kitchen timers', (tester) async {
    tester.view.physicalSize = const Size(1000, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({
      'tour.offered': true,
      'tips.off': true,
    });
    FlutterSecureStorage.setMockInitialValues({});
    final state = AppState();
    await state.init();
    final engine = SyncEngine(
      store: LocalStore.open(':memory:')..setMeta('members', _members),
      api: FamioApiClient(
        'localhost:1',
        httpClient: MockClient((_) async => http.Response('{}', 200)),
      ),
      memberId: 'm1',
    );
    state
      ..me = engine.members.first
      ..engine = engine;
    await tester.pumpWidget(FamioApp(state: state));
    await tester.pumpAndSettle();
    const recipe = Recipe(
      id: 'r',
      title: 'Pfannkuchen',
      servings: 2,
      ingredients: [Ingredient(name: 'Mehl', amount: 200, unit: 'g')],
      steps: 'Teig 10 Minuten ruhen lassen.\nBacken.',
    );
    final context = tester.element(find.byType(Scaffold).first);
    unawaited(
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => const CookingModeScreen(recipe: recipe, servings: 2),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Weiter'));
    await tester.pumpAndSettle();
    expect(LiveActivities.kitchenTimers.value, isEmpty);
    await tester.tap(find.textContaining('Timer 10'));
    await tester.pump(const Duration(milliseconds: 500));
    final timer = LiveActivities.kitchenTimers.value.single;
    expect(timer.recipe, 'Pfannkuchen');
    expect(timer.step, 'Schritt 1 von 2');
    expect(timer.end.difference(timer.start), const Duration(minutes: 10));
    // Stopped by hand: gone.
    await tester.tap(find.byTooltip('Timer beenden'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(LiveActivities.kitchenTimers.value, isEmpty);
    // Leaving the cooking mode with one running: gone too.
    await tester.tap(find.textContaining('Timer 10'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(LiveActivities.kitchenTimers.value, hasLength(1));
    Navigator.of(tester.element(find.byType(CookingModeScreen))).pop();
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.byType(CookingModeScreen), findsNothing);
    expect(LiveActivities.kitchenTimers.value, isEmpty);
    await engine.dispose();
  });

  testWidgets('switched off under "Dieses Gerät"', (tester) async {
    tester.view.physicalSize = const Size(1000, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({
      'tour.offered': true,
      'tips.off': true,
    });
    FlutterSecureStorage.setMockInitialValues({});
    final state = AppState();
    await state.init();
    final engine = SyncEngine(
      store: LocalStore.open(':memory:')..setMeta('members', _members),
      api: FamioApiClient(
        'localhost:1',
        httpClient: MockClient((_) async => http.Response('{}', 200)),
      ),
      memberId: 'm1',
    );
    state
      ..me = engine.members.first
      ..engine = engine;
    await tester.pumpWidget(FamioApp(state: state));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Einstellungen').first);
    await tester.pumpAndSettle();
    final tile = find.widgetWithText(SwitchListTile, 'Live-Updates');
    await tester.scrollUntilVisible(
      tile,
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(tile).value, isTrue);
    expect(find.textContaining('Inhalte anzeigen'), findsWidgets);
    await tester.tap(tile);
    await tester.pumpAndSettle();
    expect(state.live.enabled, isFalse);
    expect(tester.widget<SwitchListTile>(tile).value, isFalse);
    await engine.dispose();
  });

  Future<AppState> settings(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1000, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({
      'tour.offered': true,
      'tips.off': true,
    });
    FlutterSecureStorage.setMockInitialValues({});
    final state = AppState();
    await state.init();
    final engine = SyncEngine(
      store: LocalStore.open(':memory:')..setMeta('members', _members),
      api: FamioApiClient(
        'localhost:1',
        httpClient: MockClient((_) async => http.Response('{}', 200)),
      ),
      memberId: 'm1',
    );
    addTearDown(engine.dispose);
    state
      ..me = engine.members.first
      ..engine = engine;
    await tester.pumpWidget(FamioApp(state: state));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Einstellungen').first);
    await tester.pumpAndSettle();
    return state;
  }

  testWidgets('names on the lock screen: off until switched on, beside '
      'the switch for them', (tester) async {
    final state = await settings(tester);
    final names = find.widgetWithText(
      SwitchListTile,
      'Namen auf dem Sperrbildschirm',
    );
    await tester.scrollUntilVisible(
      names,
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(names).value, isFalse);
    expect(state.live.details, isFalse);
    await tester.tap(names);
    await tester.pumpAndSettle();
    expect(state.live.names, isTrue);
    expect(state.live.details, isTrue);
    // Live updates off: nothing to name.
    await tester.tap(find.widgetWithText(SwitchListTile, 'Live-Updates'));
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(names).onChanged, isNull);
  });

  testWidgets('an iPhone before iOS 16.2 says it has none', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    phone.status = 'unsupported';
    await settings(tester);
    final tile = find.widgetWithText(SwitchListTile, 'Live-Aktivitäten');
    await tester.scrollUntilVisible(
      tile,
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('nicht verfügbar'), findsOneWidget);
    expect(find.textContaining('ausgeschaltet'), findsNothing);
    expect(tester.widget<SwitchListTile>(tile).onChanged, isNull);
    expect(
      find.widgetWithText(SwitchListTile, 'Namen auf dem Sperrbildschirm'),
      findsNothing,
    );
    // Switched off in the iPhone's settings: it says so instead.
    phone.status = 'off';
    await tester.pumpWidget(const SizedBox());
    await settings(tester);
    await tester.scrollUntilVisible(
      tile,
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('ausgeschaltet'), findsOneWidget);
    expect(find.textContaining('nicht verfügbar'), findsNothing);
    debugDefaultTargetPlatformOverride = null;
  });

  test('signing out ends them all', () async {
    final dir = Directory.systemTemp.createTempSync('famio_live_');
    addTearDown(() => dir.deleteSync(recursive: true));
    AppState.debugSupportDir = dir.path;
    addTearDown(() => AppState.debugSupportDir = null);
    FlutterSecureStorage.setMockInitialValues({});
    final state = AppState();
    await state.init();
    final engine = family()..saveChildLog(sleeping());
    // Signing out disposes it.
    engines.remove(engine);
    state
      ..me = engine.members.first
      ..engine = engine;
    state.live.attach(engine);
    await state.live.settled;
    expect(phone.shown, hasLength(1));
    await state.signOut(notice: 'Von einem anderen Gerät abgemeldet');
    await state.live.settled;
    expect(phone.named('endAll'), hasLength(1));
    expect(phone.shown, isEmpty);
    // Nothing comes back afterwards.
    state.live.refresh();
    await state.live.settled;
    expect(phone.shown, isEmpty);
  });

  test('nothing on computers and in browsers', () async {
    LiveActivities.debugSupported = false;
    final engine = family()..saveChildLog(sleeping());
    final service = live()..attach(engine);
    await service.settled;
    LiveActivities.kitchenTimers.value = [
      KitchenTimerLive(
        slot: 0,
        recipe: 'Pfannkuchen',
        step: 'Schritt 1 von 2',
        start: DateTime.now(),
        end: DateTime.now().add(const Duration(minutes: 1)),
      ),
    ];
    await service.settled;
    expect(await service.availability(), LiveAvailability.unsupported);
    await service.detach();
    expect(phone.calls, isEmpty);
  });
}
