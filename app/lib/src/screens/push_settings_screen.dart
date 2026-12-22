import 'dart:math';

import 'package:famio_client/famio_client.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app_state.dart';
import '../design/app_icons.dart';
import '../design/components.dart';
import '../design/palette.dart';
import '../platform/web_push.dart';
import '../push/own_push.dart';
import '../reminders/notification_taps.dart';
import '../l10n.dart';
import '../widgets/account_password.dart';
import '../environment.dart';
import '../format.dart';
import '../widgets/notification_ask.dart';

/// Push notifications: directly from the Famio server (own push) or
/// through ntfy.
class PushSettingsScreen extends StatefulWidget {
  const PushSettingsScreen({super.key});

  @override
  State<PushSettingsScreen> createState() => _PushSettingsScreenState();
}

class _PushSettingsScreenState extends State<PushSettingsScreen> {
  late Future<List<PushTarget>> _targets = _load();

  /// Without a server (#635) only this device's own notifications.
  bool get _local => AppScope.read(context).localMode;

  Future<List<PushTarget>> _load() => _local
      ? Future.value(const [])
      : AppScope.read(context).engine!.api.pushTargets();

  void _reload() => setState(() {
    _targets = _load();
  });

  Future<void> _add() async {
    final added = await showDialog<PushTarget>(
      context: context,
      builder: (_) => const _AddTargetDialog(),
    );
    if (added == null || !mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          added.lastError == null
              ? tr.pushTestMessageSentDid
              : tr.pushAddedButError(localizeServerText(added.lastError!)),
        ),
      ),
    );
    _reload();
  }

  Future<void> _test(PushTarget t) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final error = await AppScope.read(
        context,
      ).engine!.api.testPushTarget(t.id);
      messenger.showSnackBar(
        SnackBar(content: Text(error ?? tr.pushTestMessageSent)),
      );
    } on ApiError catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    }
    _reload();
  }

  Future<void> _delete(PushTarget t) async {
    await AppScope.read(context).engine!.api.deletePushTarget(t.id);
    _reload();
  }

  @override
  Widget build(BuildContext context) {
    final c = FamioColors.of(context);
    final accent = c.strong(FamioSection.settings);
    return SectionPage(
      maxBodyWidth: 720,
      section: FamioSection.settings,
      title: tr.pushNotifications,
      subtitle: tr.pushMessagesTasksEventsRequests,

      body: FutureBuilder<List<PushTarget>>(
        future: _targets,
        builder: (context, snapshot) {
          final targets = snapshot.data ?? const [];
          return ListView(
            padding: EdgeInsets.only(bottom: listBottomPadding(context)),
            children: [
              // While this device may not show notifications (#503).
              if (!kIsWeb) const NotificationAccessTile(),
              if (kIsWeb)
                const _WebPushCard()
              else if (!_local)
                const _OwnPushCard(),
              if (AppScope.of(context).reminders != null) ...[
                const SizedBox(height: 12),
                const ReminderTestCard(),
              ],
              const SizedBox(height: 12),
              const QuietHoursCard(),
              const SizedBox(height: 12),
              const NoticeKindsCard(),
              const SizedBox(height: 12),
              // Reminders the device makes itself, not in the browser.
              if (!kIsWeb) ...[
                const _WeekPreviewCard(),
                const SizedBox(height: 12),
                const _DayPreviewCard(),
                const SizedBox(height: 12),
                const _DepartureCard(),
              ],
              if (!_local) ...[
                ListHeading(
                  tr.pushAlternativelyThroughNtfy,
                  color: accent,
                  trailing: TextButton.icon(
                    icon: const Icon(AppIcons.plus, size: 18),
                    label: Text(tr.pushAddDevice),
                    onPressed: _add,
                  ),
                ),
                SoftCard(
                  color: c.tint(FamioSection.settings),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        tr.pushIphonesIfYouAlready,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 6),
                      Text(
                        AppEnv.appleReview
                            ? tr.push1InstallFreeAppStore
                            : tr.push1InstallFreeApp,
                      ),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton.icon(
                          icon: const Icon(AppIcons.arrowSquareOut, size: 18),
                          label: const Text('ntfy.sh'),
                          onPressed: () => launchUrl(
                            Uri.parse('https://ntfy.sh'),
                            mode: LaunchMode.externalApplication,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                if (snapshot.hasError)
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(
                      snapshot.error is ApiError
                          ? (snapshot.error! as ApiError).message
                          : tr.commonLoadingFailed,
                    ),
                  ),
                if (snapshot.connectionState == ConnectionState.waiting)
                  const Padding(
                    padding: EdgeInsets.all(24),
                    child: Center(child: CircularProgressIndicator()),
                  ),

                for (final t in targets)
                  ListTile(
                    leading: Icon(
                      t.lastError == null
                          ? AppIcons.bellRing
                          : AppIcons.warningCircle,
                      color: t.lastError == null ? accent : c.danger,
                    ),
                    title: Text(t.name),
                    subtitle: Text(
                      [
                        t.url,
                        t.details ? tr.pushDetails : tr.pushWithoutDetails,
                        if (t.lastError case final e?) localizeServerText(e),
                      ].join('\n'),
                    ),
                    isThreeLine: true,
                    trailing: Wrap(
                      children: [
                        IconButton(
                          tooltip: tr.pushSendTest,
                          icon: const Icon(AppIcons.paperPlaneRight),
                          onPressed: () => _test(t),
                        ),
                        IconButton(
                          tooltip: tr.commonRemove,
                          icon: Icon(AppIcons.trash, color: c.danger),
                          onPressed: () => _delete(t),
                        ),
                      ],
                    ),
                  ),
              ],
            ],
          );
        },
      ),
    );
  }
}

