import 'package:famio_client/famio_client.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../app_state.dart';
import '../data/country.dart';
import '../data/holidays.dart';
import '../design/app_icons.dart';
import '../design/components.dart';
import '../design/palette.dart';
import '../l10n.dart';
import '../platform/export_file.dart';
import '../widgets/account_widgets.dart';
import '../widgets/birthday_field.dart';
import '../widgets/form_dialog.dart';
import '../widgets/member_avatar.dart';
import '../widgets/password_reveal.dart';
import 'auto_backup_section.dart';

/// Famio without a server (#635): what it is, the name of whoever uses this
/// device, and the start; or a backup from another device.
class LocalStartScreen extends StatefulWidget {
  const LocalStartScreen({super.key});

  @override
  State<LocalStartScreen> createState() => _LocalStartScreenState();
}

class _LocalStartScreenState extends State<LocalStartScreen> {
  final _formKey = GlobalKey<FormState>();
  final _name = TextEditingController();
  var _busy = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    if (!_formKey.currentState!.validate()) return;
    final state = AppScope.read(context);
    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _busy = true);
    try {
      await state.startLocal(displayName: _name.text);
      // The home screen is under this page: back to it.
      navigator.popUntil((route) => route.isFirst);
    } catch (_) {
      messenger.showSnackBar(SnackBar(content: Text(tr.localNotOpened)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = FamioColors.of(context);
    final theme = Theme.of(context);
    final accent = c.strong(FamioSection.home);
    return SectionPage(
      section: FamioSection.home,
      title: tr.localTitle,
      maxBodyWidth: 560,
      body: Form(
        key: _formKey,
        child: ListView(
          padding: EdgeInsets.only(top: 8, bottom: listBottomPadding(context)),
          children: [
            SoftCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(tr.localStartIntro, style: theme.textTheme.titleMedium),
                  const SizedBox(height: 12),
                  _Point(AppIcons.check, tr.localStartIncluded, accent),
                  const SizedBox(height: 8),
                  _Point(AppIcons.cloudSlash, tr.localStartMissing, c.inkSoft),
                  const SizedBox(height: 8),
                  _Point(
                    AppIcons.shieldCheck,
                    tr.localStartBackupHint,
                    c.danger,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _name,
              enabled: !_busy,
              textCapitalization: TextCapitalization.words,
              decoration: InputDecoration(
                labelText: tr.localYourName,
                prefixIcon: const Icon(AppIcons.smiley),
              ),
              validator: (v) =>
                  (v ?? '').trim().isEmpty ? tr.localEnterName : null,
              onFieldSubmitted: (_) => _start(),
            ),
            const SizedBox(height: 20),
            if (_busy)
              const Center(child: CircularProgressIndicator())
            else ...[
              ColorButton(
                label: tr.localStart,
                color: accent,
                onPressed: _start,
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                icon: const Icon(AppIcons.cloudArrowDown, size: 18),
                label: Text(tr.localRestoreButton),
                onPressed: () => restoreLocalBackup(context),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _Point extends StatelessWidget {
  const _Point(this.icon, this.text, this.color);

  final IconData icon;
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Icon(icon, size: 20, color: color),
      const SizedBox(width: 10),
      Expanded(child: Text(text)),
    ],
  );
}

/// "Sicherung erstellen": a password twice, then the file is saved (the
/// share sheet on phones, a folder on computers).
Future<void> createLocalBackup(BuildContext context) async {
  final state = AppScope.read(context);
  final messenger = ScaffoldMessenger.of(context);
  final password = TextEditingController();
  final repeat = TextEditingController();
  final box = context.findRenderObject() as RenderBox?;
  var saved = false;
  await showDialog<void>(
    context: context,
    builder: (context) => FormDialog(
      title: tr.localBackupCreate,
      submitLabel: tr.localBackupSave,
      controllers: [password, repeat],
      fields: [
        Text(tr.localBackupIntro),
        ...backupPasswordFields(password, repeat, autofocus: true),
      ],
      onSubmit: () async {
        checkBackupPassword(password.text, repeat.text);
        final day = DateTime.now().toIso8601String().substring(0, 10);
        try {
          saved = await saveBackupFile(
            write: (path) => state.writeLocalBackup(path, password.text),
            tempDir: state.files!.tempDir,
            fileName: 'famio-sicherung-$day.${LocalBackup.extension}',
            dialogTitle: tr.localBackupSaveTitle,
            sharePositionOrigin: box == null || !box.hasSize
                ? null
                : box.localToGlobal(Offset.zero) & box.size,
          );
        } on ApiError {
          rethrow;
        } catch (_) {
          throw ApiError(0, 'local', tr.localBackupFailed);
        }
      },
    ),
  );
  if (saved) {
    // Only now: a closed share sheet saved nothing.
    await state.markLocalBackupSaved();
    messenger.showSnackBar(SnackBar(content: Text(tr.localBackupSaved)));
  }
}

/// "Aus einer Sicherung wiederherstellen": the file, its password, and
/// everything of it on this device (replacing what is here).
Future<void> restoreLocalBackup(BuildContext context) async {
  final state = AppScope.read(context);
  final messenger = ScaffoldMessenger.of(context);
  final navigator = Navigator.of(context);
  final path = await pickBackupFile(dialogTitle: tr.localRestoreChoose);
  if (path == null || !context.mounted) return;
  final password = TextEditingController();
  PreparedRestore? prepared;
  await showDialog<void>(
    context: context,
    builder: (context) => FormDialog(
      title: tr.localRestoreTitle,
      submitLabel: tr.localRestoreAction,
      controllers: [password],
      fields: [
        if (state.localMode || state.hasLocalData)
          Text(tr.localRestoreReplaceWarning),
        PasswordReveal(
          builder: (_, obscure, toggle) => TextField(
            controller: password,
            obscureText: obscure,
            autofocus: true,
            contextMenuBuilder: PasswordReveal.contextMenu,
            decoration: InputDecoration(
              labelText: tr.localRestorePassword,
              suffixIcon: toggle,
            ),
          ),
        ),
      ],
      // Read completely beside what is here, which stays untouched until
      // it worked; then put in place below, once the dialog is closed.
      onSubmit: () async {
        try {
          prepared = await state.prepareLocalRestore(path, password.text);
        } on LocalBackupError catch (e) {
          throw ApiError(0, 'local', switch (e.reason) {
            'wrong_password' => tr.localRestoreWrongPassword,
            'no_space' => ClientTexts.deviceFull,
            'newer' => tr.localRestoreNewer,
            _ => tr.localRestoreNotABackup,
          });
        } on ApiError {
          rethrow;
        } catch (_) {
          throw ApiError(0, 'local', tr.localRestoreFailed);
        }
      },
    ),
  );
  final ready = prepared;
  if (ready == null) return;
  try {
    await state.finishLocalRestore(ready);
  } catch (_) {
    messenger.showSnackBar(SnackBar(content: Text(tr.localRestoreFailed)));
    return;
  }
  navigator.popUntil((route) => route.isFirst);
  messenger.showSnackBar(SnackBar(content: Text(tr.localRestoreDone)));
}

/// Settings → "Ohne Server": backup, country and region, the people of
/// the family, and deleting everything.
class LocalDataScreen extends StatelessWidget {
  const LocalDataScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final c = FamioColors.of(context);
    final accent = c.strong(FamioSection.settings);
    final last = state.lastLocalBackup;
    final country = familyCountry;
    final region = familyHolidayRegion;
    return SectionPage(
      section: FamioSection.settings,
      title: tr.localTitle,
      subtitle: tr.localSettingsSubtitle,
      maxBodyWidth: 720,
      body: ListView(
        padding: EdgeInsets.only(top: 8, bottom: listBottomPadding(context)),
        children: [
          SoftCard(
            color: c.tint(FamioSection.settings),
            child: Text(tr.localStartBackupHint),
          ),
          ListTile(
            leading: Icon(AppIcons.cloudArrowUp, color: accent),
            title: Text(tr.localBackupCreate),
            subtitle: Text(
              last == null
                  ? tr.localBackupNever
                  : tr.localBackupLast(
                      DateFormat.yMMMd(appLanguage).add_jm().format(last),
                    ),
            ),
            onTap: () => createLocalBackup(context),
          ),
          const AutoBackupSection(),
          ListTile(
            leading: const Icon(AppIcons.cloudArrowDown),
            title: Text(tr.localRestoreTitle),
            subtitle: Text(tr.localRestoreReplaceWarning),
            onTap: () => restoreLocalBackup(context),
          ),
          ListHeading(tr.adminCountry, color: accent),
          DropdownListTile<FamilyCountry>(
            leading: const Icon(AppIcons.globe),
            title: tr.adminCountry,
            value: country,
            items: [
              for (final c in FamilyCountry.values)
                DropdownMenuItem(value: c, child: Text(c.label)),
            ],
            onChanged: (v) {
              if (v != null) state.setLocalCountry(v);
            },
          ),
          DropdownListTile<String>(
            leading: const Icon(AppIcons.calendarBlank),
            title: country == FamilyCountry.ch
                ? tr.adminCanton
                : tr.adminFederalState,
            value: region?.code ?? '',
            items: [
              DropdownMenuItem(
                value: '',
                child: Text(tr.adminNoPublicHolidays),
              ),
              for (final r in country.regions)
                DropdownMenuItem(value: r.code, child: Text(r.label)),
            ],
            onChanged: (v) =>
                state.setLocalHolidayRegion(parseHolidayRegion(v)),
          ),
          const SizedBox(height: 16),
          ListTile(
            leading: Icon(AppIcons.trash, color: c.danger),
            title: Text(tr.localResetTitle, style: TextStyle(color: c.danger)),
            subtitle: Text(tr.localResetSubtitle),
            onTap: () => _reset(context),
          ),
        ],
      ),
    );
  }

  Future<void> _reset(BuildContext context) async {
    final state = AppScope.read(context);
    final navigator = Navigator.of(context);
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr.localResetTitle),
        content: Text(_withAutoBackup(state, tr.localResetConfirm)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(tr.commonCancel),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: Text(tr.localResetAction),
          ),
        ],
      ),
    );
    if (sure != true) return;
    navigator.popUntil((route) => route.isFirst);
    await state.resetLocal();
  }
}

/// Before deleting everything: what becomes of the automatic backup (#711).
String _withAutoBackup(AppState state, String text) =>
    state.autoBackup.active ? '$text\n\n${tr.localAutoBackupReset}' : text;

/// Asks whether the data Famio without a server left on this device may go
/// (#641), and deletes it. A server's account signed in here stays.
Future<void> deleteLeftLocalData(BuildContext context) async {
  final state = AppScope.read(context);
  final sure = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(tr.localLeftDeleteTitle),
      content: Text(_withAutoBackup(state, tr.localLeftDeleteConfirm)),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(tr.commonCancel),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: Theme.of(context).colorScheme.error,
          ),
          onPressed: () => Navigator.pop(context, true),
          child: Text(tr.commonDelete),
        ),
      ],
    ),
  );
  if (sure ?? false) await state.resetLocal();
}

