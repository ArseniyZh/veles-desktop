import 'package:flutter_test/flutter_test.dart';
import 'package:veles_desktop/data/models/recording_transcript.dart';
import 'package:veles_desktop/data/models/transcript_segment.dart';

void main() {
  RecordingTranscript transcript(List<TranscriptSegment> segments) =>
      RecordingTranscript(
        recordingId: 'a2222222-2222-4222-8222-222222222222',
        audioSha256: 'a' * 64,
        segments: segments,
      );

  test('exports absolute timestamps and start/end markers', () {
    final RecordingTranscript result = transcript(const [
      TranscriptSegment(
        startSeconds: 2.75,
        endSeconds: 9.2,
        text: 'Первая фраза.',
        timing: TranscriptTiming.chunk,
      ),
      TranscriptSegment(
        startSeconds: 3661.9,
        endSeconds: 3665,
        text: 'После паузы.',
        timing: TranscriptTiming.chunk,
      ),
    ]);
    expect(
      result.formattedText,
      '[начало записи]\n\n[00:00:02]\nПервая фраза.\n\n'
      '[01:01:01]\nПосле паузы.\n\n[конец записи]\n',
    );
    final RecordingTranscript restored = RecordingTranscript.decode(
      result.encode(),
    );
    expect(restored.formattedText, result.formattedText);
    expect(restored.segments.first.startSeconds, 2.75);
    expect(restored.segments.first.timing, TranscriptTiming.chunk);
  });

  test('empty recognition has no text export or speech', () {
    final RecordingTranscript result = transcript(const []);
    expect(result.hasSpeech, isFalse);
    expect(result.formattedText, isEmpty);
    expect(RecordingTranscript.decode(result.encode()).segments, isEmpty);
  });

  test('recording transcript owns an immutable snapshot of its segments', () {
    final List<TranscriptSegment> source = [
      const TranscriptSegment(
        startSeconds: 0,
        endSeconds: 1,
        text: 'Фраза.',
        timing: TranscriptTiming.chunk,
      ),
    ];
    final RecordingTranscript result = transcript(source);
    source.clear();
    expect(result.hasSpeech, isTrue);
    expect(result.segments, hasLength(1));
    expect(() => result.segments.clear(), throwsUnsupportedError);
  });

  test('rejects invalid programmatic segments before persistence', () {
    for (final TranscriptSegment invalid in [
      const TranscriptSegment(
        startSeconds: -1,
        endSeconds: 1,
        text: 'Фраза.',
        timing: TranscriptTiming.chunk,
      ),
      const TranscriptSegment(
        startSeconds: 0,
        endSeconds: 1,
        text: ' \n',
        timing: TranscriptTiming.chunk,
      ),
    ]) {
      expect(() => transcript([invalid]), throwsFormatException);
    }
  });

  test('rejects invalid and unordered segment intervals', () {
    Map<String, Object> segment(double start, double end) => {
      'start_seconds': start,
      'end_seconds': end,
      'text': 'Фраза',
      'timing': 'chunk',
    };
    for (final List<Object?> invalid in [
      [segment(-1, 2)],
      [segment(2, 1)],
      [segment(0, double.infinity)],
      [segment(5, 6), segment(1, 2)],
      [
        {...segment(0, 1), 'timing': 'unknown'},
      ],
    ]) {
      expect(
        () => TranscriptSegment.decodeList(invalid),
        throwsFormatException,
      );
    }
  });

  test('preserves ordered model intervals despite floating point overlap', () {
    final List<TranscriptSegment> result = TranscriptSegment.decodeList([
      {
        'start_seconds': 0,
        'end_seconds': 2.9000000000000004,
        'text': 'Первая.',
        'timing': 'chunk',
      },
      {
        'start_seconds': 2.9,
        'end_seconds': 4,
        'text': 'Вторая.',
        'timing': 'chunk',
      },
    ]);
    expect(result.last.startSeconds, 2.9);
  });
}
