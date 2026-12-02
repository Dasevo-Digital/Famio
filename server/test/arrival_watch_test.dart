import 'dart:io';
import 'dart:math';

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
  late List<String> errors;
  late int settingsRead;

  const school = (53.5750, 9.9950);
  const home = (53.5600, 9.9800);

  ArrivalWatcher newWatcher() => ArrivalWatcher(
    db: app.db,
    records: app.records,
    accounts: app.accounts,
    locations: locations,
    location: () => berlin,
    settings: () {
      settingsRead++;
      return app.settings.effective;
    },
    push: app.push,
    onError: errors.add,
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
    errors = [];
    settingsRead = 0;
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
        if (n.notice.tag == 'hourglass' ||
            n.notice.title == 'Angekommen' ||
            n.notice.title == 'Später angekommen')
          n,
    ];
  }

  /// A position of Lena's phone measured at [at] that only arrives [now]
  /// (the phone was offline, or the server down).
  void reportLate(
    (double, double) where,
    tz.TZDateTime at, {
    double accuracy = 15,
    String device = 'lena-phone',
  }) => locations.report(
    lena,
    fixes: [
      LocationFix(
        latitude: where.$1,
        longitude: where.$2,
        accuracy: accuracy,
        at: at.toUtc(),
      ),
    ],
    device: device == 'lena-phone' ? 'Pixel' : 'Tablet',
    deviceKey: device,
  );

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
      // "Sicherheit", not "Orte und Standort" (#344).
      expect(sent.single.notice.category, NoticeCategory.safety);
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
      // The server starts at 09:55: the phones first send what they
      // measured meanwhile.
      now = on(11, 10, 9, 55);
      watcher = newWatcher();
      expect(checkAt(on(11, 10, 9, 55)), isEmpty);
      expect(checkAt(on(11, 10, 10, 9)), isEmpty);
      expect(checkAt(on(11, 10, 10, 10)), hasLength(1));
      report(home, on(11, 11, 10, 20));
      expect(checkAt(on(11, 11, 10, 20)), hasLength(1), reason: 'too late');
    });

    test('after a restart, positions measured meanwhile come first', () {
      expect8(mama);
      report(home, on(11, 9, 18, 0)); // yesterday
      // Down from 07:00 to 09:00; the phone measured Lena at school at 07:40.
      now = on(11, 10, 9, 0);
      watcher = newWatcher();
      expect(checkAt(on(11, 10, 9, 0)), isEmpty);
      now = on(11, 10, 9, 1);
      reportLate(school, on(11, 10, 7, 40));
      expect(checkAt(on(11, 10, 9, 15)), isEmpty);
      expect(checkAt(on(11, 10, 9, 30)), isEmpty);
    });

    test('a late arrival is late, also when made up for after a restart', () {
      expect8(mama);
      report(home, on(11, 9, 18, 0));
      now = on(11, 10, 9, 0);
      watcher = newWatcher();
      expect(checkAt(on(11, 10, 9, 0)), isEmpty);
      now = on(11, 10, 9, 1);
      reportLate(school, on(11, 10, 8, 30));
      final sent = checkAt(on(11, 10, 9, 15));
      expect(sent, hasLength(1));
      expect(sent.single.notice.title, 'Später angekommen');
      expect(
        sent.single.notice.body,
        'Lena ist erst um 08:30 bei „Schule“ angekommen (erwartet bis 08:00).',
      );
      expect(sent.single.to, unorderedEquals([mama.id, papa.id]));
      // Told already: no "Angekommen" after it.
      expect(checkAt(on(11, 10, 9, 16)), hasLength(1));
    });
  });

  group('days off', () {
    test('not on a public holiday of the family\'s state', () {
      // Wednesday 18 Nov 2026: Buß- und Bettag, a holiday in Saxony only.
      expect8(mama);
      app.settings.update({'holidayRegion': 'SN'});
      report(home, on(11, 18, 8, 10));
      expect(checkAt(on(11, 18, 8, 15)), isEmpty);
      // The day is judged once per watch; another watch in Hamburg.
      app.settings.update({'holidayRegion': 'HH'});
      expect8(mama, id: 'w2');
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

    test('not when her schedule shares only part of the window', () {
      // Lena shares from 08:00: an arrival at 07:40 Famio cannot see.
      expect8(mama);
      locations.setSchedule(
        lena.id,
        LocationSchedule(
          weekdays: [1, 2, 3, 4, 5],
          startMinute: 8 * 60,
          endMinute: 16 * 60,
        ),
      );
      report(school, on(11, 10, 7, 40)); // outside the schedule: dropped
      expect(checkAt(on(11, 10, 8, 15)), isEmpty);
      // From 06:00 the whole window is covered: as usual.
      locations.setSchedule(
        lena.id,
        LocationSchedule(
          weekdays: [1, 2, 3, 4, 5],
          startMinute: 6 * 60,
          endMinute: 16 * 60,
        ),
      );
      report(home, on(11, 11, 8, 10));
      expect(checkAt(on(11, 11, 8, 15)), hasLength(1));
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

    test('a precise position before the time only: unclear, no guess', () {
      expect8(mama);
      // On the way at 07:50, nothing since.
      report(home, on(11, 10, 7, 50));
      final sent = checkAt(on(11, 10, 8, 15)).single.notice;
      expect(sent.title, 'Ankunft unklar');
      expect(sent.body, endsWith('Der letzte genaue Standort ist von 07:50.'));
    });

    test('a newer coarse position near the place: unclear', () {
      expect8(mama);
      report(home, on(11, 10, 7, 55));
      report(school, on(11, 10, 8, 10), accuracy: 400);
      final sent = checkAt(on(11, 10, 8, 15)).single.notice;
      expect(sent.title, 'Ankunft unklar');
      expect(
        sent.body,
        endsWith(
          'Ein Standort von 08:10 liegt nahe bei „Schule“, ist aber zu '
          'ungenau.',
        ),
      );
    });

    test('a precise position after the time, but not clearly away', () {
      expect8(mama);
      // 180 m from the school (radius 150 m), ±60 m.
      report((53.5750 + 0.00162, 9.9950), on(11, 10, 8, 5), accuracy: 60);
      final sent = checkAt(on(11, 10, 8, 15)).single.notice;
      expect(sent.title, 'Ankunft unklar');
      expect(sent.body, contains('Ein Standort von 08:05 liegt nahe'));
    });

    test('a second device sharing: unclear, Famio sees only one', () {
      expect8(mama);
      // The phone (with Lena at school) was switched on first; the tablet
      // at home leads, the phone's positions are not kept.
      now = on(11, 10, 7, 35);
      locations.report(
        lena,
        fixes: [
          LocationFix(
            latitude: home.$1,
            longitude: home.$2,
            accuracy: 10,
            at: on(11, 10, 7, 35).toUtc(),
          ),
        ],
        device: 'Tablet',
        deviceKey: 'lena-tablet',
        enabledAt: on(11, 9, 18, 0).toUtc(),
      );
      for (var m = 40; m <= 59; m += 5) {
        now = on(11, 10, 7, m);
        for (final (where, key, enabled) in [
          (school, 'lena-phone', on(11, 1, 8, 0)),
          (home, 'lena-tablet', on(11, 9, 18, 0)),
        ]) {
          locations.report(
            lena,
            fixes: [
              LocationFix(
                latitude: where.$1,
                longitude: where.$2,
                accuracy: 10,
                at: on(11, 10, 7, m).toUtc(),
              ),
            ],
            device: key,
            deviceKey: key,
            enabledAt: enabled.toUtc(),
          );
        }
      }
      // The tablet again after the time.
      now = on(11, 10, 8, 5);
      locations.report(
        lena,
        fixes: [
          LocationFix(
            latitude: home.$1,
            longitude: home.$2,
            accuracy: 10,
            at: on(11, 10, 8, 5).toUtc(),
          ),
        ],
        device: 'Tablet',
        deviceKey: 'lena-tablet',
        enabledAt: on(11, 9, 18, 0).toUtc(),
      );
      expect(
        app.records
            .get(Collections.memberLocations, lena.id)!
            .data['otherDevice'],
        isNotNull,
      );
      final sent = checkAt(on(11, 10, 8, 15)).single.notice;
      expect(sent.title, 'Ankunft unklar');
      expect(
        sent.body,
        endsWith(
          'Mehrere Geräte teilen den Standort; Famio wertet nur eines aus.',
        ),
      );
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

    test('deleting all location data keeps the marks: no second notice', () {
      expect8(mama);
      report(home, on(11, 10, 8, 10));
      expect(checkAt(on(11, 10, 8, 15)), hasLength(1));
      locations.deleteAll();
      expect(checkAt(on(11, 10, 8, 30)), hasLength(1));
    });
  });

  group('rights', () {
    test('only adults hear it, and not who switched safety notices off', () {
      expect8(mama);
      app.push.setNoticeChoices(
        papa.id,
        const NoticeChoices(off: {NoticeCategory.safety}),
      );
      report(home, on(11, 10, 8, 10));
      final sent = checkAt(on(11, 10, 8, 15));
      expect(sent.single.to, [mama.id]);
      for (final other in [lena, ben, oma, wall]) {
        expect(sent.single.to, isNot(contains(other.id)));
      }
    });

    test('who switched off arrivals at places still hears of a missing one, '
        'and of the arrival after it', () {
      expect8(mama);
      // Mama hears of arrivals at school, but switched those off; Papa
      // switched off all places notices.
      for (final who in [mama, papa]) {
        app.push.setNoticeChoices(
          who.id,
          const NoticeChoices(off: {NoticeCategory.places}),
        );
      }
      report(home, on(11, 10, 8, 10));
      final sent = checkAt(on(11, 10, 8, 15));
      expect(sent.single.to, unorderedEquals([mama.id, papa.id]));
      report(school, on(11, 10, 8, 40));
      final arrived = checkAt(on(11, 10, 8, 41)).last;
      expect(arrived.notice.title, 'Angekommen');
      expect(arrived.notice.category, NoticeCategory.safety);
      // Mama gets no notice of the arrival at the place itself.
      expect(arrived.to, unorderedEquals([mama.id, papa.id]));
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

  group('school days', () {
    test('beyond the KMK dates Famio does not know: says so', () {
      app.settings.update({'holidayRegion': 'BY'});
      expect8(mama, schoolDaysOnly: true);
      // Tuesday 3 Aug 2027: summer holidays in Bavaria (KMK).
      report(home, on(8, 3, 8, 10, 2027));
      expect(checkAt(on(8, 3, 8, 15, 2027)), isEmpty);
      // Wednesday 3 Nov 2027: the school year 2027/28 is not in the table.
      report(home, on(11, 3, 8, 10, 2027));
      final sent = checkAt(on(11, 3, 8, 15, 2027));
      expect(sent, hasLength(1));
      expect(
        sent.single.notice.body,
        'Lena ist noch nicht bei „Schule“ angekommen (erwartet bis 08:00). '
        'Ob an diesem Tag Schule ist, weiß Famio nicht: Die Schulferien '
        'dafür fehlen.',
      );
      // Tuesday 8 Aug 2028, in the summer holidays as well.
      report(home, on(8, 8, 8, 10, 2028));
      expect(
        checkAt(on(8, 8, 8, 15, 2028)).last.notice.body,
        endsWith('Die Schulferien dafür fehlen.'),
      );
    });

    test('a subscribed calendar reaches further than the KMK dates', () {
      app.settings.update({'holidayRegion': 'BY'});
      expect8(mama, schoolDaysOnly: true);
      app.records.writeAsServer([
        SyncRecord(
          collection: Collections.calendarSubscriptions,
          id: 'ferien',
          data: CalendarSubscription(
            id: 'ferien',
            name: 'Schulferien',
            url: GermanState.by.schoolHolidaysUrl,
          ).toData(),
          updatedAt: 0,
        ),
        SyncRecord(
          collection: Collections.externalEvents,
          id: 'sommer-2028',
          data: CalendarEvent(
            id: 'sommer-2028',
            title: 'Sommerferien Bayern 2028',
            start: DateTime(2028, 7, 31),
            end: DateTime(2028, 9, 12),
            allDay: true,
            sourceId: 'ferien',
          ).toData(),
          updatedAt: 0,
        ),
      ]);
      report(home, on(11, 3, 8, 10, 2027));
      expect(
        checkAt(on(11, 3, 8, 15, 2027)).single.notice.body,
        'Lena ist noch nicht bei „Schule“ angekommen (erwartet bis 08:00).',
      );
      report(home, on(8, 8, 8, 10, 2028));
      expect(checkAt(on(8, 8, 8, 15, 2028)), hasLength(1));
    });

    test('Switzerland: no school holidays known, every notice says so', () {
      app.settings.update({'country': 'CH', 'holidayRegion': 'CH-ZH'});
      expect8(mama, schoolDaysOnly: true);
      report(home, on(11, 10, 8, 10));
      expect(
        checkAt(on(11, 10, 8, 15)).single.notice.body,
        endsWith('Die Schulferien dafür fehlen.'),
      );
    });

    test('in English', () {
      app.settings.update({'country': 'CH', 'holidayRegion': 'CH-ZH'});
      expect8(mama, schoolDaysOnly: true);
      report(home, on(11, 10, 8, 10));
      useRequestLanguage();
      app.accounts.noteLanguage(papa.id, 'en');
      final english = checkAt(
        on(11, 10, 8, 15),
      ).firstWhere((n) => n.to.contains(papa.id)).notice;
      expect(
        english.body,
        'Lena has not arrived at “Schule” yet (expected by 08:00). Famio '
        'does not know whether there is school that day: the school '
        'holidays for it are missing.',
      );
    });
  });

  group('robust', () {
    test('an unreadable old record stops neither the check nor the server', () {
      expect8(mama);
      report(home, on(11, 10, 8, 10));
      // Old rows the validation of today would not let in.
      app.db.execute(
        "UPDATE records SET data = ? WHERE collection = 'places'"
        " AND id = 'home'",
        ['{"name": 5, "latitude": 1, "longitude": 1}'],
      );
      app.db.execute(
        'INSERT INTO records (collection, id, data, updated_at, rev)'
        ' VALUES (?, ?, ?, 1, ?), (?, ?, ?, 1, ?)',
        [
          Collections.vacations,
          'v-broken',
          '{"from": 7}',
          app.records.currentRev + 1000,
          Collections.absences,
          'a-broken',
          '{"memberId": []}',
          app.records.currentRev + 1001,
        ],
      );
      expect(checkAt(on(11, 10, 8, 15)), hasLength(1));
      expect(errors, isEmpty);
    });

    test('what her phone shares, unreadable: Famio cannot tell', () {
      expect8(mama);
      report(home, on(11, 11, 8, 10));
      app.db.execute(
        "UPDATE records SET data = '{\"otherDevice\": 5}'"
        ' WHERE collection = ? AND id = ?',
        [Collections.memberLocations, lena.id],
      );
      expect(checkAt(on(11, 11, 8, 15)).last.notice.title, 'Ankunft unklar');
      expect(errors, isEmpty);
    });

    test('who is left out cannot be read: nobody is told, said once', () {
      expect8(mama);
      report(home, on(11, 10, 8, 10));
      app.db.execute(
        'INSERT OR REPLACE INTO records (collection, id, data, updated_at,'
        ' rev) VALUES (?, ?, ?, 1, ?)',
        [
          Collections.locationSettings,
          LocationSettings.recordId,
          '{"hiddenMemberIds": 5}',
          app.records.currentRev + 1000,
        ],
      );
      expect(checkAt(on(11, 10, 8, 15)), isEmpty);
      expect(checkAt(on(11, 10, 8, 16)), isEmpty);
      expect(errors, hasLength(1));
      expect(errors.single, startsWith('[ankunft] Prüfung fehlgeschlagen'));
    });

    test('whatever fails, the check does not throw and says it once', () {
      expect8(mama);
      report(home, on(11, 10, 8, 10));
      final broken = ArrivalWatcher(
        db: app.db,
        records: app.records,
        accounts: app.accounts,
        locations: locations,
        location: () => throw StateError('no zone'),
        settings: () => throw StateError('no settings'),
        push: app.push,
        onError: errors.add,
        clock: () => now,
      );
      now = on(11, 10, 8, 15);
      expect(broken.check(), 0);
      now = on(11, 10, 8, 16);
      expect(broken.check(), 0);
      expect(errors, hasLength(1));
      expect(broken.collectGarbage, returnsNormally);
    });
  });

  group('once a day', () {
    test('a day judged without a notice is not judged every minute', () {
      expect8(mama);
      report(school, on(11, 10, 7, 40));
      expect(checkAt(on(11, 10, 8, 15)), isEmpty);
      final read = settingsRead;
      for (var m = 16; m < 40; m++) {
        expect(checkAt(on(11, 10, 8, m)), isEmpty);
      }
      expect(settingsRead, read, reason: 'holidays read once');
      // A changed watch is judged again (here: set up anew after the check,
      // from the next day on).
      expect8(mama, setUpAt: on(11, 10, 8, 50));
      expect(checkAt(on(11, 10, 8, 51)), isEmpty);
      expect(settingsRead, read);
    });
  });

  /// Increasing write times of the apps, a little ahead of the server's.
  var stamp = 0;
  int nextStamp() =>
      stamp = max(stamp + 1, DateTime.now().millisecondsSinceEpoch + 60000);

  group('adults', () {
    List<SyncWriteIssue> watchAs(
      FamilyMember by,
      FamilyMember about, {
      String id = 'about',
      String placeId = 'home',
      int byMinute = 19 * 60,
      bool deleted = false,
    }) => app.records
        .sync(
          SyncRequest(
            since: app.records.currentRev,
            changes: [
              SyncRecord(
                collection: Collections.arrivalWatches,
                id: id,
                data: deleted
                    ? const {}
                    : ArrivalWatch(
                        id: id,
                        placeId: placeId,
                        memberId: about.id,
                        weekdays: const [1, 2, 3, 4, 5],
                        byMinute: byMinute,
                      ).toData(),
                deleted: deleted,
                updatedAt: nextStamp(),
              ),
            ],
          ),
          by.id,
        )
        .refused;

    List<PushNotice> setUpNotices() => [
      for (final n in told)
        if (n.notice.title == 'Ankunft wird erwartet') n.notice,
    ];

    test('a watch on an adult only by that adult or an admin', () {
      // Tom (no admin) may not learn where Sarah was this way.
      expect(watchAs(papa, mama, id: 'spy').single.code, 'not_allowed');
      expect(app.records.get(Collections.arrivalWatches, 'spy'), isNull);
      // On himself and on the children he may.
      expect(watchAs(papa, papa, id: 'own'), isEmpty);
      expect(watchAs(papa, lena, id: 'kid'), isEmpty);
      // Sarah administers the family.
      expect(watchAs(mama, papa, id: 'tom'), isEmpty);
      // Tom changes the one on him, not one of Sarah's on herself.
      expect(watchAs(mama, mama, id: 'sarah'), isEmpty);
      expect(watchAs(papa, mama, id: 'sarah', deleted: true), isNotEmpty);
      expect(
        app.records.get(Collections.arrivalWatches, 'sarah')!.deleted,
        isFalse,
      );
      expect(watchAs(papa, papa, id: 'tom', byMinute: 20 * 60), isEmpty);
    });

    test('the adult hears once that somebody else expects them', () {
      watchAs(mama, papa, id: 'tom');
      final notice = setUpNotices().single;
      expect(
        notice.body,
        'Sarah hat eingerichtet, dass die anderen Erwachsenen erfahren, wenn '
        'du nicht bis 19:00 bei „Zuhause“ bist.',
      );
      expect(notice.to, {papa.id});
      // Never switched off.
      expect(notice.category, isNull);
      // Only a time changed: not again; another place: again.
      watchAs(mama, papa, id: 'tom', byMinute: 20 * 60);
      expect(setUpNotices(), hasLength(1));
      watchAs(mama, papa, id: 'tom', placeId: 'school');
      expect(setUpNotices(), hasLength(2));
      // Not who expects themselves, nor children.
      watchAs(papa, papa, id: 'own');
      watchAs(mama, lena, id: 'kid');
      expect(setUpNotices(), hasLength(2));
    });
  });

  group('places of children', () {
    SyncResponse placeAs(
      FamilyMember by,
      Place place, {
      bool deleted = false,
    }) => app.records.sync(
      SyncRequest(
        since: app.records.currentRev,
        changes: [
          SyncRecord(
            collection: Collections.places,
            id: place.id,
            data: deleted ? const {} : place.toData(),
            deleted: deleted,
            updatedAt: nextStamp(),
          ),
        ],
      ),
      by.id,
    );

    test('a child renames a watched place, but does not move or widen it', () {
      expect8(mama);
      final moved = placeAs(
        lena,
        Place(
          id: 'school',
          name: 'Grundschule',
          latitude: home.$1,
          longitude: home.$2,
          radius: 3000,
          notifyMemberIds: [mama.id],
        ),
      );
      expect(moved.refused.single.code, 'partly_kept');
      final p = Place.fromRecord(
        app.records.get(Collections.places, 'school')!,
      );
      expect(p.name, 'Grundschule');
      expect((p.latitude, p.longitude), school);
      expect(
        p.radius,
        Place(id: 'x', name: 'x', latitude: 0, longitude: 0).radius,
      );
      // So the watch still works.
      report(home, on(11, 10, 8, 10));
      expect(checkAt(on(11, 10, 8, 15)), hasLength(1));
      // Nor delete it.
      expect(
        placeAs(lena, p, deleted: true).refused.single.code,
        'not_allowed',
      );
      expect(app.records.get(Collections.places, 'school')!.deleted, isFalse);
    });

    test('other places children move, adults watched ones too', () {
      expect(
        placeAs(
          lena,
          Place(
            id: 'home',
            name: 'Zuhause',
            latitude: school.$1,
            longitude: school.$2,
          ),
        ).refused,
        isEmpty,
      );
      expect8(mama);
      expect(
        placeAs(
          papa,
          Place(
            id: 'school',
            name: 'Schule',
            latitude: home.$1,
            longitude: home.$2,
          ),
        ).refused,
        isEmpty,
      );
    });
  });
}
