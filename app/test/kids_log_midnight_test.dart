import 'package:clock/clock.dart';
import 'package:famio/src/app.dart';
import 'package:famio/src/app_state.dart';
import 'package:famio/src/data/family_data.dart';
import 'package:famio/src/screens/kids_screens.dart';
import 'package:famio_client/famio_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The log stays open on the phone for days: in the morning it still
/// showed yesterday (#339).
void main() {
  setUpAll(() => initializeDateFormatting('de'));

  testWidgets('the log moves on at midnight, a day chosen by hand stays', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 3200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({'tour.offered': true});
    FlutterSecureStorage.setMockInitialValues({});
    const me = FamilyMember(id: 'm1', username: 'mama', displayName: 'Mama');
    final today = DateUtils.dateOnly(DateTime.now());
    var now = today.add(const Duration(hours: 23, minutes: 50));
    final engine =
        SyncEngine(
          store: LocalStore.open(':memory:'),
          api: FamioApiClient('localhost:1'),
          memberId: me.id,
        )..saveChild(
          Child(
            id: 'c1',
            name: 'Ben',
            birthDate: DateTime(today.year, today.month - 6, 1),
          ),
        );
    final state = AppState();
    await state.init();
    state
      ..me = me
      ..engine = engine;

    await withClock(Clock(() => now), () async {
      await tester.pumpWidget(FamioApp(state: state));
      await tester.pump();
      tester
          .state<NavigatorState>(find.byType(Navigator).first)
          .push(
            MaterialPageRoute<void>(
              builder: (_) => const ChildScreen(childId: 'c1'),
            ),
          );
      await tester.pumpAndSettle();
      final bar = find.ancestor(
        of: find.byTooltip('Später'),
        matching: find.byType(Row),
      );
      Finder label(String text) =>
          find.descendant(of: bar.first, matching: find.text(text));
      Future<void> minute() async {
        await tester.pump(const Duration(minutes: 1));
        await tester.pump();
      }

      expect(label('Heute'), findsOneWidget);
      now = today.add(const Duration(days: 1, hours: 6));
      await minute();
      // The new day, with nothing to go on to.
      expect(label('Heute'), findsOneWidget);
      expect(label('Gestern'), findsNothing);

      // Yesterday on purpose: stays, also over the next midnight.
      await tester.tap(find.byTooltip('Früher'));
      await tester.pumpAndSettle();
      expect(label('Gestern'), findsOneWidget);
      now = today.add(const Duration(days: 2, hours: 6));
      await minute();
      expect(label('Gestern'), findsNothing);
      // Back to today by hand: follows again.
      await tester.tap(label('Heute'));
      await tester.pumpAndSettle();
      now = today.add(const Duration(days: 3, hours: 6));
      await minute();
      expect(label('Gestern'), findsNothing);
      expect(label('Heute'), findsOneWidget);
    });
    await tester.pumpWidget(const SizedBox());
  });
}
