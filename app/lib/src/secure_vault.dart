import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'environment.dart';

/// Secrets of this device: the session token, the key of the local
/// database and file cache, and the pinned server certificate.
///
/// They live in the operating system's keystore (Keychain, Android
/// Keystore, Windows DPAPI, Secret Service/KWallet on Linux). Where that is
/// not available, Famio asks before using plain preferences.
///
/// All secrets share one keystore entry. On macOS without an Apple team
/// signature, "Immer erlauben" only lasts until the next update, so every
/// entry would ask again after each update – one entry asks once.
class InsecureVaultConsentRequired implements Exception {
  const InsecureVaultConsentRequired();
}

/// The user answered macOS's question whether Famio may read its keychain
/// entry with "Nicht erlauben" (#637), or the keystore of a Mac or Windows
/// PC did not answer for half an hour (#640). Asking again every few
/// seconds would keep the question on screen and the window empty: Famio
/// waits until the user tries again.
class KeychainAccessDenied implements Exception {
  const KeychainAccessDenied({this.refused = true});

  /// The user declined; false: the keystore did not answer.
  final bool refused;
}

class SecureVault {
  SecureVault._(
    this._prefs,
    this._storage, {
    required this.secure,
    this.dataProtection = false,
  }) : _memory = null;

  /// The web app keeps secrets only in memory, for the open page: the
  /// session belongs to Home Assistant (or is signed in again next time).
  SecureVault.memory(this._prefs)
    : _storage = null,
      secure = true,
      dataProtection = false,
      _memory = {};

  final Map<String, String>? _memory;

  /// All builds share the login keychain on macOS: separate entries keep
  /// development and tests away from the family's secrets.
  static String get _entry => AppEnv.vaultEntry;
  static const insecureFallbackPreference = 'vault.allowInsecureFallback';

  /// Set once the data protection keychain worked on this Mac: from then on
  /// a build that cannot reach it waits for it instead of using the login
  /// keychain, where a new device key would leave the data unreadable
  /// (#640).
  static const dataProtectionPreference = 'vault.dataProtection';

  /// The Mac App Store build and its TestFlight builds keep the secrets in
  /// the data protection keychain (#637). Its entries belong to the app's
  /// access group (team and bundle id), not to one signature: Apple signs
  /// TestFlight and App Store builds differently, and the login keychain
  /// asked for the Mac password after the change. Builds without a
  /// provisioning profile (release page, development, tests) cannot use it
  /// and stay in the login keychain.
  static bool get usesDataProtection => AppEnv.fromAppStore && AppEnv.onMacOS;

  static FlutterSecureStorage _keychain({required bool dataProtection}) =>
      FlutterSecureStorage(
        mOptions: dataProtection
            // Like on iPhone and iPad: readable after the first unlock,
            // never moved to another Mac.
            ? const MacOsOptions(
                accessibility: KeychainAccessibility.first_unlock_this_device,
              )
            // Legacy keychain: needs no Keychain Sharing entitlement or
            // provisioning, so ad-hoc signed builds work.
            : const MacOsOptions(usesDataProtectionKeychain: false),
        // iOS starts the app in the background for location events, also
        // while the phone is locked: readable after the first unlock, and
        // never moved to another device.
        iOptions: const IOSOptions(
          accessibility: KeychainAccessibility.first_unlock_this_device,
        ),
      );

  /// errSecUserCanceled and errSecAuthFailed: "Nicht erlauben" in macOS's
  /// question for the login keychain.
  static const _deniedStatus = {-128, -25293};

  /// errSecMissingEntitlement: a build without the app's access group.
  static const _missingEntitlement = -34018;

  static int? _status(PlatformException e) =>
      e.details is int ? e.details as int : null;

