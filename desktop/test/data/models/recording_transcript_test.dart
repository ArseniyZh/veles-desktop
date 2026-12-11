import 'package:flutter_test/flutter_test.dart';
import 'package:veles_desktop/data/models/recording_transcript.dart';
import 'package:veles_desktop/data/models/transcript_segment.dart';
import 'package:veles_desktop/data/models/transcript_format.dart';

void main() {
  RecordingTranscript transcript(List<TranscriptSegment> segments) =>
      RecordingTranscript(
        recordingId: 'a2222222-2222-4222-8222-222222222222',
        audioSha256: 'a' * 64,
        segments: segments,
      );

  test(
    'plain export contains only recognized text and preserves segment lines',
    () {
      final RecordingTranscript result = transcript(const [
        TranscriptSegment(
          startSeconds: 1,
          endSeconds: 3,
          text: ' Привет. ',
          timing: TranscriptTiming.chunk,
          attribution: SpeakerAttribution(1),
        ),
        TranscriptSegment(
          startSeconds: 3,
          endSeconds: 4,
          text: '',
          timing: TranscriptTiming.chunk,
          attribution: OverlappingSpeech(),
        ),
        TranscriptSegment(
          startSeconds: 4,
          endSeconds: 6,
          text: 'Как дела?',
          timing: TranscriptTiming.chunk,
          attribution: SpeakerAttribution(2),
        ),
      ]);
      expect(result.exportText(TranscriptFormat.plain), 'Привет.\nКак дела?\n');
      expect(
        result.exportText(TranscriptFormat.speakers),
        contains('[00:00:04 - 00:00:06] [спикер 2]:'),
      );
      expect(result.segments, hasLength(3));
    },
  );
  test('exports absolute timestamps and start/end markers', () {
    final RecordingTranscript result = transcript(const [
      TranscriptSegment(
        startSeconds: 2.75,
        endSeconds: 9.2,
        text: 'Первая фраза.',
        timing: TranscriptTiming.chunk,
        attribution: SpeakerAttribution(1),
      ),
      TranscriptSegment(
        startSeconds: 3661.9,
        endSeconds: 3665,
        text: 'После паузы.',
        timing: TranscriptTiming.chunk,
        attribution: SpeakerAttribution(2),
      ),
    ]);
    expect(
      result.formattedText,
      '[начало записи]\n\n[00:00:02 - 00:00:09] [спикер 1]:\nПервая фраза.\n\n'
      '[01:01:01 - 01:01:05] [спикер 2]:\nПосле паузы.\n\n[конец записи]\n',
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
        attribution: SpeakerAttribution(1),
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
        attribution: SpeakerAttribution(1),
      ),
      const TranscriptSegment(
        startSeconds: 0,
        endSeconds: 1,
        text: ' \n',
        timing: TranscriptTiming.chunk,
        attribution: SpeakerAttribution(1),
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
      'attribution': {'kind': 'speaker', 'speaker_id': 1},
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
        'attribution': {'kind': 'speaker', 'speaker_id': 1},
      },
      {
        'start_seconds': 2.9,
        'end_seconds': 4,
        'text': 'Вторая.',
        'timing': 'chunk',
        'attribution': {'kind': 'speaker', 'speaker_id': 1},
      },
    ]);
    expect(result.last.startSeconds, 2.9);
  });
  test('rejects missing or contradictory speech attribution', () {
    final Map<String, Object> segment = {
      'start_seconds': 0,
      'end_seconds': 2,
      'text': 'Фраза',
      'timing': 'chunk',
    };
    for (final Object? attribution in [
      null,
      {'kind': 'speaker'},
      {'kind': 'speaker', 'speaker_id': 0},
      {'kind': 'speaker', 'speaker_id': -1},
      {'kind': 'speaker', 'speaker_id': '1'},
      {'kind': 'unknown'},
      {'kind': 'overlap', 'speaker_id': 1},
    ]) {
      expect(
        () => TranscriptSegment.decodeList([
          {...segment, 'attribution': attribution},
        ]),
        throwsFormatException,
      );
    }
  });

  test('exports overlap without a speaker number and keeps unattributed empty speech', () {
    final RecordingTranscript result = transcript(const [
      TranscriptSegment(
        startSeconds: 1,
        endSeconds: 3,
        text: 'Смешанная речь.',
        timing: TranscriptTiming.chunk,
        attribution: OverlappingSpeech(),
      ),
      TranscriptSegment(
        startSeconds: 3,
        endSeconds: 4,
        text: '',
        timing: TranscriptTiming.chunk,
        attribution: OverlappingSpeech(),
      ),
      TranscriptSegment(
        startSeconds: 5,
        endSeconds: 8,
        text: 'Продолжение.',
        timing: TranscriptTiming.chunk,
        attribution: SpeakerAttribution(1),
      ),
    ]);
    expect(
      result.formattedText,
      '[начало записи]\n\n[00:00:01 - 00:00:03] [одновременная речь]:\nСмешанная речь.\n\n'
      '[00:00:03 - 00:00:04] [одновременная речь]:\n\n'
      '[00:00:05 - 00:00:08] [спикер 1]:\nПродолжение.\n\n[конец записи]\n',
    );
    final RecordingTranscript restored = RecordingTranscript.decode(
      result.encode(),
    );
    expect(restored.formattedText, result.formattedText);
    expect(restored.segments.first.toMap()['attribution'], {'kind': 'overlap'});
  });

  test(
    'retains a ready version 3 transcript without rerunning recognition',
    () {
      final RecordingTranscript result = RecordingTranscript.decode('''{
      "version":3, "recordingId":"a2222222-2222-4222-8222-222222222222", "audioSha256":"${'a' * 64}",
      "segments":[{"start_seconds":1,"end_seconds":3,"text":"Прежняя запись.","timing":"chunk","speaker_id":2}]
    }''');
      expect(result.formattedText, contains('[спикер 2]:\nПрежняя запись.'));
      expect(
        result.segments.single.attribution,
        isA<SpeakerAttribution>().having(
          (SpeakerAttribution value) => value.id,
          'id',
          2,
        ),
      );
      expect(
        RecordingTranscript.decode(result.encode()).formattedText,
        result.formattedText,
      );
    },
  );
  TranscriptSegment spoken(
    double start,
    double end,
    String text, {
    int speaker = 2,
  }) => TranscriptSegment(
    startSeconds: start,
    endSeconds: end,
    text: text,
    timing: TranscriptTiming.chunk,
    attribution: SpeakerAttribution(speaker),
  );

  test(
    'groups consecutive speaker fragments and preserves raw timed segments',
    () {
      final RecordingTranscript result = transcript([
        spoken(3.2, 4.9, 'Мирал.'),
        spoken(5.1, 7.7, 'Первая мысль.'),
        spoken(8.06, 9.85, 'Вторая мысль.'),
        spoken(10.66, 11.92, 'А Марагас.'),
      ]);
      final String encoded = result.encode();
      expect(
        result.formattedText,
        '[начало записи]\n\n[00:00:03 - 00:00:11] [спикер 2]:\n'
        'Мирал.\nПервая мысль.\nВторая мысль.\nА Марагас.\n\n[конец записи]\n',
      );
      expect(result.encode(), encoded);
      expect(result.segments, hasLength(4));
      expect(result.segments[1].startSeconds, 5.1);
    },
  );

  test('speaker changes and overlap always break a grouped block', () {
    final RecordingTranscript result = transcript([
      spoken(0, 1, 'А', speaker: 1),
      spoken(1, 2, 'Б'),
      spoken(2, 3, 'В', speaker: 1),
      const TranscriptSegment(
        startSeconds: 3,
        endSeconds: 4,
        text: '',
        timing: TranscriptTiming.chunk,
        attribution: OverlappingSpeech(),
      ),
      spoken(4, 5, 'Г', speaker: 1),
    ]);
    expect(
      RegExp(r'\[спикер 1\]').allMatches(result.formattedText),
      hasLength(3),
    );
    expect(
      result.formattedText,
      contains('[00:00:03 - 00:00:04] [одновременная речь]:\n\n'),
    );
  });

  test('a pause longer than three seconds starts a new block', () {
    final RecordingTranscript result = transcript([
      spoken(0, 1, 'А'),
      spoken(4, 5, 'Б'),
      spoken(8.0001, 9, 'В'),
    ]);
    expect(
      result.formattedText,
      '[начало записи]\n\n[00:00:00 - 00:00:05] [спикер 2]:\nА\nБ\n\n'
      '[00:00:08 - 00:00:09] [спикер 2]:\nВ\n\n[конец записи]\n',
    );
  });

  test('nested timed fragments do not shrink a grouped range', () {
    final RecordingTranscript result = transcript([
      spoken(0, 10, 'А'),
      spoken(5, 7, 'Б'),
      spoken(12, 13, 'В'),
    ]);
    expect(
      result.formattedText,
      '[начало записи]\n\n[00:00:00 - 00:00:13] [спикер 2]:\nА\nБ\nВ\n\n[конец записи]\n',
    );
  });
}
