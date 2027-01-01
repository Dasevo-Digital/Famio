part of '../api.dart';

/// What is up in the family today, worked out as the apps do: today's
/// chores and whose turn they are, the next bin pickups and the countdowns.
/// For Home Assistant and other dashboards that only read.
extension _OverviewRoutes on FamioApi {
  /// As the apps: a calendar that is gone is no choice any more, Famio then
  /// finds the pickups by their titles (#655).
  WasteSettings _wasteSettings(SyncRecord r) {
    final settings = WasteSettings.fromRecord(r);
    final source = settings.sourceId;
    if (source == null) return settings;
    final calendar = records.get(Collections.calendarSubscriptions, source);
    if (calendar == null || calendar.deleted) return settings.withoutSource();
    // One that has run out: after it, titles count as well (#728).
    final read = records.get(Collections.calendarSyncStatus, source);
    if (read == null || read.deleted) return settings;
    final status = SubscriptionStatus.fromRecord(read);
    final events = [
      for (final r in records.all(Collections.externalEvents))
        if (r.data['sourceId'] == source)
          CalendarEvent.fromRecord(r).inTimeZone(location.name),
    ];
    if (status.lastSync == null || (events.isEmpty && status.error != null)) {
      return settings;
    }
    final now = tz.TZDateTime.now(location);
    final ends = WasteSettings.lastDayOf(events, now);
    return WasteSettings.runsOut(ends, now)
        ? settings.endingOn(ends)
        : settings;
  }

  Response _familyOverview(Request request) {
    final member = _auth(request);
    final now = tz.TZDateTime.now(location);
    final today = DateTime(now.year, now.month, now.day);
    final calendar = FamilyCalendar(location.name);
    String day(DateTime d) => dayKey(d);
    Iterable<SyncRecord> visible(String collection) =>
        records.all(collection, visibleToMember: member.id);

    // --- chores ---------------------------------------------------------
    // On holiday nothing is due (see Vacation).
    final holiday = vacationOn([
      for (final r in visible(Collections.vacations)) Vacation.fromRecord(r),
    ], today);
    final chores = [
      for (final r in visible(Collections.chores)) Chore.fromRecord(r),
    ]..sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
    final members = accounts.members();
    final memberIds = {for (final m in members) m.id};
    PointEntry? completion(Chore c) {
      final r = records.get(Collections.pointEntries, c.completionId(today));
      if (r == null || r.deleted || !RecordStore.canSee(r, member.id)) {
        return null;
      }
      final entry = PointEntry.fromRecord(r);
      return entry.status == PointStatus.rejected ? null : entry;
    }

    // --- bins -----------------------------------------------------------
    final wasteRecord = records.get(
      Collections.wasteSettings,
      WasteSettings.recordId,
    );
    final waste =
        wasteRecord == null ||
            wasteRecord.deleted ||
            !RecordStore.canSee(wasteRecord, member.id)
        ? null
        : _wasteSettings(wasteRecord);
    final adults = [
      for (final m in members)
        if (m.isAdult) m.id,
    ];
    final upcoming = waste == null
        ? const <WastePickup>[]
        : waste.pickups([
            for (final collection in [
              Collections.events,
              Collections.externalEvents,
            ])
              for (final r in visible(collection))
                ...CalendarEvent.fromRecord(r)
                    .inTimeZone(location.name)
                    .occurrencesBetween(
                      calendar.day(today),
                      calendar.addDays(today, 60),
                    ),
          ]);
    final pickups = upcoming.take(5).toList();
    // Turns go pickup by pickup, as in the apps.
    final everyWeeks = WasteSettings.turnWeeks([
      for (final p in upcoming) p.day,
    ]);

    // --- countdowns -----------------------------------------------------
    final countdowns = <(int, DateTime, Map<String, Object?>)>[];
    for (final r in visible(Collections.events)) {
      final event = CalendarEvent.fromRecord(r).inTimeZone(location.name);
      if (!event.countdown) continue;
      final next = event
          .occurrencesBetween(now, calendar.addDays(today, 366))
          .firstOrNull;
      if (next == null) continue;
      final days = daysBetween(today, next.start);
      countdowns.add((
        days < 0 ? 0 : days,
        next.start,
        {
          'id': event.id,
          'title': event.confidential ? t('Belegt') : event.title,
          'allDay': event.allDay,
          'start': event.allDay
              ? day(next.start)
              : next.start.toUtc().toIso8601String(),
          'days': days < 0 ? 0 : days,
          // A several-day event that has begun (the holiday week).
          'running': next.start.isBefore(calendar.day(today)),
        },
      ));
    }
    countdowns.sort((a, b) {
      final byDays = a.$1.compareTo(b.$1);
      return byDays != 0 ? byDays : a.$2.compareTo(b.$2);
    });

    return _json({
      'today': day(today),
      'chores': [
        for (final c in chores)
          if (holiday == null && c.dueOn(today))
            {
              'id': c.id,
              'title': c.title,
              'emoji': c.emoji,
              'points': c.points,
              'repeat': c.repeat.name,
              // Without who left the family, as in the apps (#726).
              'memberIds': [
                for (final id in c.memberIds)
                  if (memberIds.contains(id)) id,
              ],
              'assigneeId': c.assigneeOn(today, members: memberIds),
              ...switch (completion(c)) {
                null => {'done': false},
                final e => {
                  'done': true,
                  'doneBy': e.memberId,
                  if (e.status == PointStatus.pending) 'pending': true,
                },
              },
            },
      ],
      'waste': [
        for (final p in pickups)
          {
            'day': day(p.day),
            'days': daysBetween(today, p.day),
            'kinds': [for (final k in p.kinds) k.name],
            'labels': [for (final k in p.kinds) k.label],
            'label': p.label,
            'titles': p.titles,
            'memberIds': switch (waste!.responsibleFor(
              p.day,
              everyWeeks: everyWeeks,
              members: memberIds,
            )) {
              final ids when ids.isEmpty => adults,
              final ids => ids,
            },
          },
      ],
      'countdowns': [for (final c in countdowns) c.$3],
    });
  }
}
