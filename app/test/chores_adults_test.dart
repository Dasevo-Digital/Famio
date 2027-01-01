// Chores of adults in a family with children, and of somebody who left
// (#726): they were nowhere to be seen and could not be ticked off.
import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:famio/src/app.dart';
import 'package:famio/src/app_state.dart';
import 'package:famio/src/data/family_extras.dart';
import 'package:famio/src/data/week_plan.dart';
import 'package:famio/src/data/year_review.dart';
import 'package:famio/src/design/components.dart';
import 'package:famio/src/l10n.dart';
import 'package:famio/src/screens/chores_screens.dart';
import 'package:famio/src/screens/kiosk_screen.dart';
import 'package:famio_client/famio_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

const mama = FamilyMember(id: 'm1', username: 'mama', displayName: 'Mama');
const papa = FamilyMember(id: 'm2', username: 'papa', displayName: 'Papa');
const lina = FamilyMember(
  id: 'k1',
  username: 'lina',
  displayName: 'Lina',
  role: MemberRole.child,
);
const fips = FamilyMember(
  id: 'k2',
  username: 'fips',
  displayName: 'Fips',
  role: MemberRole.child,
);
const wall = FamilyMember(
  id: 's1',
  username: 'wand',
  displayName: 'Wand',
  role: MemberRole.service,
);

