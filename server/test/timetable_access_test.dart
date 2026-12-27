import 'dart:convert';
import 'dart:io';

import 'package:famio_server/famio_server.dart';
import 'package:famio_shared/famio_shared.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

/// A timetable somebody enters for a child although there is one they do not
/// see: the entry disappears from their device, and the app learns it (#671).
void main() {
  late FamioServerApp app;
  late FamilyMember mama, papa;
  late Map<String, String> tokens;

  setUp(() {
    app = FamioServerApp.inMemory();
    mama = app.accounts.create(
      username: 'mama',
      displayName: 'Mama',
      isAdmin: true,
    );
    papa = app.accounts.create(username: 'papa', displayName: 'Papa');
    tokens = {
      for (final m in [mama, papa]) m.id: app.accounts.createSession(m.id),
    };
  });
  tearDown(() async {
    await app.close();
    Directory(app.dataDir).deleteSync(recursive: true);
  });

  Future<SyncResponse> sync(
    FamilyMember who, {
    List<SyncRecord> changes = const [],
    int since = 0,
  }) async {
    final response = await app.handler(
      Request(
        'POST',
        Uri.parse('http://famio.test/api/sync'),
        headers: {
          'authorization': 'Bearer ${tokens[who.id]}',
          'content-type': 'application/json',
        },
        body: jsonEncode(SyncRequest(since: since, changes: changes).toJson()),
      ),
    );
    expect(response.statusCode, 200);
    return SyncResponse.fromJson(
      (jsonDecode(await response.readAsString()) as Map).cast(),
    );
  }

  test('a timetable for a child that has one they do not see', () async {
    SyncRecord plan(String subject, List<String> seenBy, {int rev = 0}) =>
        SyncRecord(
          collection: Collections.timetables,
          id: 'c1',
          data: {
            ...const Timetable(
              childId: 'c1',
            ).withLesson(1, 0, subject).toData(),
            SyncRecord.visibilityKey: seenBy,
          },
          updatedAt: DateTime.now().millisecondsSinceEpoch,
          rev: rev,
        );
    await sync(
      mama,
      changes: [
        plan('Mathe', [mama.id]),
      ],
    );
    final r = await sync(
      papa,
      changes: [
        plan('Kunst', [mama.id, papa.id]),
      ],
    );
    expect(r.rejected.single.deleted, isTrue);
    expect(r.rejected.single.data, isEmpty, reason: 'only the key goes back');
    expect(r.refused.single.id, 'c1');
    expect(r.refused.single.code, 'not_allowed');
    final stored = app.records.get(Collections.timetables, 'c1')!;
    expect(Timetable.fromRecord(stored).lesson(1, 0)!.subject, 'Mathe');

    // Deleting it is no news: it is gone on the device as wanted.
    final deleted = await sync(
      papa,
      changes: [
        SyncRecord(
          collection: Collections.timetables,
          id: 'c1',
          data: const {},
          deleted: true,
          updatedAt: DateTime.now().millisecondsSinceEpoch,
        ),
      ],
    );
    expect(deleted.refused, isEmpty);
    expect(app.records.get(Collections.timetables, 'c1')!.deleted, isFalse);
  });
}
