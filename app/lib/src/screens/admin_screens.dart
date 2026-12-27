import 'dart:async';

import 'package:famio_client/famio_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../data/usernames.dart';
import '../app_state.dart';
import '../design/app_icons.dart';
import '../design/components.dart';
import '../design/palette.dart';
import '../data/family_data.dart';
import '../format.dart';
import '../widgets/files.dart';
import '../widgets/account_password.dart';
import '../widgets/account_widgets.dart';
import '../widgets/birthday_field.dart';
import '../widgets/form_dialog.dart';
import '../widgets/member_avatar.dart';
import '../widgets/password_reveal.dart';
import '../widgets/data_export.dart';
import '../widgets/update_check.dart';
import '../widgets/setup_checklist.dart';
import '../widgets/unsaved_input.dart';
import 'home_tiles.dart';
import 'care_screens.dart' show CareSetupScreen;
import 'invite_screens.dart' show InviteScreen;
import 'settings_screen.dart' show showChangePasswordDialog;
import '../environment.dart';
import '../l10n.dart';

part 'admin/app_updates_dialog.dart';
part 'admin/mail_dialog.dart';
part 'admin/member_calendars.dart';
part 'admin/paperless_dialog.dart';
part 'admin/photovault_dialog.dart';
part 'admin/settings_form.dart';
part 'admin/sso_dialog.dart';
part 'admin/status_view.dart';
part 'admin/user_screen.dart';

/// Server administration for admins: users and their devices, server
/// settings and status. Works from any connected app.
class AdminScreen extends StatefulWidget {
  const AdminScreen({super.key});

  @override
  State<AdminScreen> createState() => _AdminScreenState();
}

enum _AdminTab { users, settings, status }

class _AdminScreenState extends State<AdminScreen> {
  var _tab = _AdminTab.users;
  late Future<List<AdminUser>> _users;
  late Future<ServerOverview> _overview;

  FamioApiClient get _api => AppScope.read(context).engine!.api;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  void _reload() {
    // Only the tab on screen waits for its one and shows what went wrong;
    // the other must not count as an error nobody caught (#380).
    _users = _api.adminUsers()..ignore();
    _overview = _api.adminOverview()..ignore();
  }

  void _refresh() => setState(_reload);

