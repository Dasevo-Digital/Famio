import 'dart:convert';

import 'package:famio/src/app.dart';
import 'package:famio/src/app_state.dart';
import 'package:famio/src/screens/location_screens.dart';
import 'package:famio_client/famio_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The map kept showing where the day before was (#701).
void main() {
  setUpAll(() => initializeDateFormatting('de'));

  testWidgets('the map of another day shows that day', (tester) async {
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({'tour.offered': true});
    FlutterSecureStorage.setMockInitialValues({});
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    // Today in Hamburg, yesterday in Munich.
    const hamburg = LatLng(53.55, 10.0), munich = LatLng(48.14, 11.58);
    final api = FamioApiClient(
      'https://famio.test',
      token: 't',
      httpClient: MockClient((request) async {
        if (request.url.path != '/api/location/history') {
          return http.Response('{}', 404);
        }
        // As over the network: not in the same frame.
        await Future<void>.delayed(const Duration(milliseconds: 300));
        final from = DateTime.parse(request.url.queryParameters['from']!);
        final c = from.isBefore(today.toUtc()) ? munich : hamburg;
        final at = from.toLocal().add(const Duration(hours: 1));
        return http.Response(
          jsonEncode({
            'points': [
              for (var i = 0; i < 3; i++)
                {
                  'lat': c.latitude + i * 0.002,
                  'lon': c.longitude + i * 0.002,
                  'at': at
                      .add(Duration(minutes: 10 * i))
                      .millisecondsSinceEpoch,
                },
            ],
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }),
    );
    const me = FamilyMember(id: 'm1', username: 'mama', displayName: 'Mama');
    final state = AppState();
    await state.init();
    state
      ..me = me
      ..engine = SyncEngine(
        store: LocalStore.open(':memory:'),
        api: api,
        memberId: me.id,
      );
    await tester.pumpWidget(FamioApp(state: state));
    await tester.pumpAndSettle();
    Navigator.of(tester.element(find.byType(Scaffold).first)).push(
      MaterialPageRoute<void>(
        builder: (_) => const LocationHistoryScreen(member: me),
      ),
    );
    await tester.pumpAndSettle();
    LatLng camera() =>
        MapCamera.of(tester.element(find.byType(PolylineLayer))).center;
    LatLng line() => tester
        .widget<PolylineLayer>(find.byType(PolylineLayer))
        .polylines
        .single
        .points
        .first;
    double off() => const Distance().as(LengthUnit.Kilometer, line(), camera());
    expect(off(), lessThan(2));

    await tester.tap(find.text('Gestern'));
    await tester.pump(const Duration(milliseconds: 50));
    // Not today's way under "Gestern" while it is loading.
    expect(find.byType(FlutterMap), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    await tester.pumpAndSettle();
    expect(line().latitude, closeTo(munich.latitude, 0.01));
    expect(off(), lessThan(2));

    await tester.tap(find.text('Heute'));
    await tester.pumpAndSettle();
    expect(line().latitude, closeTo(hamburg.latitude, 0.01));
    expect(off(), lessThan(2));
    await tester.pump(const Duration(seconds: 5));
  });
}
