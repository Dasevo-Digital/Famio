import 'dart:io';

import 'package:famio_server/famio_server.dart';
import 'package:famio_shared/famio_shared.dart';
import 'package:test/test.dart';

/// An appointment's reminders as the server keeps them (#345): within a
/// year of the start, and what an older app changed counts alone.
void main() {
  late FamioServerApp app;
  late FamilyMember mama, mia;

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
  });
  tearDown(() async {
    await app.close();
    Directory(app.dataDir).deleteSync(recursive: true);
  });

  final start = DateTime.utc(2026, 12, 10, 9);
  var at = 1;

  void write(FamilyMember who, Map<String, Object?> data) {
    expect(
      app.records.writeAs(who.id, [
        SyncRecord(
          collection: Collections.events,
          id: 'zahn',
          data: data,
          updatedAt: at++,
        ),
      ]),
      isEmpty,
    );
  }

  Map<String, Object?> stored() =>
      app.records.get(Collections.events, 'zahn')!.data;

  Map<String, Object?> event(List<int> reminders) => CalendarEvent(
    id: 'zahn',
    title: 'Zahnarzt',
    start: start,
    end: start.add(const Duration(hours: 1)),
    reminders: reminders,
  ).toData();

  test('values beyond a year of the start are left out, the appointment '
      'stays', () {
    // A child's app (or anything else) sends a reminder 285,000 years
    // before the start, as list and as the single field.
    write(mia, {
      ...event(const []),
      'reminders': [150000000000, 60, -600000],
      'reminderMinutes': 150000000000,
    });
    expect(stored()['title'], 'Zahnarzt');
    expect(stored()['reminders'], [60]);
    expect(stored()['reminderMinutes'], 60);
    // A single field alone, too far: no reminder.
    write(
      mama,
      {...event(const []), 'reminders': null, 'reminderMinutes': -150000000000}
        ..remove('reminders'),
    );
    expect(stored()['reminderMinutes'], isNull);
    expect(
      CalendarEvent.fromRecord(
        app.records.get(Collections.events, 'zahn')!,
      ).reminders,
      isEmpty,
    );
  });

  test('an older app that changed its single reminder keeps the list it '
      'does not know: the changed one replaces it', () {
    write(mama, event(const [1440, 60]));
    // An app from 2.0.53 to 2.0.68 sets its reminder to 30 minutes: its
    // merge keeps the unknown list as it was.
    write(mama, {
      ...event(const [1440, 60]),
      'reminderMinutes': 30,
    });
    expect(stored()['reminders'], [30]);
    expect(stored()['reminderMinutes'], 30);
    // Set back to a day: the hour taken away does not come back.
    write(mama, {
      ...event(const [30]),
      'reminderMinutes': 1440,
    });
    expect(stored()['reminders'], [1440]);
    expect(
      CalendarEvent.fromRecord(
        app.records.get(Collections.events, 'zahn')!,
      ).reminders,
      [1440],
    );
    // Removed there: none.
    write(mama, {
      ...event(const [1440, 60]),
      'reminderMinutes': null,
    });
    expect(stored()['reminders'], isEmpty);
    expect(stored()['reminderMinutes'], isNull);
  });

  test('an app before #345 leaves out the list: kept while its reminder '
      'is unchanged', () {
    write(mama, event(const [1440, 60]));
    write(
      mama,
      {
        ...event(const [1440]),
      }..remove('reminders'),
    );
    expect(stored()['reminders'], [1440, 60]);
    write(
      mama,
      {
        ...event(const [15]),
      }..remove('reminders'),
    );
    expect(stored()['reminderMinutes'], 15);
    expect(
      CalendarEvent.fromRecord(
        app.records.get(Collections.events, 'zahn')!,
      ).reminders,
      [15],
    );
  });

  test('more than five: the five closest to the start', () {
    write(mama, {
      ...event(const []),
      'reminders': [20160, 10080, 1440, 120, 60, 15, -30],
      'reminderMinutes': 20160,
    });
    expect(stored()['reminders'], [1440, 120, 60, 15, -30]);
    expect(stored()['reminderMinutes'], 1440);
  });
}
