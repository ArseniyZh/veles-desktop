import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart' as crypto;
import 'package:path/path.dart' as p;
import 'package:veles_desktop/data/models/audio_recording.dart';
import 'package:veles_desktop/data/models/recording_file_name.dart';
import 'package:veles_desktop/data/models/recording_transcript.dart';
import 'package:veles_desktop/data/models/transcript_format.dart';
import 'package:veles_desktop/data/models/transcript_publication.dart';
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

  Future<void> publishImport(AudioRecording recording) =>
      store.withFiles((Directory files) async {
        if (!AudioRecording.validId(recording.id) ||
            recording.origin != RecordingOrigin.imported ||
            recording.status != RecordingStatus.ready) {
          throw const FormatException('Недопустимый результат импорта аудио.');
        }
        final Directory source = Directory(
          p.join(store.paths.audioImport.path, recording.id),
        );
        final AudioRecording prepared = await RecordingFiles.read(source);
        if (prepared.id != recording.id ||
            prepared.audioFileName != recording.audioFileName ||
            prepared.origin != RecordingOrigin.imported ||
            prepared.status != RecordingStatus.ready ||
            prepared.durationMs != recording.durationMs ||
            !prepared.createdAt.isAtSameMomentAs(recording.createdAt) ||
            await FileSystemEntity.type(
                  p.join(source.path, prepared.audioFileName),
                  followLinks: false,
                ) !=
                FileSystemEntityType.file) {
          throw const FormatException(
            'Подготовленный аудиофайл отсутствует или изменён.',
          );
        }
        final Directory destination = _folder(files, recording.id);
        await destination.parent.create(recursive: true);
        if (await FileSystemEntity.type(destination.path, followLinks: false) !=
            FileSystemEntityType.notFound) {
          throw const FormatException(
            'Запись с таким идентификатором уже существует.',
          );
        }
        await source.rename(destination.path);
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
      for (final TranscriptFormat format in TranscriptFormat.values) {
        final FileSystemEntityType textType = await FileSystemEntity.type(
          _textFile(folder, current, format).path,
          followLinks: false,
        );
        if (textType != FileSystemEntityType.notFound &&
            textType != FileSystemEntityType.file) {
          throw const FormatException(
            'Файл расшифровки заменён другим объектом.',
          );
        }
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
    for (final TranscriptFormat format in TranscriptFormat.values) {
      final File oldText = _textFile(folder, current, format);
      final File newText = _textFile(folder, updated, format);
      if (await FileSystemEntity.type(newText.path, followLinks: false) !=
              FileSystemEntityType.notFound &&
          oldText.path != newText.path &&
          (!await oldText.exists() ||
              !await FileSystemEntity.identical(oldText.path, newText.path))) {
        throw const FormatException(
          'Файл расшифровки с таким именем уже существует.',
        );
      }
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

  File _textFile(
    Directory folder,
    AudioRecording item, [
    TranscriptFormat format = TranscriptFormat.speakers,
  ]) => File(p.join(folder.path, format.fileName(item.title)));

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
          if (type != FileSystemEntityType.notFound &&
              type != FileSystemEntityType.file) {
            throw const FormatException(
              'Файл расшифровки заменён другим объектом.',
            );
          } else if (type == FileSystemEntityType.file) {
            final String grouped = result.formattedText;
            final String previous = result.ungroupedFormattedText;
            if (grouped != previous) {
              final File text = _textFile(folder, saved);
              // Обновляем только прежний автоматический экспорт, сохраняя ручные правки.
              if (await _matchesText(text, previous)) {
                await _writeAtomically(text, grouped);
              }
            }
          }
        }
        return result;
      });

  Future<void> saveTranscript(
    RecordingTranscript result, {
    TranscriptFormat format = TranscriptFormat.speakers,
  }) => store.withFiles((Directory files) async {
    final String encoded = result.encode();
    final Directory folder = _folder(files, result.recordingId);
    final AudioRecording item = await RecordingFiles.read(folder);
    if (result.audioSha256 !=
        await _digest(p.join(folder.path, item.audioFileName))) {
      throw const FormatException(
        'Аудиофайл изменился во время распознавания. Повторите попытку.',
      );
    }
    await _finishTranscript(folder, item);
    final File manifest = File(
      p.join(folder.path, RecordingFiles.transcriptManifest),
    );
    final RecordingTranscript? previous = await _previousTranscript(
      manifest,
      item.id,
    );
    if (previous != null && previous.encode() == encoded) {
      if (result.hasSpeech) {
        await _ensureExport(
          _textFile(folder, item, format),
          result.exportText(format),
        );
      }
      return;
    }
    final Set<TranscriptFormat> formats = {format};
    for (final TranscriptFormat candidate in TranscriptFormat.values) {
      final File text = _textFile(folder, item, candidate);
      final FileSystemEntityType type = await FileSystemEntity.type(
        text.path,
        followLinks: false,
      );
      if (type == FileSystemEntityType.notFound) continue;
      if (type != FileSystemEntityType.file) {
        throw const FormatException(
          'Файл расшифровки заменён другим объектом.',
        );
      }
      if (previous == null ||
          !await _isAutomaticExport(text, previous, candidate)) {
        throw const FormatException(
          'Рядом с записью уже существует текстовый файл. Сохраните его отдельно перед новой расшифровкой.',
        );
      }
      formats.add(candidate);
    }
    final File pending = File(
      p.join(folder.path, RecordingFiles.pendingTranscript),
    );
    await _writeAtomically(
      pending,
      TranscriptPublication(result, formats).encode(),
    );
    await _finishTranscript(folder, item);
  });

  Future<String> transcriptPath(
    AudioRecording item, {
    TranscriptFormat format = TranscriptFormat.speakers,
  }) => store.withFiles((Directory files) async {
    final Directory folder = _folder(files, item.id);
    final AudioRecording saved = await RecordingFiles.read(folder);
    await _finishTranscript(folder, saved);
    final File text = _textFile(folder, saved, format);
    final FileSystemEntityType type = await FileSystemEntity.type(
      text.path,
      followLinks: false,
    );
    if (type != FileSystemEntityType.notFound &&
        type != FileSystemEntityType.file) {
      throw const FormatException('Файл расшифровки заменён другим объектом.');
    }
    if (type == FileSystemEntityType.notFound) {
      final RecordingTranscript? result = await _previousTranscript(
        File(p.join(folder.path, RecordingFiles.transcriptManifest)),
        saved.id,
      );
      if (result != null && result.hasSpeech) {
        if (result.audioSha256 !=
            await _digest(p.join(folder.path, saved.audioFileName))) {
          throw const FormatException(
            'Аудиофайл изменился. Получите новую расшифровку.',
          );
        }
        await _ensureExport(text, result.exportText(format));
      }
    }
    return text.path;
  });

  Future<RecordingTranscript?> _previousTranscript(
    File manifest,
    String id,
  ) async {
    if (await FileSystemEntity.type(manifest.path, followLinks: false) ==
        FileSystemEntityType.notFound) {
      return null;
    }
    return RecordingFiles.readTranscript(manifest, id);
  }

  Future<void> _ensureExport(File file, String text) async {
    final FileSystemEntityType type = await FileSystemEntity.type(
      file.path,
      followLinks: false,
    );
    if (type == FileSystemEntityType.notFound) {
      await _writeAtomically(file, text);
    } else if (type != FileSystemEntityType.file) {
      throw const FormatException('Файл расшифровки заменён другим объектом.');
    }
  }

  Future<bool> _matchesText(File file, String text) async {
    final List<int> bytes = utf8.encode(text);
    return await file.length() == bytes.length &&
        await _digest(file.path) == crypto.sha256.convert(bytes).toString();
  }

  Future<bool> _isAutomaticExport(
    File file,
    RecordingTranscript result,
    TranscriptFormat format,
  ) async =>
      await _matchesText(file, result.exportText(format)) ||
      (format == TranscriptFormat.speakers &&
          await _matchesText(file, result.ungroupedFormattedText));

  Future<void> _writeAtomically(File destination, String content) async {
    final File temporary = File(
      p.join(destination.parent.path, '.transcript-write.tmp'),
    );
    for (final File file in [destination, temporary]) {
      final FileSystemEntityType type = await FileSystemEntity.type(
        file.path,
        followLinks: false,
      );
      if (type != FileSystemEntityType.notFound &&
          type != FileSystemEntityType.file) {
        throw const FormatException('Файл результата заменён другим объектом.');
      }
    }
    await temporary.writeAsString(content, flush: true);
    await temporary.rename(destination.path);
  }

  Future<void> _finishTranscript(Directory folder, AudioRecording item) async {
    final File pending = File(
      p.join(folder.path, RecordingFiles.pendingTranscript),
    );
    if (await FileSystemEntity.type(pending.path, followLinks: false) ==
        FileSystemEntityType.notFound) {
      return;
    }
    final TranscriptPublication publication =
        await RecordingFiles.readPublication(pending, item.id);
    final RecordingTranscript result = publication.transcript;
    final File manifest = File(
      p.join(folder.path, RecordingFiles.transcriptManifest),
    );
    final RecordingTranscript? previous = await _previousTranscript(
      manifest,
      item.id,
    );
    for (final TranscriptFormat format in publication.formats) {
      final File text = _textFile(folder, item, format);
      final FileSystemEntityType type = await FileSystemEntity.type(
        text.path,
        followLinks: false,
      );
      if (type == FileSystemEntityType.notFound) continue;
      if (type != FileSystemEntityType.file ||
          (!await _matchesText(text, result.exportText(format)) &&
              (previous == null ||
                  !await _isAutomaticExport(text, previous, format)))) {
        throw const FormatException(
          'Файл расшифровки изменён вручную. Исходные файлы и журнал сохранены.',
        );
      }
    }
    for (final TranscriptFormat format in publication.formats) {
      final File text = _textFile(folder, item, format);
      if (result.hasSpeech) {
        if (!await text.exists() ||
            !await _matchesText(text, result.exportText(format))) {
          await _writeAtomically(text, result.exportText(format));
        }
      } else if (await text.exists()) {
        await text.delete();
      }
    }
    await _writeAtomically(manifest, result.encode());
    await pending.delete();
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
    for (final TranscriptFormat format in TranscriptFormat.values) {
      final File source = _textFile(folder, current, format);
      final File target = _textFile(folder, updated, format);
      if (source.path == target.path) continue;
      final File temporary = File(
        p.join(folder.path, format.renameTemporaryName),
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
}
