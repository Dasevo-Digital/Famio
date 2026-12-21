import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:famio_shared/famio_shared.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import '../api_exception.dart';
import '../record_store.dart';
import '../i18n.dart';
import '../security.dart' show withoutHiddenMarks;

const _maxThumbPixels = 30 * 1000 * 1000;

/// Deliberately top-level: [Isolate.run] must not capture [FileStore], whose
/// thumbnail queue holds an unsendable Future.
Uint8List? _renderThumbnail((Uint8List bytes, int size) input) {
  final (bytes, size) = input;
  // Read the size from the header first: a tiny file can claim a huge image
  // ("decompression bomb") and exhaust the server's memory.
  final decoder = img.findDecoderForData(bytes);
  final info = decoder?.startDecode(bytes);
  if (info == null || info.width * info.height > _maxThumbPixels) return null;
  final decoded = decoder!.decode(bytes, frame: 0);
  if (decoded == null) return null;
  final image = img.bakeOrientation(decoded);
  final landscape = image.width >= image.height;
  final resized = landscape
      ? (image.width > size ? img.copyResize(image, width: size) : image)
      : (image.height > size ? img.copyResize(image, height: size) : image);
  return img.encodeJpg(resized, quality: 82);
}

/// Makes a JPEG at most `size` wide and high of an image; null if it cannot
/// be read.
typedef ThumbnailRenderer =
    Future<Uint8List?> Function(Uint8List bytes, int size);

class StoredFile {
  const StoredFile({
    required this.id,
    required this.owner,
    required this.name,
    required this.mime,
    required this.size,
  });

  final String id;
  final String owner;
  final String name;
  final String mime;
  final int size;

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'mime': mime,
    'size': size,
  };
}

/// Uploaded files (chat photos, documents, child photos).
///
/// Contents live in 1 MiB blocks in a separate database ([blobs]), which is
/// encrypted like the main database – so files are protected at rest by the
/// same key, with native (not Dart) cryptography.
///
/// A member may download a file they uploaded, or one that a record visible
/// to them references – so a document's visibility also protects its file.
class FileStore {
  FileStore(
    this._db, {
    required this.blobs,
    required String dataDir,
    required this.records,
    int Function()? maxBytes,
    int Function()? maxTotalBytes,
    ThumbnailRenderer? renderThumbnail,
  }) : _maxBytes = maxBytes ?? (() => 100 * 1024 * 1024),
       _maxTotalBytes = maxTotalBytes ?? (() => 5 * 1024 * 1024 * 1024),
       _render = renderThumbnail ?? _decodeThumbnail {
    blobs.execute('PRAGMA journal_mode = WAL');
    blobs.execute(
      'CREATE TABLE IF NOT EXISTS blobs (id TEXT NOT NULL, kind TEXT NOT NULL,'
      ' seq INTEGER NOT NULL, data BLOB NOT NULL, PRIMARY KEY (id, kind, seq))',
    );
    _importPlainFiles(dataDir);
    records.maxUploadBytes = () => this.maxBytes;
    records.mayReferenceFile = (id, member) {
      final file = get(id);
      return file != null && mayRead(file, member);
    };
    records.canonicalFile = (ref) {
      final file = get(ref.id);
      return file == null
          ? ref
          : FileRef(
              id: file.id,
              name: file.name,
              mime: file.mime,
              size: file.size,
            );
    };
    records.repairFileMetadata();
  }

  final Database _db;

  /// Block storage for contents and previews.
  final Database blobs;
  final RecordStore records;
  final int Function() _maxBytes;
  final int Function() _maxTotalBytes;
  final ThumbnailRenderer _render;

  /// Current upload limit (admins can change it at runtime).
  int get maxBytes => _maxBytes();
  int get maxTotalBytes => _maxTotalBytes();

  static const _chunk = 1024 * 1024;
  static const originalKind = 'f';

  /// Number and total size of stored uploads.
  (int count, int bytes) usage() {
    final row = _db
        .select('SELECT COUNT(*) AS n, COALESCE(SUM(size), 0) AS b FROM files')
        .first;
    return (row['n'] as int, row['b'] as int);
  }

