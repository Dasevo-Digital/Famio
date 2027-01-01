import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:famio_client/famio_client.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/timezone.dart' as tz;

import '../data/concerns.dart';
import '../data/birthdays.dart';
import '../data/country.dart';
import '../data/family_data.dart';
import '../data/family_extras.dart';
import '../data/kids_logic.dart';
import '../data/pregnancy_logic.dart';
import '../data/school_bag.dart';
import '../data/deadlines.dart';
import '../data/reminder_targets.dart';
import '../data/loans.dart';
import '../data/waste.dart';
import '../data/day_preview.dart';
import '../data/departures.dart';
import '../data/week_preview.dart';
import '../format.dart';
import '../location/location_sharing.dart';
import '../platform/shown_notices.dart';
import '../push/own_push.dart';
import '../environment.dart';
import '../l10n.dart';
import '../weather/weather.dart';

/// Turns calendar and task reminders into local notifications on this device.
///
/// Android, iOS, macOS and Windows get scheduled notifications that also fire
/// while the app is closed. Linux cannot schedule, so there a timer shows the
/// next reminder while the app is running.
class ReminderService {
  ReminderService._(this._plugin, this._prefs);

  /// Returns null where notifications are unavailable (web, tests, errors).
  ///
  /// Starting asks nobody whether Famio may notify (#503): that question
  /// comes where a notification is needed (see askForNotifications).
  /// Planned without the permission, reminders just do not show; once
  /// allowed they are planned again where the system dropped them (see
  /// [_systemPlanned]).
  static Future<ReminderService?> create(SharedPreferences prefs) async {
    if (kIsWeb) return null;
    // The iPhone test variant goes without: its tests need no reminders,
    // and a question of iOS (which a simulator cannot answer) would keep
    // the app inactive for good.
    if (AppEnv.isE2e && defaultTargetPlatform == TargetPlatform.iOS) {
      return null;
    }
    final plugin = FlutterLocalNotificationsPlugin();
    try {
      final ok = await plugin.initialize(
        onDidReceiveNotificationResponse: _tapped,
        settings: InitializationSettings(
          android: AndroidInitializationSettings('@mipmap/ic_launcher'),
          // The plugin would ask right away by default.
          iOS: DarwinInitializationSettings(
            requestAlertPermission: false,
            requestBadgePermission: false,
            requestSoundPermission: false,
          ),
          macOS: DarwinInitializationSettings(
            requestAlertPermission: false,
            requestBadgePermission: false,
            requestSoundPermission: false,
          ),
          linux: LinuxInitializationSettings(defaultActionName: tr.commonOpen),
          windows: WindowsInitializationSettings(
            appName: AppEnv.appName,
            appUserModelId: AppEnv.isDev
                ? 'de.status403.famio.dev'
                : 'de.status403.famio',
            guid: '5b0c7a3e-2f7d-4f5e-9a57-3c1d0d2f6e41',
          ),
        ),
      );
      // Apple's platforms answer whether the person allowed notifications,
      // which nobody was asked yet.
      if (ok == false && !_apple) return null;
      final android = plugin
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >();
      final exact = await android?.canScheduleExactNotifications() ?? false;
      return ReminderService._(plugin, prefs).._exactAlarms = exact;
    } catch (e) {
      debugPrint(tr.remindersNotificationsNotAvailableError(e));
      return null;
    }
  }

  final FlutterLocalNotificationsPlugin _plugin;
  final SharedPreferences _prefs;
  var _exactAlarms = false;

  static bool get _apple =>
      defaultTargetPlatform == TargetPlatform.iOS ||
      defaultTargetPlatform == TargetPlatform.macOS;

  /// What tapped notifications open (#385), while the app runs; see
  /// [launchTarget] for the one that started it.
  static Stream<NoticeTarget> get taps => _taps.stream;
  static final _taps = StreamController<NoticeTarget>.broadcast();

  /// Hears of every tapped notification that reached Famio, also of one
  /// that opens nothing (#666); [started]: the tap started the app.
  static void Function({required bool target, bool started})? onTapped;

  static void _tapped(NotificationResponse response) {
    final target = NoticeTarget.decode(response.payload);
    onTapped?.call(target: target != null);
    if (target != null) _taps.add(target);
  }

  /// What the notification opens that started the app, once.
  Future<NoticeTarget?> launchTarget() async {
    if (_launchTaken) return null;
    _launchTaken = true;
    try {
      final details = await _plugin.getNotificationAppLaunchDetails();
      if (details == null || !details.didNotificationLaunchApp) return null;
      final target = NoticeTarget.decode(details.notificationResponse?.payload);
      onTapped?.call(target: target != null, started: true);
      return target;
    } catch (_) {
      return null;
    }
  }

  var _launchTaken = false;

  /// What tapping [r] opens, as the notification keeps it.
  String? _payload(DueReminder r) {
    final engine = _engine;
    return engine == null ? null : reminderTarget(r, engine)?.encode();
  }

  static const _window = Duration(days: 14);
  static const _maxScheduled = 48;
  static const _prefsKey = 'reminders.scheduled';

  static NotificationDetails get _details => NotificationDetails(
    android: AndroidNotificationDetails(
      'reminders',
      tr.remindersChannel,
      channelDescription: tr.remindersEventsTasks,
      importance: Importance.high,
      priority: Priority.high,
      // Lock screen shows only "Famio", not e.g. a child's check-up.
      visibility: NotificationVisibility.private,
      groupKey: ShownNotices.group,
    ),
    iOS: DarwinNotificationDetails(),
    macOS: DarwinNotificationDetails(),
    linux: LinuxNotificationDetails(),
    windows: WindowsNotificationDetails(),
  );

  /// True while this device gets Famio's own push notifications.
  bool Function()? ownPushActive;

  /// Whether this device shows the week ahead on Sunday evening.
  bool Function()? weekPreview;

  /// How this person travels for departure reminders; null when off.
  TripMode? Function()? departure;

  /// Minutes after midnight for the morning overview, null when off.
  int? Function()? dayPreview;

  /// Whether the family keeps track of subscriptions.
  bool Function()? subscriptions;

  /// The cached forecast at home for the morning overview, if any.
  WeatherForecast? Function()? dayWeather;