/// On the sign-in page (#641): Famio without a server left data on this
/// device, or ran on the one this was set up from.
class LocalDataNote extends StatelessWidget {
  const LocalDataNote({super.key, required this.busy});

  /// The page signs in or starts just now.
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final scheme = Theme.of(context).colorScheme;
    final missing = state.localDataMissing;
    return Container(
      margin: const EdgeInsets.only(top: 16),
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
      decoration: BoxDecoration(
        color: scheme.secondaryContainer,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            missing ? tr.localMissingNote : tr.localLeftNote,
            style: TextStyle(color: scheme.onSecondaryContainer),
          ),
          OnTint(
            color: scheme.secondaryContainer,
            child: OverflowBar(
              alignment: MainAxisAlignment.end,
              overflowAlignment: OverflowBarAlignment.end,
              children: [
                TextButton(
                  onPressed: busy
                      ? null
                      : missing
                      ? state.forgetMissingLocalData
                      : () => deleteLeftLocalData(context),
                  child: Text(
                    missing ? tr.commonHide : tr.commonDeleteEllipsis,
                  ),
                ),
                TextButton(
                  onPressed: busy ? null : () => restoreLocalBackup(context),
                  child: Text(tr.localRestoreTitle),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The people of the family without a server: profiles to assign things
/// to, without a sign-in of their own.
class LocalPeopleList extends StatelessWidget {
  const LocalPeopleList({super.key});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final engine = state.engine!;
    final me = state.me!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Text(
            tr.localPeopleHint,
            style: TextStyle(color: FamioColors.of(context).inkSoft),
          ),
        ),
        for (final m in engine.members)
          ListTile(
            leading: MemberAvatar(m),
            title: Text(m.name),
            subtitle: m.role == MemberRole.adult ? null : Text(m.role.label),
            trailing: const Icon(AppIcons.pencilSimple, size: 18),
            onTap: () => editLocalPerson(context, m, own: m.id == me.id),
          ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            icon: const Icon(AppIcons.userPlus, size: 18),
            label: Text(tr.localAddPerson),
            onPressed: () => editLocalPerson(context, null),
          ),
        ),
      ],
    );
  }
}

/// Adds a person ([member] null) or changes one; [own] is whoever uses
/// this device, who stays an adult and cannot be removed.
Future<void> editLocalPerson(
  BuildContext context,
  FamilyMember? member, {
  bool own = false,
}) async {
  final state = AppScope.read(context);
  final name = TextEditingController(text: member?.displayName ?? '');
  final relation = TextEditingController(text: member?.relation ?? '');
  var color =
      member?.color ??
      famioPalette[state.engine!.members.length % famioPalette.length];
  var birthday = member?.birthday;
  var role = member?.role ?? MemberRole.adult;
  final removed = await showDialog<bool>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) => FormDialog(
        title: member == null ? tr.localNewPerson : tr.localEditPerson,
        controllers: [name, relation],
        fields: [
          TextField(
            controller: name,
            autofocus: member == null,
            textCapitalization: TextCapitalization.words,
            decoration: InputDecoration(labelText: tr.commonName),
          ),
          TextField(
            controller: relation,
            maxLength: FamilyMember.maxRelationLength,
            decoration: InputDecoration(labelText: tr.adminRelation),
          ),
          if (!own)
            SegmentedButton<MemberRole>(
              segments: [
                for (final r in const [MemberRole.adult, MemberRole.child])
                  ButtonSegment(value: r, label: Text(r.label)),
              ],
              selected: {role},
              onSelectionChanged: (v) => setState(() => role = v.first),
            ),
          AvatarColorPicker(
            selected: color,
            onChanged: (v) => setState(() => color = v),
          ),
          BirthdayField(
            value: birthday,
            onChanged: (v) => setState(() => birthday = v),
          ),
          if (member != null && !own)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                icon: Icon(
                  AppIcons.trash,
                  size: 18,
                  color: FamioColors.of(context).danger,
                ),
                label: Text(tr.commonRemove),
                onPressed: () => Navigator.pop(context, true),
              ),
            ),
        ],
        onSubmit: () async {
          final display = name.text.trim();
          if (display.isEmpty) {
            throw ApiError(0, 'local', tr.localEnterName);
          }
          state.saveLocalMember(
            FamilyMember(
              id: member?.id ?? 'local-${newId()}',
              username: member?.username ?? 'person${newId().substring(0, 6)}',
              displayName: display,
              color: color,
              birthday: birthday,
              role: own ? MemberRole.adult : role,
              relation: FamilyMember.cleanRelation(relation.text),
            ),
          );
        },
      ),
    ),
  );
  if (removed != true || member == null || !context.mounted) return;
  final sure = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      content: Text(tr.localRemovePersonConfirm(member.name)),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(tr.commonCancel),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: Text(tr.commonRemove),
        ),
      ],
    ),
  );
  if (sure == true) state.removeLocalMember(member.id);
}

