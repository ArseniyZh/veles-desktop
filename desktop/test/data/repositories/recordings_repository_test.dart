import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart' as sqlite;
import 'package:veles_desktop/data/models/audio_recording.dart';
import 'package:veles_desktop/data/models/recording_file_name.dart';
import 'package:veles_desktop/data/models/recording_transcript.dart';
import 'package:veles_desktop/data/models/transcript_segment.dart';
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

  Future<RecordingTranscript> transcribe(
    AudioRecording item, {
    String text = 'Проверка расшифровки.',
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
    await repository.saveTranscript(result);
    return result;
  }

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
      expect(await File(newText).readAsString(), result.formattedText);
      final File backup = File(p.join(sandbox.path, 'transcript.zip'));
      await store.exportTo(backup);
      await repository.delete(renamed);
      await store.restoreFrom(backup);
      await repository.reconcile();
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
      await repository.reconcile();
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

  for (final int phase in [0, 1, 2]) {
    test('recovers transcript rename after file operation $phase', () async {
      final AudioRecording item = await publishWav();
      final RecordingTranscript result = await transcribe(item);
      final AudioRecording renamed = item.withFileName('Переименовано.wav');
      final Directory folder = File(repository.audioPath(item)).parent;
      await File(p.join(folder.path, '.rename-session.json'))
          .writeAsString(jsonEncode(renamed.toMap()));
      await File(repository.audioPath(item))
          .rename(repository.audioPath(renamed));
      if (phase >= 1) {
        await File(await repository.transcriptPath(item))
            .rename(p.join(folder.path, '.rename-transcript'));
      }
      if (phase >= 2) {
        await File(p.join(folder.path, '.rename-transcript'))
            .rename(p.join(folder.path, 'Переименовано.txt'));
      }
      await repository.reconcile();
      expect(
        (await repository.list()).single.audioFileName,
        renamed.audioFileName,
      );
      expect((await repository.transcript(renamed))?.text, result.text);
      expect(
        await File(await repository.transcriptPath(renamed)).readAsString(),
        result.formattedText,
      );
    });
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
      await repository.reconcile();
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
        AppDatabase.currentVersion,
      );
    });
  });

  test(
    'migrates released v2 rows without renaming or losing M4A files',
    () async {
      await prepare();
      await repository.publish(AudioRecording.fromMap(manifest));
      await store.close();
      await paths.database.delete();
      final sqlite.Database old = sqlite.sqlite3.open(paths.database.path);
      old.execute('PRAGMA application_id = ${AppDatabase.applicationId}');
      old.execute(
        'CREATE TABLE recordings (id TEXT NOT NULL PRIMARY KEY, created_at INTEGER NOT NULL, duration_ms INTEGER NOT NULL, status TEXT NOT NULL, microphone_name TEXT NOT NULL, warning TEXT)',
      );
      old.execute('INSERT INTO recordings VALUES (?, ?, ?, ?, ?, ?)', [
        id,
        DateTime.utc(2026, 12, 10, 9).millisecondsSinceEpoch ~/ 1000,
        2000,
        'ready',
        'Old microphone',
        null,
      ]);
      old.execute('PRAGMA user_version = 2');
      old.close();
      store = await LocalDataStore.open(paths: paths, appVersion: 'upgraded');
      repository = RecordingsRepository(store);
      final AudioRecording saved = (await repository.list()).single;
      expect(saved.audioFileName, 'recording.m4a');
      expect(saved.microphoneName, 'Old microphone');
      expect(await File(repository.audioPath(saved)).readAsBytes(), [1, 2, 3]);
      expect(await paths.backups.list().length, 1);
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
    await repository.reconcile();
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
    await repository.reconcile();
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
        await repository.reconcile();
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
      await repository.reconcile();
      expect(await partial.exists(), isFalse);
      expect(
        (await repository.list()).single.audioFileName,
        item.audioFileName,
      );
      expect(await File(repository.audioPath(item)).readAsBytes(), [1, 2, 3]);
    },
  );

  test('recovers a deletion interrupted before the database update without resurrection', () async {
    final AudioRecording item = await publishWav();
    final Directory folder = Directory(p.dirname(repository.audioPath(item)));
    final Directory staged = await folder.rename(
      p.join(folder.parent.path, '.$id.deleting'),
    );
    await repository.reconcile();
    expect(await repository.list(), isEmpty);
    expect(await staged.exists(), isFalse);
    await repository.reconcile();
    expect(await repository.list(), isEmpty);
  });

  test('a database failure after rename retains audio and a retry repairs the index', () async {
    final AudioRecording item = await publishWav();
    await store.withData(
      (database, _) => database.customStatement(
        "CREATE TRIGGER fail_rename BEFORE UPDATE ON recordings BEGIN SELECT RAISE(FAIL, 'blocked-rename'); END",
      ),
    );
    await expectLater(
      repository.rename(item, 'Сохранённое имя'),
      throwsA(
        predicate(
          (Object failure) => failure.toString().contains('blocked-rename'),
        ),
      ),
    );
    final File saved = File(
      p.join(p.dirname(repository.audioPath(item)), 'Сохранённое имя.wav'),
    );
    expect(await saved.readAsBytes(), [1, 2, 3]);
    await store.withData(
      (database, _) => database.customStatement('DROP TRIGGER fail_rename'),
    );
    await repository.rename(item, 'Сохранённое имя');
    expect(
      (await repository.list()).single.audioFileName,
      'Сохранённое имя.wav',
    );
  });

  test(
    'a database failure during deletion retains all files for recovery',
    () async {
      final AudioRecording item = await publishWav();
      await store.withData(
        (database, _) => database.customStatement(
          "CREATE TRIGGER fail_delete BEFORE DELETE ON recordings BEGIN SELECT RAISE(FAIL, 'blocked-delete'); END",
        ),
      );
      await expectLater(
        repository.delete(item),
        throwsA(
          predicate(
            (Object failure) => failure.toString().contains('blocked-delete'),
          ),
        ),
      );
      final Directory staged = Directory(
        p.join(paths.files.path, 'recordings', '.$id.deleting'),
      );
      expect(
        await File(p.join(staged.path, item.audioFileName)).readAsBytes(),
        [1, 2, 3],
      );
      expect(await File(p.join(staged.path, 'system.caf')).exists(), isTrue);
      await store.withData(
        (database, _) => database.customStatement('DROP TRIGGER fail_delete'),
      );
      await repository.reconcile();
      expect(await repository.list(), isEmpty);
      expect(await staged.exists(), isFalse);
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
      await repository.reconcile();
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
