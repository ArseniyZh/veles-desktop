import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:veles_desktop/data/models/backup_limits.dart';
import 'package:veles_desktop/data/models/backup_manifest.dart';
import 'package:veles_desktop/data/services/storage/backup_archive.dart';
import 'package:veles_desktop/data/services/storage/data_paths.dart';
import 'package:veles_desktop/data/services/storage/recording_files.dart';
import 'package:veles_desktop/data/services/storage/restore_transaction.dart';
import 'package:veles_desktop/data/services/storage/storage_exception.dart';
import 'package:veles_desktop/data/services/storage/storage_lock.dart';

/// Владелец файлов. Все операции проходят через одну очередь;
/// файловые дескрипторы нельзя сохранять за пределами callback.
class LocalDataStore {
  LocalDataStore._(this.paths, this.appVersion, this._lock, this._archive);

  final DataPaths paths;
  final String appVersion;
  final StorageLock _lock;
  final BackupArchive _archive;
  Future<void> _pending = Future<void>.value();
  Future<void>? _closeFuture;

  static Future<LocalDataStore> open({
    required DataPaths paths,
    required String appVersion,
    BackupLimits limits = const BackupLimits(),
  }) async {
    await paths.prepareRoot();
    final StorageLock lock = await StorageLock.acquire(paths.lock);
    final LocalDataStore store = LocalDataStore._(
      paths,
      appVersion,
      lock,
      BackupArchive(limits: limits),
    );
    try {
      await RestoreTransaction(paths).recover();
      await paths.removeAbandonedSnapshots();
      final FileSystemEntityType dataType = await FileSystemEntity.type(
        paths.data.path,
        followLinks: false,
      );
      if (dataType != FileSystemEntityType.notFound &&
          (dataType != FileSystemEntityType.directory ||
              await FileSystemEntity.type(
                    paths.files.path,
                    followLinks: false,
                  ) !=
                  FileSystemEntityType.directory)) {
        throw const StorageException(
          StorageFailure.invalidData,
          'Каталог пользовательских файлов отсутствует или повреждён.',
        );
      }
      await paths.prepareData();
      return store;
    } catch (_) {
      // Ошибка запуска не должна оставлять процесс владельцем каталога.
      await store.close();
      rethrow;
    }
  }

  Future<T> withFiles<T>(Future<T> Function(Directory files) operation) {
    _ensureAcceptingOperations();
    return _serialize(() => operation(paths.files));
  }

  /// Готовый архив атомарно заменяет файл назначения. Выбор пути и
  /// подтверждение перезаписи относятся к будущему интерфейсу.
  Future<BackupManifest> exportTo(File destination) {
    _ensureAcceptingOperations();
    return _serialize(() => _export(destination));
  }

  Future<BackupManifest> _export(File destination) async {
    final String parent = await destination.parent.resolveSymbolicLinks();
    final String root = await paths.root.resolveSymbolicLinks();
    final String backups = await paths.backups.resolveSymbolicLinks();
    if ((parent == root || p.isWithin(root, parent)) && parent != backups) {
      throw ArgumentError('Export cannot replace working storage files.');
    }
    final Directory output = await Directory(parent)
        .createTemp(DataPaths.exportPrefix);
    try {
      final Directory snapshot = await paths.root.createTemp(
        DataPaths.snapshotPrefix,
      );
      try {
        await _createSnapshot(snapshot);
        final File archive = File(p.join(output.path, 'backup.zip'));
        await _archive.create(snapshot, archive, appVersion: appVersion);
        final BackupManifest manifest = await _archive.verify(archive);
        await archive.rename(p.join(parent, p.basename(destination.path)));
        return manifest;
      } finally {
        await snapshot.delete(recursive: true);
      }
    } finally {
      await output.delete(recursive: true);
    }
  }

  Future<void> _createSnapshot(Directory snapshot) async {
    final Directory files = Directory(
      p.join(snapshot.path, DataPaths.filesName),
    );
    await files.create();
    int totalBytes = 0;
    int fileCount = 0;
    await for (final FileSystemEntity entity in paths.files.list(
      recursive: true,
      followLinks: false,
    )) {
      final String target = p.join(
        files.path,
        p.relative(entity.path, from: paths.files.path),
      );
      if (entity is Directory) {
        await Directory(target).create(recursive: true);
      } else if (entity is File) {
        final FileStat stat = await entity.stat();
        if (stat.type != FileSystemEntityType.file) {
          throw const StorageException.unsupportedBackupEntry();
        }
        totalBytes += stat.size;
        fileCount++;
        if (stat.size > _archive.limits.maxFileBytes ||
            totalBytes > _archive.limits.maxTotalBytes ||
            fileCount > _archive.limits.maxFiles) {
          throw const StorageException.backupLimitExceeded();
        }
        await File(target).parent.create(recursive: true);
        await entity.copy(target);
      } else {
        throw const StorageException.unsupportedBackupEntry();
      }
    }
    await RecordingFiles.validate(files);
  }

  /// Полностью заменяет историю. Объединение двух хранилищ не выполняется.
  Future<BackupManifest> restoreFrom(File source) {
    _ensureAcceptingOperations();
    return _serialize(() async {
      final RestoreTransaction replacement = RestoreTransaction(paths);
      await replacement.recover();
      await paths.incoming.create();
      try {
        final BackupManifest manifest = await _archive.extract(
          source,
          paths.incoming,
        );
        final Directory files = Directory(
          p.join(paths.incoming.path, DataPaths.filesName),
        );
        await files.create();
        await RecordingFiles.validate(files);
        await _export(_backupFile('before-restore'));
        try {
          await replacement.begin();
          await replacement.commit();
        } catch (_) {
          await replacement.recover();
          rethrow;
        }
        await replacement.recover();
        return manifest;
      } finally {
        if (await paths.incoming.exists()) {
          await paths.incoming.delete(recursive: true);
        }
      }
    });
  }

  File _backupFile(String reason) => File(
    p.join(
      paths.backups.path,
      '$reason-${DateTime.now().toUtc().microsecondsSinceEpoch}-$pid.zip',
    ),
  );

  void _ensureAcceptingOperations() {
    if (_closeFuture != null) {
      throw const StorageException(
        StorageFailure.closed,
        'The data store is closed.',
      );
    }
  }

  Future<T> _serialize<T>(Future<T> Function() operation) async {
    final Future<void> previous = _pending;
    final Completer<void> done = Completer<void>();
    _pending = done.future;
    await previous;
    try {
      return await operation();
    } finally {
      // Ошибка возвращается вызывающему коду, но не отравляет очередь.
      done.complete();
    }
  }

  Future<void> close() => _closeFuture ??= _serialize(_lock.release);
}
