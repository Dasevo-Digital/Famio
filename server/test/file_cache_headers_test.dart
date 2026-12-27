import 'dart:convert';
import 'dart:io';

import 'package:famio_server/famio_server.dart';
import 'package:famio_shared/famio_shared.dart';
import 'package:image/image.dart' as img;
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

/// What a browser may keep of the family's files: previews of photos, no
/// documents and nothing about health (#460).
void main() {
  late FamioServerApp app;
  late FamilyMember mama;
  late String token;

  setUp(() {
    app = FamioServerApp.inMemory();
    mama = app.accounts.create(
      username: 'mama',
      displayName: 'Mama',
      isAdmin: true,
    );
    token = app.accounts.createSession(mama.id);
  });
  tearDown(() async {
    await app.close();
    Directory(app.dataDir).deleteSync(recursive: true);
  });

  Future<Response> send(
    String method,
    String path, [
    List<int>? body,
    String type = 'application/json',
  ]) async => app.handler(
    Request(
      method,
      Uri.parse('http://famio.test/$path'),
      headers: {'authorization': 'Bearer $token', 'content-type': type},
      body: body,
    ),
  );

  Future<FileRef> upload() async {
    final response = await send(
      'POST',
      'api/files?name=bild.png',
      img.encodePng(img.Image(width: 600, height: 300)),
      'image/png',
    );
    return FileRef.fromJson(jsonDecode(await response.readAsString()))!;
  }

  void put(String collection, Map<String, Object?> data) => app.records.sync(
    SyncRequest(
      since: 0,
      changes: [
        SyncRecord(
          collection: collection,
          id: 'x1',
          data: data,
          updatedAt: DateTime.now().millisecondsSinceEpoch,
        ),
      ],
    ),
    mama.id,
  );

  Future<List<bool>> kept(FileRef file) async => [
    for (final query in ['', '?thumb=480'])
      if (await send('GET', 'api/files/${file.id}$query') case final r)
        switch ((r.statusCode, r.headers['cache-control'])) {
          (200, 'private, max-age=31536000, immutable') => true,
          (200, 'private, no-store') => false,
          final other => fail('$other'),
        },
  ];

  test('a photo in the chat: its preview only', () async {
    final file = await upload();
    expect(await kept(file), [false, false], reason: 'nowhere yet');
    put(
      Collections.chatMessages,
      ChatMessage(
        id: 'x1',
        chatId: ChatIds.family,
        authorId: mama.id,
        sentAt: DateTime.now(),
        attachment: file,
      ).toData(),
    );
    expect(await kept(file), [false, true]);
  });

  test('a document: neither', () async {
    final file = await upload();
    put(
      Collections.documents,
      FamilyDocument(
        id: 'x1',
        title: 'Impfpass',
        category: DocumentCategory.health,
        file: file,
      ).toData(),
    );
    expect(await kept(file), [false, false]);
  });
}
