enum TranscriptTiming { model, chunk }

sealed class TranscriptAttribution {
  const TranscriptAttribution();
  Map<String, Object> toMap();

  static TranscriptAttribution decode(Object? value) {
    if (value is Map<Object?, Object?>) {
      switch (value) {
        case {'kind': 'speaker', 'speaker_id': final int id}
            when value.length == 2 && id > 0:
          return SpeakerAttribution(id);
        case {'kind': 'overlap'} when value.length == 1:
          return const OverlappingSpeech();
      }
    }
    throw const FormatException('Недопустимый спикер или тип речи.');
  }
}

final class SpeakerAttribution extends TranscriptAttribution {
  const SpeakerAttribution(this.id);
  final int id;
  @override
  Map<String, Object> toMap() => {'kind': 'speaker', 'speaker_id': id};
}

final class OverlappingSpeech extends TranscriptAttribution {
  const OverlappingSpeech();
  @override
  Map<String, Object> toMap() => {'kind': 'overlap'};
}

class TranscriptSegment {
  const TranscriptSegment({
    required this.startSeconds,
    required this.endSeconds,
    required this.text,
    required this.timing,
    required this.attribution,
  });
  final double startSeconds;
  final double endSeconds;
  final String text;
  final TranscriptTiming timing;
  final TranscriptAttribution attribution;

  Map<String, Object> toMap() => {
    'start_seconds': startSeconds,
    'end_seconds': endSeconds,
    'text': text,
    'timing': timing.name,
    'attribution': attribution.toMap(),
  };

  static List<TranscriptSegment> decodeList(Object? value) {
    if (value is! List<Object?>) {
      throw const FormatException('Core не вернул сегменты расшифровки.');
    }
    final List<TranscriptSegment> segments = [];
    for (final Object? entry in value) {
      if (entry case {
        'start_seconds': final num start,
        'end_seconds': final num end,
        'text': final String text,
        'timing': final String timing,
        'attribution': final Object? attribution,
      }) {
        final TranscriptTiming? source = switch (timing) {
          'model' => TranscriptTiming.model,
          'chunk' => TranscriptTiming.chunk,
          _ => null,
        };
        if (source != null) {
          segments.add(
            TranscriptSegment(
              startSeconds: start.toDouble(),
              endSeconds: end.toDouble(),
              text: text.trim(),
              timing: source,
              attribution: TranscriptAttribution.decode(attribution),
            ),
          );
          continue;
        }
      }
      throw const FormatException('Сегменты расшифровки повреждены.');
    }
    validateList(segments);
    return List<TranscriptSegment>.unmodifiable(segments);
  }

  static void validateList(List<TranscriptSegment> segments) {
    double previousStart = 0;
    for (final TranscriptSegment segment in segments) {
      final TranscriptAttribution attribution = segment.attribution;
      if ((attribution is SpeakerAttribution && attribution.id < 1) ||
          !segment.startSeconds.isFinite ||
          !segment.endSeconds.isFinite ||
          segment.startSeconds < previousStart ||
          segment.endSeconds < segment.startSeconds ||
          (attribution is SpeakerAttribution && segment.text.trim().isEmpty)) {
        throw const FormatException(
          'Недопустимый порядок или содержимое сегментов расшифровки.',
        );
      }
      previousStart = segment.startSeconds;
    }
  }
}
