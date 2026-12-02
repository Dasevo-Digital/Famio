import 'dart:convert';
import 'dart:io';

import 'package:famio/src/app_state.dart';
import 'package:famio_client/famio_client.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _members =
    '[{"id":"m1","username":"mama","displayName":"Mama"},'
    '{"id":"m2","username":"papa","displayName":"Papa"}]';

/// The kinds of notifications this device keeps for what it shows itself
/// (#344) belong to one account: another account on the device has its
/// own, signing out takes them away, and back in the foreground they are
/// asked for again.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Map<String, List<String>> serverOff;
  late Directory dir;

  setUp(() {
    serverOff = {
      'm1': ['chat'],
      'm2': [],
    };
    SharedPreferences.setMockInitialValues({
      // Kept for all accounts alike before.
      'noticeChoices': '{"off":["places"]}',
    });
    FlutterSecureStorage.setMockInitialValues({});
    dir = Directory.systemTemp.createTempSync('famio_notice_choices_');
    AppState.debugSupportDir = dir.path;
  });
  tearDown(() {
    AppState.debugSupportDir = null;
    dir.deleteSync(recursive: true);
    TestWidgetsFlutterBinding.instance.handleAppLifecycleStateChanged(
      AppLifecycleState.resumed,
    );
  });

  SyncEngine engineOf(String memberId) => SyncEngine(
    store: LocalStore.open(':memory:')..setMeta('members', _members),
    api: FamioApiClient(
      'localhost:1',
      httpClient: MockClient((request) async {
        if (request.url.path == '/api/me/notice-kinds') {
          return http.Response(
            jsonEncode({'off': serverOff[memberId]}),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response('{}', 200);
      }),
    ),
    memberId: memberId,
  );

  Future<AppState> signedIn(SyncEngine engine) async {
    final state = AppState();
    await state.init();
    state
      ..serverUrl = 'https://famio.example'
      ..me = engine.members.firstWhere((m) => m.id == engine.memberId)
      ..engine = engine;
    return state;
  }

  test('per account: another account on the device has its own', () async {
    final mama = engineOf('m1');
    final state = await signedIn(mama);
    // The old shared key counts for nobody.
    expect(state.noticeChoices.off, isEmpty);
    expect(await state.reloadNoticeChoices(), isNotNull);
    expect(state.noticeChoices.off, {NoticeCategory.chat});
    // Papa on the same device, without having asked his server yet.
    final papa = engineOf('m2');
    state.engine = papa;
    expect(state.noticeChoices.off, isEmpty);
    state.engine = mama;
    expect(state.noticeChoices.off, {NoticeCategory.chat});
    await mama.dispose();
    await papa.dispose();
  });

  test('signing out takes them away', () async {
    final mama = engineOf('m1');
    final state = await signedIn(mama);
    await state.reloadNoticeChoices();
    final prefs = await SharedPreferences.getInstance();
    expect(
      prefs.getKeys().where((k) => k.startsWith(AppState.noticeChoicesPrefix)),
      hasLength(1),
    );
    await state.signOut(notice: 'Von einem anderen Gerät abgemeldet');
    expect(
      prefs.getKeys().where((k) => k.startsWith('noticeChoices')),
      isEmpty,
    );
    expect(state.noticeChoices.off, isEmpty);
  });

  test('back in the foreground they are asked for again', () async {
    final mama = engineOf('m1');
    final state = await signedIn(mama);
    await state.reloadNoticeChoices();
    expect(state.noticeChoices.off, {NoticeCategory.chat});
    // Switched on another device meanwhile.
    serverOff['m1'] = ['events'];
    TestWidgetsFlutterBinding.instance
      ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
      ..handleAppLifecycleStateChanged(AppLifecycleState.hidden)
      ..handleAppLifecycleStateChanged(AppLifecycleState.paused)
      ..handleAppLifecycleStateChanged(AppLifecycleState.hidden)
      ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
      ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(state.noticeChoices.off, {NoticeCategory.events});
    await mama.dispose();
  });
}
