import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:famio_server/famio_server.dart';
import 'package:famio_shared/famio_shared.dart';
import 'package:http/http.dart' as http;
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

/// Everything written to the standard error output.
class _Stderr implements Stdout {
  final text = StringBuffer();

  @override
  void writeln([Object? object = '']) => text.writeln(object);
  @override
  void write(Object? object) => text.write(object);
  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// The log says what went wrong and on which route, not with what (#720).
void main() {
  late FamioServerApp app;
  late FamilyMember mama;
  late String token;
  late HttpServer server;
  late List<String> log;
  late _Stderr printed;

  Future<void> start([Handler? handler]) async {
    printed = _Stderr();
    server = await IOOverrides.runZoned(
      () => serveFamio(
        const Pipeline()
            .addMiddleware(
              RequestLog(
                write: (line, _) => log.add(line),
                routes: app.routes,
              ).middleware,
            )
            .addHandler(handler ?? app.handler),
        InternetAddress.loopbackIPv4,
        0,
        log: log.add,
      ),
      stderr: () => printed,
    );
  }

  setUp(() async {
    log = [];
    app = FamioServerApp.inMemory();
    mama = app.accounts.create(username: 'mama', displayName: 'Mama');
    token = app.accounts.createSession(mama.id);
  });
  tearDown(() async {
    await server.close(force: true);
    await app.close();
    Directory(app.dataDir).deleteSync(recursive: true);
  });

  Uri url(String path) => Uri.parse('http://127.0.0.1:${server.port}$path');
  String all() => '${log.join('\n')}\n${printed.text}';

  test('an upload that breaks off is nothing to report', () async {
    await start();
    final socket = await Socket.connect('127.0.0.1', server.port);
    socket.listen((_) {}, onError: (Object _) {});
    socket.write(
      'POST /api/files?name=Befund%20Mia.pdf HTTP/1.1\r\nhost: localhost\r\n'
      'authorization: Bearer $token\r\ncontent-type: application/pdf\r\n'
      'content-length: 100000\r\n\r\n',
    );
    socket.add(Uint8List(50000));
    await socket.flush();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    socket.destroy();
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(all().trim(), isEmpty);
    expect(app.files.usage().$1, 0);

    // So is a form.
    final form = await Socket.connect('127.0.0.1', server.port);
    form.listen((_) {}, onError: (Object _) {});
    form.write(
      'POST /api/auth/login HTTP/1.1\r\nhost: localhost\r\n'
      'content-type: application/json\r\ncontent-length: 100\r\n\r\n{"user',
    );
    await form.flush();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    form.destroy();
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(all().trim(), isEmpty);
  });

  test('a full disk is named, not what there was no room for', () async {
    await start();
    final pages = app.db.select('PRAGMA page_count').first.columnAt(0);
    app.db.execute('PRAGMA max_page_count = $pages');
    Future<int> sync(int i) async => (await http.post(
      url('/api/sync'),
      headers: {
        'authorization': 'Bearer $token',
        'content-type': 'application/json',
      },
      body: jsonEncode(
        SyncRequest(
          since: 0,
          changes: [
            SyncRecord(
              collection: Collections.notes,
              id: 'n$i',
              data: {'title': 'Arzt', 'text': 'Diagnose ${'x' * 9000}'},
              updatedAt: 1000,
            ),
          ],
        ).toJson(),
      ),
    )).statusCode;
    Future<int> upload(int i) async => (await http.post(
      url('/api/files?name=Befund%20Mia%20${'x' * 150}.pdf'),
      headers: {
        'authorization': 'Bearer $token',
        'content-type': 'application/pdf',
      },
      body: [1, 2, 3],
    )).statusCode;
    for (final (route, send) in [('/api/sync', sync), ('/api/files', upload)]) {
      log.clear();
      var status = 0;
      for (var i = 0; i < 400 && status < 500; i++) {
        status = await send(i);
      }
      expect(status, 500, reason: route);
      expect(log, hasLength(1));
      expect(log.single, contains('ERROR $route: '));
      expect(log.single, contains('database or disk is full'));
      expect(log.single, contains('package:famio_server/'));
    }
    expect(all(), isNot(anyOf(contains('Diagnose'), contains('Befund'))));
    expect(all(), isNot(contains('INSERT')));
    expect('${printed.text}', isEmpty);
  });

  test('nor does anything else name the address or the contents', () async {
    await start((request) {
      if (request.url.path == 'later') {
        return Response.ok(
          Stream<List<int>>.error(StateError('Inhalt von Mia')),
        );
      }
      throw StateError('Inhalt von Mia');
    });
    final r = await http.get(url('/Mia?name=Befund.pdf'));
    expect(r.statusCode, 500);
    await expectLater(
      http.get(url('/later?name=Befund.pdf')),
      throwsA(anything),
    );
    final socket = await Socket.connect('127.0.0.1', server.port);
    socket.write(
      'GET http://Befund:x/ HTTP/1.1\r\nhost: Befund\r\n'
      'connection: close\r\n\r\n',
    );
    await utf8.decodeStream(socket).timeout(const Duration(seconds: 5));
    socket.destroy();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(log.first, contains('ERROR /Mia: StateError'));
    expect(log[1], startsWith('StateError'));
    expect(all(), isNot(anyOf(contains('Befund'), contains('Inhalt'))));
    expect('${printed.text}', isEmpty);
  });

  test('errors say what failed, without what with', () {
    expect(
      errorWithoutContents(
        const FileSystemException(
          'Cannot open file',
          '/data/Befund.pdf',
          OSError('No space left on device', 28),
        ),
      ),
      allOf(contains('No space left on device'), isNot(contains('Befund'))),
    );
    expect(
      errorWithoutContents(
        HttpException('x', uri: Uri.parse('/api/files?name=Befund.pdf')),
      ),
      'HttpException',
    );
    expect(errorWithoutContents(ArgumentError.value('Mia')), 'ArgumentError');
  });
}
