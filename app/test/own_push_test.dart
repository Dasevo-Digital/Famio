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

    group('ends with the sign-in of the app (#718)', () {
      late SharedPreferences prefs;
      String? held;
      late List<String> started;

      setUp(() async {
        SharedPreferences.setMockInitialValues({'ownPush.enabled': true});
        prefs = await SharedPreferences.getInstance();
        held = null;
        started = [];
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async {
              calls.add(call.method);
              switch (call.method) {
                case 'start':
                  held = (call.arguments as Map)['token'] as String;
                  started.add(held!);
                case 'stop':
                  held = null;
                case 'token':
                  return held;
              }
              return null;
            });
      });

      /// A sign-in of [member] whose server answers a claim with [claim].
      Future<OwnPush> signIn(
        String session, {
        String member = 'm1',
        http.Response Function()? claim,
      }) async {
        final push = OwnPush(
          prefs,
          show: (notice, {required details}) async {},
        );
        await push.attach(
          FamioApiClient(
            'https://famio.test',
            token: session,
            httpClient: MockClient((r) async {
              requests.add(r.url.path.split('/').last);
              if (r.url.path.endsWith('/link')) {
                return claim?.call() ?? _json({'ok': true});
              }
              return _json({'token': 'notify-$session'});
            }),
          ),
          serverUrl: 'https://famio.test',
          pin: null,
          device: 'Pixel',
          memberId: member,
        );
        return push;
      }

      http.Response unknown() =>
          http.Response('{"error":"unknown_token","message":"?"}', 404);

      test('one from before is claimed, and goes on', () async {
        held = 'old';
        await signIn('a');
        expect(requests, ['link']);
        expect(started, ['old']);
        // Without a connection too, and with an older server.
        for (final answer in [
          () => http.Response('Route not found', 404),
          () => throw http.ClientException('offline'),
        ]) {
          final push = await signIn('a', claim: answer);
          expect(started.last, 'old');
          expect(push.active, isTrue);
        }
        expect(held, 'old');
      });

      test(
        'signed in again on this phone: a new one instead of silence',
        () async {
          final push = await signIn('a');
          // Never set up on this phone: nothing starts by itself.
          expect(started, isEmpty);
          await push.setEnabled(true);
          expect(started, ['notify-a']);
          await push.detach();
          expect(held, isNull);
          final again = await signIn('b');
          expect(started.last, 'notify-b');
          expect(again.active, isTrue);
          // The app's old session ended elsewhere, the service did not notice.
          final third = await signIn('c', claim: unknown);
          expect(started.last, 'notify-c');
          expect(third.active, isTrue);
        },
      );

      test('ended in the list of devices: it stays off', () async {
        await (await signIn('a')).setEnabled(true);
        final push = await signIn('a', claim: unknown);
        expect(started, ['notify-a']);
        expect(held, isNull);
        expect(push.active, isFalse);
      });

      test('another member decides anew', () async {
        final push = await signIn('a');
        await push.setEnabled(true);
        await push.detach();
        final other = await signIn('b', member: 'm2');
        expect(started, ['notify-a']);
        expect(other.active, isFalse);
      });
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
