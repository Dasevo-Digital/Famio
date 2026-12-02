import 'dart:convert';

import 'package:famio/src/app.dart';
import 'package:famio/src/app_state.dart';
import 'package:famio/src/data/family_data.dart';
import 'package:famio/src/data/family_extras.dart';
import 'package:famio/src/screens/admin_screens.dart';
import 'package:famio/src/screens/care_screens.dart';
import 'package:famio_client/famio_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Care access for a period (#316): an admin sets it up, the carer sees one
/// page with what is shared, and its end leaves nothing on the device.
void main() {
  setUpAll(() => initializeDateFormatting('de'));

  http.Response json(Object body, {int status = 200}) => http.Response(
    jsonEncode(body),
    status,
    headers: {'content-type': 'application/json; charset=utf-8'},
  );

  final until = DateTime.now().add(const Duration(days: 2));

  Future<AppState> start(
    WidgetTester tester, {
    required List<FamilyMember> members,
    required String me,
    required MockClient client,
    void Function(SyncEngine engine)? seed,
    Size size = const Size(1000, 1800),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({'tour.offered': true});
    FlutterSecureStorage.setMockInitialValues({});
    final state = AppState();
    await state.init();
    final engine = SyncEngine(
      store: LocalStore.open(':memory:')
        ..setMeta('members', jsonEncode([for (final m in members) m.toJson()])),
      api: FamioApiClient('localhost:1', httpClient: client),
      memberId: me,
    );
    seed?.call(engine);
    state
      ..serverUrl = 'https://famio.example'
      ..me = members.firstWhere((m) => m.id == me)
      ..engine = engine;
    await tester.pumpWidget(FamioApp(state: state));
    await tester.pump();
    return state;
  }

  const sarah = FamilyMember(
    id: 'sarah',
    username: 'sarah',
    displayName: 'Sarah',
    isAdmin: true,
  );
  const lena = FamilyMember(
    id: 'lena',
    username: 'lena',
    displayName: 'Lena',
    role: MemberRole.child,
  );
  const ben = FamilyMember(
    id: 'ben',
    username: 'ben',
    displayName: 'Ben',
    role: MemberRole.child,
  );

  testWidgets('an admin sets up a care access: children, period and what is '
      'shared, health data only when ticked', (tester) async {
    Map<String, Object?>? sent;
    final client = MockClient((r) async {
      if (r.url.path.endsWith('api/admin/care') && r.method == 'POST') {
        sent = (jsonDecode(r.body) as Map).cast();
        return json({
          'id': 'inv',
          'role': 'guest',
          'displayName': sent!['displayName'],
          'expiresAt': DateTime.now()
              .add(const Duration(hours: 48))
              .toUtc()
              .toIso8601String(),
          'careUntil': sent!['until'],
          'code': 'ABCD-EFGH',
          'care': sent,
        }, status: 201);
      }
      // Offline otherwise: the local entries stay where they are.
      return http.Response('{"error":"offline"}', 503);
    });
    await start(
      tester,
      members: [sarah, lena, ben],
      me: 'sarah',
      client: client,
      seed: (e) => e
        ..saveChild(
          Child(
            id: 'mia',
            name: 'Mia',
            birthDate: DateTime(2022, 4, 5),
            emergency: const EmergencyInfo(allergies: 'Erdnüsse'),
          ),
        )
        // The child with an account under the kids' name: one choice.
        ..saveChild(
          Child(id: 'lena-kid', name: 'Lena', birthDate: DateTime(2016)),
        )
        ..saveContact(
          const FamilyContact(id: 'doc', name: 'Dr. Kinderärztin', phone: '1'),
        )
        ..saveMedication(
          Medication(id: 'med', name: 'Salbutamol', start: DateTime(2026)),
        ),
    );
    Navigator.of(
      tester.element(find.byType(Scaffold).first),
    ).push(MaterialPageRoute<void>(builder: (_) => const CareSetupScreen()));
    await tester.pumpAndSettle();
    expect(find.text('Betreuung einrichten'), findsOneWidget);
    // Three children: Mia, Lena (kids' section and account), Ben.
    expect(find.widgetWithText(FilterChip, 'Lena'), findsOneWidget);
    expect(find.widgetWithText(FilterChip, 'Ben'), findsOneWidget);
    final create = find.widgetWithText(FilledButton, 'Zugang erstellen');
    expect(tester.widget<FilledButton>(create).onPressed, isNull);

    await tester.enterText(find.byType(TextField).first, 'Ute');
    await tester.tap(find.widgetWithText(ChoiceChip, 'Oma'));
    await tester.tap(find.widgetWithText(FilterChip, 'Mia'));
    await tester.tap(find.widgetWithText(FilterChip, 'Lena'));
    await tester.pumpAndSettle();
    final emergency = find.widgetWithText(
      CheckboxListTile,
      'Notfallinfos der Kinder',
    );
    expect(tester.widget<CheckboxListTile>(emergency).value, isFalse);
    expect(find.textContaining('Gesundheitsdaten'), findsWidgets);
    await tester.ensureVisible(emergency);
    await tester.tap(emergency);
    await tester.ensureVisible(find.text('Dr. Kinderärztin'));
    await tester.tap(find.text('Dr. Kinderärztin'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(create);
    await tester.tap(create);
    await tester.pumpAndSettle();

    expect(sent, isNotNull);
    expect(sent!['displayName'], 'Ute');
    expect(sent!['relation'], 'Oma');
    expect(sent!['childIds'], unorderedEquals(['mia', 'lena-kid']));
    expect(sent!['memberIds'], ['lena']);
    expect(sent!['emergency'], isTrue);
    expect(sent!['medicationIds'], isEmpty, reason: 'not ticked');
    expect(sent!['contactIds'], ['doc']);
    expect(sent!['events'], isTrue);
    expect(sent!['familyEvents'], isFalse);
    final from = DateTime.parse(sent!['from'] as String);
    final end = DateTime.parse(sent!['until'] as String);
    expect(end.isAfter(from), isTrue);
    expect(end.difference(from).inDays, lessThanOrEqualTo(31));
    // The invitation as usual: QR code and code to type.
    expect(find.text('ABCD-EFGH'), findsOneWidget);
    expect(find.textContaining('Betreuung bis'), findsOneWidget);
  });

  CareSheet sheet({DateTime? from, DateTime? ends}) => CareSheet(
    scope: CareScope(
      from: from ?? DateTime.now().subtract(const Duration(hours: 1)),
      until: ends ?? until,
      childIds: const ['mia'],
      emergency: true,
    ),
    children: [
      CareChild(
        id: 'mia',
        name: 'Mia',
        birthDate: DateTime(2022, 4, 5),
        emergency: const EmergencyInfo(allergies: 'Erdnüsse'),
      ),
    ],
    appointments: [
      CareAppointment(
        eventId: 'e1',
        title: 'Turnen',
        start: DateTime.now().add(const Duration(hours: 3)),
        end: DateTime.now().add(const Duration(hours: 4)),
        location: 'Halle',
        bringer: 'Oma Ute',
        mine: true,
      ),
    ],
    contacts: const [
      FamilyContact(id: 'n', name: 'Nachbarin', phone: '040 456'),
    ],
    medications: [
      Medication(
        id: 'med',
        name: 'Salbutamol',
        dose: '2 Hübe',
        times: const ['08:00'],
        start: DateTime(2026),
      ),
    ],
    by: 'Sarah',
  );

  final ute = FamilyMember(
    id: 'ute',
    username: 'ute',
    displayName: 'Ute',
    role: MemberRole.guest,
    relation: 'Oma',
    careUntil: until,
  );

  testWidgets('the carer sees one page with what is shared, nothing else of '
      'Famio', (tester) async {
    final client = MockClient((r) async {
      if (r.url.path.endsWith('api/me/care')) return json(sheet().toJson());
      if (r.url.path.endsWith('api/sync')) {
        return json(
          SyncResponse(
            rev: 1,
            serverTime: DateTime.now().millisecondsSinceEpoch,
          ).toJson(),
        );
      }
      return http.Response('{}', 200);
    });
    final state = await start(
      tester,
      members: [ute, sarah],
      me: 'ute',
      client: client,
    );
    await tester.pumpAndSettle();
    expect(find.byType(CareHomeScreen), findsOneWidget);
    expect(find.text('Betreuung'), findsOneWidget);
    expect(find.text('Mia'), findsOneWidget);
    expect(find.text('Erdnüsse'), findsOneWidget);
    expect(find.text('Turnen'), findsOneWidget);
    expect(find.text('Du bist eingeplant'), findsOneWidget);
    expect(find.textContaining('Oma Ute bringt'), findsOneWidget);
    expect(find.text('Salbutamol'), findsOneWidget);
    // The emergency numbers of the family's country.
    expect(find.textContaining('112'), findsWidgets);
    await tester.scrollUntilVisible(find.text('Nachbarin'), 200);
    expect(find.textContaining('Eingerichtet von Sarah.'), findsOneWidget);
    expect(find.textContaining('endet der Zugang von selbst'), findsOneWidget);
    // None of the family's sections.
    for (final section in ['Aufgaben', 'Einkauf', 'Chat', 'Kalender']) {
      expect(find.byTooltip(section), findsNothing, reason: section);
    }
    // Kept for the time without connection, in the encrypted database.
    final saved = jsonDecode(
      state.engine!.store.getMeta(CareHomeScreen.metaKey)!,
    );
    expect(jsonEncode(saved), contains('Erdnüsse'));
  });

  testWidgets('without connection the carer sees the last page', (
    tester,
  ) async {
    final client = MockClient((r) async => http.Response('down', 503));
    await start(
      tester,
      members: [ute],
      me: 'ute',
      client: client,
      seed: (e) => e.store.setMeta(
        CareHomeScreen.metaKey,
        jsonEncode({
          'at': DateTime.now().toUtc().toIso8601String(),
          'sheet': sheet().toJson(),
        }),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Turnen'), findsOneWidget);
    expect(find.textContaining('ohne Verbindung'), findsOneWidget);
  });

  testWidgets('past its end the kept page goes, also without connection', (
    tester,
  ) async {
    final ended = DateTime.now().subtract(const Duration(minutes: 1));
    final uteEnded = FamilyMember(
      id: 'ute',
      username: 'ute',
      displayName: 'Ute',
      role: MemberRole.guest,
      careUntil: ended,
    );
    final client = MockClient((r) async => http.Response('down', 503));
    final state = await start(
      tester,
      members: [uteEnded],
      me: 'ute',
      client: client,
      seed: (e) => e.store.setMeta(
        CareHomeScreen.metaKey,
        jsonEncode({
          'at': DateTime.now()
              .subtract(const Duration(days: 1))
              .toUtc()
              .toIso8601String(),
          'sheet': sheet(
            from: DateTime.now().subtract(const Duration(days: 2)),
            ends: ended,
          ).toJson(),
        }),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Turnen'), findsNothing);
    expect(find.text('Erdnüsse'), findsNothing);
    expect(find.textContaining('Die Betreuung ist beendet'), findsOneWidget);
    expect(state.engine!.store.getMeta(CareHomeScreen.metaKey), isNull);
  });

  testWidgets('before the care begins the page says when', (tester) async {
    final client = MockClient((r) async {
      if (r.url.path.endsWith('api/me/care')) {
        return json(
          CareSheet(
            scope: CareScope(
              from: DateTime.now().add(const Duration(days: 5)),
              until: DateTime.now().add(const Duration(days: 9)),
              childIds: const ['mia'],
            ),
            children: const [CareChild(id: 'mia', name: 'Mia')],
          ).toJson(),
        );
      }
      return http.Response('{"error":"offline"}', 503);
    });
    await start(tester, members: [ute], me: 'ute', client: client);
    await tester.pumpAndSettle();
    expect(find.text('Mia'), findsOneWidget);
    expect(find.textContaining('Die Betreuung beginnt'), findsOneWidget);
  });

  testWidgets('a child with admin rights sets up no care access', (
    tester,
  ) async {
    const benAdmin = FamilyMember(
      id: 'ben',
      username: 'ben',
      displayName: 'Ben',
      role: MemberRole.child,
      isAdmin: true,
    );
    final client = MockClient((r) async {
      final path = r.url.path;
      if (path.endsWith('api/admin/users')) {
        return json({
          'users': [
            for (final m in [sarah, benAdmin])
              {
                ...m.toJson(),
                'createdAt': DateTime(2026).millisecondsSinceEpoch,
                'sessions': const [],
              },
          ],
        });
      }
      if (path.endsWith('api/admin/overview')) {
        return json(
          ServerOverview(
            version: '2',
            startedAt: DateTime(2026),
            settings: const ServerSettings(),
            defaults: const ServerSettings(),
            effective: const ServerSettings(),
          ).toJson(),
        );
      }
      return http.Response('{"error":"offline"}', 503);
    });
    await start(tester, members: [sarah, benAdmin], me: 'ben', client: client);
    Navigator.of(
      tester.element(find.byType(Scaffold).first),
    ).push(MaterialPageRoute<void>(builder: (_) => const AdminScreen()));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Mitglied hinzufügen'));
    await tester.pumpAndSettle();
    expect(find.text('Direkt anlegen'), findsOneWidget);
    expect(find.text('Betreuung einrichten'), findsNothing);
  });

  testWidgets('an admin moves the end or ends it now', (tester) async {
    final calls = <String>[];
    final client = MockClient((r) async {
      final path = r.url.path;
      if (path.endsWith('api/admin/users')) {
        return json({
          'users': [
            for (final m in [sarah, ute])
              {
                ...m.toJson(),
                'createdAt': DateTime(2026).millisecondsSinceEpoch,
                'sessions': const [],
              },
          ],
        });
      }
      if (path.contains('api/admin/care/')) {
        calls.add('${r.method} $path');
        return json({'ok': true});
      }
      if (path.endsWith('api/members')) {
        return json({
          'members': [sarah.toJson()],
        });
      }
      return http.Response('{"error":"offline"}', 503);
    });
    await start(tester, members: [sarah, ute], me: 'sarah', client: client);
    Navigator.of(tester.element(find.byType(Scaffold).first)).push(
      MaterialPageRoute<void>(
        builder: (_) => const AdminUserScreen(userId: 'ute'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Betreuungszugang'), findsOneWidget);
    expect(find.textContaining('Endet von selbst'), findsOneWidget);
    // Its role stays: no role choice for a care access.
    expect(find.widgetWithText(ChoiceChip, 'Erwachsen'), findsNothing);
    await tester.tap(find.text('Betreuung jetzt beenden'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Oma Ute wird abgemeldet'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Beenden'));
    await tester.pumpAndSettle();
    expect(calls, ['DELETE /api/admin/care/ute']);
  });
}
