import 'dart:io';

import 'package:drift/drift.dart';
import 'package:path/path.dart' as p;
import 'package:veles_desktop/data/models/audio_recording.dart';
import 'package:veles_desktop/data/services/storage/app_database.dart';
import 'package:veles_desktop/data/services/storage/local_data_store.dart';

class RecordingsRepository {
  const RecordingsRepository(this.store);
  final LocalDataStore store;
  static const _libraryName = 'recordings';
  static const _manifestName = 'session.json';
  static const _audioName = 'recording.m4a';

  Directory get working => store.paths.recordingWork;

  Future<List<String>> pending() async {
    await working.create(recursive: true);
    final List<String> identifiers = [];
    await for (final FileSystemEntity entity in working.list(
      followLinks: false,
    )) {
      final String id = p.basename(entity.path);
      if (entity is Directory && AudioRecording.validId(id)) {
        identifiers.add(id);
      }
    }
    return identifiers;
  }

  Future<void> publish(AudioRecording recording) => store.withData((
    AppDatabase database,
    Directory files,
  ) async {
    final Directory library = Directory(p.join(files.path, _libraryName));
    await library.create(recursive: true);
    final Directory destination = Directory(p.join(library.path, recording.id));
    final Directory source = Directory(p.join(working.path, recording.id));
    if (!await destination.exists()) {
      final AudioRecording saved = AudioRecording.decode(
        await File(p.join(source.path, _manifestName)).readAsString(),
      );
      if (saved.id != recording.id) {
        throw const FormatException('Идентификатор записи не совпадает.');
      }
      if (recording.status != RecordingStatus.failed &&
          !await File(p.join(source.path, _audioName)).exists()) {
        throw const FormatException(
          'Готовый аудиофайл отсутствует. Исходные дорожки сохранены.',
        );
      }
      await source.rename(destination.path);
    }
    await database
        .into(database.recordings)
        .insertOnConflictUpdate(_row(recording));
  });

  Future<void> reconcile() =>
      store.withData((AppDatabase database, Directory files) async {
        final Directory library = Directory(p.join(files.path, _libraryName));
        if (!await library.exists()) {
          return;
        }
        final query = database.selectOnly(database.recordings)
          ..addColumns([database.recordings.id]);
        final Set<String> indexed = (await query.get())
            .map((TypedResult row) => row.read(database.recordings.id)!)
            .toSet();
        final List<RecordingsCompanion> missing = [];
        await for (final FileSystemEntity entity in library.list(
          followLinks: false,
        )) {
          final String id = p.basename(entity.path);
          if (entity is! Directory ||
              !AudioRecording.validId(id) ||
              indexed.contains(id)) {
            continue;
          }
          final AudioRecording recording = AudioRecording.decode(
            await File(p.join(entity.path, _manifestName)).readAsString(),
          );
          if (recording.id != id) {
            throw const FormatException('Каталог записи повреждён.');
          }
          missing.add(_row(recording));
        }
        if (missing.isNotEmpty) {
          await database.batch(
            (Batch batch) => batch.insertAll(database.recordings, missing),
          );
        }
      });

  RecordingsCompanion _row(AudioRecording item) => RecordingsCompanion.insert(
    id: item.id,
    createdAt: item.createdAt,
    durationMs: item.durationMs,
    status: item.status.name,
    microphoneName: item.microphoneName,
    warning: Value(item.warning),
  );

  Future<List<AudioRecording>> list() =>
      store.withData((AppDatabase database, Directory files) async {
        final List<Recording> rows = await (database.select(
          database.recordings,
        )..orderBy([(table) => OrderingTerm.desc(table.createdAt)])).get();
        return rows.map(AudioRecording.fromRow).toList(growable: false);
      });

  String audioPath(AudioRecording item) =>
      p.join(store.paths.files.path, _libraryName, item.id, _audioName);
}
