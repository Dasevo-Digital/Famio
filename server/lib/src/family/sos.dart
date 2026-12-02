import 'dart:convert';

import 'package:famio_shared/famio_shared.dart';
import 'package:sqlite3/sqlite3.dart';

import '../accounts.dart';
import '../api_exception.dart';
import '../push/push_service.dart';
import '../record_store.dart';
import '../i18n.dart';

/// The emergency button: a member raises an alert with their position, the
/// adults get an alarm that breaks through quiet times, one answers "Ich
/// komme", and the phone keeps sending its position for
/// [SosAlert.live].
class SosService {
  SosService({
    required this.records,
    required this.accounts,
    this.push,
    this.db,
  });

  final RecordStore records;
  final Accounts accounts;
  final PushService? push;

  /// Keeps what was told about batteries over a server start; without it
  /// only in memory.
  final Database? db;

  /// A second press within this time updates the open alert instead of
  /// raising a new one.
  static const _repeat = Duration(minutes: 30);

  List<FamilyMember> _adults(String except) => [
    for (final m in accounts.members())
      if (m.isAdult && m.id != except) m,
  ];

  /// Adults plus service accounts (Home Assistant): they see emergencies
  /// and check-ins too, e.g. to flash the lights.
  List<FamilyMember> _watchers(String except) => [
    for (final m in accounts.members())
      if ((m.isAdult || m.isService) && m.id != except) m,
  ];

  SosAlert? _get(String id) {
    final r = records.get(Collections.sosAlerts, id);
    return r == null || r.deleted ? null : SosAlert.fromRecord(r);
  }

  SyncRecord _write(SosAlert alert, List<String> visibleTo) {
    final record = SyncRecord(
      collection: Collections.sosAlerts,
      id: alert.id,
      data: {...alert.toData(), SyncRecord.visibilityKey: visibleTo},
      updatedAt: 0,
    );
    records.writeAsServer([record]);
    return records.get(Collections.sosAlerts, alert.id)!;
  }

  List<String> _audience(SosAlert alert) => [
    alert.memberId,
    for (final a in _watchers(alert.memberId)) a.id,
  ];

  /// [member] pressed the button.
  SosAlert raise(
    FamilyMember member, {
    double? latitude,
    double? longitude,
    double? accuracy,
    int? battery,
  }) {
    if (member.isGuest || member.isService) {
      throw ApiException(
        403,
        'forbidden',
        t('Für dieses Konto nicht verfügbar'),
      );
    }
    final now = DateTime.now();
    final open = _openOf(member.id);
    final recent = open.where((a) => now.difference(a.startedAt) < _repeat);
    final previous = recent.isEmpty ? null : recent.first;
    // One forgotten long ago gives way to the new one.
    for (final old in open) {
      if (old.id != previous?.id) _close(old, member.id, now);
    }
    final position = latitude != null && longitude != null;
    final alert = SosAlert(
      id: previous?.id ?? newId(),
      memberId: member.id,
      startedAt: previous?.startedAt ?? now,
      state: previous?.state ?? SosState.active,
      latitude: position ? latitude : previous?.latitude,
      longitude: position ? longitude : previous?.longitude,
      accuracy: position ? accuracy : previous?.accuracy,
      positionAt: position ? now : previous?.positionAt,
      battery: battery ?? previous?.battery,
      comingBy: previous?.comingBy,
      liveUntil: now.add(SosAlert.live),
    );
    final record = _write(alert, _audience(alert));
    final adults = _adults(member.id);
    _notify(
      record,
      to: {for (final a in adults) a.id},
      title: () => t('🚨 SOS von {name}', {'name': member.name}),
      body: () => position
          ? t('{name} braucht Hilfe. Standort in Famio ansehen.', {
              'name': member.name,
            })
          : t('{name} braucht Hilfe. Der Standort ist noch unbekannt.', {
              'name': member.name,
            }),
    );
    return alert;
  }

  List<SosAlert> _openOf(String memberId) => [
    for (final r in records.all(Collections.sosAlerts))
      if (SosAlert.fromRecord(r) case final a
          when a.memberId == memberId && a.open)
        a,
  ];

