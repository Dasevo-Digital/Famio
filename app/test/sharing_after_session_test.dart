// A phone's location sharing has its own token and outlives the app's
// session (#610, #611):
//
// - a session that ended elsewhere (signed out on the laptop, a new
//   password there) leaves the service running: ending it on the phone
//   takes the parents' code, checked with the service's own token, from
//   the sign-in page; of an account the server removed nothing goes on;
// - signing in again claims the service's token for the new session, so a
//   new password changed on this phone keeps it;
// - another account signing in ends the service of the previous one.
import 'dart:convert';
import 'dart:io';

import 'package:famio/src/app.dart';
import 'package:famio/src/app_state.dart';
import 'package:famio/src/location/location_sharing.dart';
import 'package:famio_client/famio_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _members =
    '[{"id":"m1","username":"mama","displayName":"Mama","isAdmin":true},'
    '{"id":"m2","username":"mia","displayName":"Mia","role":"child"}]';

const _channel = MethodChannel('famio/location');

const _stillShares =
    'Dieses Telefon teilt weiter seinen Standort, auch wenn hier niemand '
    'angemeldet ist.';

/// The phone's native location service as the app sees it.
class _Phone {
  var enabled = true;
  String? token = 'loc-token';
  final calls = <String>[];
  Map<Object?, Object?>? started;

  int get stops => calls.where((c) => c == 'stop').length;

  Future<Object?> handle(MethodCall call) async {
    calls.add(call.method);
    switch (call.method) {
      case 'status':
        return {'enabled': enabled};
      case 'token':
        return token;
      case 'start':
        started = call.arguments as Map<Object?, Object?>;
        enabled = true;
        token = started!['token'] as String?;
      case 'stop':
        enabled = false;
        token = null;
    }
    return null;
  }
}

