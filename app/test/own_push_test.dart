import 'dart:convert';

import 'package:famio/src/l10n.dart';
import 'package:famio/src/push/own_push.dart';
import 'package:famio_client/famio_client.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, Object?> _notice(int id) => {
  'id': id,
  'at': DateTime(2026, 11, 4, 17).toIso8601String(),
  'title': 'Neue Anmeldung',
  'body': 'Famio auf einem neuen Gerät',
  'tag': 'key',
};

http.Response _json(Object body) => http.Response(
  jsonEncode(body),
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'a notice the system will not show does not stop the later ones',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      // The first call starts after the newest notice; then two batches.
      final batches = [
        {'notices': <Object?>[], 'last': 0},
        {
          'notices': [_notice(1), _notice(2)],
          'last': 2,
        },
        {
          'notices': [_notice(3)],
          'last': 3,
        },
      ];
      final api = FamioApiClient(
        'localhost:1',
        httpClient: MockClient((request) async {
          if (batches.isEmpty) {
            await Future<void>.delayed(const Duration(milliseconds: 50));
            return _json({'notices': [], 'last': 3});
          }
          return _json(batches.removeAt(0));
        }),
      );
      final shown = <int>[];
      final push = OwnPush(
        prefs,
        show: (notice, {required details}) async {
          // Like a Linux desktop without a notification service.
          if (notice.id == 1) throw StateError('no notification service');
          shown.add(notice.id);
        },
      );
      await push.attach(
        api,
        serverUrl: 'localhost:1',
        pin: null,
        device: 'Mac',
      );
      final end = DateTime.now().add(const Duration(seconds: 5));
      while (shown.length < 2 && DateTime.now().isBefore(end)) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      await push.detach();
      expect(shown, [2, 3]);
    },
  );

  group('the Android service', () {
    const channel = MethodChannel('famio/notify');
    late List<String> calls;
    late bool keeps;
    late List<String> signedOut;
    late List<String> requests;

    setUp(() {
      OwnPush.debugNative = true;
      calls = [];
      keeps = true;
      signedOut = [];
      requests = [];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call.method);
            if (call.method == 'start' && !keeps) {
              // MainActivity: the access did not reach the disk.
              throw PlatformException(code: 'not_saved');
            }
            return null;
          });
      OwnPush.signOutClient = (url, {token, pinnedCertificate}) {
        signedOut.add(token!);
        return FamioApiClient(
          url,
          token: token,
          httpClient: MockClient((r) async => _json({})),
        );
      };
    });
    tearDown(() {
      OwnPush.debugNative = null;
      OwnPush.signOutClient = null;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    Future<OwnPush> attached() async {
      SharedPreferences.setMockInitialValues({});
      final push = OwnPush(
        await SharedPreferences.getInstance(),
        show: (notice, {required details}) async {},
      );
      await push.attach(
        FamioApiClient(
          'https://famio.test',
          token: 'session',
          httpClient: MockClient((r) async {
            requests.add('${r.method} ${r.url.path}');
            return _json({'token': 'notify-token'});
          }),
        ),
        serverUrl: 'https://famio.test',
        pin: null,
        device: 'Pixel',
      );
      return push;
    }

    test('an access the phone cannot keep is reported, not taken as on '
        '(#607)', () async {
      keeps = false;
      final push = await attached();
      await expectLater(
        push.setEnabled(true),
        throwsA(
          isA<PlatformException>().having(
            (e) => e.message,
            'message',
            tr.pushAccessNotSaved,
          ),
        ),
      );
      expect(calls, ['requestPermission', 'start']);
      // Switched off again; the new token, which nothing uses, is gone.
      expect(push.active, isFalse);
      expect(requests, ['POST /api/notifications/device-token']);
      expect(signedOut, ['notify-token']);
    });

    test('a kept access switches on as before', () async {
      final push = await attached();
      await push.setEnabled(true);
      expect(calls, ['requestPermission', 'start']);
      expect(push.active, isTrue);
      expect(signedOut, isEmpty);
    });
  });
}
