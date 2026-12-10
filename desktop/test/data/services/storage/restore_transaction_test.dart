import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:veles_desktop/data/services/storage/app_database.dart';
import 'package:veles_desktop/data/services/storage/data_paths.dart';
import 'package:veles_desktop/data/services/storage/local_data_store.dart';
import 'package:veles_desktop/data/services/storage/restore_transaction.dart';

void main() {
  late Directory sandbox;
  late DataPaths paths;

  setUp(() async {
    sandbox = await Directory.systemTemp.createTemp('veles-recovery-test-');
    paths = DataPaths(sandbox);
    final LocalDataStore store = await LocalDataStore.open(
      paths: paths,
      appVersion: 'test',
    );
    await store.withData((AppDatabase db, Directory files) async {
      await File(p.join(files.path, 'original.txt')).writeAsString('keep');
    });
    await store.close();
  });

  tearDown(() => sandbox.delete(recursive: true));

  Future<void> reopenAndCheckOriginal() async {
    final LocalDataStore store = await LocalDataStore.open(
      paths: paths,
      appVersion: 'test',
    );
    try {
      expect(
        await File(p.join(paths.files.path, 'original.txt')).readAsString(),
        'keep',
      );
      expect(await paths.restoreMarker.exists(), isFalse);
      expect(await paths.previous.exists(), isFalse);
      expect(await paths.incoming.exists(), isFalse);
    } finally {
      await store.close();
    }
  }

  test('recovers interruption before moving original directory', () async {
    await paths.incoming.create();
    await paths.restoreMarker.writeAsString('1', flush: true);
    await reopenAndCheckOriginal();
  });

  test('recovers interruption after moving original directory', () async {
    await paths.incoming.create();
    await paths.restoreMarker.writeAsString('1', flush: true);
    await paths.data.rename(paths.previous.path);
    await reopenAndCheckOriginal();
  });

  test('rolls back replacement when interrupted before commit', () async {
    await paths.incoming.create();
    await File(p.join(paths.incoming.path, 'partial.txt'))
        .writeAsString('discard');
    await RestoreTransaction(paths).begin();
    await reopenAndCheckOriginal();
  });

  test('keeps committed replacement and cleans previous directory', () async {
    await paths.previous.create();
    await File(p.join(paths.previous.path, 'obsolete.txt'))
        .writeAsString('old');
    await reopenAndCheckOriginal();
  });

  test('cleans abandoned extraction before opening storage', () async {
    await paths.incoming.create();
    await File(p.join(paths.incoming.path, 'partial.txt'))
        .writeAsString('discard');
    await reopenAndCheckOriginal();
  });

  test(
    'does not create empty data when recovery directories are missing',
    () async {
      await paths.data.delete(recursive: true);
      await paths.restoreMarker.writeAsString('1', flush: true);
      await expectLater(
        LocalDataStore.open(paths: paths, appVersion: 'test'),
        throwsException,
      );
      expect(await paths.data.exists(), isFalse);
    },
  );
}
