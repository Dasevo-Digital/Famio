import 'dart:io';

import 'package:famio_server/famio_server.dart';
import 'package:famio_server/src/api_exception.dart';
import 'package:famio_server/src/i18n.dart';
import 'package:famio_server/src/location/arrival_watch.dart';
import 'package:famio_server/src/location/location_service.dart';
import 'package:famio_server/src/push/push_service.dart';
import 'package:famio_shared/famio_shared.dart';
import 'package:test/test.dart';
import 'package:timezone/timezone.dart' as tz;

/// "Nicht angekommen" (#628): the adults hear once a day when somebody
/// expected at a place by a time has not arrived – or that Famio cannot
/// tell – on the family's clock, never on days off.
void main() {
  late FamioServerApp app;
  late FamilyMember mama, papa, lena, ben, oma, wall;
  late LocationService locations;
  late ArrivalWatcher watcher;
  late tz.Location berlin;
  late tz.TZDateTime now;
  late List<({List<String> to, PushNotice notice})> told;

  const school = (53.5750, 9.9950);
  const home = (53.5600, 9.9800);

  ArrivalWatcher newWatcher() => ArrivalWatcher(
    db: app.db,
    records: app.records,
    accounts: app.accounts,
    locations: locations,
    location: () => berlin,
    settings: () => app.settings.effective,
    push: app.push,
    clock: () => now,
  );

  LocationService newLocations() => LocationService(
    db: app.db,
    records: app.records,
    accounts: app.accounts,
    onChanged: () {},
    clock: () => now,
    enabled: () => !(app.settings.effective.hiddenModules ?? const []).contains(
      ServerSettings.locationModule,
    ),
  );

  setUp(() {
    app = FamioServerApp.inMemory();
    berlin = tz.getLocation('Europe/Berlin');
    mama = app.accounts.create(
      username: 'mama',
      displayName: 'Sarah',
      isAdmin: true,
    );
    papa = app.accounts.create(username: 'papa', displayName: 'Tom');
    lena = app.accounts.create(
      username: 'lena',
      displayName: 'Lena',
      role: MemberRole.child,
    );
    ben = app.accounts.create(
      username: 'ben',
      displayName: 'Ben',
      role: MemberRole.child,
    );
    oma = app.accounts.create(
      username: 'oma',
      displayName: 'Oma',
      role: MemberRole.guest,
    );
    wall = app.accounts.create(
      username: 'wand',
      displayName: 'Wand',
      role: MemberRole.service,
    );
    // Tuesday 10 Nov 2026, early morning in Berlin.
    now = tz.TZDateTime(berlin, 2026, 11, 10, 6);
    told = [];
    app.push.onNotice = (to, notice, _) =>
        told.add((to: [...to], notice: notice));
    locations = newLocations();
    watcher = newWatcher();
    app.records.writeAsServer([
      SyncRecord(
        collection: Collections.places,
        id: 'school',
        data: Place(
          id: 'school',
          name: 'Schule',
          latitude: school.$1,
          longitude: school.$2,
          // Sarah hears of every arrival there anyway.
          notifyMemberIds: [mama.id],
        ).toData(),
        updatedAt: 0,
      ),
      SyncRecord(
        collection: Collections.places,
        id: 'home',
        data: Place(
          id: 'home',
          name: 'Zuhause',
          latitude: home.$1,
          longitude: home.$2,
        ).toData(),
        updatedAt: 0,
      ),
    ]);
  });
  tearDown(() async {
    await app.close();
    Directory(app.dataDir).deleteSync(recursive: true);
  });

  /// Sarah expects Lena at school on school days by 08:00, set up the week
  /// before.
  List<SyncRecord> expect8(
    FamilyMember by, {
    String id = 'w1',
    bool schoolDaysOnly = false,
    List<int> weekdays = const [1, 2, 3, 4, 5],
    DateTime? setUpAt,
    int? fromMinute,
  }) => app.records.writeAs(by.id, [
    SyncRecord(
      collection: Collections.arrivalWatches,
      id: id,
      data: ArrivalWatch(
        id: id,
        placeId: 'school',
        memberId: lena.id,
        weekdays: weekdays,
        byMinute: 8 * 60,
        fromMinute: fromMinute,
        schoolDaysOnly: schoolDaysOnly,
      ).toData(),
      updatedAt: (setUpAt ?? tz.TZDateTime(berlin, 2026, 10, 1))
          .millisecondsSinceEpoch,
    ),
  ]);

  /// Lena's phone at [where] at [at] (also the server's time then).
  void report(
    (double, double) where,
    tz.TZDateTime at, {
    double accuracy = 15,
  }) {
    now = at;
    locations.report(
      lena,
      fixes: [
        LocationFix(
          latitude: where.$1,
          longitude: where.$2,
          accuracy: accuracy,
          at: at.toUtc(),
        ),
      ],
      device: 'Pixel',
      deviceKey: 'lena-phone',
    );
  }

  tz.TZDateTime on(int month, int day, int hour, int minute, [int? year]) =>
      tz.TZDateTime(berlin, year ?? 2026, month, day, hour, minute);

  /// The notices of this feature (not arrivals at places), checked at
  /// [at].
  List<({List<String> to, PushNotice notice})> checkAt(tz.TZDateTime at) {
    now = at;
    watcher.check();
    return [
      for (final n in told)
        if (n.notice.tag == 'hourglass' || n.notice.title == 'Angekommen') n,
    ];
  }

  group('notice', () {
    test('once after the time and the grace period, not before', () {
      expect8(mama);
      report(home, on(11, 10, 7, 30));
      report(home, on(11, 10, 8, 10));
      expect(checkAt(on(11, 10, 8, 0)), isEmpty);
      expect(checkAt(on(11, 10, 8, 14)), isEmpty);
      final sent = checkAt(on(11, 10, 8, 15));
      expect(sent, hasLength(1));
      expect(sent.single.to, unorderedEquals([mama.id, papa.id]));
      expect(sent.single.notice.title, 'Noch nicht angekommen');
      expect(
        sent.single.notice.body,
        'Lena ist noch nicht bei „Schule“ angekommen (erwartet bis 08:00).',
      );
      expect(sent.single.notice.category, NoticeCategory.places);
      expect(sent.single.notice.place, isTrue);
      expect(sent.single.notice.brief, isNot(contains('Lena')));
      // One per watch and day.
      expect(checkAt(on(11, 10, 8, 16)), hasLength(1));
      expect(checkAt(on(11, 10, 9, 30)), hasLength(1));
      // The next school day again.
      report(home, on(11, 11, 8, 10));
      expect(checkAt(on(11, 11, 8, 15)), hasLength(2));
    });

    test('not when Lena arrived in the window, also late in the grace', () {
      expect8(mama);
      report(school, on(11, 10, 7, 40));
      report(home, on(11, 10, 8, 10)); // and left again
      expect(checkAt(on(11, 10, 8, 15)), isEmpty);
      // Wednesday she comes at 08:10, within the grace period.
      report(home, on(11, 11, 7, 50));
      report(school, on(11, 11, 8, 10));
      expect(checkAt(on(11, 11, 8, 15)), isEmpty);
    });

    test('an arrival before the window counts while she is still there', () {
      expect8(mama);
      // At school since 06:00; afterwards the phone only finds Wi-Fi
      // positions, which keep the place but enter none.
      report(school, on(11, 10, 6, 0));
      report(school, on(11, 10, 7, 30), accuracy: 800);
      expect(checkAt(on(11, 10, 8, 15)), isEmpty);
    });

    test('a short window: there since just before it', () {
      expect8(mama, fromMinute: 7 * 60 + 55);
      // 07:50, before the window, and no position since: 25 minutes ago
      // is recent enough to say she is there.
      report(school, on(11, 10, 7, 50));
      expect(checkAt(on(11, 10, 8, 15)), isEmpty);
    });

    test('a stay before the window does not count once she left', () {
      expect8(mama, fromMinute: 7 * 60);
      report(school, on(11, 10, 6, 30));
      report(home, on(11, 10, 6, 50));
      report(home, on(11, 10, 8, 5));
      expect(checkAt(on(11, 10, 8, 15)), hasLength(1));
    });

    test('on the family clock on the night the clocks go back', () {
      // Sunday 25 Oct 2026: 02:00-03:00 twice, the day has 25 hours.
      expect8(mama, weekdays: [7]);
      // At school at 06:00, before the window (06:30), then home.
      report(school, on(10, 25, 6, 0));
      report(home, on(10, 25, 6, 10));
      report(home, on(10, 25, 8, 0));
      expect(checkAt(on(10, 25, 7, 15)), isEmpty);
      expect(checkAt(on(10, 25, 8, 14)), isEmpty);
      final sent = checkAt(on(10, 25, 8, 15));
      expect(sent, hasLength(1));
      expect(sent.single.notice.body, contains('(erwartet bis 08:00)'));
    });

    test('a watch set up after the day\'s check starts the next day', () {
      expect8(mama, setUpAt: on(11, 10, 8, 30));
      report(home, on(11, 10, 8, 40));
      expect(checkAt(on(11, 10, 8, 45)), isEmpty);
      report(home, on(11, 11, 8, 10));
      expect(checkAt(on(11, 11, 8, 15)), hasLength(1));
    });

    test('a missed check is made up for two hours after a restart', () {
      expect8(mama);
      report(home, on(11, 10, 9, 50));
      expect(checkAt(on(11, 10, 10, 10)), hasLength(1));
      report(home, on(11, 11, 10, 20));
      expect(checkAt(on(11, 11, 10, 20)), hasLength(1), reason: 'too late');
    });
  });

  group('days off', () {
    test('not on a public holiday of the family\'s state', () {
      // Wednesday 18 Nov 2026: Buß- und Bettag, a holiday in Saxony only.
      expect8(mama);
      app.settings.update({'holidayRegion': 'SN'});
      report(home, on(11, 18, 8, 10));
      expect(checkAt(on(11, 18, 8, 15)), isEmpty);
      app.settings.update({'holidayRegion': 'HH'});
      expect(checkAt(on(11, 18, 8, 16)), hasLength(1));
    });

    test('not on a holiday of every state when none is chosen', () {
      // Friday 25 Dec 2026.
      expect8(mama);
      report(home, on(12, 25, 8, 10));
      expect(checkAt(on(12, 25, 8, 15)), isEmpty);
    });

    test('not during an absence of Lena or a family holiday', () {
      expect8(mama);
      app.records.writeAs(mama.id, [
        SyncRecord(
          collection: Collections.absences,
          id: 'a1',
          data: MemberAbsence(
            id: 'a1',
            memberId: lena.id,
            from: DateTime(2026, 11, 10),
            to: DateTime(2026, 11, 10),
            title: 'Krank',
          ).toData(),
          updatedAt: 1,
        ),
        SyncRecord(
          collection: Collections.vacations,
          id: 'v1',
          data: Vacation(
            id: 'v1',
            from: DateTime(2026, 11, 12),
            to: DateTime(2026, 11, 13),
          ).toData(),
          updatedAt: 1,
        ),
      ]);
      report(home, on(11, 10, 8, 10));
      expect(checkAt(on(11, 10, 8, 15)), isEmpty);
      report(home, on(11, 12, 8, 10));
      expect(checkAt(on(11, 12, 8, 15)), isEmpty);
      report(home, on(11, 11, 8, 10));
      expect(checkAt(on(11, 11, 8, 15)), hasLength(1));
      // An absence of Ben does not matter for Lena.
      app.records.writeAs(mama.id, [
        SyncRecord(
          collection: Collections.absences,
          id: 'a2',
          data: MemberAbsence(
            id: 'a2',
            memberId: ben.id,
            from: DateTime(2026, 11, 16),
            to: DateTime(2026, 11, 16),
          ).toData(),
          updatedAt: 1,
        ),
      ]);
      report(home, on(11, 16, 8, 10));
      expect(checkAt(on(11, 16, 8, 15)), hasLength(2));
    });

    test('school holidays only for school days (KMK dates of the state)', () {
      // Tuesday 20 Oct 2026: autumn holidays in Hamburg.
      app.settings.update({'holidayRegion': 'HH'});
      expect8(mama, schoolDaysOnly: true);
      report(home, on(10, 20, 8, 10));
      expect(checkAt(on(10, 20, 8, 15)), isEmpty);
      expect8(mama, id: 'w2');
      expect(checkAt(on(10, 20, 8, 16)), hasLength(1), reason: 'every day');
    });

    test('school holidays from a subscribed school holiday calendar', () {
      expect8(mama, schoolDaysOnly: true);
      app.records.writeAsServer([
        SyncRecord(
          collection: Collections.calendarSubscriptions,
          id: 'ferien',
          data: CalendarSubscription(
            id: 'ferien',
            name: 'Schulferien',
            url: GermanState.nw.schoolHolidaysUrl,
          ).toData(),
          updatedAt: 0,
        ),
        SyncRecord(
          collection: Collections.externalEvents,
          id: 'ferien-1',
          data: CalendarEvent(
            id: 'ferien-1',
            title: 'Beweglicher Ferientag',
            start: DateTime(2026, 11, 10),
            end: DateTime(2026, 11, 11),
            allDay: true,
            sourceId: 'ferien',
          ).toData(),
          updatedAt: 0,
        ),
      ]);
      report(home, on(11, 10, 8, 10));
      expect(checkAt(on(11, 10, 8, 15)), isEmpty);
      report(home, on(11, 11, 8, 10));
      expect(checkAt(on(11, 11, 8, 15)), hasLength(1));
    });

    test('Austria: the state\'s school-free days by the Schulzeitgesetz', () {
      // Monday 15 Nov 2027: Hl. Leopold, school-free in Vienna.
      app.settings.update({'country': 'AT', 'holidayRegion': 'AT-9'});
      expect8(mama, schoolDaysOnly: true);
      report(home, on(11, 15, 8, 10, 2027));
      expect(checkAt(on(11, 15, 8, 15, 2027)), isEmpty);
      report(home, on(11, 16, 8, 10, 2027));
      expect(checkAt(on(11, 16, 8, 15, 2027)), hasLength(1));
    });

    test('not while the family hid location', () {
      expect8(mama);
      report(home, on(11, 10, 8, 10));
      app.settings.update({
        'hiddenModules': [ServerSettings.locationModule],
      });
      expect(checkAt(on(11, 10, 8, 15)), isEmpty);
    });

    test('not when Lena\'s own schedule shares nothing then', () {
      expect8(mama);
      report(home, on(11, 10, 7, 50));
      locations.setSchedule(
        lena.id,
        LocationSchedule(
          weekdays: [1, 2, 3, 4, 5],
          startMinute: 9 * 60,
          endMinute: 15 * 60,
        ),
      );
      expect(checkAt(on(11, 10, 8, 15)), isEmpty);
    });
  });

  group('wording', () {
    test('no recent precise position: says when the last one was', () {
      expect8(mama);
      report(home, on(11, 10, 7, 20));
      // Only coarse positions since.
      report(home, on(11, 10, 8, 10), accuracy: 900);
      final sent = checkAt(on(11, 10, 8, 15)).single.notice;
      expect(sent.title, 'Ankunft unklar');
      expect(
        sent.body,
        'Ob Lena bei „Schule“ angekommen ist (erwartet bis 08:00), ist '
        'unklar: Der letzte genaue Standort ist von 07:20.',
      );
    });

    test('none today: says so, without a time of yesterday', () {
      expect8(mama);
      report(home, on(11, 9, 18, 0));
      final sent = checkAt(on(11, 10, 8, 15)).single.notice;
      expect(sent.body, endsWith('Heute kam noch kein genauer Standort.'));
    });

    test('paused: says it is paused', () {
      expect8(mama);
      report(home, on(11, 10, 8, 10));
      locations.pause(lena.id, byMember: mama.id);
      final sent = checkAt(on(11, 10, 8, 15)).single.notice;
      expect(sent.title, 'Ankunft unklar');
      expect(sent.body, endsWith('Die Standortfreigabe ist pausiert.'));
    });

    test('sharing off: says the phone shares nothing', () {
      expect8(mama);
      final sent = checkAt(on(11, 10, 8, 15)).single.notice;
      expect(sent.body, endsWith('Das Handy teilt gerade keinen Standort.'));
    });

    test('in English for an adult who reads English', () {
      expect8(mama);
      report(home, on(11, 10, 8, 10));
      // As the running server does (FamioApi.handler).
      useRequestLanguage();
      app.accounts.noteLanguage(papa.id, 'en');
      final sent = checkAt(on(11, 10, 8, 15));
      final english = sent.firstWhere((n) => n.to.contains(papa.id)).notice;
      expect(
        english.body,
        'Lena has not arrived at “Schule” yet (expected by 08:00).',
      );
    });
  });

  group('afterwards', () {
    test('the arrival is told once to who does not hear it anyway', () {
      expect8(mama);
      report(home, on(11, 10, 8, 10));
      expect(checkAt(on(11, 10, 8, 15)), hasLength(1));
      report(school, on(11, 10, 8, 40));
      final after = checkAt(on(11, 10, 8, 41));
      expect(after, hasLength(2));
      final arrived = after.last;
      expect(arrived.notice.title, 'Angekommen');
      expect(arrived.notice.body, 'Lena ist bei „Schule“ angekommen (08:40).');
      // Sarah hears of arrivals at school anyway.
      expect(arrived.to, [papa.id]);
      expect(checkAt(on(11, 10, 9, 0)), hasLength(2));
    });

    test('survives a restart: no second notice, the arrival still', () {
      expect8(mama);
      report(home, on(11, 10, 8, 10));
      expect(checkAt(on(11, 10, 8, 15)), hasLength(1));
      locations = newLocations();
      watcher = newWatcher();
      expect(checkAt(on(11, 10, 8, 20)), hasLength(1));
      report(school, on(11, 10, 8, 50));
      expect(checkAt(on(11, 10, 8, 51)), hasLength(2));
      watcher = newWatcher();
      expect(checkAt(on(11, 10, 9, 0)), hasLength(2));
    });

    test('marks go after two days, watches of deleted places too', () {
      expect8(mama);
      report(home, on(11, 10, 8, 10));
      checkAt(on(11, 10, 8, 15));
      int marks() =>
          app.db.select('SELECT COUNT(*) AS n FROM arrival_notices').first['n']
              as int;
      expect(marks(), 1);
      watcher.collectGarbage(now: on(11, 11, 9, 0));
      expect(marks(), 1);
      watcher.collectGarbage(now: on(11, 12, 8, 16));
      expect(marks(), 0);
      expect(app.records.get(Collections.arrivalWatches, 'w1')!.deleted, false);
      app.records.writeAsServer([
        SyncRecord(
          collection: Collections.places,
          id: 'school',
          data: const {},
          deleted: true,
          updatedAt: 0,
        ),
      ]);
      watcher.collectGarbage(now: on(11, 12, 9, 0));
      expect(app.records.get(Collections.arrivalWatches, 'w1')!.deleted, true);
    });

    test('deleting all location data deletes the marks too', () {
      expect8(mama);
      report(home, on(11, 10, 8, 10));
      checkAt(on(11, 10, 8, 15));
      locations.deleteAll();
      expect(
        app.db.select('SELECT COUNT(*) AS n FROM arrival_notices').first['n'],
        0,
      );
    });
  });

  group('rights', () {
    test('only adults hear it, and not who switched place notices off', () {
      expect8(mama);
      app.push.setNoticeChoices(
        papa.id,
        const NoticeChoices(off: {NoticeCategory.places}),
      );
      report(home, on(11, 10, 8, 10));
      final sent = checkAt(on(11, 10, 8, 15));
      expect(sent.single.to, [mama.id]);
      for (final other in [lena, ben, oma, wall]) {
        expect(sent.single.to, isNot(contains(other.id)));
      }
    });

    test('a watch about an adult goes to the other adults', () {
      app.records.writeAs(mama.id, [
        SyncRecord(
          collection: Collections.arrivalWatches,
          id: 'papa-home',
          data: ArrivalWatch(
            id: 'papa-home',
            placeId: 'home',
            memberId: papa.id,
            weekdays: const [2],
            byMinute: 19 * 60,
          ).toData(),
          updatedAt: 1,
        ),
      ]);
      final sent = checkAt(on(11, 10, 19, 15));
      expect(sent.single.to, [mama.id]);
    });

    test('only adults write watches; children, guests and services not', () {
      for (final who in [lena, oma, wall]) {
        expect8(who, id: 'by-${who.username}');
        final stored = app.records.get(
          Collections.arrivalWatches,
          'by-${who.username}',
        );
        expect(stored == null || stored.deleted, isTrue, reason: who.username);
      }
      expect8(papa, id: 'by-papa');
      expect(app.records.get(Collections.arrivalWatches, 'by-papa'), isNotNull);
      // Nor change or delete one of the adults.
      app.records.writeAs(lena.id, [
        SyncRecord(
          collection: Collections.arrivalWatches,
          id: 'by-papa',
          data: const {},
          deleted: true,
          updatedAt: DateTime.now().millisecondsSinceEpoch,
        ),
      ]);
      expect(
        app.records.get(Collections.arrivalWatches, 'by-papa')!.deleted,
        isFalse,
      );
    });

    test('only adults receive them', () {
      expect8(mama);
      final w = app.records.get(Collections.arrivalWatches, 'w1')!;
      expect(app.records.canAccess(w, papa.id), isTrue);
      for (final other in [lena, ben, oma, wall]) {
        expect(app.records.canAccess(w, other.id), isFalse);
      }
    });

    test('a watch that cannot work is not stored', () {
      expect(
        () => app.records.writeAs(mama.id, [
          SyncRecord(
            collection: Collections.arrivalWatches,
            id: 'broken',
            data: {
              'placeId': 'school',
              'memberId': lena.id,
              'weekdays': [1],
              'by': '08:00',
              'graceMinutes': 500,
            },
            updatedAt: 1,
          ),
        ]),
        throwsA(
          isA<ApiException>().having((e) => e.code, 'code', 'invalid_record'),
        ),
      );
      expect(app.records.get(Collections.arrivalWatches, 'broken'), isNull);
    });
  });
}
