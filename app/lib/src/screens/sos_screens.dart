import 'dart:async';

import 'package:famio_client/famio_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../app_state.dart';
import '../data/family_data.dart';
import '../data/family_extras.dart';
import '../design/app_icons.dart';
import '../design/components.dart';
import '../design/palette.dart';
import '../sos/sos_controller.dart';
import '../sos/sos_device.dart';
import '../widgets/data_builder.dart';
import '../widgets/dispose_with.dart';
import 'deferred_sections.dart';
import '../l10n.dart';
import '../widgets/open_in_maps.dart';
import '../environment.dart';
import '../security/app_lock.dart';
import '../widgets/notification_ask.dart';

/// The red of every emergency screen.
const sosRed = Color(0xFFD32F2F);

/// The emergency button: held for [hold], then the alarm starts. A tap only
/// explains that, so a pocket or a toddler does not raise it.
class SosHoldButton extends StatefulWidget {
  const SosHoldButton({super.key, this.large = false});

  /// The big round button (children's start page); else a compact one.
  final bool large;

  static const hold = Duration(seconds: 3);

  @override
  State<SosHoldButton> createState() => _SosHoldButtonState();
}

class _SosHoldButtonState extends State<SosHoldButton>
    with SingleTickerProviderStateMixin {
  late final _progress = AnimationController(
    vsync: this,
    duration: SosHoldButton.hold,
  )..addStatusListener(_done);

  void _done(AnimationStatus status) {
    if (status != AnimationStatus.completed) return;
    _progress.reset();
    HapticFeedback.heavyImpact();
    openSos(context);
  }

  Offset? _downAt;

  void _release({bool tap = false}) {
    if (_downAt == null) return;
    _downAt = null;
    if (_progress.value >= 1 || !_progress.isAnimating) return;
    final short = _progress.value < 0.3;
    _progress.reverse();
    if (tap && short) _explain();
  }

  void _explain() {
    final engine = AppScope.read(context).engine;
    final local = engine?.local ?? false;
    final missing = local && _numberToCall(engine!) == null;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          persist: false,
          content: Text(
            !local
                ? tr.sosHold3SecondsEmergency
                : missing
                ? tr.sosLocalNoNumber
                : tr.sosLocalHold,
          ),
          action: !missing
              ? null
              : SnackBarAction(
                  label: tr.sosLocalAddNumber,
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const SosSettingsScreen(),
                    ),
                  ),
                ),
        ),
      );
  }

  /// What this member's button dials; null: nobody has a number.
  static String? _numberToCall(SyncEngine engine) =>
      SosSettings.fromRecord(
        engine.record(Collections.sosSettings, SosSettings.recordId),
      ).callNumber(engine.memberId, [
        for (final m in engine.members)
          if (m.isAdult) m,
      ]);

  @override
  void dispose() {
    _progress.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final size = widget.large ? 168.0 : 56.0;
    return Semantics(
      button: true,
      label: tr.sosEmergencyButtonHoldThree,
      // Raw pointer events: no other gesture (scrolling, a card's long
      // press) can take the hold away; moving the finger cancels it.
      child: Listener(
        onPointerDown: (e) {
          _downAt = e.position;
          _progress.forward(from: 0);
        },
        onPointerMove: (e) {
          if ((e.position - (_downAt ?? e.position)).distance > 24) _release();
        },
        onPointerUp: (_) => _release(tap: true),
        onPointerCancel: (_) => _release(),
        child: AnimatedBuilder(
          animation: _progress,
          builder: (context, _) => SizedBox.square(
            dimension: size,
            child: Stack(
              alignment: Alignment.center,
              children: [
                SizedBox.square(
                  dimension: size,
                  child: CircularProgressIndicator(
                    value: _progress.value,
                    strokeWidth: widget.large ? 10 : 4,
                    color: Colors.white,
                    backgroundColor: sosRed.withValues(alpha: 0.25),
                  ),
                ),
                Container(
                  width: size - (widget.large ? 20 : 8),
                  height: size - (widget.large ? 20 : 8),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: Color.lerp(
                      sosRed,
                      const Color(0xFF8E0000),
                      _progress.value,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: sosRed.withValues(alpha: 0.4),
                        blurRadius: widget.large ? 24 : 8,
                      ),
                    ],
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    'SOS',
                    style: TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w800,
                      fontSize: widget.large ? 44 : 16,
                      letterSpacing: 1,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Sends a check-in: one of [LocationAlert.checkInTexts] or an own text,
/// with the current position if the phone can measure it.
Future<void> showCheckIn(BuildContext context) async {
  final engine = AppScope.read(context).engine;
  if (engine == null) return;
  final messenger = ScaffoldMessenger.of(context);
  final own = TextEditingController();
  final note = await showModalBottomSheet<String>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    builder: (context) => DisposeWith(
      controllers: [own],
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          20,
          16,
          20,
          16 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(tr.sosCheckIn, style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 4),
            Text(tr.sosParentsGetMessageLocation),
            const SizedBox(height: 12),
            for (final text in LocationAlert.checkInTexts)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: OutlinedButton(
                  onPressed: () => Navigator.pop(context, text),
                  child: Text(text),
                ),
              ),
            TextField(
              controller: own,
              maxLength: 80,
              decoration: InputDecoration(
                hintText: tr.sosOwnText,
                suffixIcon: IconButton(
                  tooltip: tr.commonSend,
                  icon: const Icon(AppIcons.paperPlaneRight),
                  onPressed: () => Navigator.pop(context, own.text.trim()),
                ),
              ),
              onSubmitted: (v) => Navigator.pop(context, v.trim()),
            ),
          ],
        ),
      ),
    ),
  );
  if (note == null || note.isEmpty) return;
  final fix = await SosDevice.currentFix(timeout: const Duration(seconds: 10));
  try {
    await engine.api.checkIn(
      note,
      latitude: fix?.latitude,
      longitude: fix?.longitude,
    );
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          fix == null
              ? tr.sosCheckSentWithoutLocation
              : tr.sosCheckSentLocation,
        ),
      ),
    );
  } on ApiError catch (e) {
    messenger.showSnackBar(SnackBar(content: Text(e.message)));
  }
}

