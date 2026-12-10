import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart' as sqlite;
import 'package:veles_desktop/data/models/audio_recording.dart';
import 'package:veles_desktop/data/repositories/recordings_repository.dart';
import 'package:veles_desktop/data/services/storage/app_database.dart';
import 'package:veles_desktop/data/services/storage/data_paths.dart';
import 'package:veles_desktop/data/services/storage/local_data_store.dart';

void main() {
  late Directory sandbox;
  late DataPaths paths;
  late LocalDataStore store;
  late RecordingsRepository repository;
  const String id = 'a2222222-2222-4222-8222-222222222222';
  final Map<String, Object?> manifest = {
    'id': id,
    'createdAt': '2026-12-10T09:00:00Z',
    'durationMs': 2000,
    'status': 'ready',
    'microphoneName': 'Test microphone',
  };

  Future<void> prepare() async {
    final Directory folder = Directory(p.join(repository.working.path, id));
    await folder.create(recursive: true);
    await File(p.join(folder.path, 'session.json'))
        .writeAsString(jsonEncode(manifest));
    await File(p.join(folder.path, 'recording.m4a')).writeAsBytes([1, 2, 3]);
    await File(p.join(folder.path, 'system.caf')).writeAsBytes([4, 5]);
    await File(p.join(folder.path, 'microphone.caf')).writeAsBytes([6, 7]);
  }

  setUp(() async {
    sandbox = await Directory.systemTemp.createTemp('veles-recording-test-');
    paths = DataPaths(Directory(p.join(sandbox.path, 'profile')));
    store = await LocalDataStore.open(paths: paths, appVersion: 'test');
    repository = RecordingsRepository(store);
  });
  tearDown(() async {
    await store.close();
    await sandbox.delete(recursive: true);
  });

  test('publishes atomically, is idempotent and survives restart', () async {
    await prepare();
    final AudioRecording item = AudioRecording.fromMap(manifest);
    await repository.publish(item);
    await repository.publish(item);
    expect(await repository.pending(), isEmpty);
    await store.close();
    store = await LocalDataStore.open(paths: paths, appVersion: 'updated');
    repository = RecordingsRepository(store);
    final List<AudioRecording> saved = await repository.list();
    expect(saved.single.id, id);
    expect(saved.single.microphoneName, 'Test microphone');
    expect(await File(repository.audioPath(saved.single)).readAsBytes(), [
      1,
      2,
      3,
    ]);
  });

  test(
    'recovers publication interrupted between rename and database insert',
    () async {
      await prepare();
      final Directory library = Directory(
        p.join(paths.files.path, 'recordings'),
      );
      await library.create();
      await Directory(p.join(repository.working.path, id))
          .rename(p.join(library.path, id));
      expect(await repository.list(), isEmpty);
      await repository.reconcile();
      expect((await repository.list()).single.id, id);
    },
  );

  test(
    'rejects ready metadata without mixed audio and retains sources',
    () async {
      await prepare();
      await File(p.join(repository.working.path, id, 'recording.m4a')).delete();
      await expectLater(
        repository.publish(AudioRecording.fromMap(manifest)),
        throwsFormatException,
      );
      expect(await repository.pending(), [id]);
      expect(await repository.list(), isEmpty);
    },
  );

  test(
    'backup excludes active sessions and restores all completed audio files',
    () async {
      await prepare();
      final File active = File(p.join(repository.working.path, 'active.caf'));
      await active.writeAsString('not a complete session');
      await repository.publish(AudioRecording.fromMap(manifest));
      final File backup = File(p.join(sandbox.path, 'export.zip'));
      await store.exportTo(backup);
      final Archive archive = ZipDecoder().decodeBytes(
        await backup.readAsBytes(),
      );
      expect(
        archive.files.any(
          (ArchiveFile file) => file.name.contains('recording-work'),
        ),
        isFalse,
      );
      expect(
        archive.files.where(
          (ArchiveFile file) => file.name.endsWith('microphone.caf'),
        ),
        hasLength(1),
      );
      await store.restoreFrom(backup);
      expect((await repository.list()).single.id, id);
      expect(await active.readAsString(), 'not a complete session');
    },
  );

  test('migrates the released empty v1 database and creates a pre-migration backup', () async {
    await store.close();
    await paths.data.delete(recursive: true);
    await paths.prepareData();
    final sqlite.Database old = sqlite.sqlite3.open(paths.database.path);
    old.execute('PRAGMA application_id = ${AppDatabase.applicationId}');
    old.execute('PRAGMA user_version = 1');
    old.close();
    store = await LocalDataStore.open(paths: paths, appVersion: 'upgraded');
    repository = RecordingsRepository(store);
    expect(await repository.list(), isEmpty);
    expect(await paths.backups.list().length, 1);
    await store.withData((AppDatabase database, Directory files) async {
      expect(
        (await database.customSelect('PRAGMA user_version').getSingle())
            .read<int>('user_version'),
        2,
      );
    });
  });

  test('rejects invalid identifiers and incomplete transport data', () {
    expect(
      () => AudioRecording.fromMap({...manifest, 'id': '../outside'}),
      throwsFormatException,
    );
    expect(
      () => AudioRecording.fromMap({...manifest, 'durationMs': -1}),
      throwsFormatException,
    );
    expect(
      () => AudioRecording.fromMap({...manifest, 'status': 'recording'}),
      throwsFormatException,
    );
  });
}
