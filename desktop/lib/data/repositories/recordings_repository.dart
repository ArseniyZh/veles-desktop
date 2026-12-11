import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart' as crypto;
import 'package:drift/drift.dart';
import 'package:path/path.dart' as p;
import 'package:veles_desktop/data/models/audio_recording.dart';
import 'package:veles_desktop/data/models/recording_file_name.dart';
import 'package:veles_desktop/data/models/recording_transcript.dart';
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
  static const _transcriptManifest = '.transcript.json';
  static const _pendingTranscript = '.transcript-pending.json';
  static const _temporaryTranscript = '.rename-transcript';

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

  Future<AudioRecording> rename(
    AudioRecording recording,
    String title,
  ) => store.withData((database, files) async {
    final Directory folder = _folder(files, recording.id);
    await _finishRename(folder);
    final AudioRecording current = await _read(folder);
    await _finishTranscript(folder, current);
    final File transcriptManifest = File(
      p.join(folder.path, _transcriptManifest),
    );
    final FileSystemEntityType transcriptType = await FileSystemEntity.type(
      transcriptManifest.path,
      followLinks: false,
    );
    if (transcriptType != FileSystemEntityType.notFound) {
      await _readTranscript(transcriptManifest, current.id);
      final FileSystemEntityType textType = await FileSystemEntity.type(
        _textFile(folder, current).path,
        followLinks: false,
      );
      if (textType != FileSystemEntityType.notFound &&
          textType != FileSystemEntityType.file) {
        throw const FormatException(
          'Файл расшифровки отсутствует или заменён другим объектом.',
        );
      }
    }
    final String name = RecordingFileName.renamed(current.audioFileName, title);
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
    final File oldText = _textFile(folder, current);
    final File newText = _textFile(folder, updated);
    if (await newText.exists() &&
        oldText.path != newText.path &&
        (!await oldText.exists() ||
            !await FileSystemEntity.identical(oldText.path, newText.path))) {
      throw const FormatException(
        'Файл расшифровки с таким именем уже существует.',
      );
    }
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
    await _finishTranscript(folder, current);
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
    await _renameTranscript(folder, current, updated);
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
      final AudioRecording item = await _read(folder);
      await _finishTranscript(folder, item);
      records.add(_row(item));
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

  File _textFile(Directory folder, AudioRecording item) =>
      File(p.join(folder.path, '${item.title}.txt'));

  Future<({String path, String sha256})> transcriptionSource(
    AudioRecording item,
  ) => store.withData((database, files) async {
    final Directory folder = _folder(files, item.id);
    final AudioRecording saved = await _read(folder);
    final String path = p.join(folder.path, saved.audioFileName);
    return (path: path, sha256: await _digest(path));
  });

  static Future<String> _digest(String path) => Isolate.run(() async {
    if (await FileSystemEntity.type(path, followLinks: false) !=
        FileSystemEntityType.file) {
      throw const FormatException(
        'Файл записи отсутствует или заменён другим объектом.',
      );
    }
    return (await crypto.sha256.bind(File(path).openRead()).first).toString();
  });

  Future<RecordingTranscript?> transcript(AudioRecording item) =>
      store.withData((database, files) async {
        final Directory folder = _folder(files, item.id);
        final AudioRecording saved = await _read(folder);
        await _finishTranscript(folder, saved);
        final File manifest = File(p.join(folder.path, _transcriptManifest));
        if (!await manifest.exists()) return null;
        final RecordingTranscript result = await _readTranscript(
          manifest,
          item.id,
        );
        if (result.audioSha256 !=
            await _digest(p.join(folder.path, saved.audioFileName))) {
          return null;
        }
        if (result.hasSpeech) {
          final FileSystemEntityType type = await FileSystemEntity.type(
            _textFile(folder, saved).path,
            followLinks: false,
          );
          if (type == FileSystemEntityType.notFound) {
            await _writeText(folder, saved, result.formattedText);
          } else if (type != FileSystemEntityType.file) {
            throw const FormatException(
              'Файл расшифровки заменён другим объектом.',
            );
          } else {
            final String grouped = result.formattedText;
            final String previous = result.ungroupedFormattedText;
            if (grouped != previous) {
              final List<int> previousBytes = utf8.encode(previous);
              final File text = _textFile(folder, saved);
              // Обновляем только точный прежний экспорт, сохраняя пользовательские правки.
              if (await text.length() == previousBytes.length &&
                  await _digest(text.path) ==
                      crypto.sha256.convert(previousBytes).toString()) {
                await _writeText(folder, saved, grouped);
              }
            }
          }
        }
        return result;
      });

  Future<void> saveTranscript(RecordingTranscript result) => store.withData((
    database,
    files,
  ) async {
    final String encoded = result.encode();
    final Directory folder = _folder(files, result.recordingId);
    final AudioRecording item = await _read(folder);
    if (result.audioSha256 !=
        await _digest(p.join(folder.path, item.audioFileName))) {
      throw const FormatException(
        'Аудиофайл изменился во время распознавания. Повторите попытку.',
      );
    }
    final File manifest = File(p.join(folder.path, _transcriptManifest));
    final FileSystemEntityType manifestType = await FileSystemEntity.type(
      manifest.path,
      followLinks: false,
    );
    if (manifestType != FileSystemEntityType.notFound) {
      await _readTranscript(manifest, item.id);
    }
    final FileSystemEntityType textType = await FileSystemEntity.type(
      _textFile(folder, item).path,
      followLinks: false,
    );
    if (textType != FileSystemEntityType.notFound &&
        textType != FileSystemEntityType.file) {
      throw const FormatException('Файл расшифровки заменён другим объектом.');
    }
    if (textType != FileSystemEntityType.notFound &&
        manifestType == FileSystemEntityType.notFound) {
      throw const FormatException(
        'Рядом с записью уже существует текстовый файл. Переименуйте его перед сохранением расшифровки.',
      );
    }
    final File pending = File(p.join(folder.path, _pendingTranscript));
    final File temporary = File('${pending.path}.tmp');
    await temporary.writeAsString(encoded, flush: true);
    await temporary.rename(pending.path);
    await _finishTranscript(folder, item);
  });

  Future<String> transcriptPath(AudioRecording item) =>
      store.withData((database, files) async {
        final Directory folder = _folder(files, item.id);
        return _textFile(folder, await _read(folder)).path;
      });

  Future<RecordingTranscript> _readTranscript(File manifest, String id) async {
    if (await FileSystemEntity.type(manifest.path, followLinks: false) !=
            FileSystemEntityType.file ||
        await manifest.length() > RecordingTranscript.maximumBytes) {
      throw const FormatException('Недопустимый файл сведений о расшифровке.');
    }
    final RecordingTranscript result = RecordingTranscript.decode(
      await manifest.readAsString(),
    );
    if (result.recordingId != id) {
      throw const FormatException('Расшифровка относится к другой записи.');
    }
    return result;
  }

  Future<void> _writeText(
    Directory folder,
    AudioRecording item,
    String text,
  ) async {
    final File destination = _textFile(folder, item);
    final FileSystemEntityType type = await FileSystemEntity.type(
      destination.path,
      followLinks: false,
    );
    if (type != FileSystemEntityType.notFound &&
        type != FileSystemEntityType.file) {
      throw const FormatException('Файл расшифровки заменён другим объектом.');
    }
    final File temporary = File(p.join(folder.path, '.transcript-text.tmp'));
    await temporary.writeAsString(
      text.trim().isEmpty ? '' : '${text.trim()}\n',
      flush: true,
    );
    await temporary.rename(destination.path);
  }

  Future<void> _finishTranscript(Directory folder, AudioRecording item) async {
    final File pending = File(p.join(folder.path, _pendingTranscript));
    if (!await pending.exists()) return;
    final RecordingTranscript result = await _readTranscript(pending, item.id);
    if (result.hasSpeech) {
      await _writeText(folder, item, result.formattedText);
    } else {
      final File text = _textFile(folder, item);
      final FileSystemEntityType type = await FileSystemEntity.type(
        text.path,
        followLinks: false,
      );
      if (type == FileSystemEntityType.file) {
        await text.delete();
      } else if (type != FileSystemEntityType.notFound) {
        throw const FormatException(
          'Файл расшифровки заменён другим объектом.',
        );
      }
    }
    await pending.rename(p.join(folder.path, _transcriptManifest));
  }

  Future<void> _renameTranscript(
    Directory folder,
    AudioRecording current,
    AudioRecording updated,
  ) async {
    final File manifest = File(p.join(folder.path, _transcriptManifest));
    if (!await manifest.exists()) return;
    await _readTranscript(manifest, current.id);
    final File source = _textFile(folder, current);
    final File target = _textFile(folder, updated);
    if (source.path == target.path) return;
    final File temporary = File(p.join(folder.path, _temporaryTranscript));
    if (await temporary.exists()) {
      if (await FileSystemEntity.type(temporary.path, followLinks: false) !=
              FileSystemEntityType.file ||
          await FileSystemEntity.type(target.path, followLinks: false) !=
              FileSystemEntityType.notFound) {
        throw const FormatException(
          'Невозможно безопасно завершить переименование расшифровки.',
        );
      }
      await temporary.rename(target.path);
    } else if (await source.exists()) {
      if (await FileSystemEntity.type(source.path, followLinks: false) !=
              FileSystemEntityType.file ||
          (await target.exists() &&
              !await FileSystemEntity.identical(source.path, target.path))) {
        throw const FormatException(
          'Невозможно безопасно переименовать расшифровку.',
        );
      }
      await source.rename(temporary.path);
      await temporary.rename(target.path);
    }
  }
}