/// Check-ins of the last day, for the adults (newest first).
class RecentCheckIns extends StatelessWidget {
  const RecentCheckIns({super.key, required this.engine});

  final SyncEngine engine;

  @override
  Widget build(BuildContext context) {
    final since = DateTime.now().subtract(const Duration(days: 1));
    final checkIns =
        engine.locationAlerts
            .where((a) => a.checkIn != null && a.at.isAfter(since))
            .toList()
          ..sort((a, b) => b.at.compareTo(a.at));
    if (checkIns.isEmpty) return const SizedBox.shrink();
    final time = DateFormat.jm(appLanguage);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListHeading(
          tr.sosCheckIns,
          color: FamioColors.of(context).strong(FamioSection.location),
        ),
        for (final a in checkIns.take(5))
          ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 4),
            leading: const Icon(AppIcons.mapPin),
            title: Text(
              a.text(engine.member(a.memberId)?.name ?? tr.commonSomeone),
            ),
            subtitle: Text(tr.commonClock(time.format(a.at))),
            trailing: a.latitude == null
                ? null
                : IconButton(
                    tooltip: tr.sosOpenInMaps,
                    icon: const Icon(AppIcons.arrowSquareOut),
                    onPressed: () => openInMaps(a.latitude!, a.longitude!),
                  ),
          ),
      ],
    );
  }
}