  /// Uploads not referenced by any record are deleted after this time.
  static const orphanGrace = Duration(hours: 24);

  /// The previews that are stored. A request gets the next size up, so the
  /// apps can ask for what they show (see [thumbnail]).
  static const thumbSizes = [160, 480, 1280, 1920];

  /// Larger images get no preview (~120 MB RAM while decoding; current phone
  /// photos are normally 12–24 MP). Decodes are serialised below, so several
  /// simultaneous thumbnail requests cannot multiply that peak.
  static const maxThumbPixels = _maxThumbPixels;

  /// Isolates prevent decoding from blocking the event loop, but each decoder
  /// needs a large RGBA buffer. A one-at-a-time queue bounds the process RSS.
  Future<void> _thumbnailTail = Future.value();
  int _uploadBytes = 0;
  // Monotonic: include completed concurrent uploads without scanning all
  // stored files again for every incoming network chunk.
  int _completedBytes = 0;

  Future<T> _serializeThumbnail<T>(Future<T> Function() task) {
    final previous = _thumbnailTail;
    final completed = Completer<void>();
    _thumbnailTail = completed.future;
    return previous
        .then((_) => task())
        .whenComplete(() => completed.complete());
  }

  /// Uploads still arriving: their blocks have no entry in `files` yet.
  final _uploading = <String>{};

  Future<StoredFile> save({
    required String owner,
    required String name,
    required String mime,
    required Stream<List<int>> body,
  }) async {
    final id = newId();
    _uploading.add(id);
    final existingBytes = usage().$2;
    final completedAtStart = _completedBytes;
    var reserved = 0;
    var size = 0;
    var seq = 0;
    final buffer = BytesBuilder(copy: false);
    void flush() {
      if (buffer.isEmpty) return;
      _putBlock(id, originalKind, seq++, buffer.takeBytes());
    }

    try {
      await for (final chunk in body) {
        size += chunk.length;
        if (size > maxBytes) {
          throw ApiException(
            413,
            'too_large',
            t('Datei ist größer als {mb} MB', {
              'mb': maxBytes ~/ (1024 * 1024),
            }),
          );
        }
        if (existingBytes +
                (_completedBytes - completedAtStart) +
                _uploadBytes +
                chunk.length >
            maxTotalBytes) {
          throw ApiException(
            413,
            'storage_quota_exceeded',
            t('Der Speicherplatz der Familie ist ausgeschöpft.'),
          );
        }
        _uploadBytes += chunk.length;
        reserved += chunk.length;
        buffer.add(chunk);
        if (buffer.length >= _chunk) flush();
      }
      flush();
      if (size == 0) {
        throw ApiException.badRequest('empty', t('Leere Datei'));
      }
      final safeName = _safeName(name);
      _db.execute(
        'INSERT INTO files (id, owner, name, mime, size, created_at)'
        ' VALUES (?, ?, ?, ?, ?, ?)',
        [
          id,
          owner,
          safeName,
          mime,
          size,
          DateTime.now().millisecondsSinceEpoch,
        ],
      );
      _completedBytes += size;
      return StoredFile(
        id: id,
        owner: owner,
        name: safeName,
        mime: mime,
        size: size,
      );
    } catch (_) {
      _deleteBlocks(id);
      rethrow;
    } finally {
      _uploadBytes -= reserved;
      _uploading.remove(id);
    }
  }

  StoredFile? get(String id) {
    final rows = _db.select('SELECT * FROM files WHERE id = ?', [id]);
    if (rows.isEmpty) return null;
    final r = rows.first;
    return StoredFile(
      id: r['id'] as String,
      owner: r['owner'] as String,
      name: r['name'] as String,
      mime: r['mime'] as String,
      size: r['size'] as int,
    );
  }

  /// Every stored file, oldest first (e.g. for an export).
  List<StoredFile> all() => [
    for (final r in _db.select('SELECT * FROM files ORDER BY rowid'))
      StoredFile(
        id: r['id'] as String,
        owner: r['owner'] as String,
        name: r['name'] as String,
        mime: r['mime'] as String,
        size: r['size'] as int,
      ),
  ];