void main() {
  setUpAll(() => initializeDateFormatting('de'));

  // A Monday.
  final day = DateTime(2027, 1, 4);
  DateTime on(int days) => DateTime(2027, 1, 4 + days);

  SyncEngine newEngine({
    FamilyMember me = mama,
    List<FamilyMember> members = const [mama, papa, lina, fips],
    LocalStore? store,
  }) => SyncEngine(
    store: (store ?? LocalStore.open(':memory:'))
      ..setMeta('members', jsonEncode([for (final m in members) m.toJson()])),
    api: FamioApiClient('localhost:1'),
    memberId: me.id,
  );

  Chore chore(
    String id,
    String title,
    List<String> members, {
    bool rotate = false,
  }) => Chore(
    id: id,
    title: title,
    points: 2,
    memberIds: members,
    rotate: rotate,
    start: day,
  );

  late SyncEngine engine;

  /// The app of [me] at noon of [day], or [now].
  Future<void> run(
    WidgetTester tester,
    Future<void> Function() body, {
    FamilyMember me = mama,
    List<FamilyMember> members = const [mama, papa, lina, fips],
    required void Function(SyncEngine e) seed,
    DateTime Function()? now,
  }) => withClock(
    Clock(now ?? () => day.add(const Duration(hours: 12))),
    () async {
      tester.view.physicalSize = const Size(1400, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({'tour.offered': true});
      FlutterSecureStorage.setMockInitialValues({});
      engine = newEngine(me: me, members: members);
      seed(engine);
      final state = AppState();
      await state.init();
      state
        ..me = me
        ..engine = engine;
      await tester.pumpWidget(FamioApp(state: state));
      await tester.pumpAndSettle();
      await body();
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpWidget(const SizedBox());
    },
  );

  Future<void> open(WidgetTester tester, Widget screen) async {
    tester
        .state<NavigatorState>(find.byType(Navigator).first)
        .push(MaterialPageRoute<void>(builder: (_) => screen));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }

  Finder check(String title) =>
      find.byWidgetPredicate((w) => w is RoundCheck && w.label == title);

  /// The line of [who] under "Heute" or in the accounts: name, then stars.
  Finder header(String who) =>
      find.ancestor(of: find.text(who), matching: find.byType(Row)).first;

  testWidgets('"Heute" shows an adult\'s chore; it earns no points', (
    tester,
  ) async {
    await run(
      tester,
      seed: (e) => e
        ..saveChore(chore('c1', 'Steuer', [mama.id]))
        ..saveChore(chore('c2', 'Füttern', [lina.id]))
        ..saveRoutine(
          const Routine(
            id: 'r',
            title: 'Abendrunde',
            steps: [RoutineStep(id: 's', title: 'Zähne')],
          ),
        ),
      () async {
        // The start page says what is open for her, without stars.
        final line = find.ancestor(
          of: find.text('Mama: 🧹 Steuer'),
          matching: find.byType(Row),
        );
        expect(line, findsWidgets);
        expect(
          find.descendant(of: line.first, matching: find.textContaining('⭐')),
          findsNothing,
        );

        await open(tester, const ChoresScreen());
        expect(check('Steuer'), findsOneWidget);
        // Papa has none.
        expect(find.text('Papa'), findsNothing);
        expect(
          find.descendant(
            of: header('Mama'),
            matching: find.textContaining('⭐'),
          ),
          findsNothing,
        );
        expect(
          find.descendant(
            of: header('Lina'),
            matching: find.textContaining('⭐'),
          ),
          findsOneWidget,
        );
        // The evening round for everybody stays with the children.
        expect(find.textContaining('Abendrunde'), findsNWidgets(2));
        expect(find.textContaining('+2 ⭐'), findsOneWidget);

        await tester.tap(check('Steuer'));
        await tester.pumpAndSettle();
        final done = engine.choreCompletion(
          engine.chores.singleWhere((c) => c.id == 'c1'),
          day,
        )!;
        expect((done.memberId, done.points), (mama.id, 0));
        expect(done.status, PointStatus.approved);
        expect(engine.pendingPoints, isEmpty);
        expect(engine.pointBalance(mama.id), 0);
        expect(find.text(tr.choresDone('')), findsOneWidget);
        // And back.
        await tester.tap(check('Steuer'));
        await tester.pumpAndSettle();
        expect(find.text(tr.choresDone('')), findsNothing);
      },
    );
  });

  testWidgets('taking turns with a parent: there every day', (tester) async {
    var days = 0;
    await run(
      tester,
      now: () => on(days).add(const Duration(hours: 12)),
      seed: (e) => e.saveChore(
        chore('c', 'Spülmaschine', [lina.id, papa.id], rotate: true),
      ),
      () async {
        for (days = 0; days < 4; days++) {
          final who = days.isEven ? 'Lina' : 'Papa';
          // Nobody touches it: the page moves on with the day (#724).
          await tester.pump(const Duration(minutes: 11));
          await tester.pumpAndSettle();
          expect(find.text('$who: 🧹 Spülmaschine'), findsOneWidget);
        }
      },
    );
  });

  testWidgets('somebody left: the chore is there every day', (tester) async {
    var days = 0;
    await run(
      tester,
      now: () => on(days).add(const Duration(hours: 12)),
      members: const [mama, papa, lina, fips],
      seed: (e) => e.saveChore(
        chore('c', 'Spülmaschine', [lina.id, 'gone', fips.id], rotate: true),
      ),
      () async {
        await open(tester, const ChoresScreen());
        for (days = 0; days < 6; days++) {
          await tester.pump(const Duration(minutes: 11));
          await tester.pumpAndSettle();
          expect(check('Spülmaschine'), findsOneWidget, reason: 'day $days');
        }
        // The list names who is left.
        await tester.tap(find.text(tr.sectionChores).last);
        await tester.pumpAndSettle();
        expect(find.textContaining('Lina → Fips'), findsOneWidget);
        expect(find.textContaining('?'), findsNothing);
      },
    );
  });

  testWidgets('nobody of them is left: anyone may', (tester) async {
    await run(
      tester,
      seed: (e) => e.saveChore(chore('c', 'Blumen', ['gone'])),
      () async {
        await open(tester, const ChoresScreen());
        expect(find.text(tr.shoppingEveryone), findsOneWidget);
        expect(check('Blumen'), findsOneWidget);
      },
    );
  });

  testWidgets('the editor: who left goes, the turns go on', (tester) async {
    // Day 2: Fips's turn.
    await run(
      tester,
      now: () => on(2).add(const Duration(hours: 12)),
      seed: (e) => e.saveChore(
        chore('c', 'Spülmaschine', [lina.id, 'gone', fips.id], rotate: true),
      ),
      () async {
        await open(tester, const ChoresScreen());
        await tester.tap(find.text('Spülmaschine'));
        await tester.pumpAndSettle();
        expect(find.text(tr.choresMembersGone), findsOneWidget);
        expect(find.text('1. Lina'), findsOneWidget);
        expect(find.text('2. Fips'), findsOneWidget);
        await tester.tap(find.text(tr.commonSave));
        await tester.pumpAndSettle();
        final saved = engine.chores.single;
        expect(saved.memberIds, [fips.id, lina.id]);
        expect(saved.rotate, isTrue);
        expect(
          [for (var d = 2; d < 6; d++) saved.assigneeOn(on(d))],
          [fips.id, lina.id, fips.id, lina.id],
        );
        // Nothing more to say the next time.
        await tester.tap(find.text('Spülmaschine'));
        await tester.pumpAndSettle();
        expect(find.text(tr.choresMembersGone), findsNothing);
        await tester.tap(find.text(tr.commonSave));
        await tester.pumpAndSettle();
        expect(engine.chores.single.start, saved.start);
      },
    );
  });

  testWidgets('the wall display: ticked off, nothing to confirm', (
    tester,
  ) async {
    await run(
      tester,
      me: wall,
      members: const [mama, papa, lina, fips, wall],
      seed: (e) => e
        ..saveChore(chore('c1', 'Steuer', [mama.id]))
        ..saveChore(chore('c2', 'Füttern', [lina.id])),
      () async {
        await open(tester, const KioskScreen());
        expect(find.text('Mama'), findsWidgets);
        await tester.tap(check('Steuer').first);
        await tester.tap(check('Füttern').first);
        await tester.pump(const Duration(seconds: 1));
        final parents = newEngine(store: engine.store);
        PointEntry? done(String id) => parents.choreCompletion(
          parents.chores.singleWhere((c) => c.id == id),
          day,
        );
        // The display may only ask; for Mama that is all there is to it.
        expect(done('c1')!.status, PointStatus.pending);
        expect(parents.awaitsDecision(done('c1')!), isFalse);
        expect(parents.pendingPoints.map((e) => e.memberId), [lina.id]);
        // It counts for the year like any other done chore.
        final review = yearReview(parents, done('c1')!.at.year);
        expect(review.choresDone, 1);
      },
    );
  });

  test('a child sees only their own, a family of adults as before', () {
    withClock(Clock.fixed(day), () {
      final kids = newEngine()..saveChore(chore('c', 'Steuer', [mama.id]));
      expect(kids.choreMembers(day).map((m) => m.id), [
        lina.id,
        fips.id,
        mama.id,
      ]);
      // Away with nobody covering: nothing to do for her.
      kids.saveAbsence(
        MemberAbsence(id: 'a', memberId: mama.id, from: day, to: on(1)),
      );
      expect(kids.choreMembers(day).map((m) => m.id), [lina.id, fips.id]);

      final adults = newEngine(members: const [mama, papa])
        ..saveChore(chore('c', 'Steuer', [mama.id]));
      expect(adults.choreMembers(day).map((m) => m.id), [mama.id, papa.id]);
      adults.completeChore(adults.chores.single, day, mama.id);
      expect(adults.pointBalance(mama.id), 2);
    });
  });

  test('the printed week names who does it', () {
    final e = newEngine()
      ..saveChore(chore('c', 'Steuer', ['gone', mama.id]))
      ..saveChore(chore('d', 'Blumen', ['gone', lina.id], rotate: true));
    final plan = buildWeekPlan(e, day);
    expect(
      {for (final c in plan.everyDay) c.title: c.who},
      {
        'Blumen': ['Lina'],
        'Steuer': ['Mama'],
      },
    );
  });
}
