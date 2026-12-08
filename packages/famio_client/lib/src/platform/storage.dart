import 'package:famio_shared/famio_shared.dart';

/// Where [LocalStore] keeps its records: an encrypted SQLite database on
/// devices, memory in the browser (the web app loads everything again on
/// each visit, unless the member asked to keep an encrypted copy there).
abstract class RecordBackend {
  /// All stored records with their dirty flag.
  Iterable<(SyncRecord, bool)> load();

  void put(SyncRecord record, {required bool dirty});

  void markClean(String collection, String id);

  void remove(String collection, String id);

  /// Removes deletions the server already knows about.
  void removeCleanDeleted();

  void begin();

  void commit();

  void rollback();

  String? getMeta(String key);

  void setMeta(String key, String? value);

  /// Rewrites the file without the space of what was removed, so nothing
  /// of it stays readable there (outside a transaction).
  void compact();

  /// Browser: keep an encrypted copy of the records from now on (true), or
  /// stop and delete it (false). The apps' database stays anyway.
  void keepCopy(bool keep);

  void close();
}

/// Where [FileCache] keeps downloaded files.
abstract class BlobBackend {
  ({int size, Stream<List<int>> stream})? readStream(String key);
  Future<void> writeStream(
    String key,
    Stream<List<int>> input, {
    required int expectedBytes,
    TransferCancellation? cancellation,
  });
  List<int>? read(String key, {int? maxBytes});

  void write(String key, List<int> data);

  /// Bytes stored.
  int get size;

  /// Drops the least recently used files until at most [maxBytes] remain.
  void trim(int maxBytes);

  /// Drops everything.
  void clear();

  /// The files kept (without files being written right now).
  Iterable<String> get keys;

  /// Drops the file [key], if kept.
  void remove(String key);

  void close();
}
