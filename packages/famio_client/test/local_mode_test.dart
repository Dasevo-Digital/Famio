import 'dart:io';
import 'dart:typed_data';

import 'package:famio_client/famio_client.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

/// Famio without a server (#635): everything stays on the device, and a
/// backup with a password is the way to another one.
void main() {
  const key =
      '00112233445566778899aabbccddeeff00112233445566778899aabbccddeeff';
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('famio-local'));
  tearDown(() => dir.deleteSync(recursive: true));

  const me = FamilyMember(id: 'local-me', username: 'ich', displayName: 'Ich');
  const kid = FamilyMember(
    id: 'local-kid',
    username: 'lena',
    displayName: 'Lena',
    role: MemberRole.child,
  );

  FileCache files(String name) => FileCache.open(
    '${dir.path}/$name',
    FamioApiClient.local(),
    hexKey: key,
    tempDir: dir.path,
    local: true,
  );

  test('the client asks nobody', () async {
    final api = FamioApiClient.local();
    expect(api.isLocal, isTrue);
    await expectLater(
      api.health(),
      throwsA(isA<ApiError>().having((e) => e.isLocalOnly, 'local', isTrue)),
    );
    await expectLater(
      api.uploadFile(bytes: [1], name: 'a', mime: 'text/plain'),
      throwsA(isA<ApiError>().having((e) => e.code, 'code', localOnlyCode)),
    );
  });

  test('the engine keeps everything here, nothing is sent', () async {
    final engine = SyncEngine(
      store: LocalStore.open(':memory:'),
      api: FamioApiClient.local(),
      memberId: me.id,
    );
    expect(engine.local, isTrue);
    final changes = <Set<String>>[];
    engine.changes.listen(changes.add);
    engine
      ..setLocalMembers([me, kid])
      ..start();
    engine.put(Collections.notes, 'n1', {'title': 'Einkauf'});
    await engine.sync();
    engine.resumed();
    await engine.refreshMembers();
    await Future<void>.delayed(Duration.zero);
    expect(engine.status.state, SyncState.idle);
    expect(engine.lastError, isNull);
    expect(engine.members.map((m) => m.id), [me.id, kid.id]);
    expect(engine.store.get(Collections.notes, 'n1')!.dirty, isTrue);
    expect(changes.any((c) => c.contains('members')), isTrue);
    // No trash without a server: a deletion keeps no copy.
    engine.delete(Collections.notes, 'n1');
    final gone = engine.store.get(Collections.notes, 'n1')!.record;
    expect(gone.deleted, isTrue);
    expect(gone.data, isEmpty);
    await engine.dispose();
  });

  test('profiles are only set without a server', () {
    final engine = SyncEngine(
      store: LocalStore.open(':memory:'),
      api: FamioApiClient('localhost:1'),
      memberId: me.id,
    );
    expect(() => engine.setLocalMembers([me]), throwsStateError);
  });

  test('files stay, previews are the picture itself', () async {
    final cache = files('files_local.db');
    final photo = await cache.uploadBytes(
      bytes: [1, 2, 3],
      name: 'foto.jpg',
      mime: 'image/jpeg',
    );
    expect(photo.size, 3);
    expect(await cache.bytes(photo), [1, 2, 3]);
    expect(await cache.bytes(photo, thumb: 160), [1, 2, 3]);
    final big = Uint8List.fromList(List.generate(3 << 20, (i) => i % 251));
    final document = await cache.uploadStream(
      openRead: () => Stream.value(big),
      name: 'brief.pdf',
      mime: 'application/pdf',
      maxBytes: 10 << 20,
      length: big.length,
    );
    final unknown = await cache.uploadStream(
      openRead: () => Stream.fromIterable([
        [7],
        [8, 9],
      ]),
      name: 'notiz.txt',
      mime: 'text/plain',
      maxBytes: 100,
    );
    expect(unknown.size, 3);
    await expectLater(
      cache.uploadStream(
        openRead: () => Stream.value(big),
        name: 'gross.pdf',
        mime: 'application/pdf',
        maxBytes: 100,
        length: big.length,
      ),
      throwsA(isA<ApiError>().having((e) => e.status, 'status', 413)),
    );
    // "Speicher leeren" would lose them: there is no copy elsewhere.
    cache.clear();
    expect((await cache.bytes(document)).length, big.length);
    final opened = await cache.openable(document);
    expect(File(opened).lengthSync(), big.length);
    expect(cache.removeUnused({photo.id, document.id}), 1);
    await expectLater(
      cache.bytes(unknown),
      throwsA(isA<ApiError>().having((e) => e.code, 'code', 'file_storage')),
    );
    expect(await cache.bytes(photo), [1, 2, 3]);
    cache.close();
  });

  test('a backup brings everything to a new device', () async {
    final store = LocalStore.open('${dir.path}/famio_a.db', hexKey: key);
    final engine = SyncEngine(
      store: store,
      api: FamioApiClient.local(),
      memberId: me.id,
    )..setLocalMembers([me, kid]);
    final cache = files('files_a.db');
    final big = Uint8List.fromList(List.generate(2 << 20, (i) => i % 7));
    final ref = await cache.uploadBytes(
      bytes: big,
      name: 'pass.pdf',
      mime: 'application/pdf',
    );
    engine
      ..put(Collections.notes, 'n1', {'title': 'Ölwechsel'})
      ..put(Collections.documents, 'd1', {
        'title': 'Pass',
        'file': ref.toJson(),
      })
      ..delete(Collections.notes, 'n1');
    final path = '${dir.path}/famio.${LocalBackup.extension}';
    await expectLater(
      LocalBackup.write(
        path: path,
        password: 'kurz',
        store: store,
        files: cache,
        settings: const {},
      ),
      throwsA(isA<LocalBackupError>()),
    );
    await LocalBackup.write(
      path: path,
      password: "Familie's Geheimnis",
      store: store,
      files: cache,
      settings: {'me': 'local-me', 'country': 'AT'},
    );
    await engine.dispose();
    store.close();
    cache.close();

    // Nothing of it can be read without the password.
    final raw = File(path).readAsBytesSync();
    expect(String.fromCharCodes(raw.take(15)), isNot('SQLite format 3'));
    expect(latinContains(raw, 'Pass'), isFalse);
    expect(
      () => LocalBackup.check(path, 'falsches Passwort'),
      throwsA(
        isA<LocalBackupError>().having(
          (e) => e.reason,
          'reason',
          'wrong_password',
        ),
      ),
    );
    expect(
      () => LocalBackup.check('${dir.path}/fehlt', 'egal egal'),
      throwsA(isA<LocalBackupError>()),
    );
    expect(LocalBackup.check(path, "Familie's Geheimnis"), {
      'me': 'local-me',
      'country': 'AT',
    });

    final copy = LocalStore.open('${dir.path}/famio_b.db', hexKey: key);
    final copyFiles = files('files_b.db');
    final settings = await LocalBackup.restore(
      path: path,
      password: "Familie's Geheimnis",
      store: copy,
      files: copyFiles,
    );
    expect(settings['country'], 'AT');
    expect(copy.get(Collections.documents, 'd1')!.record.data['title'], 'Pass');
    expect(copy.get(Collections.documents, 'd1')!.dirty, isTrue);
    expect(copy.get(Collections.notes, 'n1')!.record.deleted, isTrue);
    final restored = SyncEngine(
      store: copy,
      api: FamioApiClient.local(),
      memberId: me.id,
    );
    expect(restored.members.map((m) => m.name), ['Ich', 'Lena']);
    expect(await copyFiles.bytes(ref), big);
    await restored.dispose();
    copy.close();
    copyFiles.close();
  });

  test('a backup that fails half-way leaves nothing behind', () async {
    final cache = files('files_d.db');
    final store = LocalStore.open(':memory:');
    final path = '${dir.path}/halb.${LocalBackup.extension}';
    await cache.uploadBytes(bytes: [1, 2, 3], name: 'a', mime: 'text/plain');
    cache.close();
    // The file store is gone while the backup reads it.
    await expectLater(
      LocalBackup.write(
        path: path,
        password: 'zwölf Zeichen',
        store: store,
        files: cache,
        settings: const {},
      ),
      throwsA(anything),
    );
    expect(File(path).existsSync(), isFalse);
    expect(File('$path.partial').existsSync(), isFalse);
  });

  test('a newer backup and other files are refused', () async {
    final store = LocalStore.open(':memory:');
    final cache = files('files_c.db');
    final path = '${dir.path}/neu.${LocalBackup.extension}';
    await LocalBackup.write(
      path: path,
      password: 'zwölf Zeichen',
      store: store,
      files: cache,
      settings: const {},
    );
    cache.close();
    // A later Famio's format.
    final db = sqlite3.open(path)
      ..execute("PRAGMA cipher = 'chacha20'")
      ..execute('PRAGMA kdf_iter = ${LocalBackup.kdfRounds}')
      ..execute("PRAGMA key = 'zwölf Zeichen'")
      ..execute("UPDATE info SET value = '99' WHERE key = 'format'");
    db.close();
    expect(
      () => LocalBackup.check(path, 'zwölf Zeichen'),
      throwsA(
        isA<LocalBackupError>().having((e) => e.reason, 'reason', 'newer'),
      ),
    );
    final plain = '${dir.path}/plain.${LocalBackup.extension}';
    sqlite3.open(plain)
      ..execute('CREATE TABLE info (key TEXT, value TEXT)')
      ..close();
    expect(
      () => LocalBackup.check(plain, 'zwölf Zeichen'),
      throwsA(
        isA<LocalBackupError>().having(
          (e) => e.reason,
          'reason',
          'not_a_backup',
        ),
      ),
    );
    final other = '${dir.path}/kaputt.${LocalBackup.extension}';
    File(other).writeAsBytesSync(List.filled(4096, 1));
    expect(
      () => LocalBackup.check(other, 'zwölf Zeichen'),
      throwsA(isA<LocalBackupError>()),
    );
  });
}

bool latinContains(List<int> bytes, String text) =>
    String.fromCharCodes(bytes).contains(text);