  /// When iOS stops opening this app (a build from the Mac), if it does.
  DateTime? Function()? profileExpires;

  /// This device's key for the signatures of planned reminders, from the
  /// system keystore (#514).
  Future<String?> Function()? signingKey;
  List<int>? _key;

  /// Without the keystore: a key of this run of the app only, kept in
  /// memory. Its signatures tell nobody anything either; after the next
  /// start they no longer match, and everything is planned anew once.
  static final _runKey = [
    for (var i = 0; i < 32; i++) Random.secure().nextInt(256),
  ];

  Future<List<int>> _signatureKey() async {
    if (_key case final key?) return key;
    try {
      final hex = await signingKey?.call();
      if (hex == null || hex.length < 32) return _runKey;
      return _key = [
        for (var i = 0; i + 1 < hex.length; i += 2)
          int.parse(hex.substring(i, i + 2), radix: 16),
      ];
    } catch (_) {
      // The keystore is busy: the next planning tries again.
      return _runKey;
    }
  }

  /// How many notifications were planned, each time they are (#503).
  ValueChanged<int>? onPlanned;

  /// Plans again, e.g. after a setting changed.
  void refresh() => _reschedule();

  /// A kitchen timer of the cooking mode ([slot] 0–99): rings at [at] also
  /// while Famio is in the background (not on Linux, which cannot plan).
  Future<void> scheduleTimer(
    int slot,
    DateTime at, {
    required String title,
    required String body,
  }) async {
    if (!_canSchedule) return;
    _timers[slot] = (at: at, title: title, body: body);
    await _planTimer(slot);
  }

  Future<void> cancelTimer(int slot) {
    _timers.remove(slot);
    return _unplan(_timerId(slot));
  }

  /// The kitchen timers running, to plan one again that the system did not
  /// take (see [_systemPlanned]).
  final _timers = <int, ({DateTime at, String title, String body})>{};

  static int _timerId(int slot) => 900000 + slot;

  Future<void> _planTimer(int slot) async {
    final timer = _timers[slot];
    if (timer == null) return;
    await _plan(
      id: _timerId(slot),
      at: timer.at,
      title: timer.title,
      body: timer.body,
    );
    // Stopped in the meantime.
    if (!_timers.containsKey(slot)) await _unplan(_timerId(slot));
  }

  /// The test reminder of the notification settings (#666): planned like
  /// any other, it shows whether reminders come on this device; tapping it
  /// opens those settings again, where the tap then stands. A second one
  /// replaces the first. Linux shows it while Famio runs, as all reminders.
  Future<void> scheduleTest() async {
    final title = tr.reminderTestTitle;
    final body = tr.reminderTestBody;
    final payload = const NoticeTarget.page(
      NoticeTarget.notifications,
    ).encode();
    if (_canSchedule) {
      _testPlanned = true;
      await _plan(
        id: _testId,
        at: DateTime.now().add(testDelay),
        title: title,
        body: body,
        payload: payload,
      );
      return;
    }
    _test?.cancel();
    _test = Timer(
      testDelay,
      () => _show(
        id: _testId,
        title: title,
        body: body,
        notificationDetails: _details,
        payload: payload,
      ),
    );
  }

  static const testDelay = Duration(seconds: 30);
  static const _testId = 900200;
  Timer? _test;
  var _testPlanned = false;

  /// Android keeps what it plans in Famio's own encrypted store: the
  /// plugin would put title and text – a child's name, a medicine – into
  /// plain preferences (#609).
  static const _native = MethodChannel('famio/reminders');
  bool get _nativeAlarms =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  static const _nativeKey = 'reminders.native';

  /// Plans one notification at [at].
  Future<void> _plan({
    required int id,
    required DateTime at,
    required String title,
    required String body,
    String? payload,
  }) async {
    if (_nativeAlarms) {
      try {
        final kept = await _native.invokeMethod<bool>('schedule', {
          'id': id,
          'at': at.millisecondsSinceEpoch,
          'title': title,
          'body': body,
          'target': payload,
          'exact': _exactAlarms,
        });
        if (kept == true) return;
      } on PlatformException catch (_) {
      } on MissingPluginException catch (_) {}
      // Not kept encrypted (storage full, the keystore): planned by the
      // plugin after all, but without what it is about.
      title = AppEnv.appName;
      body = tr.remindersOpenFamioDetails;
    }
    await _plugin.zonedSchedule(
      id: id,
      // Plain UTC instants: we expand repetitions ourselves, so the
      // platform never needs to know the local time zone.
      scheduledDate: tz.TZDateTime.from(at.toUtc(), tz.UTC),
      notificationDetails: _details,
      androidScheduleMode: _exactAlarms
          ? AndroidScheduleMode.exactAllowWhileIdle
          : AndroidScheduleMode.inexactAllowWhileIdle,
      title: title,
      body: body,
      payload: payload,
    );
  }

  /// Takes a planned notification back, wherever it was planned.
  Future<void> _unplan(int id) async {
    if (_nativeAlarms) {
      try {
        await _native.invokeMethod<void>('cancel', {'id': id});
      } on PlatformException catch (_) {
      } on MissingPluginException catch (_) {}
    }
    await _plugin.cancel(id: id);
  }

  /// Once on Android: what an older Famio planned with the plugin (in
  /// plain text) is taken back and planned again in the encrypted store.
  Future<void> _moveToNative() async {
    if (!_nativeAlarms || (_prefs.getBool(_nativeKey) ?? false)) return;
    try {
      for (final r in await _plugin.pendingNotificationRequests()) {
        await _plugin.cancel(id: r.id);
      }
    } catch (_) {
      return; // Next time.
    }
    await _prefs.remove(_prefsKey);
    await _prefs.setBool(_nativeKey, true);
  }

  /// The member's quiet time (see QuietHours); reminders the member set
  /// themselves stay loud.
  QuietHours Function()? quietHours;

  /// The kinds of notifications the member switched off (#344): also those
  /// this device shows itself without Famio's own push (chat, places).
  /// Reminders the member set themselves follow none of them.
  NoticeChoices Function()? noticeChoices;

  /// Those without a kind (a request to be picked up) always come.
  bool _wanted(NoticeCategory? category) =>
      noticeChoices?.call().allows(category) ?? true;

