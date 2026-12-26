import 'dart:convert';
import 'dart:io';

import 'package:famio_server/famio_server.dart';
import 'package:famio_shared/famio_shared.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

/// Apps before the timetable area do not know teachers and changed days:
/// saving a lesson there must not lose them (#669).
void main() {
  late FamioServerApp app;
  late FamilyMember mama;
  late String token;

  setUp(() {
    app = FamioServerApp.inMemory();
    mama = app.accounts.create(
      username: 'mama',
      displayName: 'Mama',
      isAdmin: true,
    );
    token = app.accounts.createSession(mama.id);
  });
  tearDown(() async {
    await app.close();
    Directory(app.dataDir).deleteSync(recursive: true);
  });

  Future<Response> call(String method, String path, Object body) async =>
      await app.handler(
        Request(
          method,
          Uri.parse('http://famio.test/$path'),
          headers: {
            'authorization': 'Bearer $token',
            'content-type': 'application/json',
          },
          body: jsonEncode(body),
        ),
      );

  var at = 1000;
  Future<Map<String, Object?>> save(Map<String, Object?> data) async {
    final response = await call(
      'POST',
      'api/sync',
      SyncRequest(
        since: 0,
        changes: [
          SyncRecord(
            collection: Collections.timetables,
            id: 'c1',
            data: data,
            updatedAt: at += 1000,
          ),
        ],
      ).toJson(),
    );
    expect(response.statusCode, 200, reason: await response.readAsString());
    return app.records.get(Collections.timetables, 'c1')!.data;
  }

  final table = Timetable(childId: 'c1')
      .withLesson(1, 0, 'Mathe')
      .withTeacher('Mathe', 'Frau A')
      .withChange(const LessonChange(date: '2027-01-11', period: 0));

  test('an older app keeps teachers and changed days', () async {
    await save(table.toData());
    final older = {...table.withLesson(1, 1, 'Deutsch').toData()}
      ..remove('teachers')
      ..remove('changes');
    final stored = Timetable.fromRecord(
      SyncRecord(
        collection: Collections.timetables,
        id: 'c1',
        data: await save(older),
        updatedAt: 1,
      ),
    );
    expect(stored.lesson(1, 1)!.subject, 'Deutsch');
    expect(stored.teachers, {'Mathe': 'Frau A'});
    expect(stored.changes.single.date, '2027-01-11');
  });

  test('what is sent empty is gone', () async {
    await save(table.toData());
    final stored = await save(table.cleared().toData());
    expect(stored['teachers'], isEmpty);
    expect(stored['changes'], isEmpty);
  });

  test('the family can switch the area off', () async {
    final response = await call('PATCH', 'api/admin/settings', {
      'hiddenModules': ['timetable'],
    });
    expect(response.statusCode, 200);
    expect(app.settings.effective.hiddenModules, ['timetable']);
  });
}