http.Response _json(int status, Object body) => http.Response(
  jsonEncode(body),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

/// A Famio server on loopback for signing in: mama (m1) and mia (m2).
class _Server {
  late final HttpServer _http;
  var _next = 0;

  /// Location tokens signed out here.
  final loggedOut = <String>[];

  /// Claimed location tokens: (app session, location token).
  final claimed = <(String, String)>[];

  /// The app sessions handed out.
  final sessions = <String>[];

  String get url => 'http://127.0.0.1:${_http.port}/';

  static const _accounts = {
    'mama': {'id': 'm1', 'username': 'mama', 'displayName': 'Mama'},
    'mia': {'id': 'm2', 'username': 'mia', 'displayName': 'Mia'},
  };

  Future<void> start() async {
    _http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _http.listen(_handle);
  }

  Future<void> close() => _http.close(force: true);

  Future<void> _handle(HttpRequest request) async {
    final body = await utf8.decoder.bind(request).join();
    final response = request.response..headers.contentType = ContentType.json;
    final path = request.uri.path;
    final token = request.headers.value('authorization')?.substring(7);
    void answer(int status, Object json) {
      response
        ..statusCode = status
        ..write(jsonEncode(json));
    }

    if (path.endsWith('api/auth/login')) {
      final username = (jsonDecode(body) as Map)['username'] as String;
      final session = 'session-${_next++}';
      sessions.add(session);
      answer(200, {'token': session, 'member': _accounts[username]});
    } else if (path.endsWith('api/auth/logout')) {
      if (token != null) loggedOut.add(token);
      answer(200, {'ok': true});
    } else if (path.endsWith('api/location/device-token/link')) {
      claimed.add((token!, (jsonDecode(body) as Map)['token'] as String));
      answer(200, {'ok': true});
    } else if (path.endsWith('api/sync')) {
      answer(200, {
        'rev': 1,
        'serverTime': DateTime.now().millisecondsSinceEpoch,
        'changes': <Object?>[],
      });
    } else if (path.endsWith('api/members')) {
      answer(200, _accounts.values.toList());
    } else {
      answer(404, {'error': 'not_found', 'message': 'Nicht gefunden'});
    }
    await response.close();
  }
}

/// Waits (for real) until [check] holds.
Future<void> _until(String what, bool Function() check) async {
  for (var i = 0; i < 200; i++) {
    if (check()) return;
    await Future<void>.delayed(const Duration(milliseconds: 25));
  }
  fail('waited in vain: $what');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => initializeDateFormatting('de'));

  late Directory dir;
  late _Phone phone;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('famio_sharing_');
    AppState.debugSupportDir = dir.path;
    FlutterSecureStorage.setMockInitialValues({});
    phone = _Phone();
    LocationSharing.debugSupported = true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, phone.handle);
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null);
    LocationSharing.debugSupported = null;
    LocationSharing.debugHttpClient = null;
    AppState.debugSupportDir = null;
    dir.deleteSync(recursive: true);
  });

  group('signed out elsewhere (#611)', () {
    /// What the server was asked with the service's own token.
    late List<String> asked;

    /// Answers the service's token: with [code] set, a parents' code is
    /// needed and only that one passes.
    void serviceAnswers({String? code}) {
      asked = [];
      LocationSharing.debugHttpClient = MockClient((r) async {
        final path = r.url.path;
        asked.add(
          '${r.headers['authorization']} '
          '${path.substring(path.indexOf('api/'))}'
          '${r.body.isEmpty ? '' : ' ${r.body}'}',
        );
        if (path.endsWith('api/location/code')) {
          if (code == null) return _json(200, {'ok': true, 'noCode': true});
          final given = (jsonDecode(r.body) as Map)['code'];
          return given == code
              ? _json(200, {'ok': true})
              : _json(403, {'error': 'wrong_code', 'message': 'Code falsch'});
        }
        return _json(200, {'ok': true});
      });
    }

    /// Signed in on the phone as Mia (m2), whose session the server no
    /// longer knows: [removed] says why.
    Future<AppState> signedIn(WidgetTester tester, {String? removed}) async {
      tester.view.physicalSize = const Size(1000, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({
        LocationSharing.ownerKey: const SharingOwner(
          server: 'http://famio.test/',
          memberId: 'm2',
        ).toJson(),
      });
      final state = AppState();
      await state.init();
      final engine = SyncEngine(
        store: LocalStore.open(':memory:')..setMeta('members', _members),
        api: FamioApiClient(
          'famio.test',
          httpClient: MockClient(
            (_) async => _json(401, {
              'error': removed ?? 'unauthorized',
              'message': 'Nicht angemeldet',
            }),
          ),
        ),
        memberId: 'm2',
      );
      state
        ..me = engine.members.last
        ..engine = engine
        // As signing in does.
        ..sharingWithoutSession = false;
      await tester.pumpWidget(FamioApp(state: state));
      await tester.pump();
      return state;
    }

    /// Signing out on the phone finds the session gone.
    Future<void> endedElsewhere(WidgetTester tester, AppState state) async {
      final done = state.signOut();
      for (var i = 0; i < 50 && state.me != null; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.pumpAndSettle();
      expect(await done, isTrue);
      expect(state.me, isNull);
    }

    testWidgets('the phone goes on sharing; "Beenden" on the sign-in page '
        'takes the parents\' code, checked with the service\'s token', (
      tester,
    ) async {
      serviceAnswers(code: '2468');
      final state = await signedIn(tester);
      await endedElsewhere(tester, state);

      expect(phone.stops, 0, reason: 'no stop without the code');
      expect(phone.enabled, isTrue);
      expect(asked, isEmpty, reason: 'its token is not signed out');
      expect(state.sharingWithoutSession, isTrue);
      expect(find.text(_stillShares), findsOneWidget);

      await tester.tap(find.text('Beenden'));
      await tester.pumpAndSettle();
      expect(find.text('Standortfreigabe beenden'), findsOneWidget);
      await tester.enterText(
        find.widgetWithText(TextField, 'Eltern-Code'),
        '1111',
      );
      await tester.tap(find.text('Beenden').last);
      await tester.pumpAndSettle();
      expect(find.text('Code falsch'), findsOneWidget);
      expect(phone.stops, 0);

      await tester.enterText(
        find.widgetWithText(TextField, 'Eltern-Code'),
        '2468',
      );
      await tester.tap(find.text('Beenden').last);
      await tester.pumpAndSettle();
      expect(find.text('Standortfreigabe beenden'), findsNothing);
      expect(phone.stops, 1);
      expect(asked, [
        'Bearer loc-token api/location/code {"code":""}',
        'Bearer loc-token api/location/code {"code":"1111"}',
        'Bearer loc-token api/location/code {"code":"2468"}',
        'Bearer loc-token api/auth/logout',
      ]);
      expect(state.sharingWithoutSession, isFalse);
      expect(find.text(_stillShares), findsNothing);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(LocationSharing.ownerKey), isNull);
    });

    testWidgets('of an account the server removed nothing goes on', (
      tester,
    ) async {
      serviceAnswers();
      final state = await signedIn(tester, removed: 'account_removed');
      await endedElsewhere(tester, state);
      expect(phone.stops, 1);
      expect(state.sharingWithoutSession, isFalse);
      expect(find.text(_stillShares), findsNothing);
    });

    testWidgets('after a restart the sign-in page still tells; without a '
        'parents\' code "Beenden" ends it at once', (tester) async {
      tester.view.physicalSize = const Size(1000, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({
        LocationSharing.ownerKey: const SharingOwner(
          server: 'http://famio.test/',
          memberId: 'm2',
        ).toJson(),
      });
      serviceAnswers();
      final state = AppState();
      await state.init();
      expect(state.sharingWithoutSession, isTrue);
      await tester.pumpWidget(FamioApp(state: state));
      await tester.pumpAndSettle();
      expect(find.text(_stillShares), findsOneWidget);

      await tester.tap(find.text('Beenden'));
      await tester.pumpAndSettle();
      expect(find.text('Standortfreigabe beenden'), findsNothing);
      expect(phone.stops, 1);
      expect(asked, [
        'Bearer loc-token api/location/code {"code":""}',
        'Bearer loc-token api/auth/logout',
      ]);
      expect(find.text(_stillShares), findsNothing);
    });
  });

  group('signing in on a sharing phone', () {
    late _Server server;
    setUp(() async {
      // flutter_test answers every HttpClient with 400; this needs the real
      // loopback connection.
      HttpOverrides.global = null;
      server = _Server();
      await server.start();
      phone.token = 'loc-old';
    });
    tearDown(() => server.close());

    ResolvedServer at(_Server s) => ResolvedServer(
      s.url,
      const ServerInfo(version: '2.0.63', setupRequired: false),
    );

    test('another account ends the service of the previous one', () async {
      SharedPreferences.setMockInitialValues({
        LocationSharing.ownerKey: SharingOwner(
          server: server.url,
          memberId: 'm2',
        ).toJson(),
      });
      final state = AppState();
      await state.init();
      expect(state.sharingWithoutSession, isTrue);
      await state.signIn(at(server), 'mama', 'geheim');
      expect(state.sharingWithoutSession, isFalse);
      await _until('the service stopped', () => phone.stops == 1);
      await _until('its token signed out', () => server.loggedOut.isNotEmpty);
      expect(server.loggedOut, ['loc-old']);
      expect(phone.calls, isNot(contains('start')));
      expect(server.claimed, isEmpty);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(LocationSharing.ownerKey), isNull);
      await state.signOut();
    });

    test('the same account claims the service\'s token for its new session '
        '(#610)', () async {
      SharedPreferences.setMockInitialValues({
        LocationSharing.ownerKey: SharingOwner(
          server: server.url,
          memberId: 'm1',
        ).toJson(),
      });
      final state = AppState();
      await state.init();
      await state.signIn(at(server), 'mama', 'geheim');
      await _until('claimed', () => server.claimed.isNotEmpty);
      expect(server.claimed, [(server.sessions.single, 'loc-old')]);
      expect(phone.stops, 0);
      expect(phone.started?['token'], 'loc-old');
      expect(server.loggedOut, isEmpty);
      // Closes the device database: Windows deletes no open file.
      await state.signOut();
    });

    test(
      'a service an older app started belongs to whoever signs in',
      () async {
        SharedPreferences.setMockInitialValues({});
        final state = AppState();
        await state.init();
        await state.signIn(at(server), 'mama', 'geheim');
        await _until('claimed', () => server.claimed.isNotEmpty);
        expect(phone.stops, 0);
        final prefs = await SharedPreferences.getInstance();
        expect(
          SharingOwner.tryParse(
            prefs.getString(LocationSharing.ownerKey),
          )?.memberId,
          'm1',
        );
        await state.signOut();
      },
    );
  });
}
