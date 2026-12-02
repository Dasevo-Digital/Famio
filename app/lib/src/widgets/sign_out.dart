import 'package:flutter/material.dart';

import '../app_state.dart';
import '../design/palette.dart';
import '../l10n.dart';

/// Signs out, asking first when the last sync failed and changes made on
/// this device would be lost (#337). [more] may ask something else before
/// (it runs after that question); false stays signed in.
///
/// The last sync and the sign-out at the server can take their time
/// without a connection; a note says that something is happening (#498).
Future<bool> signOutAsking(
  BuildContext context, {
  Future<bool> Function()? more,
}) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  final progress = messenger?.showSnackBar(
    SnackBar(
      duration: const Duration(minutes: 2),
      content: Row(
        children: [
          const SizedBox.square(
            dimension: 18,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          const SizedBox(width: 16),
          Expanded(child: Text(tr.signOutInProgress)),
        ],
      ),
    ),
  );
  // Closed once, and not after something else took it away (#498).
  var shown = progress != null;
  progress?.closed.then((_) => shown = false);
  void hide() {
    if (!shown) return;
    shown = false;
    progress?.close();
  }

  try {
    return await AppScope.read(context).signOut(
      proceed: (unsent) async {
        // The questions come without the note underneath them.
        hide();
        if (unsent > 0 && !await confirmUnsentSignOut(context, unsent)) {
          return false;
        }
        if (more == null) return true;
        return context.mounted && await more();
      },
    );
  } finally {
    hide();
  }
}

/// "N Änderungen sind noch nicht übertragen …": true signs out anyway.
Future<bool> confirmUnsentSignOut(BuildContext context, int unsent) async {
  if (!context.mounted) return false;
  final answer = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(tr.signOutUnsentTitle),
      content: Text(tr.signOutUnsentBody(unsent)),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(tr.commonCancel),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, true),
          child: Text(
            tr.signOutAnyway,
            style: TextStyle(color: FamioColors.of(context).danger),
          ),
        ),
      ],
    ),
  );
  return answer ?? false;
}
