import 'package:famio/src/app.dart';
import 'package:famio/src/app_state.dart';
import 'package:famio/src/data/family_data.dart';
import 'package:famio/src/data/holidays.dart';
import 'package:famio_client/famio_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// "Ankunft erwarten" on a place (#628): adults say who is expected there
/// by when; children see nothing of it.
void main() {
  setUpAll(() => initializeDateFormatting('de'));

  const members =
      '[{"id":"m1","username":"mama","displayName":"Sarah","isAdmin":true},'
      '{"id":"m2","username":"lena","displayName":"Lena","role":"child"},'
      '{"id":"m3","username":"papa","displayName":"Tom"},'
      '{"id":"m4","username":"oma","displayName":"Oma","role":"guest"}]';

  late SyncEngine engine;

  Future<void> openPlace(
    WidgetTester tester,
    FamilyMember me, {
    bool newPlace = false,
    List<SyncRecord> extra = const [],
  }) async {
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final state = AppState();
    await state.init();
    final store = LocalStore.open(':memory:')..setMeta('members', members);
    store.put(
      const SyncRecord(
        collection: Collections.places,
        id: 'school',
        data: {
          'name': 'Schule',
          'latitude': 53.575,
          'longitude': 9.995,
          'radius': 150.0,
          'notifyMemberIds': <String>[],
        },
        updatedAt: 1,
        rev: 1,
      ),
      dirty: false,
    );
    for (final r in extra) {
      store.put(r, dirty: false);
    }
    engine = SyncEngine(
      store: store,
      api: FamioApiClient('localhost:1'),
      memberId: me.id,
    );
    state
      ..me = me
      ..engine = engine;
    await tester.pumpWidget(FamioApp(state: state));
    await tester.tap(find.text('Standort').first);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Orte'));
    await tester.pumpAndSettle();
    await tester.tap(newPlace ? find.text('Ort') : find.text('Schule'));
    await tester.pumpAndSettle();
  }

  const sarah = FamilyMember(
    id: 'm1',
    username: 'mama',
    displayName: 'Sarah',
    isAdmin: true,
  );

  Finder addButton() => find.widgetWithText(TextButton, 'Ankunft erwarten');

  /// "Speichern" of the dialog (the place has its own).
  Finder saveButton() => find.descendant(
    of: find.byType(AlertDialog),
    matching: find.widgetWithText(FilledButton, 'Speichern'),
  );

  Future<void> tapVisible(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  testWidgets('an adult expects Lena at school, changes and removes it', (
    tester,
  ) async {
    await openPlace(tester, sarah);
    expect(addButton(), findsOneWidget);
    await tapVisible(tester, addButton());

    // Who can share a location: adults and children, no guests.
    final dialog = find.byType(AlertDialog);
    expect(
      find.descendant(of: dialog, matching: find.text('Ankunft erwarten')),
      findsOneWidget,
    );
    for (final name in ['Lena', 'Sarah', 'Tom']) {
      expect(find.widgetWithText(ChoiceChip, name), findsOneWidget);
    }
    expect(find.widgetWithText(ChoiceChip, 'Oma'), findsNothing);
    // A child is chosen first; by 08:00, the window from 06:30.
    expect(
      tester
          .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Lena'))
          .selected,
      isTrue,
    );
    expect(find.text('Spätestens um 08:00'), findsOneWidget);
    expect(find.text('Ab 06:30'), findsOneWidget);

    // Without a day nothing can be saved.
    for (final day in ['Mo', 'Di', 'Mi', 'Do', 'Fr']) {
      await tester.tap(find.widgetWithText(FilterChip, day));
      await tester.pump();
    }
    expect(find.text('Mindestens einen Tag wählen.'), findsOneWidget);
    FilledButton save() => tester.widget<FilledButton>(saveButton());
    expect(save().onPressed, isNull);
    for (final day in ['Mo', 'Di', 'Mi', 'Do', 'Fr']) {
      await tester.tap(find.widgetWithText(FilterChip, day));
      await tester.pump();
    }
    await tester.tap(saveButton());
    await tester.pumpAndSettle();

    var watches = engine.arrivalWatchesAt('school');
    expect(watches, hasLength(1));
    expect(watches.single.memberId, 'm2');
    expect(watches.single.weekdays, [1, 2, 3, 4, 5]);
    expect(watches.single.byMinute, 8 * 60);
    expect(watches.single.hasOwnStart, isFalse);
    expect(watches.single.graceMinutes, 15);
    expect(watches.single.schoolDaysOnly, isFalse);
    expect(
      find.text('Mo–Fr · spätestens 08:00 (ab 06:30) · 15 Minuten Puffer'),
      findsOneWidget,
    );

    // Only on school days.
    await tapVisible(tester, find.widgetWithText(ListTile, 'Lena'));
    expect(find.text('Erwartete Ankunft'), findsOneWidget);
    await tapVisible(tester, find.text('Nur an Schultagen'));
    await tester.tap(saveButton());
    await tester.pumpAndSettle();
    watches = engine.arrivalWatchesAt('school');
    expect(watches.single.schoolDaysOnly, isTrue);
    expect(find.textContaining('nur an Schultagen'), findsOneWidget);

    // No longer expected.
    await tapVisible(tester, find.widgetWithText(ListTile, 'Lena'));
    await tester.tap(find.text('Nicht mehr erwarten'));
    await tester.pumpAndSettle();
    expect(engine.arrivalWatchesAt('school'), isEmpty);
    expect(find.widgetWithText(ListTile, 'Lena'), findsNothing);
  });

  testWidgets('another adult: only admins expect them, who hear of it', (
    tester,
  ) async {
    const tom = FamilyMember(id: 'm3', username: 'papa', displayName: 'Tom');
    // Sarah expects herself at school; Tom sees it but cannot change it.
    await openPlace(
      tester,
      tom,
      extra: [
        SyncRecord(
          collection: Collections.arrivalWatches,
          id: 'sarah',
          data: ArrivalWatch(
            id: 'sarah',
            placeId: 'school',
            memberId: 'm1',
            weekdays: const [1],
            byMinute: 9 * 60,
          ).toData(),
          updatedAt: 1,
          rev: 2,
        ),
      ],
    );
    final sarahsTile = find.widgetWithText(ListTile, 'Sarah');
    expect(sarahsTile, findsOneWidget);
    expect(tester.widget<ListTile>(sarahsTile).onTap, isNull);
    await tapVisible(tester, addButton());
    // The children and himself, not Sarah.
    expect(find.widgetWithText(ChoiceChip, 'Lena'), findsOneWidget);
    expect(find.widgetWithText(ChoiceChip, 'Tom'), findsOneWidget);
    expect(find.widgetWithText(ChoiceChip, 'Sarah'), findsNothing);
    expect(find.textContaining('bekommt einmal eine Mitteilung'), findsNothing);
    await tester.tap(find.text('Abbrechen'));
    await tester.pumpAndSettle();
  });

  testWidgets('the admin expects Tom, who is told', (tester) async {
    await openPlace(tester, sarah);
    await tapVisible(tester, addButton());
    await tester.tap(find.widgetWithText(ChoiceChip, 'Tom'));
    await tester.pump();
    expect(
      find.text(
        'Tom bekommt einmal eine Mitteilung, dass du das eingerichtet hast.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.widgetWithText(ChoiceChip, 'Sarah'));
    await tester.pump();
    expect(find.textContaining('bekommt einmal eine Mitteilung'), findsNothing);
  });

  testWidgets('"Nur an Schultagen" says how far the holidays are known', (
    tester,
  ) async {
    await openPlace(tester, sarah);
    addTearDown(() => familyHolidayRegion = null);
    familyHolidayRegion = null;
    await tapVisible(tester, addButton());
    expect(find.textContaining('Famio kennt'), findsNothing);
    await tapVisible(tester, find.text('Nur an Schultagen'));
    expect(
      find.textContaining('Famio kennt für euch keine Schulferien'),
      findsOneWidget,
    );
    await tester.tap(find.text('Abbrechen'));
    await tester.pumpAndSettle();
    // Bavaria: the KMK dates reach to the end of the summer holidays 2027.
    familyHolidayRegion = GermanState.by;
    await tapVisible(tester, addButton());
    await tapVisible(tester, find.text('Nur an Schultagen'));
    expect(
      find.textContaining('Famio kennt die Schulferien bis zum 13.9.2027.'),
      findsOneWidget,
    );
  });

  testWidgets('a child sees nothing to edit', (tester) async {
    await openPlace(
      tester,
      const FamilyMember(
        id: 'm2',
        username: 'lena',
        displayName: 'Lena',
        role: MemberRole.child,
      ),
    );
    expect(find.text('Schule'), findsWidgets);
    expect(find.text('Ankunft erwarten'), findsNothing);
    expect(
      find.text('Nach dem Speichern kannst du hier eine Ankunft erwarten.'),
      findsNothing,
    );
  });

  testWidgets('a new place first needs saving', (tester) async {
    await openPlace(tester, sarah, newPlace: true);
    expect(addButton(), findsNothing);
    expect(
      find.text('Nach dem Speichern kannst du hier eine Ankunft erwarten.'),
      findsOneWidget,
    );
  });
}