/// A reminder on trial and the last notifications tapped (#666): whether
/// they come on this device, and whether a tap reaches Famio at all – the
/// lock screen of an iPhone may keep it to itself (#646).
class ReminderTestCard extends StatefulWidget {
  const ReminderTestCard({super.key});

  @override
  State<ReminderTestCard> createState() => _ReminderTestCardState();
}

class _ReminderTestCardState extends State<ReminderTestCard> {
  var _busy = false;

  Future<void> _plan() async {
    final state = AppScope.read(context);
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _busy = true);
    try {
      await askForNotifications(context, why: NotificationReason.general);
      // Planned while they are off, it would only be waited for in vain.
      if (state.notifications.missing) {
        messenger.showSnackBar(
          SnackBar(content: Text(tr.notificationsOffHint)),
        );
        return;
      }
      await state.reminders?.scheduleTest();
      messenger.showSnackBar(SnackBar(content: Text(tr.reminderTestPlanned)));
    } on PlatformException catch (e) {
      messenger.showSnackBar(
        SnackBar(content: Text(e.message ?? tr.pushNotPossible)),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  static String _how(TapState state) => switch (state) {
    TapState.open => tr.tapsOpen,
    TapState.background => tr.tapsBackground,
    TapState.closed => tr.tapsClosed,
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final taps = AppScope.read(context).notificationTaps;
    return SoftCard(
      padding: const EdgeInsets.fromLTRB(18, 14, 18, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(tr.reminderTestTitle, style: theme.textTheme.titleMedium),
          const SizedBox(height: 4),
          Text(tr.reminderTestHint, style: theme.textTheme.bodySmall),
          const SizedBox(height: 10),
          OutlinedButton.icon(
            icon: const Icon(AppIcons.bellRing, size: 18),
            label: Text(tr.reminderTestButton),
            onPressed: _busy ? null : _plan,
          ),
          const SizedBox(height: 14),
          Text(tr.tapsTitle, style: theme.textTheme.titleSmall),
          ListenableBuilder(
            listenable: taps,
            builder: (context, _) => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final t in taps.all)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      [
                        dateTimeLabel(t.at),
                        _how(t.state),
                        if (!t.target) tr.tapsNoTarget,
                      ].join(' · '),
                    ),
                  ),
                if (taps.all.isEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(tr.tapsNone),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          Text(tr.tapsHint, style: theme.textTheme.bodySmall),
        ],
      ),
    );
  }
}

