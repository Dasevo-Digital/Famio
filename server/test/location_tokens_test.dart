import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:famio_server/famio_server.dart';
import 'package:famio_shared/famio_shared.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

const home = (53.5600, 9.9800);
const school = (53.5750, 9.9950);

/// The phones' location-only tokens and how they end:
///
/// - a new password keeps only the location token of the device it is
///   changed on, the one its app session set up or claimed (#610);
/// - the parents' code can be checked with the location token, once the
///   phone's app session ended elsewhere and sharing went on (#611);
/// - a report whose token was signed out meanwhile is refused and leaves no
///   device behind (#612);
/// - a token unused for 90 days and a member made a guest end sharing as a
///   sign-out does (#614).
void main() {
  late FamioServerApp app;
  late FamilyMember parent, teen;
  late List<String> audit;
  final ip = {'shelf.io.connection_info': _Info()};

  setUp(() async {
    audit = [];
    app = FamioServerApp.inMemory(auditLog: audit.add);
    parent = app.accounts.create(
      username: 'mama',
      displayName: 'Mama',
      isAdmin: true,
    );
    teen = app.accounts.create(
      username: 'teen',
      displayName: 'Teen',
      role: MemberRole.child,
    );
    await app.accounts.setPassword(teen.id, 'alt-Kennwort-17', check: false);
    await app.accounts.setPassword(parent.id, 'Mama-Kennwort-42', check: false);
    for (final (id, name, at) in [
      ('home', 'Zuhause', home),
      ('school', 'Schule', school),
    ]) {
      app.records.writeAsServer([
        SyncRecord(
          collection: Collections.places,
          id: id,
          data: Place(
            id: id,
            name: name,
            latitude: at.$1,
            longitude: at.$2,
            notifyMemberIds: [parent.id, teen.id],
          ).toData(),
          updatedAt: 0,
        ),
      ]);
    }
  });
  tearDown(() async {
    await app.close();
    Directory(app.dataDir).deleteSync(recursive: true);
  });

  Future<(int, Map<String, Object?>)> call(
    String method,
    String token,
    String path, [
    Object? body,
  ]) async {
    final r = await app.handler(
      Request(
        method,
        Uri.parse('http://famio.test/$path'),
        headers: {
          'authorization': 'Bearer $token',
          if (body != null) 'content-type': 'application/json',
        },
        body: body == null ? null : jsonEncode(body),
        context: ip,
      ),
    );
    final text = await r.readAsString();
    final decoded = text.isEmpty ? null : jsonDecode(text);
    return (
      r.statusCode,
      decoded is Map ? decoded.cast<String, Object?>() : <String, Object?>{},
    );
  }

  var second = 0;
  Map<String, Object?> fix((double, double) at) => LocationFix(
    latitude: at.$1,
    longitude: at.$2,
    accuracy: 10,
    // Each later than the one before.
    at: DateTime.now().toUtc().add(Duration(seconds: ++second)),
  ).toJson();

  Future<(int, Map<String, Object?>)> reportWith(
    String token,
    (double, double) at, {
    String device = 'Pixel',
    int? alertsSince,
  }) => call('POST', token, 'api/location/report', {
    'fixes': [fix(at)],
    'device': device,
    'alertsSince': ?alertsSince,
  });

  Future<int> report(
    String token,
    (double, double) at, {
    String device = 'Pixel',
  }) async => (await reportWith(token, at, device: device)).$1;

  /// The location token the app session [appSession] sets up.
  Future<String> deviceToken(String appSession, String device) async {
    final (status, body) = await call(
      'POST',
      appSession,
      'api/location/device-token',
      {'device': device},
    );
    expect(status, 201);
    return body['token'] as String;
  }

  Future<(int, Map<String, Object?>)> changePassword(String appSession) => call(
    'PUT',
    appSession,
    'api/me/password',
    {'currentPassword': 'alt-Kennwort-17', 'newPassword': 'Fahrrad-Wolke-93'},
  );

  MemberLocation? locationOf(String id) {
    final r = app.records.get(Collections.memberLocations, id);
    return r == null || r.deleted ? null : MemberLocation.fromRecord(r);
  }

  List<String> devices(String id) => [
    for (final r in app.db.select(
      'SELECT device_key FROM location_devices WHERE member_id = ?',
      [id],
    ))
      r['device_key'] as String,
  ];

  List<String> sharingEnded() => [
    for (final line in audit)
      if (line.contains('Standort')) line,
  ];

  group('a new password (#610)', () {
    test('ends the location tokens set up on other devices: they report '
        'nothing and read no place notices any more', () async {
      // Someone signed in with the teen's stolen password and set up a
      // location token on their device.
      final stolen = app.accounts.createSession(teen.id, device: 'Fremder');
      final spy = await deviceToken(stolen, 'Fremder');
      // The teen's own phone shares, the teen uses the laptop.
      final phoneApp = app.accounts.createSession(teen.id, device: 'Pixel');
      final phone = await deviceToken(phoneApp, 'Pixel');
      expect(await report(phone, home), 200);
      // A token from before the update knows no app session.
      final older = app.accounts.createSession(
        teen.id,
        device: 'Alt · Standort',
        scope: Accounts.locationScope,
      );
      final laptop = app.accounts.createSession(teen.id, device: 'Laptop');
      // Mama arrives at school: the family is told.
      final mamaApp = app.accounts.createSession(parent.id, device: 'Mac');
      final mamaPhone = await deviceToken(mamaApp, 'MamaPhone');
      expect(await report(mamaPhone, home, device: 'MamaPhone'), 200);
      expect(await report(mamaPhone, school, device: 'MamaPhone'), 200);
      var (status, body) = await reportWith(spy, home, alertsSince: 0);
      expect(status, 200);
      expect(body['alerts'], isNotEmpty, reason: 'what it read before');

      final (changed, answer) = await changePassword(laptop);
      expect(changed, 200);
      expect(
        answer['signedOut'],
        5,
        reason: 'the stolen session, the phone app, three location tokens',
      );
      for (final token in [spy, phone, older]) {
        (status, body) = await reportWith(token, school, alertsSince: 0);
        expect(status, 401);
        expect(body['alerts'], isNull);
      }
      // Nothing of them stays visible, and the family sees it ended.
      expect(locationOf(teen.id), isNull);
      expect(devices(teen.id), isEmpty);
      expect(sharingEnded(), hasLength(3));
      expect(
        sharingEnded(),
        contains(
          '[audit] @teen hat das Teilen des Standorts auf Pixel beendet',
        ),
      );
      // Mama's phone is not touched.
      expect(await report(mamaPhone, home, device: 'MamaPhone'), 200);
    });

    test('keeps the location token the changing session set up', () async {
      final phoneApp = app.accounts.createSession(teen.id, device: 'Pixel');
      final phone = await deviceToken(phoneApp, 'Pixel');
      expect(await report(phone, home), 200);
      final stolen = app.accounts.createSession(teen.id, device: 'Fremder');
      final spy = await deviceToken(stolen, 'Fremder');

      final (status, body) = await changePassword(phoneApp);
      expect(status, 200);
      expect(body['signedOut'], 2, reason: 'the stolen session and its token');
      expect(await report(phone, school), 200);
      expect(await report(spy, school), 401);
      expect(locationOf(teen.id)?.hasPosition, isTrue);
    });

    test('keeps a location token the app claimed after signing in again on '
        'the phone', () async {
      final firstApp = app.accounts.createSession(teen.id, device: 'Pixel');
      final phone = await deviceToken(firstApp, 'Pixel');
      expect(await report(phone, home), 200);
      // That session ended elsewhere; the app signs in again.
      app.accounts.deleteSession(firstApp);
      final again = app.accounts.createSession(teen.id, device: 'Pixel');
      final (claimed, answer) = await call(
        'POST',
        again,
        'api/location/device-token/link',
        {'token': phone},
      );
      expect(claimed, 200);
      expect(answer, {'ok': true});

      final (status, _) = await changePassword(again);
      expect(status, 200);
      expect(await report(phone, school), 200);
      expect(sharingEnded(), isEmpty);
    });
  });

  test('only the member\'s own location token can be claimed, and only '
      'with an app session', () async {
    final mamaApp = app.accounts.createSession(parent.id, device: 'Mac');
    final mamaPhone = await deviceToken(mamaApp, 'MamaPhone');
    final teenApp = app.accounts.createSession(teen.id, device: 'Laptop');
    final teenPhone = await deviceToken(teenApp, 'Pixel');

    final (other, refused) = await call(
      'POST',
      teenApp,
      'api/location/device-token/link',
      {'token': mamaPhone},
    );
    final (unknown, alike) = await call(
      'POST',
      teenApp,
      'api/location/device-token/link',
      {'token': 'kein-Token-den-es-gibt'},
    );
    // The same answer: nobody learns whether such a token exists.
    expect(other, 404);
    expect(unknown, 404);
    expect(refused, alike);
    expect(refused['error'], 'not_found');
    // A location token cannot claim, not even itself.
    final (selfClaim, _) = await call(
      'POST',
      teenPhone,
      'api/location/device-token/link',
      {'token': teenPhone},
    );
    expect(selfClaim, 401);

    // Mama's token still belongs to her phone's session.
    final (status, _) = await call('PUT', mamaApp, 'api/me/password', {
      'currentPassword': 'Mama-Kennwort-42',
      'newPassword': 'Garten-Laterne-61',
    });
    expect(status, 200);
    expect(await report(mamaPhone, home, device: 'MamaPhone'), 200);
  });

  test('the parents\' code is checked with the phone\'s location token, '
      'which unlocks nothing else (#611)', () async {
    final phoneApp = app.accounts.createSession(teen.id, device: 'Pixel');
    final phone = await deviceToken(phoneApp, 'Pixel');
    expect(await report(phone, home), 200);
    // The phone's app session ended elsewhere; its sharing goes on.
    app.accounts.deleteSession(phoneApp);

    var (status, body) = await call('POST', phone, 'api/location/code', {
      'code': '',
    });
    expect(status, 200);
    expect(body, {'ok': true, 'noCode': true});

    await app.locations.setCode('4711');
    for (final wrong in ['', '1234']) {
      (status, body) = await call('POST', phone, 'api/location/code', {
        'code': wrong,
      });
      expect(status, 403, reason: wrong);
      expect(body['error'], 'wrong_code');
    }
    (status, body) = await call('POST', phone, 'api/location/code', {
      'code': '4711',
    });
    expect(status, 200);
    expect(body['noCode'], isNull);
    // Nobody was paused by it.
    expect(locationOf(teen.id)?.state, SharingState.active);

    // Nothing else opens with it.
    for (final (method, path, request) in [
      ('GET', 'api/me', null),
      ('POST', 'api/sync', {'since': 0, 'changes': <Object?>[]}),
      ('GET', 'api/me/sessions', null),
      ('POST', 'api/location/pause', {'code': '4711'}),
      ('POST', 'api/location/resume', <String, Object?>{}),
      ('POST', 'api/location/device-token', {'device': 'Noch eins'}),
      ('PUT', 'api/me/password', {'newPassword': 'Fahrrad-Wolke-93'}),
    ]) {
      final (s, _) = await call(method, phone, path, request);
      expect(s, 401, reason: '$method $path');
    }
    expect(locationOf(teen.id)?.state, SharingState.active);

    // Signed out, the token checks nothing either.
    (status, _) = await call('POST', phone, 'api/auth/logout', {});
    expect(status, 200);
    (status, _) = await call('POST', phone, 'api/location/code', {
      'code': '4711',
    });
    expect(status, 401);
  });

  test('a report whose token was signed out while its body arrived is '
      'refused and leaves no device behind (#612)', () async {
    final phoneApp = app.accounts.createSession(teen.id, device: 'Pixel');
    final phone = await deviceToken(phoneApp, 'Pixel');
    expect(await report(phone, home), 200);
    final laptop = app.accounts.createSession(teen.id, device: 'Laptop');

    // The phone starts its next report; the body is still on its way.
    final body = StreamController<List<int>>();
    final pending = app.handler(
      Request(
        'POST',
        Uri.parse('http://famio.test/api/location/report'),
        headers: {
          'authorization': 'Bearer $phone',
          'content-type': 'application/json',
        },
        body: body.stream,
        context: ip,
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));
    // Meanwhile sharing ends there ("Meine Geräte", no code set).
    final sid = app.accounts.sessionIdOf(phone);
    final (status, _) = await call('DELETE', laptop, 'api/me/sessions/$sid');
    expect(status, 200);
    expect(locationOf(teen.id), isNull);

    body.add(
      utf8.encode(
        jsonEncode({
          'fixes': [fix(school)],
          'device': 'Pixel',
        }),
      ),
    );
    await body.close();
    final late = await pending;
    expect(late.statusCode, 401);
    expect(locationOf(teen.id), isNull);
    expect(devices(teen.id), isEmpty);
    expect(devices(teen.id), isNot(contains('ingress')));
    // Nobody hears two days later that a phone is silent.
    expect(
      app.locations.newlySilent(
        now: DateTime.now().add(const Duration(hours: 49)),
      ),
      isEmpty,
    );
  });

  test('a location token unused for 90 days ends sharing like a sign-out '
      '(#614)', () async {
    final phoneApp = app.accounts.createSession(teen.id, device: 'Pixel');
    final phone = await deviceToken(phoneApp, 'Pixel');
    expect(await report(phone, home), 200);
    expect(locationOf(teen.id)?.hasPosition, isTrue);
    // The phone stays off, and so does the laptop's app.
    app.db.execute('UPDATE sessions SET last_seen = 0 WHERE user_id = ?', [
      teen.id,
    ]);

    expect(app.accounts.deleteExpiredSessions(), 2);
    expect(await report(phone, school), 401);
    expect(locationOf(teen.id), isNull);
    expect(devices(teen.id), isEmpty);
    // Noted once, without blaming anybody.
    expect(sharingEnded(), [
      '[audit] Die Standortfreigabe von @teen auf Pixel ist abgelaufen '
          '(90 Tage ohne Meldung)',
    ]);
    expect(
      app.locations.newlySilent(
        now: DateTime.now().add(const Duration(hours: 49)),
      ),
      isEmpty,
    );
  });

  test('a member made a guest stops sharing (#614)', () async {
    final adminApp = app.accounts.createSession(parent.id, device: 'Mac');
    final teenApp = app.accounts.createSession(teen.id, device: 'Laptop');
    final phone = await deviceToken(teenApp, 'Pixel');
    expect(await report(phone, home), 200);

    final (status, _) = await call(
      'PATCH',
      adminApp,
      'api/admin/users/${teen.id}',
      {'role': 'guest'},
    );
    expect(status, 200);
    // The phone's service stops at its next report.
    expect(await report(phone, school), 401);
    expect(locationOf(teen.id), isNull);
    expect(devices(teen.id), isEmpty);
    expect(
      app.accounts.isLocationSession(teen.id, app.accounts.sessionIdOf(phone)),
      isFalse,
    );
    expect(
      sharingEnded(),
      contains(
        '[audit] @mama hat das Teilen des Standorts von @teen auf Pixel '
        'beendet',
      ),
    );
    // As a guest the member still uses the app.
    final (me, _) = await call('GET', teenApp, 'api/me');
    expect(me, 200);
    expect(
      app.locations.newlySilent(
        now: DateTime.now().add(const Duration(hours: 49)),
      ),
      isEmpty,
    );
  });
}

class _Info implements HttpConnectionInfo {
  @override
  InternetAddress get remoteAddress => InternetAddress.loopbackIPv4;
  @override
  int get remotePort => 1;
  @override
  int get localPort => 2;
}
