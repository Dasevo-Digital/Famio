import 'package:clock/clock.dart';
import 'package:famio_client/famio_client.dart';
import 'package:intl/intl.dart';

import 'concerns.dart';
import 'engine_memo.dart';
import 'family_data.dart';
import 'family_extras.dart';
import '../l10n.dart';

/// The bins: pickup days from the municipality's calendar and whose turn
/// it is to put them out.
extension WasteData on SyncEngine {
  WasteSettings get wasteSettings {
    final r = record(Collections.wasteSettings, WasteSettings.recordId);
    if (r == null) return const WasteSettings();
    final settings = WasteSettings.fromRecord(r);
    // A calendar that is gone has no pickups: without this there would be
    // none at all, and no reminder, without a word (#655).
    if (wasteCalendarGone) return settings.withoutSource();
    final due = wasteCalendarDue(clock.now());
    return due == null ? settings : settings.endingOn(due.ends);
  }

  /// The last day on which the calendar chosen for the pickups has
  /// anything (#728). Null without one, and until it has been read: the
  /// first import, or this device's first sync, may still be running.
  DateTime? get wasteCalendarEnds {
    final id = wasteSourceId;
    if (id == null || wasteCalendarGone) return null;
    // Written after the calendar's events, so those are here as well.
    final status = subscriptionStatus(id);
    if (status?.lastSync == null) return null;
    final events = [
      for (final e in externalEvents)
        if (e.sourceId == id) e,
    ];
    if (events.isEmpty && status!.error != null) return null;
    return WasteSettings.lastDayOf(events, calendar.today(clock.now()));
  }

  /// What to say about the chosen calendar at [now]: it is over, or it
  /// ends with this year and the next one is due; null if all is well.
  WasteCalendarDue? wasteCalendarDue(DateTime now) {
    final ends = wasteCalendarEnds;
    if (ends == null) return null;
    final today = calendar.today(now);
    if (!WasteSettings.runsOut(ends, today)) return null;
    return WasteCalendarDue(
      sourceId: wasteSourceId!,
      ends: ends,
      over: ends.isBefore(DateTime(today.year, today.month, today.day)),
      year: today.year + (WasteSettings.nextYearDue(today) ? 1 : 0),
    );
  }

  /// The calendar the family chose for the pickups, also when it is not
  /// here: saving anything else keeps it (#674).
  String? get wasteSourceId =>
      record(
            Collections.wasteSettings,
            WasteSettings.recordId,
          )?.data['sourceId']
          as String?;

  /// Whether the calendar chosen for the pickups is not here: deleted by an
  /// app that left the choice, or shared with other members only.
  bool get wasteCalendarGone {
    final id = wasteSourceId;
    return id != null &&
        calendarSubscription(id) == null &&
        !FamilyData.isCalDavSource(id);
  }

  /// Whether the family set the bins up; until then Famio stays quiet.
  bool get wasteConfigured =>
      record(Collections.wasteSettings, WasteSettings.recordId) != null;

  void saveWasteSettings(WasteSettings s) =>
      put(Collections.wasteSettings, WasteSettings.recordId, s.toData());

  /// Pickup days within `[from, to)`.
  List<WastePickup> wastePickups(DateTime from, DateTime to) =>
      wasteSettings.pickups(occurrencesForDays(from, to));

  /// The next pickup from [now]'s day on (today's included), within
  /// [days] days.
  WastePickup? nextWastePickup(DateTime now, {int days = 2}) {
    if (!wasteConfigured) return null;
    final today = calendar.today(now);
    return wastePickups(
      today,
      DateTime(today.year, today.month, today.day + days),
    ).firstOrNull;
  }

  /// How many weeks usually lie between pickups around [day] (eight weeks
  /// back and ahead), so turns go pickup by pickup.
  int wasteTurnWeeks(DateTime day) {
    final settings = wasteSettings;
    final from = DateTime(day.year, day.month, day.day - 56);
    return EngineMemo.of(this).get(
      'wasteTurnWeeks|${settings.sourceId}|${settings.sourceEnds}|'
      '${from.toIso8601String()}',
      const {Collections.events, Collections.externalEvents},
      () => WasteSettings.turnWeeks([
        for (final p in settings.pickups(
          occurrencesForDays(from, DateTime(day.year, day.month, day.day + 57)),
        ))
          p.day,
      ]),
    );
  }

  /// Members in charge of [pickup]; empty settings mean every adult.
  /// Someone no longer in the family is skipped when taking turns.
  List<FamilyMember> wasteResponsible(WastePickup pickup) {
    final settings = wasteSettings;
    final ids = settings.responsibleFor(
      pickup.day,
      everyWeeks: settings.rotate && settings.memberIds.length > 1
          ? wasteTurnWeeks(pickup.day)
          : 1,
      members: {for (final m in members) m.id},
    );
    if (ids.isEmpty) {
      return [
        for (final m in members)
          if (m.isAdult) m,
      ];
    }
    return [for (final id in ids) ?member(id)];
  }

  bool wasteIsMine(WastePickup pickup) {
    final who = wasteResponsible(pickup);
    return who.isEmpty ? iAmAdult : concernsMe([for (final m in who) m.id]);
  }
}

/// The calendar with the pickup days has run out, or is about to (#728).
class WasteCalendarDue {
  const WasteCalendarDue({
    required this.sourceId,
    required this.ends,
    required this.over,
    required this.year,
  });

  final String sourceId;

  /// Its last day.
  final DateTime ends;

  /// Nothing in it from today on.
  final bool over;

  /// The year a calendar is missing for.
  final int year;

  /// What is put away with "Ausblenden": this calendar, for this year.
  String get key => '$sourceId:$year';

  String get text => over
      ? tr.wasteCalendarOver
      : tr.wasteCalendarNoNextYear(
          DateFormat.MMMMd(appLanguage).format(ends),
          '$year',
        );
}

/// "Morgen: 🟡 Gelbe Tonne" / "Heute: …".
String wasteHeadline(WastePickup pickup, DateTime now) {
  final today = DateTime(now.year, now.month, now.day);
  final diff = DateTime.utc(
    pickup.day.year,
    pickup.day.month,
    pickup.day.day,
  ).difference(DateTime.utc(today.year, today.month, today.day)).inDays;
  final when = switch (diff) {
    0 => tr.commonToday,
    1 => tr.commonTomorrow,
    _ => tr.wasteDaysDays(diff),
  };
  return '$when: ${pickup.label}';
}
