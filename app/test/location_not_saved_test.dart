// Switching on location sharing hands the phone its own token. When the
// phone cannot keep it (storage full, the keystore), sharing must not look
// switched on: it would stop with the next restart without a word. The new
// token, which nothing uses, is signed out (#621).
import 'dart:convert';

import 'package:famio/src/l10n.dart';
import 'package:famio/src/location/location_sharing.dart';
import 'package:famio_client/famio_client.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _channel = MethodChannel('famio/location');

http.Response _json(Object body) => http.Response(
  jsonEncode(body),
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late List<String> phone;
  late List<String> server;
  late bool keeps;
  late bool enabled;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    phone = [];
    server = [];
    keeps = false;
    enabled = true;
    LocationSharing.debugSupported = true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, (call) async {
          phone.add(call.method);
          if (call.method == 'start' && !keeps) {
            throw PlatformException(code: 'not_saved');
          }
          return switch (call.method) {
            'token' => 'running-token',
            'status' => {'enabled': enabled},
            _ => null,
          };
        });
    // What the phone's own token asks the server.
    LocationSharing.debugHttpClient = MockClient((r) async {
      server.add('${r.headers['authorization']} ${r.url.path}');
      return _json({'ok': true});
    });
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null);
    LocationSharing.debugSupported = null;
    LocationSharing.debugHttpClient = null;
  });

  FamioApiClient app() => FamioApiClient(
    'famio.test',
    token: 'app-token',
    httpClient: MockClient((r) async {
      if (r.url.path.endsWith('api/location/device-token')) {
        return _json({'token': 'loc-token'});
      }
      return _json({'ok': true});
    }),
  );

  Future<void> enable() => LocationSharing.enable(
    api: app(),
    serverUrl: 'https://famio.test/',
    certificatePin: null,
    device: 'Pixel',
    memberId: 'm1',
  );

  test('a token the phone cannot keep switches nothing on', () async {
    await expectLater(
      enable(),
      throwsA(
        isA<PlatformException>()
            .having((e) => e.code, 'code', 'not_saved')
            .having((e) => e.message, 'message', tr.locationAccessNotSaved),
      ),
    );
    expect(phone, ['start', 'stop']);
    expect(server, ['Bearer loc-token /api/auth/logout']);
    expect(await LocationSharing.owner(), isNull);
  });

  test('a kept token starts sharing for the member', () async {
    keeps = true;
    await enable();
    expect(phone, contains('start'));
    expect(phone, isNot(contains('stop')));
    expect(server, isEmpty);
    expect((await LocationSharing.owner())?.memberId, 'm1');
  });

  test('a later start that cannot keep it leaves the service as it '
      'was', () async {
    await LocationSharing.refresh(
      serverUrl: 'https://famio.test/',
      certificatePin: null,
      device: 'Pixel',
    );
    expect(phone.take(3), ['token', 'status', 'start']);
    expect(phone, isNot(contains('stop')));
    expect(server, isEmpty);
  });

  // The iPhone's keychain keeps the access when the app is deleted, the
  // switched-on state goes with the app: after a new installation, signing
  // in must not share again by itself with the old access (#501).
  test('an access left without a switched-on service is not started '
      '(#501)', () async {
    enabled = false;
    await LocationSharing.refresh(
      serverUrl: 'https://famio.test/',
      certificatePin: null,
      device: 'iPhone',
      memberId: 'm1',
      api: app(),
    );
    expect(phone, isNot(contains('start')));
    expect(server, isEmpty);
    expect(await LocationSharing.owner(), isNull);
  });
}
