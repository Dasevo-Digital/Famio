// What Famio reads and writes outside itself, on a real Android: the
// phone's calendars, of which the family gets nothing but times (#691), and
// the folder for the weekly backups without a server (#711).
//
//   tool/android_review_tests.py emulator-<port>
//     --file integration_test/review_device_access_test.dart
import 'dart:convert';
import 'dart:io';

import 'package:famio/src/app.dart';
import 'package:famio/src/app_state.dart';
import 'package:famio/src/data/auto_backup.dart';
import 'package:famio/src/platform/device_calendar.dart';
import 'package:famio_client/famio_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider/path_provider.dart';

import 'catalog_android_test.dart' show b64, hostOk;
import 'catalog_kit.dart';
import 'fresh_start.dart';

void main() {
  catalogBinding();

  testWidgets('#691 Kalender vom Handy: nur Zeiten', (tester) async {
    final family = await theFamily();
    final state = await startApp(tester);
    final now = DateTime.now();
    DateTime at(int day, int hour, [int minute = 0]) =>
        DateTime(now.year, now.month, now.day + day, hour, minute);
    Map<String, Object?> event(
      String title,
      DateTime start,
      DateTime end, [
      Map<String, Object?> more = const {},
    ]) => {
      'title': title,
      'start': start.millisecondsSinceEpoch,
      'end': end.millisecondsSinceEpoch,
      ...more,
    };
    DateTime day(int days) => DateTime.utc(now.year, now.month, now.day + days);

    Future<void> fill(List<Map<String, Object?>> events) => hostOk(
      'calendar ${b64(jsonEncode({'name': 'Geheimprojekt', 'events': events}))}',
    );
    await fill([
      event('Personalgespräch', at(1, 10), at(1, 12)),
      event('Betriebsarzt', at(1, 11, 30), at(1, 13)),
      event('Mittag', at(1, 15), at(1, 16), {'free': true}),
      event('Abgesagt', at(1, 17), at(1, 18), {'cancelled': true}),
      event('Abgelehnt', at(1, 19), at(1, 20), {'declined': true}),
      event('Messe', day(3), day(5), {'allDay': true}),
      event('Zu weit weg', at(80, 9), at(80, 10)),
    ]);

    // Android asks, a person answers.
    expect(await DeviceCalendar.granted(), isFalse);
    final asked = DeviceCalendar.request();
    await hostOk('permissions allow 20');
    expect(await asked, isTrue);

    final work = (await DeviceCalendar.calendars()).singleWhere(
      (c) => c.name == 'Geheimprojekt',
    );
    await state.phoneCalendars.choose({work.id});

    final other = await sessionOf(family.bea);
    Future<BusyTimes?> told() async {
      final all = await pull(other, Collections.busyTimes);
      final record = all.values.where((r) => !r.deleted).firstOrNull;
      if (record == null) return null;
      // Nothing of what the appointments are about.
      final raw = jsonEncode(record.toJson());
      for (final word in [
        'Geheimprojekt',
        'Personalgespräch',
        'Betriebsarzt',
        'Messe',
      ]) {
        expect(raw, isNot(contains(word)));
      }
      expect(record.data.keys.toSet(), {
        'memberId',
        'from',
        'to',
        'blocks',
        'days',
        'updatedAt',
      });
      return BusyTimes.fromRecord(record);
    }

    int ms(DateTime time) => time.millisecondsSinceEpoch;
    await eventually(tester, 'die Zeiten beim anderen Elternteil', () async {
      return await told() != null;
    });
    final first = (await told())!;
    expect(first.blocks, [(start: ms(at(1, 10)), end: ms(at(1, 13)))]);
    expect(first.days, [(first: day(3), last: day(4))]);
    expect(
      await pull(await sessionOf(family.guest), Collections.busyTimes),
      isEmpty,
    );

    // Something new in the phone's calendar arrives by itself.
    await fill([event('Zahnarzt', at(2, 8), at(2, 9))]);
    await eventually(tester, 'der neue Termin', () async {
      return (await told())?.blocks.length == 2;
    });
    expect((await told())!.blocks.last, (
      start: ms(at(2, 8)),
      end: ms(at(2, 9)),
    ));

    await state.phoneCalendars.turnOff();
    await eventually(
      tester,
      'nach dem Ausschalten ist nichts mehr da',
      () async {
        return await told() == null;
      },
    );
    await finish(tester, state);
  });

  testWidgets('#711 ohne Server: Sicherung in einen Ordner des Handys', (
    tester,
  ) async {
    await freshStart();
    AutoBackup.startDelay = const Duration(days: 1);
    final state = AppState();
    await state.init();
    await tester.pumpWidget(FamioApp(state: state));
    await tester.pumpAndSettle();
    await state.startLocal(displayName: 'Marie');
    await tester.pumpAndSettle();
    state.engine!.put(Collections.notes, 'n1', {'title': 'Nur hier'});
    final file = await state.files!.uploadBytes(
      bytes: List.generate(3 << 20, (i) => i % 251),
      name: 'brief.pdf',
      mime: 'application/pdf',
    );
    state.engine!.put(Collections.documents, 'd1', {
      'title': 'Brief',
      'category': 'other',
      'file': file.toJson(),
    });

    Future<List<String>> inFolder() async => [
      for (final line in (await hostOk('folder list')).split('\n'))
        if (line.trim().isNotEmpty) line.trim(),
    ];
    await hostOk('folder make');
    final backup = state.autoBackup;
    // Android's own picker, answered like a person would.
    final picked = backup.folders.pick(title: 'Ordner');
    await hostOk('folder pick');
    final folder = (await picked)!;
    expect(folder.name, 'FamioE2E');

    await backup.turnOn(folder, 'e2e Passwort 711');
    await eventually(tester, 'die erste Sicherung', () async {
      return !backup.running;
    });
    expect(backup.problem, isNull);
    expect(backup.last, isNotNull);
    for (var i = 0; i < 3; i++) {
      expect(await backup.run(), isTrue, reason: 'Sicherung ${i + 2}');
    }
    final names = await inFolder();
    expect(names, contains('fremd.txt'));
    final own = names.where((n) => n.startsWith('famio-auto-')).toList();
    expect(own, hasLength(3), reason: '$names');
    expect(names, hasLength(4));

    // Everything comes back from the newest.
    own.sort(
      (a, b) => a.length != b.length ? a.length - b.length : a.compareTo(b),
    );
    final copy = '${(await getTemporaryDirectory()).path}/zurueck';
    await backup.folders.read(folder.token, own.last, copy);
    await state.resetLocal();
    expect(backup.active, isFalse);
    expect((await inFolder()).length, 4, reason: 'the files stay');
    await state.restoreLocalBackup(copy, 'e2e Passwort 711');
    await tester.pumpAndSettle();
    expect(
      state.engine!.record(Collections.notes, 'n1')!.data['title'],
      'Nur hier',
    );
    expect(await state.files!.bytes(file), hasLength(3 << 20));
    File(copy).deleteSync();

    // Given back with "Alle Daten löschen": chosen anew. Then it is gone.
    final again = backup.folders.pick(title: 'Ordner');
    await hostOk('folder pick');
    await backup.turnOn((await again)!, 'e2e Passwort 711');
    await eventually(tester, 'die Sicherung danach', () async {
      return !backup.running;
    });
    expect(backup.problem, isNull);
    await hostOk('folder drop');
    expect(await backup.run(), isFalse);
    expect(backup.problem, AutoBackupProblem.folder);

    await state.resetLocal();
    await tester.pumpAndSettle();
  });
}