  bool _quiet({bool place = false}) {
    final quiet = quietHours?.call();
    if (quiet == null || (place && quiet.placesLoud)) return false;
    return quiet.isQuietAt(DateTime.now());
  }

  /// A notification of Famio's own push (see OwnPush).
  Future<void> showNotice(Notice notice, {required bool details}) => _show(
    id: 800000 + notice.id % 100000,
    title: details ? notice.title : AppEnv.appName,
    body: details ? notice.body : notice.brief,
    payload: notice.target?.encode(),
    notificationDetails: notice.alarm
        ? _alarmDetails
        : notice.quiet
        ? _quietDetails
        : _chatDetails,
  );

  /// Shows one now; on Android it joins the bundle of Famio's
  /// notifications (#667), an emergency stands on its own.
  Future<void> _show({
    required int id,
    required String title,
    required String body,
    required NotificationDetails notificationDetails,
    String? payload,
  }) async {
    await _plugin.show(
      id: id,
      title: title,
      body: body,
      notificationDetails: notificationDetails,
      payload: payload,
    );
    if (notificationDetails.android?.groupKey == ShownNotices.group) {
      await ShownNotices.posted(id);
    }
  }

  SyncEngine? _engine;
  StreamSubscription<Set<String>>? _sub;
  Timer? _debounce;
  Timer? _refresh;
  Timer? _next;
  final _shown = <String>{};
  Future<void> _pending = Future.value();

  // The target platform, not the host's: the same in the app, but tests of
  // another platform then behave like it on a Linux CI machine too.
  bool get _canSchedule => defaultTargetPlatform != TargetPlatform.linux;

  void attach(SyncEngine engine) {
    detach();
    _engine = engine;
    _chatSeen = DateTime.now();
    _placesSeen = DateTime.now();
    _sub = engine.changes.listen((changed) {
      // With Famio's own push the server tells about these (see OwnPush).
      final ownPush = ownPushActive?.call() ?? false;
      if (changed.contains(Collections.chatMessages) && !ownPush) {
        _notifyChat(engine);
      }
      if (changed.contains(Collections.locationAlerts) && !ownPush) {
        _notifyPlaces(engine);
      }
      if (changed.any(_scheduledCollections.contains)) {
        _debounce?.cancel();
        _debounce = Timer(const Duration(seconds: 2), _reschedule);
      }
    });
    // Extend the scheduling window as time passes.
    _refresh = Timer.periodic(const Duration(hours: 6), (_) => _reschedule());
    _reschedule();
  }

  void detach() {
    _sub?.cancel();
    _debounce?.cancel();
    _refresh?.cancel();
    _next?.cancel();
    _engine = null;
  }

  /// Removes everything scheduled for the signed-out member.
  Future<void> clear() async {
    detach();
    await _pending;
    for (final id in _scheduled().keys) {
      await _unplan(id);
    }
    _test?.cancel();
    if (_testPlanned) await _unplan(_testId);
    _testPlanned = false;
    if (_nativeAlarms) {
      try {
        await _native.invokeMethod<void>('cancelAll');
      } on PlatformException catch (_) {
      } on MissingPluginException catch (_) {}
    }
    await _prefs.remove(_prefsKey);
  }

  /// Serialised so overlapping triggers cannot interleave cancel/schedule.
  void _reschedule() => _pending = _pending
      .then((_) => _apply())
      .catchError(
        (Object e) => debugPrint(tr.remindersPlanningRemindersFailedError(e)),
      );

  Future<void> _apply() async {
    final engine = _engine;
    if (engine == null) return;
    final now = DateTime.now();
    final due = [
      for (final (name, source) in _reminderSources(engine, now)) ...[
        ..._safely(name, source),
      ],
    ]..sort((a, b) => a.at.compareTo(b.at));
    if (due.length > _maxScheduled) due.removeRange(_maxScheduled, due.length);
    onPlanned?.call(due.length);
    if (_canSchedule) {
      await _schedule(due);
    } else {
      _armTimer(due);
    }
  }

  /// Where this device's reminders come from, each by itself (see
  /// [_safely]): one that fails (a broken record) costs only its own.
  List<(String, List<DueReminder> Function())> _reminderSources(
    SyncEngine engine,
    DateTime now,
  ) {
    final to = now.add(_window);
    return [
      (
        'events',
        () => upcomingReminders(
          events: engine.events,
          tasks: const [],
          memberId: engine.memberId,
          from: now,
          to: to,
          limit: _maxScheduled,
          concerns: engine.concernsMe,
          forWhom: engine.forWhom,
        ),
      ),
      (
        'tasks',
        () => upcomingReminders(
          events: const [],
          tasks: [
            for (final task in engine.tasks)
              if (engine.effectiveTaskAssignees(
                    task,
                    task.remindAt ?? task.due ?? now,
                  )
                  case final assignees
                  when task.assigneeIds.isEmpty || assignees.isNotEmpty)
                task.copyWith(assigneeIds: assignees),
          ],
          memberId: engine.memberId,
          from: now,
          to: to,
          limit: _maxScheduled,
          concerns: engine.concernsMe,
          forWhom: engine.forWhom,
        ),
      ),
      (
        'family',
        () => familyReminders(
          engine,
          from: now,
          to: to,
          subscriptions: subscriptions?.call() ?? true,
        ),
      ),
      (
        'departure',
        () => departureReminders(engine, departure?.call(), from: now, to: to),
      ),
      (
        'day',
        () => [
          if (dayPreview?.call() case final minutes?)
            for (final (at, day) in dayPreviewTimes(
              engine.calendar.local(now),
              engine.calendar.local(to),
              minutes,
            ))
              if (buildDayPreview(engine, day, weather: dayWeather?.call())
                  case final p?)
                DueReminder(
                  key: 'day:${dayKey(day)}',
                  at: at,
                  title: p.title,
                  body: p.body,
                ),
        ],
      ),
      // A day and three hours before this iPhone's Famio stops opening.
      (
        'profile',
        () => [
          if (profileExpires?.call() case final end?)
            for (final before in const [Duration(days: 1), Duration(hours: 3)])
              DueReminder(
                key: 'profile:${end.millisecondsSinceEpoch}:${before.inHours}',
                at: end.subtract(before),
                title: tr.profileExpiresTitle,
                body: tr.profileExpiresText(
                  DateFormat.MMMEd(appLanguage).add_Hm().format(end),
                ),
              ),
        ],
      ),
      (
        'week',
        () => [
          if (weekPreview?.call() ?? true)
            for (final (at, monday) in weekPreviewTimes(
              engine.calendar.local(now),
              engine.calendar.local(to),
            ))
              if (buildWeekPreview(engine, monday) case final p?)
                DueReminder(
                  key: 'week:${dayKey(monday)}',
                  at: at,
                  title: p.title,
                  body: p.body,
                ),
        ],
      ),
    ];
  }

