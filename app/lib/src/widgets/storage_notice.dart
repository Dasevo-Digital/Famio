import 'dart:async';

import 'package:famio_client/famio_client.dart';
import 'package:flutter/material.dart';

import '../l10n.dart';

/// Tells when something entered could not be kept on this device, mostly
/// because it has no room left (#733). The form behind stays open with what
/// was entered: saving stops at the error, before the form closes.
class StorageNotice extends StatefulWidget {
  const StorageNotice({super.key, required this.engine, required this.child});

  final SyncEngine engine;
  final Widget child;

  @override
  State<StorageNotice> createState() => _StorageNoticeState();
}

class _StorageNoticeState extends State<StorageNotice> {
  StreamSubscription<void>? _listening;

  /// One is enough for an import of a hundred entries.
  var _showing = false;

  @override
  void initState() {
    super.initState();
    _listen();
  }

  @override
  void didUpdateWidget(covariant StorageNotice oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.engine != widget.engine) {
      unawaited(_listening?.cancel());
      _listen();
    }
  }

  void _listen() =>
      _listening = widget.engine.storageFailures.listen((e) => _tell(e.full));

  Future<void> _tell(bool full) async {
    if (!mounted || _showing) return;
    _showing = true;
    // A dialog, over the editor sheet: a snack bar would lie behind it.
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text(full ? tr.storageFullTitle : tr.storageFailedTitle),
        content: Text(full ? tr.storageFullBody : tr.storageFailedBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(tr.commonOk),
          ),
        ],
      ),
    );
    _showing = false;
  }

  @override
  void dispose() {
    unawaited(_listening?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