  bool mayRead(StoredFile file, String memberId) =>
      file.owner == memberId || records.referencedFor(file.id, memberId);

  /// The file's contents, block by block.
  Stream<List<int>> read(StoredFile file) => _readBlocks(file.id, originalKind);

  Stream<List<int>> _readBlocks(String id, String kind) async* {
    for (var seq = 0; ; seq++) {
      final rows = blobs.select(
        'SELECT data FROM blobs WHERE id = ? AND kind = ? AND seq = ?',
        [id, kind, seq],
      );
      if (rows.isEmpty) return;
      yield rows.first.columnAt(0) as List<int>;
    }
  }

  Uint8List? _readAll(String id, String kind) {
    final rows = blobs.select(
      'SELECT data FROM blobs WHERE id = ? AND kind = ? ORDER BY seq',
      [id, kind],
    );
    if (rows.isEmpty) return null;
    final out = BytesBuilder(copy: false);
    for (final r in rows) {
      out.add(r.columnAt(0) as List<int>);
    }
    return out.takeBytes();
  }

  /// A JPEG no wider/higher than the first of [thumbSizes] that covers
  /// [size] (at most the largest), cached.
  Future<Uint8List?> thumbnail(StoredFile file, int size) async {
    if (!file.mime.startsWith('image/') || size < 1) return null;
    final stored = thumbSizes.firstWhere(
      (s) => s >= size,
      orElse: () => thumbSizes.last,
    );
    // One that is ready does not queue behind new photos being converted,
    // which takes seconds on a small server (#664).
    final ready = _readAll(file.id, _thumbKind(stored));
    if (ready != null) return ready;
    return _serializeThumbnail(() async {
      // Check after entering the queue too: a preceding request may have
      // produced the same preview while this one was waiting.
      final cached = _readAll(file.id, _thumbKind(stored));
      if (cached != null) return cached;
      final jpeg = await _makeThumbnail(file, stored);
      if (jpeg != null) _putBlock(file.id, _thumbKind(stored), 0, jpeg);
      return jpeg;
    });
  }

  static String _thumbKind(int size) => 't$size';

  /// From the largest preview there is, if one is larger than [size]: a
  /// photo is decoded several times faster from it than from the original.
  Future<Uint8List?> _makeThumbnail(StoredFile file, int size) async {
    final larger = thumbSizes.where((s) => s > size).toList().reversed;
    for (final kind in [...larger.map(_thumbKind), originalKind]) {
      final bytes = _readAll(file.id, kind);
      if (bytes == null) continue;
      try {
        final jpeg = await _render(bytes, size);
        if (jpeg != null) return jpeg;
      } catch (_) {
        // Unsupported or broken: the next one, in the end none.
      }
    }
    return null;
  }

  static Future<Uint8List?> _decodeThumbnail(Uint8List bytes, int size) =>
      Isolate.run(() => _renderThumbnail((bytes, size)));

  /// Deletes uploads no live record references any more.
  int collectGarbage() {
    final cutoff = DateTime.now().subtract(orphanGrace).millisecondsSinceEpoch;
    var removed = 0;
    for (final row in _db.select('SELECT id FROM files WHERE created_at < ?', [
      cutoff,
    ])) {
      final id = row['id'] as String;
      if (records.referenced(id)) continue;
      _db.execute('DELETE FROM files WHERE id = ?', [id]);
      _deleteBlocks(id);
      removed++;
    }
    for (String? next = ''; next != null;) {
      next = _deleteStrayBlocks(next);
    }
    return removed;
  }

