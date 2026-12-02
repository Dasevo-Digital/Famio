import 'dart:convert';

import 'package:famio_shared/famio_shared.dart';
import 'package:test/test.dart';

/// Care access for a period (#316): what goes over the wire to the carer.
void main() {
  final from = DateTime.utc(2026, 12, 4, 7);
  final until = DateTime.utc(2026, 12, 6, 18);

  CareSheet roundTrip(CareSheet sheet) => CareSheet.fromJson(
    (jsonDecode(jsonEncode(sheet.toJson())) as Map).cast(),
  );

  test('a scope reads back as written; health data is off by default', () {
    final scope = CareScope(from: from, until: until, childIds: const ['mia']);
    expect(scope.emergency, isFalse);
    expect(scope.medicationIds, isEmpty);
    expect(scope.events, isTrue);
    expect(scope.familyEvents, isFalse);
    expect(scope.numbers, isTrue);
    final back = CareScope.fromJson(
      (jsonDecode(jsonEncode(scope.toJson())) as Map).cast(),
    );
    expect(back.toJson(), scope.toJson());
    expect(scope.endedAt(until.subtract(const Duration(seconds: 1))), isFalse);
    expect(scope.endedAt(until), isTrue);
    expect(scope.withUntil(from.add(const Duration(days: 1))).childIds, [
      'mia',
    ]);
  });

  test('a contact goes without its children and birthday', () {
    final json = CareSheet.careContactJson(
      FamilyContact(
        id: 'kita',
        name: 'Kita Sonnenschein',
        phone: '030 987654',
        childIds: const ['mia', 'ben'],
        birthday: const Birthday(3, 2, 1980),
      ),
    );
    expect(json.keys, isNot(contains('childIds')));
    expect(json.keys, isNot(contains('birthday')));
    final contact = CareSheet.careContact(json);
    expect(
      (contact.id, contact.name, contact.phone),
      ('kita', 'Kita Sonnenschein', '030 987654'),
    );
  });

  test('a medication plan goes with what, when and how much only', () {
    final json = CareSheet.careMedicationJson(
      Medication(
        id: 'med',
        name: 'Salbutamol',
        personName: 'Mia',
        dose: '1 Hub',
        times: const ['08:00'],
        start: DateTime(2026, 11),
        stock: 12,
        careIds: const ['sarah', 'tom'],
        asNeeded: true,
      ),
    );
    expect(json.keys, isNot(contains('stock')));
    expect(json.keys, isNot(contains('careIds')));
    final m = CareSheet.careMedication(json);
    expect(
      (m.name, m.personName, m.dose, m.asNeeded),
      ('Salbutamol', 'Mia', '1 Hub', true),
    );
    expect(m.times, ['08:00']);
    expect(m.stock, isNull);
  });

  test('a sheet reads back as written', () {
    final sheet = roundTrip(
      CareSheet(
        scope: CareScope(
          from: from,
          until: until,
          childIds: const ['mia'],
          memberIds: const ['lena'],
          emergency: true,
        ),
        children: [
          CareChild(
            id: 'mia',
            name: 'Mia',
            color: 0xFFF2A541,
            birthDate: DateTime(2022, 4, 5),
            emergency: const EmergencyInfo(allergies: 'Erdnüsse'),
            doctor: const FamilyContact(id: 'doc', name: 'Dr. Kinderärztin'),
          ),
          const CareChild(id: 'lena', name: 'Lena'),
        ],
        appointments: [
          CareAppointment(
            eventId: 'e1',
            title: 'Kita abholen',
            start: DateTime(2026, 12, 4, 15),
            end: DateTime(2026, 12, 4, 15, 30),
            location: 'Kita Sonnenschein',
            who: const ['Ute'],
            mine: true,
          ),
          CareAppointment(
            eventId: 'e2',
            title: 'Laternenfest',
            start: DateTime(2026, 12, 5),
            end: DateTime(2026, 12, 6),
            allDay: true,
            bringer: 'Ute',
            picker: 'Tom',
          ),
        ],
        by: 'Sarah',
      ),
    );
    final mia = sheet.children.first;
    expect(mia.emergency?.allergies, 'Erdnüsse');
    expect(mia.doctor?.name, 'Dr. Kinderärztin');
    expect(mia.birthDate, DateTime(2022, 4, 5));
    expect(sheet.children.last.emergency, isNull);
    final pickUp = sheet.appointments.first;
    expect((pickUp.title, pickUp.mine), ('Kita abholen', true));
    expect(pickUp.who, ['Ute']);
    expect(pickUp.start.isAtSameMomentAs(DateTime(2026, 12, 4, 15)), isTrue);
    final fest = sheet.appointments.last;
    // An all-day appointment keeps its day wherever the device is.
    expect(
      (fest.allDay, fest.start, fest.bringer, fest.picker),
      (true, DateTime(2026, 12, 5), 'Ute', 'Tom'),
    );
    expect(sheet.by, 'Sarah');
  });

  test('a carer is a member with an end', () {
    final carer = FamilyMember.fromJson(
      FamilyMember(
        id: 'ute',
        username: 'ute',
        displayName: 'Ute',
        relation: 'Oma',
        role: MemberRole.guest,
        careUntil: until,
      ).toJson(),
    );
    expect(carer.isCarer, isTrue);
    expect(carer.careUntil, until);
    expect(carer.name, 'Oma Ute');
    const other = FamilyMember(id: 'tom', username: 'tom', displayName: 'Tom');
    expect(other.isCarer, isFalse);
    expect(other.toJson().keys, isNot(contains('careUntil')));
  });

  test('an item is shared as long as it is shown to no fewer people', () {
    final key = CareScope.audienceKey(Collections.contacts, 'kita');
    final scope = CareScope(
      from: from,
      until: until,
      childIds: const ['mia'],
      audiences: {
        key: null,
        CareScope.audienceKey(Collections.medications, 'med'): const [
          'sarah',
          'tom',
        ],
      },
    );
    const members = {'sarah', 'tom', 'oma'};
    bool shared(String key, List<String>? now, [Set<String> m = members]) =>
        scope.stillShared(key, now, members: m);
    expect(shared(key, null), isTrue);
    expect(shared(key, ['sarah']), isFalse, reason: 'was open');
    final med = CareScope.audienceKey(Collections.medications, 'med');
    expect(shared(med, ['tom', 'sarah', 'oma']), isTrue);
    expect(shared(med, ['sarah']), isFalse);
    expect(shared(med, null), isTrue);
    expect(shared('contacts/other', ['sarah']), isTrue);
    // Tom's account was deleted: he leaves every audience, which narrows
    // nothing.
    expect(shared(med, ['sarah'], {'sarah', 'oma'}), isTrue);
    // Kept with a new end, and over the wire to the server's own store.
    final back = CareScope.fromJson(
      (jsonDecode(jsonEncode(scope.withUntil(until).toJson())) as Map).cast(),
    );
    expect(back.audiences[key], isNull);
    expect(back.audiences.containsKey(key), isTrue);
    expect(back.audiences[med], ['sarah', 'tom']);
    // Who else sees what is not the carer's business.
    final sheet = CareSheet(scope: scope).toJson();
    expect((sheet['scope'] as Map).keys, isNot(contains('audiences')));
  });
}
