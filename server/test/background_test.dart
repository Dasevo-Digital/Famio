import 'dart:async';
import 'dart:io';

import 'package:famio_server/famio_server.dart';
import 'package:famio_server/src/background.dart';
import 'package:famio_shared/famio_shared.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

/// One error in the work behind the scenes stopped that work for good, or
/// the whole server when a timer had started it (#334).
void main() {
  group('a queue', () {
    test(
      'goes on after a job that failed, and tells who asked for it',
      () async {
        final queue = SerialQueue();
        final done = <String>[];
        final failing = queue.run<void>(() => throw StateError('voll'));
        final next = queue.run(() async {
          done.add('zweiter');
          return 2;
        });
        await expectLater(failing, throwsStateError);
        expect(await next, 2);
        expect(await queue.run(() => 3), 3);
        expect(done, ['zweiter']);
      },
    );

    test('runs one after the other', () async {
      final queue = SerialQueue();
      final log = <String>[];
      final gate = Completer<void>();
      final first = queue.run(() async {
        log.add('a an');
        await gate.future;
        log.add('a aus');
      });
      final second = queue.run(() => log.add('b'));
      await Future<void>.delayed(Duration.zero);
      expect(log, ['a an']);
      gate.complete();
      await (first, second).wait;
      expect(log, ['a an', 'a aus', 'b']);
    });
  });

  group('in the background', () {
    test('an error is logged, not thrown into the server', () async {
      final log = <String>[];
      inBackground('probe', () => throw StateError('gleich'), log: log.add);
      inBackground('probe', () async {
        await Future<void>.delayed(Duration.zero);
        throw StateError('später');
      }, log: log.add);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(log, hasLength(2));
      expect(log, everyElement(startsWith('[probe] StateError')));
    });

    test('a database error is logged without the values', () {
      final db = sqlite3.openInMemory();
      addTearDown(db.close);
      db.execute('CREATE TABLE t (a TEXT UNIQUE)');
      final log = <String>[];
      void write() =>
          db.execute('INSERT INTO t VALUES (?)', ['Ibuprofen für Mia']);
      write();
      inBackground('probe', write, log: log.add);
      expect(log.single, contains('SqliteException'));
      expect(log.single, isNot(contains('Mia')));
    });
  });

  group('after a full disk', () {
    late FamioServerApp app;
    var asked = 0;

    setUp(() {
      asked = 0;
      app = FamioServerApp.inMemory(
        httpClient: MockClient((r) async {
          asked++;
          return http.Response(
            'BEGIN:VCALENDAR\r\nVERSION:2.0\r\nEND:VCALENDAR\r\n',
            200,
          );
        }),
      );
    });
    tearDown(() async {
      await app.close();
      Directory(app.dataDir).deleteSync(recursive: true);
    });

    void full(String table) => app.db.execute(
      'CREATE TRIGGER voll BEFORE INSERT ON $table BEGIN '
      "SELECT RAISE(ABORT, 'database or disk is full'); END",
    );
    void free() => app.db.execute('DROP TRIGGER voll');

    test('calendar subscriptions are fetched again', () async {
      app.records.writeAsServer([
        const SyncRecord(
          collection: Collections.calendarSubscriptions,
          id: 's1',
          data: {'name': 'Schule', 'url': 'https://cal.example.org/a.ics'},
          updatedAt: 1,
        ),
      ]);
      full('records');
      await expectLater(app.importer.refresh('s1'), throwsA(anything));
      free();
      final before = asked;
      final status = await app.importer.refresh('s1');
      expect(asked, before + 1);
      expect(status?.error, isNull);
      await app.importer.refreshAll();
      expect(asked, greaterThan(before + 1));
    });

    test('an account can still be removed', () async {
      final mama = app.accounts.create(username: 'mama', displayName: 'Mama');
      app.db.execute(
        'INSERT INTO caldav_accounts (id, user_id, name, server_url, username,'
        ' password, calendar_url, calendar_name, only_mine, private_import,'
        " created_at) VALUES ('a', ?, 'iCloud', 'https://dav.example.org/',"
        " 'u', 'p', 'https://dav.example.org/cal/', 'Familie', 0, 0, 0)",
        [mama.id],
      );
      app.db.execute(
        'CREATE TRIGGER voll BEFORE UPDATE ON caldav_accounts BEGIN '
        "SELECT RAISE(ABORT, 'database or disk is full'); END",
      );
      await expectLater(app.caldav.syncAll(), throwsA(anything));
      free();
      await app.caldav.disconnectUser(mama.id);
      expect(app.db.select('SELECT 1 FROM caldav_accounts'), isEmpty);
    });
  });
}
