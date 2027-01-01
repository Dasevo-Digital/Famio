import 'package:famio/src/app.dart';
import 'package:famio/src/app_state.dart';
import 'package:famio/src/l10n.dart';
import 'package:famio/src/screens/wishes_screen.dart';
import 'package:famio_client/famio_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart'
    show FlutterSecureStorage;
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher_platform_interface/link.dart';
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';

class _System extends UrlLauncherPlatform {
  final opened = <String>[];

  @override
  LinkDelegate? get linkDelegate => null;
  @override
  Future<bool> canLaunch(String url) async => true;
  @override
  Future<bool> launchUrl(String url, LaunchOptions options) async {
    opened.add(url);
    return true;
  }
}

/// The link of a wish opens as a web address or not at all (#589).
void main() {
  setUpAll(() => initializeDateFormatting('de'));

  late _System system;

  Future<SyncEngine> start(WidgetTester tester, String link) async {
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({
      'tips.off': true,
      'tour.offered': true,
    });
    FlutterSecureStorage.setMockInitialValues({});
    final before = UrlLauncherPlatform.instance;
    UrlLauncherPlatform.instance = system = _System();
    addTearDown(() => UrlLauncherPlatform.instance = before);
    final state = AppState();
    await state.init();
    final engine = SyncEngine(
      store: LocalStore.open(':memory:')
        ..setMeta(
          'members',
          '[{"id":"m1","username":"mama","displayName":"Mama"}]',
        ),
      api: FamioApiClient('localhost:1'),
      memberId: 'm1',
    );
    engine.store.put(
      SyncRecord(
        collection: Collections.wishes,
        id: 'w1',
        data: Wish(
          id: 'w1',
          ownerId: 'm1',
          title: 'Fahrrad',
          link: link,
        ).toData(),
        updatedAt: 1,
      ),
      dirty: false,
    );
    state
      ..me = engine.members.first
      ..engine = engine;
    await tester.pumpWidget(FamioApp(state: state));
    await tester.pump();
    Navigator.of(
      tester.element(find.byType(Scaffold).first),
    ).push(MaterialPageRoute<void>(builder: (_) => const WishesScreen()));
    await tester.pumpAndSettle();
    return engine;
  }

  for (final (link, opens) in const [
    ('https://shop.example/rad', 'https://shop.example/rad'),
    ('shop.example/rad', 'https://shop.example/rad'),
    ('shop.example:8443/rad', 'https://shop.example:8443/rad'),
    ('shop.example:Größe 128', null),
    ('file:///tmp/liste', null),
    ('famio://open?target=chat:family', null),
    ('mailto:x@shop.example', null),
  ]) {
    testWidgets('"$link" opens ${opens ?? 'nothing and says so'}', (
      tester,
    ) async {
      await start(tester, link);
      await tester.tap(find.byTooltip(tr.wishesOpenLink));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(tester.takeException(), isNull);
      expect(system.opened, [?opens]);
      expect(
        find.text(tr.subscriptionsLinkInvalid),
        opens == null ? findsOneWidget : findsNothing,
      );
    });
  }

  testWidgets('a new link is checked, an old one stays', (tester) async {
    final engine = await start(tester, 'shop.example:Größe 128');
    Wish stored() =>
        Wish.fromRecord(engine.store.get(Collections.wishes, 'w1')!.record);
    final dialog = find.byType(AlertDialog);
    Finder field(String label) => find.descendant(
      of: dialog,
      matching: find.widgetWithText(TextField, label),
    );
    Future<void> save() async {
      await tester.tap(
        find.descendant(of: dialog, matching: find.text(tr.commonSave)),
      );
      await tester.pumpAndSettle();
    }

    // The rest of an old wish can be edited as before.
    await tester.tap(find.text('Fahrrad'));
    await tester.pumpAndSettle();
    await tester.enterText(field(tr.wishesPriceOptional), '99 €');
    await save();
    expect(dialog, findsNothing);
    expect(stored().price, '99 €');
    expect(stored().link, 'shop.example:Größe 128');

    // A changed link has to be one.
    await tester.tap(find.text('Fahrrad'));
    await tester.pumpAndSettle();
    await tester.enterText(field(tr.wishesLinkOptional), 'file:///tmp/a');
    await save();
    expect(dialog, findsOneWidget);
    expect(find.text(tr.mealsWebAddressNeeded), findsOneWidget);
    expect(stored().link, 'shop.example:Größe 128');
    await tester.enterText(field(tr.wishesLinkOptional), 'shop.example/rad');
    await tester.pumpAndSettle();
    expect(find.text(tr.mealsWebAddressNeeded), findsNothing);
    await save();
    expect(dialog, findsNothing);
    expect(stored().link, 'shop.example/rad');
  });
}
