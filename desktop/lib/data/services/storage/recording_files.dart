import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart' as crypto;
import 'package:path/path.dart' as p;
import 'package:veles_desktop/data/models/audio_recording.dart';
import 'package:veles_desktop/data/models/recording_transcript.dart';
import 'package:veles_desktop/data/models/transcript_format.dart';
import 'package:veles_desktop/data/models/transcript_publication.dart';

/// Общий файловый контракт библиотеки и проверяемых резервных копий.
abstract final class RecordingFiles {
  static const libraryName = 'recordings';
  static const manifestName = 'session.json';
  static const renameManifest = '.rename-session.json';
  static const renameAudio = '.rename-audio';
  static const deletingSuffix = '.deleting';
  static const transcriptManifest = '.transcript.json';
  static const pendingTranscript = '.transcript-pending.json';
  static const maximumSessionBytes = 64 * 1024;

  static Future<String> digest(String path) => Isolate.run(() async {
    if (await FileSystemEntity.type(path, followLinks: false) !=
        FileSystemEntityType.file) {
      throw const FormatException(
        'Файл записи отсутствует или заменён другим объектом.',
      );
    }
    return (await crypto.sha256.bind(File(path).openRead()).first).toString();
  });

  static Future<bool> isPendingDeletion(FileSystemEntity entity) async {
    final String name = p.basename(entity.path);
    if (name.length <= deletingSuffix.length + 1 ||
        !name.startsWith('.') ||
        !name.endsWith(deletingSuffix)) {
      return false;
    }
    final String id = name.substring(1, name.length - deletingSuffix.length);
    if (!AudioRecording.validId(id)) return false;
    if (entity is! Directory) {
      throw const FormatException(
        'Каталог незавершённого удаления заменён другим объектом.',
      );
    }
    if (await FileSystemEntity.type(
          p.join(entity.parent.path, id),
          followLinks: false,
        ) !=
        FileSystemEntityType.notFound) {
      throw const FormatException(
        'Одновременно найдены запись и её незавершённое удаление.',
      );
    }
    return true;
  }

  /// Одинаковые ограничения действуют перед восстановлением и перед заменой данных архивом.
  static Future<void> validateRename(
    File source,
    File target,
    File temporary,
  ) async {
    final FileSystemEntityType sourceType = await FileSystemEntity.type(
      source.path,
      followLinks: false,
    );
    final FileSystemEntityType targetType = await FileSystemEntity.type(
      target.path,
      followLinks: false,
    );
    final FileSystemEntityType temporaryType = await FileSystemEntity.type(
      temporary.path,
      followLinks: false,
    );
    for (final FileSystemEntityType type in [
      sourceType,
      targetType,
      temporaryType,
    ]) {
      if (type != FileSystemEntityType.file &&
          type != FileSystemEntityType.notFound) {
        throw const FormatException(
          'Файл переименования заменён другим объектом.',
        );
      }
    }
    if (temporaryType == FileSystemEntityType.file) {
      if (sourceType != FileSystemEntityType.notFound ||
          targetType != FileSystemEntityType.notFound) {
        throw const FormatException(
          'Промежуточный файл конфликтует с исходным или конечным. Файлы сохранены.',
        );
      }
    } else if (sourceType == FileSystemEntityType.file &&
        targetType == FileSystemEntityType.file &&
        !await FileSystemEntity.identical(source.path, target.path)) {
      throw const FormatException(
        'Файл назначения уже существует. Файлы сохранены.',
      );
    }
  }

  static Future<AudioRecording> read(Directory folder) async {
    if (await FileSystemEntity.type(folder.path, followLinks: false) !=
        FileSystemEntityType.directory) {
      throw const FormatException(
        'Каталог записи отсутствует или заменён ссылкой.',
      );
    }
    return readSession(
      File(p.join(folder.path, manifestName)),
      p.basename(folder.path),
    );
  }