  SyncRecord _close(SosAlert alert, String by, DateTime now) {
    final updated = SosAlert(
      id: alert.id,
      memberId: alert.memberId,
      startedAt: alert.startedAt,
      state: SosState.resolved,
      latitude: alert.latitude,
      longitude: alert.longitude,
      accuracy: alert.accuracy,
      positionAt: alert.positionAt,
      battery: alert.battery,
      comingBy: alert.comingBy,
      resolvedBy: by,
      resolvedAt: now,
      liveUntil: now,
    );
    return _write(updated, _audience(updated));
  }

  /// A newer position from the phone that raised [id].
  SosAlert position(
    FamilyMember member,
    String id, {
    required double latitude,
    required double longitude,
    double? accuracy,
    int? battery,
  }) {
    final alert = _get(id);
    if (alert == null || alert.memberId != member.id) {
      throw ApiException(404, 'not_found', t('Notfall nicht gefunden'));
    }
    final now = DateTime.now();
    if (!alert.open ||
        (alert.liveUntil != null && now.isAfter(alert.liveUntil!))) {
      throw ApiException(409, 'sos_closed', t('Der Notfall ist beendet'));
    }
    final updated = SosAlert(
      id: alert.id,
      memberId: alert.memberId,
      startedAt: alert.startedAt,
      state: alert.state,
      latitude: latitude,
      longitude: longitude,
      accuracy: accuracy,
      positionAt: now,
      battery: battery ?? alert.battery,
      comingBy: alert.comingBy,
      liveUntil: alert.liveUntil,
    );
    _write(updated, _audience(updated));
    return updated;
  }

  /// An adult is on the way.
  SosAlert coming(FamilyMember adult, String id) {
    if (!adult.isAdult) {
      throw ApiException(403, 'forbidden', t('Nur Erwachsene'));
    }
    final alert = _get(id);
    if (alert == null) {
      throw ApiException(404, 'not_found', t('Notfall nicht gefunden'));
    }
    if (!alert.open) return alert;
    final updated = SosAlert(
      id: alert.id,
      memberId: alert.memberId,
      startedAt: alert.startedAt,
      state: SosState.coming,
      latitude: alert.latitude,
      longitude: alert.longitude,
      accuracy: alert.accuracy,
      positionAt: alert.positionAt,
      battery: alert.battery,
      comingBy: adult.id,
      liveUntil: alert.liveUntil,
    );
    final record = _write(updated, _audience(updated));
    _notify(
      record,
      to: {alert.memberId, for (final a in _adults(adult.id)) a.id},
      title: () => t('{name} kommt', {'name': adult.name}),
      body: () => t('{name} hat den Notfall gesehen und ist unterwegs.', {
        'name': adult.name,
      }),
    );
    return updated;
  }

  /// Over: by an adult or the member who raised it.
  SosAlert resolve(FamilyMember member, String id) {
    final alert = _get(id);
    if (alert == null || (!member.isAdult && alert.memberId != member.id)) {
      throw ApiException(404, 'not_found', t('Notfall nicht gefunden'));
    }
    // "Ich bin sicher" ends everything of this person, not only the alarm
    // the device knows about (that one may be long over).
    final open = _openOf(alert.memberId);
    if (open.isEmpty) return alert;
    final now = DateTime.now();
    final records = [for (final a in open) _close(a, member.id, now)];
    final record = records.firstWhere(
      (r) => r.id == id,
      orElse: () => records.first,
    );
    final updated = SosAlert.fromRecord(record);
    final who = accounts.members().where((m) => m.id == alert.memberId);
    final name = who.isEmpty ? t('Jemand') : who.first.name;
    push?.deliver(
      () => PushNotice(
        to: {
          for (final id in _audience(updated))
            if (id != member.id) id,
        },
        title: t('Notfall beendet'),
        body: t('Der Notfall von {name} ist beendet ({by}).', {
          'name': name,
          'by': member.name,
        }),
        brief: t('Notfall beendet'),
        tag: 'white_check_mark',
        target: NoticeTarget.sos(record.id),
        // Part of the emergency: never switched off (#344).
      ),
      record,
    );
    return updated;
  }

  final _rung = <String, DateTime>{};

