import 'package:famio/src/data/family_extras.dart';
import 'package:famio_client/famio_client.dart';
import 'package:flutter_test/flutter_test.dart';

const _members =
    '[{"id":"m1","username":"mama","displayName":"Mama","isAdmin":true},'
    '{"id":"m2","username":"papa","displayName":"Papa"},'
    '{"id":"m3","username":"oma","displayName":"Oma"}]';

/// The medication editor saves what was changed in it onto the plan as it
/// is now (#483). Who cares for a plan and who sees it are one choice: after
/// the merge, plan and intakes must reach the same people.
void main() {
  late SyncEngine engine;

  setUp(() {
    engine = SyncEngine(
      store: LocalStore.open(':memory:')..setMeta('members', _members),
      api: FamioApiClient('localhost:1'),
      memberId: 'm1',
    );
  });

  tearDown(() => engine.dispose());

  Set<String>? audience(String collection, String id) =>
      engine.record(collection, id)!.visibleTo?.toSet();

  /// Stores [data] as the other device's change arrives by sync.
  void fromOtherDevice(String id, Map<String, Object?> data) => engine.put(
    Collections.medications,
    id,
    {...engine.record(Collections.medications, id)!.data, ...data},
  );

  void intake(String id, String medicationId, List<String>? visibleTo) =>
      engine.put(Collections.medicationIntakes, id, {
        'medicationId': medicationId,
        'at': DateTime(2026, 11, 1, 8).toUtc().toIso8601String(),
        'byId': 'm1',
        'skipped': false,
        SyncRecord.visibilityKey: visibleTo,
      });

  test('a plan without carers: chosen there, renamed here', () {
    // A plan from before carers (2.0.34): nobody chosen, no audience.
    engine.put(Collections.medications, 'med', {
      'name': 'Ibuprofen',
      'start': '2026-01-01',
      'careIds': <String>[],
      SyncRecord.visibilityKey: null,
    });
    intake('i1', 'med', null);
    final opened = engine.medication('med')!;
    // Meanwhile another device chooses papa.
    fromOtherDevice('med', {
      'careIds': ['m2'],
      SyncRecord.visibilityKey: ['m2'],
    });
    // Here: renamed; the editor keeps the author as carer, as nobody was
    // chosen when it opened.
    engine.saveMedication(
      Medication(
        id: 'med',
        name: 'Ibuprofen 400',
        start: DateTime(2026),
        careIds: const ['m1'],
      ),
      opened: opened,
    );
    final plan = engine.medication('med')!;
    expect(plan.name, 'Ibuprofen 400');
    expect(plan.careIds.toSet(), {'m1', 'm2'});
    // Papa gets the plan, not only its intakes.
    expect(audience(Collections.medications, 'med'), {'m1', 'm2'});
    expect(audience(Collections.medicationIntakes, 'i1'), {'m1', 'm2'});
  });

  test('carers changed there, dose changed here', () {
    engine.saveMedication(
      Medication(
        id: 'med',
        name: 'Vitamin D',
        start: DateTime(2026),
        careIds: const ['m1'],
      ),
    );
    intake('i1', 'med', ['m1']);
    final opened = engine.medication('med')!;
    fromOtherDevice('med', {
      'careIds': ['m1', 'm3'],
      SyncRecord.visibilityKey: ['m1', 'm3'],
    });
    engine.saveMedication(
      Medication(
        id: 'med',
        name: 'Vitamin D',
        dose: '1 Tablette',
        start: DateTime(2026),
        careIds: const ['m1'],
      ),
      opened: opened,
    );
    final plan = engine.medication('med')!;
    expect(plan.dose, '1 Tablette');
    expect(plan.careIds.toSet(), {'m1', 'm3'});
    expect(audience(Collections.medications, 'med'), {'m1', 'm3'});
    expect(audience(Collections.medicationIntakes, 'i1'), {'m1', 'm3'});
  });

  test('carers removed there, papa added here', () {
    engine.saveMedication(
      Medication(
        id: 'med',
        name: 'Salbe',
        start: DateTime(2026),
        careIds: const ['m1', 'm3'],
      ),
    );
    intake('i1', 'med', ['m1', 'm3']);
    final opened = engine.medication('med')!;
    // There: oma no longer.
    fromOtherDevice('med', {
      'careIds': ['m1'],
      SyncRecord.visibilityKey: ['m1'],
    });
    // Here: papa too.
    engine.saveMedication(
      Medication(
        id: 'med',
        name: 'Salbe',
        start: DateTime(2026),
        careIds: const ['m1', 'm3', 'm2'],
      ),
      opened: opened,
    );
    final plan = engine.medication('med')!;
    expect(plan.careIds.toSet(), {'m1', 'm2'});
    expect(audience(Collections.medications, 'med'), {'m1', 'm2'});
    expect(audience(Collections.medicationIntakes, 'i1'), {'m1', 'm2'});
  });
}
