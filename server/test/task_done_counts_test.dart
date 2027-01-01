import 'dart:convert';
import 'dart:io';

import 'package:famio_server/famio_server.dart';
import 'package:famio_shared/famio_shared.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';
import 'package:timezone/timezone.dart' as tz;

/// How often a repeating task was ticked off, for the year in review (#735):
/// apps that know the number send it, the server counts for all others, and
/// two people ticking at the same time make neither a conflict nor a mess.
void main() {
  late FamioServerApp app;
  late FamilyMember mama, papa, oma, wall, ha;
  late Map<String, String> tokens;
  var clock = DateTime.now().millisecondsSinceEpoch - 100000;

  setUp(() {
    app = FamioServerApp.inMemory();
    FamilyMember add(String name, [MemberRole role = MemberRole.adult]) =>
        app.accounts.create(username: name, displayName: name, role: role);
    mama = add('mama');
    papa = add('papa');
    oma = add('oma', MemberRole.guest);
    wall = add('wand', MemberRole.service);
    ha = add('haus', MemberRole.service);
    app.accounts.update(wall.id, serviceAccess: ServiceAccess.everyday);
    tokens = {
      for (final m in [mama, papa, oma, wall, ha])
        m.id: app.accounts.createSession(m.id),
    };
  });
  tearDown(() async {
    await app.close();
    Directory(app.dataDir).deleteSync(recursive: true);
  });

  Future<SyncResponse> send(
    FamilyMember who,
    Map<String, Object?> data, {
    int? rev,
    int? at,
    bool fromApp = true,
    String? token,
  }) async {
    final r = await app.handler(
      Request(
        'POST',
        Uri.parse('http://famio.test/api/sync'),
        headers: {
          'authorization': 'Bearer ${token ?? tokens[who.id]}',
          'content-type': 'application/json',
        },
        body: jsonEncode(
          SyncRequest(
            since: 0,
            resettable: fromApp,
            changes: [
              SyncRecord(
                collection: Collections.tasks,
                id: 't',
                data: data,
                updatedAt: at ?? (clock += 1000),
                rev: rev ?? app.records.get(Collections.tasks, 't')?.rev ?? 0,
              ),
            ],
          ).toJson(),
        ),
      ),
    );
    expect(r.statusCode, 200);
    return SyncResponse.fromJson(
      (jsonDecode(await r.readAsString()) as Map).cast(),
    );
  }

  SyncRecord stored() => app.records.get(Collections.tasks, 't')!;
  Task task() => Task.fromRecord(stored());
  final year = DateTime.now().year;
  // All of them: around New Year the family's year can be another one.
  int count() => task().doneCounts.values.fold(0, (a, b) => a + b);

  List<SyncRecord> conflicts() => app.records.all(Collections.conflicts);

  DateTime today() {
    final now = tz.TZDateTime.now(app.location);
    return DateTime(now.year, now.month, now.day);
  }

  /// A daily task due today, as [known] apps write it.
  Map<String, Object?> daily({int counted = 0}) => Task(
    id: 't',
    title: 'Spülmaschine',
    assigneeIds: [oma.id],
    due: today(),
    repeat: TaskRepeat.daily,
    doneCounts: {if (counted > 0) year: counted},
  ).toData();

  /// What an app before 2.0.81 sends: it does not know the number.
  Map<String, Object?> older(Map<String, Object?> data) =>
      {...data}..remove(Task.doneCountsKey);

  /// [times] ticks on the task as stored now.
  Map<String, Object?> ticked([int times = 1]) {
    var t = task();
    for (var i = 0; i < times; i++) {
      t = t.completed(today: today());
    }
    return t.toData();
  }

  test('an app that counts itself: ticked off, and taken back', () async {
    await send(mama, daily());
    final before = task();
    await send(mama, ticked());
    expect(count(), 1);
    await send(mama, ticked());
    expect(count(), 2);
    await send(mama, before.copyWith(doneCounts: {year: 1}).toData());
    expect(count(), 1);
  });

  test('an older app: its ticks count, also taken back, and what else it '
      'changes keeps the number', () async {
    await send(mama, daily(counted: 3));
    final before = older(stored().data);
    await send(papa, older(ticked()));
    expect(count(), 4);
    await send(papa, before);
    expect(task().due, today());
    expect(count(), 3);
    await send(papa, {...before, 'title': 'Spüler', 'notes': 'Salz'});
    expect(task().title, 'Spüler');
    expect(count(), 3);
    // Neither is another day it is set to a tick.
    await send(papa, {
      ...before,
      'repeat': 'weekly',
      'due': DateTime(
        today().year,
        today().month,
        today().day + 3,
      ).toIso8601String(),
    });
    expect(count(), 3);
  });

  test(
    'a task from before the number: counted from the first tick on',
    () async {
      await send(mama, older(daily()));
      expect(stored().data.containsKey(Task.doneCountsKey), isFalse);
      await send(papa, older(ticked()));
      expect(count(), 1);
    },
  );

  for (final knows in [true, false]) {
    test('a guest and the wall display with ${knows ? 'this' : 'an older'} '
        'app: one each, and nothing was left out', () async {
      await send(mama, daily(counted: 3));
      for (final who in [oma, wall]) {
        final data = ticked();
        final r = await send(who, knows ? data : older(data));
        expect(r.refused, isEmpty);
      }
      expect(count(), 5);
      // Only ticking off counts, whatever they send.
      await send(oma, {
        ...stored().data,
        Task.doneCountsKey: {'$year': 90},
      });
      expect(count(), 5);
    });
  }

  test('reported as done (Home Assistant): once', () async {
    await send(mama, daily());
    await send(ha, {...stored().data, 'done': true}, rev: 0, fromApp: false);
    expect(task().done, isFalse);
    expect(task().due!.isAfter(today()), isTrue);
    expect(count(), 1);
    await send(
      wall,
      {...older(stored().data), 'done': true},
      rev: 0,
      fromApp: false,
    );
    expect(count(), 2);
  });

  group('two people who have not seen each other', () {
    test('ticked off the same day: once, and no conflict', () async {
      await send(mama, daily(counted: 3));
      final base = stored().rev;
      final data = ticked();
      await send(mama, data, rev: base);
      await send(papa, data, rev: base);
      expect(count(), 4);
      expect(conflicts(), isEmpty);
      // With an older app too.
      final next = ticked();
      final seen = stored().rev;
      await send(mama, older(next), rev: seen);
      await send(papa, older(next), rev: seen);
      expect(count(), 5);
      expect(conflicts(), isEmpty);
    });

    test('the numbers alone are no conflict', () async {
      await send(mama, daily(counted: 3));
      final base = stored().rev;
      await send(mama, daily(counted: 5), rev: base);
      await send(papa, daily(counted: 4), rev: base);
      expect(conflicts(), isEmpty);
      expect(count(), 5);
    });

    test('the same person on two devices loses none that is stored', () async {
      await send(mama, daily(counted: 3));
      final base = stored().rev;
      final first = ticked();
      await send(mama, ticked(2), rev: base);
      expect(count(), 5);
      await send(
        mama,
        first,
        rev: base,
        token: app.accounts.createSession(mama.id),
      );
      expect(count(), 5);
    });

    test('taken back at once counts, before the answer was there', () async {
      await send(mama, daily(counted: 3));
      final base = stored().rev;
      final before = stored().data;
      await send(mama, ticked(), rev: base);
      await send(mama, before, rev: base);
      expect(count(), 3);
    });
  });

  test(
    'deleted by an older app and brought back: the number is there',
    () async {
      await send(mama, daily(counted: 3));
      final r = await app.handler(
        Request(
          'POST',
          Uri.parse('http://famio.test/api/sync'),
          headers: {
            'authorization': 'Bearer ${tokens[mama.id]}',
            'content-type': 'application/json',
          },
          body: jsonEncode(
            SyncRequest(
              since: 0,
              changes: [
                SyncRecord(
                  collection: Collections.tasks,
                  id: 't',
                  data: {'deletionSnapshot': older(stored().data)},
                  deleted: true,
                  updatedAt: clock += 1000,
                  rev: stored().rev,
                ),
              ],
            ).toJson(),
          ),
        ),
      );
      expect(r.statusCode, 200);
      expect(stored().deleted, isTrue);
      await send(mama, older(daily()));
      expect(count(), 3);
    },
  );
}
