import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:veles_desktop/data/services/storage/storage_lock.dart';

void main() {
  test('another process cannot own the same storage directory', () async {
    final Directory directory = await Directory.systemTemp.createTemp(
      'veles-lock-test-',
    );
    final File lockFile = File(p.join(directory.path, '.storage-lock'));
    final Process holder = await Process.start('dart', <String>[
      '--packages=.dart_tool/package_config.json',
      'test/fixtures/storage_lock_holder.dart',
      lockFile.path,
    ]);
    final Future<String> errors = holder.stderr.transform(utf8.decoder).join();
    try {
      final String ready = await holder.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .first
          .timeout(const Duration(seconds: 45));
      expect(ready, 'locked');
      await expectLater(
        StorageLock.acquire(lockFile),
        throwsA(isA<FileSystemException>()),
      );
      holder.stdin.writeln('release');
      await holder.stdin.close();
      expect(await holder.exitCode, 0, reason: await errors);
      final StorageLock acquired = await StorageLock.acquire(lockFile);
      await acquired.release();
    } finally {
      holder.kill();
      await holder.exitCode;
      await directory.delete(recursive: true);
    }
  }, timeout: const Timeout(Duration(seconds: 60)));
}
