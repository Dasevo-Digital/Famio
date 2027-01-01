import 'kiosk_screen.dart';
import 'push_settings_screen.dart';
import 'sos_screens.dart';
import 'loans_screen.dart';
import 'wishes_screen.dart';
import 'package:famio_client/famio_client.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:intl/intl.dart';
import 'package:package_info_plus/package_info_plus.dart';
import '../design/app_icons.dart';

import 'package:home_widget/home_widget.dart';

import '../app_state.dart';
import '../environment.dart';
import '../home_widget/widget_sync.dart';
import '../data/family_data.dart';
import '../data/ocr.dart';
import '../design/components.dart';
import '../design/palette.dart';
import 'location/pause_dialog.dart';
import '../widgets/app_update_banner.dart';
import '../widgets/sign_out.dart';
import '../widgets/dispose_with.dart';
import '../widgets/data_builder.dart';
import '../widgets/birthday_field.dart';
import '../widgets/form_dialog.dart';
import '../widgets/sync_issues_dialog.dart';
import '../widgets/member_avatar.dart';
import '../widgets/trust_certificate.dart';
import '../widgets/password_reveal.dart';
import 'deferred_sections.dart';
import '../widgets/account_widgets.dart';
import 'security_screens.dart';
import '../widgets/data_export.dart';
import 'deadlines_screen.dart';
import 'waste_screen.dart';
import '../widgets/whats_new.dart';
import '../l10n.dart';
import '../widgets/section_tips.dart';
import 'member_emergency_screen.dart';
import 'device_pairing_screen.dart';
import 'trash_screen.dart';
import '../widgets/famio_tour.dart';
import '../platform/live_activities.dart';
import '../security/app_lock.dart';
import 'health_sources_screen.dart';
import 'local_mode_screens.dart';
import '../widgets/notification_ask.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final me = state.me!;
    final engine = state.engine!;
    final c = FamioColors.of(context);
    final accent = c.strong(FamioSection.settings);
    // Famio without a server (#635): no account, server or sync to show.
    final local = state.localMode;

    return SectionPage(
      maxBodyWidth: 960,
      section: FamioSection.settings,
      title: tr.sectionSettings,
      subtitle: tr.settingsSubtitle,
      body: ListView(
        padding: EdgeInsets.only(top: 8, bottom: listBottomPadding(context)),
        children: [
          SoftCard(
            child: Row(
              children: [
                MemberAvatar(me, radius: 30),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        me.name,
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      Text(
                        local
                            ? tr.localSettingsSubtitle
                            : '@${me.username}${me.isAdmin ? tr.settingsAdministrator2 : ''}',
                        style: TextStyle(color: c.inkSoft),
                      ),
                    ],
                  ),
                ),
                BubbleButton(
                  icon: AppIcons.pencilSimple,
                  tooltip: context.l10n.settingsEditProfile,
                  onPressed: () => showProfileEditor(context),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          if (me.isAdmin) ...[
            const SizedBox(height: 8),
            SoftCard(
              color: c.tint(FamioSection.settings),
              onTap: () => Navigator.of(
                context,
              ).push(MaterialPageRoute<void>(builder: (_) => adminPage())),
              child: Row(
                children: [
                  IconBlob(
                    AppIcons.shieldUser,
                    color: accent,
                    background: c.surface.withValues(alpha: 0.7),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          tr.settingsServerAdministration,
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        Text(
                          context.l10n.settingsServerAdminSubtitle,
                          style: TextStyle(color: c.inkSoft),
                        ),
                      ],
                    ),
                  ),
                  Icon(AppIcons.caretRight, color: c.inkSoft),
                ],
              ),
            ),
          ],
          if (local)
            SoftCard(
              color: c.tint(FamioSection.settings),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const LocalDataScreen(),
                ),
              ),
              child: Row(
                children: [
                  IconBlob(
                    AppIcons.smartphone,
                    color: accent,
                    background: c.surface.withValues(alpha: 0.7),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          tr.localTitle,
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        Text(switch (state.lastLocalBackup) {
                          final last? => tr.localBackupLast(
                            DateFormat.yMMMd(appLanguage).format(last),
                          ),
                          null => tr.localBackupNever,
                        }, style: TextStyle(color: c.inkSoft)),
                      ],
                    ),
                  ),
                  Icon(AppIcons.caretRight, color: c.inkSoft),
                ],
              ),
            ),
          ListHeading(context.l10n.settingsAccount, color: accent),
          if (local)
            const SizedBox.shrink()
          else if (state.panelMode == 'server')
            // Home Assistant signs in here; the page of the add-on sets a
            // password for the phone and computer apps.
            ListTile(
              leading: const Icon(AppIcons.password),
              title: Text(context.l10n.settingsConnectApps),
              subtitle: Text(context.l10n.settingsConnectAppsSubtitle),
              onTap: () => launchUrl(
                Uri.parse(state.serverUrl!).replace(query: 'info'),
                webOnlyWindowName: '_self',
              ),
            )
          else
            ListTile(
              leading: const Icon(AppIcons.password),
              title: Text(context.l10n.settingsChangePassword),
              onTap: () => showChangePasswordDialog(context),
            ),
          if (!local) ...[
            ListTile(
              leading: const Icon(AppIcons.cloudArrowDown),
              title: Text(context.l10n.settingsExport),
              subtitle: Text(context.l10n.settingsExportSubtitle),
              onTap: () => exportData(context),
            ),
            ListTile(
              leading: const Icon(AppIcons.shieldCheck),
              title: Text(context.l10n.settingsSecurity),
              subtitle: Text(context.l10n.settingsSecuritySubtitle),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const SecurityScreen()),
              ),
            ),
            ListTile(
              leading: const Icon(AppIcons.devices),
              title: Text(context.l10n.settingsMyDevices),
              subtitle: Text(context.l10n.settingsMyDevicesSubtitle),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const MyDevicesScreen(),
                ),
              ),
            ),
          ],
          if (HomeWidgetSync.supported)
            ListTile(
              leading: const Icon(AppIcons.smartphone),
              title: Text(context.l10n.settingsWidget),
              subtitle: Text(context.l10n.settingsWidgetSubtitle),
              onTap: () async {
                final messenger = ScaffoldMessenger.of(context);
                final l = context.l10n;
                if (await HomeWidget.isRequestPinWidgetSupported() == true) {
                  await HomeWidget.requestPinWidget(
                    qualifiedAndroidName:
                        'de.status403.famio.FamioWidgetProvider',
                  );
                } else {
                  messenger.showSnackBar(
                    SnackBar(content: Text(l.settingsWidgetHint)),
                  );
                }
              },
            ),
          ListTile(
            leading: const Icon(AppIcons.gift),
            title: Text(context.l10n.settingsWishes),
            subtitle: Text(context.l10n.settingsWishesSubtitle),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const WishesScreen()),
            ),
          ),
          // The server keeps the trash: none without one.
          if (!local)
            ListTile(
              leading: const Icon(AppIcons.trash),
              title: Text(tr.trashTitle),
              subtitle: Text(tr.trashHint),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const TrashScreen()),
              ),
            ),
          if (!me.isGuest) ...[
            ListTile(
              leading: const Icon(AppIcons.wrench),
              title: Text(context.l10n.settingsDeadlines),
              subtitle: Text(context.l10n.settingsDeadlinesSubtitle),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const DeadlinesScreen(),
                ),
              ),
            ),
            ListTile(
              leading: const Icon(AppIcons.package),
              title: Text(tr.loansTitle),
              subtitle: Text(tr.loansSubtitle),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const LoansScreen()),
              ),
            ),
            ListTile(
              leading: const Icon(AppIcons.recycle),
              title: Text(context.l10n.settingsWaste),
              subtitle: Text(context.l10n.settingsWasteSubtitle),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const WasteScreen()),
              ),
            ),
          ],
          ListTile(
            leading: const Icon(AppIcons.siren),
            title: Text(context.l10n.settingsSos),
            subtitle: Text(context.l10n.settingsSosSubtitle),
            onTap: () {
              Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const SosSettingsScreen(),
                ),
              );
              // Adults get the alarms: where they set them up, Famio asks
              // for notifications (#503).
              if (me.isAdult) {
                askForNotifications(context, why: NotificationReason.sos);
              }
            },
          ),
          // Health data: only adults have it (see Collections.adultReadable).
          if (me.isAdult)
            ListTile(
              leading: const Icon(AppIcons.firstAidKit),
              title: Text(tr.memberEmergencyMine),
              subtitle: Text(tr.memberEmergencyMineSubtitle),
              onTap: () => showMemberEmergency(context, me.id),
            ),
          // Also in the Home Assistant panel (#563): no browser
          // notifications there, but quiet hours and ntfy.
          ListTile(
            leading: const Icon(AppIcons.bellRing),
            title: Text(context.l10n.settingsPush),
            subtitle: Text(context.l10n.settingsPushSubtitle),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const PushSettingsScreen(),
              ),
            ),
          ),
          ListHeading(context.l10n.settingsThisDevice, color: accent),
          // Only while notifications are off on this device (#503).
          if (!kIsWeb) const NotificationAccessTile(),
          const _AppLockTile(),
          if (LiveActivities.supported) const _LiveActivitiesTile(),
          // Left here from before signing in to the server (#641).
          if (!local && state.hasLocalData)
            ListTile(
              leading: const Icon(AppIcons.smartphone),
              title: Text(tr.localLeftTitle),
              subtitle: Text(tr.localLeftSubtitle),
              onTap: () => deleteLeftLocalData(context),
            ),
          ListTile(
            leading: const Icon(AppIcons.tv),
            title: Text(context.l10n.settingsOpenKiosk),
            subtitle: Text(context.l10n.settingsOpenKioskSubtitle),
            onTap: () => openKiosk(context),
          ),
          if (!kIsWeb)
            SwitchListTile(
              secondary: const Icon(AppIcons.monitor),
              title: Text(context.l10n.settingsKioskAutostart),
              value: state.kioskAutostart,
              onChanged: state.setKioskAutostart,
            ),
          DropdownListTile<ThemeMode>(
            leading: const Icon(AppIcons.moon),
            title: context.l10n.settingsAppearance,
            value: state.themeMode.value,
            items: [
              for (final (mode, label) in [
                (ThemeMode.system, context.l10n.settingsAppearanceSystem),
                (ThemeMode.light, context.l10n.settingsAppearanceLight),
                (ThemeMode.dark, context.l10n.settingsAppearanceDark),
              ])
                DropdownMenuItem(value: mode, child: Text(label)),
            ],
            onChanged: state.setThemeMode,
          ),
          SwitchListTile(
            secondary: const Icon(AppIcons.contrast),
            title: Text(context.l10n.settingsHighContrast),
            subtitle: Text(context.l10n.settingsHighContrastSubtitle),
            value: state.highContrast.value,
            onChanged: state.setHighContrast,
          ),
          DropdownListTile<String>(
            leading: const Icon(AppIcons.languages),
            title: context.l10n.settingsLanguage,
            value: state.language.value,
            items: [
              DropdownMenuItem(
                value: 'system',
                child: Text(context.l10n.languageSystem),
              ),
              for (final MapEntry(key: code, value: name)
                  in appLanguages.entries)
                DropdownMenuItem(value: code, child: Text(name)),
            ],
            onChanged: (v) => state.setLanguage(v ?? 'system'),
          ),
          if (kIsWeb)
            SwitchListTile(
              secondary: const Icon(AppIcons.database),
              title: Text(context.l10n.settingsKeepWebData),
              subtitle: Text(context.l10n.settingsKeepWebDataSubtitle),
              value: state.keepWebData,
              onChanged: state.setKeepWebData,
            ),
          // Without a server the files are only here: nothing to free.
          if (!kIsWeb && state.files != null && !local)
            const _DeviceStorageTile(),
          if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android)
            const _BuiltInModelsTile(),
          if (!local) ...[
            ListHeading(context.l10n.settingsSync, color: accent),
            ListTile(
              leading: const Icon(AppIcons.hardDrives),
              title: Text(context.l10n.settingsServer),
              subtitle: Text(
                state.panelMode == 'server'
                    ? tr.settingsInHomeAssistant
                    : state.panelMode == 'client'
                    ? tr.settingsViaHomeAssistant
                    : state.serverUrl ?? '',
              ),
            ),
            if (!kIsWeb) _ConnectionSecurityTile(url: state.serverUrl),
            StreamBuilder<SyncStatus>(
              stream: engine.statusChanges,
              initialData: engine.status,
              builder: (context, snapshot) {
                final status = snapshot.data!;
                final last = status.lastSync;
                return ListTile(
                  leading: const Icon(AppIcons.arrowsClockwise),
                  title: Text(
                    status.state == SyncState.attention
                        ? tr.syncReviewChanges
                        : context.l10n.settingsSyncNow,
                  ),
                  subtitle: Text(switch (status.state) {
                    SyncState.syncing => tr.settingsSyncRunning,
                    SyncState.offline => tr.settingsOfflineMessage(
                      status.message ?? tr.commonServerUnreachable,
                    ),
                    SyncState.attention => tr.syncBlockedTitle(
                      engine.blockedChanges.length,
                    ),
                    _ when last != null => tr.settingsLastTime(
                      DateFormat.MMMd(appLanguage).add_jm().format(last),
                    ),
                    _ => tr.settingsNotSynced,
                  }),
                  onTap: () => showSyncIssues(context, engine),
                );
              },
            ),
          ],
          ListHeading(context.l10n.settingsFamily, color: accent),
          if (local)
            const LocalPeopleList()
          else
            DataBuilder(
              collections: const {'members'},
              builder: (context, engine) => Column(
                children: [
                  for (final m in engine.members)
                    ListTile(
                      leading: MemberAvatar(m),
                      title: Text(m.name),
                      subtitle: Text(
                        [
                          '@${m.username}',
                          if (m.role != MemberRole.adult) m.role.label,
                          if (m.isAdmin) tr.settingsAdministrator,
                        ].join(' · '),
                      ),
                    ),
                ],
              ),
            ),
          const SizedBox(height: 8),
          if (state.canSignOut)
            ListTile(
              leading: Icon(AppIcons.signOut, color: c.danger),
              title: Text(
                context.l10n.settingsSignOut,
                style: TextStyle(color: c.danger),
              ),
              subtitle: Text(
                state.panelMode == 'client'
                    ? tr.settingsSignOutHa
                    : tr.settingsSignOutSubtitle,
              ),
              // Changes the last sync could not send: asked first (#337).
              // Signing out would end location sharing: parents' code
              // first.
              onTap: () => signOutAsking(
                context,
                more: () => confirmSharingEnds(context),
              ),
            ),
          // Without a server: "Alle Daten löschen" on its page.
          if (local)
            const SizedBox.shrink()
          // A child's account is removed by an adult (GRU-134).
          else if (state.me?.isChild ?? false)
            ListTile(
              enabled: false,
              leading: const Icon(AppIcons.userMinus),
              title: Text(context.l10n.settingsDeleteAccount),
              subtitle: Text(tr.settingsDeleteAccountChildHint),
            )
          else
            ListTile(
              leading: Icon(AppIcons.userMinus, color: c.danger),
              title: Text(
                context.l10n.settingsDeleteAccount,
                style: TextStyle(color: c.danger),
              ),
              subtitle: Text(context.l10n.settingsDeleteAccountSubtitle),
              onTap: () => deleteOwnAccount(context),
            ),
          ListHeading(context.l10n.settingsAbout, color: accent),
          VersionTile(api: engine.api),
          // The web app comes with the server and is never older; without
          // a server there are no packages to compare with.
          if (!kIsWeb && !local)
            ListTile(
              leading: const Icon(AppIcons.cloudArrowDown),
              title: Text(tr.settingsCheckUpdates),
              subtitle: Text(tr.settingsCheckUpdatesSubtitle),
              onTap: () => checkForAppUpdate(context),
            ),
          ListTile(
            leading: const Icon(AppIcons.calendarHeart),
            title: Text(tr.yearReviewMenu),
            subtitle: Text(tr.yearReviewMenuSubtitle),
            onTap: () => Navigator.of(
              context,
            ).push(MaterialPageRoute<void>(builder: (_) => yearReviewPage())),
          ),
          ListTile(
            leading: const Icon(AppIcons.question),
            title: Text(tr.tourMenu),
            subtitle: Text(tr.tourMenuSubtitle),
            onTap: () => startTourFromShell(context),
          ),
          const _TipsTile(),
          ListTile(
            leading: const Icon(AppIcons.sparkle),
            title: Text(context.l10n.settingsWhatsNew),
            subtitle: Text(context.l10n.settingsWhatsNewSubtitle),
            onTap: () async {
              final List<ChangelogEntry> entries;
              try {
                entries = await loadChangelog();
              } catch (_) {
                // Not shipped or not served (#599): say so instead of
                // doing nothing.
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text(context.l10n.commonLoadingFailed)),
                  );
                }
                return;
              }
              if (context.mounted) {
                await showWhatsNew(context, entries.take(5).toList());
              }
            },
          ),
          ListTile(
            leading: const Icon(AppIcons.shieldCheck),
            title: Text(tr.settingsPrivacy),
            subtitle: Text(tr.settingsPrivacySubtitle),
            trailing: const Icon(AppIcons.arrowSquareOut, size: 18),
            onTap: () => launchUrl(
              Uri.parse(AppEnv.privacyUrlFor(appLanguage)),
              mode: LaunchMode.externalApplication,
            ),
          ),
          ListTile(
            leading: const Icon(AppIcons.stethoscope),
            title: Text(tr.sourcesTitle),
            subtitle: Text(tr.sourcesSubtitle),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const HealthSourcesScreen(),
              ),
            ),
          ),
          ListTile(
            leading: const Icon(AppIcons.fileText),
            title: Text(tr.settingsLicenses),
            subtitle: Text(tr.settingsLicensesSubtitle),
            onTap: () => showLicensePage(
              context: context,
              applicationName: AppEnv.appName,
            ),
          ),
          // A payment page: only for adults, and not in store builds.
          if (me.isAdult && !AppEnv.storeBuild)
            ListTile(
              leading: const Icon(AppIcons.heart),
              title: Text(tr.supportTitle),
              subtitle: Text(tr.supportSubtitle),
              trailing: const Icon(AppIcons.arrowSquareOut, size: 18),
              onTap: () => launchUrl(
                Uri.parse(AppEnv.supportUrl),
                mode: LaunchMode.externalApplication,
              ),
            ),
        ],
      ),
    );
  }
}

