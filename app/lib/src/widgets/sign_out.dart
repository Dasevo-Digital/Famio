import 'dart:async';

import 'package:flutter/material.dart';

import '../app_state.dart';
import '../design/palette.dart';
import '../l10n.dart';

/// Signs out, asking first when the last sync failed and changes made on
/// this device would be lost (#337). [more] may ask something else before
/// (it runs after that question); false stays signed in.
///
/// Offline the last sync and the sign-out at the server wait for their
/// time-outs: meanwhile "Abmelden …" shows that something happens (#498).
Future<bool> signOutAsking(
  BuildContext context, {
  Future<bool> Function()? more,
}) async {
  final state = AppScope.read(context);
  final busy = SignOutProgress(context)..show();
  try {
    return await state.signOut(
      proceed: (unsent) async {
        busy.hide();
        if (unsent > 0 && !await confirmUnsentSignOut(context, unsent)) {
          return false;
        }
        if (more != null && !(context.mounted && await more())) return false;
        busy.show();
        return true;
      },
    );
  } finally {
    busy.hide();
  }
}

/// "Abmelden …" above everything while signing out takes a while; a quick
/// one never shows it.
class SignOutProgress {
  SignOutProgress(BuildContext context)
    : _overlay = Overlay.of(context, rootOverlay: true);

  /// No flash for a sign-out that is done in a moment.
  static const delay = Duration(milliseconds: 300);

  final OverlayState _overlay;
  OverlayEntry? _entry;
  Timer? _timer;

  void show() {
    if (_entry != null || _timer != null) return;
    _timer = Timer(delay, () {
      _timer = null;
      if (!_overlay.mounted) return;
      _overlay.insert(_entry = OverlayEntry(builder: (_) => const _Busy()));
    });
  }

  void hide() {
    _timer?.cancel();
    _timer = null;
    final entry = _entry;
    _entry = null;
    // Gone with its overlay otherwise.
    if (entry != null && _overlay.mounted) {
      entry
        ..remove()
        ..dispose();
    }
  }
}

class _Busy extends StatelessWidget {
  const _Busy();

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      const ModalBarrier(dismissible: false, color: Colors.black26),
      Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Semantics(
                liveRegion: true,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const CircularProgressIndicator(),
                    const SizedBox(width: 20),
                    Flexible(child: Text(tr.signOutBusy)),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    ],
  );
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
