import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:clock/clock.dart';
import 'package:famio_client/famio_client.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' show ThemeMode;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'data/auto_backup.dart';
import 'data/family_data.dart';
import 'data/waiting_changes.dart';
import 'design/palette.dart';
import 'home_widget/widget_sync.dart';
import 'location/location_sharing.dart';
import 'push/own_push.dart';
import 'platform/app_profile.dart';
import 'secure_vault.dart';
import 'data/app_update.dart';
import 'data/country.dart';
import 'data/device_databases.dart';
import 'data/holidays.dart';
import 'data/phone_calendars.dart';
import 'data/pocket_money.dart';
import 'platform/live_activities.dart';
import 'platform/local_network.dart';
import 'platform/temporary_copies.dart';
import 'reminders/notification_permission.dart';
import 'reminders/notification_taps.dart';
import 'reminders/reminder_service.dart';
import 'security/app_lock.dart';
import 'weather/weather.dart';
import 'sos/sos_device.dart';
import 'environment.dart';
import 'platform/browser.dart';
import 'platform/passkey.dart';
import 'platform/web_push.dart';
import 'l10n.dart';

/// A server address checked by [AppState.resolveServer]: what to connect
/// to, the certificate to pin and what the server reported.
class ResolvedServer {
  const ResolvedServer(this.url, this.info, {this.pin});

  final String url;
  final ServerInfo info;
  final String? pin;
}

/// A backup read into databases beside the ones in use, by
/// [AppState.prepareLocalRestore]; [AppState.finishLocalRestore] puts it in
/// place.
class PreparedRestore {
  PreparedRestore._(this._support, this.member, this.settings);

  final String _support;

  /// The profile of whoever made the backup: it is theirs again.
  final FamilyMember member;
  final Map<String, String> settings;

  String get database => WaitingChanges.databaseName(member.id);
  String get files => DeviceDatabases.files(member.id);
  String _staging(String name) => p.join(_support, '$name.restoring');

  /// Drops what was read (cancelled, or failed half-way).
  void discard() {
    deleteDeviceDatabase(_support, '$database.restoring');
    deleteDeviceDatabase(_support, '$files.restoring');
  }
}

/// Asks the user whether to trust a self-signed server certificate.
typedef TrustCertificate = Future<bool> Function(String fingerprint);

/// Session and sync lifecycle. Screens reach it through [AppScope].
class AppState extends ChangeNotifier {
  /// This device opens the wall display at start (kitchen tablet).
  bool get kioskAutostart => _prefs.getBool('kiosk.autostart') ?? false;

  Future<void> setKioskAutostart(bool value) async {
    await _prefs.setBool('kiosk.autostart', value);
    notifyListeners();
  }

  /// The day ("2026-10-20") the memories on the start page were put away;
  /// they come back the next day.
  String? get memoriesHiddenOn => _prefs.getString('home.memoriesHidden');

  Future<void> hideMemoriesToday() async {
    await _prefs.setString('home.memoriesHidden', dayKey(DateTime.now()));
    notifyListeners();
  }

  /// The waste calendar and year whose hint was put away on the start page
  /// (`WasteCalendarDue.key`, #728).
  String? get wasteHintHidden => _prefs.getString('home.wasteHintHidden');

  Future<void> hideWasteHint(String key) async {
    await _prefs.setString('home.wasteHintHidden', key);
    notifyListeners();
  }

  /// The web app keeps an encrypted copy of the family's data in this
  /// browser and starts with it, fetching only what changed. Off by
  /// default (shared computers); signing out deletes it.
  bool get keepWebData => _prefs.getBool('web.keepData') ?? false;

  Future<void> setKeepWebData(bool value) async {
    await _prefs.setBool('web.keepData', value);
    engine?.store.keepInBrowser(value);
    notifyListeners();
  }

  /// The wall display shows one column per member instead of topics.
  bool get kioskByPerson => _prefs.getBool('kiosk.byPerson') ?? false;

  /// The wall display shows family photos after a while without touch.
  bool get kioskPhotos => _prefs.getBool('kiosk.photos') ?? true;

  /// Language setting of this device: 'system' (the device's language if
  /// Famio speaks it, otherwise English) or one of [appLanguages].
  final language = ValueNotifier('system');