/// Deletes the signed-in member's own account, after asking for the
/// password (and the second factor). Also a carer's, which ends its care
/// access early (#316).
Future<void> deleteOwnAccount(BuildContext context) async {
  final state = AppScope.read(context);
  final me = state.me!;
  final engine = state.engine!;
  // The server keeps the last administrator (#500): say why and what to
  // do before asking for a password.
  final admins = engine.members.where((m) => m.isAdmin && !m.isService);
  if (me.isAdmin && admins.length <= 1) {
    final others = engine.members.any((m) => m.id != me.id && m.isAdult);
    final open = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr.settingsLastAdminTitle),
        content: Text(
          others ? tr.settingsLastAdminOthers : tr.settingsLastAdminAlone,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(tr.commonClose),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(tr.settingsOpenAdministration),
          ),
        ],
      ),
    );
    if (open == true && context.mounted) {
      await Navigator.of(
        context,
      ).push(MaterialPageRoute<void>(builder: (_) => adminPage()));
    }
    return;
  }
  // Accounts that sign in without a password (SSO, passkey) have none to
  // type in.
  var hasPassword = true;
  try {
    hasPassword = await engine.api.hasPassword();
  } on ApiError {
    // Offline: the deletion itself will tell.
  }
  if (!context.mounted) return;
  final password = TextEditingController();
  final code = TextEditingController();
  var confirmed = false;
  await showDialog<void>(
    context: context,
    builder: (context) => FormDialog(
      title: tr.settingsDeleteAccountConfirm,
      submitLabel: tr.settingsDeleteAccountButton,
      controllers: [password, code],
      fields: [
        Text(tr.settingsAccountSessionsPersonalConnections),
        if (hasPassword)
          PasswordReveal(
            builder: (_, obscure, toggle) => TextField(
              controller: password,
              obscureText: obscure,
              contextMenuBuilder: PasswordReveal.contextMenu,
              autofocus: true,
              decoration: InputDecoration(
                suffixIcon: toggle,
                labelText: context.l10n.settingsPasswordConfirm,
              ),
            ),
          ),
        TextField(
          controller: code,
          keyboardType: TextInputType.number,
          decoration: InputDecoration(
            labelText: context.l10n.settingsTwoFactorCode,
          ),
        ),
      ],
      onSubmit: () async {
        await state.engine!.api.deleteMyAccount(
          password: password.text,
          code: code.text.trim().isEmpty ? null : code.text.trim(),
        );
        confirmed = true;
      },
    ),
  );
  if (confirmed && context.mounted) {
    await state.signOut(
      notice: tr.settingsAccountNameWasDeleted(me.displayName),
    );
  }
}

