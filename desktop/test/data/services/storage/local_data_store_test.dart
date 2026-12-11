import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:veles_desktop/data/models/backup_limits.dart';
import 'package:veles_desktop/data/models/backup_manifest.dart';
import 'package:veles_desktop/data/models/audio_recording.dart';
import 'package:veles_desktop/data/services/storage/backup_archive.dart';
import 'package:veles_desktop/data/services/storage/data_paths.dart';
import 'package:veles_desktop/data/services/storage/local_data_store.dart';
import 'package:veles_desktop/data/services/storage/storage_exception.dart';

void main() {
  late Directory sandbox;
  late DataPaths paths;
  final List<LocalDataStore> opened = <LocalDataStore>[];

  Future<LocalDataStore> open({
    DataPaths? at,
    BackupLimits limits = const BackupLimits(),
  }) async {
    final LocalDataStore store = await LocalDataStore.open(
      paths: at ?? paths,
      appVersion: '0.1.0+1',
      limits: limits,
    );
    opened.add(store);
    return store;
  }

  setUp(() async {
    sandbox = await Directory.systemTemp.createTemp('veles-storage-test-');
    paths = DataPaths(Directory(p.join(sandbox.path, 'source')));
  });

  tearDown(() async {
    for (final LocalDataStore store in opened.reversed) {
      await store.close();
    }
    opened.clear();
    await sandbox.delete(recursive: true);
  });

  test('creates file storage and preserves data across reopen', () async {
    final LocalDataStore store = await open();
    await store.withFiles((Directory files) async {
      await File(p.join(files.path, 'note.txt')).writeAsString('persistent');
    });
    await store.close();
    final LocalDataStore reopened = await open();
    expect(
      await reopened.withFiles(
        (Directory files) =>
            File(p.join(files.path, 'note.txt')).readAsString(),
      ),
      'persistent',
    );
    expect(
      (await paths.data.list().toList()).map(
        (FileSystemEntity entry) => p.basename(entry.path),
      ),
      ['files'],
    );
  });

  test('rejects concurrent ownership and releases lock on close', () async {
    final LocalDataStore store = await open();
    await expectLater(
      open(),
      throwsA(
        isA<StorageException>().having(
          (StorageException e) => e.failure,
          'failure',
          StorageFailure.alreadyOpen,
        ),
      ),
    );
    await store.close();
    await open();
  });

  test('reports an unavailable directory without falling back', () async {
    final File obstacle = File(p.join(sandbox.path, 'not-a-directory'));
    await obstacle.writeAsString('keep');
    await expectLater(
      open(at: DataPaths(Directory(obstacle.path))),
      throwsA(isA<FileSystemException>()),
    );
    expect(await obstacle.readAsString(), 'keep');
  });

  test(
    'does not recreate a missing files directory in existing storage',
    () async {
      final LocalDataStore store = await open();
      final File attachment = File(p.join(paths.files.path, 'keep.txt'));
      await attachment.writeAsString('existing data');
      await store.close();
      await paths.files.rename(p.join(paths.root.path, 'preserved-files'));
      await expectLater(
        open(),
        throwsA(
          isA<StorageException>().having(
            (StorageException error) => error.failure,
            'failure',
            StorageFailure.invalidData,
          ),
        ),
      );
      expect(await paths.files.exists(), isFalse);
      expect(
        await File(p.join(paths.root.path, 'preserved-files', 'keep.txt'))
            .readAsString(),
        'existing data',
      );
    },
  );

  test(
    'rejects special filesystem entries before copying a snapshot',
    () async {
      final LocalDataStore store = await open();
      final ServerSocket socket = await ServerSocket.bind(
        InternetAddress(
          p.join(paths.files.path, 'socket'),
          type: InternetAddressType.unix,
        ),
        0,
      );
      try {
        await expectLater(
          store.exportTo(File(p.join(sandbox.path, 'special.zip'))),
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
      }
    },
  );

  test(
    'exports and restores into another installation with a safety copy',
    () async {
      final LocalDataStore source = await open();
      await source.withFiles((Directory files) async {
        final File recording = File(
          p.join(files.path, 'recordings', 'call.wav'),
        );
        await recording.parent.create();
        await recording.writeAsBytes(<int>[1, 2, 3, 4]);
      });
      final File dump = File(p.join(sandbox.path, 'transfer.zip'));
      final BackupManifest manifest = await source.exportTo(dump);
      expect(manifest.appVersion, '0.1.0+1');
      expect(manifest.files.map((BackupFileEntry e) => e.path), [
        'files/recordings/call.wav',
      ]);
      expect(
        manifest.files.any(
          (BackupFileEntry e) => e.path.startsWith('backups/'),
        ),
        isFalse,
      );
      await source.close();

      final DataPaths targetPaths = DataPaths(
        Directory(p.join(sandbox.path, 'target')),
      );
      final LocalDataStore target = await open(at: targetPaths);
      await target.withFiles((Directory files) async {
        await File(p.join(files.path, 'old.txt'))
            .writeAsString('previous installation');
      });
      await target.restoreFrom(dump);
      expect(
        await File(p.join(targetPaths.files.path, 'recordings/call.wav'))
            .readAsBytes(),
        <int>[1, 2, 3, 4],
      );
      expect(
        await File(p.join(targetPaths.files.path, 'old.txt')).exists(),
        isFalse,
      );
      final List<FileSystemEntity> backups = await targetPaths.backups
          .list()
          .toList();
      expect(backups, hasLength(1));
      final Directory safety = await Directory(p.join(sandbox.path, 'safety'))
          .create();
      await const BackupArchive().extract(File(backups.single.path), safety);
      expect(
        await File(p.join(safety.path, 'files/old.txt')).readAsString(),
        'previous installation',
      );
      await target.close();
      await open(at: targetPaths);
      expect(
        await File(p.join(targetPaths.files.path, 'recordings/call.wav'))
            .exists(),
        isTrue,
      );
    },
  );

  test(
    'empty library exports and restores without a persistent index',
    () async {
      final LocalDataStore store = await open();
      final File dump = File(p.join(sandbox.path, 'empty.zip'));
      final BackupManifest manifest = await store.exportTo(dump);
      expect(manifest.files, isEmpty);
      expect(manifest.toJson().containsKey('schemaVersion'), isFalse);
      await File(p.join(paths.files.path, 'later.txt')).writeAsString('remove');
      await store.restoreFrom(dump);
      expect(await paths.files.list().isEmpty, isTrue);
      await store.close();
      await open();
    },
  );

  test(
    'serializes backup with writes and close waits for active operations',
    () async {
      final LocalDataStore store = await open();
      final Completer<void> started = Completer<void>();
      final Completer<void> release = Completer<void>();
      final Future<void> writing = store.withFiles((Directory files) async {
        started.complete();
        await release.future;
        await File(p.join(files.path, 'queued.txt')).writeAsString('finished');
      });
      await started.future;
      final File archive = File(p.join(sandbox.path, 'queued.zip'));
      final Future<BackupManifest> exporting = store.exportTo(archive);
      final Future<void> closing = store.close();
      expect(await archive.exists(), isFalse);
      release.complete();
      await writing;
      expect(
        (await exporting).files.map((BackupFileEntry e) => e.path),
        contains('files/queued.txt'),
      );
      await closing;
      expect(
        () => store.withFiles((Directory files) async {}),
        throwsA(isA<StorageException>()),
      );
    },
  );

  test('failed operations do not poison the queue', () async {
    final LocalDataStore store = await open();
    await expectLater(
      store.withFiles<void>((Directory files) async {
        throw StateError('operation failed');
      }),
      throwsStateError,
    );
    expect(
      await store.withFiles((Directory files) async => files.path),
      paths.files.path,
    );
  });

  test('operations queued behind restore read the replaced data', () async {
    final LocalDataStore store = await open();
    final File note = File(p.join(paths.files.path, 'note.txt'));
    await note.writeAsString('from backup');
    final File dump = File(p.join(sandbox.path, 'queued-restore.zip'));
    await store.exportTo(dump);
    await note.writeAsString('before restore');
    final Future<BackupManifest> restoring = store.restoreFrom(dump);
    final Future<String> reading = store.withFiles(
      (Directory files) => File(p.join(files.path, 'note.txt')).readAsString(),
    );
    await restoring;
    expect(await reading, 'from backup');
  });

  test(
    'rejects a linked files directory and releases ownership after failure',
    () async {
      final LocalDataStore store = await open();
      await store.close();
      final Directory moved = await paths.files.rename(
        p.join(paths.root.path, 'moved-files'),
      );
      await Link(paths.files.path).create(moved.path);
      await expectLater(open(), throwsA(isA<StorageException>()));
      await Link(paths.files.path).delete();
      await moved.rename(paths.files.path);
      await open();
    },
  );

  test('rejects corrupt ZIP without changing live data', () async {
    final LocalDataStore store = await open();
    final File dump = File(p.join(sandbox.path, 'broken.zip'));
    await dump.writeAsString('not a zip');
    await expectLater(store.restoreFrom(dump), throwsA(isA<Exception>()));
    expect(await paths.files.exists(), isTrue);
    expect(await paths.incoming.exists(), isFalse);
    expect(await paths.backups.list().isEmpty, isTrue);
  });

  test(
    'rejects tampered payload and preserves the existing export on failure',
    () async {
      final LocalDataStore store = await open();
      final File dump = File(p.join(sandbox.path, 'tampered.zip'));
      await File(p.join(paths.files.path, 'note.txt'))
          .writeAsString('original');
      await store.exportTo(dump);
      await _rewriteArchive(dump, (Archive archive) {
        final ArchiveFile old = archive.findFile('files/note.txt')!;
        final List<int> bytes = List<int>.from(old.content);
        bytes[bytes.length - 1] ^= 1;
        archive.addFile(ArchiveFile.bytes('files/note.txt', bytes));
      });
      await expectLater(
        store.restoreFrom(dump),
        throwsA(isA<StorageException>()),
      );
      final List<int> original = await dump.readAsBytes();
      await store.withFiles((Directory files) async {
        await Link(p.join(files.path, 'link'))
            .create(p.join(paths.files.path, 'note.txt'));
      });
      await expectLater(store.exportTo(dump), throwsA(isA<StorageException>()));
      expect(await dump.readAsBytes(), original);
    },
  );

  test('rejects a newer backup manifest', () async {
    final LocalDataStore store = await open();
    final File dump = File(p.join(sandbox.path, 'newer.zip'));
    await store.exportTo(dump);
    await _rewriteArchive(dump, (Archive archive) {
      final BackupManifest original = BackupManifest.fromJson(
        jsonDecode(
          utf8.decode(archive.findFile(BackupManifest.fileName)!.content),
        ),
      );
      final Map<String, Object> json = original.toJson()
        ..['formatVersion'] = 999;
      archive.addFile(
        ArchiveFile.bytes(
          BackupManifest.fileName,
          utf8.encode(jsonEncode(json)),
        ),
      );
    });
    await expectLater(
      store.restoreFrom(dump),
      throwsA(
        isA<StorageException>().having(
          (StorageException e) => e.failure,
          'failure',
          StorageFailure.incompatibleVersion,
        ),
      ),
    );
    expect(await paths.files.exists(), isTrue);
  });

  test(
    'rejects the previous backup format without replacing live files',
    () async {
      final LocalDataStore store = await open();
      final File note = File(p.join(paths.files.path, 'keep.txt'));
      await note.writeAsString('keep');
      final File dump = File(p.join(sandbox.path, 'previous-format.zip'));
      await store.exportTo(dump);
      await _rewriteArchive(dump, (Archive archive) {
        final BackupManifest original = BackupManifest.fromJson(
          jsonDecode(
            utf8.decode(archive.findFile(BackupManifest.fileName)!.content),
          ),
        );
        archive.addFile(
          ArchiveFile.bytes(
            BackupManifest.fileName,
            utf8.encode(
              jsonEncode({
                ...original.toJson(),
                'formatVersion': 1,
                'schemaVersion': 3,
              }),
            ),
          ),
        );
      });
      await expectLater(store.restoreFrom(dump), throwsFormatException);
      expect(await note.readAsString(), 'keep');
      expect(await paths.backups.list().isEmpty, isTrue);
    },
  );

  for (final String name in [
    'session.json',
    '.transcript.json',
    '.transcript-pending.json',
    '.rename-session.json',
  ]) {
    test(
      'rejects malformed $name even when the archive digests match',
      () async {
        final LocalDataStore store = await open();
        final AudioRecording item = AudioRecording(
          id: 'a2222222-2222-4222-8222-222222222222',
          createdAt: DateTime.utc(2026),
          durationMs: 2000,
          status: RecordingStatus.ready,
          microphoneName: 'Mic',
        );
        final Directory folder = Directory(
          p.join(paths.files.path, 'recordings', item.id),
        );
        await folder.create(recursive: true);
        final File session = File(p.join(folder.path, 'session.json'));
        final String original = jsonEncode(item.toMap());
        await session.writeAsString(original);
        await File(p.join(folder.path, item.audioFileName))
            .writeAsBytes([1, 2, 3]);
        final File dump = File(p.join(sandbox.path, 'invalid-metadata.zip'));
        await store.exportTo(dump);
        await _rewriteArchive(dump, (Archive archive) {
          final String path = 'files/recordings/${item.id}/$name';
          final List<int> bytes = utf8.encode('{broken');
          final BackupManifest previous = BackupManifest.fromJson(
            jsonDecode(
              utf8.decode(archive.findFile(BackupManifest.fileName)!.content),
            ),
          );
          final BackupManifest updated = BackupManifest(
            appVersion: previous.appVersion,
            createdAt: previous.createdAt,
            files: [
              ...previous.files.where(
                (BackupFileEntry entry) => entry.path != path,
              ),
              BackupFileEntry(
                path: path,
                bytes: bytes.length,
                sha256: crypto.sha256.convert(bytes).toString(),
              ),
            ],
          );
          archive.addFile(ArchiveFile.bytes(path, bytes));
          archive.addFile(
            ArchiveFile.bytes(
              BackupManifest.fileName,
              utf8.encode(jsonEncode(updated.toJson())),
            ),
          );
        });
        await expectLater(store.restoreFrom(dump), throwsFormatException);
        expect(await session.readAsString(), original);
        expect(await paths.incoming.exists(), isFalse);
        expect(await paths.backups.list().isEmpty, isTrue);
      },
    );
  }

  for (final String name in <String>[
    '../escape',
    '/absolute',
    'files/../escape',
    r'files\escape',
    'backups/nested.zip',
  ]) {
    test('rejects unsupported archive path $name', () async {
      final LocalDataStore store = await open();
      final File dump = File(p.join(sandbox.path, 'unsafe.zip'));
      await dump.writeAsBytes(
        ZipEncoder().encode(
          Archive()..addFile(ArchiveFile.bytes(name, <int>[1])),
        ),
      );
      await expectLater(
        store.restoreFrom(dump),
        throwsA(isA<StorageException>()),
      );
      expect(await paths.incoming.exists(), isFalse);
    });
  }

  test('rejects symbolic links before decoding their contents', () async {
    final LocalDataStore store = await open();
    final File dump = File(p.join(sandbox.path, 'link.zip'));
    final ArchiveFile link = ArchiveFile.bytes(
      'files/link',
      utf8.encode('/outside'),
    );
    link.mode = 0xa1ff;
    link.symbolicLink = '/outside';
    await dump.writeAsBytes(ZipEncoder().encode(Archive()..addFile(link)));
    await expectLater(
      store.restoreFrom(dump),
      throwsA(isA<StorageException>()),
    );
  });

  test('enforces import size limits before replacing data', () async {
    final LocalDataStore source = await open();
    final File dump = File(p.join(sandbox.path, 'large.zip'));
    await File(p.join(paths.files.path, 'large.txt'))
        .writeAsString('large payload');
    await source.exportTo(dump);
    await source.close();
    final LocalDataStore restricted = await open(
      limits: const BackupLimits(maxFileBytes: 1),
    );
    await expectLater(
      restricted.restoreFrom(dump),
      throwsA(
        isA<StorageException>().having(
          (StorageException e) => e.failure,
          'failure',
          StorageFailure.backupLimitExceeded,
        ),
      ),
    );
    expect(await paths.files.exists(), isTrue);
  });

  test('cannot export over working files', () async {
    final LocalDataStore store = await open();
    await expectLater(
      store.exportTo(File(p.join(paths.files.path, 'note.txt'))),
      throwsArgumentError,
    );
    expect(await paths.files.exists(), isTrue);
  });

  test('keeps working data when the pre-restore safety copy fails', () async {
    final LocalDataStore store = await open();
    final File dump = File(p.join(sandbox.path, 'valid.zip'));
    await store.exportTo(dump);
    final Link unsupported = Link(p.join(paths.files.path, 'keep-link'));
    await unsupported.create(p.join(paths.files.path, 'note.txt'));
    await expectLater(
      store.restoreFrom(dump),
      throwsA(isA<StorageException>()),
    );
    expect(await unsupported.exists(), isTrue);
    expect(await paths.restoreMarker.exists(), isFalse);
    expect(await paths.incoming.exists(), isFalse);
    expect(
      await store.withFiles((Directory files) async => files.path),
      paths.files.path,
    );
  });

  test(
    'rejects file inventory changes even with valid ZIP checksums',
    () async {
      final LocalDataStore store = await open();
      final File dump = File(p.join(sandbox.path, 'inventory.zip'));
      await store.exportTo(dump);
      await _rewriteArchive(dump, (Archive archive) {
        archive.addFile(ArchiveFile.bytes('files/extra.txt', <int>[1]));
      });
      await expectLater(
        store.restoreFrom(dump),
        throwsA(isA<StorageException>()),
      );
      expect(await paths.files.exists(), isTrue);
    },
  );

  for (final String conflict in ['deletion', 'rename']) {
    test(
      'rejects a conflicting $conflict journal before replacing working data',
      () async {
        final LocalDataStore store = await open();
        final File note = File(p.join(paths.files.path, 'keep.txt'));
        await note.writeAsString('keep');
        final Directory payload = await Directory(
          p.join(sandbox.path, 'payload'),
        ).create();
        final AudioRecording item = AudioRecording(
          id: 'a2222222-2222-4222-8222-222222222222',
          createdAt: DateTime.utc(2026),
          durationMs: 2000,
          status: RecordingStatus.ready,
          microphoneName: 'Mic',
        );
        final Directory folder = await Directory(
          p.join(payload.path, 'files', 'recordings', item.id),
        ).create(recursive: true);
        await File(p.join(folder.path, 'session.json'))
            .writeAsString(jsonEncode(item.toMap()));
        await File(p.join(folder.path, item.audioFileName))
            .writeAsBytes([1, 2, 3]);
        if (conflict == 'deletion') {
          await Directory(p.join(folder.parent.path, '.${item.id}.deleting'))
              .create();
          // Пустые каталоги ZIP не сохраняет; файл оставляет журнал в архиве.
          await File(
            p.join(folder.parent.path, '.${item.id}.deleting', 'partial'),
          ).writeAsString('pending');
        } else {
          final AudioRecording updated = item.withFileName('Встреча.wav');
          await File(p.join(folder.path, '.rename-session.json'))
              .writeAsString(jsonEncode(updated.toMap()));
          await File(p.join(folder.path, updated.audioFileName))
              .writeAsBytes([4, 5]);
        }
        final File dump = File(p.join(sandbox.path, 'conflicting.zip'));
        await const BackupArchive().create(payload, dump, appVersion: 'test');
        await expectLater(store.restoreFrom(dump), throwsFormatException);
        expect(await note.readAsString(), 'keep');
        expect(await paths.restoreMarker.exists(), isFalse);
        expect(await paths.incoming.exists(), isFalse);
        expect(await paths.backups.list().isEmpty, isTrue);
      },
    );
  }

  test('rejects paths differing only in case', () async {
    final LocalDataStore store = await open();
    final File dump = File(p.join(sandbox.path, 'case.zip'));
    final Archive archive = Archive()
      ..addFile(ArchiveFile.bytes('files/Note.txt', <int>[1]))
      ..addFile(ArchiveFile.bytes('files/note.txt', <int>[2]));
    await dump.writeAsBytes(ZipEncoder().encode(archive));
    await expectLater(
      store.restoreFrom(dump),
      throwsA(isA<StorageException>()),
    );
  });

  test(
    'removes abandoned local snapshots after acquiring storage ownership',
    () async {
      final LocalDataStore store = await open();
      await store.close();
      final Directory abandoned = await paths.root.createTemp(
        DataPaths.snapshotPrefix,
      );
      await File(p.join(abandoned.path, 'unfinished'))
          .writeAsString('temporary');
      final Directory unpublished = await paths.backups.createTemp(
        DataPaths.exportPrefix,
      );
      await open();
      expect(await abandoned.exists(), isFalse);
      expect(await unpublished.exists(), isFalse);
    },
  );
}

Future<void> _rewriteArchive(
  File file,
  void Function(Archive archive) change,
) async {
  final Archive archive = ZipDecoder().decodeBytes(
    await file.readAsBytes(),
    verify: true,
  );
  // Материализация нужна только для маленьких тестовых архивов.
  for (final ArchiveFile entry in archive) {
    entry.content;
  }
  change(archive);
  await file.writeAsBytes(ZipEncoder().encode(archive));
}
