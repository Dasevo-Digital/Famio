import 'package:famio/src/data/concerns.dart';
import 'package:famio/src/data/day_preview.dart';
import 'package:famio/src/data/deadlines.dart';
import 'package:famio/src/data/family_data.dart';
import 'package:famio/src/data/family_extras.dart';
import 'package:famio/src/data/loans.dart';
import 'package:famio/src/data/week_preview.dart';
import 'package:famio/src/reminders/reminder_service.dart';
import 'package:famio_client/famio_client.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// What is assigned to somebody else reminded nobody: without a server,
/// where this is the only device, and for somebody who has left the family
/// (#693).
void main() {
  setUpAll(() => initializeDateFormatting('de'));
  TestWidgetsFlutterBinding.ensureInitialized();

  const mama = FamilyMember(id: 'm', username: 'mama', displayName: 'Mama');
  const papa = FamilyMember(id: 'p', username: 'papa', displayName: 'Papa');
  const ben = FamilyMember(
    id: 'b',
    username: 'ben',
    displayName: 'Ben',
    role: MemberRole.child,
  );

  SyncEngine alone() => SyncEngine(
    store: LocalStore.open(':memory:'),
    api: FamioApiClient.local(),
    memberId: 'm',
  )..setLocalMembers(const [mama, papa, ben]);

  /// With a server; [members] as the last sync brought them.
  SyncEngine served({
    String me = 'm',
    String members =
        '[{"id":"m","username":"mama","displayName":"Mama"},'
        '{"id":"p","username":"papa","displayName":"Papa"},'
        '{"id":"b","username":"ben","displayName":"Ben","role":"child"}]',
  }) => SyncEngine(
    store: LocalStore.open(':memory:')..setMeta('members', members),
    api: FamioApiClient('localhost:1'),
    memberId: me,
  );

  final now = DateTime.now();
  final day = DateTime(now.year, now.month, now.day + 2);

  /// One of each, for [kid] and [partner].
  void fill(SyncEngine e, {String? kid, String? partner}) => e
    ..saveEvent(
      CalendarEvent(
        id: 'e',
        title: 'Fußball',
        memberIds: [?kid],
        bringerId: partner,
        start: DateTime(day.year, day.month, day.day, 16),
        end: DateTime(day.year, day.month, day.day, 17),
        reminderMinutes: 60,
      ),
    )
    ..saveTask(
      Task(
        id: 't',
        title: 'Turnbeutel waschen',
        assigneeIds: [?kid],
        due: day,
        remindAt: DateTime(day.year, day.month, day.day, 18),
      ),
    )
    ..saveRoutine(
      Routine(
        id: 'r',
        title: 'Abendroutine',
        memberId: kid,
        time: '19:00',
        steps: const [RoutineStep(id: 's', title: 'Zähne putzen')],
      ),
    )
    ..saveLoan(
      Loan(id: 'l', title: 'Bohrmaschine', memberId: partner, due: day),
    )
    ..saveSubscription(
      Subscription(
        id: 'a',
        name: 'Musik',
        cents: 999,
        start: day,
        memberId: partner,
        remindDays: 1,
      ),
    )
    ..saveDeadline(
      Deadline(
        id: 'd',
        title: 'Handyvertrag',
        due: DateTime(day.year, day.month, day.day + 7),
        leadDays: 7,
        assigneeId: partner,
      ),
    );

  /// The titles this device plans, each once.
  Future<Set<String>> planned(SyncEngine engine) async {
    const channel = MethodChannel('dexterous.com/flutter/local_notifications');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final titles = <String>{};
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    IOSFlutterLocalNotificationsPlugin.registerWith();
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'zonedSchedule') {
        titles.add('${(call.arguments as Map)['title']}');
      }
      return switch (call.method) {
        'pendingNotificationRequests' || 'getActiveNotifications' => const [],
        'zonedSchedule' || 'cancel' => null,
        _ => true,
      };
    });
    SharedPreferences.setMockInitialValues({});
    final reminders = (await ReminderService.create(
      await SharedPreferences.getInstance(),
    ))!;
    reminders
      ..signingKey = (() async => '0f' * 32)
      ..weekPreview = (() => false)
      ..attach(engine);
    await Future<void>.delayed(const Duration(milliseconds: 400));
    reminders.detach();
    messenger.setMockMethodCallHandler(channel, null);
    debugDefaultTargetPlatformOverride = null;
    return titles;
  }

  group('without a server', () {
    test('this device reminds of what the others have to do, and says of '
        'whom', () async {
      final engine = alone();
      fill(engine, kid: 'b', partner: 'p');
      final titles = await planned(engine);
      expect(
        titles,
        containsAll([
          'Ben: Fußball',
          'Papa: 🚗 Bringen: Fußball',
          'Ben: Turnbeutel waschen',
          contains('Ben: '),
        ]),
      );
      for (final what in [
        'Abendroutine',
        'Papa: Bohrmaschine',
        'Papa: Handyvertrag',
        'Papa: Musik',
      ]) {
        expect(titles, contains(contains(what)), reason: what);
      }
    });

    test(
      'for nobody or oneself there is no name, and once is enough',
      () async {
        final engine = alone();
        fill(engine);
        final titles = await planned(engine);
        expect(titles, containsAll(['Fußball', 'Turnbeutel waschen']));
        expect(titles.where((t) => t.contains('Abendroutine')), hasLength(1));
        expect(titles.where((t) => t.contains(': Fußball')), isEmpty);
        engine.saveEvent(engine.events.single.copyWith(memberIds: ['m', 'b']));
        expect(await planned(engine), contains('Fußball'));
      },
    );

    test('the previews have it too', () {
      final engine = alone();
      fill(engine, kid: 'b', partner: 'p');
      final body = buildDayPreview(engine, day)!.body;
      expect(body, contains('Ben: Fußball'));
      expect(body, contains('Ben: Turnbeutel waschen'));
      final monday = DateTime(day.year, day.month, day.day - day.weekday + 1);
      expect(buildWeekPreview(engine, monday)!.body, contains('Ben: Fußball'));
    });

    test('a confidential appointment stays neutral', () {
      final engine = alone()
        ..saveEvent(
          CalendarEvent(
            id: 'e',
            title: 'Beratung',
            memberIds: const ['b'],
            confidential: true,
            start: DateTime(day.year, day.month, day.day, 16),
            end: DateTime(day.year, day.month, day.day, 17),
          ),
        );
      final body = buildDayPreview(engine, day)!.body;
      expect(body, isNot(contains('Beratung')));
      expect(body, isNot(contains('Ben')));
    });
  });

  group('with a server', () {
    test('what the others have to do stays theirs', () async {
      final engine = served();
      fill(engine, kid: 'b', partner: 'p');
      expect(await planned(engine), isEmpty);
      expect(buildDayPreview(engine, day), isNull);
    });

    test('somebody who left the family: up to the adults', () async {
      final engine = served();
      fill(engine, kid: 'gone', partner: 'gone');
      final titles = await planned(engine);
      expect(titles, containsAll(['Fußball', 'Turnbeutel waschen']));
      expect(titles, contains(contains('Handyvertrag')));
      expect(titles, contains(contains('Bohrmaschine')));
      expect(titles, contains(contains('Musik')));
      expect(buildDayPreview(engine, day), isNotNull);
    });

    test('not to a child, and not while the members are unknown', () {
      expect(served(me: 'b').concernsMe(['gone']), isFalse);
      expect(served(members: '[]').concernsMe(['gone']), isFalse);
      expect(served().concernsMe(['gone', 'p']), isFalse);
      expect(served().concernsMe(['gone', 'm']), isTrue);
      expect(served().concernsMe([null]), isTrue);
    });
  });
}
