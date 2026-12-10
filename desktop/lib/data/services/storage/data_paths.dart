import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

class DataPaths {
  DataPaths(this.root);

  static const databaseName = 'history.sqlite';
  static const filesName = 'files';
  static const snapshotPrefix = '.snapshot-';
  static const exportPrefix = '.veles-export-';

  final Directory root;

  Directory get data => Directory(p.join(root.path, 'data'));
  File get database => File(p.join(data.path, databaseName));
  Directory get files => Directory(p.join(data.path, filesName));
  Directory get recordingWork => Directory(p.join(root.path, 'recording-work'));
  Directory get backups => Directory(p.join(root.path, 'backups'));
  Directory get incoming => Directory(p.join(root.path, '.restore-new'));
  Directory get previous => Directory(p.join(root.path, '.restore-old'));
  File get restoreMarker => File(p.join(root.path, '.restore-pending'));
  File get lock => File(p.join(root.path, '.storage-lock'));

  static Future<DataPaths> application() async =>
      DataPaths(await getApplicationSupportDirectory());

  Future<void> prepareRoot() async {
    await root.create(recursive: true);
    await backups.create();
  }

  Future<void> prepareData() async {
    await data.create();
    await files.create();
  }

  Future<void> removeAbandonedSnapshots() async {
    for (final (Directory directory, String prefix) in <(Directory, String)>[
      (root, snapshotPrefix),
      (backups, exportPrefix),
    ]) {
      await for (final FileSystemEntity entity in directory.list(
        followLinks: false,
      )) {
        if (entity is Directory && p.basename(entity.path).startsWith(prefix)) {
          await entity.delete(recursive: true);
        }
      }
    }
  }
}
