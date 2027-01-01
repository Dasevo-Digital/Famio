import 'dart:convert';

import 'package:famio/src/app.dart';
import 'package:famio/src/app_state.dart';
import 'package:famio/src/data/entry_visibility.dart';
import 'package:famio/src/data/family_data.dart';
import 'package:famio/src/data/family_extras.dart';
import 'package:famio/src/l10n.dart';
import 'package:famio/src/screens/documents_screen.dart';
import 'package:famio/src/screens/event_editor.dart';
import 'package:famio/src/screens/inbox_screen.dart';
import 'package:famio/src/screens/kids_screens.dart';
import 'package:famio/src/screens/medication_screens.dart';
import 'package:famio/src/screens/notes_screen.dart';
import 'package:famio/src/screens/shopping_screens.dart';
import 'package:famio/src/screens/tasks_screen.dart';
import 'package:famio/src/widgets/who_sees.dart';
import 'package:famio_client/famio_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _mama = FamilyMember(
  id: 'm1',
  username: 'mama',
  displayName: 'Mama',
  isAdmin: true,
);
const _papa = FamilyMember(id: 'm2', username: 'papa', displayName: 'Papa');
const _mia = FamilyMember(
  id: 'k1',
  username: 'mia',
  displayName: 'Mia',
  role: MemberRole.child,
);
const _oma = FamilyMember(
  id: 'g1',
  username: 'oma',
  displayName: 'Oma',
  role: MemberRole.guest,
);
const _ha = FamilyMember(
  id: 's1',
  username: 'ha',
  displayName: 'Home Assistant',
  role: MemberRole.service,
);
final _ute = FamilyMember(
  id: 'c1',
  username: 'ute',
  displayName: 'Ute',
  role: MemberRole.guest,
  careUntil: DateTime(2030),
);

/// Ute's care access; without more it shares nothing.
CareAccessInfo _access({
  String memberId = 'c1',
  DateTime? from,
  List<String> memberIds = const [],
  bool events = false,
  bool familyEvents = false,
  bool emergency = false,
  List<String> medicationIds = const [],
  List<String> childIds = const [],
}) => CareAccessInfo(
  memberId: memberId,
  createdBy: 'm1',
  scope: CareScope(
    from: from ?? DateTime(2025),
    until: DateTime(2030),
    memberIds: memberIds,
    events: events,
    familyEvents: familyEvents,
    emergency: emergency,
    medicationIds: medicationIds,
    childIds: childIds,
    audiences: {
      for (final id in medicationIds) 'medications/$id': null,
      for (final id in childIds) 'children/$id': null,
    },
  ),
);

/// The app's own fonts: what phones show, not the test font.
Future<void> _loadFonts() async {
  for (final (family, assets) in [
    (
      'Nunito',
      [
        for (final w in [400, 600, 700, 800]) 'assets/fonts/Nunito-$w.ttf',
      ],
    ),
    (
      'Fredoka',
      [
        for (final w in [500, 600]) 'assets/fonts/Fredoka-$w.ttf',
      ],
    ),
    ('Lucide', ['assets/fonts/Lucide.ttf']),
  ]) {
    final loader = FontLoader(family);
    for (final a in assets) {
      loader.addFont(rootBundle.load(a));
    }
    await loader.load();
  }
}

