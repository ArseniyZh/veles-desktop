import 'dart:io';
import 'dart:isolate';

import 'package:sqlite3/sqlite3.dart';
import 'package:veles_desktop/data/services/storage/app_database.dart';
import 'package:veles_desktop/data/services/storage/storage_exception.dart';

class DatabaseSnapshot {
  static Future<int> inspect(File file) => Isolate.run(() {
    final Database database = sqlite3.open(file.path, mode: OpenMode.readOnly);
    try {
      final ResultSet integrity = database.select('PRAGMA integrity_check');
      if (integrity.length != 1 || integrity.single.values.single != 'ok') {
        throw const StorageException(
          StorageFailure.invalidDatabase,
          'Database integrity check failed.',
        );
      }
      final Object? id = database
          .select('PRAGMA application_id')
          .single
          .values
          .single;
      final int version = database.userVersion;
      if (id != AppDatabase.applicationId || version < 1) {
        throw const StorageException(
          StorageFailure.invalidDatabase,
          'This is not a versioned Veles database.',
        );
      }
      if (version > AppDatabase.currentVersion) {
        throw const StorageException(
          StorageFailure.incompatibleVersion,
          'The database requires a newer version of Veles.',
        );
      }
      if (database.select('PRAGMA foreign_key_check').isNotEmpty) {
        throw const StorageException(
          StorageFailure.invalidDatabase,
          'Database relationships are inconsistent.',
        );
      }
      return version;
    } finally {
      database.close();
    }
  });

  static Future<void> create(File source, File destination) => Isolate.run(() {
    final Database database = sqlite3.open(
      source.path,
      mode: OpenMode.readOnly,
    );
    try {
      database.execute('VACUUM INTO ?', <Object?>[destination.path]);
    } finally {
      database.close();
    }
  });
}
