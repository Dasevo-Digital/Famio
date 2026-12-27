import 'dart:convert';

import 'package:famio_client/famio_client.dart';
import 'package:flutter/material.dart';

import '../app_state.dart';
import '../l10n.dart';

/// Runs [delete] and offers to bring back for a few seconds everything it
/// removed or changed in [collections] (e.g. a shopping list with its
/// items), as it was: visibility and fields from other apps included.
///
/// [what] names it in the message („Milch“ gelöscht); [message] replaces
/// the whole message (e.g. for several items).
void deleteWithUndo(
  BuildContext context, {
  required Set<String> collections,
  required void Function() delete,
  String what = '',
  String? message,
}) {
  final engine = AppScope.read(context).engine!;
  final messenger = ScaffoldMessenger.of(context);
  final before = [for (final c in collections) ...engine.records(c)];
  delete();
  final gone = [
    for (final r in before)
      if (engine.record(r.collection, r.id) case final now
          when now == null || jsonEncode(now.data) != jsonEncode(r.data))
        r,
  ];
  if (gone.isEmpty) return;
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        // With an action a snack bar would stay until tapped.
        persist: false,
        content: Text(
          message ?? (what.isEmpty ? tr.undoDeleted : tr.undoWhatDeleted(what)),
        ),
        action: SnackBarAction(
          label: tr.commonUndo,
          onPressed: () => restoreRecords(engine, gone),
        ),
      ),
    );
}

/// Runs [change] and returns what takes it back: what it changed or removed
/// in [collections] is as it was, what it added is gone.
void Function() undoable(
  SyncEngine engine,
  Set<String> collections,
  void Function() change,
) {
  Map<(String, String), SyncRecord> now() => {
    for (final c in collections)
      for (final r in engine.records(c)) (c, r.id): r,
  };
  final before = now();
  change();
  final after = now();
  final changed = [
    for (final MapEntry(:key, value: r) in before.entries)
      if (after[key] == null ||
          jsonEncode(after[key]!.data) != jsonEncode(r.data))
        r,
  ];
  final added = [
    for (final key in after.keys)
      if (!before.containsKey(key)) key,
  ];
  return () {
    restoreRecords(engine, changed);
    for (final (collection, id) in added) {
      if (engine.record(collection, id) != null) engine.delete(collection, id);
    }
  };
}

/// Writes [records] back as they were before they were deleted.
void restoreRecords(SyncEngine engine, Iterable<SyncRecord> records) {
  for (final r in records) {
    engine.put(r.collection, r.id, r.data);
  }
}
