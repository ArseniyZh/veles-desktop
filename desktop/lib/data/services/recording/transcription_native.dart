import 'package:veles_desktop/data/models/transcript_segment.dart';
import 'package:veles_desktop/data/services/recording/audio_channel.dart';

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

  Future<void> cleanup() =>
      audioChannel.invokeMethod<void>('cleanupTranscription');
  Future<void> reveal(String path) =>
      audioChannel.invokeMethod<void>('revealTranscript', {'path': path});
}
