import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:veles_desktop/data/models/audio_recording.dart';
import 'package:veles_desktop/data/models/recording_file_name.dart';
import 'package:veles_desktop/data/models/recording_transcript.dart';
import 'package:veles_desktop/data/models/transcript_format.dart';
import 'package:veles_desktop/data/models/transcript_segment.dart';
import 'package:veles_desktop/data/services/storage/data_paths.dart';
import 'package:veles_desktop/data/services/storage/recording_files.dart';
import 'package:veles_desktop/data/services/storage/local_data_store.dart';
import 'package:veles_desktop/data/repositories/recordings_repository.dart';

void main() {
  late Directory root;
  late LocalDataStore store;
  late RecordingsRepository repository;
  const String id = 'a2222222-2222-4222-8222-222222222222';
  setUp(() async {
    root = await Directory.systemTemp.createTemp('veles-audio-import-');
    store = await LocalDataStore.open(
      paths: DataPaths(root),
      appVersion: 'test',
    );
    repository = RecordingsRepository(store);
  });
  tearDown(() async {
    await store.close();
    await root.delete(recursive: true);
  });

  Future<AudioRecording> prepare(String extension) async {
    final AudioRecording item = AudioRecording(
      id: id,
      createdAt: DateTime.utc(2026),
      durationMs: 2000,
      status: RecordingStatus.ready,
      origin: RecordingOrigin.imported,
      audioFileName: 'Встреча$extension',
    );
    final Directory stage = Directory(p.join(store.paths.audioImport.path, id));
    await stage.create(recursive: true);
    await File(p.join(stage.path, item.audioFileName)).writeAsBytes([1, 2, 3]);
    await File(p.join(stage.path, RecordingFiles.manifestName))
        .writeAsString(jsonEncode(item.toMap()));
    return item;
  }

  for (final String extension in RecordingFileName.extensions) {
    test(
      '$extension import supports rename, backup, restore and deletion',
      () async {
        final AudioRecording item = await prepare(extension);
        expect(await repository.pending(), isEmpty);
        expect(await repository.list(), isEmpty);
        await repository.publishImport(item);
        final source = await repository.transcriptionSource(item);
        await repository.saveTranscript(
          RecordingTranscript(
            recordingId: id,
            audioSha256: source.sha256,
            segments: const [
              TranscriptSegment(
                startSeconds: 0,
                endSeconds: 1,
                text: 'Текст импорта',
                timing: TranscriptTiming.model,
                attribution: SpeakerAttribution(1),
              ),
            ],
          ),
          format: TranscriptFormat.plain,
        );
        for (final TranscriptFormat format in TranscriptFormat.values) {
          expect(
            await File(await repository.transcriptPath(item, format: format))
                .exists(),
            isTrue,
          );
        }
        expect(
          (await repository.list()).single.origin,
          RecordingOrigin.imported,
        );
        final AudioRecording renamed = await repository.rename(
          item,
          'Новое название',
        );
        expect(renamed.audioFileName, 'Новое название$extension');
        final File backup = File(
          p.join(store.paths.backups.path, 'backup.zip'),
        );
        await store.exportTo(backup);
        await repository.delete(renamed);
        expect(await repository.list(), isEmpty);
        await store.restoreFrom(backup);
        final AudioRecording restored = (await repository.list()).single;
        expect(restored.title, 'Новое название');
        expect(restored.microphoneName, isNull);
        expect(restored.origin, RecordingOrigin.imported);
        expect((await repository.transcript(restored))?.text, 'Текст импорта');
        expect(await File(repository.audioPath(restored)).readAsBytes(), [
          1,
          2,
          3,
        ]);
        expect(
          await Directory(p.join(store.paths.audioImport.path, id)).exists(),
          isFalse,
        );
      },
    );
  }

  test('missing audio and mismatched metadata never publish a card', () async {
    final AudioRecording item = await prepare('.mp3');
    await expectLater(
      repository.publishImport(item.withFileName('Другой.mp3')),
      throwsFormatException,
    );
    final File audio = File(
      p.join(store.paths.audioImport.path, id, item.audioFileName),
    );
    await audio.delete();
    await expectLater(repository.publishImport(item), throwsFormatException);
    expect(await repository.list(), isEmpty);
  });

  test('publication cannot overwrite an existing recording', () async {
    final AudioRecording item = await prepare('.flac');
    await repository.publishImport(item);
    await prepare('.flac');
    await File(p.join(store.paths.audioImport.path, id, item.audioFileName))
        .writeAsBytes([4]);
    await expectLater(repository.publishImport(item), throwsFormatException);
    expect(await File(repository.audioPath(item)).readAsBytes(), [1, 2, 3]);
  });
}