  /// Reads [key], a refusal of the user as [KeychainAccessDenied]. On a Mac
  /// the probe has just worked, so any error is about this entry: asking
  /// again every few seconds would only repeat macOS's question.
  static Future<String?> _read(FlutterSecureStorage storage, String key) async {
    try {
      return await storage.read(key: key);
    } on PlatformException catch (e) {
      if (_deniedStatus.contains(_status(e)) || AppEnv.onMacOS) {
        throw const KeychainAccessDenied();
      }
      rethrow;
    }
  }

  static Future<SecureVault> open(SharedPreferences prefs) async {
    var dataProtection = usesDataProtection;
    var storage = _keychain(dataProtection: dataProtection);
    // Only Linux may lack a keystore. Elsewhere a failure means "not yet"
    // (locked phone, keychain busy): falling back would lose the session
    // and the key of the local database, so wait instead.
    final mayFallBack = kIsWeb || defaultTargetPlatform == TargetPlatform.linux;
    for (var attempt = 0; ; attempt++) {
      try {
        // A keyring may ask the user to unlock or create it (KWallet); give
        // them time, but never block the app forever.
        const wait = Duration(minutes: 2);
        await storage.write(key: '_probe', value: '1').timeout(wait);
        final ok = await storage.read(key: '_probe').timeout(wait) == '1';
        await storage.delete(key: '_probe').timeout(wait);
        if (ok) {
          final vault = SecureVault._(
            prefs,
            storage,
            secure: true,
            dataProtection: dataProtection,
          );
          await vault._migrate();
          if (dataProtection) {
            await prefs.setBool(dataProtectionPreference, true);
          }
          return vault;
        }
      } on KeychainAccessDenied {
        rethrow;
      } on PlatformException catch (e) {
        // "Nicht erlauben" already for the probe (a locked login keychain):
        // asking every five seconds would never end (#640).
        if (AppEnv.onMacOS && _deniedStatus.contains(_status(e))) {
          throw const KeychainAccessDenied();
        }
        // A store build without its access group: the login keychain, as
        // before – unless the data protection keychain worked here once.
        if (dataProtection &&
            _status(e) == _missingEntitlement &&
            !(prefs.getBool(dataProtectionPreference) ?? false)) {
          dataProtection = false;
          storage = _keychain(dataProtection: false);
          continue;
        }
      } catch (_) {
        // Not available (yet).
      }
      // Phones wait as long as it takes (e.g. until the first unlock after
      // a restart); desktops give up after half an hour.
      final phone =
          defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.android;
      if (mayFallBack || (!phone && attempt >= 360)) break;
      await Future<void>.delayed(const Duration(seconds: 5));
    }
    // Plain preferences only where a keystore may be missing for good
    // (Linux without Secret Service or KWallet): a Mac or Windows PC has
    // one, it is just not answering (#640).
    if (!mayFallBack) throw const KeychainAccessDenied(refused: false);
    if (!(prefs.getBool(insecureFallbackPreference) ?? false)) {
      throw const InsecureVaultConsentRequired();
    }
    final vault = SecureVault._(prefs, null, secure: false);
    await vault._migrate();
    return vault;
  }

  final SharedPreferences _prefs;
  final FlutterSecureStorage? _storage;

  /// Whether secrets are in the OS keystore (not plain preferences).
  final bool secure;

  /// Whether they are in the data protection keychain (see
  /// [usesDataProtection]).
  final bool dataProtection;

  static const _keys = ['token', 'deviceKey', 'certPin'];

  /// The shared keystore entry, read once.
  Map<String, String> _secrets = {};

  Future<String?> read(String key) async => _memory != null
      ? _memory[key]
      : _storage == null
      ? _prefs.getString('vault.$key')
      : _secrets[key];

  /// The write under way: all secrets share one entry, so two at once would
  /// each store it without the other's (#711).
  Future<void>? _writing;

  Future<void> write(String key, String? value) async {
    while (_writing != null) {
      await _writing;
    }
    final turn = Completer<void>();
    _writing = turn.future;
    try {
      await _write(key, value);
    } finally {
      _writing = null;
      turn.complete();
    }
  }

