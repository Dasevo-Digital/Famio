// What a screen reader says (#661): the days of the month grid with date,
// "today" and the number of appointments instead of a bare "14", and the
// pictures that open on a tap.
import 'dart:ui' show Tristate;

import 'package:famio/src/app.dart';
import 'package:famio/src/app_state.dart';
import 'package:famio/src/data/family_data.dart';
import 'package:famio/src/screens/calendar_screen.dart';
import 'package:famio/src/screens/chat_screens.dart';
import 'package:famio/src/screens/kids_screens.dart';
import 'package:famio_client/famio_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _phone = Size(390, 844);
const _wide = Size(1400, 1000);

void main() {
  setUpAll(initializeDateFormatting);
  late AppState state;
  late SyncEngine engine;

  Future<void> open(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({'tips.off': true});
    FlutterSecureStorage.setMockInitialValues({});
    state = AppState();
    await state.init();
    engine = SyncEngine(
      store: LocalStore.open(':memory:'),
      api: FamioApiClient('localhost:1'),
      memberId: 'm1',
    );
    for (final (id, title, day, hour) in [
      ('e1', 'Zahnarzt', 14, 9),
      ('e2', 'Elternabend', 14, 19),
      ('e3', 'Training', 15, 17),
    ]) {
      engine.saveEvent(
        CalendarEvent(
          id: id,
          title: title,
          start: DateTime(2030, 5, day, hour),
          end: DateTime(2030, 5, day, hour + 1),
        ),
      );
    }
    state
      ..me = const FamilyMember(id: 'm1', username: 'bea', displayName: 'Bea')
      ..engine = engine;
    await tester.pumpWidget(FamioApp(state: state));
    await tester.pumpAndSettle();
  }

  Future<void> showMay(WidgetTester tester) async {
    state.openRequest.value = NoticeTarget.day(DateTime(2030, 5, 14));
    await tester.pumpAndSettle();
    expect(find.byType(CalendarScreen), findsOneWidget);
  }

  /// The one node a screen reader stops at for the cell of [date] (the
  /// heading of the day below says nothing more than the date).
  SemanticsNode node(WidgetTester tester, String date) => tester.getSemantics(
    find.bySemanticsLabel(RegExp('^${RegExp.escape(date)}, ')),
  );

  bool selected(SemanticsNode node) =>
      node.flagsCollection.isSelected == Tristate.isTrue;

  testWidgets('a day of the month grid on a phone', (tester) async {
    final semantics = tester.ensureSemantics();
    await open(tester, _phone);
    await showMay(tester);

    final day = node(tester, 'Dienstag, 14. Mai');
    expect(day.label, 'Dienstag, 14. Mai, 2 Termine');
    expect(day.flagsCollection.isButton, isTrue);
    expect(selected(day), isTrue);
    expect(
      node(tester, 'Donnerstag, 16. Mai').label,
      endsWith(', keine Termine'),
    );

    final next = node(tester, 'Mittwoch, 15. Mai');
    expect(next.label, 'Mittwoch, 15. Mai, 1 Termin');
    expect(selected(next), isFalse);
    tester.semantics.tap(find.semantics.byLabel('Mittwoch, 15. Mai, 1 Termin'));
    await tester.pumpAndSettle();
    expect(selected(node(tester, 'Mittwoch, 15. Mai')), isTrue);
    expect(selected(node(tester, 'Dienstag, 14. Mai')), isFalse);

    // The bare numbers are no stops of their own.
    expect(find.bySemanticsLabel(RegExp(r'^\d+$')), findsNothing);
    semantics.dispose();
  });

  testWidgets('a day of the wide month grid keeps its titles', (tester) async {
    final semantics = tester.ensureSemantics();
    await open(tester, _wide);
    await showMay(tester);
    final lines = node(tester, 'Dienstag, 14. Mai').label.split('\n');
    expect(lines.first, 'Dienstag, 14. Mai, 2 Termine');
    expect(lines.skip(1), [contains('Zahnarzt'), contains('Elternabend')]);
    semantics.dispose();
  });

  testWidgets('today says so', (tester) async {
    final semantics = tester.ensureSemantics();
    await open(tester, _phone);
    state.openRequest.value = const NoticeTarget.section('calendar');
    await tester.pumpAndSettle();
    final cells = find.byWidgetPredicate(
      (w) => '${w.runtimeType}' == '_DayCell',
    );
    final today = (tester.widget(cells.first) as dynamic).today as DateTime;
    expect(find.bySemanticsLabel(RegExp(', heute, ')), findsOneWidget);
    expect(
      node(tester, DateFormat.MMMMEEEEd('de').format(today)).label,
      contains(', heute, keine Termine'),
    );
    semantics.dispose();
  });

  for (final (language, labels) in [
    (
      'en',
      [
        'Tuesday, May 14, 2 events',
        'Wednesday, May 15, 1 event',
        ', no events',
      ],
    ),
    (
      'es',
      [
        'martes, 14 de mayo, 2 eventos',
        'miércoles, 15 de mayo, 1 evento',
        ', sin eventos',
      ],
    ),
  ]) {
    testWidgets('the days in $language', (tester) async {
      final semantics = tester.ensureSemantics();
      await open(tester, _phone);
      addTearDown(() => state.setLanguage('de'));
      await state.setLanguage(language);
      await tester.pumpAndSettle();
      await showMay(tester);
      expect(find.bySemanticsLabel(labels[0]), findsOneWidget);
      expect(find.bySemanticsLabel(labels[1]), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('${labels[2]}\$')), findsWidgets);
      semantics.dispose();
    });
  }

  const photo = FileRef(
    id: 'f1',
    name: 'Zahn.jpg',
    mime: 'image/jpeg',
    size: 10,
  );

  void expectPhoto(WidgetTester tester) {
    final node = tester.getSemantics(
      find.bySemanticsLabel('Anhang öffnen: Zahn.jpg'),
    );
    expect(node.flagsCollection.isButton, isTrue);
    expect(node.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
  }

  testWidgets('a photo in the chat', (tester) async {
    final semantics = tester.ensureSemantics();
    await open(tester, _phone);
    engine.sendChatMessage(ChatIds.family, text: 'Schau', attachment: photo);
    state.openRequest.value = const NoticeTarget.chat(ChatIds.family);
    await tester.pumpAndSettle();
    expect(find.byType(ChatScreen), findsOneWidget);
    expectPhoto(tester);
    semantics.dispose();
    await tester.pump(const Duration(seconds: 1)); // Sync debounce.
  });

  testWidgets('a photo in a child\'s timeline', (tester) async {
    final semantics = tester.ensureSemantics();
    await open(tester, const Size(390, 1600));
    engine
      ..saveChild(
        Child(id: 'k1', name: 'Mia', birthDate: DateTime(2015, 5, 14)),
      )
      ..saveChildEntry(
        ChildEntry(
          id: 'c1',
          childId: 'k1',
          kind: ChildEntryKind.memory,
          date: DateTime(2020, 5, 14),
          title: 'Erster Zahn',
          photos: const [photo],
        ),
      );
    state.openRequest.value = const NoticeTarget.child('k1');
    await tester.pumpAndSettle();
    expect(find.byType(ChildScreen), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Erster Zahn'),
      300,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pumpAndSettle();
    expectPhoto(tester);
    semantics.dispose();
    await tester.pump(const Duration(seconds: 1)); // Sync debounce.
  });
}