  static Future<AudioRecording> readSession(File manifest, String id) async {
    if (await FileSystemEntity.type(manifest.path, followLinks: false) !=
            FileSystemEntityType.file ||
        await manifest.length() > maximumSessionBytes) {
      throw const FormatException('Недопустимый файл сведений о записи.');
    }
    final AudioRecording item = AudioRecording.decode(
      await manifest.readAsString(),
    );
    if (item.id != id) {
      throw const FormatException(
        'Идентификатор записи не совпадает с каталогом.',
      );
    }
    return item;
  }

  static Future<RecordingTranscript> readTranscript(
    File manifest,
    String id,
  ) async {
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

  static Future<TranscriptPublication> readPublication(
    File manifest,
    String id,
  ) async {
    if (await FileSystemEntity.type(manifest.path, followLinks: false) !=
            FileSystemEntityType.file ||
        await manifest.length() > TranscriptPublication.maximumBytes) {
      throw const FormatException('Недопустимый журнал расшифровки.');
    }
    final TranscriptPublication result = TranscriptPublication.decode(
      await manifest.readAsString(),
    );
    if (result.transcript.recordingId != id) {
      throw const FormatException('Журнал относится к другой записи.');
    }
    return result;
  }

  /// Проверка снимка не завершает журналы и не изменяет сохраняемые файлы.
  static Future<void> validate(Directory files) async {
    final Directory library = Directory(p.join(files.path, libraryName));
    final FileSystemEntityType type = await FileSystemEntity.type(
      library.path,
      followLinks: false,
    );
    if (type == FileSystemEntityType.notFound) return;
    if (type != FileSystemEntityType.directory) {
      throw const FormatException(
        'Вместо библиотеки записей найден другой объект.',
      );
    }
    await for (final FileSystemEntity entity in library.list(
      followLinks: false,
    )) {
      final String id = p.basename(entity.path);
      if (!AudioRecording.validId(id)) {
        await isPendingDeletion(entity);
        continue;
      }
      final Directory folder = Directory(entity.path);
      final AudioRecording item = await read(folder);
      final File rename = File(p.join(folder.path, renameManifest));
      final FileSystemEntityType renameType = await FileSystemEntity.type(
        rename.path,
        followLinks: false,
      );
      final List<String> audioNames = [item.audioFileName];
      AudioRecording? updated;
      if (renameType != FileSystemEntityType.notFound) {
        updated = await readSession(rename, id);
        await validateRename(
          File(p.join(folder.path, item.audioFileName)),
          File(p.join(folder.path, updated.audioFileName)),
          File(p.join(folder.path, renameAudio)),
        );
        audioNames.add(updated.audioFileName);
        audioNames.add(renameAudio);
      }
      bool hasAudio = false;
      for (final String name in audioNames) {
        if (await FileSystemEntity.type(
              p.join(folder.path, name),
              followLinks: false,
            ) ==
            FileSystemEntityType.file) {
          hasAudio = true;
        }
      }
      if (!hasAudio &&
          (updated != null || item.status != RecordingStatus.failed)) {
        throw const FormatException('Готовый аудиофайл записи отсутствует.');
      }
      for (final String name in [transcriptManifest, pendingTranscript]) {
        final File manifest = File(p.join(folder.path, name));
        if (await FileSystemEntity.type(manifest.path, followLinks: false) !=
            FileSystemEntityType.notFound) {
          if (name == pendingTranscript) {
            await readPublication(manifest, id);
          } else {
            await readTranscript(manifest, id);
          }
          if (name == transcriptManifest &&
              updated != null &&
              item.title != updated.title) {
            for (final TranscriptFormat format in TranscriptFormat.values) {
              await validateRename(
                File(p.join(folder.path, format.fileName(item.title))),
                File(p.join(folder.path, format.fileName(updated.title))),
                File(p.join(folder.path, format.renameTemporaryName)),
              );
            }
          }
        }
      }
    }
  }
}
