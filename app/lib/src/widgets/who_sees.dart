import 'dart:async';

import 'package:famio_client/famio_client.dart';
import 'package:flutter/material.dart';

import '../data/entry_visibility.dart';
import '../design/app_icons.dart';
import '../design/palette.dart';
import '../l10n.dart';
import 'data_builder.dart';
import 'member_avatar.dart';

/// "Sehen können das: du, Mama" under the choice of who sees an entry
/// (#710): who will get it once it is saved, whatever was chosen. A guest
/// picked for a document still sees no documents, and "Ganze Familie"
/// keeps a letter from the doctor from the children. A tap says why, for
/// everybody.
class WhoSees extends StatefulWidget {
  const WhoSees({
    super.key,
    required this.collection,
    required this.id,
    required this.data,
    required this.choice,
    this.padding = const EdgeInsets.only(top: 4),
  });

  final String collection;

  /// Null for a new entry.
  final String? id;

  /// The data the editor would save now, made by the same function that
  /// saves it (e.g. `documentData`).
  final Map<String, Object?> Function(SyncEngine engine) data;

  /// What in the editor decides who sees the entry. Worked out again only
  /// when this changes, not with every letter typed elsewhere.
  final List<Object?> choice;

  final EdgeInsets padding;

  @override
  State<WhoSees> createState() => _WhoSeesState();
}

class _WhoSeesState extends State<WhoSees> {
  (String, List<FamilyMember>, List<int>)? _for;
  var _who = const <MemberVisibility>[];

  /// What the entry's audience depends on besides the choice.
  late final _collections = {
    widget.collection,
    Collections.absences,
    Collections.events,
  };

  void _update(SyncEngine engine) {
    // Sets of the editor change in place: compared as they read.
    final choice = '${widget.choice}';
    final versions = [for (final c in _collections) engine.store.version(c)];
    final last = _for;
    // What a care access shares may have changed since the app asked.
    if (last == null && engine.hasCareAccess) {
      unawaited(engine.refreshMembers());
    }
    if (last != null &&
        last.$1 == choice &&
        identical(last.$2, engine.allMembers) &&
        '${last.$3}' == '$versions') {
      return;
    }
    _for = (choice, engine.allMembers, versions);
    _who = engine.whoSees(
      engine.draft(widget.collection, widget.id ?? '', widget.data(engine)),
    );
  }

  @override
  Widget build(BuildContext context) => DataBuilder(
    collections: {'members', ..._collections},
    builder: (context, engine) {
      if (!engine.tellsWhoSees) return const SizedBox.shrink();
      _update(engine);
      final color = FamioColors.of(context).inkSoft;
      return Padding(
        padding: widget.padding,
        child: Semantics(
          button: true,
          hint: tr.visibilityDetails,
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => _showWhoSees(context, engine, _who, widget.collection),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Row(
                  children: [
                    Icon(AppIcons.eye, size: 18, color: color),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        whoSeesLine(_who, engine.memberId),
                        style: Theme.of(
                          context,
                        ).textTheme.bodySmall?.copyWith(color: color),
                      ),
                    ),
                    Icon(AppIcons.caretRight, size: 16, color: color),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}

/// Everybody with an account: sees it, sees "Belegt", does not see it, and
/// why.
Future<void> _showWhoSees(
  BuildContext context,
  SyncEngine engine,
  List<MemberVisibility> who,
  String collection,
) {
  final me = engine.memberId;
  // Me first, then who gets most of it; service accounts after the family.
  int rank(MemberVisibility m) => m.member.id == me
      ? -1
      : m.visibility.reach.index * 2 + (m.member.isService ? 1 : 0);
  final sorted = [for (final (i, m) in who.indexed) (rank(m), i, m)]
    ..sort((a, b) => a.$1 != b.$1 ? a.$1 - b.$1 : a.$2 - b.$2);
  return showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (context) {
      final theme = Theme.of(context);
      final c = FamioColors.of(context);
      return SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              header: true,
              child: Text(
                tr.visibilityTitle,
                style: theme.textTheme.titleLarge,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              tr.visibilityOnceSaved,
              style: theme.textTheme.bodySmall?.copyWith(color: c.inkSoft),
            ),
            const SizedBox(height: 8),
            for (final (_, _, (:member, :visibility)) in sorted)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: ExcludeSemantics(
                  child: MemberAvatar(member, radius: 18),
                ),
                title: Text(
                  member.id == me
                      ? tr.visibilityNameYou(member.name)
                      : member.name,
                ),
                subtitle: Text(
                  '${visibilityLabel(visibility)}\n'
                  '${visibilityReason(visibility.reason, collection, mine: member.id == me)}',
                ),
                isThreeLine: true,
                trailing: Icon(
                  switch (visibility.reach) {
                    RecordReach.full ||
                    RecordReach.carePage ||
                    RecordReach.maybeCarePage => AppIcons.eye,
                    RecordReach.busy => AppIcons.clock,
                    RecordReach.none => AppIcons.eyeSlash,
                  },
                  size: 20,
                  color: c.inkSoft,
                ),
              ),
          ],
        ),
      );
    },
  );
}
