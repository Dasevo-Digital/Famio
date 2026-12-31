import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:famio_shared/famio_shared.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:shelf/shelf.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:timezone/timezone.dart' as tz;

import '../api.dart' show serverVersion;
import '../crypto/encrypted_db.dart';
import '../database.dart';
import '../i18n.dart';
import '../server_app.dart';

/// What came of starting a server with a copy of a backup (#712). The check
/// of a backup looks at the files; this is the restore itself: the database
/// is brought up to this version, a device signs in and gets everything, a
/// file is opened.
class RestoreRehearsal {
  const RestoreRehearsal({
    required this.name,
    required this.at,
    this.problems = const [],
    this.version = serverVersion,
    this.members = 0,
    this.records = 0,
    this.fileRead = false,
    this.noAccounts = false,
  });

  factory RestoreRehearsal.fromJson(Map<String, Object?> json) =>
      RestoreRehearsal(
        name: json['name'] as String? ?? '',
        at: DateTime.tryParse(json['at'] as String? ?? '') ?? DateTime(2000),
        problems: [for (final x in json['problems'] as List? ?? const []) '$x'],
        version: json['version'] as String? ?? '',
        members: (json['members'] as num?)?.toInt() ?? 0,
        records: (json['records'] as num?)?.toInt() ?? 0,
        fileRead: json['fileRead'] as bool? ?? false,
      );

  /// The backup it was tried with.
  final String name;
  final DateTime at;
  final List<String> problems;

  /// The Famio version that started with it.
  final String version;
  final int members;

  /// Entries a freshly signed-in device got.
  final int records;

  /// Whether a document or photo was opened; false if there is none (or the
  /// backup keeps none any more).
  final bool fileRead;

  /// The backup is of a server nobody was set up on yet. Not kept.
  final bool noAccounts;

  bool get ok => problems.isEmpty;

  Map<String, Object?> toJson() => {
    'name': name,
    'at': at.toUtc().toIso8601String(),
    'ok': ok,
    'problems': problems,
    'version': version,
    'members': members,
    'records': records,
    'fileRead': fileRead,
  };

  /// Beside the backups, not in one: it outlives the backup it is about.
  static const _fileName = 'last-rehearsal.json';

  static RestoreRehearsal? load(String backupDir) {
    try {
      return RestoreRehearsal.fromJson(
        (jsonDecode(File(p.join(backupDir, _fileName)).readAsStringSync())
                as Map)
            .cast(),
      );
    } on FileSystemException {
      return null;
    } on FormatException {
      return null;
    }
  }

  void save(String backupDir) => File(
    p.join(backupDir, _fileName),
  ).writeAsStringSync(jsonEncode(toJson()), flush: true);
}

/// Starts a server with a copy of the backup in [folder] and uses it like a
/// device that signs in anew. In an isolate, without any network and
/// without the jobs that would write to calendars, lists or phones. Neither
/// the backup nor the running data are touched: famio.db is copied to
/// [workDir] (removed by the caller), files.db is read where it is.
Future<RestoreRehearsal> rehearseRestore(
  String folder, {
  required String workDir,
  required String name,
  required DateTime now,
  String? hexKey,
}) => Isolate.run(() => _rehearse(folder, workDir, name, now, hexKey));

