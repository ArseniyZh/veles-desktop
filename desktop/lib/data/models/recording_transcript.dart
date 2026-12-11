import 'dart:convert';
import 'dart:math' as math;

import 'package:veles_desktop/data/models/audio_recording.dart';
import 'package:veles_desktop/data/models/transcript_format.dart';
import 'package:veles_desktop/data/models/transcript_segment.dart';

class RecordingTranscript {
  static const formatVersion = 4;
  static const maximumBytes = 16 * 1024 * 1024;
  static const _maximumSpeakerPauseSeconds = 3.0;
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
  String get text => segments
      .map((TranscriptSegment item) => item.text.trim())
      .where((String text) => text.isNotEmpty)
      .join('\n');
  bool get hasSpeech => segments.isNotEmpty;

  String get formattedText => _formatBlocks(_speakerBlocks);

  String exportText(TranscriptFormat format) {
    switch (format) {
      case TranscriptFormat.plain:
        final String plain = text;
        return plain.isEmpty ? '' : '$plain\n';
      case TranscriptFormat.speakers:
        return formattedText;
    }
  }

  // Предыдущий автоматический экспорт нужен для безопасного обновления TXT.
  String get ungroupedFormattedText =>
      _formatBlocks(segments.map((TranscriptSegment segment) => [segment]));

  Iterable<List<TranscriptSegment>> get _speakerBlocks sync* {
    List<TranscriptSegment> block = [];
    double end = 0;
    for (final TranscriptSegment segment in segments) {
      bool continues = false;
      if (block.isNotEmpty) {
        final TranscriptAttribution previous = block.last.attribution;
        final TranscriptAttribution current = segment.attribution;
        continues =
            previous is SpeakerAttribution &&
            current is SpeakerAttribution &&
            previous.id == current.id &&
            segment.startSeconds <= end + _maximumSpeakerPauseSeconds;
      }
      if (!continues && block.isNotEmpty) {
        yield block;
        block = [];
      }
      end = continues ? math.max(end, segment.endSeconds) : segment.endSeconds;
      block.add(segment);
    }
    if (block.isNotEmpty) yield block;
  }

  String _formatBlocks(Iterable<List<TranscriptSegment>> blocks) {
    if (!hasSpeech) return '';
    final StringBuffer output = StringBuffer('[начало записи]\n\n');
    for (final List<TranscriptSegment> block in blocks) {
      final String attribution = switch (block.first.attribution) {
        SpeakerAttribution(:final int id) => 'спикер $id',
        OverlappingSpeech() => 'одновременная речь',
      };
      final double end = block.fold<double>(
        block.first.endSeconds,
        (double value, TranscriptSegment segment) =>
            math.max(value, segment.endSeconds),
      );
      output.writeln(
        '[${_timestamp(block.first.startSeconds)} - ${_timestamp(end)}] [$attribution]:',
      );
      for (final TranscriptSegment segment in block) {
        if (segment.text.trim().isNotEmpty) output.writeln(segment.text.trim());
      }
      output.writeln();
    }
    output.writeln('[конец записи]');
    return output.toString();
  }

  static String _timestamp(double value) {
    final int seconds = value.floor();
    final String hours = (seconds ~/ 3600).toString().padLeft(2, '0');
    final String minutes = (seconds ~/ 60 % 60).toString().padLeft(2, '0');
    final String remainder = (seconds % 60).toString().padLeft(2, '0');
    return '$hours:$minutes:$remainder';
  }

  String encode() {
    final String encoded = jsonEncode(toMap());
    if (utf8.encode(encoded).length > maximumBytes) {
      throw const FormatException('Превышен размер сохраняемой расшифровки.');
    }
    return encoded;
  }

  Map<String, Object> toMap() => {
    'version': formatVersion,
    'recordingId': recordingId,
    'audioSha256': audioSha256,
    'segments': segments.map((TranscriptSegment item) => item.toMap()).toList(),
  };

  factory RecordingTranscript.decode(String source) =>
      RecordingTranscript.fromMap(jsonDecode(source));

  factory RecordingTranscript.fromMap(Object? value) {
    if (value case {
      'version': final int version,
      'recordingId': final String id,
      'audioSha256': final String digest,
      'segments': final List<Object?> segments,
    }) {
      if ((version == formatVersion || version == 3) &&
          AudioRecording.validId(id) &&
          _sha256.hasMatch(digest)) {
        return RecordingTranscript(
          recordingId: id,
          audioSha256: digest,
          segments: _decodeSegments(version, segments),
        );
      }
    }
    throw const FormatException('Сведения о расшифровке повреждены.');
  }

  static List<TranscriptSegment> _decodeSegments(
    int version,
    List<Object?> segments,
  ) {
    if (version == formatVersion) return TranscriptSegment.decodeList(segments);
    // Прежние метаданные читаются без повторного STT.
    return TranscriptSegment.decodeList([
      for (final Object? entry in segments)
        if (entry is Map<String, Object?>)
          {
            ...entry,
            'attribution': {
              'kind': 'speaker',
              'speaker_id': entry['speaker_id'],
            },
          }
        else
          entry,
    ]);
  }
}
