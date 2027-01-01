import '../collections.dart';
import '../sync_record.dart';
import 'contact.dart';
import 'kids.dart';
import 'medication.dart';

/// A care access for a period (#316): a babysitter, a grandparent or a
/// neighbour looks after the children and sees, until [until], what an adult
/// shared with them – and nothing else. The carer's account is a guest that
/// the server limits to this scope and removes at [until].
class CareScope {
  const CareScope({
    required this.from,
    required this.until,
    this.childIds = const [],
    this.memberIds = const [],
    this.events = true,
    this.familyEvents = false,
    this.contactIds = const [],
    this.emergency = false,
    this.medicationIds = const [],
    this.numbers = true,
    this.audiences = const {},
  });

  factory CareScope.fromJson(Map<String, Object?> json) => CareScope(
    from: _instant(json['from']) ?? DateTime.fromMillisecondsSinceEpoch(0),
    until: _instant(json['until']) ?? DateTime.fromMillisecondsSinceEpoch(0),
    childIds: _ids(json['childIds']),
    memberIds: _ids(json['memberIds']),
    events: json['events'] as bool? ?? true,
    familyEvents: json['familyEvents'] as bool? ?? false,
    contactIds: _ids(json['contactIds']),
    emergency: json['emergency'] as bool? ?? false,
    medicationIds: _ids(json['medicationIds']),
    numbers: json['numbers'] as bool? ?? true,
    audiences: {
      if (json['audiences'] case final Map map)
        for (final MapEntry(:key, :value) in map.entries)
          '$key': value is List ? [for (final id in value) '$id'] : null,
    },
  );

  /// The longest care access, from [from] (or from now, if that is later)
  /// to [until].
  static const maxLength = Duration(days: 31);

  /// How far ahead a care access may begin.
  static const maxAhead = Duration(days: 60);

  /// Appointments from here on are shared.
  final DateTime from;

  /// The access ends at this instant, by itself: the carer's account is
  /// removed. Appointments until then are shared.
  final DateTime until;

  /// Children of the kids' section ([Collections.children]): their names,
  /// and with [emergency] their emergency facts.
  final List<String> childIds;

  /// Children with an account of their own (role child): the appointments
  /// they take part in.
  final List<String> memberIds;

  /// The covered children's appointments in the period, and those the
  /// carer is named for (taking part, bringing, picking up).
  final bool events;

  /// Also appointments of the whole family (nobody named) in the period.
  final bool familyEvents;

  /// Contacts ([Collections.contacts]) chosen one by one.
  final List<String> contactIds;

  /// The children's emergency facts: allergies, illnesses, medicines,
  /// blood group, insurance, pediatrician. Health data: only when an adult
  /// ticks it.
  final bool emergency;

  /// Medication plans chosen one by one; health data as well.
  final List<String> medicationIds;

  /// The emergency numbers of the family's country.
  final bool numbers;

  /// Who could see each shared record when the access was set up (key
  /// [audienceKey]; null: everyone). An item whose audience became
  /// narrower since – someone keeps it to themselves now – is no longer
  /// shared. Only on the server: not in what the carer gets.
  final Map<String, List<String>?> audiences;

  static String audienceKey(String collection, String id) => '$collection/$id';

  /// Whether [now], an audience of the record [key], is still as wide as
  /// when the access was set up: null (everyone) or everyone it had then
  /// who is still one of the [members] – an account deleted since leaves
  /// every audience, which narrows nothing.
  bool stillShared(
    String key,
    List<String>? now, {
    required Set<String> members,
  }) {
    if (!audiences.containsKey(key)) return true;
    if (now == null) return true;
    final then = audiences[key];
    return then != null &&
        then.every((id) => !members.contains(id) || now.contains(id));
  }

  /// Whether the access is over at [now].
  bool endedAt(DateTime now) => !until.isAfter(now);

  CareScope withUntil(DateTime until) => CareScope(
    from: from,
    until: until,
    childIds: childIds,
    memberIds: memberIds,
    events: events,
    familyEvents: familyEvents,
    contactIds: contactIds,
    emergency: emergency,
    medicationIds: medicationIds,
    numbers: numbers,
    audiences: audiences,
  );

