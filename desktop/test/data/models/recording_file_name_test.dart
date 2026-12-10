import 'package:flutter_test/flutter_test.dart';
import 'package:veles_desktop/data/models/audio_recording.dart';
import 'package:veles_desktop/data/models/recording_file_name.dart';

void main() {
  test('new and legacy file names display the default title', () {
    expect(
      RecordingFileName.title(RecordingFileName.defaultWav),
      'Без названия',
    );
    expect(RecordingFileName.title(RecordingFileName.legacy), 'Без названия');
  });

  test('renames preserve the format and accept Cyrillic and spaces', () {
    expect(
      RecordingFileName.renamed('Без названия.wav', '  Встреча команды.wav  '),
      'Встреча команды.wav',
    );
    expect(RecordingFileName.renamed('recording.m4a', 'Созвон'), 'Созвон.m4a');
    expect(RecordingFileName.renamed('Звонок.wav', 'ЗВОНОК'), 'ЗВОНОК.wav');
  });

  test(
    'rejects empty names, hidden files, path separators and oversized names',
    () {
      for (final String title in [
        '',
        ' ',
        '.hidden',
        '../outside',
        r'a\b',
        'a:b',
        'a\n',
      ]) {
        expect(
          () => RecordingFileName.renamed('Без названия.wav', title),
          throwsFormatException,
        );
      }
      expect(
        () => RecordingFileName.renamed(
          'Без названия.wav',
          List.filled(200, 'я').join(),
        ),
        throwsFormatException,
      );
      for (final String value in [
        '../bad.wav',
        r'a\b.wav',
        '.hidden.wav',
        'audio.exe',
      ]) {
        expect(RecordingFileName.valid(value), isFalse);
      }
    },
  );

  test('reads old manifests and round-trips the actual file name', () {
    final Map<String, Object?> legacy = {
      'id': 'a2222222-2222-4222-8222-222222222222',
      'createdAt': '2026-12-10T09:00:00Z',
      'durationMs': 1000,
      'status': 'ready',
      'microphoneName': 'Микрофон',
    };
    final AudioRecording old = AudioRecording.fromMap(legacy);
    expect(old.audioFileName, 'recording.m4a');
    final AudioRecording renamed = old.withFileName('Встреча.m4a');
    expect(
      AudioRecording.fromMap(renamed.toMap()).audioFileName,
      'Встреча.m4a',
    );
    expect(renamed.id, old.id);
    expect(
      () =>
          AudioRecording.fromMap({...legacy, 'audioFileName': '../escape.wav'}),
      throwsFormatException,
    );
  });
}
