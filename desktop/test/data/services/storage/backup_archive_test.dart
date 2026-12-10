import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:veles_desktop/data/models/backup_limits.dart';
import 'package:veles_desktop/data/services/storage/backup_archive.dart';
import 'package:veles_desktop/data/services/storage/storage_exception.dart';

void main() {
  test(
    'archive creation rejects a special file before reading its contents',
    () async {
      final Directory directory = await Directory.systemTemp.createTemp(
        'veles-archive-type-',
      );
      final Directory payload = await Directory(
        p.join(directory.path, 'payload'),
      ).create();
      final Directory files = await Directory(p.join(payload.path, 'files'))
          .create();
      final ServerSocket socket = await ServerSocket.bind(
        InternetAddress(
          p.join(files.path, 'socket'),
          type: InternetAddressType.unix,
        ),
        0,
      );
      try {
        await expectLater(
          const BackupArchive().create(
            payload,
            File(p.join(directory.path, 'backup.zip')),
            schemaVersion: 1,
            appVersion: 'test',
          ),
          throwsA(
            isA<StorageException>().having(
              (StorageException error) => error.failure,
              'failure',
              StorageFailure.invalidBackup,
            ),
          ),
        );
      } finally {
        await socket.close();
        await directory.delete(recursive: true);
      }
    },
  );

  test('payload size is limited independently of manifest allowance', () async {
    final Directory directory = await Directory.systemTemp.createTemp(
      'veles-archive-limit-',
    );
    try {
      final File archive = File(p.join(directory.path, 'limit.zip'));
      await archive.writeAsBytes(
        ZipEncoder().encode(
          Archive()..addFile(ArchiveFile.bytes('history.sqlite', <int>[1, 2])),
        ),
      );
      await expectLater(
        const BackupArchive(limits: BackupLimits(maxTotalBytes: 1))
            .verify(archive),
        throwsA(
          isA<StorageException>().having(
            (StorageException e) => e.failure,
            'failure',
            StorageFailure.backupLimitExceeded,
          ),
        ),
      );
    } finally {
      await directory.delete(recursive: true);
    }
  });
}
