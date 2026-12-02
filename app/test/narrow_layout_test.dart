import 'dart:convert';

import 'package:famio/src/app.dart';
import 'package:famio/src/app_state.dart';
import 'package:famio/src/data/family_data.dart';
import 'package:famio/src/data/family_extras.dart';
import 'package:famio/src/data/shopping_history.dart';
import 'package:famio/src/screens/admin_screens.dart';
import 'package:famio/src/screens/cooking_mode.dart';
import 'package:famio/src/screens/medication_screens.dart';
import 'package:famio/src/screens/shopping_screens.dart';
import 'package:famio_client/famio_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _members =
    '[{"id":"m1","username":"mama","displayName":"Mama","isAdmin":true},'
    '{"id":"m2","username":"papa","displayName":"Papa"}]';

/// The server settings of the administration.
http.Client _adminApi() => MockClient((request) async {
  final now = DateTime(2026, 11, 1);
  final body = switch (request.url.path) {
    '/api/admin/overview' => ServerOverview(
      version: '2.0.67',
      startedAt: now,
      settings: const ServerSettings(),
      defaults: const ServerSettings(timeZone: 'Europe/Berlin'),
      effective: const ServerSettings(timeZone: 'Europe/Berlin'),
    ).toJson(),
    '/api/admin/users' => {'users': <Object>[]},
    _ => null,
  };
  return body == null
      ? http.Response('{"error":"offline"}', 503)
      : http.Response(
          jsonEncode(body),
          200,
          headers: {'content-type': 'application/json'},
        );
});

/// With the test font, wider than the app's: what longer words (another
/// language, bold text) need. Rows of label and controls must make room
/// instead of overflowing (#485); any overflow fails the test.
void main() {
  setUpAll(() => initializeDateFormatting('de'));
  late SyncEngine engine;

  Future<void> open(
    WidgetTester tester, {
    double text = 2,
    http.Client? api,
  }) async {
    tester.view.physicalSize = const Size(390, 844) * 2;
    tester.view.devicePixelRatio = 2;
    tester.platformDispatcher.textScaleFactorTestValue = text;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    SharedPreferences.setMockInitialValues({
      'tour.offered': true,
      'tips.off': true,
    });
    FlutterSecureStorage.setMockInitialValues({});
    final state = AppState();
    await state.init();
    engine = SyncEngine(
      store: LocalStore.open(':memory:')..setMeta('members', _members),
      api: FamioApiClient('localhost:1', httpClient: api),
      memberId: 'm1',
    );
    state
      ..me = engine.members.first
      ..engine = engine;
    await tester.pumpWidget(FamioApp(state: state));
    await tester.pumpAndSettle();
  }

  Future<void> push(WidgetTester tester, Widget page) async {
    Navigator.of(
      tester.element(find.byType(Scaffold).first),
    ).push(MaterialPageRoute<void>(builder: (_) => page));
    await tester.pumpAndSettle();
  }

  Future<void> scroll(WidgetTester tester, [int times = 4]) async {
    for (var i = 0; i < times; i++) {
      await tester.drag(
        find.byType(Scrollable).last,
        const Offset(0, -400),
        warnIfMissed: false,
      );
      await tester.pumpAndSettle();
    }
  }

  testWidgets('two-factor requirement in the server settings, normal text', (
    tester,
  ) async {
    await open(tester, text: 1, api: _adminApi());
    await push(tester, const AdminScreen());
    await tester.tap(find.text('Einstellungen').last);
    await tester.pumpAndSettle();
    await tester.dragUntilVisible(
      find.text('Zwei-Faktor-Anmeldung verlangen'),
      find.byType(ListView).last,
      const Offset(0, -300),
    );
    await tester.pumpAndSettle();
  });

  testWidgets('medications: a planned dose with its buttons', (tester) async {
    await open(tester);
    final now = DateTime.now();
    engine.saveMedication(
      Medication(
        id: 'a',
        name: 'Levothyroxin',
        personName: 'Mia',
        dose: '1 Tablette',
        times: ['${'${(now.hour + 1) % 24}'.padLeft(2, '0')}:00'],
        start: DateTime(2026, 1, 1),
        careIds: const ['m1'],
      ),
    );
    await push(tester, const MedicationScreen());
    await scroll(tester, 2);
  });

  testWidgets('medication editor: warn when the supply lasts', (tester) async {
    await open(tester);
    await push(tester, const MedicationScreen());
    showMedicationEditor(tester.element(find.byType(Scaffold).last));
    await tester.pumpAndSettle();
    await scroll(tester, 6);
    // The label keeps the width of a line above its choice.
    expect(
      tester.getRect(find.text('Warnen, wenn der Vorrat reicht für')).width,
      greaterThan(150),
    );
  });

  testWidgets('start page: a tile with its badge', (tester) async {
    await open(tester);
    engine.saveDocument(
      FamilyDocument(
        id: 'd',
        title: 'Reisepass',
        category: DocumentCategory.identity,
        expiresAt: DateTime.now().add(const Duration(days: 30)),
        createdAt: DateTime(2026),
        file: null,
      ),
    );
    await tester.pumpAndSettle();
    await scroll(tester, 6);
  });

  testWidgets('cooking mode: back, step, next', (tester) async {
    await open(tester);
    const recipe = Recipe(
      id: 'r',
      title: 'Gemüselasagne',
      servings: 4,
      ingredients: [Ingredient(name: 'Zucchini', amount: 2)],
      steps: 'Gemüse schneiden.\nSchichten und backen.',
    );
    engine.saveRecipe(recipe);
    await push(tester, const CookingModeScreen(recipe: recipe, servings: 4));
  });

  testWidgets('staples: rhythm and forget', (tester) async {
    await open(tester);
    engine.saveBoughtItem(
      BoughtItem(
        key: 'milch',
        name: 'Vollmilch',
        count: 5,
        lastBought: DateTime(2026, 11, 1),
        everyDays: 7,
      ),
    );
    showStaples(tester.element(find.byType(Scaffold).first));
    await tester.pumpAndSettle();
  });
}
