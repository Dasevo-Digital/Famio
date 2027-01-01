// Famio without a server books the weekly pocket money itself (#727): at the
// start, when it comes back and at midnight, never twice, and never where a
// server does it.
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

  SyncEngine local() =>
      SyncEngine(
        store: LocalStore.open(':memory:'),
        api: FamioApiClient.local(),
        memberId: 'local-me',
      )..setLocalMembers(const [
        FamilyMember(id: 'local-me', username: 'ich', displayName: 'Ich'),
        kid,
      ]);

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

  int bookOn(SyncEngine e, DateTime now) =>
      withClock(Clock.fixed(now), () => PocketMoney.book(e));

  test('each payday once, with the time of a server booking', () {
    final engine = local()..saveAllowance(weekly(DateTime(2026, 12, 4)));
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
    final engine = local()..saveAllowance(weekly(DateTime(2026, 12, 4)));
    bookOn(engine, DateTime(2026, 12, 12));
    engine.deleteMoneyEntry('allow-local-kid-2026-12-05');
    engine.saveAllowance(weekly(DateTime(2026, 12, 4), cents: 300));
    expect(bookOn(engine, DateTime(2026, 12, 20)), 1);
    expect(days(engine), ['2026-12-19', '2026-12-12']);
    expect(engine.moneyBalance(kid.id), 500);
  });

  test('a holiday that pauses it is left out for good', () {
    final engine = local()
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
    final engine = local()..saveAllowance(weekly(DateTime(2026, 1, 1)));
    expect(bookOn(engine, DateTime(2026, 12, 18)), 8);
    expect(days(engine).last, '2026-10-24');
  });

  test('without an amount, or for someone no longer here: nothing', () {
    final engine = local()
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

    Future<AppState> started() async {
      final state = AppState();
      states.add(state);
      await state.init();
      return state;
    }

    test('books at the start, and a deleted one does not come back, also '
        'after a backup was restored', () async {
      final today = DateTime.now();
      DateTime back(int days) =>
          DateTime(today.year, today.month, today.day - days);
      // Set four weeks ago, paid yesterday and the weeks before.
      final state = await started();
      await state.startLocal(displayName: 'Marie');
      state.saveLocalMember(kid);
      state.engine!.saveAllowance(weekly(back(27), payday: back(1).weekday));
      await state.debugClose();

      final again = await started();
      expect(days(again.engine!), [
        for (final d in [1, 8, 15, 22]) dayKey(back(d)),
      ]);
      again.engine!.deleteMoneyEntry('allow-local-kid-${dayKey(back(8))}');
      final backup = '${dir.path}/sicherung.${LocalBackup.extension}';
      await again.writeLocalBackup(backup, 'sehr geheim');
      // Written after the backup: gone with it, and paid again as due.
      again.engine!.deleteMoneyEntry('allow-local-kid-${dayKey(back(1))}');
      await again.debugClose();

      final third = await started();
      expect(days(third.engine!), [
        for (final d in [15, 22]) dayKey(back(d)),
      ]);
      await third.restoreLocalBackup(backup, 'sehr geheim');
      expect(days(third.engine!), [
        for (final d in [1, 15, 22]) dayKey(back(d)),
      ]);
    });
  });
}
