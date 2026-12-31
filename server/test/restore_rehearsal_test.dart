import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:famio_server/famio_server.dart';
import 'package:famio_server/src/backup/backup_job.dart';
import 'package:famio_server/src/backup/restore_rehearsal.dart';
import 'package:famio_shared/famio_shared.dart';
import 'package:path/path.dart' as p;
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';
import 'package:timezone/timezone.dart' as tz;

/// A restore rehearsed with a copy of a backup (#712): on real, encrypted
/// files, as on a server.
void main() {
  final key = 'ab' * 32;
  late Directory data;
  late FamioServerApp app;
  late BackupJob job;
  late DateTime now;
  late String papa;

  setUp(() {
    FamioServerApp.initTimeZones();
    data = Directory.systemTemp.createTempSync('famio_rehearsal_');
    now = DateTime.utc(2026, 12, 31, 4);
    app = FamioServerApp(
      db: openFamioDatabase(p.join(data.path, 'famio.db'), hexKey: key),
      dataDir: data.path,
      dataKey: key,
      location: tz.getLocation('Europe/Berlin'),
      passwordRounds: FamioServerApp.testPasswordRounds,
      backupDir: 'off',
    );
    job = BackupJob(
      db: app.db,
      blobs: app.files.blobs,
      dir: p.join(data.path, 'backups'),
      dbPath: p.join(data.path, 'famio.db'),
      blobsPath: p.join(data.path, 'files.db'),
      hexKey: key,
      location: () => tz.getLocation('Europe/Berlin'),
      clock: () => now,
    );
    String member(String name, {bool admin = false}) => app.accounts
        .create(
          username: name,
          displayName: name,
          passwordHash: 'x',
          isAdmin: admin,
        )
        .id;
    member('mama', admin: true);
    papa = member('papa');
    app.records.writeAs(papa, [
      // More than one page of the sync.
      for (var i = 0; i < 1100; i++)
        SyncRecord(
          collection: Collections.notes,
          id: 'n$i',
          data: {'title': 'Notiz $i', 'text': 'x'},
          updatedAt: 1000 + i,
        ),
    ]);
  });
  tearDown(() async {
    job.stop();
    await app.close();
    data.deleteSync(recursive: true);
  });

  Future<void> document() async {
    final file = await app.files.save(
      owner: papa,
      name: 'Zeugnis.pdf',
      mime: 'application/pdf',
      body: Stream.value(List.filled(300000, 7)),
    );
    app.records.writeAs(papa, [
      SyncRecord(
        collection: Collections.documents,
        id: 'd1',
        data: FamilyDocument(
          id: 'd1',
          title: 'Zeugnis',
          category: DocumentCategory.school,
          file: FileRef(
            id: file.id,
            name: file.name,
            mime: file.mime,
            size: 300000,
          ),
        ).toData(),
        updatedAt: 5000,
      ),
    ]);
  }

  /// Name and contents of everything in [folder].
  Map<String, String> contents(String folder) => {
    for (final f in Directory(
      folder,
    ).listSync(recursive: true).whereType<File>())
      p.relative(f.path, from: folder):
          '${sha256.convert(f.readAsBytesSync())}',
  };

  /// Changes the backed-up famio.db in [name].
  void tamper(String name, String sql) {
    final path = p.join(job.folder(name)!.path, 'famio.db');
    final db = openEncrypted(path, hexKey: key)..execute(sql);
    db.close();
  }

  test('starts a server, reads everything and opens a file', () async {
    await document();
    final backup = await job.run();
    final before = contents(job.folder(backup.name)!.path);
    final sessions = app.db.select('SELECT * FROM sessions').length;

    final result = await job.rehearse(backup.name);

    expect(result.problems, isEmpty);
    expect((result.members, result.records), (2, 1101));
    expect(result.fileRead, isTrue);
    expect(contents(job.folder(backup.name)!.path), before);
    expect(app.db.select('SELECT * FROM sessions'), hasLength(sessions));
    expect(
      Directory(job.dir).listSync().map((e) => p.basename(e.path)),
      unorderedEquals([backup.name, 'last-rehearsal.json']),
    );
    // Kept for the next start of the server.
    expect(RestoreRehearsal.load(job.dir)!.records, 1101);
    expect((job.status()['lastRehearsal']! as Map)['ok'], isTrue);
  });

  test('without files.db the rest is still tried', () async {
    await document();
    final backup = await job.run();
    File(p.join(job.folder(backup.name)!.path, 'files.db')).deleteSync();
    final result = await job.rehearse(backup.name);
    expect(result.problems, isEmpty);
    expect((result.records, result.fileRead), (1101, false));
  });

  test('says why no server starts with it', () async {
    Future<String> after(String sql) async {
      now = now.add(const Duration(days: 1));
      final name = (await job.run()).name;
      tamper(name, sql);
      final result = await job.rehearse(name);
      expect(result.ok, isFalse);
      return result.problems.single;
    }

    expect(
      await after('PRAGMA user_version = ${databaseVersion + 1}'),
      contains('neueren Famio-Version'),
    );
    expect(await after('DROP TABLE sessions'), contains('Probestart'));
    expect(await after('DELETE FROM users'), contains('keinen Administrator'));
    expect(
      await after("UPDATE records SET data = '{\"title\":42}'"),
      contains('Kein Eintrag'),
    );
    // Not one of them has cost a backup.
    expect(job.list(), hasLength(4));
    expect(job.list().every((b) => b.check?.ok ?? false), isTrue);
  });

  test('a file that does not open is a problem', () async {
    await document();
    final name = (await job.run()).name;
    final path = p.join(job.folder(name)!.path, 'files.db');
    final blobs = openEncrypted(path, hexKey: key)
      ..execute('DELETE FROM blobs WHERE seq = 0');
    blobs.close();
    final result = await job.rehearse(name);
    expect(result.problems.single, contains('Datei aus der Sicherung'));
  });

  test(
    'by night once in thirty days, after a failure the next night',
    () async {
      // A copy left behind by a server that was stopped.
      Directory(p.join(job.dir, '.rehearsal-alt')).createSync(recursive: true);
      Future<DateTime?> night() async {
        job.start();
        while (job.running) {
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
        // The rehearsal follows the backup.
        for (var i = 0; i < 400 && job.lastRehearsal?.at != now; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
        job.stop();
        return job.lastRehearsal?.at;
      }

      final first = now;
      expect(await night(), first);
      expect(
        Directory(p.join(job.dir, '.rehearsal-alt')).existsSync(),
        isFalse,
      );
      now = first.add(const Duration(days: 29));
      expect(await night(), first);
      now = first.add(const Duration(days: 30));
      expect(await night(), now);

      app.db.execute('PRAGMA user_version = ${databaseVersion + 1}');
      now = now.add(const Duration(days: 30));
      expect(await night(), now);
      expect(job.lastRehearsal!.ok, isFalse);
      app.db.execute('PRAGMA user_version = $databaseVersion');
      now = now.add(const Duration(days: 1));
      expect(await night(), now);
      expect(job.lastRehearsal!.ok, isTrue);
    },
  );

  test('a server nobody is set up on yet is no failure', () async {
    // Its first backup runs at the first start, before the first account.
    for (final m in app.accounts.members()) {
      app.db.execute('DELETE FROM users WHERE id = ?', [m.id]);
    }
    app.db.execute('DELETE FROM records');
    final early = (await job.run()).name;
    expect((await job.rehearse(early)).ok, isFalse, reason: 'asked for, told');
    expect(job.lastRehearsal, isNull);
    app.accounts.create(username: 'mama', displayName: 'Mama', isAdmin: true);
    now = now.add(const Duration(days: 1));
    expect((await job.rehearse((await job.run()).name)).ok, isTrue);
    expect((await job.rehearse(early)).noAccounts, isTrue);
    expect(job.lastRehearsal!.ok, isTrue);
  });

  test('admins only; the setup list warns after a failure', () async {
    final server = FamioServerApp.inMemory();
    addTearDown(server.close);
    String token(String name, {bool admin = false}) =>
        server.accounts.createSession(
          server.accounts
              .create(
                username: name,
                displayName: name,
                passwordHash: 'x',
                isAdmin: admin,
              )
              .id,
          method: 'password',
        );
    final (admin, other) = (token('mama', admin: true), token('papa'));
    var language = 'de';
    Future<(int, Map)> call(String method, String path, String token) async {
      final r = await server.handler(
        Request(
          method,
          Uri.parse('http://famio.test/$path'),
          headers: {
            'authorization': 'Bearer $token',
            'accept-language': language,
          },
        ),
      );
      return (r.statusCode, jsonDecode(await r.readAsString()) as Map);
    }

    const path = 'api/admin/backups/rehearse';
    expect((await call('POST', path, admin)).$1, 404);
    final backup = await server.backups!.run();
    expect((await call('POST', path, other)).$1, 403);
    final (status, result) = await call('POST', path, admin);
    expect((status, result['ok'], result['members']), (200, true, 2));

    Future<Map> step() async =>
        ((await call('GET', 'api/admin/setup', admin)).$2['steps'] as List)
            .cast<Map>()
            .singleWhere((s) => s['id'] == 'backup');
    expect((await step())['done'], isTrue);
    final copy = openEncrypted(
      p.join(server.backups!.folder(backup.name)!.path, 'famio.db'),
    )..execute('DROP TABLE sessions');
    copy.close();
    expect((await call('POST', path, admin)).$2['ok'], isFalse);
    expect((await step())['done'], isFalse);
    expect((await step())['detail'], contains('Probe der Wiederherstellung'));

    // The rehearsal, like the check, keeps its problems in German.
    language = 'en';
    final told = (await step())['detail'] as String;
    expect(told, startsWith('The trial restore reports: '));
    expect(told, isNot(contains('Der Probestart')));
  });
}