  @override
  Widget build(BuildContext context) {
    final c = FamioColors.of(context);
    final accent = c.strong(FamioSection.settings);
    final state = AppScope.of(context);
    return SectionPage(
      maxBodyWidth: 960,
      section: FamioSection.settings,
      title: tr.settingsServerAdministration,
      subtitle: state.serverUrl,
      actions: [
        BubbleButton(
          icon: AppIcons.arrowsClockwise,
          tooltip: tr.commonRefresh,
          onPressed: _refresh,
        ),
      ],
      floating: _tab == _AdminTab.users
          ? AddButton(
              color: accent,
              tooltip: tr.adminAddMember,
              icon: AppIcons.userPlus,
              onPressed: _chooseAdd,
            )
          : null,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PillTabs(
            values: _AdminTab.values,
            selected: _tab,
            color: accent,
            label: (t) => switch (t) {
              _AdminTab.users => tr.adminUsers,
              _AdminTab.settings => tr.sectionSettings,
              _AdminTab.status => tr.adminStatus,
            },
            onChanged: (t) => setState(() => _tab = t),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: switch (_tab) {
              _AdminTab.users => FutureBuilder(
                future: _users,
                builder: (context, snapshot) => ApiFutureView(
                  snapshot: snapshot,
                  onRetry: _refresh,
                  builder: (users) => _UserList(
                    users: users,
                    onOpen: (u) async {
                      await Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => AdminUserScreen(userId: u.member.id),
                        ),
                      );
                      _refresh();
                    },
                  ),
                ),
              ),
              _AdminTab.settings => FutureBuilder(
                future: _overview,
                builder: (context, snapshot) => ApiFutureView(
                  snapshot: snapshot,
                  onRetry: _refresh,
                  builder: (o) => _SettingsForm(
                    // Fresh fields after a reset.
                    key: ObjectKey(o),
                    overview: o,
                    onSaved: (fresh) => setState(() {
                      _overview = Future.value(fresh);
                    }),
                  ),
                ),
              ),
              _AdminTab.status => FutureBuilder(
                future: _overview,
                builder: (context, snapshot) => ApiFutureView(
                  snapshot: snapshot,
                  onRetry: _refresh,
                  builder: (o) => _StatusView(overview: o),
                ),
              ),
            },
          ),
        ],
      ),
    );
  }

  /// Invite (the newcomer chooses the password) or create directly.
  Future<void> _chooseAdd() async {
    // A care access shares the children's health data: adults only (#316).
    final adult = AppScope.read(context).me?.role == MemberRole.adult;
    final choice = await showModalBottomSheet<String>(
      context: context,
      useRootNavigator: true,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(AppIcons.userPlus),
              title: Text(tr.adminInviteQrCodeLink),
              subtitle: Text(tr.adminChoosesUsernamePasswordThemselves),
              onTap: () => Navigator.pop(context, 'invite'),
            ),
            ListTile(
              leading: const Icon(AppIcons.lockKey),
              title: Text(tr.adminCreateDirectly),
              subtitle: Text(tr.adminYouSetPassword),
              onTap: () => Navigator.pop(context, 'create'),
            ),
            // For a period, limited to what is chosen (#316).
            if (adult)
              ListTile(
                leading: const Icon(AppIcons.hourglassMedium),
                title: Text(tr.careSetupTitle),
                subtitle: Text(tr.careSetupSubtitle),
                onTap: () => Navigator.pop(context, 'care'),
              ),
          ],
        ),
      ),
    );
    if (!mounted) return;
    switch (choice) {
      case 'invite':
        await Navigator.of(
          context,
        ).push(MaterialPageRoute<void>(builder: (_) => const InviteScreen()));
      case 'create':
        await _addMember();
      case 'care':
        await Navigator.of(context).push(
          MaterialPageRoute<void>(builder: (_) => const CareSetupScreen()),
        );
        if (mounted) _refresh();
    }
  }

  Future<void> _addMember() async {
    final name = TextEditingController();
    final username = TextEditingController();
    final password = TextEditingController();
    final engine = AppScope.engineOf(context);
    var isAdmin = false;
    var role = MemberRole.adult;
    var created = false;
    // The login name follows the name ("Jürgen" → "juergen") until it is
    // edited by hand.
    final taken = [for (final m in engine.allMembers) m.username];
    var suggested = '';
    void follow() {
      if (username.text != suggested) return;
      suggested = suggestUsername(name.text, taken);
      username.value = TextEditingValue(
        text: suggested,
        selection: TextSelection.collapsed(offset: suggested.length),
      );
    }

    name.addListener(follow);
    await showDialog<void>(
      context: context,
      builder: (context) => FormDialog(
        title: tr.adminAddFamilyMember,
        controllers: [name, username, password],
        fields: [
          TextField(
            controller: name,
            textCapitalization: TextCapitalization.words,
            decoration: InputDecoration(labelText: tr.commonName),
          ),
          _UsernameField(
            controller: username,
            label: tr.adminUsernameSigning,
            helper: tr.adminSuggestedName,
          ),
          PasswordReveal(
            builder: (_, obscure, toggle) => TextField(
              controller: password,
              obscureText: obscure,
              contextMenuBuilder: PasswordReveal.contextMenu,
              decoration: InputDecoration(
                suffixIcon: toggle,
                labelText: tr.adminInitialPasswordMin8,
              ),
            ),
          ),
          StatefulBuilder(
            builder: (context, setState) => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _RolePicker(
                  role: role,
                  onChanged: (r) => setState(() {
                    role = r;
                    if (!_canAdminister(r)) isAdmin = false;
                  }),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(tr.settingsAdministrator),
                  subtitle: Text(tr.adminMayManageServer),
                  value: isAdmin,
                  onChanged: !_canAdminister(role)
                      ? null
                      : (v) => setState(() => isAdmin = v),
                ),
              ],
            ),
          ),
        ],
        onSubmit: () async {
          await engine.api.createMember(
            username: username.text,
            displayName: name.text,
            password: password.text,
            isAdmin: isAdmin,
            role: role,
          );
          created = true;
          await engine.refreshMembers();
        },
      ),
    );
    if (created && mounted) _refresh();
  }
}

/// A login name field that says right away what the server would refuse.
class _UsernameField extends StatelessWidget {
  const _UsernameField({
    required this.controller,
    required this.label,
    this.helper,
  });

