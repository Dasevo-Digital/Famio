// Open wishes keep the points they ask for: a child sees what is set aside
// and cannot wish for more than is left (#377), nor can adults spend it for
// the child (#590).
import 'dart:convert';

import 'package:famio/src/app.dart';
import 'package:famio/src/app_state.dart';
import 'package:famio/src/data/family_extras.dart';
import 'package:famio/src/l10n.dart';
import 'package:famio/src/screens/chores_screens.dart';
import 'package:famio_client/famio_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

const mama = FamilyMember(id: 'm1', username: 'mama', displayName: 'Mama');
const lina = FamilyMember(
  id: 'k1',
  username: 'lina',
  displayName: 'Lina',
  role: MemberRole.child,
);

void main() {
  setUpAll(() => initializeDateFormatting('de'));

  late SyncEngine engine;

  PointEntry points(String id, int points, {bool open = false}) => PointEntry(
    id: id,
    memberId: lina.id,
    points: points,
    title: open ? '🎮 Spiel' : 'Fleißig',
    kind: open ? PointKind.reward : PointKind.bonus,
    at: DateTime.now(),
    status: open ? PointStatus.pending : PointStatus.approved,
  );

  /// Lina's app (or that of [me]) with [entries] and a reward of [cost]
  /// points.
  Future<void> boot(
    WidgetTester tester,
    List<PointEntry> entries, {
    required int cost,
    FamilyMember me = lina,
  }) async {
    tester.view.physicalSize = const Size(1400, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    engine = SyncEngine(
      store: LocalStore.open(':memory:')
        ..setMeta(
          'members',
          jsonEncode([
            for (final m in [mama, lina]) m.toJson(),
          ]),
        ),
      api: FamioApiClient('localhost:1'),
      memberId: me.id,
    );
    for (final e in entries) {
      engine.put(Collections.pointEntries, e.id, e.toData());
    }
    engine.put(
      Collections.rewards,
      'r1',
      Reward(id: 'r1', title: 'Kino', emoji: '🎬', cost: cost).toData(),
    );
    final state = AppState();
    await state.init();
    state
      ..me = me
      ..engine = engine;
    await tester.pumpWidget(FamioApp(state: state));
    await tester.pump();
    tester
        .state<NavigatorState>(find.byType(Navigator).first)
        .push(MaterialPageRoute<void>(builder: (_) => const ChoresScreen()));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text(tr.choresTabRewards).last);
    await tester.pump(const Duration(seconds: 1));
  }

  int openWishes() => engine.pendingPoints.length;

  test('what is left to wish for', () {
    final entries = [
      points('p1', 20),
      points('w1', -15, open: true),
      // A done chore waiting for the parents earns nothing yet.
      PointEntry(
        id: 'c1',
        memberId: lina.id,
        points: 3,
        title: 'Tisch',
        kind: PointKind.chore,
        at: DateTime.now(),
        status: PointStatus.pending,
      ),
      // Declined wishes keep nothing.
      PointEntry(
        id: 'w0',
        memberId: lina.id,
        points: -20,
        title: 'Eis',
        kind: PointKind.reward,
        at: DateTime.now(),
        status: PointStatus.rejected,
      ),
    ];
    expect(PointEntry.available(entries, lina.id), 5);
    expect(PointEntry.available(entries, lina.id, except: 'w1'), 20);
    expect(PointEntry.available(entries, mama.id), 0);
  });

  testWidgets('a wish beyond what open wishes leave is not sent', (
    tester,
  ) async {
    await boot(tester, [
      points('p1', 20),
      points('w1', -20, open: true),
    ], cost: 20);
    // The balance next to "Du hast" and what the reward costs.
    expect(find.text('⭐ 20'), findsNWidgets(2));
    expect(find.text(tr.rewardsPointsReserved(20)), findsOneWidget);
    expect(engine.availablePoints(lina.id), 0);
    await tester.tap(find.text(tr.rewardsRedeem));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text(tr.rewardsNeedPointsWishesOpen(20, 20)), findsOneWidget);
    expect(find.text(tr.rewardsWish), findsNothing, reason: 'no dialog');
    expect(openWishes(), 1);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('within what is left a wish goes out', (tester) async {
    await boot(tester, [
      points('p1', 20),
      points('w1', -5, open: true),
    ], cost: 10);
    expect(find.text(tr.rewardsPointsReserved(5)), findsOneWidget);
    await tester.tap(find.text(tr.rewardsRedeem));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text(tr.rewardsWish));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text(tr.rewardsWishSent), findsOneWidget);
    expect(openWishes(), 2);
    expect(engine.availablePoints(lina.id), 5);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('without open wishes nothing is set aside', (tester) async {
    await boot(tester, [points('p1', 4)], cost: 10);
    expect(find.textContaining('vorgemerkt'), findsNothing);
    await tester.tap(find.text(tr.rewardsRedeem));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text(tr.rewardsYouStillNeedPoints(6)), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
  });

  /// Mama redeems the reward for Lina.
  Future<void> redeemForLina(WidgetTester tester) async {
    await tester.tap(find.text(tr.rewardsRedeem));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(SimpleDialog),
        matching: find.text('Lina'),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('adults do not spend what open wishes ask for', (tester) async {
    await boot(
      tester,
      [points('p1', 20), points('w1', -20, open: true)],
      cost: 20,
      me: mama,
    );
    await redeemForLina(tester);
    expect(find.text(tr.rewardsNameWishesOpen(0, 'Lina', 20)), findsOneWidget);
    expect(engine.pointBalance(lina.id), 20);
    // Granting the wish then leaves the account at zero, not below.
    engine.decidePoints(engine.pendingPoints.single, approve: true);
    expect(engine.pointBalance(lina.id), 0);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('adults redeem within what is left', (tester) async {
    await boot(
      tester,
      [points('p1', 20), points('w1', -5, open: true)],
      cost: 15,
      me: mama,
    );
    await redeemForLina(tester);
    expect(find.text(tr.rewardsTitleRedeemed('Kino')), findsOneWidget);
    expect(engine.pointBalance(lina.id), 5);
    expect(engine.availablePoints(lina.id), 0);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('adults: without open wishes the balance counts', (tester) async {
    await boot(tester, [points('p1', 4)], cost: 10, me: mama);
    await redeemForLina(tester);
    expect(find.text(tr.rewardsNameOnlyHasBalance('Lina', 4)), findsOneWidget);
    expect(engine.pointBalance(lina.id), 4);
    await tester.pump(const Duration(seconds: 5));
  });

  /// Mama turns Lina's points into pocket money, as many as offered.
  Future<void> convert(WidgetTester tester) async {
    await tester.tap(find.text(tr.settingsAccount).last);
    await tester.pumpAndSettle();
    final chip = find.widgetWithText(ActionChip, tr.choresRedeemPoints);
    if (chip.evaluate().isEmpty) {
      await tester.tap(find.text('Lina').last);
      await tester.pumpAndSettle();
    }
    await tester.ensureVisible(chip);
    await tester.tap(chip);
    await tester.pumpAndSettle();
  }

  testWidgets('pocket money for points leaves the open wishes theirs', (
    tester,
  ) async {
    await boot(
      tester,
      [points('p1', 20), points('w1', -15, open: true)],
      cost: 10,
      me: mama,
    );
    engine.saveAllowance(
      Allowance(memberId: lina.id, since: DateTime(2026), centsPerPoint: 10),
    );
    await tester.pumpAndSettle();
    await convert(tester);
    // Five of the twenty are free: that much is offered.
    expect(find.text('= ${formatEuro(50)}'), findsOneWidget);
    await tester.tap(find.text(tr.choresRedeem).last);
    await tester.pumpAndSettle();
    expect(engine.pointBalance(lina.id), 15);
    engine.decidePoints(engine.pendingPoints.single, approve: true);
    expect(engine.pointBalance(lina.id), 0);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('another payday counts from today, another amount does not '
      '(#358)', (tester) async {
    await boot(tester, [points('p1', 4)], cost: 10, me: mama);
    final saturday = Allowance(
      memberId: lina.id,
      weeklyCents: 500,
      since: DateTime(2026),
    );
    engine.saveAllowance(saturday);
    await tester.pumpAndSettle();
    await tester.tap(find.text(tr.settingsAccount).last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Lina').last);
    await tester.pumpAndSettle();
    Future<Allowance> change(Future<void> Function() edit) async {
      final settings = find.widgetWithText(ActionChip, tr.choresSetPocketMoney);
      await tester.ensureVisible(settings);
      await tester.tap(settings);
      await tester.pumpAndSettle();
      await edit();
      await tester.tap(find.widgetWithText(FilledButton, tr.commonSave));
      await tester.pumpAndSettle();
      return Allowance.fromRecord(
        engine.record(Collections.allowances, lina.id)!,
      );
    }

    final more = await change(
      () => tester.enterText(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(TextField).first,
        ),
        '6',
      ),
    );
    expect((more.weeklyCents, more.since), (600, DateTime(2026)));
    final friday = await change(
      () => tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(ChoiceChip).at(4),
        ),
      ),
    );
    final today = DateTime.now();
    expect(friday.payday, DateTime.friday);
    expect(friday.since, DateTime(today.year, today.month, today.day));
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('no pocket money when wishes ask for all points', (tester) async {
    await boot(
      tester,
      [points('p1', 20), points('w1', -20, open: true)],
      cost: 10,
      me: mama,
    );
    engine.saveAllowance(
      Allowance(memberId: lina.id, since: DateTime(2026), centsPerPoint: 10),
    );
    await tester.pumpAndSettle();
    await convert(tester);
    expect(find.text(tr.rewardsNameWishesOpen(0, 'Lina', 20)), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
    expect(engine.pointBalance(lina.id), 20);
    await tester.pump(const Duration(seconds: 5));
  });
}
