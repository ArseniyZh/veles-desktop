import 'package:flutter_test/flutter_test.dart';
import 'package:veles_desktop/data/models/audio_recording.dart';
import 'package:veles_desktop/ui/features/recordings/recording_date.dart';
import 'package:veles_desktop/ui/features/recordings/recording_timeline.dart';

AudioRecording recording(String id, DateTime date) => AudioRecording(
  id: id,
  createdAt: date,
  durationMs: 1000,
  status: RecordingStatus.ready,
  microphoneName: 'Mic',
);

void main() {
  test('Groups unsorted input by local calendar day without mutating it', () {
    final List<AudioRecording> source = [
      recording('older', DateTime(2025, 12, 30, 12)),
      recording('today-early', DateTime(2026, 1, 1, 8).toUtc()),
      recording('yesterday', DateTime(2025, 12, 31, 23, 59).toUtc()),
      recording('today-late', DateTime(2026, 1, 1, 20)),
    ];
    final RecordingTimeline timeline = RecordingTimeline(source);
    expect(
      timeline.entries.whereType<RecordingDay>().map(
        (RecordingDay row) =>
            RecordingDate.group(row.date, DateTime(2026, 1, 1)),
      ),
      ['Сегодня', 'Вчера', '30 декабря 2025'],
    );
    final List<RecordingItem> items = timeline.entries
        .whereType<RecordingItem>()
        .toList();
    expect(items.map((RecordingItem row) => row.recording.id), [
      'today-late',
      'today-early',
      'yesterday',
      'older',
    ]);
    expect(items.map((RecordingItem row) => (row.first, row.last)), [
      (true, false),
      (false, true),
      (true, true),
      (true, true),
    ]);
    expect(source.first.id, 'older');
  });

  test('Calendar labels handle month, year and daylight-saving boundaries', () {
    for (final (DateTime now, DateTime yesterday) in [
      (DateTime(2026, 1, 1, 0, 1), DateTime(2025, 12, 31, 23, 59)),
      (DateTime(2026, 3, 1, 0, 1), DateTime(2026, 2, 28, 23, 59)),
      (DateTime(2026, 3, 9, 0, 1), DateTime(2026, 3, 8, 0, 1)),
      (DateTime(2026, 11, 2, 0, 1), DateTime(2026, 11, 1, 0, 1)),
    ]) {
      expect(RecordingDate.group(yesterday.toUtc(), now), 'Вчера');
      expect(RecordingDate.group(now.toUtc(), now), 'Сегодня');
    }
  });

  test(
    'Identical timestamps have deterministic order and stable child indices',
    () {
      final DateTime date = DateTime(2026, 12, 10);
      final RecordingTimeline before = RecordingTimeline([
        recording('b', date),
        recording('a', date),
      ]);
      final RecordingTimeline after = RecordingTimeline([
        recording('new', DateTime(2026, 12, 11)),
        recording('b', date),
        recording('a', date),
      ]);
      expect(
        before.entries.whereType<RecordingItem>().map(
          (RecordingItem row) => row.recording.id,
        ),
        ['a', 'b'],
      );
      expect(after.entries[after.indices['recording:b']!].key, 'recording:b');
      expect(RecordingTimeline([]).entries, isEmpty);
    },
  );
}