/// The card on the children's start page.
class SosCard extends StatelessWidget {
  const SosCard({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(tr.sosEmergency, style: theme.textTheme.titleLarge),
        const SizedBox(height: 6),
        Text(tr.sosHoldRedButton3),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          icon: const Icon(AppIcons.mapPin, size: 18),
          label: Text(tr.sosCheckAllOkay),
          onPressed: () => showCheckIn(context),
        ),
      ],
    );
    return SoftCard(
      color: sosRed.withValues(alpha: 0.08),
      // The text goes under the button when it would have too little room
      // beside it: iPad split view, large text (#485).
      child: LayoutBuilder(
        builder: (context, constraints) =>
            constraints.maxWidth - 188 <
                110 * MediaQuery.textScalerOf(context).scale(1)
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Center(child: SosHoldButton(large: true)),
                  const SizedBox(height: 16),
                  text,
                ],
              )
            : Row(
                children: [
                  const SosHoldButton(large: true),
                  const SizedBox(width: 20),
                  Expanded(child: text),
                ],
              ),
      ),
    );
  }
}

/// From the quick settings tile or the shortcut: 5 seconds to cancel a
/// slip, then the alarm.
Future<void> startSosCountdown(BuildContext context) async {
  final engine = AppScope.read(context).engine;
  if (engine != null && _pressStillOn(engine) != null) return openSos(context);
  final go = await Navigator.of(context, rootNavigator: true).push<bool>(
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => const _SosCountdown(),
    ),
  );
  if ((go ?? false) && context.mounted) await openSos(context);
}

class _SosCountdown extends StatefulWidget {
  const _SosCountdown();

  @override
  State<_SosCountdown> createState() => _SosCountdownState();
}

class _SosCountdownState extends State<_SosCountdown> with OverLock {
  var _left = 5;
  late final Timer _timer = Timer.periodic(const Duration(seconds: 1), (t) {
    if (_left <= 1) {
      t.cancel();
      _fire();
    } else {
      setState(() => _left--);
    }
  });

  /// Time is up: the countdown goes and reports the alarm, also when
  /// something opened on top of it meanwhile (a sheet, "what's new"). A
  /// plain pop would close that instead and swallow the alarm.
  void _fire() {
    if (!mounted) return;
    final navigator = Navigator.of(context);
    final route = ModalRoute.of<bool>(context);
    if (route == null || route.isCurrent) {
      navigator.pop(true);
    } else {
      navigator.removeRoute(route, true);
    }
  }

