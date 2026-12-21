import 'package:famio_client/famio_client.dart';
import 'package:test/test.dart';

/// What the engine keeps of parsed records is never stale (#602): the
/// store tells synchronously when a collection changed.
void main() {
  SyncRecord note(String id, String title) => SyncRecord(
    collection: Collections.notes,
    id: id,
    data: {'title': title},
    updatedAt: 1,
  );

  test('a collection version changes with every change, not otherwise', () {
    final store = LocalStore.open(':memory:');
    addTearDown(store.close);
    final seen = <int>{store.version(Collections.notes)};
    void changed() =>
        expect(seen.add(store.version(Collections.notes)), isTrue);

    store.put(note('a', 'A'), dirty: true);
    changed();
    final before = store.version(Collections.notes);
    store.markClean(Collections.notes, 'a');
    expect(store.version(Collections.notes), before);
    store.put(note('b', 'B'), dirty: false);
    changed();
    store.remove(Collections.notes, 'b');
    changed();
    final other = store.version(Collections.tasks);
    expect(
      () => store.transaction(() {
        store.put(note('a', 'Abgebrochen'), dirty: true);
        changed();
        throw StateError('abort');
      }),
      throwsStateError,
    );
    // Restored: neither the number from before nor the one during it.
    changed();
    expect(store.version(Collections.tasks), other);
    expect(store.get(Collections.notes, 'a')!.record.data['title'], 'A');
  });

  test('waiting changes in the order they were made', () {
    final store = LocalStore.open(':memory:');
    addTearDown(store.close);
    store.put(note('a', 'A'), dirty: true);
    store.put(
      const SyncRecord(
        collection: Collections.tasks,
        id: 't',
        data: {'title': 'T'},
        updatedAt: 1,
      ),
      dirty: true,
    );
    store.put(note('b', 'B'), dirty: false);
    store.put(note('c', 'C'), dirty: true);
    expect(store.dirty.map((l) => l.record.id), ['a', 't', 'c']);
    store.markClean(Collections.notes, 'a');
    expect(store.dirty.map((l) => l.record.id), ['t', 'c']);
    expect(
      () => store.transaction(() {
        store.markClean(Collections.notes, 'c');
        store.put(note('b', 'B2'), dirty: true);
        throw StateError('abort');
      }),
      throwsStateError,
    );
    expect(store.dirty.map((l) => l.record.id).toSet(), {'t', 'c'});
    store.remove(Collections.tasks, 't');
    expect(store.dirty.map((l) => l.record.id), ['c']);
  });

  test('parsed records are kept until their collection changes', () async {
    final engine = SyncEngine(
      store: LocalStore.open(':memory:'),
      api: FamioApiClient('localhost:1'),
      memberId: 'm1',
    );
    addTearDown(engine.dispose);
    var parses = 0;
    List<String> titles() => engine.parsed(Collections.notes, 'titles', (r) {
      parses++;
      return r.data['title'] as String;
    }, sort: (a, b) => a.compareTo(b));

    engine.put(Collections.notes, 'b', {'title': 'B'});
    engine.put(Collections.notes, 'a', {'title': 'A'});
    expect(titles(), ['A', 'B']);
    expect(parses, 2);
    expect(identical(titles(), titles()), isTrue);
    expect(() => titles().add('C'), throwsUnsupportedError);
    expect(parses, 2);

    engine.put(Collections.tasks, 't', {'title': 'T'});
    titles();
    expect(parses, 2);

    engine.put(Collections.notes, 'c', {'title': 'C'});
    expect(titles(), ['A', 'B', 'C']);
    engine.delete(Collections.notes, 'a');
    expect(titles(), ['B', 'C']);
    expect(engine.records(Collections.notes).map((r) => r.id), ['b', 'c']);

    // Read inside a transaction that fails: gone with it.
    expect(
      () => engine.store.transaction(() {
        engine.store.put(
          const SyncRecord(
            collection: Collections.notes,
            id: 'x',
            data: {'title': 'X'},
            updatedAt: 1,
          ),
          dirty: false,
        );
        expect(titles(), ['B', 'C', 'X']);
        throw StateError('abort');
      }),
      throwsStateError,
    );
    expect(titles(), ['B', 'C']);

    // What a full download no longer brings goes (as in the sync).
    engine.store.transaction(() => engine.store.remove(Collections.notes, 'c'));
    expect(titles(), ['B']);
  });

  test('a change parses only the changed records again (#663)', () {
    final engine = SyncEngine(
      store: LocalStore.open(':memory:'),
      api: FamioApiClient('localhost:1'),
      memberId: 'm1',
    );
    addTearDown(engine.dispose);
    final parses = <String>[];
    // Objects, to tell a kept one from a new one.
    List<List<Object?>> read([String key = 'notes']) =>
        engine.parsed(Collections.notes, key, (r) {
          parses.add('$key ${r.id}');
          return [r.id, r.data['title']];
        });
    void write(String id, String title) =>
        engine.store.put(note(id, title), dirty: false);

    for (final id in ['a', 'b', 'c']) {
      write(id, id.toUpperCase());
    }
    final first = read();
    expect(parses, ['notes a', 'notes b', 'notes c']);
    parses.clear();

    write('b', 'B2');
    write('d', 'D');
    final second = read();
    expect(parses, ['notes b', 'notes d']);
    expect(second, [
      ['a', 'A'],
      ['b', 'B2'],
      ['c', 'C'],
      ['d', 'D'],
    ]);
    expect(identical(second[0], first[0]), isTrue);
    parses.clear();

    // Another parser makes its own objects.
    expect(read('other'), hasLength(4));
    expect(parses, ['other a', 'other b', 'other c', 'other d']);
    parses.clear();

    // Taken back: the version from before, not the one of the failed write.
    expect(
      () => engine.store.transaction(() {
        write('a', 'Abgebrochen');
        expect(read().first, ['a', 'Abgebrochen']);
        throw StateError('abort');
      }),
      throwsStateError,
    );
    expect(read(), second);
    // Gone and back with the same contents: a new record.
    engine.store.remove(Collections.notes, 'c');
    expect(read(), hasLength(3));
    write('c', 'C');
    parses.clear();
    expect(read().map((n) => n.first), ['a', 'b', 'd', 'c']);
    expect(parses, ['notes c']);
  });

  test("another family zone reads everything anew (#663)", () {
    final engine = SyncEngine(
      store: LocalStore.open(':memory:'),
      api: FamioApiClient('localhost:1'),
      memberId: 'm1',
    );
    addTearDown(engine.dispose);
    var parses = 0;
    List<String> read() => engine.parsed(Collections.notes, 'notes', (r) {
      parses++;
      return '${r.id} in ${engine.familyTimeZone}';
    });
    engine.store.put(note('a', 'A'), dirty: false);
    expect(read(), ['a in null']);
    engine.store.setMeta('familyTimeZone', 'Europe/Berlin');
    engine.store.put(note('b', 'B'), dirty: false);
    expect(read(), ['a in Europe/Berlin', 'b in Europe/Berlin']);
    expect(parses, 3);
  });
}
