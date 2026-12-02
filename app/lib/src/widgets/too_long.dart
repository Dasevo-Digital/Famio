import 'package:famio_client/famio_client.dart';
import 'package:flutter/material.dart';

import '../l10n.dart';

/// Whether [texts] fit into one synced entry, with room for its other
/// fields: a longer one would wait on this device and not sync (#426).
bool textsFitSync(Iterable<String> texts) =>
    SyncRecord.dataBytes({'texts': texts.toList()}) <=
    SyncRecord.maxDataBytes - 16 * 1024;

/// Tells that a text is too long to sync; the editor stays as it is, to
/// shorten it.
Future<void> showTextTooLong(BuildContext context) => showDialog<void>(
  context: context,
  builder: (context) => AlertDialog(
    title: Text(tr.syncTooLongTitle),
    content: Text(tr.syncTooLongBody),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(tr.commonOk),
      ),
    ],
  ),
);
