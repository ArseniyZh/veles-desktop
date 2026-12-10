import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart' as crypto;
import 'package:path/path.dart' as p;
import 'package:veles_desktop/data/models/backup_limits.dart';
import 'package:veles_desktop/data/models/backup_manifest.dart';
import 'package:veles_desktop/data/services/storage/app_database.dart';
import 'package:veles_desktop/data/services/storage/data_paths.dart';
import 'package:veles_desktop/data/services/storage/storage_exception.dart';

class BackupArchive {
  const BackupArchive({this.limits = const BackupLimits()});

  final BackupLimits limits;

  Future<BackupManifest> create(
    Directory payload,
    File destination, {
    required int schemaVersion,
    required String appVersion,
  }) => Isolate.run(() async {
    final List<BackupFileEntry> entries = <BackupFileEntry>[];
    int totalBytes = 0;
    await for (final FileSystemEntity entity in payload.list(
      recursive: true,
      followLinks: false,
    )) {
      if (entity is Directory) continue;
      if (entity is! File) {
        throw const StorageException.unsupportedBackupEntry();
      }
      final FileStat stat = await entity.stat();
      if (stat.type != FileSystemEntityType.file) {
        throw const StorageException.unsupportedBackupEntry();
      }
      final String name = p.posix.joinAll(
        p.split(p.relative(entity.path, from: payload.path)),
      );
      _validatePath(name);
      final int bytes = stat.size;
      totalBytes += bytes;
      if (bytes > limits.maxFileBytes ||
          totalBytes > limits.maxTotalBytes ||
          entries.length >= limits.maxFiles) {
        throw _limit();
      }
      entries.add(
        BackupFileEntry(
          path: name,
          bytes: bytes,
          sha256: (await crypto.sha256.bind(entity.openRead()).first)
              .toString(),
        ),
      );
    }
    entries.sort(
      (BackupFileEntry a, BackupFileEntry b) => a.path.compareTo(b.path),
    );
    final BackupManifest manifest = BackupManifest(
      schemaVersion: schemaVersion,
      appVersion: appVersion,
      createdAt: DateTime.now().toUtc(),
      files: List<BackupFileEntry>.unmodifiable(entries),
    );
    final List<int> manifestBytes = utf8.encode(jsonEncode(manifest.toJson()));
    if (manifestBytes.length > limits.maxManifestBytes) throw _limit();
    final ZipFileEncoder encoder = ZipFileEncoder();
    encoder.create(destination.path);
    try {
      encoder.addArchiveFile(
        ArchiveFile.bytes(BackupManifest.fileName, manifestBytes),
      );
      for (final BackupFileEntry entry in entries) {
        await encoder.addFile(
          File(p.join(payload.path, entry.path)),
          entry.path,
        );
      }
    } finally {
      await encoder.close();
    }
    return manifest;
  });

  Future<BackupManifest> verify(File source) =>
      Isolate.run(() => _read(source, null));

  /// Принимает только новый пустой каталог, принадлежащий операции импорта.
  Future<BackupManifest> extract(File source, Directory target) =>
      Isolate.run(() => _read(source, target));

  BackupManifest _read(File source, Directory? target) {
    if (source.lengthSync() > limits.maxArchiveBytes) throw _limit();
    if (target != null && target.listSync().isNotEmpty) {
      throw ArgumentError('The extraction directory must be empty.');
    }
    final InputFileStream input = InputFileStream(source.path);
    try {
      final Map<String, ZipFileHeader> headers = _readHeaders(input);
      final ZipFileHeader? manifestHeader = headers.remove(
        BackupManifest.fileName,
      );
      if (manifestHeader == null) throw _invalid('Missing backup manifest.');
      final OutputMemoryStream manifestOutput = OutputMemoryStream();
      _entry(manifestHeader).decompress(manifestOutput);
      final BackupManifest manifest = BackupManifest.fromJson(
        jsonDecode(utf8.decode(manifestOutput.getBytes())),
      );
      if (manifest.schemaVersion > AppDatabase.currentVersion) {
        throw const StorageException(
          StorageFailure.incompatibleVersion,
          'The backup requires a newer version of Veles.',
        );
      }
      if (manifest.files.length != headers.length ||
          !manifest.files.any(
            (BackupFileEntry e) => e.path == DataPaths.databaseName,
          )) {
        throw _invalid('The backup inventory is incomplete.');
      }
      for (final BackupFileEntry entry in manifest.files) {
        _validatePath(entry.path);
        final ZipFileHeader? header = headers.remove(entry.path);
        if (header == null || header.uncompressedSize != entry.bytes) {
          throw _invalid('The backup inventory does not match the archive.');
        }
        OutputFileStream? output;
        if (target != null) {
          final File file = File(p.join(target.path, entry.path));
          file.parent.createSync(recursive: true);
          // На macOS разные Unicode-имена могут указывать на один файл.
          if (FileSystemEntity.typeSync(file.path, followLinks: false) !=
              FileSystemEntityType.notFound) {
            throw _invalid('Conflicting file paths.');
          }
          output = OutputFileStream(file.path);
        }
        final _EntrySink sink = _EntrySink(entry, output);
        try {
          final SinkOutputStream decoded = SinkOutputStream(sink);
          _entry(header).decompress(decoded);
          decoded.flush();
          sink.finish();
        } finally {
          sink.close();
        }
      }
      if (headers.isNotEmpty) throw _invalid('Unexpected backup files.');
      return manifest;
    } finally {
      input.closeSync();
    }
  }

