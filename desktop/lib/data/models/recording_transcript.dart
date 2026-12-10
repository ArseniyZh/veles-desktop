import 'dart:convert';

import 'package:veles_desktop/data/models/audio_recording.dart';

class RecordingTranscript {
  static const formatVersion = 1;
  static const maximumBytes = 16 * 1024 * 1024;
  static final RegExp _sha256 = RegExp(r'^[a-f0-9]{64}$');
  const RecordingTranscript({
    required this.recordingId,
    required this.audioSha256,
    required this.text,
  });
  final String recordingId;
  final String audioSha256;
  final String text;
  bool get hasSpeech => text.trim().isNotEmpty;

  String encode() {
    final String encoded = jsonEncode({
      'version': formatVersion,
      'recordingId': recordingId,
      'audioSha256': audioSha256,
      'text': text,
    });
    if (utf8.encode(encoded).length > maximumBytes) {
      throw const FormatException('Превышен размер сохраняемой расшифровки.');
    }
    return encoded;
  }

  factory RecordingTranscript.decode(String source) {
    final Object? value = jsonDecode(source);
    if (value case {
      'version': RecordingTranscript.formatVersion,
      'recordingId': final String id,
      'audioSha256': final String digest,
      'text': final String text,
    }) {
      if (AudioRecording.validId(id) && _sha256.hasMatch(digest)) {
        return RecordingTranscript(
          recordingId: id,
          audioSha256: digest,
          text: text,
        );
      }
    }
    throw const FormatException('Сведения о расшифровке повреждены.');
  }
}