/// Changing the password also signs out every other device.
Future<void> showChangePasswordDialog(BuildContext context) async {
  final current = TextEditingController();
  final next = TextEditingController();
  final api = AppScope.engineOf(context).api;
  var calendarApps = 0;
  await showDialog<void>(
    context: context,
    builder: (context) => FormDialog(
      title: tr.settingsChangePassword,
      controllers: [current, next],
      fields: [
        Text(tr.settingsPasswordChangeNote),
        const SizedBox(height: 8),
        PasswordReveal(
          builder: (_, obscure, toggle) => TextField(
            controller: current,
            obscureText: obscure,
            contextMenuBuilder: PasswordReveal.contextMenu,
            decoration: InputDecoration(
              suffixIcon: toggle,
              labelText: context.l10n.settingsCurrentPassword,
            ),
          ),
        ),
        PasswordReveal(
          builder: (_, obscure, toggle) => TextField(
            controller: next,
            obscureText: obscure,
            contextMenuBuilder: PasswordReveal.contextMenu,
            decoration: InputDecoration(
              suffixIcon: toggle,
              labelText: context.l10n.settingsNewPassword,
            ),
          ),
        ),
      ],
      onSubmit: () async => calendarApps = await api.changePassword(
        currentPassword: current.text,
        newPassword: next.text,
      ),
    ),
  );
  if (calendarApps == 0 || !context.mounted) return;
  // They would go on asking with the old one without a word (#719).
  await showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      scrollable: true,
      title: Text(tr.settingsPasswordCalendarsTitle),
      content: Text(tr.settingsPasswordCalendarsBody(calendarApps)),
      actions: [
        FilledButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr.commonOk),
        ),
      ],
    ),
  );
}

