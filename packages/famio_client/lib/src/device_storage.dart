/// The device's database could not be read or written: no room left, or the
/// drive fails. Carries SQLite's code only. Its own exception names the
/// statement with all values, and what an app reports stands in the
/// system's log, readable outside the encrypted database (#733).
class DeviceStorageException implements Exception {
  const DeviceStorageException(this.code);

  /// SQLite's extended result code.
  final int code;

  /// SQLITE_FULL, or no room for the file the log is shared through
  /// (SQLITE_IOERR_SHMSIZE).
  bool get full => code & 0xff == 13 || code == 4874;

  @override
  String toString() =>
      'DeviceStorageException($code${full ? ', no room left' : ''})';
}