Future<RestoreRehearsal> _rehearse(
  String folder,
  String workDir,
  String name,
  DateTime now,
  String? hexKey,
) async {
  RestoreRehearsal failed(String problem) =>
      RestoreRehearsal(name: name, at: now, problems: [problem]);
  FamioServerApp.initTimeZones();
  Database? db;
  Database? blobs;
  FamioServerApp? app;
  try {
    final copy = p.join(workDir, 'famio.db');
    File(p.join(folder, 'famio.db')).copySync(copy);
    final before = openEncrypted(copy, hexKey: hexKey);
    final int version;
    try {
      version = before.select('PRAGMA user_version').first.columnAt(0) as int;
    } finally {
      before.close();
    }
    if (version > databaseVersion) {
      return failed(
        t(
          'Die Sicherung stammt von einer neueren Famio-Version als dieser Server ({version}).',
          {'version': serverVersion},
        ),
      );
    }
    db = openFamioDatabase(copy, hexKey: hexKey);
    final files = File(p.join(folder, 'files.db'));
    final hasFiles = files.existsSync();
    blobs = hasFiles ? _readOnly(files, hexKey) : sqlite3.openInMemory();
    app = FamioServerApp(
      db: db,
      blobs: blobs,
      dataDir: workDir,
      dataKey: hexKey,
      location: tz.getLocation('Europe/Berlin'),
      backupDir: 'off',
      httpClient: _NoNetwork(),
      hostLookup: (_) => throw const SocketException('rehearsal'),
    );
    final members = app.accounts.members();
    final adult =
        members.where((m) => m.isAdmin).firstOrNull ??
        members.where((m) => m.role == MemberRole.adult).firstOrNull;
    if (adult == null) {
      return RestoreRehearsal(
        name: name,
        at: now,
        problems: [t('In der Sicherung gibt es keinen Administrator.')],
        noAccounts: members.isEmpty,
      );
    }
    final token = app.accounts.createSession(adult.id, method: 'totp');
    Future<Response> ask(String method, String path, [Object? body]) =>
        Future.sync(
          () => app!.handler(
            Request(
              method,
              Uri.parse('http://localhost/$path'),
              headers: {
                'authorization': 'Bearer $token',
                'content-type': 'application/json',
              },
              body: body == null ? null : jsonEncode(body),
            ),
          ),
        );
    Never refused(String what, int status) => throw _Refused(
      t('{what}: Antwort {status}', {'what': what, 'status': status}),
    );

    // Everything, page by page, as on a new phone.
    var records = 0;
    var unreadable = 0;
    var since = 0;
    while (true) {
      final answer = await ask(
        'POST',
        'api/sync',
        SyncRequest(since: since, full: since > 0, resettable: true).toJson(),
      );
      if (answer.statusCode != 200) {
        refused(t('Abgleich'), answer.statusCode);
      }
      final page = SyncResponse.fromJson(
        (jsonDecode(await answer.readAsString()) as Map).cast(),
      );
      for (final r in page.changes) {
        if (r.deleted) continue;
        records++;
        try {
          validateRecordData(r);
        } on FormatException {
          unreadable++;
        }
      }
      if (!page.hasMore) break;
      if (page.rev <= since) refused(t('Abgleich'), 200);
      since = page.rev;
    }

    var fileRead = false;
    if (hasFiles) {
      for (final row in db.select(
        'SELECT id, size FROM files ORDER BY created_at DESC',
      )) {
        final file = app.files.get(row['id'] as String);
        if (file == null || !app.files.mayRead(file, adult.id)) continue;
        final answer = await ask('GET', 'api/files/${file.id}');
        final bytes = await answer.read().fold<int>(0, (n, b) => n + b.length);
        if (answer.statusCode != 200 || bytes != file.size) {
          return failed(
            t('Eine Datei aus der Sicherung ließ sich nicht öffnen.'),
          );
        }
        fileRead = true;
        break;
      }
    }
    return RestoreRehearsal(
      name: name,
      at: now,
      members: members.length,
      records: records,
      fileRead: fileRead,
      problems: [
        // A few damaged entries exist on some servers and stay as they are;
        // a restore that reads none is one that lost everything.
        if (records > 0 && unreadable == records)
          t('Kein Eintrag der Sicherung ist lesbar.'),
      ],
    );
  } on _Refused catch (e) {
    return failed(e.message);
  } catch (e) {
    // Without what it went wrong with: this is shown and logged.
    return failed(
      t('Der Probestart ist fehlgeschlagen ({error}).', {
        'error': e is SqliteException ? e.message : '${e.runtimeType}',
      }),
    );
  } finally {
    if (app != null) {
      await app.close();
    } else {
      blobs?.close();
      db?.close();
    }
  }
}

Database _readOnly(File file, String? hexKey) {
  final plain = isPlainSqlite(file);
  final db = sqlite3.open(
    Uri.file(file.path).replace(queryParameters: {'immutable': '1'}).toString(),
    mode: OpenMode.readOnly,
    uri: true,
  );
  if (!plain && hexKey != null) db.execute("PRAGMA hexkey = '$hexKey'");
  return db;
}

class _Refused implements Exception {
  const _Refused(this.message);
  final String message;
}

/// Nothing leaves the rehearsal: no calendar, no list, no phone hears of it.
class _NoNetwork extends http.BaseClient {
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      Future.error(http.ClientException('rehearsal', request.url));
}
