import 'dart:async';

import 'package:famio_client/famio_client.dart';
import 'package:flutter/widgets.dart';

import '../data/family_extras.dart';
import '../platform/live_activities.dart';
import 'sos_device.dart';
import '../l10n.dart';

/// What happened when the button was pressed, for the screen.
enum SosStep {
  starting,
  sent,
  offline,
  failed,

  /// Famio without a server: there is nobody to alert, only the siren, the
  /// call and the text (#657).
  local,
}

/// Runs one press of the emergency button on this device: siren, alarm to
/// the server (or a text without internet), the call, and the position
/// every [interval] while the alarm is open and the app runs.
class SosController extends ChangeNotifier {
  SosController(
    this.engine, {
    this.interval = const Duration(seconds: 20),
    this.serverUrl,
    this.pin,
    String? device,
    this.callLeaveWait = const Duration(seconds: 3),
  }) : device = device ?? tr.contactsPhone;

  /// iPhone without internet: how long the call may take to send Famio to
  /// the background (the phone app, or iOS asking whether to call) before
  /// the prepared text opens anyway.
  final Duration callLeaveWait;

  /// For the background service (Android).
  final String? serverUrl;
  final String? pin;

  /// Name of this device for the server (shown to the parents).
  final String device;

  /// The press running on this device, so its screen can be reopened.
  static SosController? current;

  final SyncEngine engine;
  final Duration interval;

  SosStep step = SosStep.starting;
  String? alertId;
  bool sirenOn = false;
  bool smsSent = false;
  String? callNumber;

  /// The phone did not take the call (a computer without a phone).
  bool callFailed = false;
  Timer? _live;
  DateTime? _liveUntil;
  bool _disposed = false;

  /// Ended on this device ([stop]): what is still on its way (the token for
  /// the service) starts nothing any more.
  bool _stopped = false;

  /// Completes with [stop]: an iPhone waiting to show the prepared text
  /// shows none.
  final _ended = Completer<void>();

  /// An iPhone shows the prepared text (until it is sent or cancelled).
  bool _composing = false;

  SosSettings get settings => SosSettings.fromRecord(
    engine.record(Collections.sosSettings, SosSettings.recordId),
  );

  List<FamilyMember> get adults => [
    for (final m in engine.members)
      if (m.isAdult) m,
  ];

  String get _me => engine.memberId;

  /// The button was held: everything at once, nothing waits for the
  /// network before the siren and the call.
  Future<void> trigger({bool call = true}) async {
    final s = settings;
    // On the lock screen at once: an iPhone starts it only while Famio is
    // in front, and the call is about to take over (#629).
    _since = DateTime.now();
    _showLive();
    if (s.siren) await siren(true);
    callNumber = s.callNumber(_me, adults);
    final fix = SosDevice.currentFix(timeout: const Duration(seconds: 15));
    Future<void> Function()? text;
    try {
      alertId = await engine.api.raiseSos();
      step = SosStep.sent;
      _notify();
      _showLive();
      unawaited(_sendPosition(await fix));
      if (await _startService()) {
        // Android's service shows "Notruf läuft" itself.
        _byService = true;
        _showLive();
      } else if (!_stopped) {
        _startLive();
      }
    } on ApiError catch (e) {
      // Without a server (#635) as without internet: text and call.
      step = e.isLocalOnly
          ? SosStep.local
          : e.code == 'network'
          ? SosStep.offline
          : SosStep.failed;
      _notify();
      if (s.sms && SosDevice.canSms) {
        final numbers = s.smsNumbers(_me, adults);
        text = () => _text(numbers, fix);
      }
    }
    final number = call ? callNumber : null;
    if (text == null) {
      if (number != null) await _call(number);
    } else if (!SosDevice.smsNeedsTap) {
      // Android texts on its own and calls right after.
      await text();
      if (number != null) await _call(number);
    } else {
      // An iPhone's text waits for a tap on "Send", which nobody must have
      // to understand before the call goes out: first the call, then the
      // prepared text, once Famio is back in front (#605).
      if (number != null) await _callFirst(number);
      if (!_stopped) await text();
    }
  }

  Future<bool> _call(String number) async {
    final started = await SosDevice.call(number);
    callFailed = !started;
    _notify();
    return started;
  }

  /// Whom [callNumber] belongs to; null for 112.
  FamilyMember? get called {
    final id = settings.callMember(_me, adults);
    return adults.where((m) => m.id == id).firstOrNull;
  }

  /// Whether a text with the position goes out (or is prepared) as well.
  bool get texts =>
      settings.sms &&
      SosDevice.canSms &&
      settings.smsNumbers(_me, adults).isNotEmpty;

  /// The text without internet, with the position once it is there.
  Future<void> _text(List<String> numbers, Future<SosFix?> fix) async {
    final position = await fix;
    if (SosDevice.smsNeedsTap && _stopped) return;
    _composing = SosDevice.smsNeedsTap;
    try {
      smsSent = await SosDevice.sendSms(
        numbers,
        smsText(engine.me?.name ?? 'Famio', position),
      );
    } finally {
      _composing = false;
    }
    _notify();
  }

  /// iPhone: calls [number] and returns once the call has given Famio back:
  /// it went to the background (the phone app) and is in front again; or
  /// [callLeaveWait] passed without that (the call did not go out); or at
  /// once if the call could not be started. Also with [stop].
  Future<void> _callFirst(String number) async {
    final watch = _ForegroundWatch();
    try {
      if (!await _call(number)) return;
      await watch.back(callLeaveWait, _ended.future);
    } finally {
      watch.dispose();
    }
  }

