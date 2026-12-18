import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'device_databases.dart';

/// Changes a session left unsent when it ended elsewhere (a new password on
/// another device, "Überall abmelden"), #337. The database of this account
/// stays on the device where it was, encrypted as before, with only these
/// changes in it (#560): signing in again with the same account at the same
/// server opens it, downloads everything anew and sends what waits. Another
/// account or server, a discard or [keptFor] delete it. Of a removed
/// account nothing is kept.
class WaitingChanges {
  const WaitingChanges({
    required this.server,
    required this.memberId,
    required this.username,
    required this.count,
    required this.since,
  });

  /// The server address as the session had it (normalized).
  final String server;
  final String memberId;

  /// To fill in the sign-in form.
  final String username;

  /// How many records were not on the server yet.
  final int count;

  /// When the session ended.
  final DateTime since;

  /// After that they go at the next start.
  static const keptFor = Duration(days: 14);

  static const _key = 'waitingChanges';

  bool belongsTo(String server, String memberId) =>
      this.server == server && this.memberId == memberId;

  bool expired(DateTime now) => now.difference(since) >= keptFor;

  /// The account's database in [dir] (the app's support folder).
  String database(String dir) => p.join(dir, databaseName(memberId));

  static String databaseName(String memberId) =>
      DeviceDatabases.records(memberId);

  static WaitingChanges? read(SharedPreferences prefs) {
    final saved = prefs.getString(_key);
    if (saved == null) return null;
    try {
      final json = (jsonDecode(saved) as Map).cast<String, Object?>();
      final member = json['member'] as String;
      if (!DeviceDatabases.isAccountId(member)) return null;
      return WaitingChanges(
        server: json['server'] as String,
        memberId: member,
        username: json['username'] as String? ?? '',
        count: json['count'] as int,
        since: DateTime.fromMillisecondsSinceEpoch(json['since'] as int),
      );
    } on FormatException {
      return null;
    } on TypeError {
      return null;
    }
  }

  Future<void> save(SharedPreferences prefs) => prefs.setString(
    _key,
    jsonEncode({
      'server': server,
      'member': memberId,
      'username': username,
      'count': count,
      'since': since.millisecondsSinceEpoch,
    }),
  );

  static Future<void> forget(SharedPreferences prefs) => prefs.remove(_key);
}

/// Deletes the on-device database [name] in [dir] with its journal files.
void deleteDeviceDatabase(String dir, String name) {
  for (final suffix in const ['', '-journal', '-wal', '-shm']) {
    final file = File(p.join(dir, '$name$suffix'));
    if (file.existsSync()) file.deleteSync();
  }
}

/// How long a database set aside because it did not open (#490) is kept:
/// nothing in Famio reads it, it only holds what the device had not sent
/// yet, so it goes after that, when its account signs out or another one
/// signs in (#561).
const setAsideKeptFor = Duration(days: 30);

/// A copy set aside: `<database>.unreadable` or, when there was one
/// already, `<database>.unreadable.2` and so on (#640).
final _setAsideCopy = RegExp(
  r'^((.+\.db)\.unreadable(?:\.\d+)?)(?:-wal|-shm|-journal)?$',
);

/// Deletes the copies set aside of the database [name] in [dir].
void deleteSetAside(String dir, String name) {
  final folder = Directory(dir);
  if (!folder.existsSync()) return;
  for (final entry in folder.listSync()) {
    final match = _setAsideCopy.firstMatch(p.basename(entry.path));
    if (entry is File && match?.group(2) == name) {
      deleteDeviceDatabase(dir, match!.group(1)!);
    }
  }
}

/// Deletes the copies set aside in [dir] older than [setAsideKeptFor] and,
/// given [memberId], those of other accounts. Not those of Famio without a
/// server: no server has that data, only deleting it there does (#641).
void pruneSetAside(String dir, {required DateTime now, String? memberId}) {
  final folder = Directory(dir);
  if (!folder.existsSync()) return;
  for (final entry in folder.listSync()) {
    final match = _setAsideCopy.firstMatch(p.basename(entry.path));
    if (entry is! File || match == null || !entry.existsSync()) continue;
    if (DeviceDatabases.isLocal(match.group(2)!)) continue;
    // The copy itself decides, its journal files only without it: they
    // keep the time of their last write, not of setting aside.
    final copy = match.group(1)!;
    if (copy != p.basename(entry.path) &&
        File(p.join(dir, copy)).existsSync()) {
      continue;
    }
    final other =
        memberId != null && !match.group(2)!.endsWith('_$memberId.db');
    if (other || now.difference(entry.lastModifiedSync()) >= setAsideKeptFor) {
      deleteDeviceDatabase(dir, copy);
    }
  }
}
