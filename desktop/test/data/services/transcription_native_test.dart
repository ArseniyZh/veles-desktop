import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:veles_desktop/data/models/transcript_segment.dart';
import 'package:veles_desktop/data/services/recording/audio_channel.dart';
import 'package:veles_desktop/data/services/recording/transcription_native.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(audioChannel, null);
  });

  test('receives all timed segments through the native channel', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          audioChannel,
          (MethodCall call) async => [
            {
              'start_seconds': 0,
              'end_seconds': 8.5,
              'text': 'Начало.',
              'timing': 'chunk',
              'attribution': {'kind': 'speaker', 'speaker_id': 1},
            },
            {
              'start_seconds': 8.5,
              'end_seconds': 10.5,
              'text': '',
              'timing': 'chunk',
              'attribution': {'kind': 'overlap'},
            },
            {
              'start_seconds': 12.75,
              'end_seconds': 15,
              'text': 'Продолжение.',
              'timing': 'chunk',
              'attribution': {'kind': 'speaker', 'speaker_id': 1},
            },
          ],
        );
    final List<TranscriptSegment> result = await const TranscriptionNative()
        .transcribe();
    expect(result, hasLength(3));
    expect(result[1].attribution, isA<OverlappingSpeech>());
    expect(result.last.startSeconds, 12.75);
    expect(result.last.text, 'Продолжение.');
  });

  test(
    'reports malformed native payloads as a transcript format error',
    () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            audioChannel,
            (MethodCall call) async => 'invalid',
          );
      await expectLater(
        const TranscriptionNative().transcribe(),
        throwsFormatException,
      );
    },
  );
  test('maps structured node progress and rejects unknown nodes', () async {
    String? node;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          audioChannel,
          (MethodCall call) async => node,
        );
    const TranscriptionNative native = TranscriptionNative();
    expect(await native.progress(), isNull);
    node = 'diarize_speakers';
    expect(await native.progress(), TranscriptionStage.diarizing);
    node = 'transcribe_utterances';
    expect(await native.progress(), TranscriptionStage.recognizing);
    node = 'unexpected';
    await expectLater(native.progress(), throwsFormatException);
  });
}