/// Lets members change their own name and avatar color.
Future<void> showProfileEditor(BuildContext context) async {
  final state = AppScope.read(context);
  // Without a server the profile is kept here (#635).
  if (state.localMode) {
    return editLocalPerson(context, state.me!, own: true);
  }
  final me = state.me!;
  final engine = state.engine!;
  final name = TextEditingController(text: me.displayName);
  var color = me.color;
  var birthday = engine.member(me.id)?.birthday ?? me.birthday;
  await showDialog<void>(
    context: context,
    builder: (context) => FormDialog(
      title: tr.settingsMyProfile,
      controllers: [name],
      fields: [
        TextField(
          controller: name,
          textCapitalization: TextCapitalization.words,
          decoration: InputDecoration(
            labelText: context.l10n.settingsDisplayName,
          ),
        ),
        StatefulBuilder(
          builder: (context, setState) => AvatarColorPicker(
            selected: color,
            onChanged: (v) => setState(() => color = v),
          ),
        ),
        StatefulBuilder(
          builder: (context, setState) => BirthdayField(
            value: birthday,
            onChanged: (v) => setState(() => birthday = v),
          ),
        ),
      ],
      onSubmit: () async {
        await engine.api.updateMe(
          displayName: name.text,
          color: color,
          birthday: birthday,
          clearBirthday: birthday == null,
        );
        await engine.refreshMembers();
      },
    ),
  );
}