  Map<String, Object?> toJson() => {
    'from': from.toUtc().toIso8601String(),
    'until': until.toUtc().toIso8601String(),
    'childIds': childIds,
    'memberIds': memberIds,
    'events': events,
    'familyEvents': familyEvents,
    'contactIds': contactIds,
    'emergency': emergency,
    'medicationIds': medicationIds,
    'numbers': numbers,
    if (audiences.isNotEmpty) 'audiences': audiences,
  };
}

/// A care access as the adults see it: whose it is and what it shares
/// (admins all of it, other adults what they see themselves, #722).
class CareAccessInfo {
  const CareAccessInfo({
    required this.memberId,
    required this.scope,
    this.createdBy,
  });

  /// One an open invitation will start: nobody's yet.
  const CareAccessInfo.invitation({required this.scope, this.createdBy})
    : memberId = '';

  factory CareAccessInfo.fromJson(Map<String, Object?> json) => CareAccessInfo(
    memberId: json['memberId'] as String,
    scope: CareScope.fromJson((json['scope'] as Map).cast()),
    createdBy: json['createdBy'] as String?,
  );

  final String memberId;
  final CareScope scope;

  /// The adult who set it up: it shares what they see.
  final String? createdBy;

  bool get isInvitation => memberId.isEmpty;

  Map<String, Object?> toJson() => {
    'memberId': memberId,
    'scope': scope.toJson(),
    'createdBy': ?createdBy,
  };
}

/// What the carer's app shows, put together by the server from what the
/// [scope] shares (`/api/me/care`). The carer's sync brings nothing: all of
/// it is here, so nothing else of the family ever reaches the carer.
class CareSheet {
  const CareSheet({
    required this.scope,
    this.children = const [],
    this.appointments = const [],
    this.contacts = const [],
    this.medications = const [],
    this.by,
  });

  factory CareSheet.fromJson(Map<String, Object?> json) => CareSheet(
    scope: CareScope.fromJson((json['scope'] as Map).cast()),
    children: [
      for (final c in json['children'] as List? ?? const [])
        CareChild.fromJson((c as Map).cast()),
    ],
    appointments: [
      for (final a in json['appointments'] as List? ?? const [])
        CareAppointment.fromJson((a as Map).cast()),
    ],
    contacts: [
      for (final c in json['contacts'] as List? ?? const [])
        careContact((c as Map).cast()),
    ],
    medications: [
      for (final m in json['medications'] as List? ?? const [])
        careMedication((m as Map).cast()),
    ],
    by: json['by'] as String?,
  );

  final CareScope scope;
  final List<CareChild> children;

  /// Occurrences in the period, earliest first.
  final List<CareAppointment> appointments;
  final List<FamilyContact> contacts;
  final List<Medication> medications;

  /// Who set the care access up (to ask when in doubt).
  final String? by;

  Map<String, Object?> toJson() => {
    // Who else sees what is the family's business, not the carer's.
    'scope': scope.toJson()..remove('audiences'),
    'children': [for (final c in children) c.toJson()],
    'appointments': [for (final a in appointments) a.toJson()],
    'contacts': [for (final c in contacts) careContactJson(c)],
    'medications': [for (final m in medications) careMedicationJson(m)],
    'by': ?by,
  };

  /// What of a contact the carer gets: who it is and how to reach them,
  /// not which children it is linked to or a birthday.
  static Map<String, Object?> careContactJson(FamilyContact c) =>
      {'id': c.id, ...c.toData()}
        ..removeWhere((key, _) => key == 'childIds' || key == 'birthday');

  static FamilyContact careContact(Map<String, Object?> json) =>
      FamilyContact.fromRecord(
        SyncRecord(
          collection: Collections.contacts,
          id: json['id'] as String? ?? '',
          data: json,
          updatedAt: 0,
        ),
      );

  /// What of a plan the carer needs: what, when and how much – not the
  /// stock or who else sees it.
  static Map<String, Object?> careMedicationJson(Medication m) =>
      {'id': m.id, ...m.toData()}
        ..removeWhere((key, _) => !_medicationKeys.contains(key));

  static const _medicationKeys = {
    'id',
    'name',
    'personName',
    'dose',
    'perDose',
    'times',
    'weekdays',
    'start',
    'end',
    'notes',
    'asNeeded',
  };