  /// Shows an alarm already running, raised earlier or on another device:
  /// nothing goes off again.
  void follow(String id) {
    alertId = id;
    step = SosStep.sent;
    _since ??= DateTime.now();
    _showLive();
    _notify();
  }

  /// When this press began (the alarm's own start once it is synced).
  DateTime? _since;

  /// Android: the alarm's service runs and shows it.
  var _byService = false;

  /// "Notruf läuft" on this phone's lock screen while it runs (#629).
  void _showLive() {
    // Without a server no alarm runs: nobody was alerted.
    if (_stopped || engine.local) return;
    LiveActivities.sos.value = SosLive(
      alertId: alertId,
      since: _since ?? DateTime.now(),
      byService: _byService,
      owner: this,
    );
  }

  /// The text sent without internet.
  static String smsText(String name, SosFix? fix) {
    final where = fix == null
        ? tr.sosLocationUnknown
        : tr.sosLocationHttpsWwwOpenstreetmap(
            fix.latitude.toStringAsFixed(6),
            fix.longitude.toStringAsFixed(6),
          );
    return tr.sosSosNameFamioI(name, where);
  }

  Future<void> siren(bool on) async {
    sirenOn = on;
    _notify();
    on ? await SosDevice.startSiren() : await SosDevice.stopSiren();
  }

  Future<void> _sendPosition(SosFix? fix) async {
    final id = alertId;
    if (fix == null || id == null) return;
    try {
      await engine.api.sosPosition(
        id,
        latitude: fix.latitude,
        longitude: fix.longitude,
        accuracy: fix.accuracy,
        battery: fix.battery,
      );
    } on ApiError catch (e) {
      // Over (resolved or after half an hour): stop sending.
      if (e.status == 409 || e.status == 404) stop();
    }
  }

  /// Android: positions also with the screen off, from a service.
  Future<bool> _startService() async {
    final url = serverUrl;
    final id = alertId;
    if (url == null || id == null || _stopped) return false;
    try {
      final token = await engine.api.sosDeviceToken(device);
      if (_stopped) {
        // Ended while the token was on its way ("Ich bin sicher" right
        // away): a service started now would run for an alarm that is over,
        // and Android ends the app when it is stopped before it is in the
        // foreground (SIC-021). The token is signed out again.
        unawaited(_signOut(url, token));
        return false;
      }
      return await SosDevice.startLiveService(
        serverUrl: url,
        token: token,
        pin: pin,
        alertId: id,
        until: DateTime.now().add(SosAlert.live),
      );
    } on ApiError {
      return false;
    }
  }

  /// Signs out [token], which nothing uses.
  Future<void> _signOut(String url, String token) async {
    try {
      await (signOutClient ?? FamioApiClient.new)(
        url,
        token: token,
        pinnedCertificate: pin,
      ).logout();
    } on ApiError {
      // It can only send positions of this alarm, which is over.
    }
  }

  /// For tests: the client that signs out an unused token.
  @visibleForTesting
  static FamioApiClient Function(
    String url, {
    String? token,
    String? pinnedCertificate,
  })?
  signOutClient;

  void _startLive() {
    _liveUntil = DateTime.now().add(SosAlert.live);
    _live?.cancel();
    _live = Timer.periodic(interval, (_) async {
      if (DateTime.now().isAfter(_liveUntil!) || !_open) {
        stop();
        return;
      }
      await _sendPosition(await SosDevice.currentFix());
    });
  }

  bool get _open {
    final id = alertId;
    if (id == null) return false;
    final r = engine.record(Collections.sosAlerts, id);
    return r == null || SosAlert.fromRecord(r).open;
  }

  /// "Ich bin sicher": ends the alarm for everyone.
  Future<void> resolve() async {
    final id = alertId;
    stop();
    if (id != null) await engine.api.sosResolve(id);
  }

  /// Stops siren and position updates on this device. An iPhone's prepared
  /// text (name, position, numbers) closes unsent: with no alarm running
  /// it would stay over the app lock.
  void stop() {
    _stopped = true;
    if (LiveActivities.sos.value?.owner == this) {
      LiveActivities.sos.value = null;
    }
    if (!_ended.isCompleted) _ended.complete();
    _live?.cancel();
    _live = null;
    unawaited(SosDevice.stopLiveService());
    if (sirenOn) unawaited(siren(false));
    if (_composing) unawaited(SosDevice.dismissSms());
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    stop();
    super.dispose();
  }
}

/// Watches whether Famio leaves the foreground and comes back (an iPhone's
/// call: the phone app takes over, then Famio is in front again).
class _ForegroundWatch with WidgetsBindingObserver {
  _ForegroundWatch() {
    WidgetsBinding.instance.addObserver(this);
  }

  final _left = Completer<bool>();
  final _back = Completer<void>();

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      if (!_left.isCompleted) _left.complete(true);
    } else if (_left.isCompleted && !_back.isCompleted) {
      _back.complete();
    }
  }

  /// Returns when Famio is back in front, after [leaveWait] if it never
  /// left, or when [ended] completes.
  Future<void> back(Duration leaveWait, Future<void> ended) async {
    final timer = Timer(leaveWait, () {
      if (!_left.isCompleted) _left.complete(false);
    });
    final stop = ended.then((_) => false);
    try {
      if (!await Future.any([_left.future, stop])) return;
      await Future.any([_back.future, stop]);
    } finally {
      timer.cancel();
    }
  }

  void dispose() => WidgetsBinding.instance.removeObserver(this);
}
