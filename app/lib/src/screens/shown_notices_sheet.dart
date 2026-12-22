import 'package:famio_client/famio_client.dart';
import 'package:flutter/material.dart';

import '../format.dart';
import '../l10n.dart';
import '../platform/shown_notices.dart';

/// The bundle of Famio's notifications was tapped (#667, Android): what to
/// open. Are all of them about the same – messages of one chat –, that;
/// otherwise the person chooses from them. Those opened leave the shade,
/// the others stay. Null when nothing (more) is to be opened here.
Future<NoticeTarget?> chooseShownNotice(BuildContext context) async {
  final shown = await ShownNotices.list();
  if (shown.isEmpty || !context.mounted) return null;
  final target = shown.first.target;
  if (target != null && shown.every((n) => n.target == target)) {
    await ShownNotices.take(shown);
    return target;
  }
  final chosen = shown.length == 1
      ? shown.single
      : await showModalBottomSheet<ShownNotice>(
          context: context,
          useRootNavigator: true,
          isScrollControlled: true,
          showDragHandle: true,
          builder: (context) => _ShownNoticesSheet(shown),
        );
  if (chosen == null) return null;
  if (chosen.target == null) {
    await ShownNotices.tap(chosen);
    return null;
  }
  await ShownNotices.take([chosen]);
  return chosen.target;
}

class _ShownNoticesSheet extends StatelessWidget {
  const _ShownNoticesSheet(this.shown);

  final List<ShownNotice> shown;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(8, 0, 8, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(
                tr.shownNoticesTitle,
                style: theme.textTheme.titleLarge,
              ),
            ),
            for (final n in shown)
              ListTile(
                title: Text(
                  n.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (n.text.isNotEmpty)
                      Text(
                        n.text,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                      ),
                    Text(dateTimeLabel(n.at), style: theme.textTheme.bodySmall),
                  ],
                ),
                onTap: () => Navigator.pop(context, n),
              ),
          ],
        ),
      ),
    );
  }
}