  Map<String, ZipFileHeader> _readHeaders(InputStream input) {
    final Map<String, ZipFileHeader> headers = <String, ZipFileHeader>{};
    final Set<String> normalizedNames = <String>{};
    int totalBytes = 0;
    // Заголовки читаются лениво: лимиты проверяются до распаковки
    // и до выделения памяти под содержимое отдельных файлов.
    for (final ZipFileHeader header in ZipDirectory().headers(
      input,
      verify: true,
    )) {
      final String name = header.filename;
      if (name != BackupManifest.fileName) _validatePath(name);
      final int type =
          (header.externalFileAttributes >> 16) & _unixFileTypeMask;
      if ((type != 0 && type != _unixRegularFileType) ||
          header.generalPurposeBitFlag & _zipEncryptedFlag != 0 ||
          (header.compressionMethod != ZipFile.zipCompressionStore &&
              header.compressionMethod != ZipFile.zipCompressionDeflate) ||
          !normalizedNames.add(name.toLowerCase())) {
        throw _invalid('Unsupported or duplicate archive entry.');
      }
      if (name != BackupManifest.fileName) {
        totalBytes += header.uncompressedSize;
      }
      final int fileLimit = name == BackupManifest.fileName
          ? limits.maxManifestBytes
          : limits.maxFileBytes;
      if (header.uncompressedSize < 0 ||
          header.uncompressedSize > fileLimit ||
          totalBytes > limits.maxTotalBytes ||
          headers.length >= limits.maxFiles + 1) {
        throw _limit();
      }
      headers[name] = header;
    }
    return headers;
  }

  ZipFile _entry(ZipFileHeader header) {
    final ZipFile? entry = header.file;
    final CompressionType expectedCompression =
        header.compressionMethod == ZipFile.zipCompressionStore
        ? CompressionType.none
        : CompressionType.deflate;
    if (entry == null ||
        entry.filename != header.filename ||
        entry.uncompressedSize != header.uncompressedSize ||
        entry.compressionMethod != expectedCompression ||
        entry.flags != header.generalPurposeBitFlag) {
      throw _invalid('Inconsistent ZIP headers.');
    }
    return entry
      ..verify = true
      ..throwOnError = true;
  }

  void _validatePath(String name) {
    if (utf8.encode(name).length > BackupLimits.maxPathBytes) throw _limit();
    final List<String> segments = name.split('/');
    if (name.contains('\\') ||
        name.contains(':') ||
        name.contains('\u0000') ||
        segments.any(
          (String part) => part.isEmpty || part == '.' || part == '..',
        ) ||
        (name != DataPaths.databaseName &&
            !(segments.length > 1 && segments.first == DataPaths.filesName))) {
      throw _invalid('Unsupported backup path.');
    }
  }
}

const int _unixFileTypeMask = 0xf000;
const int _unixRegularFileType = 0x8000;
const int _zipEncryptedFlag = 1;

StorageException _invalid(String message) =>
    StorageException(StorageFailure.invalidBackup, message);

StorageException _limit() => const StorageException.backupLimitExceeded();

class _DigestResult implements Sink<crypto.Digest> {
  crypto.Digest? digest;

  @override
  void add(crypto.Digest data) => digest = data;

  @override
  void close() {}
}

class _EntrySink implements Sink<List<int>> {
  _EntrySink(this.entry, this.output) {
    _hash = crypto.sha256.startChunkedConversion(_result);
  }

  final BackupFileEntry entry;
  final OutputFileStream? output;
  final _DigestResult _result = _DigestResult();
  late final ByteConversionSink _hash;
  int _bytes = 0;
  bool _closed = false;

  @override
  void add(List<int> data) {
    _bytes += data.length;
    if (_bytes > entry.bytes) throw _limit();
    _hash.add(data);
    output?.writeBytes(data);
  }

  void finish() {
    close();
    if (_bytes != entry.bytes || _result.digest.toString() != entry.sha256) {
      throw _invalid('Backup checksum verification failed.');
    }
  }

  @override
  void close() {
    if (_closed) return;
    _closed = true;
    try {
      _hash.close();
    } finally {
      output?.closeSync();
    }
  }
}
