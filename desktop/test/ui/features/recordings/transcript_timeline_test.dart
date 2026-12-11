import 'package:flutter_test/flutter_test.dart';
import 'package:veles_desktop/data/models/transcript_segment.dart';
import 'package:veles_desktop/ui/features/recordings/playback/transcript_timeline.dart';

TranscriptSegment cue(double start, double end, {String text = 'Реплика'}) =>
    TranscriptSegment(
      startSeconds: start,
      endSeconds: end,
      text: text,
      timing: TranscriptTiming.chunk,
      attribution: const OverlappingSpeech(),
    );

void main() {
  test('highlights only inside an interval, including exact start and excluding end', () {
    final TranscriptTimeline timeline = TranscriptTimeline([
      cue(1, 2),
      cue(3, 5),
    ]);
    expect(timeline.activeAt(999), isNull);
    expect(timeline.activeAt(1000), 0);
    expect(timeline.activeAt(1999.9), 0);
    expect(timeline.activeAt(2000), isNull);
    expect(timeline.activeAt(2999), isNull);
    expect(timeline.activeAt(3000), 1);
    expect(timeline.activeAt(5000), isNull);
    expect(timeline.anchorAt(2500), 0);
  });
  test(
    'chooses the latest active interval and handles nested and empty overlaps',
    () {
      final TranscriptTimeline timeline = TranscriptTimeline([
        cue(0, 10),
        cue(1, 2),
        cue(3, 4, text: ''),
        cue(5, 6),
      ]);
      expect(timeline.activeAt(1500), 1);
      expect(timeline.activeAt(2500), 0);
      expect(timeline.activeAt(5500), 2);
      expect(timeline.activeAt(6500), 0);
      expect(timeline.activeAt(10000), isNull);
      expect(TranscriptTimeline([]).activeAt(0), isNull);
    },
  );
  test('locates distant intervals after forward and backward seeks', () {
    final TranscriptTimeline timeline = TranscriptTimeline(
      List.generate(12000, (int index) => cue(index.toDouble(), index + 0.5)),
    );
    expect(timeline.activeAt(11999250), 11999);
    expect(timeline.activeAt(250), 0);
    expect(timeline.activeAt(1000750), isNull);
  });
}