  /// The reminders of one source; none if it fails, which is logged. Before,
  /// one broken appointment (#345) stopped all reminders of the device, of
  /// medications and deadlines too.
  List<DueReminder> _safely(String name, List<DueReminder> Function() source) {
    try {
      return source();
    } catch (e) {
      debugPrint(tr.remindersPlanningRemindersFailedError('$name: $e'));
      return const [];
    }
  }

  Future<void> _schedule(List<DueReminder> due) async {
    await _moveToNative();
    final previous = _scheduled();
    final key = await _signatureKey();
    final wanted = {for (final r in due) r.notificationId: _signature(r, key)};
    // One whose time has come is no longer due, but the system may still
    // show it: cancelling it would take it off the screen before the person
    // read it (at the next sync, every six hours). It stays until dismissed,
    // and in the list, so signing out still removes it (clear). Its time
    // is past, so it is never wanted again: no signature is kept for it,
    // not even an older one (#514).
    final shown = await _shownIds();
    final kept = {
      for (final e in previous.entries)
        if (!wanted.containsKey(e.key) && shown.contains(e.key)) e.key: '',
    };

    for (final id in previous.keys) {
      if (wanted[id] != previous[id] && !kept.containsKey(id)) {
        await _unplan(id);
      }
    }
    final planned = await _systemPlanned();
    // Not one that is just coming up: it may be on the screen already.
    bool lost(int id, DateTime at) =>
        planned != null &&
        !planned.contains(id) &&
        at.isAfter(DateTime.now().add(const Duration(seconds: 1)));
    for (final MapEntry(key: slot, value: timer) in {..._timers}.entries) {
      if (!lost(_timerId(slot), timer.at)) continue;
      try {
        await _planTimer(slot);
      } catch (e) {
        debugPrint(tr.remindersPlanningRemindersFailedError('$e'));
      }
    }
    for (final r in due) {
      final id = r.notificationId;
      if (previous[id] == wanted[id] && !lost(id, r.at)) continue;
      // Each on its own: one that cannot be planned costs neither the later
      // ones nor what is remembered of them (#379). Not remembered itself,
      // it is tried again the next time.
      try {
        await _planOrShow(r);
      } catch (e) {
        debugPrint(tr.remindersPlanningRemindersFailedError('$e'));
        wanted.remove(id);
      }
    }
    await _prefs.setString(
      _prefsKey,
      jsonEncode({
        for (final e in {...kept, ...wanted}.entries) '${e.key}': e.value,
      }),
    );
  }

  /// Plans [r]; what is due by now is shown at once, since the system takes
  /// only what lies ahead.
  Future<void> _planOrShow(DueReminder r) async {
    if (r.at.isAfter(DateTime.now())) {
      try {
        return await _plan(
          id: r.notificationId,
          at: r.at,
          title: _title(r),
          body: _text(r),
          payload: _payload(r),
        );
      } on ArgumentError {
        // Its time came while it was being planned; anything else is a
        // fault.
        if (r.at.isAfter(DateTime.now())) rethrow;
      }
    }
    await _show(
      id: r.notificationId,
      title: _title(r),
      body: _text(r),
      notificationDetails: _details,
      payload: _payload(r),
    );
  }

  /// The ids of Famio's notifications the system shows now; none where it
  /// cannot tell.
  Future<Set<int>> _shownIds() async {
    try {
      return {for (final n in await _plugin.getActiveNotifications()) ?n.id};
    } catch (_) {
      return const {};
    }
  }

  /// The ids the system really has planned, on Apple's platforms; null
  /// elsewhere or if it does not say.
  ///
  /// iOS and macOS drop what is planned while notifications are not allowed,
  /// without an error. Famio asks for them only once a reminder is set
  /// (#503), so the very first ones were lost for good: the list kept here
  /// said they were planned (#665). Comparing also repairs devices that
  /// lost some before.
  Future<Set<int>?> _systemPlanned() async {
    if (!_apple) return null;
    try {
      return {
        for (final r in await _plugin.pendingNotificationRequests()) r.id,
      };
    } catch (_) {
      return null;
    }
  }

  void _armTimer(List<DueReminder> due) {
    _next?.cancel();
    final next = due.where((r) => !_shown.contains(r.key)).firstOrNull;
    if (next == null) return;
    _next = Timer(next.at.difference(DateTime.now()), () async {
      _shown.add(next.key);
      await _show(
        id: next.notificationId,
        title: _title(next),
        body: _text(next),
        notificationDetails: _details,
        payload: _payload(next),
      );
      _reschedule();
    });
  }

  Map<int, String> _scheduled() {
    final raw = _prefs.getString(_prefsKey);
    if (raw == null) return {};
    return {
      for (final e in (jsonDecode(raw) as Map).entries)
        int.parse(e.key as String): e.value as String,
    };
  }

  /// What a scheduled reminder looked like, to tell a changed one. Only a
  /// keyed hash is kept: the texts name medications, children and
  /// appointments, and the preferences are plain files that go into device
  /// backups. A plain hash of so few words could be guessed back from a
  /// list of medicines, names and times (#514); without this device's key
  /// from the keystore it cannot. Signatures of an older version (or
  /// another key) differ: each reminder is planned once anew, under its
  /// own id, which replaces the planned one.
  /// With what it opens: reminders planned before that existed get it at
  /// the next planning (#385).
  String _signature(DueReminder r, List<int> key) => Hmac(sha256, key)
      .convert(
        utf8.encode(
          '${r.at.millisecondsSinceEpoch}|${_title(r)}|${_text(r)}'
          '|${_payload(r)}',
        ),
      )
      .toString();