  static Medication careMedication(Map<String, Object?> json) =>
      Medication.fromRecord(
        SyncRecord(
          collection: Collections.medications,
          id: json['id'] as String? ?? '',
          data: json,
          updatedAt: 0,
        ),
      );
}

/// A covered child as the carer sees it. Without the emergency share only
/// the name: the rest of a child's record is health data.
class CareChild {
  const CareChild({
    required this.id,
    required this.name,
    this.color,
    this.birthDate,
    this.emergency,
    this.doctor,
  });

  factory CareChild.fromJson(Map<String, Object?> json) => CareChild(
    id: json['id'] as String,
    name: json['name'] as String? ?? '',
    color: json['color'] as int?,
    birthDate: DateTime.tryParse(json['birthDate'] as String? ?? ''),
    emergency: json['emergency'] == null
        ? null
        : EmergencyInfo.fromJson(json['emergency']),
    doctor: json['doctor'] is Map
        ? CareSheet.careContact((json['doctor'] as Map).cast())
        : null,
  );

  final String id;
  final String name;
  final int? color;

  /// Only with the emergency facts (for the age).
  final DateTime? birthDate;

  /// Null unless the emergency facts are shared.
  final EmergencyInfo? emergency;

  /// The pediatrician of [emergency], if one is set.
  final FamilyContact? doctor;

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'color': ?color,
    if (birthDate case final d?)
      'birthDate':
          '${d.year.toString().padLeft(4, '0')}-'
          '${d.month.toString().padLeft(2, '0')}-'
          '${d.day.toString().padLeft(2, '0')}',
    if (emergency case final e?) 'emergency': e.toJson(),
    if (doctor case final d?) 'doctor': CareSheet.careContactJson(d),
  };
}

/// One appointment of the period (a series appears once per occurrence).
class CareAppointment {
  const CareAppointment({
    required this.eventId,
    required this.title,
    required this.start,
    required this.end,
    this.allDay = false,
    this.location = '',
    this.notes = '',
    this.who = const [],
    this.bringer,
    this.picker,
    this.mine = false,
  });

  factory CareAppointment.fromJson(Map<String, Object?> json) {
    final allDay = json['allDay'] as bool? ?? false;
    DateTime at(Object? value) {
      final parsed = DateTime.tryParse(value as String? ?? '') ?? DateTime(0);
      return allDay ? parsed : parsed.toLocal();
    }

    return CareAppointment(
      eventId: json['eventId'] as String? ?? '',
      title: json['title'] as String? ?? '',
      start: at(json['start']),
      end: at(json['end']),
      allDay: allDay,
      location: json['location'] as String? ?? '',
      notes: json['notes'] as String? ?? '',
      who: [for (final n in json['who'] as List? ?? const []) n as String],
      bringer: json['bringer'] as String?,
      picker: json['picker'] as String?,
      mine: json['mine'] as bool? ?? false,
    );
  }

  final String eventId;
  final String title;

  /// Instants; for all-day appointments the days ([end] exclusive).
  final DateTime start;
  final DateTime end;
  final bool allDay;
  final String location;
  final String notes;

  /// Names of who takes part; empty for the whole family.
  final List<String> who;

  /// Who brings and who picks up (names).
  final String? bringer;
  final String? picker;

  /// The carer is named for it (takes part, brings or picks up).
  final bool mine;

  Map<String, Object?> toJson() {
    String day(DateTime d) =>
        '${d.year.toString().padLeft(4, '0')}-'
        '${d.month.toString().padLeft(2, '0')}-'
        '${d.day.toString().padLeft(2, '0')}';
    return {
      'eventId': eventId,
      'title': title,
      'start': allDay ? day(start) : start.toUtc().toIso8601String(),
      'end': allDay ? day(end) : end.toUtc().toIso8601String(),
      'allDay': allDay,
      if (location.isNotEmpty) 'location': location,
      if (notes.isNotEmpty) 'notes': notes,
      if (who.isNotEmpty) 'who': who,
      'bringer': ?bringer,
      'picker': ?picker,
      if (mine) 'mine': true,
    };
  }
}

DateTime? _instant(Object? value) =>
    value is String ? DateTime.tryParse(value)?.toUtc() : null;

List<String> _ids(Object? value) => [
  for (final id in value as List? ?? const [])
    if (id is String) id,
];
