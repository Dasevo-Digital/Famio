import 'package:famio/src/data/family_data.dart';
import 'package:famio_client/famio_client.dart';
import 'package:flutter_test/flutter_test.dart';

/// Child development, check-ups and vaccinations are health data: the
/// records carry the guardians as audience, which the server enforces.
void main() {
  SyncEngine engineFor(String memberId, [LocalStore? store]) => SyncEngine(
    store: store ?? LocalStore.open(':memory:'),
    api: FamioApiClient('localhost:1'),
    memberId: memberId,
  );

  List<String>? audienceOf(SyncEngine e, String collection, String id) =>
      e.record(collection, id)?.visibleTo;

  Child mia(List<String> guardians) => Child(
    id: 'c1',
    name: 'Mia',
    birthDate: DateTime(2025, 3, 1),
    guardianIds: guardians,
  );

  final vaccination = ChildEntry(
    id: 'e1',
    childId: 'c1',
    kind: ChildEntryKind.vaccination,
    date: DateTime(2025, 5, 1),
    refId: 'six_1',
  );

  test('child and entries are visible to guardians only', () {
    final engine = engineFor('mama');
    engine.saveChild(mia(['mama', 'papa']));
    engine.saveChildEntry(vaccination);
    expect(audienceOf(engine, Collections.children, 'c1'), ['mama', 'papa']);
    expect(audienceOf(engine, Collections.childEntries, 'e1'), [
      'mama',
      'papa',
    ]);
  });

  test('changing guardians moves all entries along', () {
    final engine = engineFor('mama');
    engine.saveChild(mia(['mama', 'papa']));
    engine.saveChildEntry(vaccination);
    engine.saveChild(mia(['mama']));
    expect(audienceOf(engine, Collections.childEntries, 'e1'), ['mama']);
  });

  test('without guardians the whole family sees the child', () {
    final engine = engineFor('mama');
    engine.saveChild(mia([]));
    engine.saveChildEntry(vaccination);
    expect(audienceOf(engine, Collections.children, 'c1'), isNull);
    expect(audienceOf(engine, Collections.childEntries, 'e1'), isNull);
  });

  test('older records are upgraded by a guardian, not by others', () {
    // Records as written by version 0.4: no audience.
    SyncEngine legacy(String member) {
      final e = engineFor(member);
      e.put(Collections.children, 'c1', mia(['mama']).toData());
      e.put(Collections.childEntries, 'e1', vaccination.toData());
      return e;
    }

    final lena = legacy('lena')..applyChildVisibility();
    expect(audienceOf(lena, Collections.children, 'c1'), isNull);

    final mama = legacy('mama')..applyChildVisibility();
    expect(audienceOf(mama, Collections.children, 'c1'), ['mama']);
    expect(audienceOf(mama, Collections.childEntries, 'e1'), ['mama']);
  });

  group('saving a child leaves its entries alone (#424)', () {
    const both = ['mama', 'papa'];

    /// A diaper entered by lena, a dose by papa (with something a newer app
    /// keeps there) and a timetable, all sent.
    SyncEngine stored(String member, {List<String>? seenBy = both}) {
      final store = LocalStore.open(':memory:');
      void add(
        String collection,
        String id,
        Map<String, Object?> data,
        String by,
      ) => store.put(
        SyncRecord(
          collection: collection,
          id: id,
          data: {...data, SyncRecord.visibilityKey: ?seenBy},
          updatedAt: 1000,
          updatedBy: by,
          rev: 1,
        ),
        dirty: false,
      );
      add(Collections.children, 'c1', mia(both).toData(), 'mama');
      add(Collections.childEntries, 'e1', {
        ...vaccination.toData(),
        'fromNewerApp': 1,
      }, 'papa');
      add(
        Collections.childLogs,
        'l1',
        ChildLog(
          id: 'l1',
          childId: 'c1',
          kind: LogKind.diaper,
          start: DateTime(2025, 6, 1, 9),
        ).toData(),
        'lena',
      );
      add(
        Collections.timetables,
        'c1',
        const Timetable(childId: 'c1').toData(),
        'papa',
      );
      return engineFor(member, store);
    }

    Set<String> unsent(SyncEngine e) => {
      for (final d in e.store.dirty) '${d.record.collection}/${d.record.id}',
    };

    test('a new name sends the child, nothing else', () {
      final engine = stored('mama')..saveChild(mia(both));
      expect(unsent(engine), {'children/c1'});
      // Who entered it may still change it (the server goes by that).
      expect(engine.record(Collections.childLogs, 'l1')!.updatedBy, 'lena');
    });

    test('another guardian: only who sees it changes', () {
      final engine = stored('mama')..saveChild(mia(['mama', 'papa', 'oma']));
      expect(unsent(engine), {
        'children/c1',
        'child_entries/e1',
        'child_logs/l1',
        'timetables/c1',
      });
      final entry = engine.record(Collections.childEntries, 'e1')!;
      expect(entry.visibleTo, ['mama', 'papa', 'oma']);
      expect(entry.data['fromNewerApp'], 1);
      expect({...entry.data}..remove(SyncRecord.visibilityKey), {
        ...vaccination.toData(),
        'fromNewerApp': 1,
      });
    });

    test('one guardian less, and the whole family', () {
      final less = stored('mama')..saveChild(mia(['mama']));
      expect(audienceOf(less, Collections.childLogs, 'l1'), ['mama']);
      final all = stored('mama')..saveChild(mia([]));
      expect(audienceOf(all, Collections.childLogs, 'l1'), isNull);
      expect(audienceOf(all, Collections.timetables, 'c1'), isNull);
    });

    test(
      'who leaves the guardians and stays as writer writes nothing anew',
      () {
        // The server adds whoever writes to those who see it: the entries
        // would come back as they are, every time.
        final engine = stored('mama')..saveChild(mia(['papa']));
        expect(unsent(engine), {'children/c1'});
        // The remaining guardian takes them out.
        final papa = stored('papa');
        papa.store.put(
          papa
              .record(Collections.children, 'c1')!
              .copyWith(data: mia(['papa']).toData()),
          dirty: false,
        );
        papa.applyChildVisibility();
        expect(audienceOf(papa, Collections.children, 'c1'), ['papa']);
        expect(audienceOf(papa, Collections.childEntries, 'e1'), ['papa']);
        expect(audienceOf(papa, Collections.childLogs, 'l1'), ['papa']);
      },
    );

    test('one entry from before: the others and the child stay', () {
      final engine = stored('mama');
      engine.store.put(
        engine
            .record(Collections.childEntries, 'e1')!
            .copyWith(data: vaccination.toData()),
        dirty: false,
      );
      // The child as the server has it, seen by its guardians.
      engine.applyChildVisibility();
      expect(unsent(engine), {'child_entries/e1'});
      expect(audienceOf(engine, Collections.childEntries, 'e1'), both);
    });
  });
}