/// On the start page while no recent backup exists (#635); with the
/// automatic one on, why that is so (#711).
class LocalBackupBanner extends StatelessWidget {
  const LocalBackupBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    return ListenableBuilder(
      listenable: state.autoBackup,
      builder: (context, _) =>
          state.localBackupDue ? _due(context, state) : const SizedBox.shrink(),
    );
  }

  Widget _due(BuildContext context, AppState state) {
    final problem = state.autoBackup.problem;
    final c = FamioColors.of(context);
    final accent = c.strong(FamioSection.settings);
    final ground = c.tint(FamioSection.settings);
    final button = TextButton.styleFrom(
      foregroundColor: c.text(accent, on: ground),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: SoftCard(
        color: ground,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(AppIcons.shieldCheck, color: accent),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    tr.localBackupDueTitle,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              problem == null
                  ? tr.localBackupDueBody
                  : tr.localAutoBackupDue(autoBackupProblemText(problem)),
            ),
            Align(
              alignment: Alignment.centerRight,
              child: OverflowBar(
                overflowAlignment: OverflowBarAlignment.end,
                children: [
                  if (problem != null)
                    TextButton(
                      style: button,
                      onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const LocalDataScreen(),
                        ),
                      ),
                      child: Text(tr.localAutoBackupFix),
                    ),
                  TextButton(
                    style: button,
                    onPressed: () => createLocalBackup(context),
                    child: Text(tr.localBackupCreate),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
