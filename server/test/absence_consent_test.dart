import 'dart:convert';
import 'dart:io';

import 'package:famio_server/famio_server.dart';
import 'package:famio_shared/famio_shared.dart';
import 'package:test/test.dart';
import 'package:timezone/timezone.dart' as tz;

/// What the substitute of an absent member gets to see, and who decides it
/// (#715).
void main() {
  late FamioServerApp app;
  late FamilyMember mama, papa, kid, oma, ha;
  late int clock;

  FamilyMember create(String name, {MemberRole role = MemberRole.adult}) => app
      .accounts
      .create(username: name.toLowerCase(), displayName: name, role: role);

  setUp(() {
    app = FamioServerApp.inMemory();
    mama = create('Mama');
    papa = create('Papa');
    kid = create('Mia', role: MemberRole.child);
    oma = create('Oma', role: MemberRole.guest);
    ha = create('HA', role: MemberRole.service);
    clock = DateTime.now().millisecondsSinceEpoch - 100000;
  });
  tearDown(() async {
    await app.close();
    Directory(app.dataDir).deleteSync(recursive: true);
  });

  SyncResponse write(
    FamilyMember who,
    String collection,
    String id,
    Map<String, Object?> data, {
    bool deleted = false,
    int rev = 0,
  }) => app.records.sync(
    SyncRequest(
      since: app.records.currentRev,
      changes: [
        SyncRecord(
          collection: collection,
          id: id,
          data: data,
          deleted: deleted,
          updatedAt: clock += 1000,
          rev: rev,
        ),
      ],
    ),
    who.id,
  );

  String day(int offset) => DateTime.now()
      .toUtc()
      .add(Duration(days: offset))
      .toIso8601String()
      .substring(0, 10);

  Map<String, Object?> away(
    FamilyMember who,
    FamilyMember substitute, {
    bool? agreed,
    int to = 3,
  }) => {
    'memberId': who.id,
    'from': day(-3),
    'to': day(to),
    'substituteId': substitute.id,
    'shareRestricted': ?agreed,
  };

  void task(String id, List<FamilyMember>? audience) => write(
    mama,
    Collections.tasks,
    id,
    Task(
      id: id,
      title: id,
      assigneeIds: [mama.id],
      visibleTo: audience == null ? null : [for (final m in audience) m.id],
    ).toData(),
  );

  Set<String> sees(FamilyMember who) => {
    for (final r
        in app.records
            .sync(const SyncRequest(since: 0, changes: []), who.id)
            .changes)
      if (r.collection == Collections.tasks && !r.deleted) r.id,
  };

  List<Map<String, Object?>> notices(FamilyMember who) => [
    for (final row in app.db.select(
      'SELECT title, body, target FROM notices WHERE member_id = ? ORDER BY id',
      [who.id],
    ))
      {...row},
  ];

  void tasks() {
    task('own', [mama]);
    task('two', [mama, kid]);
    task('family', null);
  }

  test('entered by somebody else, a substitute sees nothing more', () {
    tasks();
    for (final substitute in [papa, oma]) {
      final before = sees(substitute);
      write(papa, Collections.absences, 'a', away(mama, substitute));
      expect(sees(substitute), before);
      write(
        papa,
        Collections.absences,
        'a',
        away(mama, substitute, agreed: true),
      );
      expect(sees(substitute), before);
      expect(
        app.records.get(Collections.absences, 'a')!.data['shareRestricted'],
        isFalse,
      );
    }
  });

  test('the absent member agrees: what some see, never what only they do', () {
    tasks();
    write(mama, Collections.absences, 'a', away(mama, papa));
    expect(sees(papa), {'family'});
    write(mama, Collections.absences, 'a', away(mama, papa, agreed: true));
    expect(sees(papa), {'family', 'two'});
    // A file of it counts the same way, and a guest standing in.
    write(mama, Collections.absences, 'a', away(mama, oma, agreed: true));
    expect(sees(papa), {'family'});
    expect(sees(oma), {'two'});
    write(mama, Collections.absences, 'a', away(mama, oma, agreed: false));
    expect(sees(oma), isEmpty);
  });

  test('what only she still sees after somebody left stays with her', () {
    task('withOma', [mama, oma]);
    app.records.purgeMember(oma.id);
    app.accounts.delete(oma.id);
    write(mama, Collections.absences, 'a', away(mama, papa, agreed: true));
    expect(sees(papa), isEmpty);
  });

  test('an absence nobody can read keeps neither the start nor others', () {
    FamioServerApp.initTimeZones();
    final dir = Directory.systemTemp.createTempSync('famio_start_');
    addTearDown(() => dir.deleteSync(recursive: true));
    FamioServerApp start() => FamioServerApp(
      db: openFamioDatabase('${dir.path}/famio.db'),
      location: tz.getLocation('Europe/Berlin'),
      dataDir: dir.path,
      passwordRounds: 1000,
    );
    final memory = app;
    addTearDown(() => app = memory);
    app = start();
    mama = create('Mama');
    papa = create('Papa');
    kid = create('Mia', role: MemberRole.child);
    task('two', [mama, kid]);
    app.records.writeAsServer([
      SyncRecord(
        collection: Collections.absences,
        id: 'broken',
        data: {...away(kid, papa), 'title': 42},
        updatedAt: 1,
      ),
      SyncRecord(
        collection: Collections.absences,
        id: 'fine',
        data: away(mama, papa, agreed: true),
        updatedAt: 1,
      ),
    ]);
    app.close();
    app = start();
    expect(sees(papa), {'two'});
    app.close();
  });

  test('the consent is for one absence as it was agreed to', () {
    tasks();
    bool agreed() =>
        app.records.get(Collections.absences, 'a')!.data['shareRestricted'] ==
        true;
    void give() =>
        write(mama, Collections.absences, 'a', away(mama, papa, agreed: true));
    give();
    // An app of hers that does not know it yet, and somebody else's note.
    write(mama, Collections.absences, 'a', away(mama, papa));
    expect(agreed(), isTrue);
    write(papa, Collections.absences, 'a', {
      ...away(mama, papa),
      'title': 'Kur',
    });
    expect(agreed(), isTrue);
    for (final change in [
      away(mama, oma, agreed: true),
      away(mama, papa, agreed: true, to: 5),
    ]) {
      give();
      write(papa, Collections.absences, 'a', change);
      expect(agreed(), isFalse);
      expect(sees(papa), {'family'});
      expect(sees(oma), isEmpty);
    }
  });

  test('service accounts enter no absences', () {
    for (final access in ServiceAccess.values) {
      app.accounts.update(ha.id, serviceAccess: access);
      final answer = write(ha, Collections.absences, 'a', away(mama, ha));
      expect(answer.refused.single.code, 'not_allowed');
      expect(app.records.get(Collections.absences, 'a'), isNull);
    }
    write(mama, Collections.absences, 'a', away(mama, papa));
    write(ha, Collections.absences, 'a', const {}, deleted: true);
    expect(app.records.get(Collections.absences, 'a')!.deleted, isFalse);
  });

  test('a substitute added by an older Famio loses the task again', () {
    tasks();
    write(mama, Collections.absences, 'a', away(mama, papa));
    // As it was stored before.
    app.records.writeAsServer([
      for (final id in ['own', 'two'])
        app.records
            .get(Collections.tasks, id)!
            .copyWith(
              data: {
                ...app.records.get(Collections.tasks, id)!.data,
                'visibleTo': [
                  ...app.records.get(Collections.tasks, id)!.visibleTo!,
                  papa.id,
                ],
                'substitutes': [papa.id],
              },
              updatedAt: clock += 1000,
            ),
    ]);
    expect(sees(papa), {'family', 'own', 'two'});
    final had = app.records.get(Collections.tasks, 'own')!;

    // At the first start of the newer server, not only with the next hour.
    app = FamioServerApp(
      db: app.db,
      location: app.location,
      dataDir: app.dataDir,
    );
    expect(sees(papa), {'family'});
    // The device that has them gets their deletion.
    final page = app.records.sync(
      SyncRequest(since: had.rev, changes: const []),
      papa.id,
    );
    expect(
      {
        for (final r in page.changes)
          if (r.deleted) r.id,
      },
      {'own', 'two'},
    );

    // Her phone was offline and sends the version with Papa in it.
    clock = had.updatedAt;
    write(mama, Collections.tasks, 'own', {
      ...had.data,
      'done': true,
    }, rev: had.rev);
    expect(app.records.get(Collections.tasks, 'own')!.data['done'], isTrue);
    expect(sees(papa), {'family'});
  });

  test('the absent member hears of what others enter for them', () {
    write(papa, Collections.absences, 'a', away(mama, oma));
    write(papa, Collections.absences, 'a', away(mama, kid));
    write(papa, Collections.absences, 'a', away(mama, kid)); // the same
    write(papa, Collections.absences, 'a', away(oma, kid));
    write(papa, Collections.absences, 'a', const {}, deleted: true);
    expect(
      [for (final n in notices(mama)) n['body']],
      [
        'Papa hat eine Abwesenheit für dich eingetragen',
        'Papa hat deine Abwesenheit geändert',
        'Papa hat eine Abwesenheit von dir gelöscht',
      ],
    );
    // A guest receives no absences, but hears of their own.
    expect(
      [for (final n in notices(oma)) n['body']],
      [
        'Papa hat eine Abwesenheit für dich eingetragen',
        'Papa hat eine Abwesenheit von dir gelöscht',
      ],
    );
    expect(notices(mama).first['target'], 'page:absences');
    expect(jsonEncode(notices(mama)), isNot(contains(day(3))));
    expect(notices(kid), isEmpty);
    expect(notices(papa), isEmpty);

    // Her own ones she knows, and the switch for this kind counts.
    write(mama, Collections.absences, 'b', away(mama, papa));
    app.push.setNoticeChoices(
      mama.id,
      const NoticeChoices(off: {NoticeCategory.family}),
    );
    write(papa, Collections.absences, 'b', const {}, deleted: true);
    expect(notices(mama), hasLength(3));
  });
}