/// The member's quiet time: notifications arrive silently, on every device
/// and through ntfy.
class QuietHoursCard extends StatefulWidget {
  const QuietHoursCard({super.key});

  @override
  State<QuietHoursCard> createState() => _QuietHoursCardState();
}

class _QuietHoursCardState extends State<QuietHoursCard> {
  late QuietHours _quiet = AppScope.read(context).quietHours;
  var _busy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _refresh());
  }

  Future<void> _refresh() async {
    try {
      final quiet = await AppScope.read(context).engine!.api.quietHours();
      if (mounted) setState(() => _quiet = quiet);
    } on ApiError {
      // Offline: show what this device knows.
    }
  }

  Future<void> _save(QuietHours value) async {
    final previous = _quiet;
    setState(() {
      _quiet = value;
      _busy = true;
    });
    final messenger = ScaffoldMessenger.of(context);
    try {
      await AppScope.read(context).setQuietHours(value);
    } on ApiError catch (e) {
      if (mounted) setState(() => _quiet = previous);
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pick({required bool start}) async {
    final minutes = start ? _quiet.start : _quiet.end;
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: minutes ~/ 60, minute: minutes % 60),
      helpText: start ? tr.pushQuietTime : tr.pushQuietTimeUntil,
    );
    if (picked == null) return;
    final value = picked.hour * 60 + picked.minute;
    await _save(
      start ? _quiet.copyWith(start: value) : _quiet.copyWith(end: value),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final q = _quiet;
    return SoftCard(
      padding: const EdgeInsets.fromLTRB(18, 14, 18, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(tr.pushQuietTime2, style: theme.textTheme.titleMedium),
          const SizedBox(height: 4),
          Text(tr.pushDuringTimeMessagesNew, style: theme.textTheme.bodySmall),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            secondary: const Icon(AppIcons.moon),
            title: Text(tr.pushTurnQuietTime),
            value: q.enabled,
            onChanged: _busy ? null : (v) => _save(q.copyWith(enabled: v)),
          ),
          if (q.enabled) ...[
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                OutlinedButton.icon(
                  icon: const Icon(AppIcons.clock, size: 18),
                  label: Text(tr.pushTime(QuietHours.format(q.start))),
                  onPressed: _busy ? null : () => _pick(start: true),
                ),
                OutlinedButton.icon(
                  icon: const Icon(AppIcons.clock, size: 18),
                  label: Text(tr.pushUntilTime(QuietHours.format(q.end))),
                  onPressed: _busy ? null : () => _pick(start: false),
                ),
              ],
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(tr.pushPlaceNotificationsLoudAnyway),
              subtitle: Text(tr.pushEGMiaHas),
              value: q.placesLoud,
              onChanged: _busy ? null : (v) => _save(q.copyWith(placesLoud: v)),
            ),
          ],
        ],
      ),
    );
  }
}

/// Which kinds of notifications reach the member (#344): on every device,
/// in browsers and through ntfy, as the server sends none of a kind
/// switched off. Emergencies and the account's and family's security always
/// come (see NoticeCategory); reminders the member set themselves are no
/// notices of the server.
class NoticeKindsCard extends StatefulWidget {
  const NoticeKindsCard({super.key});

  @override
  State<NoticeKindsCard> createState() => _NoticeKindsCardState();
}

class _NoticeKindsCardState extends State<NoticeKindsCard> {
  late NoticeChoices _choices = AppScope.read(context).noticeChoices;
  var _busy = false;

