import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app_state.dart';
import '../design/app_icons.dart';
import '../design/components.dart';
import '../design/palette.dart';
import '../l10n.dart';
import '../location/location_sharing.dart';

/// What a notification would be for, in Famio's explanation.
enum NotificationReason { reminder, sos, general }

/// Asks for notifications where Famio needs them (#503): the first time
/// someone does something that notifies (sets a reminder, opens the
/// emergency setup), Famio says why in a short dialog, and only after
/// "Weiter" the system asks. Once per device: after "Später" or a no,
/// settings and the start page offer it again, Famio does not ask by itself.
///
/// Nothing shows where notifications are allowed already or where there is
/// nothing to ask (web, Windows, Linux). It may be called right before the
/// editor closes: the dialog shows on the app's own navigator.
Future<void> askForNotifications(
  BuildContext context, {
  NotificationReason why = NotificationReason.reminder,
}) async {
  final state = AppScope.read(context);
  final access = state.notifications;
  final navigator = Navigator.of(context, rootNavigator: true);
  if (access.asked || kIsWeb) return;
  final allowed = await access.refresh();
  if (allowed != false || !navigator.mounted || access.asked) return;
  final go = await showDialog<bool>(
    context: navigator.context,
    builder: (context) => AlertDialog(
      icon: const Icon(AppIcons.bellRing),
      title: Text(tr.notificationsAskTitle),
      content: Text(switch (why) {
        NotificationReason.reminder => tr.notificationsAskReminder,
        NotificationReason.sos => tr.notificationsAskSos,
        NotificationReason.general => tr.notificationsAskGeneral,
      }),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(tr.commonLater),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: Text(tr.commonNext),
        ),
      ],
    ),
  );
  if (go ?? false) {
    await access.request();
  } else {
    await access.later();
  }
}

/// "Erlauben" in settings and on the start page: the system's question
/// where it still asks, else its settings for Famio.
Future<void> allowNotifications(BuildContext context) async {
  final access = AppScope.read(context).notifications;
  final messenger = ScaffoldMessenger.maybeOf(context);
  final askedBefore = access.asked;
  if (await access.request() || !askedBefore) return;
  // Apple's platforms ask once per installation, Android after two noes no
  // more: then only the system's settings can turn them on.
  try {
    if (defaultTargetPlatform == TargetPlatform.macOS) {
      await launchUrl(
        Uri.parse(
          'x-apple.systempreferences:com.apple.Notifications-Settings.extension',
        ),
      );
    } else {
      await LocationSharing.openAppSettings();
    }
  } catch (_) {
    messenger?.showSnackBar(
      SnackBar(content: Text(tr.notificationsOpenSettings)),
    );
  }
}

/// Keeps [NotificationAccess] current while shown: when it appears and
/// when the app comes back (from the system's settings).
mixin _FollowsNotificationAccess<T extends StatefulWidget> on State<T> {
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onResume: () => AppScope.read(context).notifications.refresh(),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) AppScope.read(context).notifications.refresh();
    });
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }
}

/// In settings: shown only while notifications are off on this device.
class NotificationAccessTile extends StatefulWidget {
  const NotificationAccessTile({super.key});

  @override
  State<NotificationAccessTile> createState() => _NotificationAccessTileState();
}

class _NotificationAccessTileState extends State<NotificationAccessTile>
    with _FollowsNotificationAccess {
  @override
  Widget build(BuildContext context) {
    final access = AppScope.read(context).notifications;
    return ListenableBuilder(
      listenable: access,
      builder: (context, _) => !access.missing
          ? const SizedBox.shrink()
          : ListTile(
              leading: Icon(
                AppIcons.bellOff,
                color: FamioColors.of(context).danger,
              ),
              title: Text(tr.notificationsOffTitle),
              subtitle: Text(tr.notificationsOffHint),
              trailing: TextButton(
                onPressed: () => allowNotifications(context),
                child: Text(tr.notificationsAllow),
              ),
              onTap: () => allowNotifications(context),
            ),
    );
  }
}

/// On the start page: notifications are off, but this device has
/// reminders to show. Closed for good with its button.
class NotificationHint extends StatefulWidget {
  const NotificationHint({super.key});

  @override
  State<NotificationHint> createState() => _NotificationHintState();
}

class _NotificationHintState extends State<NotificationHint>
    with _FollowsNotificationAccess {
  @override
  Widget build(BuildContext context) {
    final access = AppScope.read(context).notifications;
    return ListenableBuilder(
      listenable: Listenable.merge([access, access.plannedReminders]),
      builder: (context, _) {
        if (!access.missing ||
            access.hintHidden ||
            access.plannedReminders.value == 0) {
          return const SizedBox.shrink();
        }
        final c = FamioColors.of(context);
        final theme = Theme.of(context);
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: SoftCard(
            color: c.tint(FamioSection.settings),
            padding: const EdgeInsets.fromLTRB(18, 14, 8, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 2, right: 12),
                      child: Icon(AppIcons.bellOff, color: c.inkSoft),
                    ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            tr.notificationsHintTitle,
                            style: theme.textTheme.titleMedium,
                          ),
                          const SizedBox(height: 4),
                          Text(tr.notificationsHintText),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: tr.commonHide,
                      icon: const Icon(AppIcons.x),
                      onPressed: access.hideHint,
                    ),
                  ],
                ),
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: TextButton(
                    onPressed: () => allowNotifications(context),
                    child: Text(tr.notificationsAllow),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
