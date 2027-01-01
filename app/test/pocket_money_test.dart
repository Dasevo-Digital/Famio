// Famio without a server books the weekly pocket money itself (#727): at the
// start, when it comes back and at midnight, never twice, never for the time
// before it did so, and never where a server does it.
import 'dart:io';

import 'package:clock/clock.dart';
import 'package:famio/src/app_state.dart';
import 'package:famio/src/data/family_extras.dart';
import 'package:famio/src/data/pocket_money.dart';
import 'package:famio_client/famio_client.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const kid = FamilyMember(
    id: 'local-kid',
    username: 'lena',
    displayName: 'Lena',
    role: MemberRole.child,
  );

  int bookOn(SyncEngine e, DateTime now) =>
      withClock(Clock.fixed(now), () => PocketMoney.book(e));

  /// Opened on [since] for the first time with pocket money booked here; null:
  /// not yet.
  SyncEngine local({DateTime? since}) {
    final engine = SyncEngine(
      store: LocalStore.open(':memory:'),
      api: FamioApiClient.local(),
      memberId: 'local-me',
    );
    engine.setLocalMembers(const [
      FamilyMember(id: 'local-me', username: 'ich', displayName: 'Ich'),
      kid,
    ]);
    if (since != null) expect(bookOn(engine, since), 0);
    return engine;
  }

  Allowance weekly(
    DateTime since, {
    int cents = 200,
    int payday = DateTime.saturday,
  }) => Allowance(
    memberId: kid.id,
    weeklyCents: cents,
    payday: payday,
    since: since,
  );

  List<String> days(SyncEngine e) => [
    for (final m in e.moneyOf(kid.id)) dayKey(m.at),
  ];

  test('each payday once, with the time of a server booking', () {
    final engine = local(since: DateTime(2026, 12, 4))
      ..saveAllowance(weekly(DateTime(2026, 12, 4)));
    // Friday evening, a week and a bit later; then the next day.
    expect(bookOn(engine, DateTime(2026, 12, 18, 20)), 2);
    expect(bookOn(engine, DateTime(2026, 12, 18, 21)), 0);
    expect(bookOn(engine, DateTime(2026, 12, 19, 0, 1)), 1);
    expect(days(engine), ['2026-12-19', '2026-12-12', '2026-12-05']);
    expect(engine.moneyBalance(kid.id), 600);
    final entry = engine.moneyOf(kid.id).last;
    expect(entry.id, 'allow-local-kid-2026-12-05');
    expect(entry.at, DateTime(2026, 12, 5, 8));
    expect((entry.kind, entry.note), (MoneyKind.allowance, ''));
  });

  test('a deleted booking stays deleted, another amount pays on', () {
    final engine = local(since: DateTime(2026, 12, 4))
      ..saveAllowance(weekly(DateTime(2026, 12, 4)));
    bookOn(engine, DateTime(2026, 12, 12));
    engine.deleteMoneyEntry('allow-local-kid-2026-12-05');
    engine.saveAllowance(weekly(DateTime(2026, 12, 4), cents: 300));
    expect(bookOn(engine, DateTime(2026, 12, 20)), 1);
    expect(days(engine), ['2026-12-19', '2026-12-12']);
    expect(engine.moneyBalance(kid.id), 500);
  });

  test('a holiday that pauses it is left out for good', () {
    final engine = local(since: DateTime(2026, 12, 4))
      ..saveAllowance(weekly(DateTime(2026, 12, 4)))
      ..saveVacation(
        Vacation(
          id: 'v',
          from: DateTime(2026, 12, 11),
          to: DateTime(2026, 12, 13),
          allowance: true,
        ),
      );
    expect(bookOn(engine, DateTime(2026, 12, 19)), 2);
    engine.deleteVacation('v');
    expect(bookOn(engine, DateTime(2026, 12, 20)), 0);
    expect(days(engine), ['2026-12-19', '2026-12-05']);
  });

  test('nobody opened Famio for long: at most eight weeks', () {
    final engine = local(since: DateTime(2026))
      ..saveAllowance(weekly(DateTime(2026)));
    expect(bookOn(engine, DateTime(2026, 12, 18)), 8);
    expect(days(engine).last, '2026-10-24');
  });

  test('without an amount, or for someone no longer here: nothing', () {
    final engine = local(since: DateTime(2026, 12, 4))
      ..saveAllowance(weekly(DateTime(2026, 12, 4), cents: 0));
    expect(bookOn(engine, DateTime(2026, 12, 20)), 0);
    engine
      ..saveAllowance(weekly(DateTime(2026, 12, 4)))
      ..setLocalMembers([engine.members.first]);
    expect(bookOn(engine, DateTime(2026, 12, 20)), 0);
  });

  test('with a server the app books nothing', () {
    final engine = SyncEngine(
      store: LocalStore.open(':memory:')
        ..setMeta(
          'members',
          '[{"id":"local-kid","username":"lena","displayName":"Lena"}]',
        ),
      api: FamioApiClient('localhost:1'),
      memberId: 'mama',
    );
    addTearDown(engine.dispose);
    engine.saveAllowance(weekly(DateTime(2026, 12, 4)));
    expect(bookOn(engine, DateTime(2026, 12, 20)), 0);
    final booker = PocketMoney()..attach(engine);
    addTearDown(booker.stop);
    expect(engine.moneyOf(kid.id), isEmpty);
  });

  test('nothing for the time before the first start with it', () {
    // Set four weeks ago, booked by hand since.
    Allowance old() => weekly(DateTime(2026, 12, 5));
    final engine = local()..saveAllowance(old());
    expect(bookOn(engine, DateTime(2027, 1, 3)), 0);
    // Not opened for three weeks.
    expect(bookOn(engine, DateTime(2027, 1, 24)), 3);
    expect(days(engine), ['2027-01-23', '2027-01-16', '2027-01-09']);
    // The day itself counts.
    final saturday = local()..saveAllowance(old());
    expect(bookOn(saturday, DateTime(2027, 1, 2)), 1);
    // Noted although nobody gets any yet.
    final later = local();
    expect(bookOn(later, DateTime(2027, 1, 3)), 0);
    later.saveAllowance(old());
    expect(bookOn(later, DateTime(2027, 1, 10)), 1);
  });

  test('a clock that was far ahead holds nothing back', () {
    final engine = local(since: DateTime(2031))
      ..saveAllowance(weekly(DateTime(2026, 12, 5)));
    expect(bookOn(engine, DateTime(2027, 1, 3)), 0);
    expect(bookOn(engine, DateTime(2027, 1, 10)), 1);
  });

  testWidgets('midnight comes while Famio stays open', (tester) async {
    final now = clock.now();
    final tomorrow = DateTime(now.year, now.month, now.day + 1);
    final engine = local()
      ..saveAllowance(
        weekly(
          DateTime(now.year, now.month, now.day),
          payday: tomorrow.weekday,
        ),
      );
    final booker = PocketMoney()..attach(engine);
    expect(days(engine), isEmpty);
    await tester.pump(
      tomorrow.difference(now) - const Duration(milliseconds: 1),
    );
    expect(days(engine), isEmpty);
    await tester.pump(const Duration(seconds: 2));
    expect(days(engine), [dayKey(tomorrow)]);
    booker.stop();
    await tester.pump(const Duration(days: 8));
    expect(days(engine), hasLength(1));
  });

  testWidgets('set for today: booked within the hour', (tester) async {
    final engine = local();
    final booker = PocketMoney()..attach(engine);
    addTearDown(booker.stop);
    final now = clock.now();
    final today = DateTime(now.year, now.month, now.day);
    engine.saveAllowance(weekly(today, payday: today.weekday));
    await tester.pump();
    expect(days(engine), isEmpty);
    await tester.pump(const Duration(hours: 1, seconds: 1));
    expect(days(engine), [dayKey(today)]);
    // Nobody gets any more: nothing waits (the test would say so).
    engine.saveAllowance(weekly(today, cents: 0));
    await tester.pump();
  });

  group('the app', () {
    late Directory dir;
    final states = <AppState>[];
    setUp(() {
      dir = Directory.systemTemp.createTempSync('famio_pocket_');
      AppState.debugSupportDir = dir.path;
      SharedPreferences.setMockInitialValues({'language': 'de'});
      FlutterSecureStorage.setMockInitialValues({});
    });
    tearDown(() async {
      for (final state in states) {
        await state.debugClose();
      }
      states.clear();
      AppState.debugSupportDir = null;
      dir.deleteSync(recursive: true);
    });

    /// On [day], as everything else of these tests.
    Future<T> on<T>(DateTime day, Future<T> Function() action) =>
        withClock(Clock.fixed(day), action);

    Future<AppState> started(DateTime day) => on(day, () async {
      final state = AppState();
      states.add(state);
      await state.init();
      return state;
    });

    /// Set up by an app that booked nothing: pocket money on Saturdays.
    Future<void> before() async {
      final day = DateTime(2026, 12, 5, 10);
      final state = await started(day);
      await on(day, () => state.startLocal(displayName: 'Marie'));
      state.saveLocalMember(kid);
      state.engine!
        ..saveAllowance(weekly(day))
        ..store.setMeta(PocketMoneyDue.fromKey, null);
      await state.debugClose();
    }

    test('starts with the update, goes on after a while away, and a deleted '
        'booking does not come back', () async {
      await before();
      final updated = await started(DateTime(2027, 1, 3, 10));
      expect(days(updated.engine!), isEmpty);
      await updated.debugClose();

      final later = await started(DateTime(2027, 1, 24, 10));
      expect(days(later.engine!), ['2027-01-23', '2027-01-16', '2027-01-09']);
      later.engine!.deleteMoneyEntry('allow-local-kid-2027-01-16');
      await later.debugClose();

      final again = await started(DateTime(2027, 1, 24, 11));
      expect(days(again.engine!), ['2027-01-23', '2027-01-09']);
    });

    for (final noted in [true, false]) {
      test(
        'a backup ${noted ? 'takes along since when' : 'from before: from '
                  'the day of the restore on'}',
        () async {
          await before();
          await (await started(DateTime(2027, 1, 3, 10))).debugClose();
          final state = await started(DateTime(2027, 1, 24, 10));
          state.engine!.deleteMoneyEntry('allow-local-kid-2027-01-16');
          if (!noted) state.engine!.store.setMeta(PocketMoneyDue.fromKey, null);
          final backup = '${dir.path}/sicherung.${LocalBackup.extension}';
          await state.writeLocalBackup(backup, 'sehr geheim');
          await state.resetLocal();
          expect(state.signedIn, isFalse);

          // Two paydays later, on a Sunday.
          final sunday = DateTime(2027, 2, 7, 10);
          final fresh = await started(sunday);
          await on(
            sunday,
            () => fresh.restoreLocalBackup(backup, 'sehr geheim'),
          );
          final kept = ['2027-01-23', '2027-01-09'];
          expect(days(fresh.engine!), [
            if (noted) ...['2027-02-06', '2027-01-30'],
            ...kept,
          ]);
          await fresh.debugClose();
          final next = await started(DateTime(2027, 2, 14, 10));
          expect(days(next.engine!), [
            '2027-02-13',
            if (noted) ...['2027-02-06', '2027-01-30'],
            ...kept,
          ]);
        },
      );
    }
  });
}
