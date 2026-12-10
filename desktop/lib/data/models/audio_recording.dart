import 'dart:convert';

import 'package:veles_desktop/data/services/storage/app_database.dart';

enum RecordingStatus { ready, interrupted, failed }

class AudioRecording {
  const AudioRecording({
    required this.id,
    required this.createdAt,
    required this.durationMs,
    required this.status,
    required this.microphoneName,
    this.warning,
  });

  final String id;
  final DateTime createdAt;
  final int durationMs;
  final RecordingStatus status;
  final String microphoneName;
  final String? warning;

  static final RegExp _identifier = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  );
  static bool validId(String value) => _identifier.hasMatch(value);

  factory AudioRecording.decode(String source) =>
      AudioRecording.fromMap(jsonDecode(source));

  factory AudioRecording.fromMap(Object? value) {
    if (value case {
      'id': final String id,
      'createdAt': final String date,
      'durationMs': final int duration,
      'status': final String status,
      'microphoneName': final String microphone,
    }) {
      final DateTime? created = DateTime.tryParse(date);
      final RecordingStatus? state = RecordingStatus.values
          .where((RecordingStatus item) => item.name == status)
          .firstOrNull;
      final Object? warning = value['warning'];
      if (validId(id) &&
          created != null &&
          duration >= 0 &&
          state != null &&
          (warning == null || warning is String)) {
        return AudioRecording(
          id: id,
          createdAt: created,
          durationMs: duration,
          status: state,
          microphoneName: microphone,
          warning: warning as String?,
        );
      }
    }
    throw const FormatException('Некорректные сведения о записи.');
  }

  factory AudioRecording.fromRow(Recording row) => AudioRecording(
    id: row.id,
    createdAt: row.createdAt,
    durationMs: row.durationMs,
    status: RecordingStatus.values.byName(row.status),
    microphoneName: row.microphoneName,
    warning: row.warning,
  );

  String get title {
    final DateTime date = createdAt.toLocal();
    String two(int value) => value.toString().padLeft(2, '0');
    return '${two(date.day)}.${two(date.month)}.${date.year} · ${two(date.hour)}:${two(date.minute)}';
  }
}
