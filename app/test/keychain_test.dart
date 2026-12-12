import 'dart:async';
import 'dart:convert';

import 'package:famio/src/app.dart';
import 'package:famio/src/app_state.dart';
import 'package:famio/src/environment.dart';
import 'package:famio/src/secure_vault.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The login keychain and the data protection keychain of a Mac, behind
/// the plugin's channel (#637).
class _Mac {
  final login = <String, String>{};
  final dataProtection = <String, String>{};

  /// macOS asks for the login keychain and the user declines.
  bool declineLogin = false;

  /// What the declined read returns (errSecAuthFailed by default).
  int declineStatus = -25293;

  /// A build without the app's access group.
  bool noAccessGroup = false;

  /// Reads of entries (not the probe) in the login keychain.
  var loginReads = 0;

  /// The login keychain refuses even the probe (locked after a new
  /// password, "Abbrechen" in macOS's question), with this status (#640).
  int? refuseProbe;

  /// Writes of the probe, each a question to the person when refused.
  var probeWrites = 0;

  /// No keystore answers at all (a keyring that is not running).
  bool unavailable = false;

  static PlatformException _error(int status) => PlatformException(
    code: 'Unexpected security result code',
    message: 'status $status',
    details: status,
  );

  Future<Object?> handle(MethodCall call) async {
    final args = (call.arguments as Map).cast<String, Object?>();
    final options = (args['options'] as Map).cast<String, String>();
    final dp = options['usesDataProtectionKeychain'] == 'true';
    if (unavailable) throw PlatformException(code: 'not running');
    if (dp && noAccessGroup) throw _error(-34018);
    if (call.method == 'write' && args['key'] == '_probe') {
      probeWrites++;
      if (!dp && refuseProbe != null) throw _error(refuseProbe!);
    }
    final items = dp ? dataProtection : login;
    final key = args['key'] as String?;
    switch (call.method) {
      case 'read':
        if (!dp && !key!.startsWith('_')) {
          loginReads++;
          if (declineLogin) throw _error(declineStatus);
        }
        return items[key];
      case 'write':
        items[key!] = args['value']! as String;
        return null;
      case 'delete':
        items.remove(key);
        return null;
      case 'containsKey':
        return items.containsKey(key);
      case 'readAll':
        return Map<String, String>.of(items);
      case 'deleteAll':
        items.clear();
        return null;
    }
    return null;
  }
}