  /// Lets [memberId]'s phone ring loudly (also on silent, where the phone
  /// allows it), e.g. when they do not answer. At most once a minute.
  void ring(FamilyMember adult, String memberId) {
    if (!adult.isAdult) {
      throw ApiException(403, 'forbidden', t('Nur Erwachsene'));
    }
    final target = accounts.members().where((m) => m.id == memberId);
    if (target.isEmpty || memberId == adult.id || target.first.isService) {
      throw ApiException(404, 'not_found', t('Mitglied nicht gefunden'));
    }
    final last = _rung[memberId];
    final now = DateTime.now();
    if (last != null && now.difference(last) < const Duration(minutes: 1)) {
      throw ApiException(
        429,
        'too_soon',
        t('Gerade erst geklingelt – bitte eine Minute warten.'),
      );
    }
    _rung[memberId] = now;
    push?.deliver(
      () => PushNotice(
        to: {memberId},
        title: t('🔔 {name} sucht dich', {'name': adult.name}),
        body: t('Bitte melde dich bei {name}.', {'name': adult.name}),
        brief: t('🔔 {name} sucht dich', {'name': adult.name}),
        tag: ringTag,
        urgent: true,
      ),
      null,
    );
  }

  /// [member] tells the adults where they are and how it is going (see
  /// [LocationAlert.checkInTexts]); also without location sharing. The
  /// adults get it like an arrival notice.
  LocationAlert checkIn(
    FamilyMember member, {
    required String note,
    double? latitude,
    double? longitude,
  }) {
    if (member.isGuest || member.isService) {
      throw ApiException(
        403,
        'forbidden',
        t('Für dieses Konto nicht verfügbar'),
      );
    }
    final text = note.trim();
    if (text.isEmpty || text.length > 80) {
      throw ApiException.badRequest(
        'invalid_note',
        t('Bitte einen kurzen Text'),
      );
    }
    if ((latitude == null) != (longitude == null) ||
        (latitude != null &&
            (!latitude.isFinite ||
                !longitude!.isFinite ||
                latitude.abs() > 90 ||
                longitude.abs() > 180))) {
      throw ApiException.badRequest(
        'invalid_position',
        t('Ungültige Position'),
      );
    }
    // The nearest of the places it lies in, as for arrivals (#577).
    var place = (id: '', name: '');
    if (latitude != null && longitude != null) {
      var best = double.infinity;
      for (final r in records.all(Collections.places)) {
        final p = Place.fromRecord(r);
        final d = distanceMeters(latitude, longitude, p.latitude, p.longitude);
        if (d <= p.radius && d < best) {
          place = (id: p.id, name: p.name);
          best = d;
        }
      }
    }
    final alert = LocationAlert(
      id: newId(),
      memberId: member.id,
      placeId: place.id,
      placeName: place.name,
      arrived: true,
      at: DateTime.now(),
      checkIn: text,
      latitude: latitude,
      longitude: longitude,
    );
    records.writeAsServer([
      for (final a in _watchers(member.id))
        SyncRecord(
          collection: Collections.locationAlerts,
          // One record per recipient, like arrival notices.
          id: '${alert.id}.${a.id.substring(0, a.id.length < 8 ? a.id.length : 8)}',
          data: {
            ...alert.toData(),
            SyncRecord.visibilityKey: [a.id],
          },
          updatedAt: 0,
        ),
    ]);
    return alert;
  }

  /// An adult asks [memberId] to check in.
  void requestCheckIn(FamilyMember adult, String memberId) {
    if (!adult.isAdult) {
      throw ApiException(403, 'forbidden', t('Nur Erwachsene'));
    }
    if (!accounts.members().any((m) => m.id == memberId)) {
      throw ApiException(404, 'not_found', t('Mitglied nicht gefunden'));
    }
    push?.deliver(
      () => PushNotice(
        to: {memberId},
        title: t('{name} bittet um einen Check-in', {'name': adult.name}),
        body: t(
          'Tippe in Famio auf „Check-in“, damit {name} weiß, wo du bist und dass alles ok ist.',
          {'name': adult.name},
        ),
        brief: t('Bitte um einen Check-in'),
        tag: 'wave',
        target: const NoticeTarget.section('location'),
        // An adult asks this one person: like a ring, never switched off
        // (#344).
      ),
      null,
    );
  }

  /// Below this the adults hear about a phone's battery.
  static const lowBattery = 15;
  static const _batteryKey = 'batteryWarnings';

  /// Per member: whether the battery was low at the last report, and when
  /// the adults were told last. Stored, so a server start tells nothing
  /// again (#577).
  late final Map<String, ({bool low, DateTime? warned})> _battery =
      _readBattery();

