import 'package:clock/clock.dart';
import 'package:famio_client/famio_client.dart';
import 'package:flutter/material.dart';

import '../data/family_data.dart';
import '../data/school_bag.dart';
import '../design/app_icons.dart';
import '../design/components.dart';
import '../design/palette.dart';
import '../format.dart';
import '../l10n.dart';
import '../widgets/data_builder.dart';
import '../widgets/sync_status_icon.dart';
import 'deferred_sections.dart';
import 'timetable_view.dart';

/// The timetables of the children who go to school (#669): with several of
/// them first the next school day of each, then a tab per child.
class TimetableScreen extends StatefulWidget {
  const TimetableScreen({super.key});

  @override
  State<TimetableScreen> createState() => _TimetableScreenState();
}

class _TimetableScreenState extends State<TimetableScreen> {
  /// The child shown; null: all of them.
  String? _childId;

  @override
  void initState() {
    super.initState();
    _childId = _takeRequested();
    requestedTimetable.addListener(_requested);
  }

  @override
  void dispose() {
    requestedTimetable.removeListener(_requested);
    super.dispose();
  }

  String? _takeRequested() {
    final id = requestedTimetable.value;
    if (id != null) requestedTimetable.value = null;
    return id;
  }

  void _requested() {
    if (!mounted) return;
    if (_takeRequested() case final id?) setState(() => _childId = id);
  }

  @override
  Widget build(BuildContext context) {
    final color = FamioColors.of(context).strong(FamioSection.timetable);
    return DataBuilder(
      collections: timetableCollections,
      builder: (context, engine) {
        final children = engine.timetableChildren;
        final shown = children.length == 1
            ? children.single
            : children.where((c) => c.id == _childId).firstOrNull;
        return SectionPage(
          section: FamioSection.timetable,
          title: tr.commonTimetable,
          subtitle: shown?.name,
          actions: const [SyncStatusIcon()],
          body: Column(
            children: [
              if (children.length > 1) ...[
                PillTabs<String?>(
                  values: [null, for (final c in children) c.id],
                  selected: shown?.id,
                  label: (id) => id == null
                      ? tr.timetableAllChildren
                      : children.firstWhere((c) => c.id == id).name,
                  color: color,
                  onChanged: (id) => setState(() => _childId = id),
                ),
                const SizedBox(height: 8),
              ],
              Expanded(
                child: shown != null
                    ? TimetableView(key: ValueKey(shown.id), child: shown)
                    : ListView(
                        padding: EdgeInsets.only(
                          top: 4,
                          bottom: listBottomPadding(context),
                        ),
                        children: [
                          for (final c in children)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 12),
                              child: _ChildDay(
                                child: c,
                                engine: engine,
                                onOpen: () => setState(() => _childId = c.id),
                              ),
                            ),
                        ],
                      ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// A child's next school day: today while it lasts, else the next one.
class _ChildDay extends StatelessWidget {
  const _ChildDay({
    required this.child,
    required this.engine,
    required this.onOpen,
  });

  final Child child;
  final SyncEngine engine;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final c = FamioColors.of(context);
    final theme = Theme.of(context);
    final table = engine.timetable(child.id);
    final now = clock.now();
    final today = DateTime(now.year, now.month, now.day);
    final over = switch (parseClock(table?.endOn(today))) {
      (final hour, final minute) => !now.isBefore(
        DateTime(now.year, now.month, now.day, hour, minute),
      ),
      null => true,
    };
    final next = nextSchoolDay(
      engine,
      child,
      over ? DateTime(now.year, now.month, now.day + 1) : today,
    );
    final hours = next == null || table == null
        ? null
        : '${table.startOn(next.$1)}–${table.endOn(next.$1)}';
    return SoftCard(
      onTap: onOpen,
      child: Row(
        children: [
          Icon(
            AppIcons.backpack,
            color: child.color == null
                ? c.strong(FamioSection.timetable)
                : c.readable(Color(child.color!)),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(child.name, style: theme.textTheme.titleMedium),
                if (table?.school case final school? when school.isNotEmpty)
                  Text(school, style: theme.textTheme.bodySmall),
                const SizedBox(height: 4),
                if (table == null || table.lessons.isEmpty)
                  Text(tr.timetableNotYet, style: TextStyle(color: c.inkSoft))
                else if (next == null)
                  Text(
                    tr.timetableNothingSoon,
                    style: TextStyle(color: c.inkSoft),
                  )
                else ...[
                  Text(
                    '${dayLabel(next.$1, now: now)} · $hours',
                    style: theme.textTheme.titleSmall,
                  ),
                  Text(next.$2.summary),
                ],
              ],
            ),
          ),
          Icon(AppIcons.caretRight, size: 18, color: c.inkSoft),
        ],
      ),
    );
  }
}