const _channel = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => initializeDateFormatting('de'));

  late _Mac mac;
  late SharedPreferences prefs;

  setUp(() async {
    mac = _Mac();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, mac.handle);
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    AppEnv.debugStoreBuild = null;
  });

  /// The App Store build on a Mac.
  void macStore() {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    AppEnv.debugStoreBuild = true;
  }

  // A family moving from TestFlight to the App Store (or updating 2.0.70)
  // keeps its sign-in and the key of the local data; afterwards macOS never
  // asks for the login keychain again.
  test('the store build moves its entry into the data protection keychain '
      '(#637)', () async {
    macStore();
    expect(SecureVault.usesDataProtection, isTrue);
    mac.login['famio-appstore'] = jsonEncode({
      'token': 't1',
      'deviceKey': 'k1',
    });

    final vault = await SecureVault.open(prefs);
    expect(vault.dataProtection, isTrue);
    expect(await vault.read('token'), 't1');
    expect(await vault.deviceKey(), 'k1');
    expect(vault.deviceKeyCreated, isFalse);
    expect(mac.login, isEmpty);
    expect(jsonDecode(mac.dataProtection['famio-appstore']!), {
      'token': 't1',
      'deviceKey': 'k1',
    });
    expect(mac.loginReads, 1);

    await vault.write('certPin', 'p1');
    final again = await SecureVault.open(prefs);
    expect(await again.read('certPin'), 'p1');
    expect(mac.loginReads, 1);
  });

  // "Nicht erlauben" used to start the question again every five seconds,
  // with an empty window behind it.
  test('a declined question waits for the user, nothing lost', () async {
    macStore();
    final old = jsonEncode({'token': 't1', 'deviceKey': 'k1'});
    mac
      ..login['famio-appstore'] = old
      ..declineLogin = true;

    await expectLater(
      SecureVault.open(prefs).timeout(const Duration(seconds: 2)),
      throwsA(isA<KeychainAccessDenied>()),
    );
    expect(mac.loginReads, 1);
    expect(mac.dataProtection.keys, isNot(contains('famio-appstore')));
    expect(mac.login['famio-appstore'], old);

    mac.declineLogin = false;
    final vault = await SecureVault.open(prefs);
    expect(await vault.read('token'), 't1');
    expect(await vault.deviceKey(), 'k1');
  });

  test('a new installation asks the login keychain only once', () async {
    macStore();
    final vault = await SecureVault.open(prefs);
    final key = await vault.deviceKey();
    expect(vault.deviceKeyCreated, isTrue);
    expect(mac.loginReads, 1);
    expect(mac.login, isEmpty);

    final again = await SecureVault.open(prefs);
    expect(await again.deviceKey(), key);
    expect(mac.loginReads, 1);
  });

  test(
    'a store build without its access group keeps the login keychain',
    () async {
      macStore();
      mac
        ..noAccessGroup = true
        ..login['famio-appstore'] = jsonEncode({'token': 't1'});

      final vault = await SecureVault.open(prefs);
      expect(vault.dataProtection, isFalse);
      expect(await vault.read('token'), 't1');
      expect(mac.login.keys, contains('famio-appstore'));
    },
  );

  // The Famio from the release page is signed ad hoc: after an update macOS
  // asks again, and a refusal must not loop either.
  test('the release page build stays in the login keychain and waits after '
      'a refusal', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    expect(SecureVault.usesDataProtection, isFalse);
    mac
      ..login['famio'] = jsonEncode({'token': 't1'})
      ..declineLogin = true;

    await expectLater(
      SecureVault.open(prefs).timeout(const Duration(seconds: 2)),
      throwsA(isA<KeychainAccessDenied>()),
    );
    mac.declineLogin = false;
    final vault = await SecureVault.open(prefs);
    expect(vault.dataProtection, isFalse);
    expect(await vault.read('token'), 't1');
    expect(mac.dataProtection, isEmpty);
  });

  // The code macOS returns for "Nicht erlauben" was not measured on the
  // real dialog: on a Mac any error of the entry ends the questions.
  test('another error of the entry on a Mac also waits', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    mac
      ..login['famio'] = jsonEncode({'token': 't1'})
      ..declineLogin = true
      ..declineStatus = -25308;

    await expectLater(
      SecureVault.open(prefs).timeout(const Duration(seconds: 2)),
      throwsA(isA<KeychainAccessDenied>()),
    );
    expect(mac.loginReads, 1);
  });

  test('iPhone and iPad keep their keychain', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    AppEnv.debugStoreBuild = true;
    expect(SecureVault.usesDataProtection, isFalse);
  });

  // A locked login keychain asked at the probe already; "Abbrechen" started
  // the question again every five seconds (#640).
  for (final status in const [-128, -25293]) {
    testWidgets('a refused probe ($status) waits for the user', (tester) async {
      mac.refuseProbe = status;
      Object? outcome;
      unawaited(
        SecureVault.open(
          prefs,
        ).then((v) => outcome = v, onError: (Object e) => outcome = e),
      );
      for (var i = 0; i < 60; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      expect(mac.probeWrites, 1);
      expect(
        outcome,
        isA<KeychainAccessDenied>().having((e) => e.refused, 'refused', true),
      );
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
  }

  // After half an hour without an answer a Mac offered the page for plain
  // preferences, meant for Linux without a keyring (#640).
  testWidgets('a Mac without an answer never stores secrets in plain '
      'preferences', (tester) async {
    mac.unavailable = true;
    Object? outcome;
    unawaited(
      SecureVault.open(
        prefs,
      ).then((v) => outcome = v, onError: (Object e) => outcome = e),
    );
    for (var i = 0; i < 400 && outcome == null; i++) {
      await tester.pump(const Duration(seconds: 5));
    }
    expect(
      outcome,
      isA<KeychainAccessDenied>().having((e) => e.refused, 'refused', false),
    );
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  // Once the data protection keychain worked, one start where it answers
  // -34018 took the login keychain and made a new device key there: the
  // data of this Mac no longer opened (#640).
  testWidgets('a store build that used the data protection keychain waits '
      'for it', (tester) async {
    AppEnv.debugStoreBuild = true;
    mac.login['famio-appstore'] = jsonEncode({'deviceKey': 'k1'});
    late SecureVault first;
    await tester.runAsync(() async => first = await SecureVault.open(prefs));
    expect(first.dataProtection, isTrue);
    expect(prefs.getBool(SecureVault.dataProtectionPreference), isTrue);

    mac.noAccessGroup = true;
    Object? outcome;
    unawaited(
      SecureVault.open(
        prefs,
      ).then((v) => outcome = v, onError: (Object e) => outcome = e),
    );
    for (var i = 0; i < 400 && outcome == null; i++) {
      await tester.pump(const Duration(seconds: 5));
    }
    expect(
      outcome,
      isA<KeychainAccessDenied>().having((e) => e.refused, 'refused', false),
    );
    expect(mac.login, isEmpty, reason: 'no second entry with a new key');

    mac.noAccessGroup = false;
    late SecureVault back;
    await tester.runAsync(() async => back = await SecureVault.open(prefs));
    expect(await back.deviceKey(), 'k1');
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  // Linux after consenting to plain preferences: one start without the
  // keyring made a new key there, the next start with the keyring moved it
  // over the keyring's own (#640).
  test('plain secrets never replace the device key of the keystore', () async {
    SharedPreferences.setMockInitialValues({
      SecureVault.insecureFallbackPreference: true,
      'vault.deviceKey': 'b' * 64,
      'vault.token': 't2',
    });
    prefs = await SharedPreferences.getInstance();
    mac.login['famio'] = jsonEncode({'deviceKey': 'a' * 64, 'token': 't1'});
    final vault = await SecureVault.open(prefs);
    expect(await vault.deviceKey(), 'a' * 64);
    expect(vault.deviceKeyCreated, isFalse);
    // The sign-in of the start without the keyring is the newest one.
    expect(await vault.read('token'), 't2');
    expect(prefs.getString('vault.deviceKey'), isNull);
    expect(prefs.getString('vault.token'), isNull);
  });

  testWidgets('the app explains a refusal and asks again on request', (
    tester,
  ) async {
    mac
      ..login['famio'] = jsonEncode({'deviceKey': 'k1'})
      ..declineLogin = true;
    final state = AppState();
    await tester.runAsync(state.init);
    expect(state.keychainAccessDenied, isTrue);

    await tester.pumpWidget(FamioApp(state: state));
    await tester.pumpAndSettle();
    expect(
      find.text('Famio braucht seinen Schlüsselbund-Eintrag'),
      findsOneWidget,
    );
    expect(find.textContaining('Account „famio“'), findsOneWidget);

    await tester.tap(find.text('Erneut versuchen'));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
    expect(
      find.text('macOS hat den Zugriff wieder abgelehnt.'),
      findsOneWidget,
    );
    expect(state.keychainAccessDenied, isTrue);

    mac.declineLogin = false;
    await tester.tap(find.text('Erneut versuchen'));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
    expect(state.keychainAccessDenied, isFalse);
    expect(await state.vault.deviceKey(), 'k1');
    expect(find.text('Verbinden'), findsOneWidget);
  });
}
