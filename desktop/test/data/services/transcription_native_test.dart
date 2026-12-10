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
            },
            {
              'start_seconds': 12.75,
              'end_seconds': 15,
              'text': 'Продолжение.',
              'timing': 'chunk',
            },
          ],
        );
    final List<TranscriptSegment> result = await const TranscriptionNative()
        .transcribe();
    expect(result, hasLength(2));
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
}