  Future<void> setLanguage(String value) async {
    final choice = appLanguages.containsKey(value) ? value : 'system';
    useLanguage(resolveLanguage(choice));
    language.value = choice;
    await _prefs.setString('language', choice);
    // Notifications already planned are in the old language, as is the
    // lock screen's (#629).
    _reminders?.refresh();
    live.refresh();
    // Android's own texts (notification channels, widgets) follow too;
    // without waiting, nothing answers in tests.
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      unawaited(
        const MethodChannel('famio/language')
            .invokeMethod<void>('set', {
              'language': choice == 'system' ? null : choice,
            })
            .catchError((Object _) {}),
      );
    }
  }

  /// Sunday evening's notification about the coming week.
  /// The optional lock of this device's app.
  late final AppLock lock = AppLock(_prefs);

  /// What runs right now on the lock screen of a phone (#629).
  late final LiveActivities live = LiveActivities(
    _prefs,
    lock: lock,
    hidden: hiddenModulesChanges,
  );

  /// Plain copies for other apps. Linux's temp folder is shared by all users
  /// of the computer, so they go to the user's own folder there.
  static Future<String> _openedFilesDir() async {
    if (debugSupportDir case final dir?) return p.join(dir, 'famio_open');
    final temp = p.join((await getTemporaryDirectory()).path, 'famio_open');
    if (defaultTargetPlatform != TargetPlatform.linux) return temp;
    try {
      // Up to 2.0.33 they lay there.
      Directory(temp).deleteSync(recursive: true);
    } on FileSystemException {
      // None left, or another user's.
    }
    return p.join((await getApplicationSupportDirectory()).path, 'famio_open');
  }

  /// Plans notifications again, e.g. after their contents were switched off.
  void remindersChanged() => _reminders?.refresh();

  bool get weekPreview => _prefs.getBool('reminders.weekPreview') ?? true;

  /// "Rechtzeitig losfahren": how this person usually travels to
  /// appointments at family places; null when switched off.
  TripMode? get departureMode {
    final name = _prefs.getString('reminders.departure') ?? TripMode.car.name;
    return name == 'off' ? null : TripMode.values.asNameMap()[name];
  }

  Future<void> setDepartureMode(TripMode? mode) async {
    await _prefs.setString('reminders.departure', mode?.name ?? 'off');
    _reminders?.refresh();
    notifyListeners();
  }

  Future<void> setWeekPreview(bool value) async {
    await _prefs.setBool('reminders.weekPreview', value);
    _reminders?.refresh();
    notifyListeners();
  }

  /// Android: keep the update package with the recognition models built
  /// in (no download from Google Play), see keepBuiltInModels.
  bool get builtInModels => _prefs.getBool('updates.builtInModels') ?? false;

  /// Whether this phone has Google Play services; null until known or
  /// where it does not matter.
  bool? playServices;

  Future<void> setBuiltInModels(bool value) async {
    await _prefs.setBool('updates.builtInModels', value);
    keepBuiltInModels = value || playServices == false;
    notifyListeners();
  }

  /// The morning overview: minutes after midnight, null when off (the
  /// default: not everybody wants a notification every morning).
  int? get dayPreview => _prefs.getInt('reminders.dayPreview');

  Future<void> setDayPreview(int? minutes) async {
    if (minutes == null) {
      await _prefs.remove('reminders.dayPreview');
    } else {
      await _prefs.setInt('reminders.dayPreview', minutes);
    }
    _reminders?.refresh();
    notifyListeners();
  }

  Future<void> setKioskPhotos(bool value) async {
    await _prefs.setBool('kiosk.photos', value);
    notifyListeners();
  }

  Future<void> setKioskByPerson(bool value) async {
    await _prefs.setBool('kiosk.byPerson', value);
    notifyListeners();
  }

  /// "Hoher Kontrast" on this device; the theme listens to it alone.
  final highContrast = ValueNotifier(false);

  /// Light, dark or as the system says, on this device.
  final themeMode = ValueNotifier(ThemeMode.system);

  /// The dialogs and sheets open on the app's root navigator. A new
  /// language builds a new navigator (see `FamioApp`), so each has its own.
  OpenRoutes get openRoutes =>
      _openRoutes.putIfAbsent(appLanguage, OpenRoutes.new);
  final _openRoutes = <String, OpenRoutes>{};

  Future<void> setThemeMode(ThemeMode? value) async {
    themeMode.value = value ?? ThemeMode.system;
    await _prefs.setString('themeMode', themeMode.value.name);
    notifyListeners();
  }

  Future<void> setHighContrast(bool value) async {
    highContrast.value = value;
    await _prefs.setBool('highContrast', value);
    notifyListeners();
  }

  late SharedPreferences _prefs;

  /// The member's quiet time; kept for the local notifications offline.
  QuietHours get quietHours {
    final raw = _prefs.getString('quietHours');
    if (raw == null) return const QuietHours();
    try {
      return QuietHours.fromJson(
        (jsonDecode(raw) as Map).cast<String, Object?>(),
      );
    } on FormatException {
      return const QuietHours();
    }
  }

  Future<void> setQuietHours(QuietHours value) async {
    // Without a server only this device makes notifications (#635).
    final saved = localMode ? value : await engine!.api.setQuietHours(value);
    await _prefs.setString('quietHours', jsonEncode(saved.toJson()));
    notifyListeners();
  }

  Future<void> _loadQuietHours(FamioApiClient api) async {
    try {
      final quiet = await api.quietHours();
      await _prefs.setString('quietHours', jsonEncode(quiet.toJson()));
    } on ApiError {
      // Offline or an older server: keep what we had.
    }
  }

  /// The kinds of notifications the member switched off (#344); kept for
  /// the notifications this device makes itself from what it syncs. Per
  /// account and server: another account on this device has its own, and
  /// signing out takes them away. Before a session: all on.
  NoticeChoices get noticeChoices {
    final key = _noticeChoicesKey(engine);
    final raw = key == null ? null : _prefs.getString(key);
    if (raw == null) return const NoticeChoices();
    try {
      return NoticeChoices.fromJson(
        (jsonDecode(raw) as Map).cast<String, Object?>(),
      );
    } on FormatException {
      return const NoticeChoices();
    }
  }

  /// Where the kinds of [engine]'s member are kept on this device.
  String? _noticeChoicesKey(SyncEngine? engine) => engine == null
      ? null
      : '$noticeChoicesPrefix${serverUrl ?? ''}|${engine.memberId}';

  /// Prefix of the kept kinds (#344); before they were kept per account,
  /// one key without anything after it.
  static const noticeChoicesPrefix = 'noticeChoices:';

  Future<void> setNoticeChoices(NoticeChoices value) async {
    final engine = this.engine!;
    final saved = engine.local
        ? value
        : await engine.api.setNoticeChoices(value);
    await _keepNoticeChoices(engine, saved);
    notifyListeners();
  }

  /// The member's kinds as the server has them now, also kept for this
  /// device; null offline or with an older server (then the kept ones
  /// stay). At the start of a session, back in the foreground (changed on
  /// another device meanwhile) and on the settings page.
  Future<NoticeChoices?> reloadNoticeChoices() async {
    final engine = this.engine;
    if (engine == null) return null;
    try {
      final choices = await engine.api.noticeChoices();
      await _keepNoticeChoices(engine, choices);
      return choices;
    } on ApiError {
      // Offline or an older server (no such page): keep what we had.
      return null;
    }
  }

  /// Only for the session they belong to: one that ended meanwhile keeps
  /// nothing.
  Future<void> _keepNoticeChoices(
    SyncEngine engine,
    NoticeChoices choices,
  ) async {
    final key = _noticeChoicesKey(engine);
    if (key == null || !identical(this.engine, engine)) return;
    await _prefs.setString(key, jsonEncode(choices.toJson()));
  }

  late SecureVault vault;
  bool insecureVaultConsentRequired = false;

  /// macOS asked for the keychain and the user declined (#637), or the
  /// keystore did not answer (#640): Famio waits on its own page until they
  /// try again.
  bool keychainAccessDenied = false;

  /// With [keychainAccessDenied]: nobody declined, the keystore of this Mac
  /// or PC did not answer for half an hour (#640).
  bool keychainUnavailable = false;
  ReminderService? _reminders;

  /// The calendars chosen on this device: busy times for the family (#691).
  late final phoneCalendars = PhoneCalendars(vault: () => vault);

  /// Whether this device may show notifications, asked where needed
  /// (#503); reminders are planned again once they are allowed.
  late final notifications = NotificationAccess(
    _prefs,
    onGranted: () => _reminders?.refresh(),
  );

  /// The last notifications tapped on this device (#666).
  late final notificationTaps = NotificationTaps(_prefs);

  /// Reminders of this device; null before sign-in and in the web app.
  ReminderService? get reminders => _reminders;

  @visibleForTesting
  set debugReminders(ReminderService? value) => _reminders = value;

  /// What a tapped notification asks to open (#385), until the app shell
  /// takes it ([takeOpenRequest]).
  final openRequest = ValueNotifier<NoticeTarget?>(null);

  StreamSubscription<NoticeTarget>? _taps;
  StreamSubscription<String>? _webTaps;

  /// What is being written in each chat and not sent yet: kept while Famio
  /// runs, never on the device, and gone with the session (#658).
  final chatDrafts = <String, String>{};

  /// The waiting [openRequest], once.
  NoticeTarget? takeOpenRequest() {
    final target = openRequest.value;
    openRequest.value = null;
    return target;
  }

  /// Famio's own push notifications (without ntfy).
  OwnPush? ownPush;

  String? serverUrl;

  /// Fingerprint of the server's own certificate, if pinned.
  String? certificatePin;

  /// The server presents another key than the pinned one (e.g. after the
  /// switch to renewable certificates in 0.8.1): the user must confirm it.
  String? changedCertificate;
  DateTime? _certificateChecked;
  FamilyMember? me;
  SyncEngine? engine;

  /// Downloaded attachments and documents of the signed-in member.
  FileCache? files;

  /// Message for the login screen, e.g. why the session ended.
  String? notice;

  /// The local copy did not open and was set aside on this start (#490):
  /// the home screen says so once.
  bool localDataSetAside = false;

  /// Changes kept from a session that ended elsewhere, until the same
  /// account signs in again at the same server (#337); the sign-in page
  /// tells about them.
  WaitingChanges? waitingChanges;

  /// Nobody is signed in here, but this phone still shares its location:
  /// its session ended elsewhere, and ending sharing takes the parents'
  /// code there as well (#611). The sign-in page offers it.
  bool sharingWithoutSession = false;

  /// The session being ended: a second sign-out for it (the server's
  /// "expired" during a sign-out, say) does nothing.
  SyncEngine? _ending;

  /// Tile server for maps set by the admins; null uses OpenStreetMap.
  String? mapTileUrl;

  /// Areas the family switched off (section names, e.g. `budget`; server
  /// settings); [hiddenModulesChanges] tells when they change.
  Set<String> get hiddenModules => hiddenModulesChanges.value;
  set hiddenModules(Set<String> value) {
    if (!setEquals(value, hiddenModules)) hiddenModulesChanges.value = value;
  }

  final hiddenModulesChanges = ValueNotifier<Set<String>>(const {});

  /// Mails of approved senders land in the family inbox: the address to
  /// write to ('' if the admins gave none); null while that is off.
  String? mailInboxAddress;

  bool get signedIn => engine != null;

  // --- Famio without a server (#635) ----------------------------------------

  /// Famio runs on this device without a server: everything stays here,
  /// in the same encrypted database a server's family has offline.
  bool get localMode => engine?.local ?? false;

  /// In the preferences: Famio started without a server here.
  static const localModeKey = 'localMode';

  /// The profile of Famio without a server, apart from `me`: a server's
  /// account signed in later takes that one over, and its data here would
  /// be lost sight of (#641).
  static const localProfileKey = 'local.me';

  /// When the last backup was written (ms since epoch).
  static const localBackupKey = 'local.lastBackup';

  /// Areas that need a server or several devices: hidden without one.
  static const localHidden = {
    'chat',
    ServerSettings.locationModule,
    ServerSettings.listSyncModule,
    'tile.chat',
    'tile.location',
  };

  /// When the last backup of [localMode] was written; null: never.
  DateTime? get lastLocalBackup => switch (_prefs.getInt(localBackupKey)) {
    final ms? => DateTime.fromMillisecondsSinceEpoch(ms),
    null => null,
  };

  /// A gentle push towards a backup: without a server the phone holds the
  /// only copy. None yet, or the last one is more than [backupReminder] old.
  /// With [autoBackup] on only when that does not get on: the last one of
  /// either kind is over [autoBackupReminder] old, and none starts just now.
  bool get localBackupDue {
    if (!localMode) return false;
    final automatic = autoBackup.active;
    if (automatic && autoBackup.pending) return false;
    final last = lastLocalBackup;
    return last == null ||
        clock.now().difference(last) >
            (automatic ? autoBackupReminder : backupReminder);
  }

  static const backupReminder = Duration(days: 30);
  static const autoBackupReminder = Duration(days: 14);

  /// The weekly backup into a folder of the person's choice (#711).
  late final autoBackup = AutoBackup(
    prefs: () => _prefs,
    vault: () => vault,
    write: _writeAutoBackup,
    // Beside the copies for other apps: in the temporary folder, on Linux
    // in the user's own.
    scratch: () async =>
        p.join(p.dirname(await _openedFilesDir()), 'famio_backup'),
    ready: () => localMode && !_localBusy && !_readingBackup,
    saved: markLocalBackupSaved,
  );

  /// The weekly pocket money, which the server books otherwise (#727).
  final pocketMoney = PocketMoney();

  /// [prepareLocalRestore] reads a backup, maybe one of the automatic ones.
  var _readingBackup = false;

  /// Starts Famio without a server, as [displayName].
  Future<void> startLocal({required String displayName}) async {
    if (_localBusy) throw StateError('Busy');
    _localBusy = true;
    try {
      final name = displayName.trim();
      // Data of an earlier start that did not open, or from before signing
      // in to a server: the same profile opens it again instead of leaving
      // it behind.
      final earlier = hasLocalData ? _localProfile : null;
      // Whatever was saved before is of other data.
      if (earlier == null) {
        await _prefs.remove(localBackupKey);
        await _forgetAutoBackup();
      }
      final member =
          earlier ??
          FamilyMember(
            id: DeviceDatabases.newLocalId(),
            username: _username(name),
            displayName: name,
            color: famioPalette.first,
          );
      await _startLocalSession(
        member,
        fresh: earlier == null,
        reopened: earlier != null,
      );
    } finally {
      _localBusy = false;
    }
  }

  /// A start, restore or reset of Famio without a server runs.
  var _localBusy = false;

  /// Opens the data Famio without a server left on this device again.
  Future<void> openLocalData() => startLocal(displayName: '');

  /// Famio without a server was used here, and its data is still on this
  /// device (also when it did not open this time, or a server's account
  /// was signed in since).
  bool get hasLocalData => _localProfile != null && !localDataMissing;

  /// Famio ran without a server, but the data is not on this device: an
  /// iPhone set up from a backup, which leaves it out. The sign-in page
  /// says so and offers to restore a Famio backup (#641).
  bool localDataMissing = false;

  /// The profile of Famio without a server kept here, if any.
  FamilyMember? _localProfile;

  /// The profile as the preferences know it: on its own or, from before
  /// 2.0.73, as the one who used the app last.
  FamilyMember? get _savedLocalProfile {
    for (final json in [
      _prefs.getString(localProfileKey),
      if (_prefs.getBool(localModeKey) ?? false) _prefs.getString('me'),
    ]) {
      if (json == null) continue;
      try {
        final member = FamilyMember.fromJson((jsonDecode(json) as Map).cast());
        if (DeviceDatabases.isLocalId(member.id)) return member;
      } on Object {
        // Not a profile.
      }
    }
    return null;
  }

  /// The profile of Famio without a server kept here, and whether its data
  /// is on this device (#641).
  Future<void> _loadLocalProfile() async {
    final profile = _savedLocalProfile;
    _localProfile = null;
    localDataMissing = false;
    if (profile == null) {
      unawaited(_findLostLocalData());
      return;
    }
    if (DeviceDatabases.localIds(await _supportDir()).contains(profile.id)) {
      _localProfile = profile;
    } else if (_prefs.getBool(localModeKey) ?? false) {
      _localProfile = profile;
      localDataMissing = true;
    } else {
      await _forgetLocalProfile();
    }
  }

  /// Data an earlier version lost sight of when a server's account signed
  /// in (#641). Nobody waits for it: hardly any device has some.
  Future<void> _findLostLocalData() async {
    final List<String> here;
    try {
      here = DeviceDatabases.localIds(await _supportDir());
    } catch (e) {
      // Only an offer: whatever is wrong with the folder, the start goes on.
      debugPrint('Famio: no look for local data: $e');
      return;
    }
    // Started without a server meanwhile: that one counts.
    if (here.isEmpty || _localProfile != null || _localBusy) return;
    // Its name comes from the data, once open.
    final profile = FamilyMember(
      id: here.first,
      username: 'ich',
      displayName: tr.shoppingMe,
      color: famioPalette.first,
    );
    _localProfile = profile;
    await _prefs.setString(localProfileKey, jsonEncode(profile.toJson()));
    notifyListeners();
  }

  /// Remembers [member] as the profile of Famio without a server.
  Future<void> _keepLocalProfile(FamilyMember member) async {
    _localProfile = member;
    localDataMissing = false;
    final json = jsonEncode(member.toJson());
    await _prefs.setString(localProfileKey, json);
    await _prefs.setString('me', json);
  }

  /// "Ausblenden" for [localDataMissing]: Famio starts anew.
  Future<void> forgetMissingLocalData() async {
    if (!localDataMissing) return;
    await _forgetLocalProfile();
    await _prefs.remove(localModeKey);
    await _prefs.remove('me');
    notifyListeners();
  }

  Future<void> _forgetLocalProfile() async {
    _localProfile = null;
    localDataMissing = false;
    await _prefs.remove(localProfileKey);
    await _prefs.remove(localBackupKey);
    await _forgetAutoBackup();
  }

  /// The data here is gone, or another one starts: [autoBackup] is off, its
  /// password forgotten, and the files in its folder stay (#711).
  Future<void> _forgetAutoBackup() async {
    try {
      await autoBackup.forget();
    } catch (e) {
      // The keystore did not answer: the rest goes on.
      debugPrint('Famio: automatic backup not forgotten: $e');
    }
  }

  /// A name for the profile, as a server would make one (`@marco`).
  static String _username(String name) {
    final plain = name
        .toLowerCase()
        .replaceAll('ä', 'ae')
        .replaceAll('ö', 'oe')
        .replaceAll('ü', 'ue')
        .replaceAll('ß', 'ss')
        .replaceAll(RegExp(r'[^a-z0-9]+'), '');
    return plain.isEmpty ? 'ich' : plain;
  }

  /// Opens this device's data without a server; [member] is the profile
  /// of whoever uses it. [fresh]: just set up or restored with its
  /// password; [reopened]: from the sign-in page, which asks for nothing.
  Future<void> _startLocalSession(
    FamilyMember member, {
    bool fresh = false,
    bool reopened = false,
  }) async {
    await _prefs.setBool(localModeKey, true);
    await _keepLocalProfile(member);
    final key = await vault.deviceKey();
    final support = await _supportDir();
    final path = p.join(support, WaitingChanges.databaseName(member.id));
    // Here is the only copy: what does not open is set aside, never
    // deleted (#490).
    final store = LocalStore.open(
      path,
      hexKey: key,
      unreadable: UnreadableDatabase.setAside,
    );
    final api = FamioApiClient.local();
    final engine = SyncEngine(store: store, api: api, memberId: member.id);
    if (engine.members.isEmpty) engine.setLocalMembers([member]);
    final cachePath = p.join(support, DeviceDatabases.files(member.id));
    try {
      files = FileCache.open(
        cachePath,
        api,
        hexKey: key,
        tempDir: await _openedFilesDir(),
        unreadable: UnreadableDatabase.setAside,
        local: true,
      )..clearTemp();
    } catch (_) {
      store.close();
      rethrow;
    }
    final setAside = takeSetAsideDatabases().isNotEmpty;
    if (setAside) {
      localDataSetAside = true;
      await autoBackup.keepEarlier();
    }
    unawaited(autoBackup.clean());
    for (final file in [path, cachePath]) {
      for (final suffix in const ['', '-wal', '-shm']) {
        unawaited(excludeFromBackup('$file$suffix'));
      }
    }
    // Files of what was deleted since the last start (after its "Undo").
    // Kept is whatever any entry still mentions, in any field: here is
    // the only copy, a file wrongly kept costs only room.
    // Not when the entries did not open (set aside, or none at all): every
    // file would look unused.
    if (!setAside && store.keys.isNotEmpty) {
      files!.removeUnused(_mentioned(store));
    }
    serverUrl = null;
    certificatePin = null;
    changedCertificate = null;
    mapTileUrl = null;
    mailInboxAddress = null;
    hiddenModules = localHidden;
    if (fresh) lock.signedIn();
    if (reopened) lock.reopened();
    me = engine.members.where((m) => m.id == member.id).firstOrNull ?? member;
    await _keepLocalProfile(me!);
    notice = null;
    this.engine = engine..start();
    pocketMoney.attach(engine);
    _sessionOpened();
    await _setUpReminders(engine, ownPushActive: () => false);
    // Ended meanwhile: nothing of it is set up any more.
    if (this.engine != engine) return;
    _reminders?.attach(engine);
    HomeWidgetSync.attach(engine);
    live.attach(engine);
    unawaited(phoneCalendars.attach(engine));
    autoBackup.opened();
  }

  /// Every text in the entries of [store] that are not deleted.
  static Set<String> _mentioned(LocalStore store) {
    final found = <String>{};
    void walk(Object? value) {
      switch (value) {
        case final String text:
          found.add(text);
        case final Map<Object?, Object?> map:
          map.values.forEach(walk);
        case final List<Object?> list:
          list.forEach(walk);
      }
    }

    for (final (collection, id) in store.keys) {
      final record = store.get(collection, id)?.record;
      if (record != null && !record.deleted) walk(record.data);
    }
    return found;
  }

  /// The profiles of the family without a server: [member] is added or
  /// changed (also the own one).
  void saveLocalMember(FamilyMember member) {
    final engine = this.engine;
    if (engine == null || !engine.local) return;
    final members = [...engine.allMembers];
    final index = members.indexWhere((m) => m.id == member.id);
    if (index < 0) {
      members.add(member);
    } else {
      members[index] = member;
    }
    engine.setLocalMembers(members);
    if (member.id == me?.id) {
      me = member;
      unawaited(_keepLocalProfile(member));
    }
    notifyListeners();
  }

  /// Removes the profile [id] (not the own one); entries keep its id.
  void removeLocalMember(String id) {
    final engine = this.engine;
    if (engine == null || !engine.local || id == me?.id) return;
    engine.setLocalMembers([
      for (final m in engine.allMembers)
        if (m.id != id) m,
    ]);
    notifyListeners();
  }

  /// The family's country without a server (a server's setting otherwise).
  Future<void> setLocalCountry(FamilyCountry country) async {
    familyCountry = country;
    await _prefs.setString('familyCountry', country.code);
    if (familyHolidayRegion?.country != country) {
      await setLocalHolidayRegion(null);
    }
    _reminders?.refresh();
    notifyListeners();
  }

  /// The family's state or canton without a server.
  Future<void> setLocalHolidayRegion(HolidayRegion? region) async {
    familyHolidayRegion = region;
    if (region == null) {
      await _prefs.remove('holidayRegion');
    } else {
      await _prefs.setString('holidayRegion', region.code);
    }
    _reminders?.refresh();
    notifyListeners();
  }

  /// What a backup keeps besides the data: the own profile and the
  /// family's country and region.
  Map<String, String> get _localSettings => {
    'me': jsonEncode(me!.toJson()),
    'country': familyCountry.code,
    if (familyHolidayRegion case final region?) 'holidayRegion': region.code,
  };

  /// Writes a backup of everything to [path], encrypted with [password]
  /// (see [LocalBackup]).
  Future<void> writeLocalBackup(String path, String password) async {
    final engine = this.engine;
    final files = this.files;
    if (engine == null || !engine.local || files == null) {
      throw StateError('Only without a server');
    }
    await LocalBackup.write(
      path: path,
      password: password,
      store: engine.store,
      files: files,
      settings: _localSettings,
    );
  }

  /// The same for [autoBackup], without holding up the screen.
  Future<void> _writeAutoBackup(
    String path,
    String password,
    TransferCancellation cancellation,
  ) async {
    final engine = this.engine;
    if (engine == null || !engine.local) {
      throw const LocalBackupError.cancelled();
    }
    final settings = _localSettings;
    final support = await _supportDir();
    await LocalBackup.writeFromDatabases(
      path: path,
      password: password,
      records: p.join(support, DeviceDatabases.records(engine.memberId)),
      files: p.join(support, DeviceDatabases.files(engine.memberId)),
      hexKey: await vault.deviceKey(),
      settings: settings,
      cancellation: cancellation,
    );
  }

  /// The backup written by [writeLocalBackup] is saved where the member
  /// wanted it (the share sheet was not just closed), or an automatic one
  /// is in its folder.
  Future<void> markLocalBackupSaved() async {
    await _prefs.setInt(localBackupKey, clock.now().millisecondsSinceEpoch);
    notifyListeners();
  }

  /// Starts Famio without a server from the backup at [path]: on a new
  /// device, or instead of what this one holds. See [prepareLocalRestore]
  /// and [finishLocalRestore], which this does one after the other.
  Future<void> restoreLocalBackup(String path, String password) async =>
      finishLocalRestore(await prepareLocalRestore(path, password));

  /// [finishLocalRestore] runs.
  bool get restoringLocal => _localBusy;

  /// Reads the whole backup at [path] into new databases beside the ones
  /// in use, which stay as they are: a wrong password, a damaged or cut
  /// file, a full disk fail here (as [LocalBackupError] or the error),
  /// with nothing of this device changed. [finishLocalRestore] then puts
  /// them in place, or [PreparedRestore.discard] drops them.
  Future<PreparedRestore> prepareLocalRestore(
    String path,
    String password,
  ) async {
    if (engine != null && !localMode) throw StateError('Only without a server');
    _readingBackup = true;
    try {
      return await _prepareLocalRestore(path, password);
    } finally {
      _readingBackup = false;
    }
  }

  Future<PreparedRestore> _prepareLocalRestore(
    String path,
    String password,
  ) async {
    final settings = LocalBackup.check(path, password);
    final meJson = settings['me'];
    if (meJson == null) throw const LocalBackupError.notABackup();
    final FamilyMember member;
    try {
      member = FamilyMember.fromJson((jsonDecode(meJson) as Map).cast());
    } on Object {
      throw const LocalBackupError.notABackup();
    }
    // It names databases: nothing but an id Famio gave a profile (#647).
    if (!DeviceDatabases.isLocalId(member.id)) {
      throw const LocalBackupError.notABackup();
    }
    final key = await vault.deviceKey();
    final support = await _supportDir();
    final prepared = PreparedRestore._(support, member, settings);
    prepared.discard();
    final store = LocalStore.open(
      prepared._staging(prepared.database),
      hexKey: key,
    );
    final cache = FileCache.open(
      prepared._staging(prepared.files),
      FamioApiClient.local(),
      hexKey: key,
      tempDir: await _openedFilesDir(),
      local: true,
    );
    try {
      await LocalBackup.restore(
        path: path,
        password: password,
        store: store,
        files: cache,
      );
    } catch (_) {
      store.close();
      cache.close();
      prepared.discard();
      rethrow;
    }
    store.close();
    cache.close();
    return prepared;
  }

  /// Ends what runs now (Famio without a server) and starts with the
  /// backup [prepared] by [prepareLocalRestore], instead of what this
  /// device held.
  Future<void> finishLocalRestore(PreparedRestore prepared) async {
    if ((engine != null && !localMode) || _localBusy) {
      prepared.discard();
      throw StateError('Only without a server');
    }
    _localBusy = true;
    try {
      await _finishLocalRestore(prepared);
    } finally {
      _localBusy = false;
    }
  }

  /// Written by [finishLocalRestore] before it moves a database: an app
  /// that stops half-way (crash, empty battery) puts back what the device
  /// held at its next start (#641).
  static const _restoreJournal = 'local-restore.json';

  /// Set while [finishLocalRestore] moves databases (see [_restoreJournal]).
  static const _restoringKey = 'local.restoring';

  /// What the device held, kept until the restored backup is open.
  static const _beforeRestore = '.before-restore';

  /// Tests: runs between the steps of [finishLocalRestore] (`aside`,
  /// `movedAside`, `movedIn`); a future that never ends stands for an app
  /// that stops there.
  @visibleForTesting
  static Future<void> Function(String step)? debugRestoreStep;

  /// Preferences a restore changes, put back with the databases.
  static const _restorePrefs = [
    'me',
    localModeKey,
    localProfileKey,
    'familyCountry',
    'holidayRegion',
    localBackupKey,
  ];

  Future<void> _finishLocalRestore(PreparedRestore prepared) async {
    final previous = me;
    final running = engine != null;
    final support = prepared._support;
    // Only a backup that opens replaces anything: checked before what this
    // device holds is touched (#641).
    final key = await vault.deviceKey();
    LocalStore.open(
      _existing(prepared._staging(prepared.database)),
      hexKey: key,
    ).close();
    FileCache.open(
      _existing(prepared._staging(prepared.files)),
      FamioApiClient.local(),
      hexKey: key,
      tempDir: await _openedFilesDir(),
      local: true,
    ).close();
    if (engine != null) await _closeLocalSession();
    // All of it is replaced, also data that did not open or that no
    // profile was known for (#641).
    final names = {
      for (final id in {
        ...DeviceDatabases.localIds(support),
        ?_localProfile?.id,
        prepared.member.id,
      }) ...[DeviceDatabases.records(id), DeviceDatabases.files(id)],
    };
    final restored = [prepared.database, prepared.files];
    final before = {for (final key in _restorePrefs) key: _prefs.get(key)};
    void note(String step) {
      final journal = File(p.join(support, _restoreJournal));
      File('${journal.path}.part')
        ..writeAsStringSync(
          jsonEncode({
            'step': step,
            'names': [...names],
            'restored': restored,
            'prefs': before,
          }),
          flush: true,
        )
        ..renameSync(journal.path);
    }

    try {
      await _prefs.setBool(_restoringKey, true);
      note('aside');
      await debugRestoreStep?.call('aside');
      for (final name in names) {
        _moveDatabase(support, name, '$name$_beforeRestore');
      }
      await debugRestoreStep?.call('movedAside');
      note('in');
      for (final name in restored) {
        _moveDatabase(support, '$name.restoring', name);
      }
      final settings = prepared.settings;
      final country = FamilyCountry.parse(settings['country']);
      if (country != null) {
        familyCountry = country;
        await _prefs.setString('familyCountry', country.code);
      }
      familyHolidayRegion = parseHolidayRegion(settings['holidayRegion']);
      if (familyHolidayRegion case final region?) {
        await _prefs.setString('holidayRegion', region.code);
      } else {
        await _prefs.remove('holidayRegion');
      }
      // Just restored: that is the backup there is.
      await _prefs.setInt(
        localBackupKey,
        DateTime.now().millisecondsSinceEpoch,
      );
      await debugRestoreStep?.call('movedIn');
      await autoBackup.keepEarlier();
      await _startLocalSession(prepared.member, fresh: true);
    } catch (_) {
      if (engine != null) await _closeLocalSession();
      me = null;
      await _undoLocalRestore(support);
      await _loadLocalProfile();
      if (running && previous != null) {
        try {
          await _startLocalSession(previous);
        } catch (e, stack) {
          debugPrint('Famio: local data not opened: $e\n$stack');
          notice = tr.localNotOpened;
        }
      }
      notifyListeners();
      rethrow;
    }
    File(p.join(support, _restoreJournal)).deleteSync();
    await _prefs.remove(_restoringKey);
    for (final name in names) {
      deleteDeviceDatabase(support, '$name$_beforeRestore');
    }
  }

  static String _existing(String path) {
    if (!File(path).existsSync()) {
      throw StateError('The prepared backup is gone: $path');
    }
    return path;
  }

  /// Moves the database [from] in [dir] with its journal files to [to],
  /// where nothing of another one stays.
  static void _moveDatabase(String dir, String from, String to) {
    deleteDeviceDatabase(dir, to);
    for (final suffix in const ['', '-wal', '-shm', '-journal']) {
      final part = File(p.join(dir, '$from$suffix'));
      if (part.existsSync()) part.renameSync(p.join(dir, '$to$suffix'));
    }
  }

  /// After a restore that did not finish (see [_restoreJournal]): what the
  /// device held is back, with its preferences. Without a journal, copies
  /// a finished restore left behind go.
  Future<void> _undoLocalRestore(String support) async {
    final journal = File(p.join(support, _restoreJournal));
    if (!journal.existsSync()) {
      final folder = Directory(support);
      if (folder.existsSync()) {
        for (final entry in folder.listSync()) {
          if (entry is File && entry.path.contains(_beforeRestore)) {
            entry.deleteSync();
          }
        }
      }
      await _prefs.remove(_restoringKey);
      return;
    }
    final info = (jsonDecode(journal.readAsStringSync()) as Map)
        .cast<String, Object?>();
    final moved = info['step'] == 'in';
    for (final name in (info['names']! as List).cast<String>()) {
      // Half moved aside: the parts not moved yet are still in place.
      if (moved) deleteDeviceDatabase(support, name);
      for (final suffix in const ['', '-wal', '-shm', '-journal']) {
        final part = File(p.join(support, '$name$_beforeRestore$suffix'));
        if (part.existsSync()) part.renameSync(p.join(support, '$name$suffix'));
      }
    }
    for (final name in (info['restored']! as List).cast<String>()) {
      deleteDeviceDatabase(support, '$name.restoring');
    }
    final prefs = (info['prefs']! as Map).cast<String, Object?>();
    for (final MapEntry(:key, :value) in prefs.entries) {
      switch (value) {
        case null:
          await _prefs.remove(key);
        case final String text:
          await _prefs.setString(key, text);
        case final bool flag:
          await _prefs.setBool(key, flag);
        case final int number:
          await _prefs.setInt(key, number);
      }
    }
    familyCountry =
        FamilyCountry.parse(_prefs.getString('familyCountry')) ??
        FamilyCountry.de;
    familyHolidayRegion = parseHolidayRegion(_prefs.getString('holidayRegion'));
    journal.deleteSync();
    await _prefs.remove(_restoringKey);
  }

  /// Deletes everything of Famio without a server on this device. Running
  /// so, the app starts as on the first day; data left here from before
  /// goes without touching the server's account signed in (#641).
  Future<void> resetLocal() async {
    if (_localBusy) return;
    _localBusy = true;
    try {
      final running = localMode;
      if (running) {
        await _closeLocalSession();
        unawaited(TemporaryCopies.clean(all: true));
      }
      DeviceDatabases.deleteLocal(await _supportDir());
      if (_localProfile case final profile?) {
        await _prefs.remove('$noticeChoicesPrefix|${profile.id}');
        await phoneCalendars.forget(profile.id);
      }
      await _forgetLocalProfile();
      // Also when it did not open: `me` is still its profile then.
      if (_prefs.getBool(localModeKey) ?? false) {
        await _prefs.remove(localModeKey);
        await _prefs.remove('me');
      }
      if (running) {
        me = null;
        openRequest.value = null;
        lock.signedOut();
        // The family's own areas again, as the server says them (or none).
        hiddenModules = {...?_prefs.getStringList('hiddenModules')};
      }
    } finally {
      _localBusy = false;
    }
    notifyListeners();
  }

  /// Tests: closes the databases of this state, as quitting the app
  /// does (Windows deletes and renames no open file).
  @visibleForTesting
  Future<void> debugClose() => _stopSession();

  /// Ends the session of Famio without a server; its data stays.
  Future<void> _closeLocalSession() async {
    await _reminders?.clear();
    await notificationTaps.clear();
    await HomeWidgetSync.clear();
    await live.detach().catchError((Object _) {});
    await _stopSession();
  }

  /// The server's HTTPS port for the home network (FAMIO_TLS_PORT).
  static const defaultTlsPort = AppEnv.tlsPort;

  /// Back in the foreground: catch up with changes made meanwhile; signed
  /// out, see whether the phone still shares.
  late final _lifecycle = AppLifecycleListener(
    onResume: () {
      engine?.resumed();
      unawaited(phoneCalendars.refresh());
      if (localMode) autoBackup.opened();
      pocketMoney.refresh();
      if (engine == null) unawaited(checkSharingWithoutSession());
      // Kinds of notifications switched on another device meanwhile.
      if (engine != null) unawaited(reloadNoticeChoices());
    },
  );

  /// Web app: the Famio server (or Home Assistant's proxy for it) the page
  /// came from; the sign-in screen needs no address then.
  ResolvedServer? webServer;

  /// Web app inside Home Assistant: `server` (Famio runs in Home Assistant,
  /// signed in as the Home Assistant user) or `client` (connects to another
  /// Famio server); null in a plain browser.
  String? panelMode;

  /// Signing out makes no sense where Home Assistant signs in.
  bool get canSignOut => panelMode != 'server' && !localMode;

  /// [init], done as far as the first page needs it: the session is open,
  /// or there is none (#663). Its notifications, own push and the rest of
  /// the setup follow while the app draws, as after signing in. What
  /// depends on them waits by itself: a tapped notification that started
  /// the app comes as [openRequest] a moment later, an emergency or a share
  /// the app shell asks for, and the app lock is on before the first frame.
  Future<void> start() => Future.any([_opened.future, init()]);

  final _opened = Completer<void>();

  /// A session is open: its data can be shown.
  void _sessionOpened() {
    if (!_opened.isCompleted) _opened.complete();
    notifyListeners();
  }

  Future<void> init() async {
    _lifecycle;
    _prefs = await SharedPreferences.getInstance();
    // Kept for all accounts alike before (#344): now per account.
    unawaited(_prefs.remove('noticeChoices'));
    highContrast.value = _prefs.getBool('highContrast') ?? false;
    themeMode.value =
        ThemeMode.values
            .where((m) => m.name == _prefs.getString('themeMode'))
            .firstOrNull ??
        ThemeMode.system;
    final choice = _prefs.getString('language');
    language.value = appLanguages.containsKey(choice) ? choice! : 'system';
    useLanguage(resolveLanguage(language.value));
    if (kIsWeb) return _initWeb();
    if (defaultTargetPlatform == TargetPlatform.android) {
      unawaited(
        hasPlayServices().then((available) {
          playServices = available;
          keepBuiltInModels = builtInModels || available == false;
        }),
      );
    }
    unawaited(_noteAppVersion());
    // Copies of photos, scans and files of earlier runs (#515); recent ones
    // may belong to the share that started the app, they stay.
    unawaited(TemporaryCopies.clean(all: false));
    await _checkWaitingChanges();
    try {
      vault = await SecureVault.open(_prefs);
    } on InsecureVaultConsentRequired {
      insecureVaultConsentRequired = true;
      return;
    } on KeychainAccessDenied catch (e) {
      keychainAccessDenied = true;
      keychainUnavailable = !e.refused;
      return;
    }
    await _restoreSession();
    if (engine == null) await checkSharingWithoutSession();
  }

  /// After [keychainAccessDenied]: macOS asks again. False when the user
  /// declined again.
  Future<bool> retryKeychain() async {
    try {
      vault = await SecureVault.open(_prefs);
    } on KeychainAccessDenied catch (e) {
      keychainUnavailable = !e.refused;
      return false;
    } on InsecureVaultConsentRequired {
      keychainAccessDenied = false;
      insecureVaultConsentRequired = true;
      notifyListeners();
      return true;
    }
    keychainAccessDenied = false;
    keychainUnavailable = false;
    await _restoreSession();
    if (engine == null) await checkSharingWithoutSession();
    notifyListeners();
    return true;
  }

  /// Signed out: whether this phone still shares its location (see
  /// [sharingWithoutSession]).
  Future<void> checkSharingWithoutSession() async {
    var sharing = false;
    if (!kIsWeb && engine == null && LocationSharing.supported) {
      try {
        sharing =
            (await LocationSharing.status()).enabled &&
            await LocationSharing.token() != null;
      } catch (_) {
        // The phone cannot tell.
      }
    }
    if (sharing == sharingWithoutSession) return;
    sharingWithoutSession = sharing && engine == null;
    notifyListeners();
  }

  /// Sent with every request: the administration shows which devices
  /// still run an older app.
  Future<void> _noteAppVersion() async {
    try {
      final info = await PackageInfo.fromPlatform();
      FamioApiClient.appVersion = '${info.version} ${Platform.operatingSystem}';
    } catch (_) {
      // Tests and unusual platforms: the server just does not know.
    }
    _appleModel = await appleDeviceModel();
    // iPhones installed from the Mac: the admins hear ahead of time.
    final end = await appProfileExpires();
    FamioApiClient.profileExpires = end?.toUtc().toIso8601String();
    if (end != profileExpires.value) {
      profileExpires.value = end;
      _reminders?.refresh();
    }
  }

  /// When iOS stops opening this app (see [appProfileExpires]).
  final profileExpires = ValueNotifier<DateTime?>(null);

  Future<void> _restoreSession() async {
    serverUrl = _prefs.getString('serverUrl');
    mapTileUrl = _prefs.getString('mapTileUrl');
    hiddenModules = {...?_prefs.getStringList('hiddenModules')};
    mailInboxAddress = _prefs.getString('mailInbox');
    familyHolidayRegion = parseHolidayRegion(_prefs.getString('holidayRegion'));
    familyCountry =
        FamilyCountry.parse(_prefs.getString('familyCountry')) ??
        FamilyCountry.de;
    // A restore without a server that did not finish (#641).
    if ((_prefs.getBool(_restoringKey) ?? false) ||
        (_prefs.getBool(localModeKey) ?? false)) {
      await _undoLocalRestore(await _supportDir());
    }
    if (!kIsWeb) await _loadLocalProfile();
    final meJson = _prefs.getString('me');
    if (_prefs.getBool(localModeKey) ?? false) {
      // Not here: the sign-in page says so (not an empty Famio).
      if (localDataMissing) return;
      if (_localProfile case final member?) {
        try {
          await _startLocalSession(member);
        } catch (e, stack) {
          // "Ohne Server starten" tries again with the same profile.
          debugPrint('Famio: local data not opened: $e\n$stack');
          notice = tr.localNotOpened;
        }
        return;
      }
      // Left from something else (a server account signed in since).
      await _prefs.remove(localModeKey);
    }
    final token = await vault.read('token');
    if (serverUrl != null && token != null && meJson != null) {
      final member = FamilyMember.fromJson((jsonDecode(meJson) as Map).cast());
      try {
        await _startSession(
          serverUrl!,
          token,
          member,
          pin: await vault.read('certPin'),
        );
      } catch (e, stack) {
        // Not a blank screen when the session cannot be resumed (#490):
        // the sign-in page, which says why.
        debugPrint('Famio: session not restored: $e\n$stack');
        notice = tr.appSessionNotResumed;
      }
    }
  }

  /// Without a system keyring: continue only after the user explicitly
  /// accepted that the token and local database key are stored in preferences.
  Future<void> allowInsecureVault() async {
    await _prefs.setBool(SecureVault.insecureFallbackPreference, true);
    vault = await SecureVault.open(_prefs);
    insecureVaultConsentRequired = false;
    await _restoreSession();
    notifyListeners();
  }

  /// The web app belongs to the server it was loaded from (`<server>/app/`).
  Future<void> _initWeb() async {
    vault = SecureVault.memory(_prefs);
    final page = pageUrl ?? Uri.base;
    final url = page
        .replace(query: '', fragment: '')
        .resolve('../')
        .toString()
        .replaceAll('?', '');
    serverUrl = url;
    final api = FamioApiClient(url);
    try {
      webServer = ResolvedServer(url, await api.health());
      panelMode = await api.panelMode();
      // Home Assistant signs in (ingress) or keeps the session (client
      // mode): no token in the browser. In a plain browser the session of
      // this tab survives a reload.
      final token = panelMode == 'browser' ? tabValue('famio.token') : null;
      api.token = token;
      final member = await api.me();
      await _startSession(url, token, member);
    } on ApiError catch (e) {
      if (e.status == 401) {
        setTabValue('famio.token', null);
      } else {
        notice = e.message;
      }
    } finally {
      api.close();
    }
    notifyListeners();
  }

  /// The browser may have renewed its push address, or someone else
  /// signed in: the server learns the current one and whose it is.
  Future<void> _renewWebPush(FamioApiClient api) async {
    try {
      final s = await currentWebPush();
      if (s == null) return;
      await api.subscribeWebPush(
        endpoint: s.endpoint,
        p256dh: s.p256dh,
        auth: s.auth,
        device: browserName,
      );
    } catch (_) {
      // Offline or push not available: next start.
    }
  }

  /// Finds the best way to reach the server at [input]:
  ///
  /// * `https://…` as given; a self-signed certificate is pinned after the
  ///   user confirmed its fingerprint ([trust]).
  /// * A home network address without scheme is tried with HTTPS on
  ///   [defaultTlsPort] first, then falls back to plain HTTP (older servers).
  /// * An internet name without scheme is tried with HTTPS.
  /// * Plain HTTP to internet addresses is refused.
  Future<ResolvedServer> resolveServer(
    String input, {
    required TrustCertificate trust,
  }) async {
    try {
      return await _resolveServer(input, trust: trust);
    } on ApiError catch (e) {
      // On an iPhone, the home network may need allowing first (#498).
      throw withLocalNetworkHint(e, input);
    }
  }

  Future<ResolvedServer> _resolveServer(
    String input, {
    required TrustCertificate trust,
  }) async {
    final uri = FamioApiClient.normalizeUrl(input);
    final explicitHttp = input.trim().toLowerCase().startsWith('http://');
    if (!input.contains('://') &&
        FamioApiClient.transportSecurity(uri) == TransportSecurity.insecure) {
      // A name on the internet without "https://": Famio is reached there
      // through HTTPS, on the port typed or the usual one (#498).
      final typed = Uri.parse('http://${input.trim()}').hasPort;
      return _resolveHttps(
        uri.replace(scheme: 'https', port: typed ? uri.port : 443),
        trust,
      );
    }
    if (uri.scheme == 'http' &&
        !explicitHttp &&
        FamioApiClient.transportSecurity(uri) ==
            TransportSecurity.localNetwork &&
        (uri.port == 8765 || uri.port == AppEnv.httpPort)) {
      final https = uri.replace(scheme: 'https', port: defaultTlsPort);
      try {
        return await _resolveHttps(https, trust);
      } on ApiError catch (e) {
        if (e.code == 'untrusted') rethrow;
        // No HTTPS port (older server or FAMIO_TLS_PORT=0): plain HTTP.
      }
    }
    if (uri.scheme == 'https') return _resolveHttps(uri, trust);
    final client = _client(uri.toString(), null);
    return ResolvedServer(uri.toString(), await client.health());
  }

  Future<ResolvedServer> _resolveHttps(Uri url, TrustCertificate trust) async {
    final fingerprint = await FamioApiClient.untrustedCertificate(url);
    if (fingerprint != null && !await trust(fingerprint)) {
      throw ApiError(0, 'untrusted', tr.appCertificateNotConfirmedConnection);
    }
    final client = _client(url.toString(), fingerprint);
    return ResolvedServer(
      url.toString(),
      await client.health(),
      pin: fingerprint,
    );
  }

  /// Passwords and family data never travel unencrypted over the internet:
  /// plain HTTP is only allowed to addresses in the home network.
  static FamioApiClient _client(String url, String? pin, {String? token}) {
    final uri = FamioApiClient.normalizeUrl(url);
    // The web app uses the connection of its own page.
    if (!kIsWeb &&
        FamioApiClient.transportSecurity(uri) == TransportSecurity.insecure) {
      throw ApiError(0, 'insecure', tr.appOverInternetOnlyEncrypted);
    }
    return FamioApiClient(url, token: token, pinnedCertificate: pin);
  }

  Future<void> signIn(
    ResolvedServer server,
    String username,
    String password,
  ) async {
    final result = await _client(
      server.url,
      server.pin,
    ).login(username: username, password: password, device: deviceName);
    await _startSession(
      server.url,
      result.token,
      result.member,
      pin: server.pin,
      fresh: true,
    );
  }

  /// Second login step after [TwoFactorRequired]: the code from the
  /// authenticator app or a recovery code.
  Future<void> signInTwoFactor(
    ResolvedServer server,
    String challenge,
    String code,
  ) async {
    final result = await _client(
      server.url,
      server.pin,
    ).loginTwoFactor(challenge: challenge, code: code);
    await _startSession(
      server.url,
      result.token,
      result.member,
      pin: server.pin,
      fresh: true,
    );
  }

  /// Signs in with a passkey of this device (web app). [options] come
  /// from the server before the tap: Safari only shows its prompt when it
  /// follows the tap directly. False if the user cancelled.
  Future<bool> signInPasskey(
    ResolvedServer server,
    Map<String, Object?> options,
  ) async {
    final credential = await usePasskey(options);
    if (credential == null) return false;
    final result = await _client(
      server.url,
      server.pin,
    ).loginWithPasskey(credential, device: deviceName);
    await _startSession(
      server.url,
      result.token,
      result.member,
      pin: server.pin,
      fresh: true,
    );
    return true;
  }

  /// A fresh challenge for [signInPasskey]; null where passkeys do not
  /// work (no HTTPS, inside Home Assistant, older server).
  Future<Map<String, Object?>?> passkeyLoginOptions(
    ResolvedServer server,
  ) async {
    if (!kIsWeb || panelMode != 'browser' || !passkeysSupported) return null;
    try {
      return await _client(server.url, server.pin).passkeyLoginOptions();
    } on ApiError {
      return null;
    }
  }

  /// Signs in with the single sign-on provider in the browser: [open]
  /// shows its page; Famio is polled until the browser part is done,
  /// [cancelled] returns true or ten minutes pass.
  Future<void> signInSso(
    ResolvedServer server, {
    required Future<void> Function(Uri url, String? code) open,
    required bool Function() cancelled,
  }) async {
    final api = _client(server.url, server.pin);
    final flow = await api.startSso(device: deviceName);
    await open(flow.url, flow.code);
    final end = DateTime.now().add(const Duration(minutes: 10));
    while (!cancelled() && DateTime.now().isBefore(end)) {
      await Future<void>.delayed(const Duration(seconds: 2));
      if (cancelled()) return;
      final result = await api.pollSso(flow);
      if (result != null) {
        await _startSession(
          server.url,
          result.token,
          result.member,
          pin: server.pin,
          fresh: true,
        );
        return;
      }
    }
    if (!cancelled()) {
      throw ApiError(0, 'sso_timeout', tr.appSigningThroughBrowserWas);
    }
  }

  /// Set when an admin made two-factor login mandatory and this device
  /// still has to set it up or confirm a code; the app shows nothing else.
  TwoFactorStatus? twoFactorGate;

  /// Asks the server whether this session may be used without a second
  /// factor (offline: keeps the current state).
  Future<void> refreshTwoFactor() async {
    final engine = this.engine;
    if (engine == null) return;
    try {
      final status = await engine.api.twoFactorStatus();
      final gate = status.setupNeeded || status.verifyNeeded ? status : null;
      if (this.engine != engine) return;
      final changed = (gate == null) != (twoFactorGate == null);
      twoFactorGate = gate;
      if (changed) {
        notifyListeners();
        if (gate == null) engine.sync();
      }
    } on ApiError {
      // Offline or an older server without two-factor login.
    }
  }

  /// First start of a fresh server: creates the admin account.
  /// An unauthenticated client for [server] (e.g. to check an invitation).
  static FamioApiClient clientFor(ResolvedServer server) =>
      _client(server.url, server.pin);

  /// Joins the family with an invitation and signs in.
  Future<void> joinWithInvite(
    ResolvedServer server, {
    required String code,
    required String username,
    required String password,
    String displayName = '',
  }) async {
    final result = await _client(server.url, server.pin).redeemInvite(
      code: code,
      username: username,
      password: password,
      displayName: displayName,
      device: deviceName,
    );
    await _startSession(
      server.url,
      result.token,
      result.member,
      pin: server.pin,
      fresh: true,
    );
  }

  /// Signs this device into the same account as the device that approved the
  /// short-lived pairing.
  Future<void> pairDevice(
    ResolvedServer server, {
    required String secret,
  }) async {
    final result = await _client(
      server.url,
      server.pin,
    ).redeemDevicePairing(secret: secret, device: deviceName);
    await _startSession(
      server.url,
      result.token,
      result.member,
      pin: server.pin,
      fresh: true,
    );
  }

  Future<void> setupServer(
    ResolvedServer server, {
    required String displayName,
    required String username,
    required String password,
    String? setupCode,
  }) async {
    final result = await _client(server.url, server.pin).setup(
      username: username,
      displayName: displayName,
      password: password,
      setupCode: setupCode,
      device: deviceName,
    );
    await _startSession(
      server.url,
      result.token,
      result.member,
      pin: server.pin,
      fresh: true,
    );
  }

  /// Switches a plain-HTTP home network session to the server's HTTPS port
  /// without signing in again.
  Future<void> encryptConnection({required TrustCertificate trust}) async {
    final current = serverUrl;
    final member = me;
    final token = await vault.read('token');
    if (current == null || member == null || token == null) return;
    final uri = Uri.parse(current);
    final server = await _resolveHttps(
      uri.replace(scheme: 'https', port: defaultTlsPort),
      trust,
    );
    // The session token must work over the new connection before switching.
    await _client(server.url, server.pin, token: token).me();
    await _stopSession();
    await _startSession(server.url, token, member, pin: server.pin);
  }

  /// The family's server moved to [input] (new address, same data, e.g.
  /// from Docker to a Proxmox container): switches over without signing in
  /// again. Fails if the server there does not know this session.
  Future<void> moveServer(
    String input, {
    required TrustCertificate trust,
  }) async {
    final member = me;
    final token = await vault.read('token');
    if (member == null || token == null) return;
    final server = await resolveServer(input, trust: trust);
    final FamilyMember there;
    try {
      there = await _client(server.url, server.pin, token: token).me();
    } on ApiError catch (e) {
      if (e.status != 401) rethrow;
      throw ApiError(401, 'unauthorized', tr.appServerDoesNotKnow);
    }
    if (there.id != member.id) {
      throw ApiError(409, 'other_member', tr.appYouSignedThereSomeone);
    }
    await _stopSession();
    await _startSession(server.url, token, there, pin: server.pin);
  }

  /// Offline with a pinned certificate: finds out whether the server now
  /// shows another key (at most once a minute).
  Future<void> _checkCertificate(String url, String pin) async {
    final last = _certificateChecked;
    if (last != null && DateTime.now().difference(last).inSeconds < 60) return;
    _certificateChecked = DateTime.now();
    try {
      final seen = await FamioApiClient.untrustedCertificate(Uri.parse(url));
      if (seen != null && seen != pin && serverUrl == url) {
        changedCertificate = seen;
        notifyListeners();
      }
    } on ApiError {
      // Server not reachable: nothing to decide.
    }
  }

  /// Pins the [changedCertificate] the user confirmed and reconnects.
  Future<void> acceptChangedCertificate() async {
    final pin = changedCertificate;
    final url = serverUrl;
    final member = me;
    final token = await vault.read('token');
    if (pin == null || url == null || member == null || token == null) return;
    // The session must work with the new key before switching.
    await _client(url, pin, token: token).me();
    changedCertificate = null;
    await _stopSession();
    await _startSession(url, token, member, pin: pin);
  }

  /// Signs out of this device. [notice]: why, shown on the sign-in page;
  /// the session is over already then (the account was deleted), so
  /// nothing is sent first.
  ///
  /// Otherwise a last sync sends what is still waiting. [proceed] then
  /// decides, told how many changes signing out would lose because they
  /// are still not on the server after it (0: nothing would be lost);
  /// false stays signed in (#337). Returns whether it signed out.
  Future<bool> signOut({
    String? notice,
    Future<bool> Function(int unsent)? proceed,
  }) {
    // Without a server signing out would delete everything (#635): only
    // [resetLocal], asked for in the settings.
    if (localMode) return Future.value(false);
    if (notice != null) return _signOut(notice: notice);
    // Tapped again while the first one still syncs or asks: the same one.
    return _signingOut ??= _signOut(
      proceed: proceed,
    ).whenComplete(() => _signingOut = null);
  }

  Future<bool>? _signingOut;

  Future<bool> _signOut({
    String? notice,
    Future<bool> Function(int unsent)? proceed,
  }) async {
    final engine = this.engine;
    if (engine == null || identical(_ending, engine)) return true;
    bool over() =>
        !identical(this.engine, engine) || identical(_ending, engine);
    if (notice == null) {
      await engine.sync(); // Last chance to push pending edits.
      if (over()) return true;
      if (engine.lastError?.isUnauthorized ?? false) {
        // The session ended elsewhere meanwhile.
        await _endedElsewhere(engine);
        return true;
      }
      // Also what the server held back although syncing worked (a file no
      // longer shared, a collection an older server does not know): it
      // would go with the database just as well (#557).
      final unsent = engine.unsentChanges;
      if (proceed != null && !await proceed(unsent)) return false;
      if (over()) return true;
    }
    await _endSession(engine, notice: notice, logout: notice == null);
    return true;
  }

  /// The server no longer knows this session (a new password on another
  /// device, "Überall abmelden"): what was not sent yet is kept for the
  /// same account's next sign-in here (#337). Of an account the server
  /// removed nothing is kept (#560).
  ///
  /// The phone's location sharing goes on: it has its own token, and
  /// ending it on the phone takes the parents' code, also when its app
  /// session was signed out on another device (#611). If that token ended
  /// too, the service stops at its next report by itself.
  /// An ended care access (#316) is like a removed account: nothing of it
  /// stays.
  Future<void> _endedElsewhere(SyncEngine engine) {
    final code = engine.lastError?.code;
    final removed = code == 'account_removed' || code == 'care_ended';
    return _endSession(
      engine,
      notice: code == 'care_ended'
          ? tr.careEndedNotice
          : removed
          ? tr.appAccountRemoved
          : tr.appSessionHasExpiredPlease,
      keepUnsent: !removed,
      keepSharing: !removed,
    );
  }

  Future<void> _endSession(
    SyncEngine engine, {
    String? notice,
    bool logout = false,
    bool keepUnsent = false,
    bool keepSharing = false,
  }) async {
    _ending = engine;
    final member = me;
    this.notice = notice;
    // Kept in the database, which keeps nothing else (#560): the same
    // account signing in again at this server sends them (#337). Without
    // any, it goes as always.
    final unsent = keepUnsent && !kIsWeb && member != null
        ? engine.unsentChanges
        : 0;
    final url = serverUrl;
    if (unsent > 0 && url != null) {
      final waiting = WaitingChanges(
        server: url,
        memberId: member!.id,
        username: member.username,
        count: unsent,
        since: DateTime.now(),
      );
      await waiting.save(_prefs);
      waitingChanges = waiting;
    }

    // This browser no longer gets the member's notices.
    final webPush = kIsWeb
        ? await stopWebPush().catchError((Object _) => null)
        : null;
    if (logout) {
      // Nobody keeps this device's busy times up to date from now on.
      await phoneCalendars.leave(engine);
      // Without a connection this would wait for the client's time limit,
      // twice; the session ends here regardless (#498).
      const limit = Duration(seconds: 5);
      try {
        if (webPush != null) {
          await engine.api.unsubscribeWebPush(webPush).timeout(limit);
        }
        await engine.api.logout().timeout(limit);
      } on ApiError {
        // Session is removed locally anyway.
      } on TimeoutException {
        // Likewise; the server lets the session expire.
      }
    }
    await _reminders?.clear();
    await notificationTaps.clear();
    // What was chosen here goes on when the same account signs in again
    // after its session ended elsewhere (#691).
    if (!keepUnsent) await phoneCalendars.forget(engine.memberId);
    // The member's kinds of notifications go with the session (#344).
    if (_noticeChoicesKey(engine) case final key?) await _prefs.remove(key);
    if (!kIsWeb) await HomeWidgetSync.clear();
    // Nothing of the family stays on the lock screen (#629).
    await live.detach().catchError((Object _) {});
    // Also the phone's notification service and its token.
    try {
      await ownPush?.detach();
    } catch (_) {
      // Not available on this platform.
    }
    // The browser's copy goes with the session, and the next one to sign
    // in here decides anew.
    if (kIsWeb) {
      engine.store.keepInBrowser(false);
      await _prefs.remove('web.keepData');
    }
    // Signing out ends location sharing on this phone as well, not a
    // session that ended elsewhere (see [_endedElsewhere]).
    try {
      if (!kIsWeb && !keepSharing) {
        await LocationSharing.disable(api: engine.api);
      }
    } catch (_) {
      // Not available on this platform.
    }
    final pruned = await _stopSession(keepOnlyUnsent: unsent > 0);
    // Nothing is uploaded any more: the plain copies of photos, scans and
    // files the pickers, the scanner and the share sheet left go (#515).
    if (!kIsWeb) unawaited(TemporaryCopies.clean(all: true));
    if (member != null && !kIsWeb) {
      final support = await _supportDir();
      if (unsent > 0 && !pruned) {
        // What else the device held would stay with them: they go too.
        waitingChanges = null;
        await WaitingChanges.forget(_prefs);
      }
      if (waitingChanges?.memberId != member.id) {
        deleteDeviceDatabase(support, WaitingChanges.databaseName(member.id));
      }
      deleteDeviceDatabase(support, DeviceDatabases.files(member.id));
      // Copies set aside that did not open go with the account (#561).
      deleteSetAside(support, WaitingChanges.databaseName(member.id));
      deleteSetAside(support, DeviceDatabases.files(member.id));
    }
    await vault.write('token', null);
    await vault.write('certPin', null);
    if (kIsWeb) setTabValue('famio.token', null);
    await _prefs.remove('me');
    me = null;
    // A tapped notification of the old session opens nothing later.
    openRequest.value = null;
    lock.signedOut();
    certificatePin = null;
    changedCertificate = null;
    twoFactorGate = null;
    if (identical(_ending, engine)) _ending = null;
    notifyListeners();
    if (keepSharing) await checkSharingWithoutSession();
  }

  /// Kept changes (#337) at the start: older than [WaitingChanges.keptFor],
  /// or without their database, they go.
  Future<void> _checkWaitingChanges() async {
    final waiting = WaitingChanges.read(_prefs);
    if (waiting == null) return;
    final support = await _supportDir();
    if (!waiting.expired(DateTime.now()) &&
        File(waiting.database(support)).existsSync()) {
      waitingChanges = waiting;
      return;
    }
    await WaitingChanges.forget(_prefs);
    deleteDeviceDatabase(
      support,
      WaitingChanges.databaseName(waiting.memberId),
    );
  }

  /// A signing in: the same account at the same server takes the kept
  /// changes over, its database opens with them and the first sync sends
  /// them; anyone else's sign-in deletes them (#337).
  Future<void> _settleWaitingChanges(
    String support,
    String server,
    String memberId,
  ) async {
    final waiting = waitingChanges;
    if (waiting == null) return;
    waitingChanges = null;
    await WaitingChanges.forget(_prefs);
    if (!waiting.belongsTo(server, memberId)) {
      deleteDeviceDatabase(
        support,
        WaitingChanges.databaseName(waiting.memberId),
      );
    }
  }

  /// "Verwerfen" on the sign-in page: the kept changes go for good.
  Future<void> discardWaitingChanges() async {
    final waiting = waitingChanges;
    if (waiting == null) return;
    waitingChanges = null;
    await WaitingChanges.forget(_prefs);
    // Nobody is signed in while there are any: the database is unused.
    deleteDeviceDatabase(
      await _supportDir(),
      WaitingChanges.databaseName(waiting.memberId),
    );
    notifyListeners();
  }

  /// [keepOnlyUnsent]: the database keeps only what was not sent yet
  /// ([SyncEngine.keepOnlyUnsent]); returns whether that worked.
  Future<bool> _stopSession({bool keepOnlyUnsent = false}) async {
    final engine = this.engine;
    if (engine == null) return false;
    // Dialogs and sheets above the home shell need the session (a sign-out
    // from another device can come while one is open): they go first, at
    // once, as a closing animation would build them again without it.
    openRoutes.closeAll();
    chatDrafts.clear();
    phoneCalendars.detach();
    pocketMoney.stop();
    this.engine = null;
    notifyListeners();
    await engine.dispose();
    // An automatic backup reads the databases closed below (#711).
    if (engine.local) await autoBackup.stop();
    var pruned = false;
    if (keepOnlyUnsent) {
      try {
        engine.keepOnlyUnsent();
        pruned = true;
      } catch (_) {
        // Then the database goes as a whole (see [_endSession]).
      }
    }
    engine.store.close();
    files
      ?..clearTemp()
      ..close();
    files = null;
    return pruned;
  }

  /// [fresh]: signed in just now (password, passkey, SSO, pairing, setup).
  /// That is proof enough, also after a trip to a password manager or the
  /// authenticator on the way; a restored session stays locked.
  Future<void> _startSession(
    String url,
    String? token,
    FamilyMember member, {
    String? pin,
    bool fresh = false,
  }) async {
    // The id becomes part of file names here, and of a folder to delete.
    // Famio servers hand out UUIDs; anything else is refused (#647).
    if (!DeviceDatabases.isAccountId(member.id)) {
      throw ApiError(0, 'invalid_response', ClientTexts.unexpectedAnswer(200));
    }
    final normalized = kIsWeb
        ? url
        : FamioApiClient.normalizeUrl(url).toString();
    if (!kIsWeb) {
      await _prefs.setString('serverUrl', normalized);
      await _prefs.setString('me', jsonEncode(member.toJson()));
      // A server's account is never opened as Famio without a server. The
      // data of that stays, with its own profile ([localProfileKey]).
      await _prefs.remove(localModeKey);
      if (localDataMissing) {
        await _forgetLocalProfile();
      } else if (_localProfile case final local?) {
        await _prefs.setString(localProfileKey, jsonEncode(local.toJson()));
      }
    }
    await vault.write('token', token);
    await vault.write('certPin', pin);
    if (kIsWeb && panelMode == 'browser') setTabValue('famio.token', token);

    // Local copy and file cache are encrypted with a key from the keystore
    // (the web app keeps them in memory, the records on request also as an
    // encrypted copy in the browser).
    final key = kIsWeb ? null : await vault.deviceKey();
    final support = kIsWeb ? '' : await _supportDir();
    if (!kIsWeb) await _settleWaitingChanges(support, normalized, member.id);
    final path = p.join(support, WaitingChanges.databaseName(member.id));
    final keep = kIsWeb && keepWebData;
    // Phones keep the key in the keystore of this one device, which a
    // backup does not take along: a copy restored onto another phone, met
    // by a key just made, is unreadable for good and starts anew from the
    // server. Anything else that does not open (a damaged file, another
    // version's) is set aside, not deleted, and the app starts anew (#490).
    final phone = !kIsWeb && (Platform.isIOS || Platform.isAndroid);
    final unreadable = kIsWeb
        ? UnreadableDatabase.fail
        : phone && vault.deviceKeyCreated
        ? UnreadableDatabase.reset
        : UnreadableDatabase.setAside;
    final store = keep
        ? await LocalStore.openWithBrowserCopy(path)
        : LocalStore.open(path, hexKey: key, unreadable: unreadable);
    if (kIsWeb) {
      if (keep) {
        store.keepInBrowser(true);
      } else {
        // A copy from before, when this browser still kept one.
        unawaited(LocalStore.deleteBrowserCopy(path).catchError((Object _) {}));
      }
    }
    final api = FamioApiClient(
      normalized,
      // "panel": Home Assistant's proxy holds the real session.
      token: token == 'panel' ? null : token,
      pinnedCertificate: pin,
    );
    final engine = SyncEngine(store: store, api: api, memberId: member.id);
    engine.statusChanges.listen((status) {
      if (status.state == SyncState.unauthorized &&
          this.engine == engine &&
          !identical(_ending, engine)) {
        _endedElsewhere(engine);
      }
      if (status.state == SyncState.offline && pin != null) {
        _checkCertificate(normalized, pin);
      }
      if (status.state == SyncState.offline &&
          (engine.lastError?.code.startsWith('two_factor') ?? false)) {
        refreshTwoFactor();
      }
    });
    engine.changes.listen((changed) {
      if (changed.contains('members')) {
        _refreshMe();
        // Admins may have switched areas on or off (server settings).
        _loadConfig(api);
      }
      if (changed.contains(Collections.places) && this.engine == engine) {
        // iOS keeps low-power geofences for the family's places. This is a
        // no-op on Android, whose service already receives regular fixes.
        LocationSharing.updateRegions(engine.places).catchError((Object _) {});
      }
    });

    // Plain cache folder of version 0.5: now an encrypted database.
    if (!kIsWeb) {
      final legacyCache = Directory(p.join(support, 'files_${member.id}'));
      if (legacyCache.existsSync()) legacyCache.deleteSync(recursive: true);
    }
    final cachePath = p.join(support, DeviceDatabases.files(member.id));
    try {
      files = FileCache.open(
        cachePath,
        api,
        hexKey: key,
        tempDir: kIsWeb ? '' : await _openedFilesDir(),
        unreadable: unreadable,
      )..clearTemp();
    } catch (_) {
      store.close();
      rethrow;
    }
    // Set aside: what this device had not sent yet is gone from view.
    if (takeSetAsideDatabases().isNotEmpty) {
      localDataSetAside = true;
    }
    // Copies set aside for other accounts, or long ago, go (#561). Only a
    // signed-in device has any: signing out deletes its account's.
    if (!kIsWeb) {
      pruneSetAside(support, now: DateTime.now(), memberId: member.id);
    }
    // Nor does an iPhone's backup take the copies along, with the journal
    // files they have while open.
    for (final file in [path, cachePath]) {
      for (final suffix in const ['', '-wal', '-shm']) {
        unawaited(excludeFromBackup('$file$suffix'));
      }
    }
    serverUrl = normalized;
    certificatePin = pin;
    if (fresh) lock.signedIn();
    me = member;
    notice = null;
    // Signed in: the sharing of this phone goes with the session again
    // (see [LocationSharing.refresh] below).
    sharingWithoutSession = false;
    this.engine = engine..start();
    _sessionOpened();
    // After the first sync, move older child records to guardian-only.
    engine.statusChanges
        .firstWhere(
          (s) =>
              (s.state == SyncState.idle || s.state == SyncState.attention) &&
              s.lastSync != null,
        )
        .then((_) {
          if (this.engine == engine) engine.applyChildVisibility();
        })
        .catchError((Object _) {});

    if (kIsWeb) {
      // No widgets or location sharing in the browser; notifications only
      // through Web Push (see PushSettingsScreen). A tapped one opens what
      // it is about (#385).
      if (NoticeTarget.decode(takeWebOpenRequest()) case final target?) {
        openRequest.value = target;
      }
      _webTaps ??= webOpenRequests.listen((text) {
        if (NoticeTarget.decode(text) case final target?) {
          openRequest.value = target;
        }
      });
      _loadConfig(api);
      refreshTwoFactor();
      if (panelMode == 'browser') _renewWebPush(api);
      return;
    }

    // Own push starts at once; the reminders follow.
    final push = ownPush ??= OwnPush(
      _prefs,
      show: (notice, {required details}) async {
        await _reminders?.showNotice(notice, details: details);
        // "Handy klingeln lassen": the siren for half a minute (iPhone
        // and desktops while Famio runs; Android does it natively).
        if (notice.tag == ringTag) {
          await SosDevice.startSiren();
          Timer(const Duration(seconds: 30), SosDevice.stopSiren);
        }
      },
    );
    push
        .attach(
          api,
          serverUrl: normalized,
          pin: pin,
          device: deviceName,
          memberId: member.id,
        )
        .catchError((Object _) {});
    await _setUpReminders(engine, ownPushActive: () => push.active);
    // Signed out meanwhile, here or from another device: neither the widget
    // nor the location sharing may follow the ended session (#663).
    if (this.engine != engine) return;
    _loadQuietHours(api);
    unawaited(reloadNoticeChoices());
    _reminders?.attach(engine);
    _loadConfig(api);
    refreshTwoFactor();
    HomeWidgetSync.attach(engine);
    live.attach(engine);
    unawaited(phoneCalendars.attach(engine));
    // A sharing phone follows the server address (e.g. after "encrypt")
    // and this session (#610); of another account it ends (#611).
    LocationSharing.refresh(
      serverUrl: normalized,
      certificatePin: pin,
      device: deviceName,
      memberId: member.id,
      api: api,
      places: engine.places,
    ).catchError((Object _) {});
  }

  /// The notifications this device makes itself, for [engine]'s session.
  Future<void> _setUpReminders(
    SyncEngine engine, {
    required bool Function() ownPushActive,
  }) async {
    ReminderService.onTapped = notificationTaps.add;
    _reminders ??= await ReminderService.create(_prefs);
    _taps ??= ReminderService.taps.listen((t) => openRequest.value = t);
    // Started by tapping one of them.
    if (await _reminders?.launchTarget() case final target?) {
      openRequest.value = target;
    }
    _reminders?.ownPushActive = ownPushActive;
    _reminders?.quietHours = () => quietHours;
    _reminders?.noticeChoices = () => noticeChoices;
    _reminders?.weekPreview = () => weekPreview;
    _reminders?.departure = () => departureMode;
    _reminders?.dayPreview = () => dayPreview;
    _reminders?.subscriptions = () =>
        !hiddenModules.contains(ServerSettings.subscriptionsModule) &&
        !hiddenModules.contains(FamioSection.budget.name);
    _reminders?.profileExpires = () => profileExpires.value;
    _reminders?.signingKey = vault.reminderKey;
    _reminders?.onPlanned = (count) =>
        notifications.plannedReminders.value = count;
    // Only looks: the question comes where a notification is needed.
    unawaited(notifications.refresh());
    _reminders?.dayWeather = () {
      final weather = WeatherService(_prefs);
      final place = weatherPlace(engine.places);
      return weather.enabled && place != null ? weather.cached(place) : null;
    };
  }

  /// Server settings for the apps; kept for offline use.
  Future<void> _loadConfig(FamioApiClient api) async {
    try {
      final config = await api.config();
      mapTileUrl = config['mapTileUrl'] as String?;
      hiddenModules = {...?(config['hiddenModules'] as List?)?.cast<String>()};
      await _prefs.setStringList('hiddenModules', hiddenModules.toList());
      // Older servers send nothing: no mails in the inbox.
      final mail = config['mailInbox'];
      mailInboxAddress = mail is Map ? '${mail['address'] ?? ''}' : null;
      if (mailInboxAddress case final address?) {
        await _prefs.setString('mailInbox', address);
      } else {
        await _prefs.remove('mailInbox');
      }
      familyHolidayRegion = parseHolidayRegion(config['holidayRegion']);
      if (familyHolidayRegion == null) {
        await _prefs.remove('holidayRegion');
      } else {
        await _prefs.setString('holidayRegion', familyHolidayRegion!.code);
      }
      // Older servers send no country: Germany.
      familyCountry =
          FamilyCountry.parse(config['country']) ?? FamilyCountry.de;
      await _prefs.setString('familyCountry', familyCountry.code);
      if (mapTileUrl == null) {
        await _prefs.remove('mapTileUrl');
      } else {
        await _prefs.setString('mapTileUrl', mapTileUrl!);
      }
      notifyListeners();
    } on ApiError {
      // Offline or older server: keep the stored value.
    }
  }

  /// Picks up changes to the own profile (name, admin flag) from the server.
  void _refreshMe() {
    final engine = this.engine;
    if (engine == null) return;
    final fresh = engine.allMembers.where((m) => m.id == me?.id).firstOrNull;
    if (fresh == null) return;
    me = fresh;
    if (!kIsWeb) _prefs.setString('me', jsonEncode(fresh.toJson()));
    notifyListeners();
  }

  /// For tests: the folder that takes the device databases and copies
  /// instead of the app's own (which needs the platform).
  @visibleForTesting
  static String? debugSupportDir;

  /// One database per member, so accounts on a shared device never mix.
  static Future<String> _supportDir() async {
    if (debugSupportDir case final dir?) return dir;
    final dir = await getApplicationSupportDirectory();
    await dir.create(recursive: true);
    return dir.path;
  }

  static String? _appleModel;

  /// Name of this device as shown in the device lists.
  static String get deviceName {
    if (kIsWeb) return 'Web';
    try {
      final host = Platform.localHostname;
      // Newer iOS versions name every device "localhost".
      final name = host.isEmpty || host == 'localhost'
          ? (_appleModel ?? host)
          : host;
      return '${Platform.operatingSystem} ($name)';
    } catch (_) {
      return Platform.operatingSystem;
    }
  }
}

/// Provides [AppState] to the widget tree and rebuilds dependents on change.
class AppScope extends InheritedNotifier<AppState> {
  const AppScope({super.key, required AppState state, required super.child})
    : super(notifier: state);

  static AppState of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppScope>()!.notifier!;

  /// Like [of], but without rebuilding on change; for callbacks and initState.
  static AppState read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<AppScope>()!.notifier!;

  /// The sync engine of the signed-in session. Only valid below the home
  /// shell, which is only shown while signed in.
  static SyncEngine engineOf(BuildContext context) => of(context).engine!;
}

/// Keeps track of the routes of a navigator, to close them all at once.
class OpenRoutes extends NavigatorObserver {
  final _routes = <Route<dynamic>>[];

  /// Removes every route above the first, without their animations.
  void closeAll() {
    final navigator = this.navigator;
    if (navigator == null) return;
    for (final route in _routes.reversed.toList()) {
      if (!route.isFirst && route.isActive) navigator.removeRoute(route);
    }
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _routes.add(route);

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _routes.remove(route);

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _routes.remove(route);

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    _routes.remove(oldRoute);
    if (newRoute != null) _routes.add(newRoute);
  }
}