  Map<String, ({bool low, DateTime? warned})> _readBattery() {
    final row = db?.select('SELECT value FROM settings WHERE key = ?', [
      _batteryKey,
    ]).firstOrNull;
    final result = <String, ({bool low, DateTime? warned})>{};
    try {
      final stored = row == null
          ? const <String, Object?>{}
          : (jsonDecode(row.columnAt(0) as String) as Map)
                .cast<String, Object?>();
      for (final MapEntry(:key, :value) in stored.entries) {
        if (value is! Map) continue;
        result[key] = (
          low: value['low'] == true,
          warned: switch (value['warned']) {
            final int ms => DateTime.fromMillisecondsSinceEpoch(ms),
            _ => null,
          },
        );
      }
    } on FormatException {
      // Unreadable: as after the very first start.
    }
    return result;
  }

  void _saveBattery() {
    final members = {for (final m in accounts.members()) m.id};
    _battery.removeWhere((id, _) => !members.contains(id));
    db?.execute(
      'INSERT INTO settings (key, value) VALUES (?, ?)'
      ' ON CONFLICT(key) DO UPDATE SET value = excluded.value',
      [
        _batteryKey,
        jsonEncode({
          for (final MapEntry(:key, :value) in _battery.entries)
            key: {
              'low': value.low,
              'warned': ?value.warned?.millisecondsSinceEpoch,
            },
        }),
      ],
    );
  }

  /// A position report with [member]'s battery: falling below [lowBattery]
  /// tells the adults once (at most every 6 hours), so a missing position
  /// later is no mystery.
  void batteryReported(FamilyMember member, int? now) {
    if (now == null) return;
    final before = _battery[member.id];
    final low = now <= lowBattery;
    if (before?.low != low) {
      _battery[member.id] = (low: low, warned: before?.warned);
      if (!low) _saveBattery();
    }
    if (!low) return;
    if (before != null && before.low) return;
    final last = before?.warned;
    final at = DateTime.now();
    if (last != null && at.difference(last) < const Duration(hours: 6)) {
      _saveBattery();
      return;
    }
    _battery[member.id] = (low: true, warned: at);
    _saveBattery();
    final to = {for (final a in _adults(member.id)) a.id};
    final about = records.get(Collections.memberLocations, member.id);
    push?.deliver(
      () => PushNotice(
        to: to,
        title: t('🔋 {name}s Handy hat {battery} % Akku', {
          'name': member.name,
          'battery': now,
        }),
        body: t('Bald kann Famio {name}s Standort nicht mehr zeigen.', {
          'name': member.name,
        }),
        brief: t('Akku fast leer'),
        tag: 'battery',
        target: const NoticeTarget.section('location'),
        category: NoticeCategory.safety,
      ),
      about,
    );
  }

  /// [member]'s phone shares its location but has not reported since
  /// [since] (see LocationService.newlySilent): the adults hear it once, so
  /// the old position on the map is no mystery and somebody can open Famio
  /// on that phone.
  void deviceSilent(FamilyMember member, DateTime since, {DateTime? now}) {
    final days = (now ?? DateTime.now()).difference(since).inDays;
    push?.deliver(
      () => PushNotice(
        to: {for (final a in _adults(member.id)) a.id},
        title: t('{name}s Handy meldet sich nicht', {'name': member.name}),
        body: t(
          'Seit {days} Tagen kommt kein Standort, obwohl das Teilen an ist. '
          'Bitte Famio auf dem Handy einmal öffnen: Nach einem Neustart oder '
          'einer neuen Installation startet das Handy die App sonst oft '
          'nicht von selbst.',
          {'days': days},
        ),
        brief: t('Ein Handy meldet sich nicht'),
        tag: 'warning',
        target: const NoticeTarget.section('location'),
        category: NoticeCategory.safety,
      ),
      records.get(Collections.memberLocations, member.id),
    );
  }

  /// ntfy tag of a ring; the apps sound the siren for it.
  static const ringTag = 'loud_sound';

  void _notify(
    SyncRecord about, {
    required Set<String> to,
    required String Function() title,
    required String Function() body,
  }) => push?.deliver(
    () => PushNotice(
      to: to,
      title: title(),
      body: body(),
      // Also without details: an emergency must be recognisable.
      brief: title(),
      tag: 'rotating_light',
      urgent: true,
      // Ended meanwhile: no further try after "Notfall beendet".
      stillValid: () => _get(about.id)?.open ?? false,
      target: NoticeTarget.sos(about.id),
    ),
    about,
  );
}