  Future<void> _write(String key, String? value) async {
    if (_memory case final memory?) {
      value == null ? memory.remove(key) : memory[key] = value;
      return;
    }
    final storage = _storage;
    if (storage == null) {
      value == null
          ? await _prefs.remove('vault.$key')
          : await _prefs.setString('vault.$key', value);
      return;
    }
    if (_secrets[key] == value) return;
    final next = {..._secrets};
    value == null ? next.remove(key) : next[key] = value;
    await storage.write(key: _entry, value: jsonEncode(next));
    _secrets = next;
  }

  /// Whether [deviceKey] made the key in this run of the app: whatever
  /// local data exists was encrypted with another one (#490).
  bool deviceKeyCreated = false;

  /// Key for the encrypted local database and file cache (created once).
  Future<String> deviceKey() async {
    final existing = await read('deviceKey');
    if (existing != null) return existing;
    deviceKeyCreated = true;
    final key = _randomHex(32);
    await write('deviceKey', key);
    return key;
  }

  /// Key for the signatures of planned reminders (#514), created once; null
  /// without the system keystore: next to the signatures in plain
  /// preferences it would protect nothing.
  Future<String?> reminderKey() async {
    if (_storage == null) return null;
    final existing = await read('reminderKey');
    if (existing != null) return existing;
    final key = _randomHex(32);
    await write('reminderKey', key);
    return key;
  }

  static String _randomHex(int bytes) {
    final random = Random.secure();
    return List.generate(
      bytes,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
  }

  /// Version 0.5 kept the token in plain preferences under `token`, up to
  /// 0.11 every secret had its own keystore entry, up to 2.0.70 the Mac App
  /// Store build used the login keychain.
  Future<void> _migrate() async {
    final storage = _storage;
    if (storage != null) {
      final stored = await _read(storage, _entry);
      if (stored != null) {
        _secrets = (jsonDecode(stored) as Map).cast();
      } else if (dataProtection) {
        await _moveFromLoginKeychain(storage);
      } else if (!AppEnv.isDev) {
        final old = <String, String>{};
        for (final key in _keys) {
          final value = await _read(storage, key);
          if (value != null) old[key] = value;
        }
        if (old.isNotEmpty) {
          await storage.write(key: _entry, value: jsonEncode(old));
          _secrets = old;
          for (final key in old.keys) {
            await storage.delete(key: key);
          }
        }
      }
    }
    final legacy = _prefs.getString('token');
    if (legacy != null) {
      await write('token', legacy);
      await _prefs.remove('token');
    }
    if (_storage == null) return;
    // Secrets written while no keystore was available. The session and the
    // pinned certificate are the newest ones (the sign-in happened then).
    // The device key of the keystore stays: the data made with it would be
    // lost; what was made with the other one is set aside, and a copy set
    // aside that the keystore's key opens comes back (#640).
    for (final key in _keys) {
      final plain = _prefs.getString('vault.$key');
      if (plain == null) continue;
      if (key != 'deviceKey' || _secrets[key] == null) await write(key, plain);
      await _prefs.remove('vault.$key');
    }
  }

  /// The entry of 2.0.69 and 2.0.70 in the login keychain (#637). Reading it
  /// may ask for the Mac password once, when another signature (TestFlight)
  /// made it; a refusal keeps it for the next try. The new entry is written
  /// even when there was none: the login keychain is never asked again.
  Future<void> _moveFromLoginKeychain(FlutterSecureStorage storage) async {
    final login = _keychain(dataProtection: false);
    final old = await _read(login, _entry);
    if (old != null) _secrets = (jsonDecode(old) as Map).cast();
    await storage.write(key: _entry, value: jsonEncode(_secrets));
    if (old == null) return;
    try {
      await login.delete(key: _entry);
    } catch (_) {
      // Stays behind, unused; the user may remove it in Keychain Access.
    }
  }
}
