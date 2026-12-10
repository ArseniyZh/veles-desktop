import 'dart:convert';

import 'package:veles_desktop/data/models/audio_recording.dart';
import 'package:veles_desktop/data/models/transcript_segment.dart';

class RecordingTranscript {
  static const formatVersion = 2;
  static const maximumBytes = 16 * 1024 * 1024;
  static final RegExp _sha256 = RegExp(r'^[a-f0-9]{64}$');
  RecordingTranscript({
    required this.recordingId,
    required this.audioSha256,
    required List<TranscriptSegment> segments,
  }) : segments = List<TranscriptSegment>.unmodifiable(segments) {
    TranscriptSegment.validateList(this.segments);
  }
  final String recordingId;
  final String audioSha256;
  final List<TranscriptSegment> segments;
  String get text =>
      segments.map((TranscriptSegment item) => item.text).join('\n');
  bool get hasSpeech => segments.isNotEmpty;

  String get formattedText {
    if (!hasSpeech) return '';
    final StringBuffer output = StringBuffer('[начало записи]\n\n');
    for (final TranscriptSegment segment in segments) {
      final int seconds = segment.startSeconds.floor();
      final String hours = (seconds ~/ 3600).toString().padLeft(2, '0');
      final String minutes = (seconds ~/ 60 % 60).toString().padLeft(2, '0');
      final String remainder = (seconds % 60).toString().padLeft(2, '0');
      output.writeln('[$hours:$minutes:$remainder]');
      output.writeln(segment.text.trim());
      output.writeln();
    }
    output.writeln('[конец записи]');
    return output.toString();
  }

  String encode() {
    final String encoded = jsonEncode({
      'version': formatVersion,
      'recordingId': recordingId,
      'audioSha256': audioSha256,
      'segments': segments
          .map((TranscriptSegment item) => item.toMap())
          .toList(),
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
      'segments': final List<Object?> segments,
    }) {
      if (AudioRecording.validId(id) && _sha256.hasMatch(digest)) {
        return RecordingTranscript(
          recordingId: id,
          audioSha256: digest,
          segments: TranscriptSegment.decodeList(segments),
        );
      }
    }
    throw const FormatException('Сведения о расшифровке повреждены.');
  }
}
