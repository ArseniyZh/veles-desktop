import 'dart:io';

import 'package:veles_desktop/data/services/storage/storage_exception.dart';

class StorageLock {
  StorageLock._(this._handle, this._path);

  // POSIX-блокировка принадлежит процессу: второй экземпляр внутри него
  // нужно отклонить до открытия того же файла блокировки.
  static final Set<String> _heldPaths = <String>{};

  final RandomAccessFile _handle;
  final String _path;

  static Future<StorageLock> acquire(File file) async {
    final String parent = await file.parent.resolveSymbolicLinks();
    final String path = '$parent/${file.uri.pathSegments.last}';
    if (!_heldPaths.add(path)) {
      throw const StorageException(
        StorageFailure.alreadyOpen,
        'The data directory is already in use.',
      );
    }
    RandomAccessFile? handle;
    try {
      handle = await file.open(mode: FileMode.append);
      await handle.lock(FileLock.exclusive);
      return StorageLock._(handle, path);
    } on FileSystemException {
      try {
        await handle?.close();
      } finally {
        _heldPaths.remove(path);
      }
      rethrow;
    }
  }

  Future<void> release() async {
    try {
      await _handle.close();
    } finally {
      _heldPaths.remove(_path);
    }
  }
}