  /// Deletes blocks without an upload, from the next ids after [after];
  /// returns where to go on, or null at the end (#493). An upload cut off
  /// by a stop or crash of the server left its blocks behind, and so did a
  /// preview written while its file was being deleted. Uploads still
  /// arriving have no entry yet and are left alone.
  String? _deleteStrayBlocks(String after) {
    final ids = [
      for (final row in blobs.select(
        'SELECT DISTINCT id FROM blobs WHERE id > ? ORDER BY id LIMIT 200',
        [after],
      ))
        row['id'] as String,
    ];
    if (ids.isEmpty) return null;
    final known = {
      for (final row in _db.select(
        'SELECT id FROM files WHERE id IN (${List.filled(ids.length, '?').join(', ')})',
        ids,
      ))
        row['id'] as String,
    };
    for (final id in ids) {
      if (!known.contains(id) && !_uploading.contains(id)) _deleteBlocks(id);
    }
    return ids.last;
  }

  Future<int>? _garbageRun;
  Future<void> get maintenanceIdle async {
    await _garbageRun;
  }

  Future<int> collectGarbageAsync() => _garbageRun ??= _collectGarbageBatches()
      .whenComplete(() => _garbageRun = null);

  Future<int> _collectGarbageBatches() async {
    await records.prepareFileReferences();
    final cutoff = DateTime.now().subtract(orphanGrace).millisecondsSinceEpoch;
    var cursor = '';
    var removed = 0;
    while (true) {
      final rows = _db.select(
        'SELECT id FROM files WHERE created_at < ? AND id > ? ORDER BY id LIMIT 50',
        [cutoff, cursor],
      );
      if (rows.isEmpty) break;
      for (final row in rows) {
        final id = row['id'] as String;
        cursor = id;
        if (records.referenced(id)) continue;
        _db.execute('DELETE FROM files WHERE id = ?', [id]);
        _deleteBlocks(id);
        removed++;
      }
      await Future<void>.delayed(Duration.zero);
    }
    for (String? next = ''; next != null;) {
      next = _deleteStrayBlocks(next);
      await Future<void>.delayed(Duration.zero);
    }
    return removed;
  }

  /// Deletes every upload and gives the space back. Returns their number.
  int deleteAll() {
    final (count, _) = usage();
    _db.execute('DELETE FROM files');
    blobs.execute('DELETE FROM blobs');
    blobs.execute('VACUUM');
    return count;
  }

  void _putBlock(
    String id,
    String kind,
    int seq,
    List<int> data,
  ) => blobs.execute(
    'INSERT OR REPLACE INTO blobs (id, kind, seq, data) VALUES (?, ?, ?, ?)',
    [id, kind, seq, data],
  );

  void _deleteBlocks(String id) =>
      blobs.execute('DELETE FROM blobs WHERE id = ?', [id]);

  /// Moves files stored as plain files by older versions (`files/`,
  /// `thumbs/`) into the encrypted block storage and deletes them.
  void _importPlainFiles(String dataDir) {
    final plain = Directory(p.join(dataDir, 'files'));
    if (plain.existsSync()) {
      for (final entry in plain.listSync().whereType<File>()) {
        final id = p.basename(entry.path);
        final bytes = entry.readAsBytesSync();
        blobs.execute('BEGIN');
        try {
          _deleteBlocks(id);
          for (var o = 0, seq = 0; o < bytes.length; o += _chunk, seq++) {
            final end = o + _chunk < bytes.length ? o + _chunk : bytes.length;
            _putBlock(
              id,
              originalKind,
              seq,
              Uint8List.sublistView(bytes, o, end),
            );
          }
          blobs.execute('COMMIT');
        } catch (_) {
          blobs.execute('ROLLBACK');
          rethrow;
        }
        entry.deleteSync();
      }
      plain.deleteSync(recursive: true);
    }
    final thumbs = Directory(p.join(dataDir, 'thumbs'));
    if (thumbs.existsSync()) thumbs.deleteSync(recursive: true);
  }

  static String _safeName(String name) {
    final base = p.basename(name.replaceAll(r'\', '/')).trim();
    // Neither control characters nor marks that turn the name around
    // ("rechnung\u202Efdp.exe", #626).
    final cleaned = withoutHiddenMarks(
      base.replaceAll(RegExp(r'[\x00-\x1f\x7f-\x9f"]'), ''),
    ).trim();
    if (cleaned.isEmpty) return 'datei';
    return cleaned.length > 200
        ? cleaned.substring(cleaned.length - 200)
        : cleaned;
  }
}