  static List<(NoticeCategory, IconData, String, String)> get _kinds => [
    (
      NoticeCategory.chat,
      AppIcons.chatsCircle,
      tr.pushKindChat,
      tr.pushKindChatSubtitle,
    ),
    (
      NoticeCategory.tasks,
      AppIcons.listChecks,
      tr.pushKindTasks,
      tr.pushKindTasksSubtitle,
    ),
    (
      NoticeCategory.events,
      AppIcons.calendarBlank,
      tr.pushKindEvents,
      tr.pushKindEventsSubtitle,
    ),
    (
      NoticeCategory.chores,
      AppIcons.star,
      tr.pushKindChores,
      tr.pushKindChoresSubtitle,
    ),
    (
      NoticeCategory.places,
      AppIcons.mapPin,
      tr.pushKindPlaces,
      tr.pushKindPlacesSubtitle,
    ),
    // Its own switch: who wants no arrivals still hears when one is missing.
    (
      NoticeCategory.safety,
      AppIcons.shieldCheck,
      tr.pushKindSafety,
      tr.pushKindSafetySubtitle,
    ),
    (
      NoticeCategory.shopping,
      AppIcons.shoppingCartSimple,
      tr.pushKindShopping,
      tr.pushKindShoppingSubtitle,
    ),
    (
      NoticeCategory.family,
      AppIcons.usersThree,
      tr.pushKindFamily,
      tr.pushKindFamilySubtitle,
    ),
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _refresh());
  }

  Future<void> _refresh() async {
    // Also kept for what this device shows itself (#344).
    final choices = await AppScope.read(context).reloadNoticeChoices();
    if (choices != null && mounted) setState(() => _choices = choices);
  }

  Future<void> _save(NoticeChoices value) async {
    final previous = _choices;
    setState(() {
      _choices = value;
      _busy = true;
    });
    final messenger = ScaffoldMessenger.of(context);
    try {
      await AppScope.read(context).setNoticeChoices(value);
    } on ApiError catch (e) {
      if (mounted) setState(() => _choices = previous);
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SoftCard(
      padding: const EdgeInsets.fromLTRB(18, 14, 18, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(tr.pushKindsTitle, style: theme.textTheme.titleMedium),
          const SizedBox(height: 4),
          Text(tr.pushKindsHint, style: theme.textTheme.bodySmall),
          for (final (category, icon, title, subtitle) in _kinds)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              secondary: Icon(icon),
              title: Text(title),
              subtitle: Text(subtitle),
              value: _choices.allows(category),
              onChanged: _busy
                  ? null
                  : (on) => _save(_choices.withCategory(category, on: on)),
            ),
          // Shown switched on, and it stays so.
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            secondary: const Icon(AppIcons.siren),
            title: Text(tr.pushKindAlways),
            subtitle: Text(tr.pushKindAlwaysSubtitle),
            value: true,
            onChanged: null,
          ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(
              tr.pushKindsOwnReminders,
              style: theme.textTheme.bodySmall,
            ),
          ),
        ],
      ),
    );
  }
}

/// Famio's own push on this device: switch, details, test.
/// Sunday evening's look at the coming week (on this device).
class _DayPreviewCard extends StatelessWidget {
  const _DayPreviewCard();

  static const _defaultMinutes = 7 * 60;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final minutes = state.dayPreview;
    final at = TimeOfDay(
      hour: (minutes ?? _defaultMinutes) ~/ 60,
      minute: (minutes ?? _defaultMinutes) % 60,
    );
    return SoftCard(
      color: FamioColors.of(context).tint(FamioSection.settings),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: Column(
        children: [
          SwitchListTile(
            secondary: const Icon(AppIcons.sun),
            title: Text(tr.pushDayPreview),
            subtitle: Text(tr.pushDayPreviewSubtitle(at.format(context))),
            value: minutes != null,
            onChanged: (on) {
              state.setDayPreview(on ? at.hour * 60 + at.minute : null);
              if (on) askForNotifications(context);
            },
          ),
          if (minutes != null)
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: TextButton.icon(
                icon: const Icon(AppIcons.clock, size: 18),
                label: Text(tr.pushDayPreviewTime),
                onPressed: () async {
                  final picked = await showTimePicker(
                    context: context,
                    initialTime: at,
                  );
                  if (picked != null) {
                    await state.setDayPreview(picked.hour * 60 + picked.minute);
                  }
                },
              ),
            ),
        ],
      ),
    );
  }
}

