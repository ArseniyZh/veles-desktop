import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:path/path.dart' as p;
import 'package:veles_desktop/data/models/audio_recording.dart';
import 'package:veles_desktop/data/models/recording_file_name.dart';
import 'package:veles_desktop/data/services/storage/app_database.dart';
import 'package:veles_desktop/data/services/storage/local_data_store.dart';

class RecordingsRepository {
  const RecordingsRepository(this.store);
  final LocalDataStore store;
  static const _libraryName = 'recordings';
  static const _manifestName = 'session.json';
  static const _renameManifest = '.rename-session.json';
  static const _renameAudio = '.rename-audio';
  static const _deletingSuffix = '.deleting';

  Directory get working => store.paths.recordingWork;

  Directory _folder(Directory files, String id) {
    if (!AudioRecording.validId(id)) {
      throw const FormatException('Некорректный идентификатор записи.');
    }
    return Directory(p.join(files.path, _libraryName, id));
  }

  Future<AudioRecording> _read(Directory folder) async {
    if (await FileSystemEntity.type(folder.path, followLinks: false) !=
        FileSystemEntityType.directory) {
      throw const FormatException(
        'Каталог записи отсутствует или заменён ссылкой.',
      );
    }
    final File manifest = File(p.join(folder.path, _manifestName));
    if (await FileSystemEntity.type(manifest.path, followLinks: false) !=
        FileSystemEntityType.file) {
      throw const FormatException(
        'Манифест записи отсутствует или заменён ссылкой.',
      );
    }
    final AudioRecording item = AudioRecording.decode(
      await manifest.readAsString(),
    );
    if (item.id != p.basename(folder.path)) {
      throw const FormatException(
        'Идентификатор записи не совпадает с каталогом.',
      );
    }
    return item;
  }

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
    database,
    files,
  ) async {
    final Directory destination = _folder(files, recording.id);
    await destination.parent.create(recursive: true);
    if (!await destination.exists()) {
      final Directory source = Directory(p.join(working.path, recording.id));
      final AudioRecording saved = await _read(source);
      if (saved.status != RecordingStatus.failed &&
          await FileSystemEntity.type(
                p.join(source.path, saved.audioFileName),
                followLinks: false,
              ) !=
              FileSystemEntityType.file) {
        throw const FormatException(
          'Готовый аудиофайл отсутствует. Исходные дорожки сохранены.',
        );
      }
      await source.rename(destination.path);
    }
    await _finishRename(destination);
    // Повторная публикация не должна возвращать прежнее имя после переименования.
    final AudioRecording saved = await _read(destination);
    await database
        .into(database.recordings)
        .insertOnConflictUpdate(_row(saved));
  });

  Future<AudioRecording> rename(AudioRecording recording, String title) =>
      store.withData((database, files) async {
        final Directory folder = _folder(files, recording.id);
        await _finishRename(folder);
        final AudioRecording current = await _read(folder);
        final String name = RecordingFileName.renamed(
          current.audioFileName,
          title,
        );
        if (name == current.audioFileName) {
          await database
              .into(database.recordings)
              .insertOnConflictUpdate(_row(current));
          return current;
        }
        final File source = File(p.join(folder.path, current.audioFileName));
        if (await FileSystemEntity.type(source.path, followLinks: false) !=
            FileSystemEntityType.file) {
          throw const FormatException(
            'У записи нет готового аудиофайла для переименования.',
          );
        }
        final File destination = File(p.join(folder.path, name));
        if (await FileSystemEntity.type(destination.path, followLinks: false) !=
                FileSystemEntityType.notFound &&
            !await FileSystemEntity.identical(source.path, destination.path)) {
          throw const FormatException(
            'Файл с таким именем уже существует в каталоге записи.',
          );
        }
        final AudioRecording updated = current.withFileName(name);
        final File staged = File(p.join(folder.path, _renameManifest));
        final File temporary = File('${staged.path}.tmp');
        await temporary.writeAsString(jsonEncode(updated.toMap()), flush: true);
        await temporary.rename(staged.path);
        await _finishRename(folder);
        await database
            .into(database.recordings)
            .insertOnConflictUpdate(_row(updated));
        return updated;
      });

  Future<void> _finishRename(Directory folder) async {
    final File staged = File(p.join(folder.path, _renameManifest));
    final File temporary = File(p.join(folder.path, _renameAudio));
    if (!await staged.exists()) {
      final File incomplete = File('${staged.path}.tmp');
      if (await incomplete.exists()) await incomplete.delete();
      return;
    }
    final AudioRecording current = await _read(folder);
    if (await FileSystemEntity.type(staged.path, followLinks: false) !=
        FileSystemEntityType.file) {
      throw const FormatException('Сведения о переименовании повреждены.');
    }
    final AudioRecording updated = AudioRecording.decode(
      await staged.readAsString(),
    );
    if (updated.id != current.id) {
      throw const FormatException('Переименование относится к другой записи.');
    }
    final File source = File(p.join(folder.path, current.audioFileName));
    final File destination = File(p.join(folder.path, updated.audioFileName));
    if (await temporary.exists()) {
      if (await FileSystemEntity.type(temporary.path, followLinks: false) !=
              FileSystemEntityType.file ||
          await FileSystemEntity.type(destination.path, followLinks: false) !=
              FileSystemEntityType.notFound) {
        throw const FormatException(
          'Невозможно безопасно завершить переименование. Файлы сохранены.',
        );
      }
      await temporary.rename(destination.path);
    } else if (await source.exists()) {
      if (await FileSystemEntity.type(source.path, followLinks: false) !=
              FileSystemEntityType.file ||
          (await destination.exists() &&
              !await FileSystemEntity.identical(
                source.path,
                destination.path,
              ))) {
        throw const FormatException(
          'Невозможно безопасно переименовать аудиофайл.',
        );
      }
      // Промежуточный путь поддерживает смену только регистра на APFS/HFS+.
      await source.rename(temporary.path);
      await temporary.rename(destination.path);
    } else if (await FileSystemEntity.type(
          destination.path,
          followLinks: false,
        ) !=
        FileSystemEntityType.file) {
      throw const FormatException(
        'Аудиофайл переименования не найден. Манифест сохранён.',
      );
    }
    await staged.rename(p.join(folder.path, _manifestName));
  }

  Future<void> delete(AudioRecording recording) =>
      store.withData((database, files) async {
        final Directory folder = _folder(files, recording.id);
        final Directory staged = Directory(
          p.join(folder.parent.path, '.${recording.id}$_deletingSuffix'),
        );
        if (await folder.exists()) {
          await _read(folder);
          if (await staged.exists()) {
            throw const FormatException(
              'Удаление этой записи уже ожидает завершения.',
            );
          }
          await folder.rename(staged.path);
        }
        await (database.delete(
          database.recordings,
        )..where((table) => table.id.equals(recording.id))).go();
        if (await FileSystemEntity.type(staged.path, followLinks: false) ==
            FileSystemEntityType.directory) {
          await staged.delete(recursive: true);
        }
      });

  Future<void> reconcile() => store.withData((database, files) async {
    final Directory library = Directory(p.join(files.path, _libraryName));
    if (!await library.exists()) return;
    final List<Directory> deleted = [];
    final List<String> deletedIds = [];
    final List<Directory> folders = [];
    await for (final FileSystemEntity entity in library.list(
      followLinks: false,
    )) {
      if (entity is! Directory) continue;
      final String name = p.basename(entity.path);
      if (AudioRecording.validId(name)) {
        folders.add(entity);
      } else if (name.startsWith('.') && name.endsWith(_deletingSuffix)) {
        final String id = name.substring(
          1,
          name.length - _deletingSuffix.length,
        );
        if (AudioRecording.validId(id)) {
          if (await _folder(files, id).exists()) {
            throw const FormatException(
              'Одновременно найдены запись и её незавершённое удаление.',
            );
          }
          deleted.add(entity);
          deletedIds.add(id);
        }
      }
    }
    // Отметка удаления остаётся на диске до удаления строки БД и всех файлов.
    if (deletedIds.isNotEmpty) {
      await (database.delete(
        database.recordings,
      )..where((table) => table.id.isIn(deletedIds))).go();
      for (final Directory folder in deleted) {
        await folder.delete(recursive: true);
      }
    }
    final List<RecordingsCompanion> records = [];
    for (final Directory folder in folders) {
      await _finishRename(folder);
      records.add(_row(await _read(folder)));
    }
    if (records.isNotEmpty) {
      await database.batch(
        (Batch batch) =>
            batch.insertAllOnConflictUpdate(database.recordings, records),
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
    audioFileName: Value(item.audioFileName),
  );

  Future<List<AudioRecording>> list() =>
      store.withData((database, files) async {
        final List<Recording> rows = await (database.select(
          database.recordings,
        )..orderBy([(table) => OrderingTerm.desc(table.createdAt)])).get();
        return rows.map(AudioRecording.fromRow).toList(growable: false);
      });

  String audioPath(AudioRecording item) =>
      p.join(store.paths.files.path, _libraryName, item.id, item.audioFileName);
}