  static const _scheduledCollections = {
    Collections.events,
    // Departure reminders follow the own position and the places.
    Collections.places,
    Collections.memberLocations,
    Collections.externalEvents,
    Collections.wasteSettings,
    Collections.deadlines,
    Collections.subscriptions,
    Collections.loans,
    Collections.timetables,
    Collections.shoppingLists,
    Collections.shoppingItems,
    Collections.tasks,
    Collections.absences,
    Collections.children,
    Collections.childEntries,
    Collections.childLogs,
    Collections.contacts,
    Collections.externalBirthdays,
    Collections.pregnancies,
    Collections.documents,
    Collections.externalDocuments,
    Collections.routines,
    Collections.routineRuns,
    Collections.vacations,
    Collections.medications,
    Collections.medicationIntakes,
    Collections.pantryItems,
    'members',
  };

  var _chatSeen = DateTime.now();

  /// New messages from others while the app is in the background.
  void _notifyChat(SyncEngine engine) {
    final fresh =
        [
              for (final r in engine.records(Collections.chatMessages))
                ChatMessage.fromRecord(r),
            ]
            .where(
              (m) =>
                  m.authorId != engine.memberId && m.sentAt.isAfter(_chatSeen),
            )
            .toList()
          ..sort((a, b) => a.sentAt.compareTo(b.sentAt));
    if (fresh.isEmpty) return;
    _chatSeen = fresh.last.sentAt;
    final state = WidgetsBinding.instance.lifecycleState;
    if (state == AppLifecycleState.resumed) return;
    if (!_wanted(NoticeCategory.chat)) return;
    for (final m in fresh.take(3)) {
      final author = engine.member(m.authorId)?.name ?? 'Famio';
      _show(
        id: DueReminder(
          key: 'chat:${m.id}',
          at: m.sentAt,
          title: '',
        ).notificationId,
        title: !_contents
            ? AppEnv.appName
            : ChatIds.isDirect(m.chatId)
            ? author
            : tr.remindersAuthorFamily(author),
        body: !_contents
            ? tr.remindersOpenFamioDetails
            : m.poll != null
            ? '📊 ${m.poll!.question}'
            : m.text.isNotEmpty
            ? m.text
            : '📎 ${m.attachment?.name ?? tr.commonAttachment}',
        notificationDetails: _quiet() ? _quietDetails : _chatDetails,
        payload: NoticeTarget.chat(m.chatId).encode(),
      );
    }
  }

  var _placesSeen = DateTime.now();

  /// "Mia ist bei „Schule“ angekommen" for members who asked for it.
  Future<void> _notifyPlaces(SyncEngine engine) async {
    final fresh = engine.locationAlerts
        .where((a) => a.at.isAfter(_placesSeen))
        .toList()
        .reversed
        .toList();
    if (fresh.isEmpty) return;
    _placesSeen = fresh.last.at;
    // Each by its kind: arrivals are "Orte und Standort", check-ins
    // "Sicherheit", "Bitte abholen" always comes (#344).
    final wanted = [
      for (final a in fresh)
        if (_wanted(a.noticeCategory)) a,
    ];
    if (wanted.isEmpty) return;
    // A sharing Android phone gets them from its location service, also
    // with the app closed; it uses the same notification ids.
    final sharing =
        LocationSharing.supported && (await LocationSharing.status()).enabled;
    for (final a
        in wanted.where((a) => !sharing || a.checkIn != null).take(5)) {
      await _show(
        id: int.tryParse(a.id.substring(0, 7), radix: 16) ?? a.id.hashCode,
        title: AppEnv.appName,
        body: a.text(engine.member(a.memberId)?.name ?? tr.commonSomeone),
        notificationDetails: _quiet(place: true)
            ? _quietDetails
            : _placeDetails,
        payload: const NoticeTarget.section('location').encode(),
      );
    }
  }

  static NotificationDetails get _placeDetails => NotificationDetails(
    android: AndroidNotificationDetails(
      'famio_places',
      tr.remindersPlaces,
      channelDescription: tr.remindersWhoArrivedWhereLeft,
      visibility: NotificationVisibility.private,
      groupKey: ShownNotices.group,
    ),
    iOS: DarwinNotificationDetails(),
    macOS: DarwinNotificationDetails(),
    linux: LinuxNotificationDetails(),
    windows: WindowsNotificationDetails(),
  );

  static NotificationDetails get _chatDetails => NotificationDetails(
    android: AndroidNotificationDetails(
      'chat',
      tr.sectionChat,
      channelDescription: tr.remindersNewMessagesFamily,
      importance: Importance.high,
      priority: Priority.high,
      // Lock screen shows only "Famio", not e.g. a child's check-up.
      visibility: NotificationVisibility.private,
      groupKey: ShownNotices.group,
    ),
    iOS: DarwinNotificationDetails(),
    macOS: DarwinNotificationDetails(),
    linux: LinuxNotificationDetails(),
    windows: WindowsNotificationDetails(),
  );

  /// An emergency (SOS): loud like an alarm clock, over the lock screen.
  static NotificationDetails get _alarmDetails => NotificationDetails(
    android: AndroidNotificationDetails(
      'sos',
      tr.remindersEmergencySos,
      channelDescription: tr.remindersWhenSomeonePressesEmergency,
      importance: Importance.max,
      priority: Priority.max,
      category: AndroidNotificationCategory.alarm,
      fullScreenIntent: true,
      audioAttributesUsage: AudioAttributesUsage.alarm,
      visibility: NotificationVisibility.public,
    ),
    iOS: DarwinNotificationDetails(
      interruptionLevel: InterruptionLevel.timeSensitive,
    ),
    macOS: DarwinNotificationDetails(
      interruptionLevel: InterruptionLevel.timeSensitive,
    ),
    linux: LinuxNotificationDetails(urgency: LinuxNotificationUrgency.critical),
    windows: WindowsNotificationDetails(
      scenario: WindowsNotificationScenario.urgent,
    ),
  );

