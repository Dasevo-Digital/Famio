import 'package:famio_shared/famio_shared.dart';

import 'file_cache.dart';
import 'local_store.dart';

/// Famio without a server runs in the apps, not in the browser (#635).
abstract final class LocalBackup {
  static const extension = 'famiobackup';
  static const format = 1;
  static const kdfRounds = 256000;
  static const minPasswordLength = 8;
  static const metaKeys = ['members'];

  static Future<void> write({
    required String path,
    required String password,
    required LocalStore store,
    required FileCache files,
    required Map<String, String> settings,
  }) => throw UnsupportedError('No backups in the browser');

  static Future<void> writeFromDatabases({
    required String path,
    required String password,
    required String records,
    required String files,
    required String hexKey,
    required Map<String, String> settings,
    TransferCancellation? cancellation,
  }) => throw UnsupportedError('No backups in the browser');

  static Map<String, String> check(String path, String password) =>
      throw UnsupportedError('No backups in the browser');

  static Future<Map<String, String>> restore({
    required String path,
    required String password,
    required LocalStore store,
    required FileCache files,
  }) => throw UnsupportedError('No backups in the browser');
}

/// See the app version of [LocalBackup].
class LocalBackupError implements Exception {
  const LocalBackupError.wrongPassword() : reason = 'wrong_password';
  const LocalBackupError.notABackup() : reason = 'not_a_backup';
  const LocalBackupError.newer() : reason = 'newer';
  const LocalBackupError.weakPassword() : reason = 'weak_password';
  const LocalBackupError.noSpace() : reason = 'no_space';
  const LocalBackupError.cancelled() : reason = 'cancelled';

  final String reason;

  @override
  String toString() => 'LocalBackupError($reason)';
}
