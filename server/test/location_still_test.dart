import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:famio_server/famio_server.dart';
import 'package:famio_server/src/location/location_service.dart';
import 'package:famio_shared/famio_shared.dart';
import 'package:test/test.dart';
import 'package:timezone/timezone.dart' as tz;

/// A phone lying still reports every two minutes, but does not make all of
/// the family's devices sync for it (#662); whatever is news still shows at
/// once, and nothing that depends on the last contact gets worse.
void main() {
  late FamioServerApp app;
  late FamilyMember mama, mia;
  late LocationService service;
  late tz.TZDateTime now;

  const home = (53.5600, 9.9800);

  setUp(() {
    app = FamioServerApp.inMemory();
    mama = app.accounts.create(
      username: 'mama',
      displayName: 'Mama',
      isAdmin: true,
    );
    mia = app.accounts.create(
      username: 'mia',
      displayName: 'Mia',
      role: MemberRole.child,
    );
    now = tz.TZDateTime(tz.getLocation('Europe/Berlin'), 2026, 11, 10, 8);
    service = LocationService(
      db: app.db,
      records: app.records,
      accounts: app.accounts,
      onChanged: () {},
      clock: () => now,
    );
  });
  tearDown(() async {
    await app.close();
    Directory(app.dataDir).deleteSync(recursive: true);
  });

  void wait(Duration time) => now = now.add(time);

  /// [north] metres north of home, measured now.
  LocationFix fix({double north = 0, double acc = 15, int battery = 80}) =>
      LocationFix(
        latitude: home.$1 + north / 111195,
        longitude: home.$2,
        accuracy: acc,
        battery: battery,
        at: now.toUtc(),
      );

  /// Whether the report changed what the family's devices have to sync.
  bool report([List<LocationFix> fixes = const [], String key = 's:1']) {
    final before = app.records.currentRev;
    service.report(
      mia,
      fixes: fixes,
      deviceKey: key,
      device: key == 's:1' ? 'Pixel' : 'Tablet',
      platform: 'android',
    );
    return app.records.currentRev != before;
  }

  MemberLocation shown() => MemberLocation.fromRecord(
    app.records.get(Collections.memberLocations, mia.id)!,
  );

  test('a day on the table: a few changes, the position never looks old', () {
    final random = Random(1);
    var changes = 0;
    // As the Android app does: a report every two minutes, a new
    // measurement every ten.
    for (var minute = 0; minute < 24 * 60; minute += 2) {
      final measured = minute % 10 == 0;
      if (report([
        if (measured) fix(north: random.nextDouble() * 20, acc: 25),
      ])) {
        changes++;
      }
      expect(
        now.difference(shown().at!),
        lessThan(const Duration(minutes: 30)),
        reason: 'the apps call it old after half an hour',
      );
      wait(const Duration(minutes: 2));
    }
    expect(changes, inInclusiveRange(48, 75));
  });

  test('a mere contact shows once an hour', () {
    report([fix()]);
    var changes = 0;
    for (var minute = 0; minute < 6 * 60; minute += 2) {
      wait(const Duration(minutes: 2));
      if (report()) changes++;
    }
    expect(changes, 6);
  });

  test('so does that of a paused phone', () {
    report([fix()]);
    service.pause(
      mia.id,
      duration: const Duration(hours: 9),
      byMember: mama.id,
    );
    var changes = 0;
    for (var minute = 0; minute < 6 * 60; minute += 15) {
      wait(const Duration(minutes: 15));
      if (report()) changes++;
    }
    expect(changes, 6);
  });

  group('a move', () {
    test('shows at once, noise does not', () {
      expect(report([fix()]), isTrue);
      // Within the uncertainty of the two positions: the same spot.
      wait(const Duration(minutes: 2));
      expect(report([fix(north: 38, acc: 40)]), isFalse);
      wait(const Duration(minutes: 2));
      expect(report([fix(north: 25)]), isFalse);
      wait(const Duration(minutes: 2));
      expect(report([fix(north: 35)]), isTrue);
      wait(const Duration(minutes: 2));
      expect(report([fix(north: 200, acc: 60)]), isTrue);
      expect(shown().latitude, closeTo(home.$1 + 200 / 111195, 1e-6));
    });

    test('on cell positions only, as in a train', () {
      report([fix(acc: 1500)]);
      for (var i = 1; i <= 5; i++) {
        wait(const Duration(minutes: 2));
        expect(report([fix(north: i * 3000.0, acc: 1500)]), isTrue);
      }
    });

    test('a much better position replaces a poor one', () {
      report([fix(acc: 200)]);
      wait(const Duration(minutes: 2));
      expect(report([fix(north: 90, acc: 12)]), isTrue);
      expect(shown().accuracy, 12);
    });
  });

  test('place, battery, pause and another phone show at once', () {
    app.records.writeAsServer([
      SyncRecord(
        collection: Collections.places,
        id: 'home',
        data: Place(
          id: 'home',
          name: 'Zuhause',
          latitude: home.$1,
          longitude: home.$2,
          radius: 100,
          notifyMemberIds: [mama.id],
        ).toData(),
        updatedAt: 0,
      ),
    ]);
    report([fix(north: 400, acc: 200)]);
    wait(const Duration(minutes: 2));
    // Not farther than the uncertainty, but the place knows.
    expect(report([fix(north: 90, acc: 190)]), isTrue);
    expect(shown().placeId, 'home');

    wait(const Duration(minutes: 2));
    report([fix(battery: 16)]);
    wait(const Duration(minutes: 2));
    expect(report([fix(battery: 16)]), isFalse);
    wait(const Duration(minutes: 2));
    expect(report([fix(battery: 15)]), isTrue, reason: 'low from here on');
    expect(shown().battery, 15);

    service.pause(mia.id, byMember: mama.id);
    expect(shown().state, SharingState.paused);
    service.resume(mia.id);
    wait(const Duration(minutes: 2));
    report([fix()]);
    expect(shown().state, SharingState.active);

    wait(const Duration(minutes: 2));
    expect(report([fix()], 's:2'), isTrue);
    expect(shown().device, 'Tablet');
    expect(shown().otherDevice, 'Pixel');
  });

  group('silence', () {
    test('counts from the last report, not from the one shown', () {
      report([fix()]);
      for (var minute = 0; minute < 50; minute += 2) {
        wait(const Duration(minutes: 2));
        report();
      }
      final last = now.toUtc();
      expect(shown().lastContact!.isBefore(last), isTrue);

      // The family sees the exact time once the phone has gone quiet.
      wait(const Duration(minutes: 119));
      service.followClock();
      expect(shown().lastContact!.isBefore(last), isTrue);
      wait(const Duration(minutes: 1));
      expect(service.followClock(), isTrue);
      expect(shown().lastContact!.isAtSameMomentAs(last), isTrue);
      expect(shown().latitude, home.$1);
      expect(service.followClock(), isFalse);
    });

    test('is told after exactly two days, once', () {
      report([fix()]);
      wait(const Duration(minutes: 50));
      report();
      final last = now.toUtc();
      wait(const Duration(hours: 47, minutes: 30));
      expect(service.newlySilent(), isEmpty);
      wait(const Duration(minutes: 30));
      final (member, since) = service.newlySilent().single;
      expect(member.id, mia.id);
      expect(since.isAtSameMomentAs(last), isTrue);
      wait(const Duration(hours: 1));
      expect(service.newlySilent(), isEmpty);
      // A report ends it; the next silence is told again.
      report([fix()]);
      expect(service.newlySilent(), isEmpty);
      wait(const Duration(hours: 48));
      expect(service.newlySilent(), hasLength(1));
    });

    test('told before the update is not told again', () {
      report([fix()]);
      final published = now.toUtc();
      wait(const Duration(minutes: 4));
      report();
      wait(const Duration(hours: 50));
      app.db.execute('INSERT INTO settings (key, value) VALUES (?, ?)', [
        'locationSilent',
        jsonEncode({mia.id: published.millisecondsSinceEpoch}),
      ]);
      expect(service.newlySilent(), isEmpty);
    });
  });
}