  @override
  void initState() {
    super.initState();
    _timer;
    HapticFeedback.heavyImpact();
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    overLock(context);
    final theme = Theme.of(context);
    return Scaffold(
      backgroundColor: sosRed,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Spacer(),
              Text(
                tr.sosEmergencyCall,
                textAlign: TextAlign.center,
                style: theme.textTheme.headlineSmall?.copyWith(
                  color: Colors.white,
                ),
              ),
              Text(
                '$_left',
                textAlign: TextAlign.center,
                style: theme.textTheme.displayLarge?.copyWith(
                  color: Colors.white,
                  fontWeight: FontWeight.w800,
                  fontSize: 120,
                ),
              ),
              const Spacer(),
              _BigButton(
                icon: AppIcons.siren,
                label: tr.sosTriggerNow,
                onPressed: () => Navigator.of(context).pop(true),
              ),
              _BigButton(
                icon: AppIcons.x,
                label: tr.commonCancel,
                onPressed: () => Navigator.of(context).pop(false),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// This device's press of the button, while its alarm runs. One that has
/// been ended since, here or elsewhere, is over: the next press is a new
/// alarm. (An alarm not synced yet counts as running.)
SosController? _pressStillOn(SyncEngine engine) {
  final controller = SosController.current;
  final id = controller?.alertId;
  if (controller == null || id == null) return controller;
  final stored = engine.store.get(Collections.sosAlerts, id)?.record;
  if (stored == null || (!stored.deleted && SosAlert.fromRecord(stored).open)) {
    return controller;
  }
  SosController.current = null;
  controller.dispose();
  return null;
}

/// Starts the alarm (or shows the running one) for this member. With
/// [running] it only ever shows that one.
Future<void> openSos(BuildContext context, {SosAlert? running}) async {
  final state = AppScope.read(context);
  final engine = state.engine;
  if (engine == null) return;
  final controller =
      _pressStillOn(engine) ??
      (SosController.current = SosController(
        engine,
        serverUrl: state.serverUrl,
        pin: state.certificatePin,
        device: AppState.deviceName,
      ));
  if (running != null && controller.alertId != running.id) {
    controller.follow(running.id);
  }
  final fresh =
      controller.step == SosStep.starting && controller.alertId == null;
  await Navigator.of(context, rootNavigator: true).push(
    MaterialPageRoute<void>(
      fullscreenDialog: true,
      builder: (_) => SosActiveScreen(controller: controller, start: fresh),
    ),
  );
}

/// The screen of the member who pressed the button.
class SosActiveScreen extends StatefulWidget {
  const SosActiveScreen({
    super.key,
    required this.controller,
    this.start = false,
  });

  final SosController controller;

  /// Trigger now (else it is the running alarm, reopened).
  final bool start;

  @override
  State<SosActiveScreen> createState() => _SosActiveScreenState();
}

class _SosActiveScreenState extends State<SosActiveScreen> with OverLock {
  SosController get _c => widget.controller;

  @override
  void initState() {
    super.initState();
    if (widget.start) _c.trigger();
  }

  Future<void> _resolve() async {
    final navigator = Navigator.of(context);
    try {
      await _c.resolve();
    } on ApiError {
      // Offline: at least the siren and the updates stop here.
    }
    if (SosController.current == _c) {
      SosController.current = null;
      _c.dispose();
    }
    navigator.pop();
  }

  @override
  Widget build(BuildContext context) {
    overLock(context);
    final theme = Theme.of(context);
    return DataBuilder(
      collections: const {Collections.sosAlerts, 'members'},
      builder: (context, engine) => ListenableBuilder(
        listenable: _c,
        builder: (context, _) {
          final id = _c.alertId;
          final record = id == null
              ? null
              : engine.record(Collections.sosAlerts, id);
          final alert = record == null ? null : SosAlert.fromRecord(record);
          final coming = alert?.state == SosState.coming
              ? engine.member(alert!.comingBy)?.name
              : null;
          final (title, text) = switch (_c.step) {
            SosStep.starting => (tr.sosSendingAlarm, tr.sosOneMoment),
            SosStep.sent when coming != null => (
              tr.sosNameComing(coming),
              tr.sosNameHasSeenAlarm(coming),
            ),
            SosStep.sent => (tr.sosAlarmSent, tr.sosFamilyWasAlertedSees),
            SosStep.offline => (
              tr.sosNoInternet,
              _c.smsSent
                  ? tr.sosParentsGotTextMessage
                  : tr.sosAlarmCouldNotSent,
            ),
            SosStep.failed => (tr.sosAlarmNotSent, tr.sosServerDidNotAccept),
            // Nothing here may sound as if somebody had been alerted (#657).
            SosStep.local when _c.callNumber == null => (
              tr.sosLocalNobody,
              tr.sosLocalNobodyText,
            ),
            SosStep.local when _c.callFailed => (
              tr.sosLocalCallFailed,
              tr.sosLocalCallFailedText(_c.callNumber!),
            ),
            SosStep.local => (
              tr.sosLocalCalling(_c.called?.name ?? _c.callNumber!),
              _c.smsSent
                  ? tr.sosLocalTextSent
                  : _c.texts
                  ? tr.sosLocalTextNext
                  : tr.sosLocalNoServer,
            ),
          };
          // Nobody was alerted and maybe nobody can be called: the
          // emergency number at hand.
          final call112 =
              _c.callNumber != SosSettings.emergencyNumber &&
              (_c.step == SosStep.local ||
                  (_c.callNumber == null &&
                      (_c.step == SosStep.offline ||
                          _c.step == SosStep.failed)));
          return Scaffold(
            backgroundColor: coming != null ? const Color(0xFF2E7D32) : sosRed,
            body: SafeArea(
              // With large text everything stays within reach by scrolling:
              // "I am safe" would be cut off below.
              child: _FillOrScroll(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Spacer(),
                    Icon(
                      coming != null ? AppIcons.check : AppIcons.siren,
                      size: 96,
                      color: Colors.white,
                    ),
                    const SizedBox(height: 16),
                    Text(
                      title,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.headlineMedium?.copyWith(
                        color: Colors.white,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      text,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.titleMedium?.copyWith(
                        color: Colors.white,
                      ),
                    ),
                    const Spacer(),
                    if (_c.callNumber != null)
                      _BigButton(
                        icon: AppIcons.phoneCall,
                        label: tr.commonCall,
                        onPressed: () => SosDevice.call(_c.callNumber!),
                      ),
                    if (call112)
                      _BigButton(
                        icon: AppIcons.phoneCall,
                        label: tr.sosCall112,
                        onPressed: () =>
                            SosDevice.call(SosSettings.emergencyNumber),
                      ),
                    if (_c.sirenOn)
                      _BigButton(
                        icon: AppIcons.bellOff,
                        label: tr.sosSirenOff,
                        onPressed: () => _c.siren(false),
                      )
                    else
                      _BigButton(
                        icon: AppIcons.siren,
                        label: tr.sosSiren,
                        onPressed: () => _c.siren(true),
                      ),
                    _BigButton(
                      icon: AppIcons.shieldCheck,
                      label: tr.sosIAmSafeEnd,
                      onPressed: _resolve,
                    ),
                    TextButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: Text(
                        tr.sosBackFamioAlarmKeeps,
                        style: TextStyle(color: Colors.white),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// [child], a column with spacers, over the whole height; one that needs
/// more scrolls.
class _FillOrScroll extends StatelessWidget {
  const _FillOrScroll({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: constraints.maxHeight - 48),
        child: IntrinsicHeight(child: child),
      ),
    ),
  );
}

class _BigButton extends StatelessWidget {
  const _BigButton({
    required this.icon,
    required this.label,
    required this.onPressed,
  });

  final IconData icon;
  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: FilledButton.icon(
      style: FilledButton.styleFrom(
        backgroundColor: Colors.white,
        foregroundColor: Colors.black87,
        minimumSize: const Size.fromHeight(56),
        textStyle: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
      ),
      icon: Icon(icon),
      label: Text(label),
      onPressed: onPressed,
    ),
  );
}

/// Open alarms at the top of the app: the own one, or a family member's
/// for the adults.
class SosBanner extends StatelessWidget {
  const SosBanner({super.key});

  @override
  Widget build(BuildContext context) {
    return DataBuilder(
      collections: const {Collections.sosAlerts, 'members'},
      builder: (context, engine) {
        final open =
            [
                for (final r in engine.records(Collections.sosAlerts))
                  SosAlert.fromRecord(r),
              ].where((a) => a.open).toList()
              ..sort((a, b) => b.startedAt.compareTo(a.startedAt));
        if (open.isEmpty) return const SizedBox.shrink();
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final a in open.take(2))
              Material(
                color: a.state == SosState.coming
                    ? const Color(0xFFEF6C00)
                    : sosRed,
                child: SafeArea(
                  bottom: false,
                  child: ListTile(
                    textColor: Colors.white,
                    iconColor: Colors.white,
                    leading: const Icon(AppIcons.siren),
                    title: Text(
                      a.memberId == engine.memberId
                          ? tr.sosEmergencyCallRunning
                          : tr.sosFrom(
                              engine.member(a.memberId)?.name ??
                                  tr.commonSomeone,
                            ),
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                    subtitle: Text(
                      [
                        tr.sosSinceTime(
                          DateFormat.jm(appLanguage).format(a.startedAt),
                        ),
                        if (a.state == SosState.coming)
                          tr.sosNameComing(
                            engine.member(a.comingBy)?.name ?? tr.commonSomeone,
                          ),
                      ].join(' · '),
                    ),
                    trailing: const Icon(AppIcons.caretRight),
                    onTap: () => a.memberId == engine.memberId
                        ? openSos(context, running: a)
                        : Navigator.of(context, rootNavigator: true).push(
                            MaterialPageRoute<void>(
                              builder: (_) => sosAlertPage(a.id),
                            ),
                          ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// Whose phone gets alarms and rings (own push or ntfy).
class _Reachability extends StatefulWidget {
  const _Reachability({required this.members});

  final List<FamilyMember> members;

  @override
  State<_Reachability> createState() => _ReachabilityState();
}

class _ReachabilityState extends State<_Reachability> {
  late final Future<Map<String, Reachability>> _reach = AppScope.read(
    context,
  ).engine!.api.reachability();

  @override
  Widget build(BuildContext context) {
    final c = FamioColors.of(context);
    return FutureBuilder<Map<String, Reachability>>(
      future: _reach,
      builder: (context, snapshot) {
        final reach = snapshot.data;
        if (reach == null) {
          return snapshot.hasError
              ? Padding(
                  padding: EdgeInsets.all(12),
                  child: Text(tr.sosOnlyVisibleConnectionServer),
                )
              : const LinearProgressIndicator();
        }
        return Column(
          children: [
            for (final m in widget.members)
              if (reach[m.id] case final r?)
                ListTile(
                  leading: Icon(
                    r.reachable ? AppIcons.bellRing : AppIcons.warningCircle,
                    color: r.reachable ? null : c.danger,
                  ),
                  title: Text(m.name),
                  subtitle: Text(
                    r.reachable
                        ? [
                            if (r.ownPush != null)
                              tr.sosFamioNotificationsActive,
                            if (r.ntfy > 0) tr.sosThroughNtfy,
                          ].join(' · ')
                        : tr.sosReceivesNoAlarmsPhone,
                  ),
                ),
          ],
        );
      },
    );
  }
}

/// Adults decide how the button behaves: siren, texts without internet,
/// phone numbers and whom each member's button calls.
class SosSettingsScreen extends StatelessWidget {
  const SosSettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return DataBuilder(
      collections: const {Collections.sosSettings, 'members'},
      builder: (context, engine) {
        final s = SosSettings.fromRecord(
          engine.record(Collections.sosSettings, SosSettings.recordId),
        );
        final adults = [
          for (final m in engine.members)
            if (m.isAdult) m,
        ];
        final others = [
          for (final m in engine.members)
            if (!m.isGuest) m,
        ];
        final mayEdit = engine.me?.isAdult ?? false;
        void save(SosSettings value) => engine.put(
          Collections.sosSettings,
          SosSettings.recordId,
          value.toData(),
        );
        final accent = FamioColors.of(context).strong(FamioSection.settings);
        final local = engine.local;
        return SectionPage(
          section: FamioSection.settings,
          title: tr.settingsSos,
          subtitle: local ? tr.sosLocalSubtitle : tr.sosSosAlarmParents,
          maxBodyWidth: 720,
          body: ListView(
            padding: EdgeInsets.only(bottom: listBottomPadding(context)),
            children: [
              SoftCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(local ? tr.sosLocalIntro : tr.sosStartPageBigKids),
                    const SizedBox(height: 8),
                    Text(
                      tr.sosNotRescueService,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ],
                ),
              ),
              if (!mayEdit)
                Padding(
                  padding: EdgeInsets.all(16),
                  child: Text(tr.sosOnlyAdultsCanChange),
                ),
              SwitchListTile(
                secondary: const Icon(AppIcons.siren),
                title: Text(tr.sosSirenPhone),
                subtitle: Text(tr.sosLoudSoundEvenWhen),
                value: s.siren,
                onChanged: mayEdit ? (v) => save(s.copyWith(siren: v)) : null,
              ),
              SwitchListTile(
                secondary: const Icon(AppIcons.chatsCircle),
                title: Text(
                  local
                      ? tr.sosLocalTextTitle
                      : tr.sosTextMessageWithoutInternetShort,
                ),
                subtitle: Text(
                  local
                      ? tr.sosLocalTextHint
                      : AppEnv.onIos
                      ? tr.sosIfPhoneOfflineTextApple
                      : tr.sosIfPhoneOfflineText,
                ),
                value: s.sms,
                onChanged: mayEdit ? (v) => save(s.copyWith(sms: v)) : null,
              ),
              // Apple's own emergency call texts the location too, without
              // a tap and without Famio; Famio cannot start it (#605).
              if (AppEnv.onIos)
                ListTile(
                  leading: const Icon(AppIcons.info),
                  title: Text(tr.sosAppleEmergencySos),
                  subtitle: Text(tr.sosAppleEmergencySosHow),
                ),
              if (mayEdit && !local) ...[
                ListHeading(tr.sosWhoGetsAlarms, color: accent),
                // This device, while it may not show them (#503).
                const NotificationAccessTile(),
                _Reachability(members: others),
              ],
              ListHeading(tr.sosPhoneNumbers, color: accent),
              if (local && !adults.any((m) => m.id != engine.memberId))
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: Text(tr.sosLocalNoPerson),
                ),
              for (final m in others)
                ListTile(
                  leading: const Icon(AppIcons.phone),
                  title: Text(m.name),
                  subtitle: Text(s.phones[m.id] ?? tr.sosNoNumber),
                  trailing: mayEdit ? const Icon(AppIcons.pencilSimple) : null,
                  onTap: !mayEdit
                      ? null
                      : () async {
                          final number = await _askNumber(
                            context,
                            m.name,
                            s.phones[m.id] ?? '',
                          );
                          if (number == null) return;
                          save(
                            s.copyWith(
                              phones: {
                                ...s.phones..remove(m.id),
                                if (number.isNotEmpty) m.id: number,
                              },
                            ),
                          );
                        },
                ),
              ListHeading(tr.sosWhomDoesButtonCall, color: accent),
              for (final m in others)
                DropdownListTile<String>(
                  title: m.name,
                  value: s.call[m.id] ?? '',
                  onChanged: !mayEdit
                      ? null
                      : (v) => save(
                          s.copyWith(
                            call: {
                              ...Map.of(s.call)..remove(m.id),
                              if (v != null && v.isNotEmpty) m.id: v,
                            },
                          ),
                        ),
                  items: [
                    DropdownMenuItem(
                      value: '',
                      // Whom the default calls, whatever is chosen now
                      // (SIC-026).
                      child: Text(
                        tr.sosParentName(
                          engine
                                  .member(s.defaultCallMember(m.id, adults))
                                  ?.name ??
                              tr.sosNobodyNumber,
                        ),
                      ),
                    ),
                    for (final a in adults)
                      if (a.id != m.id && s.phones.containsKey(a.id))
                        DropdownMenuItem(value: a.id, child: Text(a.name)),
                    DropdownMenuItem(
                      value: SosSettings.emergency,
                      child: Text(tr.sosEmergency112),
                    ),
                    DropdownMenuItem(
                      value: SosSettings.none,
                      child: Text(tr.sosDoNotCall),
                    ),
                  ],
                ),
            ],
          ),
        );
      },
    );
  }

  static Future<String?> _askNumber(
    BuildContext context,
    String name,
    String current,
  ) {
    final controller = TextEditingController(text: current);
    return showDialog<String>(
      context: context,
      builder: (context) => DisposeWith(
        controllers: [controller],
        child: AlertDialog(
          title: Text(tr.sosNumberName(name)),
          content: TextField(
            controller: controller,
            autofocus: true,
            keyboardType: TextInputType.phone,
            decoration: InputDecoration(hintText: tr.sosEG01701234567),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(tr.commonCancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, controller.text.trim()),
              child: Text(tr.commonSave),
            ),
          ],
        ),
      ),
    );
  }
}