  final TextEditingController controller;
  final String label;
  final String? helper;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: controller,
    builder: (context, value, _) => TextField(
      controller: controller,
      autocorrect: false,
      enableSuggestions: false,
      decoration: InputDecoration(
        labelText: label,
        helperText: helper,
        errorText: usernameProblem(value.text),
      ),
    ),
  );
}

/// Guests and service accounts never manage the server.
bool _canAdminister(MemberRole role) =>
    role != MemberRole.guest && role != MemberRole.service;

/// Adult, child, guest or service account, with what it means.
class _RolePicker extends StatelessWidget {
  const _RolePicker({required this.role, required this.onChanged});

  final MemberRole role;
  final ValueChanged<MemberRole> onChanged;

  static Map<MemberRole, String> get _help => {
    MemberRole.adult: tr.adminSeesManagesEverythingShared,
    MemberRole.child: tr.adminCollectsPointsPocketMoney,
    MemberRole.guest: tr.adminEGGrandparentsBabysitter,
    MemberRole.service: tr.adminHomeAssistantOtherConnections,
  };

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Wrap(
        spacing: 8,
        children: [
          for (final r in MemberRole.values)
            ChoiceChip(
              label: Text(r.label),
              selected: role == r,
              onSelected: (_) => onChanged(r),
            ),
        ],
      ),
      const SizedBox(height: 4),
      Text(_help[role]!, style: Theme.of(context).textTheme.bodySmall),
    ],
  );
}

// --- users ------------------------------------------------------------------

class _UserList extends StatelessWidget {
  const _UserList({required this.users, required this.onOpen});

  final List<AdminUser> users;
  final ValueChanged<AdminUser> onOpen;

  @override
  Widget build(BuildContext context) {
    final c = FamioColors.of(context);
    return ListView.separated(
      padding: EdgeInsets.only(top: 8, bottom: listBottomPadding(context)),
      itemCount: users.length,
      separatorBuilder: (_, _) => const SizedBox(height: 12),
      itemBuilder: (context, i) {
        final u = users[i];
        final seen = u.lastSeen;
        return SoftCard(
          onTap: () => onOpen(u),
          child: Row(
            children: [
              MemberAvatar(u.member, radius: 24),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      u.member.name,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    Text(
                      '@${u.member.username} · '
                      '${_devices(u.sessions.length)}'
                      '${seen == null ? '' : tr.adminActiveAgo(_ago(seen))}',
                      style: TextStyle(color: c.inkSoft),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        if (u.member.isAdmin)
                          _Badge(tr.settingsAdministrator, AppIcons.shieldUser),
                        if (u.member.careUntil case final until?)
                          _Badge(
                            tr.careBadgeUntil(
                              DateFormat.MMMd(
                                appLanguage,
                              ).add_Hm().format(until.toLocal()),
                            ),
                            AppIcons.hourglassMedium,
                          )
                        else if (u.member.role != MemberRole.adult)
                          _Badge(u.member.role.label, switch (u.member.role) {
                            MemberRole.guest => AppIcons.user,
                            MemberRole.service => AppIcons.bot,
                            _ => AppIcons.baby,
                          }),
                        if (u.homeAssistant)
                          const _Badge('Home Assistant', AppIcons.house),
                        if (!u.hasPassword)
                          _Badge(tr.adminWithoutPassword, AppIcons.key),
                        if (u.twoFactor)
                          _Badge(tr.adminTwoFactor2, AppIcons.shieldCheck),
                        if (u.singleSignOn) const _Badge('SSO', AppIcons.logIn),
                      ],
                    ),
                  ],
                ),
              ),
              Icon(AppIcons.caretRight, color: c.inkSoft),
            ],
          ),
        );
      },
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge(this.label, this.icon);

  final String label;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final c = FamioColors.of(context);
    final accent = c.strong(FamioSection.settings);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
      decoration: BoxDecoration(
        color: c.tint(FamioSection.settings),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: accent),
          const SizedBox(width: 4),
          // Wraps inside the badge with large text (#485).
          Flexible(
            child: Text(
              label,
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                color: FamioColors.of(context).text(accent),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

String _devices(int n) => tr.adminDeviceCount(n);

String _ago(DateTime t, {bool suffix = true}) => agoText(t, suffix: suffix);
