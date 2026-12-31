import 'package:famio_client/famio_client.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../app_state.dart';
import '../data/auto_backup.dart';
import '../design/app_icons.dart';
import '../design/palette.dart';
import '../l10n.dart';
import '../platform/backup_folder.dart';
import '../widgets/form_dialog.dart';
import '../widgets/password_reveal.dart';

/// The two fields for a new password of a backup (see
/// [checkBackupPassword]).
List<Widget> backupPasswordFields(
  TextEditingController password,
  TextEditingController repeat, {
  bool autofocus = false,
}) => [
  PasswordReveal(
    builder: (_, obscure, toggle) => TextField(
      controller: password,
      obscureText: obscure,
      autofocus: autofocus,
      contextMenuBuilder: PasswordReveal.contextMenu,
      autofillHints: const [AutofillHints.newPassword],
      decoration: InputDecoration(
        labelText: tr.localBackupPassword,
        helperText: tr.connectLeast8Characters,
        suffixIcon: toggle,
      ),
    ),
  ),
  PasswordReveal(
    builder: (_, obscure, toggle) => TextField(
      controller: repeat,
      obscureText: obscure,
      contextMenuBuilder: PasswordReveal.contextMenu,
      decoration: InputDecoration(
        labelText: tr.localBackupPasswordRepeat,
        suffixIcon: toggle,
      ),
    ),
  ),
];

/// Throws what is wrong with a new password, for a [FormDialog].
void checkBackupPassword(String password, String repeat) {
  if (password.length < LocalBackup.minPasswordLength) {
    throw ApiError(0, 'local', tr.connectLeast8Characters);
  }
  if (password != repeat) {
    throw ApiError(0, 'local', tr.localBackupPasswordMismatch);
  }
}

/// What to do about [problem].
String autoBackupProblemText(AutoBackupProblem problem) => switch (problem) {
  AutoBackupProblem.folder => tr.localAutoBackupFolderGone,
  AutoBackupProblem.password => tr.localAutoBackupPasswordMissing,
  AutoBackupProblem.space => tr.localAutoBackupNoSpace,
  AutoBackupProblem.failed => tr.localAutoBackupFailed,
};

/// "Automatisch sichern" under "Famio ohne Server" (#711): on or off, how
/// the last one went, and its folder and password.
class AutoBackupSection extends StatelessWidget {
  const AutoBackupSection({super.key});

  @override
  Widget build(BuildContext context) {
    final backup = AppScope.of(context).autoBackup;
    return ListenableBuilder(
      listenable: backup,
      builder: (context, _) {
        final c = FamioColors.of(context);
        final accent = c.strong(FamioSection.settings);
        if (!backup.available) {
          return ListTile(
            enabled: false,
            leading: const Icon(AppIcons.arrowsClockwise),
            title: Text(tr.localAutoBackup),
            subtitle: Text(tr.localAutoBackupNoKeyring),
          );
        }
        final active = backup.active;
        final problem = backup.problem;
        return Column(
          children: [
            SwitchListTile(
              secondary: Icon(AppIcons.arrowsClockwise, color: accent),
              title: Text(tr.localAutoBackup),
              subtitle: active
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(_status(backup)),
                        if (problem != null)
                          Text(
                            autoBackupProblemText(problem),
                            style: TextStyle(color: c.text(c.danger)),
                          ),
                      ],
                    )
                  : Text(tr.localAutoBackupOff),
              value: active,
              onChanged: (on) =>
                  on ? setUpAutoBackup(context) : _turnOff(context, backup),
            ),
            if (active) ...[
              ListTile(
                leading: const Icon(AppIcons.cloudArrowUp),
                title: Text(tr.localAutoBackupNow),
                trailing: backup.running
                    ? const SizedBox.square(
                        dimension: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : null,
                onTap: backup.running ? null : backup.run,
              ),
              ListTile(
                leading: const Icon(AppIcons.folderOpen),
                title: Text(tr.localAutoBackupFolder),
                subtitle: Text(backup.folderName ?? ''),
                trailing: const Icon(AppIcons.pencilSimple, size: 18),
                onTap: () => _changeFolder(context, backup),
              ),
              ListTile(
                leading: const Icon(AppIcons.password),
                title: Text(tr.settingsChangePassword),
                subtitle: Text(tr.localAutoBackupPasswordNote),
                onTap: () => _changePassword(context, backup),
              ),
            ],
          ],
        );
      },
    );
  }

  static String _status(AutoBackup backup) {
    if (backup.running) return tr.localAutoBackupRunning;
    return switch (backup.last) {
      final last? => tr.localAutoBackupLast(
        DateFormat.yMMMd(appLanguage).add_jm().format(last),
        backup.folderName ?? '',
      ),
      null => tr.localAutoBackupNone,
    };
  }

  static Future<void> _turnOff(BuildContext context, AutoBackup backup) async {
    final messenger = ScaffoldMessenger.of(context);
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr.localAutoBackupTurnOffTitle),
        content: Text(tr.localAutoBackupTurnOffBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(tr.commonCancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(tr.commonTurnOff),
          ),
        ],
      ),
    );
    if (sure != true) return;
    try {
      await backup.turnOff();
    } catch (_) {
      messenger.showSnackBar(
        SnackBar(content: Text(tr.localAutoBackupNotSaved)),
      );
    }
  }

  static Future<void> _changeFolder(
    BuildContext context,
    AutoBackup backup,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final folder = await backup.folders.pick(
        title: tr.localAutoBackupFolderTitle,
      );
      if (folder != null) await backup.changeFolder(folder);
    } catch (_) {
      messenger.showSnackBar(
        SnackBar(content: Text(tr.localAutoBackupNotSaved)),
      );
    }
  }

  static Future<void> _changePassword(BuildContext context, AutoBackup backup) {
    final password = TextEditingController();
    final repeat = TextEditingController();
    return showDialog<void>(
      context: context,
      builder: (context) => FormDialog(
        title: tr.settingsChangePassword,
        controllers: [password, repeat],
        fields: [
          Text(tr.localAutoBackupPasswordNote),
          ...backupPasswordFields(password, repeat, autofocus: true),
          const _NoteDown(),
        ],
        onSubmit: () async {
          checkBackupPassword(password.text, repeat.text);
          await _saving(() => backup.changePassword(password.text));
        },
      ),
    );
  }
}

