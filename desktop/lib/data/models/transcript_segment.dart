enum TranscriptTiming { model, chunk }

class TranscriptSegment {
  const TranscriptSegment({
    required this.startSeconds,
    required this.endSeconds,
    required this.text,
    required this.timing,
  });
  final double startSeconds;
  final double endSeconds;
  final String text;
  final TranscriptTiming timing;

  Map<String, Object> toMap() => {
    'start_seconds': startSeconds,
    'end_seconds': endSeconds,
    'text': text,
    'timing': timing.name,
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
      if (!segment.startSeconds.isFinite ||
          !segment.endSeconds.isFinite ||
          segment.startSeconds < previousStart ||
          segment.endSeconds < segment.startSeconds ||
          segment.text.trim().isEmpty) {
        throw const FormatException(
          'Недопустимый порядок или содержимое сегментов расшифровки.',
        );
      }
      previousStart = segment.startSeconds;
    }
  }
}
