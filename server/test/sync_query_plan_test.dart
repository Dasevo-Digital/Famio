import 'dart:io';

import 'package:famio_server/famio_server.dart';
import 'package:famio_shared/famio_shared.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

/// How SQLite reads a sync page and the clean-ups (#603). A guest's full
/// sync sorted everything after the revision on every page (50,000
/// entries: 1.2 s of queries instead of 66 ms), a child's sorted all its
/// revocations, and each write and clean-up went through all revocations.
void main() {
  late FamioServerApp app;
  late Database db;
  setUp(() {
    app = FamioServerApp.inMemory();
    db = app.db;
  });
  tearDown(() async {
    await app.close();
    Directory(app.dataDir).deleteSync(recursive: true);
  });

  List<String> plan(String sql, List<Object?> args) => [
    for (final row in db.select('EXPLAIN QUERY PLAN $sql', args))
      row['detail'] as String,
  ];

  for (final role in MemberRole.values) {
    test('a sync page of a ${role.name} is read in the order of revisions', () {
      final steps = plan(RecordStore.pullQuery(role), [0, 'm', 501]);
      // Both parts come from an index on the revision, nothing is sorted
      // but the two rows of one revision.
      expect(steps, contains(matches(r'SEARCH records USING .*\(rev>\?\)')));
      expect(
        steps,
        contains(
          matches(
            r'SEARCH revocations USING INDEX revocations_member_rev '
            r'\(member_id=\? AND rev>\?\)',
          ),
        ),
      );
      expect(steps, isNot(contains('USE TEMP B-TREE FOR ORDER BY')));
    });
  }

  test('writes and clean-ups find their rows by index', () {
    for (final (sql, index) in [
      ('DELETE FROM revocations WHERE collection = ? AND id = ?', 'record'),
      ('DELETE FROM revocations WHERE rev <= ?', 'rev'),
    ]) {
      expect(
        plan(sql, List.filled('?'.allMatches(sql).length, 1)),
        contains(
          startsWith('SEARCH revocations USING INDEX revocations_$index'),
        ),
        reason: sql,
      );
    }
    expect(
      plan('DELETE FROM location_points WHERE at < ?', [1]),
      contains(contains('location_points_at')),
    );
  });

  test('no second index on the revision', () {
    final indexes = [
      for (final row in db.select(
        "SELECT name FROM sqlite_master WHERE type = 'index'"
        " AND tbl_name = 'records'",
      ))
        row['name'] as String,
    ];
    expect(indexes, isNot(contains('records_rev')));
  });

  test('a guest still gets everything of a full sync', () {
    final mama = app.accounts.create(username: 'mama', displayName: 'Mama');
    final oma = app.accounts.create(
      username: 'oma',
      displayName: 'Oma',
      role: MemberRole.guest,
    );
    app.records.sync(
      SyncRequest(
        since: 0,
        changes: [
          for (var i = 0; i < 1200; i++)
            SyncRecord(
              collection: i.isEven ? Collections.notes : Collections.loans,
              id: 'r$i',
              data: {'title': 'n$i', 'item': 'c$i', 'person': 'p'},
              updatedAt: 1,
            ),
        ],
      ),
      mama.id,
    );
    var since = 0;
    final seen = <String>{};
    for (var page = 0; page < 10; page++) {
      final answer = app.records.sync(SyncRequest(since: since), oma.id);
      seen.addAll(answer.changes.map((r) => r.id));
      since = answer.rev;
      if (!answer.hasMore) break;
    }
    // Notes reach guests, loans do not.
    expect(seen, hasLength(600));
    expect(seen.every((id) => int.parse(id.substring(1)).isEven), isTrue);
  });
}
