import 'package:famio_client/famio_client.dart';

import 'family_data.dart';
import 'family_extras.dart';

/// What the person at this device looks after, for reminders and the
/// previews of the day and the week.
extension Concerns on SyncEngine {
  /// Whether what is assigned to [ids] concerns them; to nobody means to
  /// everybody.
  ///
  /// Without a server this device is the only one: nobody else would be
  /// reminded, so everything is theirs. And what was assigned to somebody
  /// who has left the family is up to the adults, or nobody would hear of it
  /// again (#693).
  bool concernsMe(Iterable<String?> ids) {
    final named = ids.nonNulls;
    if (named.isEmpty || local || named.contains(memberId)) return true;
    // Before the members are known, all of them seem to be gone.
    if (me == null || !iAmAdult) return false;
    return named.every((id) => member(id) == null);
  }

  /// Whether they take part in [event] or drive.
  bool eventConcernsMe(CalendarEvent event) =>
      concernsMe(event.memberIds) ||
      [
        event.bringerId,
        event.pickerId,
      ].nonNulls.any((driver) => concernsMe([driver]));

  /// Without a server, who it is for ("Ben", "Ben, Mia") if not (also) for
  /// the person at this device; else null.
  String? forWhom(Iterable<String?> ids) {
    final named = ids.nonNulls;
    if (!local || named.contains(memberId)) return null;
    final names = [for (final id in named) ?member(id)?.name];
    return names.isEmpty ? null : names.join(', ');
  }

  /// [event] in the previews: neutral for what not everybody may read.
  String previewTitle(CalendarEvent event) => event.confidential
      ? wallTitle(event)
      : titleFor(wallTitle(event), event.memberIds);

  /// [title] with [forWhom] in front: "Ben: Fußball".
  String titleFor(String title, Iterable<String?> ids) =>
      switch (forWhom(ids)) {
        final who? => '$who: $title',
        null => title,
      };
}