  /// In the quiet time: listed, but no sound and no pop-up.
  static final _quietDetails = NotificationDetails(
    android: AndroidNotificationDetails(
      'quiet',
      tr.pushQuietTime2,
      channelDescription: tr.remindersNoticesDuringQuietTime,
      importance: Importance.low,
      priority: Priority.low,
      playSound: false,
      enableVibration: false,
      visibility: NotificationVisibility.private,
      groupKey: ShownNotices.group,
    ),
    iOS: const DarwinNotificationDetails(
      presentAlert: false,
      presentSound: false,
      presentBanner: false,
    ),
    macOS: const DarwinNotificationDetails(
      presentSound: false,
      presentBanner: false,
    ),
    linux: const LinuxNotificationDetails(suppressSound: true),
    windows: WindowsNotificationDetails(
      audio: WindowsNotificationAudio.silent(),
    ),
  );

  /// The switch "Inhalte anzeigen": off, a reminder only says that there is
  /// one, also where the lock screen would show it (iOS, computers).
  bool get _contents => _prefs.getBool(OwnPush.detailsKey) ?? true;

  /// What others may read along: not what a confidential appointment is.
  String _title(DueReminder r) => !_contents
      ? AppEnv.appName
      : r.occurrence?.event.confidential ?? false
      ? tr.commonEvent
      : r.forWhom == null
      ? r.title
      : '${r.forWhom}: ${r.title}';

  String _text(DueReminder r) =>
      _contents ? _body(r) : tr.remindersOpenFamioDetails;

  static String _body(DueReminder r) {
    if (r.body != null) return r.body!;
    final o = r.occurrence;
    if (o != null) {
      final when = o.event.allDay
          ? tr.remindersDayAllDay(dayLabel(o.start))
          : dateTimeLabel(o.start);
      final location = o.event.location;
      return location.isEmpty || o.event.confidential
          ? when
          : '$when · $location';
    }
    final due = r.task?.due;
    return due == null ? tr.commonTask : tr.remindersTaskDueDue(dayLabel(due));
  }
}

/// "Rechtzeitig losfahren" for [engine]'s member travelling by [mode]
/// (none when switched off): from the own position if it is recent, else
/// from home.
List<DueReminder> departureReminders(
  SyncEngine engine,
  TripMode? mode, {
  required DateTime from,
  required DateTime to,
}) {
  if (mode == null) return const [];
  final places = engine.places;
  final own = engine.memberLocations[engine.memberId];
  final at = own?.at;
  final home = homePlace(places);
  final (double, double)? origin =
      own != null &&
          own.hasPosition &&
          at != null &&
          from.difference(at) < const Duration(hours: 3)
      ? (own.latitude!, own.longitude!)
      : home == null
      ? null
      : (home.latitude, home.longitude);
  if (origin == null) return const [];
  final time = DateFormat.Hm(appLanguage);
  return [
    for (final d in departures(
      events: engine.events,
      places: places,
      memberId: engine.memberId,
      origin: origin,
      mode: mode,
      from: from,
      to: to,
    ))
      DueReminder(
        key: 'departure:${d.occurrence.key}',
        at: d.at,
        title:
            '${mode.emoji} ${tr.departureTitle(d.occurrence.event.publicTitle)}',
        // Where it is says what it is.
        body: d.occurrence.event.confidential
            ? tr.departureBodyPrivate(
                d.minutes,
                time.format(d.occurrence.start),
              )
            : tr.departureBody(
                d.place.name,
                d.minutes,
                time.format(d.occurrence.start),
              ),
      ),
  ];
}

