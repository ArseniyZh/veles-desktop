import 'package:veles_desktop/data/models/transcript_segment.dart';
import 'package:veles_desktop/data/services/recording/audio_channel.dart';

enum TranscriptionStage { preparing, diarizing, recognizing }

class TranscriptionNative {
  const TranscriptionNative();
  Future<void> prepare(String path) =>
      audioChannel.invokeMethod<void>('prepareTranscription', {'path': path});
  Future<List<TranscriptSegment>> transcribe() async {
    final Object? segments = await audioChannel.invokeMethod<Object?>(
      'transcribeRecording',
    );
    return TranscriptSegment.decodeList(segments);
  }

  Future<TranscriptionStage?> progress() async {
    final String? node = await audioChannel.invokeMethod<String>(
      'transcriptionProgress',
    );
    return switch (node) {
      null => null,
      'inspect_audio' || 'prepare_utterances' => TranscriptionStage.preparing,
      'diarize_speakers' => TranscriptionStage.diarizing,
      'transcribe_utterances' => TranscriptionStage.recognizing,
      _ => throw const FormatException(
        'Core вернул неизвестную стадию расшифровки.',
      ),
    };
  }

  Future<void> cleanup() =>
      audioChannel.invokeMethod<void>('cleanupTranscription');
  Future<void> reveal(String path) =>
      audioChannel.invokeMethod<void>('revealTranscript', {'path': path});
}
