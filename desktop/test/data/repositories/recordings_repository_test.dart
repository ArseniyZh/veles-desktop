import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:veles_desktop/data/models/audio_recording.dart';
import 'package:veles_desktop/data/models/recording_file_name.dart';
import 'package:veles_desktop/data/models/recording_transcript.dart';
import 'package:veles_desktop/data/models/transcript_format.dart';
import 'package:veles_desktop/data/models/transcript_publication.dart';
import 'package:veles_desktop/data/models/transcript_segment.dart';
import 'package:veles_desktop/data/repositories/recordings_repository.dart';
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

  Future<AudioRecording> publishWav({String identifier = id}) async {
    await prepare();
    Directory folder = Directory(p.join(repository.working.path, id));
    if (identifier != id) {
      folder = await folder.rename(p.join(repository.working.path, identifier));
    }
    final AudioRecording item = AudioRecording.fromMap({
      ...manifest,
      'id': identifier,
      'audioFileName': RecordingFileName.defaultWav,
    });
    await File(p.join(folder.path, 'recording.m4a'))
        .rename(p.join(folder.path, item.audioFileName));
    await File(p.join(folder.path, 'session.json'))
        .writeAsString(jsonEncode(item.toMap()));
    await repository.publish(item);
    return item;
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

  test('reads unindexed folders and notices external metadata changes and removals', () async {
    await prepare();
    await Directory(p.join(paths.files.path, 'recordings')).create();
    final Directory folder = await Directory(
      p.join(repository.working.path, id),
    ).rename(p.join(paths.files.path, 'recordings', id));
    expect((await repository.list()).single.id, id);
    await File(p.join(folder.path, 'session.json'))
        .writeAsString(jsonEncode({...manifest, 'durationMs': 3000}));
    expect((await repository.list()).single.durationMs, 3000);
    await folder.delete(recursive: true);
    expect(await repository.list(), isEmpty);
  });

  test(
    'sorts by manifest date with deterministic identity ordering on ties',
    () async {
      const String secondId = 'b2222222-2222-4222-8222-222222222222';
      final AudioRecording first = await publishWav();
      final AudioRecording second = await publishWav(identifier: secondId);
      expect(
        (await repository.list()).map((AudioRecording value) => value.id),
        [id, secondId],
      );
      final File metadata = File(
        p.join(p.dirname(repository.audioPath(second)), 'session.json'),
      );
      await metadata.writeAsString(
        jsonEncode({...second.toMap(), 'createdAt': '2026-12-11T09:00:00Z'}),
      );
      await File(repository.audioPath(first))
          .setLastModified(DateTime.utc(2040));
      expect(
        (await repository.list()).map((AudioRecording value) => value.id),
        [secondId, id],
      );
    },
  );

  test('rejects broken metadata and UUID directory links without deleting the source', () async {
    final AudioRecording item = await publishWav();
    final Directory folder = Directory(p.dirname(repository.audioPath(item)));
    final File metadata = File(p.join(folder.path, 'session.json'));
    final String original = await metadata.readAsString();
    await metadata.writeAsString('{broken');
    await expectLater(repository.list(), throwsFormatException);
    expect(await metadata.readAsString(), '{broken');
    await metadata.writeAsString(original);
    final Directory moved = await folder.rename(
      p.join(paths.root.path, 'outside-recording'),
    );
    await Link(folder.path).create(moved.path);
    await expectLater(repository.list(), throwsFormatException);
    expect(await File(p.join(moved.path, item.audioFileName)).readAsBytes(), [
      1,
      2,
      3,
    ]);
  });

  Future<RecordingTranscript> transcribe(
    AudioRecording item, {
    String text = 'Проверка расшифровки.',
    TranscriptFormat format = TranscriptFormat.speakers,
  }) async {
    final RecordingTranscript result = RecordingTranscript(
      recordingId: item.id,
      audioSha256: (await repository.transcriptionSource(item)).sha256,
      segments: text.trim().isEmpty
          ? []
          : [
              TranscriptSegment(
                startSeconds: 0,
                endSeconds: 2,
                text: text,
                timing: TranscriptTiming.chunk,
                attribution: SpeakerAttribution(1),
              ),
            ],
    );
    await repository.saveTranscript(result, format: format);
    return result;
  }

  test('creates only the selected export and derives the other from unchanged JSON', () async {
    final AudioRecording item = await publishWav();
    final RecordingTranscript result = await transcribe(
      item,
      format: TranscriptFormat.plain,
    );
    final Directory folder = File(repository.audioPath(item)).parent;
    final File plain = File(
      p.join(folder.path, TranscriptFormat.plain.fileName(item.title)),
    );
    final File speakers = File(
      p.join(folder.path, TranscriptFormat.speakers.fileName(item.title)),
    );
    final File metadata = File(p.join(folder.path, '.transcript.json'));
    final String original = await metadata.readAsString();
    expect(await plain.readAsString(), '${result.text}\n');
    expect(await speakers.exists(), isFalse);
    expect((await repository.transcript(item))?.encode(), result.encode());
    expect(await speakers.exists(), isFalse);
    expect(await repository.transcriptPath(item), speakers.path);
    expect(await speakers.readAsString(), result.formattedText);
    expect(await metadata.readAsString(), original);
    expect(jsonDecode(original), result.toMap());
  });

  test(
    'both edited exports survive rename, restart, backup and deletion',
    () async {
      final AudioRecording item = await publishWav();
      await transcribe(item);
      for (final TranscriptFormat format in TranscriptFormat.values) {
        final File text = File(
          await repository.transcriptPath(item, format: format),
        );
        await text.writeAsString('Ручные правки ${format.name}');
      }
      final AudioRecording renamed = await repository.rename(
        item,
        'Новая встреча',
      );
      await store.close();
      store = await LocalDataStore.open(paths: paths, appVersion: 'updated');
      repository = RecordingsRepository(store);
      final File backup = File(p.join(sandbox.path, 'both-formats.zip'));
      await store.exportTo(backup);
      await repository.delete(renamed);
      expect(await repository.list(), isEmpty);
      await store.restoreFrom(backup);
      for (final TranscriptFormat format in TranscriptFormat.values) {
        final String path = await repository.transcriptPath(
          renamed,
          format: format,
        );
        expect(path, endsWith(format.fileName('Новая встреча')));
        expect(await File(path).readAsString(), 'Ручные правки ${format.name}');
      }
      await repository.delete(renamed);
      expect(
        await File(repository.audioPath(renamed)).parent.exists(),
        isFalse,
      );
    },
  );

  test(
    'repeated saving finishes the pending export before adding another',
    () async {
      final AudioRecording item = await publishWav();
      final RecordingTranscript result = await transcribe(
        item,
        format: TranscriptFormat.plain,
      );
      final File plain = File(
        await repository.transcriptPath(item, format: TranscriptFormat.plain),
      );
      final File pending = File(
        p.join(plain.parent.path, '.transcript-pending.json'),
      );
      await plain.writeAsString('Ручные правки');
      await pending.writeAsString(
        TranscriptPublication(result, {TranscriptFormat.speakers}).encode(),
      );
      await repository.saveTranscript(result, format: TranscriptFormat.plain);
      expect(await pending.exists(), isFalse);
      expect(
        await File(
          p.join(
            plain.parent.path,
            TranscriptFormat.speakers.fileName(item.title),
          ),
        ).readAsString(),
        result.formattedText,
      );
      expect(await plain.readAsString(), 'Ручные правки');
    },
  );

  test('plain export name collision prevents moving the WAV', () async {
    final AudioRecording item = await publishWav();
    await transcribe(item, format: TranscriptFormat.plain);
    final Directory folder = File(repository.audioPath(item)).parent;
    final File occupied = File(
      p.join(folder.path, TranscriptFormat.plain.fileName('Встреча')),
    );
    await occupied.writeAsString('Существующий файл');
    await expectLater(
      repository.rename(item, 'Встреча'),
      throwsFormatException,
    );
    expect(await File(repository.audioPath(item)).exists(), isTrue);
    expect(await occupied.readAsString(), 'Существующий файл');
    expect(
      await File(p.join(folder.path, '.rename-session.json')).exists(),
      isFalse,
    );
  });

  for (final bool published in [false, true]) {
    test(
      'recovers plain publication after backup with canonical JSON present: $published',
      () async {
        final AudioRecording item = await publishWav();
        final RecordingTranscript result = await transcribe(
          item,
          format: TranscriptFormat.plain,
        );
        final Directory folder = File(repository.audioPath(item)).parent;
        final File metadata = File(p.join(folder.path, '.transcript.json'));
        final File pending = File(
          p.join(folder.path, '.transcript-pending.json'),
        );
        if (!published) {
          await metadata.delete();
          await File(
            await repository.transcriptPath(
              item,
              format: TranscriptFormat.plain,
            ),
          ).delete();
        }
        await pending.writeAsString(
          TranscriptPublication(result, {TranscriptFormat.plain}).encode(),
        );
        final File backup = File(p.join(sandbox.path, 'pending-format.zip'));
        await store.exportTo(backup);
        await store.restoreFrom(backup);
        await repository.list();
        expect(await pending.exists(), isFalse);
        expect(await metadata.readAsString(), result.encode());
        expect(
          await File(
            p.join(folder.path, TranscriptFormat.plain.fileName(item.title)),
          ).readAsString(),
          result.exportText(TranscriptFormat.plain),
        );
        expect(
          await File(
            p.join(folder.path, TranscriptFormat.speakers.fileName(item.title)),
          ).exists(),
          isFalse,
        );
      },
    );
  }

  test('regeneration updates automatic exports and preserves manual edits on conflict', () async {
    final AudioRecording item = await publishWav();
    await transcribe(item);
    final File plain = File(
      await repository.transcriptPath(item, format: TranscriptFormat.plain),
    );
    final File speakers = File(await repository.transcriptPath(item));
    final RecordingTranscript updated = await transcribe(
      item,
      text: 'Обновлённый текст',
      format: TranscriptFormat.plain,
    );
    expect(
      await plain.readAsString(),
      updated.exportText(TranscriptFormat.plain),
    );
    expect(await speakers.readAsString(), updated.formattedText);
    await plain.writeAsString('Ручная версия');
    await repository.saveTranscript(updated, format: TranscriptFormat.plain);
    expect(await plain.readAsString(), 'Ручная версия');
    await expectLater(
      transcribe(item, text: 'Ещё один результат'),
      throwsFormatException,
    );
    expect(await plain.readAsString(), 'Ручная версия');
    expect(await speakers.readAsString(), updated.formattedText);
    expect((await repository.transcript(item))?.encode(), updated.encode());
  });

  test(
    'pending publication checks both exports before replacing either',
    () async {
      final AudioRecording item = await publishWav();
      final RecordingTranscript previous = await transcribe(item);
      final File plain = File(
        await repository.transcriptPath(item, format: TranscriptFormat.plain),
      );
      final File speakers = File(await repository.transcriptPath(item));
      await plain.writeAsString('Ручные правки');
      final RecordingTranscript updated = RecordingTranscript(
        recordingId: item.id,
        audioSha256: previous.audioSha256,
        segments: const [
          TranscriptSegment(
            startSeconds: 0,
            endSeconds: 2,
            text: 'Новый результат',
            timing: TranscriptTiming.chunk,
            attribution: SpeakerAttribution(1),
          ),
        ],
      );
      final File pending = File(
        p.join(plain.parent.path, '.transcript-pending.json'),
      );
      await pending.writeAsString(
        TranscriptPublication(updated, {
          TranscriptFormat.speakers,
          TranscriptFormat.plain,
        }).encode(),
      );
      await expectLater(repository.list(), throwsFormatException);
      await expectLater(
        repository.saveTranscript(previous),
        throwsFormatException,
      );
      expect(await plain.readAsString(), 'Ручные правки');
      expect(await speakers.readAsString(), previous.formattedText);
      expect(await pending.exists(), isTrue);
      expect(
        await File(p.join(plain.parent.path, '.transcript.json'))
            .readAsString(),
        previous.encode(),
      );
    },
  );

  test('exports a maximum length title and renames both variants', () async {
    final AudioRecording item = await repository.rename(
      await publishWav(),
      'a' * 251,
    );
    final RecordingTranscript result = await transcribe(
      item,
      format: TranscriptFormat.plain,
    );
    final File plain = File(
      await repository.transcriptPath(item, format: TranscriptFormat.plain),
    );
    expect(
      await plain.readAsString(),
      result.exportText(TranscriptFormat.plain),
    );
    await repository.transcriptPath(item);
    final AudioRecording renamed = await repository.rename(
      item,
      'Короткое имя',
    );
    expect(await plain.exists(), isFalse);
    expect(
      await File(
        await repository.transcriptPath(
          renamed,
          format: TranscriptFormat.plain,
        ),
      ).readAsString(),
      result.exportText(TranscriptFormat.plain),
    );
    expect(
      await File(await repository.transcriptPath(renamed)).readAsString(),
      result.formattedText,
    );
  });

  test('backup preserves an interrupted audio and transcript rename', () async {
    final AudioRecording item = await publishWav();
    final RecordingTranscript result = await transcribe(item);
    final Directory folder = File(repository.audioPath(item)).parent;
    final AudioRecording updated = item.withFileName('Сохранённая встреча.wav');
    await File(p.join(folder.path, '.rename-session.json'))
        .writeAsString(jsonEncode(updated.toMap()));
    await File(repository.audioPath(item))
        .rename(p.join(folder.path, '.rename-audio'));
    final File dump = File(p.join(sandbox.path, 'interrupted-rename.zip'));
    await store.exportTo(dump);
    await store.restoreFrom(dump);
    final AudioRecording restored = (await repository.list()).single;
    expect(restored.audioFileName, updated.audioFileName);
    expect(await File(repository.audioPath(restored)).readAsBytes(), [1, 2, 3]);
    expect(
      await File(await repository.transcriptPath(restored)).readAsString(),
      result.formattedText,
    );
    expect(
      await File(p.join(folder.path, '.rename-session.json')).exists(),
      isFalse,
    );
  });

  test(
    'transcript survives restart, rename, missing TXT and backup restore',
    () async {
      final AudioRecording item = await publishWav();
      final RecordingTranscript result = await transcribe(item);
      final String oldText = await repository.transcriptPath(item);
      expect(await File(oldText).readAsString(), result.formattedText);
      final AudioRecording renamed = await repository.rename(
        item,
        'Встреча команды',
      );
      final String newText = await repository.transcriptPath(renamed);
      expect(newText, endsWith('Встреча команды.txt'));
      expect(await File(oldText).exists(), isFalse);
      expect((await repository.transcript(renamed))?.text, result.text);
      await File(newText).delete();
      expect((await repository.transcript(renamed))?.text, result.text);
      await repository.transcriptPath(renamed);
      expect(await File(newText).readAsString(), result.formattedText);
      final File backup = File(p.join(sandbox.path, 'transcript.zip'));
      await store.exportTo(backup);
      await repository.delete(renamed);
      await store.restoreFrom(backup);
      await repository.list();
      expect((await repository.transcript(renamed))?.text, result.text);
      await store.close();
      store = await LocalDataStore.open(paths: paths, appVersion: 'test');
      repository = RecordingsRepository(store);
      expect((await repository.transcript(renamed))?.text, result.text);
      await repository.delete(renamed);
      expect(await File(newText).exists(), isFalse);
      expect(await repository.list(), isEmpty);
    },
  );

  test(
    'audio change invalidates a transcript and rejects a stale result',
    () async {
      final AudioRecording item = await publishWav();
      final RecordingTranscript result = await transcribe(item);
      await File(repository.audioPath(item)).writeAsBytes([9, 8, 7]);
      expect(await repository.transcript(item), isNull);
      await expectLater(
        repository.saveTranscript(result),
        throwsFormatException,
      );
      expect(
        await File(await repository.transcriptPath(item)).readAsString(),
        result.formattedText,
      );
    },
  );

  test('silence is a persisted successful result without a TXT file', () async {
    final AudioRecording item = await publishWav();
    await transcribe(item, text: '  \n');
    expect((await repository.transcript(item))?.hasSpeech, isFalse);
    expect(await File(await repository.transcriptPath(item)).exists(), isFalse);
  });

  test('publishes grouped speaker text while preserving original segment gaps', () async {
    final AudioRecording item = await publishWav();
    final RecordingTranscript result = RecordingTranscript(
      recordingId: item.id,
      audioSha256: (await repository.transcriptionSource(item)).sha256,
      segments: const [
        TranscriptSegment(
          startSeconds: 0,
          endSeconds: 0.5,
          text: 'Начало.',
          timing: TranscriptTiming.chunk,
          attribution: SpeakerAttribution(1),
        ),
        TranscriptSegment(
          startSeconds: 1.25,
          endSeconds: 2,
          text: 'После паузы.',
          timing: TranscriptTiming.chunk,
          attribution: SpeakerAttribution(1),
        ),
      ],
    );
    const String expected =
        '[начало записи]\n\n[00:00:00 - 00:00:02] [спикер 1]:\nНачало.\nПосле паузы.\n\n[конец записи]\n';
    await repository.saveTranscript(result);
    final File text = File(await repository.transcriptPath(item));
    expect(await text.readAsString(), expected);
    await text.delete();
    final RecordingTranscript? saved = await repository.transcript(item);
    expect(saved?.segments.last.startSeconds, 1.25);
    await repository.transcriptPath(item);
    expect(await text.readAsString(), expected);
  });

  const String ungroupedTwoFragments =
      '[начало записи]\n\n[00:00:00 - 00:00:00] [спикер 1]:\nНачало.\n\n'
      '[00:00:01 - 00:00:02] [спикер 1]:\nПосле паузы.\n\n[конец записи]\n';

  Future<RecordingTranscript> saveTwoFragments(AudioRecording item) async {
    final RecordingTranscript result = RecordingTranscript(
      recordingId: item.id,
      audioSha256: (await repository.transcriptionSource(item)).sha256,
      segments: const [
        TranscriptSegment(
          startSeconds: 0,
          endSeconds: 0.5,
          text: 'Начало.',
          timing: TranscriptTiming.chunk,
          attribution: SpeakerAttribution(1),
        ),
        TranscriptSegment(
          startSeconds: 1.25,
          endSeconds: 2,
          text: 'После паузы.',
          timing: TranscriptTiming.chunk,
          attribution: SpeakerAttribution(1),
        ),
      ],
    );
    await repository.saveTranscript(result);
    return result;
  }

  test(
    'refreshes an unchanged old TXT without rewriting the transcript metadata',
    () async {
      final AudioRecording item = await publishWav();
      final RecordingTranscript result = await saveTwoFragments(item);
      final File text = File(await repository.transcriptPath(item));
      final File metadata = File(p.join(text.parent.path, '.transcript.json'));
      final String originalMetadata = await metadata.readAsString();
      await text.writeAsString(ungroupedTwoFragments);
      await repository.transcript(item);
      expect(await text.readAsString(), result.formattedText);
      expect(await metadata.readAsString(), originalMetadata);
      final DateTime originalTime = DateTime.utc(2000);
      await text.setLastModified(originalTime);
      await repository.transcript(item);
      expect((await text.lastModified()).toUtc(), originalTime);
    },
  );

  for (final String change in ['same size text edit', 'non UTF8 edit']) {
    test('preserves $change when refreshing a ready transcript', () async {
      final AudioRecording item = await publishWav();
      await saveTwoFragments(item);
      final List<int> previous = utf8.encode(ungroupedTwoFragments);
      final List<int> edited = change == 'same size text edit'
          ? utf8.encode(
              ungroupedTwoFragments.replaceFirst('Начало.', 'Правка.'),
            )
          : List<int>.filled(previous.length, 255);
      expect(edited.length, previous.length);
      final File text = File(await repository.transcriptPath(item));
      await text.writeAsBytes(edited);
      expect((await repository.transcript(item))?.segments, hasLength(2));
      expect(await text.readAsBytes(), edited);
    });
  }

  test(
    'interrupted transcript publication finishes on reconciliation',
    () async {
      final AudioRecording item = await publishWav();
      final RecordingTranscript result = RecordingTranscript(
        recordingId: item.id,
        audioSha256: (await repository.transcriptionSource(item)).sha256,
        segments: const [
          TranscriptSegment(
            startSeconds: 0,
            endSeconds: 2,
            text: 'Восстановленный результат',
            timing: TranscriptTiming.chunk,
            attribution: SpeakerAttribution(1),
          ),
        ],
      );
      final Directory folder = File(repository.audioPath(item)).parent;
      await File(p.join(folder.path, '.transcript-pending.json'))
          .writeAsString(result.encode());
      await File(p.join(folder.path, '.transcript-text.tmp'))
          .writeAsString('partial');
      await repository.list();
      expect((await repository.transcript(item))?.text, result.text);
      expect(
        await File(await repository.transcriptPath(item)).readAsString(),
        result.formattedText,
      );
      expect(
        await File(p.join(folder.path, '.transcript-pending.json')).exists(),
        isFalse,
      );
    },
  );

  for (final TranscriptFormat format in TranscriptFormat.values) {
    for (final int phase in [0, 1, 2]) {
      test('recovers $format rename after file operation $phase', () async {
        final AudioRecording item = await publishWav();
        final RecordingTranscript result = await transcribe(
          item,
          format: format,
        );
        final AudioRecording renamed = item.withFileName('Переименовано.wav');
        final Directory folder = File(repository.audioPath(item)).parent;
        await File(p.join(folder.path, '.rename-session.json'))
            .writeAsString(jsonEncode(renamed.toMap()));
        await File(repository.audioPath(item))
            .rename(repository.audioPath(renamed));
        if (phase >= 1) {
          await File(await repository.transcriptPath(item, format: format))
              .rename(p.join(folder.path, format.renameTemporaryName));
        }
        if (phase >= 2) {
          await File(p.join(folder.path, format.renameTemporaryName))
              .rename(p.join(folder.path, format.fileName('Переименовано')));
        }
        await repository.list();
        expect(
          (await repository.list()).single.audioFileName,
          renamed.audioFileName,
        );
        expect((await repository.transcript(renamed))?.text, result.text);
        expect(
          await File(await repository.transcriptPath(renamed, format: format))
              .readAsString(),
          result.exportText(format),
        );
      });
    }
  }

  test(
    'unowned TXT collision is preserved on publication and rename',
    () async {
      final AudioRecording item = await publishWav();
      final File text = File(await repository.transcriptPath(item));
      await text.writeAsString('Пользовательский файл');
      await expectLater(transcribe(item), throwsFormatException);
      expect(await text.readAsString(), 'Пользовательский файл');
      await text.delete();
      await transcribe(item);
      final File occupied = File(p.join(text.parent.path, 'Встреча.txt'));
      await occupied.writeAsString('Существующий файл');
      await expectLater(
        repository.rename(item, 'Встреча'),
        throwsFormatException,
      );
      expect(await File(repository.audioPath(item)).exists(), isTrue);
      expect(await occupied.readAsString(), 'Существующий файл');
    },
  );

  test(
    'oversized transcript is rejected before creating a publication intent',
    () async {
      final AudioRecording item = await publishWav();
      final RecordingTranscript result = RecordingTranscript(
        recordingId: item.id,
        audioSha256: (await repository.transcriptionSource(item)).sha256,
        segments: [
          TranscriptSegment(
            startSeconds: 0,
            endSeconds: 2,
            text: ''.padRight(16 * 1024 * 1024, 'x'),
            timing: TranscriptTiming.chunk,
            attribution: SpeakerAttribution(1),
          ),
        ],
      );
      await expectLater(
        repository.saveTranscript(result),
        throwsFormatException,
      );
      final Directory folder = File(repository.audioPath(item)).parent;
      expect(
        await File(p.join(folder.path, '.transcript-pending.json')).exists(),
        isFalse,
      );
      await repository.list();
      expect(await repository.transcript(item), isNull);
    },
  );

  test(
    'corrupt transcript metadata prevents rename before moving audio',
    () async {
      final AudioRecording item = await publishWav();
      await transcribe(item);
      final Directory folder = File(repository.audioPath(item)).parent;
      await File(p.join(folder.path, '.transcript.json'))
          .writeAsString('broken');
      await expectLater(
        repository.rename(item, 'Новое название'),
        throwsFormatException,
      );
      expect(await File(repository.audioPath(item)).exists(), isTrue);
      expect(
        await File(p.join(folder.path, '.rename-session.json')).exists(),
        isFalse,
      );
    },
  );

  test(
    'corrupt metadata does not authorize replacing an existing TXT',
    () async {
      final AudioRecording item = await publishWav();
      await transcribe(item);
      final Directory folder = File(repository.audioPath(item)).parent;
      await File(p.join(folder.path, '.transcript.json'))
          .writeAsString('broken');
      final File text = File(await repository.transcriptPath(item));
      await text.writeAsString('Сохранить этот текст');
      await expectLater(
        transcribe(item, text: 'Другой результат'),
        throwsFormatException,
      );
      expect(await text.readAsString(), 'Сохранить этот текст');
    },
  );

  test(
    'discovers publication interrupted after moving the recording directory',
    () async {
      await prepare();
      final Directory library = Directory(
        p.join(paths.files.path, 'recordings'),
      );
      await library.create();
      await Directory(p.join(repository.working.path, id))
          .rename(p.join(library.path, id));
      expect((await repository.list()).single.id, id);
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

  test('renames the actual WAV and retains its name after republishing and restart', () async {
    final AudioRecording item = await publishWav();
    expect(item.title, 'Без названия');
    final String oldPath = repository.audioPath(item);
    final AudioRecording updated = await repository.rename(
      item,
      'Встреча команды',
    );
    expect(p.basename(repository.audioPath(updated)), 'Встреча команды.wav');
    expect(await File(oldPath).exists(), isFalse);
    expect(await File(repository.audioPath(updated)).readAsBytes(), [1, 2, 3]);
    await repository.publish(item);
    expect(
      (await repository.list()).single.audioFileName,
      'Встреча команды.wav',
    );
    await store.close();
    store = await LocalDataStore.open(paths: paths, appVersion: 'reopened');
    repository = RecordingsRepository(store);
    await repository.list();
    final AudioRecording saved = (await repository.list()).single;
    expect(saved.audioFileName, 'Встреча команды.wav');
    expect(await File(repository.audioPath(saved)).readAsBytes(), [1, 2, 3]);
  });

  test('renames legacy M4A and supports case-only changes', () async {
    await prepare();
    final AudioRecording item = AudioRecording.fromMap(manifest);
    await repository.publish(item);
    final AudioRecording named = await repository.rename(item, 'Созвон');
    final AudioRecording upper = await repository.rename(named, 'СОЗВОН');
    expect(upper.audioFileName, 'СОЗВОН.m4a');
    final List<String> names = await Directory(
      p.dirname(repository.audioPath(upper)),
    ).list().map((FileSystemEntity file) => p.basename(file.path)).toList();
    expect(names, contains('СОЗВОН.m4a'));
    expect(names, isNot(contains('Созвон.m4a')));
  });

  test(
    'a collision or invalid name does not overwrite existing audio',
    () async {
      final AudioRecording item = await publishWav();
      final File other = File(
        p.join(p.dirname(repository.audioPath(item)), 'Занято.wav'),
      );
      await other.writeAsBytes([9, 8, 7]);
      await expectLater(
        repository.rename(item, 'Занято'),
        throwsFormatException,
      );
      await expectLater(
        repository.rename(item, '../outside'),
        throwsFormatException,
      );
      expect(await other.readAsBytes(), [9, 8, 7]);
      expect(await File(repository.audioPath(item)).readAsBytes(), [1, 2, 3]);
      expect(
        (await repository.list()).single.audioFileName,
        RecordingFileName.defaultWav,
      );
    },
  );

  test('duplicate default names are independent and deletion removes only the chosen recording', () async {
    final AudioRecording first = await publishWav();
    final AudioRecording second = await publishWav(
      identifier: 'b2222222-2222-4222-8222-222222222222',
    );
    expect(first.audioFileName, second.audioFileName);
    await repository.delete(first);
    await repository.delete(first);
    await repository.list();
    expect((await repository.list()).single.id, second.id);
    expect(
      await Directory(p.dirname(repository.audioPath(first))).exists(),
      isFalse,
    );
    expect(await File(repository.audioPath(second)).readAsBytes(), [1, 2, 3]);
    await expectLater(repository.publish(first), throwsFormatException);
  });

  for (int phase = 0; phase < 4; phase++) {
    test(
      'recovers interrupted rename phase $phase from files and manifest',
      () async {
        final AudioRecording item = await publishWav();
        final AudioRecording renamed = item.withFileName('После сбоя.wav');
        final Directory folder = Directory(
          p.dirname(repository.audioPath(item)),
        );
        final File staged = File(p.join(folder.path, '.rename-session.json'));
        await staged.writeAsString(jsonEncode(renamed.toMap()));
        if (phase >= 1) {
          await File(repository.audioPath(item))
              .rename(p.join(folder.path, '.rename-audio'));
        }
        if (phase >= 2) {
          await File(p.join(folder.path, '.rename-audio'))
              .rename(repository.audioPath(renamed));
        }
        if (phase >= 3) {
          await staged.rename(p.join(folder.path, 'session.json'));
        }
        await repository.list();
        final AudioRecording saved = (await repository.list()).single;
        expect(saved.audioFileName, renamed.audioFileName);
        expect(await File(repository.audioPath(saved)).readAsBytes(), [
          1,
          2,
          3,
        ]);
        expect(await staged.exists(), isFalse);
        expect(
          await File(p.join(folder.path, '.rename-audio')).exists(),
          isFalse,
        );
      },
    );
  }

  test(
    'an incomplete rename intent leaves the original audio intact',
    () async {
      final AudioRecording item = await publishWav();
      final File partial = File(
        p.join(
          p.dirname(repository.audioPath(item)),
          '.rename-session.json.tmp',
        ),
      );
      await partial.writeAsString('{incomplete');
      await repository.list();
      expect(await partial.exists(), isFalse);
      expect(
        (await repository.list()).single.audioFileName,
        item.audioFileName,
      );
      expect(await File(repository.audioPath(item)).readAsBytes(), [1, 2, 3]);
    },
  );

  test(
    'recovers an interrupted directory deletion without resurrection',
    () async {
      final AudioRecording item = await publishWav();
      final Directory folder = Directory(p.dirname(repository.audioPath(item)));
      final Directory staged = await folder.rename(
        p.join(folder.parent.path, '.$id.deleting'),
      );
      await repository.list();
      expect(await repository.list(), isEmpty);
      expect(await staged.exists(), isFalse);
      await repository.list();
      expect(await repository.list(), isEmpty);
    },
  );

  test(
    'deletes failed sessions and rejects identifiers outside the library',
    () async {
      await prepare();
      final AudioRecording failed = AudioRecording.fromMap({
        ...manifest,
        'status': 'failed',
      });
      await File(p.join(repository.working.path, id, 'session.json'))
          .writeAsString(jsonEncode(failed.toMap()));
      await File(p.join(repository.working.path, id, 'recording.m4a')).delete();
      await repository.publish(failed);
      await repository.delete(failed);
      expect(await repository.list(), isEmpty);
      final AudioRecording invalid = AudioRecording(
        id: '../outside',
        createdAt: failed.createdAt,
        durationMs: 0,
        status: RecordingStatus.failed,
        microphoneName: 'Mic',
      );
      await expectLater(repository.delete(invalid), throwsFormatException);
      await expectLater(
        repository.rename(invalid, 'Outside'),
        throwsFormatException,
      );
    },
  );

  test(
    'a renamed file and metadata survive backup and restore together',
    () async {
      final AudioRecording item = await publishWav();
      final AudioRecording updated = await repository.rename(
        item,
        'Архивная встреча',
      );
      final File backup = File(p.join(sandbox.path, 'renamed.zip'));
      await store.exportTo(backup);
      await repository.delete(updated);
      await store.restoreFrom(backup);
      await repository.list();
      final AudioRecording restored = (await repository.list()).single;
      expect(restored.audioFileName, updated.audioFileName);
      expect(await File(repository.audioPath(restored)).readAsBytes(), [
        1,
        2,
        3,
      ]);
    },
  );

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
