import 'package:veles_desktop/data/services/recording/audio_channel.dart';

class TranscriptionNative {
  const TranscriptionNative();
  Future<void> prepare(String path) =>
      audioChannel.invokeMethod<void>('prepareTranscription', {'path': path});
  Future<String> transcribe() async {
    final String? text = await audioChannel.invokeMethod<String>(
      'transcribeRecording',
    );
    if (text == null) {
      throw const FormatException('Core не вернул результат расшифровки.');
    }
    return text;
  }

  Future<void> cleanup() =>
      audioChannel.invokeMethod<void>('cleanupTranscription');
  Future<void> reveal(String path) =>
      audioChannel.invokeMethod<void>('revealTranscript', {'path': path});
}
