import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:veles_desktop/data/models/recording_transcript.dart';
import 'package:veles_desktop/data/models/transcript_format.dart';
import 'package:veles_desktop/data/models/transcript_publication.dart';
import 'package:veles_desktop/data/models/transcript_segment.dart';

void main() {
  final RecordingTranscript result = RecordingTranscript(
    recordingId: 'a2222222-2222-4222-8222-222222222222',
    audioSha256: 'a' * 64,
    segments: const [],
  );

  test('roundtrips selected formats without changing canonical metadata', () {
    final Set<TranscriptFormat> selected = {TranscriptFormat.plain};
    final TranscriptPublication pending = TranscriptPublication(
      result,
      selected,
    );
    selected.add(TranscriptFormat.speakers);
    final TranscriptPublication decoded = TranscriptPublication.decode(
      pending.encode(),
    );
    expect(decoded.formats, {TranscriptFormat.plain});
    expect(decoded.transcript.encode(), result.encode());
    expect(jsonDecode(decoded.transcript.encode()), isNot(contains('formats')));
  });

  test('finishes journals written before format selection existed', () {
    final TranscriptPublication decoded = TranscriptPublication.decode(
      result.encode(),
    );
    expect(decoded.formats, {TranscriptFormat.speakers});
    expect(decoded.transcript.encode(), result.encode());
  });

  test(
    'rejects a journal whose nested result exceeds the canonical size limit',
    () {
      final Map<String, Object> metadata = result.toMap();
      metadata['segments'] = [
        const TranscriptSegment(
          startSeconds: 0,
          endSeconds: 1,
          text: '',
          timing: TranscriptTiming.chunk,
          attribution: SpeakerAttribution(1),
        ).toMap(),
      ];
      final int overhead = utf8.encode(jsonEncode(metadata)).length;
      final RecordingTranscript oversized = RecordingTranscript(
        recordingId: result.recordingId,
        audioSha256: result.audioSha256,
        segments: [
          TranscriptSegment(
            startSeconds: 0,
            endSeconds: 1,
            text: 'a' * (RecordingTranscript.maximumBytes - overhead + 1),
            timing: TranscriptTiming.chunk,
            attribution: SpeakerAttribution(1),
          ),
        ],
      );
      final String journal = jsonEncode({
        'version': 1,
        'formats': ['plain'],
        'transcript': oversized.toMap(),
      });
      expect(
        utf8.encode(journal).length,
        lessThan(TranscriptPublication.maximumBytes),
      );
      expect(
        () => TranscriptPublication.decode(journal),
        throwsFormatException,
      );
    },
  );

  for (final List<Object?> formats in [
    [],
    ['unknown'],
    ['plain', 'plain'],
    [null],
  ]) {
    test('rejects invalid publication formats $formats', () {
      expect(
        () => TranscriptPublication.decode(
          jsonEncode({
            'version': 1,
            'formats': formats,
            'transcript': result.toMap(),
          }),
        ),
        throwsFormatException,
      );
    });
  }
}