/// Reminders beyond calendar and tasks: children's check-ups and
/// vaccinations (for their guardians) and expiring documents.
List<DueReminder> familyReminders(
  SyncEngine engine, {
  required DateTime from,
  required DateTime to,
  bool subscriptions = true,
}) {
  // 9 o'clock [days] calendar days after [d] (24 h steps would land on
  // the wrong day across a clock change).
  DateTime nineOn(DateTime d, [int days = 0]) =>
      DateTime(d.year, d.month, d.day + days, 9);
  final result = <DueReminder>[];
  void add(String key, DateTime at, String title, String body) {
    if (!at.isBefore(from) && at.isBefore(to)) {
      result.add(DueReminder(key: key, at: at, title: title, body: body));
    }
  }

  for (final child in engine.children) {
    if (!engine.concernsMe(child.guardianIds)) continue;
    final entries = engine.childEntries(child.id);
    for (final d in [
      ...checkupPlan(child, entries, from),
      ...vaccinationPlan(child, entries, from),
    ]) {
      if (d.state == DueState.done ||
          d.state == DueState.missed ||
          d.state == DueState.unscheduled ||
          d.optional) {
        continue;
      }
      final what = d.isCheckup ? d.id : tr.remindersVaccinationTitle(d.title);
      final appointment = d.appointment;
      if (appointment != null) {
        // A booked appointment replaces the "please book" reminders.
        final at = appointment.appointmentAt;
        final clock = appointment.time == null
            ? ''
            : tr.remindersTime(appointment.time!);
        add(
          'kid:${child.id}:${d.id}:appt:${appointment.date.toIso8601String()}',
          DateTime(at.year, at.month, at.day - 1, 18),
          tr.remindersTomorrowWhatName(what, child.name),
          tr.remindersAppointmentDateClockBring(
            DateFormat.yMd(appLanguage).format(at),
            clock,
          ),
        );
        if (appointment.time != null) {
          add(
            'kid:${child.id}:${d.id}:apptsoon:${at.toIso8601String()}',
            at.subtract(const Duration(hours: 1)),
            tr.remindersWhatNameClock(what, child.name, clock),
            tr.remindersAppointmentOneHour,
          );
        }
        continue;
      }
      // Pediatricians are booked out for weeks: remind to call in time.
      final book = nineOn(d.from, -28);
      final birth = child.birthDate;
      if (d.isCheckup &&
          book.isAfter(DateTime(birth.year, birth.month, birth.day + 14))) {
        add(
          'kid:${child.id}:${d.id}:book',
          book,
          tr.remindersBookCheckupAppointmentName(d.id, child.name),
          tr.remindersPeriodDatePracticesOften(
            DateFormat.yMd(appLanguage).format(d.from),
          ),
        );
      }
      add(
        'kid:${child.id}:${d.id}:start',
        nineOn(d.from),
        tr.remindersWhatName(what, child.name),
        d.isCheckup
            ? tr.remindersPeriodPeriodBookAppointment(d.subtitle)
            : d.subtitle,
      );
      if (d.isCheckup) {
        add(
          'kid:${child.id}:${d.id}:end',
          nineOn(d.to, -7),
          tr.remindersWhatNameOneWeek(what, child.name),
          tr.remindersPeriodEndsSoon,
        );
      }
    }
  }
  for (final child in engine.children) {
    if (!engine.concernsMe(child.guardianIds)) continue;
    for (final r in logReminders(child, engine.childLogs(child.id))) {
      add(r.key, r.at, r.title, r.body ?? '');
    }
  }
  for (final p in engine.activePregnancies) {
    if (!engine.concernsMe(p.guardianIds)) continue;
    final who = p.name.isEmpty ? tr.commonPregnancy : p.name;
    for (final t in localPregnancyTasks) {
      if (p.done.contains(t.id)) continue;
      add(
        'preg:${p.id}:${t.id}',
        nineOn(p.dayOf(t.fromWeek)),
        '$who: ${t.title}',
        tr.remindersWeekFromweekToweekInfo(t.fromWeek, t.toWeek, t.info),
      );
    }
    // Maternity protection as the German Mutterschutzgesetz has it.
    if (germanRules) {
      add(
        'preg:${p.id}:leave',
        nineOn(maternityLeave(p), -14),
        tr.remindersWhoMaternityLeaveStarts(who),
        tr.remindersDate(DateFormat.yMd(appLanguage).format(maternityLeave(p))),
      );
    }
  }
  for (final b in familyBirthdays(engine)) {
    final day = b.next(from);
    add(
      'bday:${b.sourceId}:${day.year}:eve',
      DateTime(day.year, day.month, day.day - 1, 18),
      tr.remindersTomorrowWhat(b.headline(day)),
      tr.remindersDonTForgetPresent,
    );
    add(
      'bday:${b.sourceId}:${day.year}',
      DateTime(day.year, day.month, day.day, 8),
      tr.remindersTodayWhat(b.headline(day)),
      '',
    );
  }
  // Routines of the member (children's checklists), until done; without a
  // server those of the others too, one for everybody only once.
  for (var d = 0; d <= daysBetween(from, to); d++) {
    final day = DateTime(from.year, from.month, from.day + d);
    for (final (who, r) in [
      for (final r in engine.routinesFor(engine.memberId, day))
        (engine.memberId, r),
      if (engine.local)
        for (final m in engine.members)
          if (m.id != engine.memberId)
            for (final r in engine.routinesFor(m.id, day))
              if (r.memberId == m.id) (m.id, r),
    ]) {
      final at = r.reminderOn(day);
      if (at == null) continue;
      final run = engine.routineRun(r, day, who);
      if (r.steps.isNotEmpty && r.steps.every((s) => run.done.contains(s.id))) {
        continue;
      }
      add(
        'routine:${r.id}:${dayKey(day)}',
        at,
        engine.titleFor('${r.emoji} ${r.title}', [who]),
        tr.remindersCountStepsPoints(
          r.steps.length,
          r.points > 0 ? ' · +${r.points} ⭐' : '',
        ),
      );
    }
    // Doses for the members caring for them, unless already recorded.
    for (final m in engine.medications) {
      if (!engine.concernsMe(m.careIds)) continue;
      for (final at in m.dosesOn(day)) {
        if (engine.intakeAt(m, at) != null) continue;
        add(
          'med:${m.id}:${at.toIso8601String()}',
          at,
          m.personName.isEmpty
              ? m.name
              : tr.remindersMedicationPerson(m.name, m.personName),
          m.dose.isEmpty ? tr.remindersMedicationIntake : m.dose,
        );
      }
    }
  }
  for (final m in engine.medications) {
    if (!engine.concernsMe(m.careIds)) continue;
    final supply = engine.supplyOf(m, from);
    final lowFrom = supply?.lowFrom;
    if (supply == null || lowFrom == null) continue;
    // From the day it gets low, every day at nine until there is more: the
    // day itself is fixed, so opening Famio each morning does not put it
    // off (#725). Two ahead, in case nobody opens it tomorrow.
    var day = nineOn(lowFrom);
    if (day.isBefore(from)) day = nineOn(from);
    if (day.isBefore(from)) day = nineOn(from, 1);
    for (var i = 0; i < 2; i++) {
      final at = nineOn(day, i);
      if (m.end != null && daysBetween(m.end!, at) > 0) break;
      final days = supply.daysAfter(at)!;
      add(
        'med-refill:${m.id}:${dayKey(at)}',
        at,
        tr.remindersBuyMedicationAgainSoon(m.name),
        days < 0
            ? tr.remindersSupplyNotEnough
            : tr.remindersSupplyLastsAboutDays(days),
      );
    }
  }
  // Best-before dates, for the adults.
  if (engine.iAmAdult) {
    for (final item in engine.pantryItems) {
      final best = item.bestBefore;
      if (best == null || item.amount <= 0) continue;
      add(
        'pantry:${item.id}:${dayKey(best)}',
        DateTime(best.year, best.month, best.day - 1, 17),
        tr.remindersUseUpItemSoon(item.name),
        tr.remindersBestBeforeTomorrowLatest,
      );
    }
  }
  // Deadlines (car, house, pets, contracts): ahead of time and on the
  // day; for a contract with a notice period the last day to cancel.
  for (final d in engine.deadlines) {
    if (d.done || !engine.deadlineIsMine(d)) continue;
    final day = d.actionDay;
    final when = DateFormat.yMd(appLanguage).format(day);
    final cancel = d.cancelBy != null;
    final label = engine.titleFor(d.label, [d.assigneeId]);
    if (d.leadDays > 0) {
      add(
        'deadline:${d.id}:${dayKey(day)}:lead',
        nineOn(day, -d.leadDays),
        cancel
            ? tr.remindersContractLead(d.area.emoji, label, d.leadDays)
            : tr.remindersEmojiLabelDaysDays(d.area.emoji, label, d.leadDays),
        cancel
            ? tr.remindersContractLeadBody(when)
            : tr.remindersDueDateMakeAppointment(when),
      );
    }
    add(
      'deadline:${d.id}:${dayKey(day)}',
      nineOn(day),
      cancel
          ? tr.remindersContractToday(d.area.emoji, label)
          : tr.remindersEmojiDueTodayLabel(d.area.emoji, label),
      d.note.isNotEmpty
          ? d.note
          : cancel
          ? tr.remindersContractTodayBody
          : tr.remindersMarkDoneFamio,
    );
  }
  // Subscriptions: ahead of the next payments (more than one, the app may
  // not be opened again before the first).
  if (subscriptions) {
    for (final a in engine.subscriptions) {
      final days = a.remindDays;
      if (days == null || !engine.subscriptionIsMine(a)) continue;
      // From the first one whose reminder is still ahead.
      for (final due in a.payments(
        DateTime(from.year, from.month, from.day + days),
        3,
      )) {
        add(
          'subscription:${a.id}:${dayKey(due)}',
          nineOn(due, -days),
          tr.remindersSubscription(engine.titleFor(a.name, [a.memberId]), days),
          tr.remindersSubscriptionBody(
            formatEuro(a.cents),
            DateFormat.yMd(appLanguage).format(due),
          ),
        );
      }
    }
  }
  // Loans: on the day they should be back; what we borrowed also two days
  // before, to have it ready.
  for (final l in engine.loans) {
    final day = l.due;
    if (l.returned ||
        day == null ||
        !engine.loanIsMine(l, adult: engine.iAmAdult)) {
      continue;
    }
    final who = l.person.isEmpty
        ? ''
        : l.lentOut
        ? tr.loansLentTo(l.person)
        : tr.loansBorrowedFrom(l.person);
    final title = engine.titleFor(l.title, [l.memberId]);
    if (!l.lentOut) {
      add(
        'loan:${l.id}:${dayKey(day)}:soon',
        nineOn(day, -2),
        tr.remindersLoanSoonBorrowed(title),
        who,
      );
    }
    add(
      'loan:${l.id}:${dayKey(day)}',
      nineOn(day),
      l.lentOut
          ? tr.remindersLoanDueLent(title)
          : tr.remindersLoanDueBorrowed(title),
      who,
    );
  }
  // The school bag: the evening before each school day, for the child's
  // people.
  for (final child in engine.children) {
    if (!engine.concernsMe(child.guardianIds)) continue;
    final clock = parseClock(engine.timetable(child.id)?.bagCheck);
    if (clock == null) continue;
    for (var d = 0; d <= daysBetween(from, to); d++) {
      final (hour, minute) = clock;
      final evening = DateTime(
        from.year,
        from.month,
        from.day + d,
        hour,
        minute,
      );
      final next = DateTime(evening.year, evening.month, evening.day + 1);
      final bag = schoolBag(engine, child, next);
      if (bag == null) continue;
      add(
        'bag:${child.id}:${dayKey(next)}',
        evening,
        tr.schoolBagTitle(child.name),
        bag.summary,
      );
    }
  }
  // Packing lists: the evening before the trip, while I still have to pack.
  final events = {for (final e in engine.events) e.id: e};
  for (final list in engine.shoppingLists) {
    final trip = events[list.eventId];
    if (!list.packing || trip == null) continue;
    final start = trip
        .occurrencesBetween(from, to.add(const Duration(days: 1)))
        .where((o) => !o.start.isBefore(from))
        .firstOrNull
        ?.start;
    if (start == null) continue;
    final left = engine
        .shoppingItems(list.id)
        .where(
          (i) =>
              !i.checked &&
              engine.concernsMe(
                i.memberId == null ? trip.memberIds : [i.memberId],
              ),
        )
        .length;
    if (left == 0) continue;
    add(
      'pack:${list.id}:${dayKey(start)}',
      DateTime(start.year, start.month, start.day - 1, 18),
      tr.remindersTomorrowTrip(trip.publicTitle),
      left == 1
          ? tr.reminders1ThingLeftPack
          : tr.remindersLeftThingsLeftPack(left),
    );
  }
  // Bins: the evening before, for whoever's turn it is.
  if (engine.wasteConfigured) {
    final hour = engine.wasteSettings.remindHour;
    for (final p in engine.wastePickups(
      from,
      to.add(const Duration(days: 1)),
    )) {
      // Nobody is home on a family holiday.
      if (!engine.wasteIsMine(p) || engine.holidayOn(p.day) != null) continue;
      add(
        'waste:${dayKey(p.day)}',
        DateTime(p.day.year, p.day.month, p.day.day - 1, hour),
        tr.remindersTomorrowBin(
          engine.titleFor(p.label, [
            for (final m in engine.wasteResponsible(p)) m.id,
          ]),
        ),
        tr.remindersTurnPleasePutOut,
      );
    }
  }
  for (final doc in engine.documents) {
    final expires = doc.expiresAt;
    if (expires == null) continue;
    for (final days in [60, 7]) {
      add(
        'doc:${doc.id}:$days',
        nineOn(expires, -days),
        tr.remindersTitleExpires(doc.title),
        tr.remindersValidUntilDateRenew(
          DateFormat.yMd(appLanguage).format(expires),
        ),
      );
    }
  }
  return result;
}