class _WeekPreviewCard extends StatelessWidget {
  const _WeekPreviewCard();

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    return SoftCard(
      color: FamioColors.of(context).tint(FamioSection.settings),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: SwitchListTile(
        secondary: const Icon(AppIcons.calendarRange),
        title: Text(tr.pushWeekPreview),
        subtitle: Text(tr.pushSundays6PM),
        value: state.weekPreview,
        onChanged: (on) {
          state.setWeekPreview(on);
          if (on) askForNotifications(context);
        },
      ),
    );
  }
}

/// "Rechtzeitig losfahren": on or off, and how this person travels.
class _DepartureCard extends StatelessWidget {
  const _DepartureCard();

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final mode = state.departureMode;
    return SoftCard(
      color: FamioColors.of(context).tint(FamioSection.settings),
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SwitchListTile(
            secondary: const Icon(AppIcons.navigation),
            title: Text(tr.pushDeparture),
            subtitle: Text(tr.pushDepartureSubtitle),
            value: mode != null,
            onChanged: (on) {
              state.setDepartureMode(on ? TripMode.car : null);
              if (on) askForNotifications(context);
            },
          ),
          if (mode != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: SegmentedButton<TripMode>(
                showSelectedIcon: false,
                segments: [
                  for (final (m, icon, label) in [
                    (TripMode.walk, AppIcons.footprints, tr.tripModeWalk),
                    (TripMode.bike, AppIcons.bike, tr.tripModeBike),
                    (TripMode.car, AppIcons.car, tr.tripModeCar),
                    (TripMode.transit, AppIcons.bus, tr.tripModeTransit),
                  ])
                    ButtonSegment(
                      value: m,
                      icon: Icon(icon, size: 18),
                      tooltip: label,
                    ),
                ],
                selected: {mode},
                onSelectionChanged: (s) => state.setDepartureMode(s.first),
              ),
            ),
        ],
      ),
    );
  }
}

/// The web app: Web Push through the browser's push service, also while
/// no tab is open.
class _WebPushCard extends StatefulWidget {
  const _WebPushCard();

  @override
  State<_WebPushCard> createState() => _WebPushCardState();
}

class _WebPushCardState extends State<_WebPushCard> {
  bool? _on;
  var _busy = false;

  @override
  void initState() {
    super.initState();
    // In the Home Assistant panel there is nothing to ask the browser.
    if (AppScope.read(context).panelMode != 'browser') return;
    currentWebPush().then(
      (s) => mounted ? setState(() => _on = s != null) : null,
      onError: (Object _) => mounted ? setState(() => _on = false) : null,
    );
  }

