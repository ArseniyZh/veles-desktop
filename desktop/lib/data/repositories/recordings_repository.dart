import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart' as crypto;
import 'package:path/path.dart' as p;
import 'package:veles_desktop/data/models/audio_recording.dart';
import 'package:veles_desktop/data/models/recording_file_name.dart';
import 'package:veles_desktop/data/models/recording_transcript.dart';
import 'package:veles_desktop/data/services/storage/recording_files.dart';
import 'package:veles_desktop/data/services/storage/local_data_store.dart';

class RecordingsRepository {
  const RecordingsRepository(this.store);
  final LocalDataStore store;

  Directory get working => store.paths.recordingWork;

  Directory _folder(Directory files, String id) {
    if (!AudioRecording.validId(id)) {
      throw const FormatException('Некорректный идентификатор записи.');
    }
    return Directory(p.join(files.path, RecordingFiles.libraryName, id));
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

  Future<void> publish(AudioRecording recording) => store.withFiles((
    Directory files,
  ) async {
    final Directory destination = _folder(files, recording.id);
    await destination.parent.create(recursive: true);
    if (!await destination.exists()) {
      final Directory source = Directory(p.join(working.path, recording.id));
      final AudioRecording saved = await RecordingFiles.read(source);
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
    await RecordingFiles.read(destination);
  });

  Future<AudioRecording> rename(
    AudioRecording recording,
    String title,
  ) => store.withFiles((Directory files) async {
    final Directory folder = _folder(files, recording.id);
    await _finishRename(folder);
    final AudioRecording current = await RecordingFiles.read(folder);
    await _finishTranscript(folder, current);
    final File transcriptManifest = File(
      p.join(folder.path, RecordingFiles.transcriptManifest),
    );
    final FileSystemEntityType transcriptType = await FileSystemEntity.type(
      transcriptManifest.path,
      followLinks: false,
    );
    if (transcriptType != FileSystemEntityType.notFound) {
      await RecordingFiles.readTranscript(transcriptManifest, current.id);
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
    final File staged = File(
      p.join(folder.path, RecordingFiles.renameManifest),
    );
    final File temporary = File('${staged.path}.tmp');
    await temporary.writeAsString(jsonEncode(updated.toMap()), flush: true);
    await temporary.rename(staged.path);
    await _finishRename(folder);
    return updated;
  });

  Future<void> _finishRename(Directory folder) async {
    final File staged = File(
      p.join(folder.path, RecordingFiles.renameManifest),
    );
    final File temporary = File(
      p.join(folder.path, RecordingFiles.renameAudio),
    );
    if (!await staged.exists()) {
      final File incomplete = File('${staged.path}.tmp');
      if (await incomplete.exists()) await incomplete.delete();
      return;
    }
    final AudioRecording current = await RecordingFiles.read(folder);
    await _finishTranscript(folder, current);
    final AudioRecording updated = await RecordingFiles.readSession(
      staged,
      current.id,
    );
    final File source = File(p.join(folder.path, current.audioFileName));
    final File destination = File(p.join(folder.path, updated.audioFileName));
    await RecordingFiles.validateRename(source, destination, temporary);
    if (await temporary.exists()) {
      await temporary.rename(destination.path);
    } else if (await source.exists()) {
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
    await staged.rename(p.join(folder.path, RecordingFiles.manifestName));
  }

  Future<void> delete(AudioRecording recording) =>
      store.withFiles((Directory files) async {
        final Directory folder = _folder(files, recording.id);
        final Directory staged = Directory(
          p.join(
            folder.parent.path,
            '.${recording.id}${RecordingFiles.deletingSuffix}',
          ),
        );
        if (await folder.exists()) {
          await RecordingFiles.read(folder);
          if (await staged.exists()) {
            throw const FormatException(
              'Удаление этой записи уже ожидает завершения.',
            );
          }
          await folder.rename(staged.path);
        }
        if (await FileSystemEntity.type(staged.path, followLinks: false) ==
            FileSystemEntityType.directory) {
          await staged.delete(recursive: true);
        }
      });

  Future<List<AudioRecording>> list() => store.withFiles(_scan);

  Future<List<AudioRecording>> _scan(Directory files) async {
    final Directory library = Directory(
      p.join(files.path, RecordingFiles.libraryName),
    );
    final FileSystemEntityType type = await FileSystemEntity.type(
      library.path,
      followLinks: false,
    );
    if (type == FileSystemEntityType.notFound) return [];
    if (type != FileSystemEntityType.directory) {
      throw const FormatException(
        'Вместо библиотеки записей найден другой объект.',
      );
    }
    final List<Directory> deleted = [];
    final List<Directory> folders = [];
    await for (final FileSystemEntity entity in library.list(
      followLinks: false,
    )) {
      final String name = p.basename(entity.path);
      if (AudioRecording.validId(name)) {
        if (entity is! Directory) {
          throw const FormatException(
            'Каталог записи заменён другим объектом.',
          );
        }
        folders.add(entity);
      } else if (await RecordingFiles.isPendingDeletion(entity)) {
        deleted.add(Directory(entity.path));
      }
    }
    for (final Directory folder in deleted) {
      await folder.delete(recursive: true);
    }
    final List<AudioRecording> records = [];
    for (final Directory folder in folders) {
      await _finishRename(folder);
      final AudioRecording item = await RecordingFiles.read(folder);
      await _finishTranscript(folder, item);
      records.add(item);
    }
    records.sort((AudioRecording a, AudioRecording b) {
      final int byDate = b.createdAt.compareTo(a.createdAt);
      return byDate == 0 ? a.id.compareTo(b.id) : byDate;
    });
    return records;
  }

  String audioPath(AudioRecording item) => p.join(
    store.paths.files.path,
    RecordingFiles.libraryName,
    item.id,
    item.audioFileName,
  );

  File _textFile(Directory folder, AudioRecording item) =>
      File(p.join(folder.path, '${item.title}.txt'));

  Future<({String path, String sha256})> transcriptionSource(
    AudioRecording item,
  ) => store.withFiles((Directory files) async {
    final Directory folder = _folder(files, item.id);
    final AudioRecording saved = await RecordingFiles.read(folder);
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
      store.withFiles((Directory files) async {
        final Directory folder = _folder(files, item.id);
        final AudioRecording saved = await RecordingFiles.read(folder);
        await _finishTranscript(folder, saved);
        final File manifest = File(
          p.join(folder.path, RecordingFiles.transcriptManifest),
        );
        if (!await manifest.exists()) return null;
        final RecordingTranscript result = await RecordingFiles.readTranscript(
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

  Future<void> saveTranscript(RecordingTranscript result) => store.withFiles((
    Directory files,
  ) async {
    final String encoded = result.encode();
    final Directory folder = _folder(files, result.recordingId);
    final AudioRecording item = await RecordingFiles.read(folder);
    if (result.audioSha256 !=
        await _digest(p.join(folder.path, item.audioFileName))) {
      throw const FormatException(
        'Аудиофайл изменился во время распознавания. Повторите попытку.',
      );
    }
    final File manifest = File(
      p.join(folder.path, RecordingFiles.transcriptManifest),
    );
    final FileSystemEntityType manifestType = await FileSystemEntity.type(
      manifest.path,
      followLinks: false,
    );
    if (manifestType != FileSystemEntityType.notFound) {
      await RecordingFiles.readTranscript(manifest, item.id);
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
    final File pending = File(
      p.join(folder.path, RecordingFiles.pendingTranscript),
    );
    final File temporary = File('${pending.path}.tmp');
    await temporary.writeAsString(encoded, flush: true);
    await temporary.rename(pending.path);
    await _finishTranscript(folder, item);
  });

  Future<String> transcriptPath(AudioRecording item) =>
      store.withFiles((Directory files) async {
        final Directory folder = _folder(files, item.id);
        return _textFile(folder, await RecordingFiles.read(folder)).path;
      });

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
    final File pending = File(
      p.join(folder.path, RecordingFiles.pendingTranscript),
    );
    if (!await pending.exists()) return;
    final RecordingTranscript result = await RecordingFiles.readTranscript(
      pending,
      item.id,
    );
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
    await pending.rename(
      p.join(folder.path, RecordingFiles.transcriptManifest),
    );
  }

  Future<void> _renameTranscript(
    Directory folder,
    AudioRecording current,
    AudioRecording updated,
  ) async {
    final File manifest = File(
      p.join(folder.path, RecordingFiles.transcriptManifest),
    );
    if (!await manifest.exists()) return;
    await RecordingFiles.readTranscript(manifest, current.id);
    final File source = _textFile(folder, current);
    final File target = _textFile(folder, updated);
    if (source.path == target.path) return;
    final File temporary = File(
      p.join(folder.path, RecordingFiles.renameTranscript),
    );
    await RecordingFiles.validateRename(source, target, temporary);
    if (await temporary.exists()) {
      await temporary.rename(target.path);
    } else if (await source.exists()) {
      await source.rename(temporary.path);
      await temporary.rename(target.path);
    }
  }
}