/// "Sehen können das: …" in the editors, before anything is saved (#710).
void main() {
  setUpAll(() => initializeDateFormatting('de'));
  late SyncEngine engine;
  late List<FamilyMember> served;
  List<CareAccessInfo>? care;
  setUp(() => care = [_access()]);

  SyncEngine engineOf(List<FamilyMember> members, {String me = 'm1'}) {
    served = members;
    return SyncEngine(
      store: LocalStore.open(':memory:')
        ..setMeta('members', jsonEncode([for (final m in members) m.toJson()]))
        ..setMeta('careAccesses', care == null ? null : jsonEncode(care)),
      api: FamioApiClient(
        'http://famio.test',
        httpClient: MockClient(
          (request) async => request.url.path == '/api/members'
              ? http.Response(
                  jsonEncode({
                    'members': [for (final m in served) m.toJson()],
                    'care': ?care,
                  }),
                  200,
                  headers: {'content-type': 'application/json; charset=utf-8'},
                )
              : http.Response('{"error":"offline"}', 503),
        ),
      ),
      memberId: me,
    );
  }

  group('the line', () {
    String line(
      List<FamilyMember> members,
      String collection,
      Map<String, Object?> data, {
      String me = 'm1',
    }) {
      final engine = engineOf(members, me: me);
      return whoSeesLine(
        engine.whoSees(engine.draft(collection, '', data)),
        me,
      );
    }

    FamilyMember child(int i) => FamilyMember(
      id: 'k$i',
      username: 'k$i',
      displayName: 'Kind $i',
      role: MemberRole.child,
    );
    const family = <String, Object?>{};
    Map<String, Object?> only(List<String> ids) => {
      SyncRecord.visibilityKey: ids,
    };

    test('the whole family, guests included', () {
      const all = [_mama, _papa, _mia, _oma];
      expect(
        line(all, Collections.notes, family),
        'Sehen kann das die ganze Familie',
      );
      // Home Assistant gets it, but is no member of the family.
      expect(
        line([...all, _ha], Collections.notes, family),
        'Sehen kann das die ganze Familie, dazu Home Assistant',
      );
      // Someone with a care access never sees an entry: no exception.
      expect(
        line([...all, _ute], Collections.notes, family),
        'Sehen kann das die ganze Familie',
      );
    });

    test('a guest who does not see it is not passed over', () {
      expect(
        line(const [_mama, _papa, _oma, _ha], Collections.documents, family),
        'Sehen können das: du, Papa',
      );
      expect(
        line(
          [_mama, _papa, child(1), child(2), _oma],
          Collections.documents,
          family,
        ),
        'Sehen können das alle außer Oma',
      );
    });

    test('"everyone except" names all of them', () {
      expect(
        line(
          [_mama, _papa, child(1), child(2), _oma, _ute],
          Collections.documents,
          family,
        ),
        'Sehen können das alle außer Oma, Ute',
      );
    });

    test('three names, then how many more', () {
      final many = [_mama, _papa, for (var i = 1; i <= 6; i++) child(i), _oma];
      expect(
        line(many, Collections.notes, only(['m1', 'm2', 'k1'])),
        'Sehen können das: du, Papa, Kind 1',
      );
      expect(
        line(many, Collections.notes, only(['m1', 'm2', 'k1', 'k2'])),
        'Sehen können das: du, Papa, Kind 1 und 1 weitere Person',
      );
      expect(
        line(many, Collections.notes, only(['m1', 'm2', 'k1', 'k2', 'k3'])),
        'Sehen können das: du, Papa, Kind 1 und 2 weitere',
      );
    });

    test('only me, whatever was chosen', () {
      expect(
        line(const [_mama, _oma, _ha], Collections.documents, family),
        'Nur du siehst das',
      );
      // Whoever saves it always sees it, also without choosing themselves.
      expect(
        line(const [_mama, _papa, _mia], Collections.children, only(['m2'])),
        'Sehen können das: du, Papa',
      );
      expect(
        line(
          const [_mama, _papa, _mia, _ha],
          Collections.medications,
          {
            'name': 'Tropfen',
            SyncRecord.visibilityKey: ['m1'],
          },
        ),
        'Nur du siehst das',
      );
      // Nobody in the family but me: Home Assistant still gets it.
      expect(
        line(const [_mama, _ha], Collections.notes, family),
        'Sehen können das: du, dazu Home Assistant',
      );
    });

    test('"Belegt" does not count as seeing it', () {
      expect(
        line(
          const [_mama, _papa, _mia, _ha],
          Collections.events,
          {'title': 'Therapie', 'confidential': true},
        ),
        'Sehen können das: du, Papa',
      );
    });

    group('a care access (#722)', () {
      const all = [_mama, _papa, _mia, _oma];
      final soon = DateTime.now().add(const Duration(days: 2));
      Map<String, Object?> event(List<String> members) => CalendarEvent(
        id: '',
        title: 'Turnen',
        start: soon,
        end: soon.add(const Duration(hours: 1)),
        memberIds: members,
      ).toData();

      test('finds on its page what it shares', () {
        care = [
          _access(memberIds: ['k1'], events: true),
        ];
        expect(
          line([...all, _ute], Collections.events, event(['k1'])),
          'Sehen kann das die ganze Familie, auf der Betreuungsseite auch Ute',
        );
        expect(
          line([...all, _ha, _ute], Collections.events, event(['m2'])),
          'Sehen kann das die ganze Familie, dazu Home Assistant',
        );
        expect(
          line(
            [_mama, _papa, child(1), child(2), _oma, _mia, _ute],
            Collections.events,
            {
              ...event(['k1']),
              SyncRecord.visibilityKey: ['m1', 'm2', 'k1', 'k2', 'c1'],
            },
          ),
          'Sehen können das alle außer Oma, auf der Betreuungsseite auch Ute',
        );
      });

      test('"only you" is never said when it may show the entry', () {
        String medicine({required bool saved}) {
          final engine = engineOf([_mama, _papa, _ute]);
          final data = {
            'name': 'Tropfen',
            SyncRecord.visibilityKey: ['m1'],
          };
          if (saved) {
            engine.store.put(
              SyncRecord(
                collection: Collections.medications,
                id: 'med',
                data: data,
                updatedAt: 1,
              ),
              dirty: false,
            );
          }
          return whoSeesLine(
            engine.whoSees(
              engine.draft(Collections.medications, saved ? 'med' : '', data),
            ),
            'm1',
          );
        }

        expect(medicine(saved: true), 'Nur du siehst das');
        // An older server does not tell what is shared.
        care = null;
        expect(
          medicine(saved: true),
          'Sehen können das: du, auf der Betreuungsseite vielleicht auch Ute',
        );
        // A new one nobody can have shared yet.
        expect(medicine(saved: false), 'Nur du siehst das');
        care = [
          CareAccessInfo(
            memberId: 'c1',
            createdBy: 'm1',
            scope: CareScope(
              from: DateTime(2025),
              until: DateTime(2030),
              medicationIds: const ['med'],
              audiences: const {
                'medications/med': ['m1'],
              },
            ),
          ),
        ];
        expect(
          medicine(saved: true),
          'Sehen können das: du, auf der Betreuungsseite auch Ute',
        );
      });

      test('a child is not told what it shares', () {
        care = null;
        String child(Map<String, Object?> data) =>
            line([...all, _ute], Collections.events, data, me: 'k1');
        expect(
          child(event(['k1'])),
          'Sehen kann das die ganze Familie, auf der Betreuungsseite '
          'vielleicht auch Ute',
        );
        expect(child(event(['m2'])), 'Sehen kann das die ganze Familie');
      });

      test('whoever accepts an open invitation counts as well', () {
        care = [
          _access(memberId: '', memberIds: ['k1'], events: true),
          _access(memberId: '', familyEvents: true, events: true),
        ];
        expect(
          line(all, Collections.events, event(['k1'])),
          'Sehen kann das die ganze Familie, auf der Betreuungsseite '
          'vielleicht auch wer die offene Einladung annimmt',
        );
        expect(
          line(all, Collections.events, event(['m2'])),
          'Sehen kann das die ganze Familie',
        );
      });
    });

    test('a child sees what it saves', () {
      expect(
        line(
          const [_mama, _papa, _mia],
          Collections.inbox,
          {'title': 'Zettel', 'createdBy': 'k1'},
          me: 'k1',
        ),
        'Sehen kann das die ganze Familie',
      );
    });

    test('every reason has its words', () {
      final words = {
        for (final reason in VisibilityReason.values)
          visibilityReason(reason, Collections.events),
      };
      expect(words, hasLength(VisibilityReason.values.length));
      String guests(String collection) =>
          visibilityReason(VisibilityReason.guestArea, collection);
      expect(guests(Collections.documents), 'Gäste sehen keine Dokumente');
      expect(
        guests(Collections.medications),
        'Gäste sehen keine Gesundheitsdaten',
      );
      expect(guests(Collections.places), 'Gäste sehen diesen Bereich nicht');
    });
  });

  group('in the editors', () {
    late BuildContext page;

    Future<void> start(
      WidgetTester tester, {
      List<FamilyMember>? members,
      String me = 'm1',
      Size size = const Size(1200, 2400),
      double textScale = 1,
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = textScale;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      SharedPreferences.setMockInitialValues({'tips.off': true});
      FlutterSecureStorage.setMockInitialValues({});
      final state = AppState();
      await state.init();
      engine = engineOf(
        members ?? [_mama, _papa, _mia, _oma, _ha, _ute],
        me: me,
      );
      state
        ..me = engine.allMembers.firstWhere((m) => m.id == me)
        ..engine = engine;
      await tester.pumpWidget(FamioApp(state: state));
      await tester.pump();
      page = tester.element(find.byType(Scaffold).first);
    }

    Future<void> push(WidgetTester tester, Widget editor) async {
      Navigator.of(page).push(MaterialPageRoute<void>(builder: (_) => editor));
      await tester.pumpAndSettle();
    }

    Finder line(String text) =>
        find.descendant(of: find.byType(WhoSees), matching: find.text(text));

    /// What the sheet says about [name].
    String row(WidgetTester tester, String name) {
      final tile = tester.widget<ListTile>(
        find.ancestor(
          of: find.text(name).last,
          matching: find.byType(ListTile),
        ),
      );
      return (tile.subtitle! as Text).data!;
    }

    testWidgets('an appointment', (tester) async {
      await start(tester);
      showEventEditor(page, title: 'Therapie').ignore();
      await tester.pumpAndSettle();
      expect(
        line('Sehen kann das die ganze Familie, dazu Home Assistant'),
        findsOneWidget,
      );

      await tester.tap(find.text('Vertraulich'));
      await tester.pumpAndSettle();
      expect(line('Sehen können das: du, Papa'), findsOneWidget);

      await tester.tap(find.widgetWithText(FilterChip, 'Mia'));
      await tester.pumpAndSettle();
      expect(line('Sehen können das: du, Papa, Mia'), findsOneWidget);

      await tester.tap(find.byType(WhoSees));
      await tester.pumpAndSettle();
      expect(find.text('Wer sieht das?'), findsOneWidget);
      expect(
        row(tester, 'Mama (du)'),
        'Sieht alles\nAlle Erwachsenen sehen es',
      );
      expect(row(tester, 'Mia'), 'Sieht alles\nNimmt teil oder fährt');
      expect(
        row(tester, 'Oma'),
        'Sieht es nicht\nVertraulich: nur, wer teilnimmt oder fährt',
      );
      expect(row(tester, 'Home Assistant'), startsWith('Sieht nur „Belegt“\n'));
      expect(
        row(tester, 'Ute'),
        'Sieht es nicht\nBetreuungszugang: sieht nur die Betreuungsseite',
      );
      Navigator.pop(tester.element(find.text('Wer sieht das?')));
      await tester.pumpAndSettle();

      // What was shown is what is saved.
      await tester.tap(find.text('Speichern'));
      await tester.pumpAndSettle();
      final saved = engine.records(Collections.events).single;
      expect(
        whoSeesLine(engine.whoSees(saved), 'm1'),
        'Sehen können das: du, Papa, Mia',
      );
    });

    testWidgets('one date of a series from a private calendar', (tester) async {
      await start(tester);
      final series = CalendarEvent(
        id: 'e1',
        title: 'Therapie',
        start: DateTime(2030, 5, 7, 9),
        end: DateTime(2030, 5, 7, 10),
        recurrence: const Recurrence(RecurrenceFrequency.weekly),
      );
      engine.put(Collections.events, 'e1', {
        ...series.toData(),
        SyncRecord.visibilityKey: ['m1'],
      });
      showEventEditor(
        page,
        occurrence: engine.occurrencesOn(DateTime(2030, 5, 14)).single,
      ).ignore();
      await tester.pumpAndSettle();
      expect(line('Nur du siehst das'), findsOneWidget);
      await tester.tap(find.text('Speichern'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Nur dieser Termin'));
      await tester.pumpAndSettle();
      // Its own appointment now, and still nobody else's.
      final single = engine
          .records(Collections.events)
          .singleWhere((r) => r.id != 'e1');
      expect(single.visibleTo, ['m1']);
    });

    testWidgets('a document', (tester) async {
      await start(tester);
      await push(
        tester,
        const DocumentEditor(
          existing: FamilyDocument(
            id: 'd1',
            title: 'Brief',
            category: DocumentCategory.other,
            file: null,
          ),
        ),
      );
      // "Ganze Familie" is chosen, but guests see no documents.
      expect(line('Sehen können das: du, Papa, Mia'), findsOneWidget);

      await tester.tap(find.text('Gesundheit'));
      await tester.pumpAndSettle();
      expect(line('Sehen können das: du, Papa'), findsOneWidget);
      await tester.tap(find.byType(WhoSees));
      await tester.pumpAndSettle();
      expect(
        row(tester, 'Mia'),
        'Sieht es nicht\nGesundheitsdaten nur, wenn ausgewählt',
      );
      expect(row(tester, 'Oma'), 'Sieht es nicht\nGäste sehen keine Dokumente');
      expect(
        row(tester, 'Home Assistant'),
        'Sieht es nicht\nBekommt keine Dokumente und Briefe',
      );
      Navigator.pop(tester.element(find.text('Wer sieht das?')));
      await tester.pumpAndSettle();

      // Choosing a guest does not help.
      await tester.tap(find.text('Ich und …'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilterChip, 'Oma').last);
      await tester.pumpAndSettle();
      expect(line('Nur du siehst das'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilterChip, 'Mia').last);
      await tester.pumpAndSettle();
      expect(line('Sehen können das: du, Mia'), findsOneWidget);
    });

    testWidgets('a task goes to whoever takes care of it and stands in', (
      tester,
    ) async {
      await start(tester);
      final now = DateTime.now();
      engine
        ..saveTask(
          const Task(
            id: 't1',
            title: 'Reifen',
            assigneeIds: ['m2'],
            visibleTo: ['m1', 'm2'],
          ),
        )
        ..saveAbsence(
          MemberAbsence(
            id: 'a1',
            memberId: 'm2',
            from: now.subtract(const Duration(days: 2)),
            to: now.add(const Duration(days: 2)),
            substituteId: 'g1',
          ),
        );
      showTaskEditor(page, task: engine.tasks.single).ignore();
      await tester.pumpAndSettle();
      expect(line('Sehen können das: du, Papa'), findsOneWidget);
      // Papa lets Oma see it, on his phone (#715).
      final away = engine.record(Collections.absences, 'a1')!;
      engine.put(Collections.absences, 'a1', {
        ...away.data,
        MemberAbsence.shareRestrictedKey: true,
      });
      await tester.pumpAndSettle();
      expect(line('Sehen können das: du, Papa, Oma'), findsOneWidget);
      await tester.ensureVisible(find.byType(WhoSees));
      await tester.tap(find.byType(WhoSees));
      await tester.pumpAndSettle();
      expect(row(tester, 'Papa'), 'Sieht alles\nKümmert sich darum');
      expect(
        row(tester, 'Oma'),
        'Sieht alles\nSpringt gerade für jemanden ein',
      );
    });

    testWidgets('what the care page shows of it, asked for again', (
      tester,
    ) async {
      await start(tester);
      final from = DateTime.now().add(const Duration(days: 1));
      // Mia's appointments are shared since the app last asked.
      care = [
        _access(memberIds: ['k1'], events: true, from: from),
        _access(memberId: '', familyEvents: true, events: true),
      ];
      final day = DateTime.now().add(const Duration(days: 3));
      showEventEditor(page, title: 'Turnen', day: day).ignore();
      await tester.pumpAndSettle();
      expect(
        line(
          'Sehen kann das die ganze Familie, dazu Home Assistant, auf der '
          'Betreuungsseite vielleicht auch wer die offene Einladung annimmt',
        ),
        findsOneWidget,
      );
      await tester.tap(find.widgetWithText(FilterChip, 'Mia'));
      await tester.pumpAndSettle();
      expect(
        line(
          'Sehen kann das die ganze Familie, dazu Home Assistant, auf der '
          'Betreuungsseite auch Ute',
        ),
        findsOneWidget,
      );
      await tester.tap(find.byType(WhoSees));
      await tester.pumpAndSettle();
      expect(
        row(tester, 'Ute'),
        'Sieht es ab ${DateFormat.MMMMd('de').format(from)} auf der '
        'Betreuungsseite\n'
        'Betreuungszugang: Termin mit Ort und Notizen, ohne Anhänge',
      );
      expect(find.text('Offene Einladung zur Betreuung'), findsNothing);
      Navigator.pop(tester.element(find.text('Wer sieht das?')));
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(FilterChip, 'Mia'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(WhoSees));
      await tester.pumpAndSettle();
      expect(
        row(tester, 'Offene Einladung zur Betreuung'),
        'Kann es auf der Betreuungsseite sehen\n'
        'Sobald jemand die Einladung annimmt',
      );
    });

    testWidgets('a note, a medication and a child', (tester) async {
      await start(tester);
      showNoteEditor(page).ignore();
      await tester.pumpAndSettle();
      expect(
        line('Sehen kann das die ganze Familie, dazu Home Assistant'),
        findsOneWidget,
      );
      await tester.tap(find.text('Nur ich'));
      await tester.pumpAndSettle();
      expect(line('Nur du siehst das'), findsOneWidget);
      Navigator.pop(tester.element(find.byType(WhoSees)));
      await tester.pumpAndSettle();

      showMedicationEditor(page).ignore();
      await tester.pumpAndSettle();
      expect(line('Nur du siehst das'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilterChip, 'Mia'));
      await tester.pumpAndSettle();
      expect(line('Sehen können das: du, Mia'), findsOneWidget);
      Navigator.pop(tester.element(find.byType(WhoSees)));
      await tester.pumpAndSettle();

      showChildEditor(page).ignore();
      await tester.pumpAndSettle();
      expect(line('Sehen können das: du, Papa'), findsOneWidget);
      // A guest chosen here still does not see the child.
      await tester.tap(find.widgetWithText(FilterChip, 'Oma'));
      await tester.pumpAndSettle();
      expect(line('Sehen können das: du, Papa'), findsOneWidget);
    });

    testWidgets('the packing list of a confidential trip', (tester) async {
      await start(tester);
      engine
        ..saveEvent(
          CalendarEvent(
            id: 'e1',
            title: 'Überraschung',
            start: DateTime(2030, 5, 1, 9),
            end: DateTime(2030, 5, 1, 10),
            confidential: true,
          ),
        )
        ..saveShoppingList(
          const ShoppingList(
            id: 'l1',
            name: 'Packliste',
            packing: true,
            eventId: 'e1',
          ),
        );
      await push(tester, const ShoppingListScreen(listId: 'l1'));
      await tester.tap(find.byTooltip('Mehr'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Wer sieht die Liste?'));
      await tester.pumpAndSettle();
      // "Ganze Familie", but only as far as the trip.
      expect(line('Sehen können das: du, Papa'), findsOneWidget);
    });

    testWidgets('the inbox and what a letter in it becomes', (tester) async {
      await start(tester);
      engine.saveInboxItem(
        const InboxItem(
          id: 'i1',
          title: 'Brief',
          files: [
            FileRef(
              id: 'f1',
              name: 'brief.pdf',
              mime: 'application/pdf',
              size: 1,
            ),
          ],
          createdBy: 'm2',
        ),
      );
      await push(tester, const InboxScreen());
      await tester.tap(find.byTooltip('Etwas ablegen'));
      await tester.pumpAndSettle();
      expect(line('Sehen können das: du, Papa'), findsOneWidget);
      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();
      expect(line('Sehen können das: du, Papa, Mia'), findsOneWidget);
      await tester.tap(find.text('Abbrechen'));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip(tr.inboxFileAs));
      await tester.pumpAndSettle();
      await tester.tap(find.text(tr.commonDocument));
      await tester.pumpAndSettle();
      expect(line('Sehen können das: du, Papa'), findsOneWidget);
      await tester.tap(find.text('Ganze Familie'));
      await tester.pumpAndSettle();
      expect(line('Sehen können das: du, Papa, Mia'), findsOneWidget);
    });

    testWidgets('follows a changed role', (tester) async {
      await start(tester);
      showEventEditor(page, title: 'Kino').ignore();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Vertraulich'));
      await tester.pumpAndSettle();
      expect(line('Sehen können das: du, Papa'), findsOneWidget);
      served = const [
        _mama,
        FamilyMember(
          id: 'm2',
          username: 'papa',
          displayName: 'Papa',
          role: MemberRole.guest,
        ),
      ];
      await engine.refreshMembers();
      await tester.pumpAndSettle();
      expect(line('Nur du siehst das'), findsOneWidget);
    });

    testWidgets('says nothing when there is nobody else', (tester) async {
      await start(tester, members: const [_mama]);
      showEventEditor(page, title: 'Kino').ignore();
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: find.byType(WhoSees), matching: find.byType(Text)),
        findsNothing,
      );
    });

    testWidgets('a child does not choose who sees an old note', (tester) async {
      await start(tester, me: 'k1');
      showNoteEditor(
        page,
        note: const FamilyNote(id: 'n1', title: 'WLAN'),
      ).ignore();
      await tester.pumpAndSettle();
      expect(find.byType(WhoSees), findsNothing);
      Navigator.pop(tester.element(find.text('Notiz bearbeiten')));
      await tester.pumpAndSettle();
      // A new one it does.
      showNoteEditor(page).ignore();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Nur ich'));
      await tester.pumpAndSettle();
      expect(line('Nur du siehst das'), findsOneWidget);
    });

    testWidgets('is worked out again only when the choice changes', (
      tester,
    ) async {
      // Without a care access nothing is asked for first.
      care = [];
      await start(tester, members: const [_mama, _papa, _mia, _oma, _ha]);
      var made = 0;
      final audience = <String>{'m2'};
      late StateSetter rebuild;
      final text = TextEditingController();
      addTearDown(text.dispose);
      await push(
        tester,
        Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) {
              rebuild = setState;
              return Column(
                children: [
                  TextField(
                    controller: text,
                    // As in the child's editor: every letter builds.
                    onChanged: (_) => setState(() {}),
                  ),
                  WhoSees(
                    collection: Collections.notes,
                    id: null,
                    data: (_) {
                      made++;
                      return {
                        'title': text.text,
                        SyncRecord.visibilityKey: audience.toList(),
                      };
                    },
                    choice: [audience],
                  ),
                ],
              );
            },
          ),
        ),
      );
      expect(made, 1);
      for (final typed in ['B', 'Br', 'Bri']) {
        await tester.enterText(find.byType(TextField).last, typed);
        await tester.pump();
      }
      expect(made, 1);
      rebuild(() => audience.add('k1'));
      await tester.pump();
      expect(made, 2);
      expect(line('Sehen können das: du, Papa, Mia'), findsOneWidget);
    });

    testWidgets('screen readers and large text', (tester) async {
      await _loadFonts();
      final semantics = tester.ensureSemantics();
      await start(
        tester,
        size: const Size(390, 844),
        textScale: 2,
        members: [
          _mama,
          _papa,
          _mia,
          _oma,
          const FamilyMember(
            id: 's1',
            username: 'ha',
            displayName: 'Wandanzeige in der Küche',
            role: MemberRole.service,
          ),
          _ute,
        ],
      );
      await push(tester, const DocumentEditor());
      await tester.scrollUntilVisible(
        find.byType(WhoSees),
        200,
        scrollable: find
            .descendant(
              of: find.byType(DocumentEditor),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      const text = 'Sehen können das: du, Papa, Mia';
      final node = tester.getSemantics(find.text(text));
      expect(node.label, text);
      expect(node.hint, 'Zeigt für jeden den Grund');
      expect(node.flagsCollection.isButton, isTrue);
      expect(node.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
      expect(
        tester
            .getSize(
              find.descendant(
                of: find.byType(WhoSees),
                matching: find.byType(InkWell),
              ),
            )
            .height,
        greaterThanOrEqualTo(48),
      );
      await tester.tap(find.text(text));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(
        find.bySemanticsLabel(
          RegExp(r'^Oma\nSieht es nicht\nGäste sehen keine Dokumente$'),
        ),
        findsOneWidget,
      );
      await tester.drag(
        find.byType(SingleChildScrollView).last,
        const Offset(0, -900),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      semantics.dispose();
    });
  });

  test('without a server there is nobody to tell about', () {
    final local = SyncEngine(
      store: LocalStore.open(':memory:'),
      api: FamioApiClient.local(),
      memberId: 'm1',
    )..setLocalMembers(const [_mama, _papa]);
    expect(local.tellsWhoSees, isFalse);
    expect(engineOf(const [_mama, _papa]).tellsWhoSees, isTrue);
    expect(engineOf(const [_mama]).tellsWhoSees, isFalse);
    expect(engineOf(const [_mama, _oma], me: 'g1').tellsWhoSees, isFalse);
    expect(engineOf(const [_mama, _ha], me: 's1').tellsWhoSees, isFalse);
  });
}