  Future<void> _set(bool on) async {
    final api = AppScope.read(context).engine!.api;
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _busy = true);
    try {
      if (on) {
        final subscription = await startWebPush(
          () async => (await api.webPush()).publicKey,
        );
        if (subscription == null) {
          messenger.showSnackBar(SnackBar(content: Text(tr.webPushDenied)));
        } else {
          final error = await api.subscribeWebPush(
            endpoint: subscription.endpoint,
            p256dh: subscription.p256dh,
            auth: subscription.auth,
            device: browserName,
            test: true,
          );
          messenger.showSnackBar(
            SnackBar(
              content: Text(
                error == null
                    ? tr.pushTestMessageSentDid
                    : tr.pushAddedButError(localizeServerText(error)),
              ),
            ),
          );
        }
      } else if (await stopWebPush() case final endpoint?) {
        await api.unsubscribeWebPush(endpoint);
      }
    } on ApiError catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    } catch (_) {
      messenger.showSnackBar(SnackBar(content: Text(tr.pushNotPossible)));
    }
    final now = await currentWebPush().catchError((Object _) => null);
    if (mounted) {
      setState(() {
        _on = now != null;
        _busy = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final inPanel = AppScope.read(context).panelMode != 'browser';
    final String? reason = inPanel
        ? tr.webPushPanel
        : webPushNeedsHomeScreen
        ? tr.webPushHomeScreen
        : !webPushSupported
        ? tr.webPushUnsupported
        : webPushBlocked
        ? tr.webPushBlocked
        : null;
    return SoftCard(
      padding: const EdgeInsets.fromLTRB(18, 14, 18, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(tr.webPushTitle, style: theme.textTheme.titleMedium),
          const SizedBox(height: 4),
          Text(tr.webPushHint, style: theme.textTheme.bodySmall),
          if (reason != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Text(reason),
            )
          else
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(tr.webPushSwitch),
              subtitle: Text(browserName),
              value: _on ?? false,
              onChanged: _busy || _on == null ? null : _set,
            ),
        ],
      ),
    );
  }
}

class _OwnPushCard extends StatefulWidget {
  const _OwnPushCard();

  @override
  State<_OwnPushCard> createState() => _OwnPushCardState();
}

class _OwnPushCardState extends State<_OwnPushCard>
    with WidgetsBindingObserver {
  OwnPushStatus? _status;
  var _busy = false;

  OwnPush? get _push => AppScope.read(context).ownPush;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Back from Android's settings (notifications, battery).
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _load();
  }

  Future<void> _load() async {
    final status = await _push?.status();
    if (mounted) setState(() => _status = status);
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await action();
    } on ApiError catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    } on PlatformException catch (e) {
      messenger.showSnackBar(
        SnackBar(content: Text(e.message ?? tr.pushNotPossible)),
      );
    } finally {
      await _load();
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final push = _push;
    final status = _status;
    final c = FamioColors.of(context);
    final theme = Theme.of(context);
    if (push == null) {
      return Padding(
        padding: EdgeInsets.all(16),
        child: Text(tr.pushNotificationsNotAvailableDevice),
      );
    }
    final enabled = status?.enabled ?? push.active;
    return SoftCard(
      padding: const EdgeInsets.fromLTRB(18, 14, 18, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(tr.pushDirectlyThroughFamio, style: theme.textTheme.titleMedium),
          const SizedBox(height: 4),
          Text(
            OwnPush.native
                ? tr.pushFamioKeepsConnectionServer
                : tr.pushLongFamioRunningReports,
            style: theme.textTheme.bodySmall,
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(OwnPush.native ? tr.pushPhone : tr.pushDevice),
            value: enabled,
            onChanged: _busy || status == null
                ? null
                : (v) {
                    _run(() => push.setEnabled(v));
                    // Android's service asks for itself.
                    if (v && !OwnPush.native) {
                      askForNotifications(
                        context,
                        why: NotificationReason.general,
                      );
                    }
                  },
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(tr.pushShowContents),
            subtitle: Text(
              tr.pushNamesTextsEG(
                OwnPush.native ? tr.pushLockScreenNeverShows : '',
              ),
            ),
            value: status?.details ?? true,
            onChanged: _busy || status == null
                ? null
                : (v) => _run(() async {
                    final state = AppScope.read(context);
                    await push.setDetails(v);
                    state.remindersChanged();
                    // The lock screen's running timers too (#629).
                    state.live.refresh();
                  }),
          ),
          if (enabled && OwnPush.native && status != null) ...[
            if (!status.notifications)
              _Hint(
                icon: AppIcons.warningCircle,
                color: c.danger,
                text: tr.pushAndroidDoesNotAllow,
                action: tr.sectionSettings,
                onPressed: () => _run(
                  () => const MethodChannel(
                    'famio/location',
                  ).invokeMethod('openAppSettings'),
                ),
              ),
            if (!status.batteryUnrestricted)
              _Hint(
                icon: AppIcons.warningCircle,
                color: c.danger,
                text: tr.pushBatteryOptimizationAndroidMay,
                action: tr.pushExempt,
                onPressed: () => _run(
                  () => const MethodChannel(
                    'famio/location',
                  ).invokeMethod('openBatterySettings'),
                ),
              ),
          ],
          if (enabled)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                icon: const Icon(AppIcons.paperPlaneRight, size: 18),
                label: Text(tr.pushSendTest),
                onPressed: _busy
                    ? null
                    : () => _run(() async {
                        await push.test();
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text(tr.pushTestMessageItsWay)),
                          );
                        }
                      }),
              ),
            ),
        ],
      ),
    );
  }
}

