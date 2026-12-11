import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:veles_desktop/data/models/audio_recording.dart';
import 'package:veles_desktop/data/models/recording_transcript.dart';
import 'package:veles_desktop/data/services/storage/recording_files.dart';

void main() {
  late Directory files;
  late Directory folder;
  late AudioRecording item;
  late File session;
  setUp(() async {
    files = await Directory.systemTemp.createTemp('veles-recording-files-');
    item = AudioRecording(
      id: 'a2222222-2222-4222-8222-222222222222',
      createdAt: DateTime.utc(2026),
      durationMs: 2000,
      status: RecordingStatus.ready,
      microphoneName: 'Mic',
    );
    folder = await Directory(
      p.join(files.path, RecordingFiles.libraryName, item.id),
    ).create(recursive: true);
    session = File(p.join(folder.path, RecordingFiles.manifestName));
    await session.writeAsString(jsonEncode(item.toMap()));
    await File(p.join(folder.path, item.audioFileName)).writeAsBytes([1, 2, 3]);
  });
  tearDown(() => files.delete(recursive: true));

  test('bounds session metadata before decoding', () async {
    await session.writeAsString(
      '${jsonEncode(item.toMap())}${' ' * RecordingFiles.maximumSessionBytes}',
    );
    await expectLater(
      RecordingFiles.read(folder),
      throwsA(
        isA<FormatException>().having(
          (FormatException error) => error.message,
          'message',
          'Недопустимый файл сведений о записи.',
        ),
      ),
    );
  });

  test('rejects a session belonging to another directory', () async {
    await session.writeAsString(
      jsonEncode({
        ...item.toMap(),
        'id': 'b2222222-2222-4222-8222-222222222222',
      }),
    );
    await expectLater(RecordingFiles.read(folder), throwsFormatException);
    expect(await session.exists(), isTrue);
  });

  test(
    'requires published audio but retains a failed session without mixed audio',
    () async {
      await File(p.join(folder.path, item.audioFileName)).delete();
      await expectLater(RecordingFiles.validate(files), throwsFormatException);
      await session.writeAsString(
        jsonEncode({...item.toMap(), 'status': RecordingStatus.failed.name}),
      );
      await RecordingFiles.validate(files);
      expect(
        (await RecordingFiles.read(folder)).status,
        RecordingStatus.failed,
      );
    },
  );

  test(
    'rejects valid transcript metadata belonging to another recording',
    () async {
      final RecordingTranscript other = RecordingTranscript(
        recordingId: 'b2222222-2222-4222-8222-222222222222',
        audioSha256: 'a' * 64,
        segments: [],
      );
      await File(p.join(folder.path, RecordingFiles.transcriptManifest))
          .writeAsString(other.encode());
      await expectLater(RecordingFiles.validate(files), throwsFormatException);
    },
  );

  test('rejects a deletion marker conflicting with a live recording', () async {
    final Directory deleted = await Directory(
      p.join(folder.parent.path, '.${item.id}${RecordingFiles.deletingSuffix}'),
    ).create();
    await expectLater(RecordingFiles.validate(files), throwsFormatException);
    expect(await deleted.exists(), isTrue);
    expect(await session.exists(), isTrue);
  });

  test('unrelated short deletion-like names are ignored', () async {
    final Directory unrelated = await Directory(
      p.join(folder.parent.path, RecordingFiles.deletingSuffix),
    ).create();
    await RecordingFiles.validate(files);
    expect(await unrelated.exists(), isTrue);
  });

  test('rejects conflicting text files in an interrupted rename', () async {
    final AudioRecording updated = item.withFileName('Встреча.wav');
    await File(p.join(folder.path, RecordingFiles.renameManifest))
        .writeAsString(jsonEncode(updated.toMap()));
    await File(p.join(folder.path, RecordingFiles.transcriptManifest))
        .writeAsString(
          RecordingTranscript(
            recordingId: item.id,
            audioSha256: 'a' * 64,
            segments: [],
          ).encode(),
        );
    await File(p.join(folder.path, '${item.title}.txt'))
        .writeAsString('original');
    await File(p.join(folder.path, '${updated.title}.txt'))
        .writeAsString('keep');
    await expectLater(RecordingFiles.validate(files), throwsFormatException);
  });

  test(
    'rejects a rename journal with two distinct destination files',
    () async {
      final AudioRecording updated = item.withFileName('Встреча.wav');
      await File(p.join(folder.path, RecordingFiles.renameManifest))
          .writeAsString(jsonEncode(updated.toMap()));
      await File(p.join(folder.path, updated.audioFileName))
          .writeAsBytes([4, 5]);
      await expectLater(RecordingFiles.validate(files), throwsFormatException);
      expect(
        await File(p.join(folder.path, item.audioFileName)).readAsBytes(),
        [1, 2, 3],
      );
    },
  );

  test('rejects a staged rename with an unexpected remaining source', () async {
    final AudioRecording updated = item.withFileName('Встреча.wav');
    await File(p.join(folder.path, RecordingFiles.renameManifest))
        .writeAsString(jsonEncode(updated.toMap()));
    await File(p.join(folder.path, RecordingFiles.renameAudio))
        .writeAsBytes([4, 5]);
    await expectLater(RecordingFiles.validate(files), throwsFormatException);
  });
}
