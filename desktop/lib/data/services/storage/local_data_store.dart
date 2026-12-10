import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:veles_desktop/data/models/backup_limits.dart';
import 'package:veles_desktop/data/models/backup_manifest.dart';
import 'package:veles_desktop/data/services/storage/app_database.dart';
import 'package:veles_desktop/data/services/storage/backup_archive.dart';
import 'package:veles_desktop/data/services/storage/data_paths.dart';
import 'package:veles_desktop/data/services/storage/database_snapshot.dart';
import 'package:veles_desktop/data/services/storage/restore_transaction.dart';
import 'package:veles_desktop/data/services/storage/storage_exception.dart';
import 'package:veles_desktop/data/services/storage/storage_lock.dart';

/// Владелец базы и файлов. Все операции с ними проходят через одну очередь;
/// соединение и файловые дескрипторы нельзя сохранять за пределами callback.
class LocalDataStore {
  LocalDataStore._(this.paths, this.appVersion, this._lock, this._archive);

  final DataPaths paths;
  final String appVersion;
  final StorageLock _lock;
  final BackupArchive _archive;
  AppDatabase? _database;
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
      if (await paths.data.exists() && !await paths.database.exists()) {
        throw const StorageException(
          StorageFailure.invalidDatabase,
          'The database is missing from an existing data directory.',
        );
      }
      await paths.prepareData();
      if (await paths.database.exists()) {
        final int version = await DatabaseSnapshot.inspect(paths.database);
        if (version < AppDatabase.currentVersion) {
          await store._export(store._backupFile('before-migration'));
        }
      }
      await store._openDatabase();
      return store;
    } catch (_) {
      // Ошибка запуска не должна оставлять процесс владельцем каталога.
      await store.close();
      rethrow;
    }
  }

  Future<void> _openDatabase() async {
    final AppDatabase database = AppDatabase.open(paths.database);
    try {
      await database.initialize();
      _database = database;
    } catch (_) {
      await database.close();
      rethrow;
    }
  }

  Future<T> withData<T>(
    Future<T> Function(AppDatabase database, Directory files) operation,
  ) {
    _ensureAcceptingOperations();
    return _serialize(() => operation(_requireDatabase(), paths.files));
  }

  /// Готовый архив атомарно заменяет файл назначения. Выбор пути и
  /// подтверждение перезаписи относятся к будущему интерфейсу.
  Future<BackupManifest> exportTo(File destination) {
    _ensureAcceptingOperations();
    return _serialize(() {
      _requireDatabase();
      return _export(destination);
    });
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
        final int version = await _createSnapshot(snapshot);
        final File archive = File(p.join(output.path, 'backup.zip'));
        await _archive.create(
          snapshot,
          archive,
          schemaVersion: version,
          appVersion: appVersion,
        );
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

  Future<int> _createSnapshot(Directory snapshot) async {
    final File database = File(p.join(snapshot.path, DataPaths.databaseName));
    await DatabaseSnapshot.create(paths.database, database);
    final int version = await DatabaseSnapshot.inspect(database);
    final Directory files = Directory(
      p.join(snapshot.path, DataPaths.filesName),
    );
    await files.create();
    int totalBytes = await database.length();
    int fileCount = 1;
    if (totalBytes > _archive.limits.maxFileBytes ||
        totalBytes > _archive.limits.maxTotalBytes ||
        fileCount > _archive.limits.maxFiles) {
      throw const StorageException.backupLimitExceeded();
    }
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
    return version;
  }

  /// Полностью заменяет историю. Объединение двух хранилищ не выполняется.
  Future<BackupManifest> restoreFrom(File source) {
    _ensureAcceptingOperations();
    return _serialize(() async {
      final AppDatabase database = _requireDatabase();
      final RestoreTransaction replacement = RestoreTransaction(paths);
      await replacement.recover();
      await paths.incoming.create();
      try {
        final BackupManifest manifest = await _archive.extract(
          source,
          paths.incoming,
        );
        final File incomingDatabase = File(
          p.join(paths.incoming.path, DataPaths.databaseName),
        );
        final int version = await DatabaseSnapshot.inspect(incomingDatabase);
        if (version != manifest.schemaVersion) {
          throw const StorageException(
            StorageFailure.invalidBackup,
            'The schema version does not match the manifest.',
          );
        }
        await AppDatabase.prepareFile(incomingDatabase);
        await Directory(p.join(paths.incoming.path, DataPaths.filesName))
            .create();
        await _export(_backupFile('before-restore'));
        await database.close();
        _database = null;
        try {
          await replacement.begin();
          await _openDatabase();
          await replacement.commit();
        } catch (_) {
          await _database?.close();
          _database = null;
          await replacement.recover();
          await _openDatabase();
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

  AppDatabase _requireDatabase() {
    final AppDatabase? database = _database;
    if (database == null) {
      throw const StorageException(
        StorageFailure.closed,
        'The database is unavailable.',
      );
    }
    return database;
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

  Future<void> close() => _closeFuture ??= _serialize(() async {
    try {
      await _database?.close();
      _database = null;
    } finally {
      await _lock.release();
    }
  });
}
