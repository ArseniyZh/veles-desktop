import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;
import 'package:path/path.dart' as p;
import 'package:veles_desktop/data/models/audio_recording.dart';
import 'package:veles_desktop/data/models/recording_transcript.dart';
import 'package:veles_desktop/data/models/transcript_format.dart';
import 'package:veles_desktop/data/models/transcript_publication.dart';
import 'package:veles_desktop/data/services/storage/recording_files.dart';

/// Файловые транзакции расшифровки одной записи. Вызываются только
/// из очереди LocalDataStore; журнал сохраняет восстановление после сбоя.
class TranscriptFiles {
  const TranscriptFiles(this.folder);
  final Directory folder;

  File textFile(
    AudioRecording item, [
    TranscriptFormat format = TranscriptFormat.speakers,
  ]) => File(p.join(folder.path, format.fileName(item.title)));

  Future<RecordingTranscript?> read() async {
    final AudioRecording saved = await RecordingFiles.read(folder);
    await finish(saved);
    final File manifest = File(
      p.join(folder.path, RecordingFiles.transcriptManifest),
    );
    if (!await manifest.exists()) return null;
    final RecordingTranscript result = await RecordingFiles.readTranscript(
      manifest,
      saved.id,
    );
    if (result.audioSha256 !=
        await RecordingFiles.digest(p.join(folder.path, saved.audioFileName))) {
      return null;
    }
    if (result.hasSpeech) {
      final FileSystemEntityType type = await FileSystemEntity.type(
        textFile(saved).path,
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
          final File text = textFile(saved);
          // Обновляем только прежний автоматический экспорт, сохраняя ручные правки.
          if (await _matchesText(text, previous)) {
            await _writeAtomically(text, grouped);
          }
        }
      }
    }
    return result;
  }

  Future<void> save(
    RecordingTranscript result, {
    TranscriptFormat format = TranscriptFormat.speakers,
  }) async {
    final String encoded = result.encode();
    final AudioRecording item = await RecordingFiles.read(folder);
    if (result.audioSha256 !=
        await RecordingFiles.digest(p.join(folder.path, item.audioFileName))) {
      throw const FormatException(
        'Аудиофайл изменился во время распознавания. Повторите попытку.',
      );
    }
    await finish(item);
    final File manifest = File(
      p.join(folder.path, RecordingFiles.transcriptManifest),
    );
    final RecordingTranscript? previous = await _previousTranscript(
      manifest,
      item.id,
    );
    if (previous != null && previous.encode() == encoded) {
      if (result.hasSpeech) {
        await _ensureExport(textFile(item, format), result.exportText(format));
      }
      return;
    }
    final Set<TranscriptFormat> formats = {format};
    for (final TranscriptFormat candidate in TranscriptFormat.values) {
      final File text = textFile(item, candidate);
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
    await finish(item);
  }

  Future<String> exportPath({
    TranscriptFormat format = TranscriptFormat.speakers,
  }) async {
    final AudioRecording saved = await RecordingFiles.read(folder);
    await finish(saved);
    final File text = textFile(saved, format);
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
            await RecordingFiles.digest(
              p.join(folder.path, saved.audioFileName),
            )) {
          throw const FormatException(
            'Аудиофайл изменился. Получите новую расшифровку.',
          );
        }
        await _ensureExport(text, result.exportText(format));
      }
    }
    return text.path;
  }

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
        await RecordingFiles.digest(file.path) ==
            crypto.sha256.convert(bytes).toString();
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

  Future<void> finish(AudioRecording item) async {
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
      final File text = textFile(item, format);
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
      final File text = textFile(item, format);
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

  Future<void> rename(AudioRecording current, AudioRecording updated) async {
    final File manifest = File(
      p.join(folder.path, RecordingFiles.transcriptManifest),
    );
    if (!await manifest.exists()) return;
    await RecordingFiles.readTranscript(manifest, current.id);
    for (final TranscriptFormat format in TranscriptFormat.values) {
      final File source = textFile(current, format);
      final File target = textFile(updated, format);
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
