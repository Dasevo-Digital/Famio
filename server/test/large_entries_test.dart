import 'dart:io';

import 'package:famio_server/famio_server.dart';
import 'package:famio_server/src/api_exception.dart';
import 'package:famio_shared/famio_shared.dart';
import 'package:test/test.dart';

/// A too large entry, or a deletion with a copy the server cannot keep,
/// refused the whole sync: nothing else arrived any more (#426).
void main() {
  late FamioServerApp app;
  late FamilyMember mama;
  setUp(() {
    app = FamioServerApp.inMemory();
    mama = app.accounts.create(username: 'mama', displayName: 'Mama');
  });
  tearDown(() async {
    await app.close();
    Directory(app.dataDir).deleteSync(recursive: true);
  });

  final huge = 'x' * (SyncRecord.maxDataBytes + 1);
  SyncRecord note(String id, String text, {int at = 1}) => SyncRecord(
    collection: Collections.notes,
    id: id,
    data: {'title': id, 'text': text},
    updatedAt: at,
  );

  test('only the too large entry waits, the rest is stored', () {
    final answer = app.records.sync(
      SyncRequest(
        since: 0,
        changes: [note('small', 'kurz'), note('big', huge), note('also', '')],
        deferInvalidFiles: true,
      ),
      mama.id,
    );
    expect(app.records.get(Collections.notes, 'small'), isNotNull);
    expect(app.records.get(Collections.notes, 'also'), isNotNull);
    expect(app.records.get(Collections.notes, 'big'), isNull);
    expect(answer.blocked.single.id, 'big');
    expect(answer.blocked.single.code, 'too_large');
    expect(answer.blocked.single.updatedAt, 1);
    expect(answer.changes.map((r) => r.id), containsAll(['small', 'also']));
  });

  test('an app that does not understand it still gets the error', () {
    expect(
      () => app.records.sync(
        SyncRequest(since: 0, changes: [note('small', ''), note('big', huge)]),
        mama.id,
      ),
      throwsA(isA<ApiException>().having((e) => e.code, 'code', 'too_large')),
    );
    expect(app.records.get(Collections.notes, 'small'), isNull);
  });

  test('a deletion with a copy too large still deletes', () {
    app.records.writeAs(mama.id, [note('n', 'stored')]);
    final stored = app.records.get(Collections.notes, 'n')!;
    // As an app up to 2.0.67 sent it.
    app.records.sync(
      SyncRequest(
        since: 0,
        changes: [
          stored.copyWith(
            deleted: true,
            updatedAt: 2,
            data: {
              'deletionSnapshot': {'title': 'n', 'text': huge},
            },
          ),
        ],
      ),
      mama.id,
    );
    expect(app.records.get(Collections.notes, 'n')!.deleted, isTrue);
    // The bin keeps the version the server had.
    expect(app.records.trashFor(mama.id).$1.single.title, 'n');
  });

  test('a deletion with an invalid copy still deletes', () {
    app.records.writeAs(mama.id, [note('n', 'stored')]);
    final stored = app.records.get(Collections.notes, 'n')!;
    app.records.sync(
      SyncRequest(
        since: 0,
        changes: [
          stored.copyWith(
            deleted: true,
            updatedAt: 2,
            data: {
              'deletionSnapshot': {'title': 42},
            },
          ),
          note('other', 'kommt an', at: 3),
        ],
        deferInvalidFiles: true,
      ),
      mama.id,
    );
    expect(app.records.get(Collections.notes, 'n')!.deleted, isTrue);
    expect(app.records.get(Collections.notes, 'other'), isNotNull);
    expect(app.records.trashFor(mama.id).$1.single.title, 'n');
  });

  test('a deletion never sent before goes without its copy', () {
    app.records.sync(
      SyncRequest(
        since: 0,
        changes: [
          SyncRecord(
            collection: Collections.notes,
            id: 'draft',
            data: {
              'deletionSnapshot': {'title': 'draft', 'text': huge},
            },
            deleted: true,
            updatedAt: 1,
          ),
        ],
      ),
      mama.id,
    );
    expect(app.records.get(Collections.notes, 'draft')!.deleted, isTrue);
    expect(app.records.trashFor(mama.id).$1, isEmpty);
  });
}