/// Reminders set in a child's log: the next feeding (only for the latest
/// one) and "medicine possible again" (latest dose per medicine).
List<DueReminder> logReminders(Child child, List<ChildLog> logs) {
  final result = <DueReminder>[];
  final time = DateFormat.jm(appLanguage);
  final feeding = logs
      .where(
        (l) =>
            l.kind == LogKind.breast ||
            l.kind == LogKind.bottle ||
            l.kind == LogKind.solids,
      )
      .firstOrNull;
  if (feeding?.remindAt case final at?) {
    result.add(
      DueReminder(
        key: 'log:${feeding!.id}',
        at: at,
        title: tr.remindersNextMealName(child.name),
        body: tr.remindersLastMealTime(time.format(feeding.start)),
      ),
    );
  }
  final seen = <String>{};
  for (final l in logs) {
    if (l.kind != LogKind.medication ||
        !seen.add(l.medication.trim().toLowerCase())) {
      continue;
    }
    if (l.remindAt case final at?) {
      result.add(
        DueReminder(
          key: 'log:${l.id}',
          at: at,
          title: tr.remindersMedicationPossibleAgainName(
            l.medication,
            child.name,
          ),
          body: tr.remindersLastDoseTimeAccording(time.format(l.start)),
        ),
      );
    }
  }
  return result;
}