class _Hint extends StatelessWidget {
  const _Hint({
    required this.icon,
    required this.color,
    required this.text,
    required this.action,
    required this.onPressed,
  });

  final IconData icon;
  final Color color;
  final String text;
  final String action;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      children: [
        Icon(icon, color: color, size: 20),
        const SizedBox(width: 10),
        Expanded(child: Text(text)),
        TextButton(onPressed: onPressed, child: Text(action)),
      ],
    ),
  );
}

class _AddTargetDialog extends StatefulWidget {
  const _AddTargetDialog();

  @override
  State<_AddTargetDialog> createState() => _AddTargetDialogState();
}

class _AddTargetDialogState extends State<_AddTargetDialog> {
  static String _topic() {
    const chars = 'abcdefghijkmnpqrstuvwxyz23456789';
    final random = Random.secure();
    return 'famio-${List.generate(20, (_) => chars[random.nextInt(chars.length)]).join()}';
  }

  final _name = TextEditingController(text: tr.commonPhone);
  final _url = TextEditingController(text: 'https://ntfy.sh/${_topic()}');
  final _token = TextEditingController();
  var _details = false;
  var _busy = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _url.dispose();
    _token.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final password = await askAccountPassword(context);
      if (password == null || !mounted) return;
      final target = await AppScope.read(context).engine!.api.addPushTarget(
        password: password,
        name: _name.text.trim(),
        url: _url.text.trim(),
        token: _token.text.trim().isEmpty ? null : _token.text.trim(),
        details: _details,
      );
      if (mounted) Navigator.pop(context, target);
    } on ApiError catch (e) {
      setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final topic = Uri.tryParse(_url.text)?.pathSegments.lastOrNull ?? '';
    return AlertDialog(
      scrollable: true,
      title: Text(tr.pushAddDevice),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: _name,
              decoration: InputDecoration(labelText: tr.pushDeviceName),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _url,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: tr.pushNtfyTopicAddress,
                helperText: tr.pushOwnNtfyServerAdjust,
                helperMaxLines: 3,
                suffixIcon: IconButton(
                  tooltip: tr.pushCopyTopic,
                  icon: const Icon(AppIcons.copy),
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: topic));
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text(tr.pushTopicCopied(topic))),
                    );
                  },
                ),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              tr.pushNtfyAppSubscribeTopic(
                topic,
                Uri.tryParse(_url.text)?.host == 'ntfy.sh'
                    ? ''
                    : tr.pushServerServer(
                        Uri.tryParse(_url.text)?.origin ?? '',
                      ),
              ),
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _token,
              decoration: InputDecoration(
                labelText: tr.pushAccessTokenOptional,
                helperText: tr.pushOnlyProtectedNtfyServers,
              ),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(tr.pushShowDetails),
              subtitle: Text(tr.pushSendNamesTextsToo),
              value: _details,
              onChanged: (v) => setState(() => _details = v),
            ),
            if (_error != null)
              Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: Text(tr.commonCancel),
        ),
        FilledButton(
          onPressed: _busy ? null : _submit,
          child: Text(tr.pushAddTest),
        ),
      ],
    );
  }
}
