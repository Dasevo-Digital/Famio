// How the family calls a member („Oma“) is set by an administrator and
// shown before the name in pickers, lists and lines like „Oma Ute holt
// ab“ (#623). It changes no rights.
import 'dart:convert';

import 'package:famio/src/app.dart';
import 'package:famio/src/app_state.dart';
import 'package:famio/src/data/family_data.dart';
import 'package:famio/src/screens/admin_screens.dart';
import 'package:famio/src/widgets/member_avatar.dart';
import 'package:famio_client/famio_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUpAll(() => initializeDateFormatting('de'));

  late List<Map<String, Object?>> patches;
  late Map<String, Map<String, Object?>> users;
  late SyncEngine engine;

  Future<void> start(
    WidgetTester tester, {
    String? relation,
    Size size = const Size(1200, 1600),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({
      'tour.offered': true,
      'tips.off': true,
    });
    FlutterSecureStorage.setMockInitialValues({});
    patches = [];
    users = {
      'm1': {
        'id': 'm1',
        'username': 'mama',
        'displayName': 'Mama',
        'isAdmin': true,
        'role': 'adult',
      },
      'm2': {
        'id': 'm2',
        'username': 'ute',
        'displayName': 'Ute',
        'role': 'guest',
        'relation': ?relation,
      },
    };
    http.Response json(Object body) => http.Response(
      jsonEncode(body),
      200,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );
    final client = MockClient((r) async {
      final path = r.url.path;
      if (path.endsWith('api/admin/users') && r.method == 'GET') {
        return json({
          'users': [
            for (final u in users.values)
              {
                ...u,
                'createdAt': DateTime(2026).millisecondsSinceEpoch,
                'sessions': const [],
              },
          ],
        });
      }
      if (r.method == 'PATCH') {
        final body = (jsonDecode(r.body) as Map).cast<String, Object?>();
        patches.add({'path': path, ...body});
        final user = users[path.split('/').last]!;
        final relation = FamilyMember.cleanRelation(body['relation']);
        if (body.containsKey('relation')) {
          relation == null
              ? user.remove('relation')
              : user['relation'] = relation;
        }
        return json(user);
      }
      if (path.endsWith('api/members')) {
        return json({'members': users.values.toList()});
      }
      return http.Response('{}', 200);
    });
    final state = AppState();
    await state.init();
    engine = SyncEngine(
      store: LocalStore.open(':memory:')
        ..setMeta('members', jsonEncode(users.values.toList())),
      api: FamioApiClient('localhost:1', httpClient: client),
      memberId: 'm1',
    );
    state
      ..me = engine.members.first
      ..engine = engine;
    await tester.pumpWidget(FamioApp(state: state));
    await tester.pump();
  }

  testWidgets('an administrator chooses „Oma“ for Ute', (tester) async {
    await start(tester);
    final context = tester.element(find.byType(Scaffold).first);
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => const AdminUserScreen(userId: 'm2'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Bearbeiten').last);
    await tester.pumpAndSettle();
    expect(find.text('Beziehung (optional)'), findsOneWidget);
    await tester.tap(find.widgetWithText(ChoiceChip, 'Oma'));
    await tester.pump();
    expect(
      find.widgetWithText(TextField, 'Beziehung (optional)'),
      findsOneWidget,
    );
    expect(find.text('Oma'), findsWidgets);
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();
    expect(patches.single['relation'], 'Oma');
    // Only a label: nothing else about the role or rights is sent.
    expect(patches.single.containsKey('role'), isFalse);
    expect(patches.single.containsKey('isAdmin'), isFalse);
    expect(find.text('Oma Ute'), findsWidgets);
    expect(engine.member('m2')!.name, 'Oma Ute');

    // Tapping the chosen chip again takes it away.
    await tester.tap(find.byTooltip('Bearbeiten').last);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ChoiceChip, 'Oma'));
    await tester.pump();
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();
    expect(patches.last['relation'], '');
    expect(engine.member('m2')!.name, 'Ute');
  });

  testWidgets('the name with the relation shows in lists and lifts', (
    tester,
  ) async {
    await start(tester, relation: 'Oma');
    final event = CalendarEvent(
      id: 'e1',
      title: 'Schwimmen',
      start: DateTime(2026, 12, 2, 15),
      end: DateTime(2026, 12, 2, 16),
      bringerId: 'm1',
      pickerId: 'm2',
    );
    expect(engine.liftsLabel(event), '🚗 Mama bringt · Oma Ute holt ab');
    // The avatar keeps the first letter of the name, its label says all.
    await tester.pumpWidget(
      MaterialApp(home: Scaffold(body: MemberAvatar(engine.member('m2')!))),
    );
    expect(find.text('U'), findsOneWidget);
    expect(find.byTooltip('Oma Ute'), findsOneWidget);
  });

  testWidgets('the field fits a phone with large text', (tester) async {
    await start(tester, size: const Size(390, 844));
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final context = tester.element(find.byType(Scaffold).first);
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => const AdminUserScreen(userId: 'm2'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Bearbeiten').last);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.widgetWithText(ChoiceChip, 'Tagesmutter'),
      200,
      scrollable: find
          .descendant(
            of: find.byType(AlertDialog),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.tap(find.widgetWithText(ChoiceChip, 'Tagesmutter'));
    await tester.pump();
    expect(tester.takeException(), isNull);
  });
}