/// The own signed-in devices; other devices can be signed out.
class MyDevicesScreen extends StatefulWidget {
  const MyDevicesScreen({super.key});

  @override
  State<MyDevicesScreen> createState() => _MyDevicesScreenState();
}

class _MyDevicesScreenState extends State<MyDevicesScreen> {
  late Future<List<DeviceSession>> _sessions;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    _sessions = AppScope.read(context).engine!.api.mySessions();
  }

  /// Signs [session] out. A phone's location sharing needs the parents'
  /// code when the family set one (#594): it goes without first and asks
  /// only when the server wants the code, so a family without one and
  /// older servers are not asked for it.
  Future<bool> _signOut(DeviceSession session) async {
    final api = AppScope.read(context).engine!.api;
    final messenger = ScaffoldMessenger.of(context);
    try {
      await api.deleteMySession(session.id);
      return true;
    } on ApiError catch (e) {
      if (!session.location || e.code != 'wrong_code') {
        messenger.showSnackBar(SnackBar(content: Text(e.message)));
        return false;
      }
    }
    if (!mounted) return false;
    return signOutLocationSession(
      context,
      api: api,
      sessionId: session.id,
      device: DeviceTile.deviceLabel(session.device ?? tr.adminUnknownDevice),
    );
  }

  /// Someone else signed in with this account: sign that device out, then
  /// change the password, which signs out every other device too and keeps
  /// whoever knows the old one from coming back.
  Future<void> _notMe(DeviceSession session) async {
    final device = DeviceTile.deviceLabel(
      session.device ?? tr.adminUnknownDevice,
    );
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr.devicesNotMeTitle),
        content: Text(tr.devicesNotMeBody(device)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(context.l10n.commonCancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(tr.devicesNotMeConfirm),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    if (!await _signOut(session) || !mounted) return;
    setState(_load);
    messenger.showSnackBar(
      SnackBar(content: Text(tr.devicesNotMeSignedOut(device))),
    );
    await showChangePasswordDialog(context);
    if (mounted) setState(_load);
  }

  @override
  Widget build(BuildContext context) {
    return SectionPage(
      maxBodyWidth: 960,
      section: FamioSection.settings,
      title: tr.settingsMyDevices,
      subtitle: tr.settingsMyDevicesTitleSubtitle,
      actions: [
        BubbleButton(
          icon: AppIcons.qrCode,
          tooltip: tr.pairTitle,
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => const DevicePairingScreen(),
            ),
          ),
        ),
      ],
      body: FutureBuilder(
        future: _sessions,
        builder: (context, snapshot) => ApiFutureView(
          snapshot: snapshot,
          onRetry: () => setState(_load),
          builder: (sessions) => ListView(
            padding: EdgeInsets.only(bottom: listBottomPadding(context)),
            children: [
              for (final s in sessions)
                DeviceTile(
                  session: s,
                  onSignOut: s.current
                      ? null
                      : () async {
                          if (await _signOut(s) && mounted) setState(_load);
                        },
                  onNotMe: () => _notMe(s),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Shows whether the connection to the server is encrypted and offers to
/// switch a plain home network connection to the server's HTTPS port.
class _ConnectionSecurityTile extends StatefulWidget {
  const _ConnectionSecurityTile({required this.url});

  final String? url;

  @override
  State<_ConnectionSecurityTile> createState() =>
      _ConnectionSecurityTileState();
}

class _ConnectionSecurityTileState extends State<_ConnectionSecurityTile> {
  var _busy = false;

  Future<void> _encrypt() async {
    final state = AppScope.read(context);
    final messenger = ScaffoldMessenger.of(context);
    final l = context.l10n;
    setState(() => _busy = true);
    try {
      await state.encryptConnection(
        trust: (fingerprint) => confirmCertificate(context, fingerprint),
      );
      messenger.showSnackBar(SnackBar(content: Text(l.settingsNowEncrypted)));
    } on ApiError catch (e) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            e.isNetwork
                ? tr.settingsServerDoesNotOffer(AppState.defaultTlsPort)
                : e.message,
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _move() async {
    final state = AppScope.read(context);
    final messenger = ScaffoldMessenger.of(context);
    final l = context.l10n;
    final address = TextEditingController(
      text: Uri.tryParse(widget.url ?? '')?.host ?? '',
    );
    final input = await showDialog<String>(
      context: context,
      builder: (context) => DisposeWith(
        controllers: [address],
        child: AlertDialog(
          title: Text(l.settingsChangeServer),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(tr.settingsOnlyIfFamioServer),
                const SizedBox(height: 12),
                TextField(
                  controller: address,
                  autofocus: true,
                  autocorrect: false,
                  keyboardType: TextInputType.url,
                  decoration: InputDecoration(
                    labelText: l.settingsNewServerAddress,
                    hintText: tr.settingsFamioExampleCom192,
                  ),
                  onSubmitted: (v) => Navigator.pop(context, v),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(l.commonCancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, address.text),
              child: Text(l.settingsSwitch),
            ),
          ],
        ),
      ),
    );
    if (input == null || input.trim().isEmpty || !mounted) return;
    setState(() => _busy = true);
    try {
      await state.moveServer(
        input,
        trust: (fingerprint) => confirmCertificate(context, fingerprint),
      );
      messenger.showSnackBar(
        SnackBar(content: Text(l.settingsConnectedNewAddress)),
      );
    } on ApiError catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    } on FormatException {
      messenger.showSnackBar(
        SnackBar(content: Text(l.settingsInvalidServerAddress)),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final url = widget.url;
    if (url == null) return const SizedBox.shrink();
    final c = FamioColors.of(context);
    final state = AppScope.of(context);
    final security = FamioApiClient.transportSecurity(
      FamioApiClient.normalizeUrl(url),
    );
    final pin = state.certificatePin;
    final (icon, color, title, text) = switch (security) {
      TransportSecurity.encrypted => (
        AppIcons.lock,
        c.strong(FamioSection.tasks),
        tr.settingsConnectionEncrypted,
        pin == null
            ? tr.settingsHttpsProtected
            : tr.settingsHttpsServerSConfirmed(pin.substring(0, 11)),
      ),
      TransportSecurity.localNetwork => (
        AppIcons.warningCircle,
        c.strong(FamioSection.home),
        tr.settingsUnencryptedLan,
        tr.settingsUnencryptedLanHint,
      ),
      TransportSecurity.insecure => (
        AppIcons.warningCircle,
        c.danger,
        tr.settingsUnencryptedInternet,
        tr.settingsUnencryptedInternetHint,
      ),
    };
    return Column(
      children: [
        ListTile(
          leading: Icon(icon, color: color),
          title: Text(title),
          subtitle: Text(text),
          trailing: security == TransportSecurity.localNetwork
              ? (_busy
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : FilledButton(
                        onPressed: _encrypt,
                        child: Text(context.l10n.settingsEncryptNow),
                      ))
              : null,
        ),
        ListTile(
          leading: const Icon(AppIcons.arrowsLeftRight),
          title: Text(context.l10n.settingsChangeServer),
          subtitle: Text(
            tr.settingsAddressEGAfter(Uri.tryParse(url)?.authority ?? url),
          ),
          onTap: _busy ? null : _move,
        ),
        ListTile(
          leading: Icon(
            state.vault.secure ? AppIcons.lockKey : AppIcons.warningCircle,
            color: state.vault.secure
                ? c.strong(FamioSection.tasks)
                : c.strong(FamioSection.home),
          ),
          title: Text(context.l10n.settingsLocalData),
          subtitle: Text(
            state.vault.secure
                ? tr.settingsLocalDataKeychain
                : tr.settingsEncryptedButWithoutSystem,
          ),
        ),
      ],
    );
  }
}

/// Versions of this app and of the server, e.g. to check an update arrived.
class VersionTile extends StatefulWidget {
  const VersionTile({super.key, required this.api});

  final FamioApiClient api;

  @override
  State<VersionTile> createState() => VersionTileState();
}

class VersionTileState extends State<VersionTile> {
  late final Future<PackageInfo?> _app = PackageInfo.fromPlatform()
      .then<PackageInfo?>((info) => info)
      .catchError((Object _) => null);
  late final Future<String?> _server = widget.api
      .health()
      .then<String?>((info) => info.version)
      .catchError((Object _) => null);

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: Future.wait([_app, _server]),
    builder: (context, snapshot) {
      final app = snapshot.data?[0] as PackageInfo?;
      final server = snapshot.data?[1] as String?;
      return ListTile(
        leading: const Icon(AppIcons.info),
        title: Text(
          app == null
              ? tr.settingsVersion
              : '${AppEnv.appName} ${app.version}'
                    '${app.buildNumber.isEmpty ? '' : ' (${app.buildNumber})'}',
        ),
        subtitle: Text(
          widget.api.isLocal
              ? tr.localSettingsSubtitle
              : snapshot.connectionState != ConnectionState.done
              ? tr.settingsServerVersionLoading
              : tr.settingsServerVersion(server ?? tr.settingsNotReachable),
        ),
      );
    },
  );
}

/// How much room the offline copies of photos and documents take on this
/// device, with a button to free it.
/// Android: whether updates bring the package with text and barcode
/// recognition built in, or the small one that loads them through Google
/// Play services (see keepBuiltInModels).
class _BuiltInModelsTile extends StatefulWidget {
  const _BuiltInModelsTile();

  @override
  State<_BuiltInModelsTile> createState() => _BuiltInModelsTileState();
}

class _BuiltInModelsTileState extends State<_BuiltInModelsTile> {
  late final _installed = Ocr.models();

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final noPlay = state.playServices == false;
    return FutureBuilder<String?>(
      future: _installed,
      builder: (context, snapshot) => SwitchListTile(
        secondary: const Icon(AppIcons.scanText),
        title: Text(tr.settingsBuiltInModels),
        subtitle: Text(
          noPlay
              ? tr.settingsBuiltInModelsNoPlay
              : snapshot.data == 'play'
              ? tr.settingsBuiltInModelsPlay
              : tr.settingsBuiltInModelsBundled,
        ),
        isThreeLine: true,
        value: noPlay || state.builtInModels,
        onChanged: noPlay ? null : state.setBuiltInModels,
      ),
    );
  }
}

class _DeviceStorageTile extends StatefulWidget {
  const _DeviceStorageTile();

  @override
  State<_DeviceStorageTile> createState() => _DeviceStorageTileState();
}

class _DeviceStorageTileState extends State<_DeviceStorageTile> {
  @override
  Widget build(BuildContext context) {
    final files = AppScope.of(context).files!;
    String mb(int bytes) => '${(bytes / (1024 * 1024)).round()} MB';
    return ListTile(
      leading: const Icon(AppIcons.database),
      title: Text(context.l10n.settingsStorage),
      subtitle: Text(
        tr.settingsPhotosDocumentsViewingOffline(
          mb(files.size),
          mb(files.maxBytes),
        ),
      ),
      trailing: TextButton(
        onPressed: files.size == 0
            ? null
            : () async {
                final ok = await showDialog<bool>(
                  context: context,
                  builder: (context) => AlertDialog(
                    title: Text(context.l10n.settingsStorageClearConfirm),
                    content: Text(context.l10n.settingsStorageClearHint),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(context, false),
                        child: Text(context.l10n.commonCancel),
                      ),
                      FilledButton(
                        onPressed: () => Navigator.pop(context, true),
                        child: Text(context.l10n.settingsStorageClear),
                      ),
                    ],
                  ),
                );
                if (ok == true) setState(files.clear);
              },
        child: Text(context.l10n.settingsStorageClear),
      ),
    );
  }
}

/// Tips on the first visit of an area: off, or on again with every tip.
class _TipsTile extends StatefulWidget {
  const _TipsTile();

  @override
  State<_TipsTile> createState() => _TipsTileState();
}

class _TipsTileState extends State<_TipsTile> {
  bool? _on;

  @override
  void initState() {
    super.initState();
    SectionTips.enabled.then((on) {
      if (mounted) setState(() => _on = on);
    });
  }

  @override
  Widget build(BuildContext context) => SwitchListTile(
    secondary: const Icon(AppIcons.lightbulb),
    title: Text(tr.tipSettings),
    subtitle: Text(tr.tipSettingsSubtitle),
    value: _on ?? true,
    onChanged: _on == null
        ? null
        : (on) async {
            await SectionTips.setEnabled(on);
            if (mounted) setState(() => _on = on);
          },
  );
}

/// Running timers, the own alarm and way on the lock screen (#629): on
/// iPhones and Android phones, per device.
class _LiveActivitiesTile extends StatefulWidget {
  const _LiveActivitiesTile();

  @override
  State<_LiveActivitiesTile> createState() => _LiveActivitiesTileState();
}

class _LiveActivitiesTileState extends State<_LiveActivitiesTile> {
  /// Off where the phone's settings switched them off for Famio, none
  /// before iOS 16.2.
  LiveAvailability? _availability;

  @override
  void initState() {
    super.initState();
    AppScope.read(context).live.availability().then((a) {
      if (mounted) setState(() => _availability = a);
    });
  }

  @override
  Widget build(BuildContext context) {
    final live = AppScope.read(context).live;
    final ios = defaultTargetPlatform == TargetPlatform.iOS;
    final none = _availability == LiveAvailability.unsupported;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SwitchListTile(
          secondary: const Icon(AppIcons.timer),
          title: Text(ios ? tr.liveSettingIos : tr.liveSettingAndroid),
          subtitle: Text(
            [
              ios ? tr.liveSettingSubtitleIos : tr.liveSettingSubtitleAndroid,
              if (none)
                tr.liveSettingUnsupported
              else if (_availability == LiveAvailability.off && live.enabled)
                tr.liveSettingOff,
            ].join('\n'),
          ),
          value: live.enabled && !none,
          onChanged: none
              ? null
              : (on) async {
                  await live.setEnabled(on);
                  if (mounted) setState(() {});
                },
        ),
        // Off by default: the lock screen shows them to whoever holds the
        // phone.
        if (!none)
          SwitchListTile(
            secondary: const Icon(AppIcons.eye),
            title: Text(tr.liveNames),
            subtitle: Text(tr.liveNamesSubtitle),
            value: live.names,
            onChanged: !live.enabled
                ? null
                : (on) async {
                    await live.setNames(on);
                    if (mounted) setState(() {});
                  },
          ),
      ],
    );
  }
}

/// Only where the device can lock (not on Windows, Linux and in browsers).
class _AppLockTile extends StatelessWidget {
  const _AppLockTile();

  @override
  Widget build(BuildContext context) {
    final lock = AppScope.of(context).lock;
    return FutureBuilder<bool>(
      future: lock.available,
      builder: (context, available) => available.data != true
          ? const SizedBox.shrink()
          : ListenableBuilder(
              listenable: lock,
              builder: (context, _) => Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SwitchListTile(
                    secondary: const Icon(AppIcons.lockKey),
                    title: Text(context.l10n.appLockTitle),
                    subtitle: Text(
                      // The lock exists on Android, iPhone, iPad and Mac.
                      defaultTargetPlatform == TargetPlatform.android
                          ? context.l10n.appLockSubtitle
                          : AppEnv.onMacOS
                          ? context.l10n.appLockSubtitleMac
                          : context.l10n.appLockSubtitleApple,
                    ),
                    value: lock.enabled,
                    onChanged: (v) async {
                      final messenger = ScaffoldMessenger.of(context);
                      final text = context.l10n.appLockNotChanged;
                      if (!await lock.setEnabled(v)) {
                        messenger.showSnackBar(SnackBar(content: Text(text)));
                      }
                    },
                  ),
                  if (lock.enabled) AppLockDelayTile(lock: lock),
                ],
              ),
            ),
    );
  }
}