/// A keystore that does not answer, as an error of the form.
Future<void> _saving(Future<void> Function() save) async {
  try {
    await save();
  } catch (_) {
    throw ApiError(0, 'local', tr.localAutoBackupNotSaved);
  }
}

/// Switches the automatic backup on: a folder, and a password twice. The
/// first backup follows at once.
Future<void> setUpAutoBackup(BuildContext context) async {
  final backup = AppScope.read(context).autoBackup;
  final password = TextEditingController();
  final repeat = TextEditingController();
  BackupFolder? folder;
  String? error;
  var done = false;
  Future<void> forget(BackupFolder folder) async {
    try {
      await backup.folders.release(folder.token);
    } catch (_) {
      // Nothing to give back.
    }
  }

  await showDialog<void>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) {
        Future<void> choose() async {
          final before = folder;
          BackupFolder? chosen;
          String? failed;
          try {
            chosen = await backup.folders.pick(
              title: tr.localAutoBackupFolderTitle,
            );
          } catch (_) {
            failed = tr.localAutoBackupFolderGone;
          }
          if (chosen == null && failed == null) return;
          if (chosen != null &&
              before != null &&
              before.token != chosen.token) {
            await forget(before);
          }
          if (!context.mounted) {
            if (chosen != null) await forget(chosen);
            return;
          }
          setState(() {
            folder = chosen ?? before;
            error = failed;
          });
        }

        final danger = Theme.of(context).colorScheme.error;
        return FormDialog(
          title: tr.localAutoBackup,
          submitLabel: tr.commonTurnOn,
          controllers: [password, repeat],
          fields: [
            Text(tr.localAutoBackupIntro),
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(48, 48),
                ),
                icon: const Icon(AppIcons.folderOpen, size: 18),
                label: Text(
                  folder == null
                      ? tr.localAutoBackupChooseFolder
                      : '${tr.localAutoBackupFolder}: ${folder!.name}',
                ),
                onPressed: choose,
              ),
            ),
            if (error case final text?)
              Text(text, style: TextStyle(color: danger)),
            ...backupPasswordFields(password, repeat),
            const _NoteDown(),
          ],
          onSubmit: () async {
            final target = folder;
            if (target == null) {
              throw ApiError(0, 'local', tr.localAutoBackupFolderNeeded);
            }
            checkBackupPassword(password.text, repeat.text);
            await _saving(() => backup.turnOn(target, password.text));
            done = true;
          },
        );
      },
    ),
  );
  if (folder case final unused? when !done) await forget(unused);
}

class _NoteDown extends StatelessWidget {
  const _NoteDown();

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Icon(
        AppIcons.shieldCheck,
        size: 20,
        color: FamioColors.of(context).danger,
      ),
      const SizedBox(width: 10),
      Expanded(
        child: Text(
          tr.localAutoBackupNoteDown,
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
      ),
    ],
  );
}
