import 'package:veles_desktop/data/models/audio_recording.dart';
import 'package:veles_desktop/ui/features/recordings/recording_date.dart';

sealed class RecordingEntry {
  const RecordingEntry();
  String get key;
}

class RecordingDay extends RecordingEntry {
  const RecordingDay(this.date);
  final DateTime date;
  @override
  String get key => 'day:${date.year}-${date.month}-${date.day}';
}

class RecordingItem extends RecordingEntry {
  const RecordingItem(
    this.recording, {
    required this.first,
    required this.last,
  });
  final AudioRecording recording;
  final bool first;
  final bool last;
  @override
  String get key => 'recording:${recording.id}';
}

class RecordingTimeline {
  RecordingTimeline(List<AudioRecording> recordings) {
    final List<AudioRecording> sorted = List.of(recordings)
      ..sort((AudioRecording a, AudioRecording b) {
        final int time = b.createdAt.compareTo(a.createdAt);
        return time != 0 ? time : a.id.compareTo(b.id);
      });
    final List<RecordingEntry> rows = [];
    for (int index = 0; index < sorted.length; index++) {
      final AudioRecording recording = sorted[index];
      final DateTime day = RecordingDate.day(recording.createdAt);
      final bool first =
          index == 0 || day != RecordingDate.day(sorted[index - 1].createdAt);
      final bool last =
          index == sorted.length - 1 ||
          day != RecordingDate.day(sorted[index + 1].createdAt);
      if (first) rows.add(RecordingDay(day));
      rows.add(RecordingItem(recording, first: first, last: last));
    }
    entries = List.unmodifiable(rows);
    indices = Map.unmodifiable({
      for (int index = 0; index < entries.length; index++)
        entries[index].key: index,
    });
  }

  late final List<RecordingEntry> entries;
  late final Map<String, int> indices;
}
