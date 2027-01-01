// ignore_for_file: implementation_imports
import 'package:clock/clock.dart';
import 'package:famio/src/data/family_extras.dart';
import 'package:famio/src/data/phone_calendars.dart';
import 'package:famio/src/data/pocket_money.dart';
import 'package:famio/src/secure_vault.dart';
import 'package:famio_client/famio_client.dart';
import 'package:famio_client/src/platform/platform.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The device's database, without room for another entry while [full].
class _Device implements RecordBackend {
  final _db = openRecordBackend(':memory:');
  var full = false;

  void _room() {
    if (full) throw const DeviceStorageException(13);
  }

  @override
  void put(SyncRecord record, {required bool dirty}) {
    _room();
    _db.put(record, dirty: dirty);
  }

  @override
  void setMeta(String key, String? value) {
    _room();
    _db.setMeta(key, value);
  }

  @override
  Iterable<(SyncRecord, bool)> load() => _db.load();
  @override
  void markClean(String collection, String id) => _db.markClean(collection, id);
  @override
  void remove(String collection, String id) => _db.remove(collection, id);
  @override
  void removeCleanDeleted() => _db.removeCleanDeleted();
  @override
  void begin() => _db.begin();
  @override
  void commit() => _db.commit();
  @override
  void rollback() => _db.rollback();
  @override
  String? getMeta(String key) => _db.getMeta(key);
  @override
  void compact() => _db.compact();
  @override
  void keepCopy(bool keep) {}
  @override
  void close() => _db.close();
}

/// What Famio notes by itself does not tell of a full device: nobody has just
/// entered anything. It is done once there is room (#733).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => initializeDateFormatting('de'));

  test('pocket money without a server', () async {
    final device = _Device();
    final engine =
        SyncEngine(
          store: LocalStore.fromBackend(device),
          api: FamioApiClient.local(),
          memberId: 'm1',
        )..setLocalMembers(const [
          FamilyMember(id: 'm1', username: 'a', displayName: 'Mama'),
          FamilyMember(
            id: 'k',
            username: 'k',
            displayName: 'Lena',
            role: MemberRole.child,
          ),
        ]);
    int bookOn(DateTime day) =>
        withClock(Clock.fixed(day), () => PocketMoney.book(engine));
    final monday = DateTime(2027, 3, 1, 12);
    bookOn(monday);
    engine.saveAllowance(
      Allowance(
        memberId: 'k',
        weeklyCents: 200,
        payday: DateTime.saturday,
        since: monday,
      ),
    );
    var told = 0;
    engine.storageFailures.listen((_) => told++);
    device.full = true;
    for (var i = 0; i < 3; i++) {
      expect(bookOn(DateTime(2027, 3, 8, 12)), 0);
      await Future<void>.delayed(Duration.zero);
    }
    expect(told, 0);
    device.full = false;
    expect(bookOn(DateTime(2027, 3, 8, 12)), 1);
  });

  test('the calendars of the phone', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final now = DateTime.now();
    final tomorrow = DateTime(now.year, now.month, now.day + 1, 9);
    var meetings = <Map<String, Object?>>[];
    const channel = MethodChannel('famio/device_calendar');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          ..setMockMethodCallHandler(
            channel,
            (call) async => switch (call.method) {
              'granted' || 'request' => true,
              'calendars' => [
                {'id': 'work', 'name': 'Arbeit', 'account': 'Firma'},
              ],
              _ => meetings,
            },
          );
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final device = _Device();
    final engine = SyncEngine(
      store: LocalStore.fromBackend(device)
        ..setMeta(
          'members',
          '[{"id":"m1","username":"mama","displayName":"Mama"}]',
        ),
      api: FamioApiClient('localhost:1'),
      memberId: 'm1',
    );
    var told = 0;
    engine.storageFailures.listen((_) => told++);
    final calendars = PhoneCalendars(vault: () => SecureVault.memory(prefs));
    addTearDown(calendars.detach);
    await calendars.attach(engine);
    await calendars.choose({'work'});
    List<BusyBlock> blocks() => BusyTimes.fromRecord(
      engine.records(Collections.busyTimes).single,
    ).blocks;
    expect(blocks(), isEmpty);
    meetings = [
      {
        'start': tomorrow.millisecondsSinceEpoch,
        'end': tomorrow.add(const Duration(hours: 1)).millisecondsSinceEpoch,
      },
    ];
    device.full = true;
    for (var i = 0; i < 3; i++) {
      await calendars.refresh(force: true);
      await Future<void>.delayed(Duration.zero);
    }
    expect(told, 0);
    expect(blocks(), isEmpty);
    device.full = false;
    await calendars.refresh(force: true);
    expect(blocks(), hasLength(1));
  });
}
