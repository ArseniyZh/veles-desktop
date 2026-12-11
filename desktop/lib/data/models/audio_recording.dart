import 'dart:convert';

import 'package:path/path.dart' as p;
import 'package:veles_desktop/data/models/recording_file_name.dart';

enum RecordingStatus { ready, interrupted, failed }

enum RecordingOrigin { capture, imported }

class AudioRecording {
  const AudioRecording({
    required this.id,
    required this.createdAt,
    required this.durationMs,
    required this.status,
    this.microphoneName,
    this.origin = RecordingOrigin.capture,
    this.warning,
    this.audioFileName = RecordingFileName.defaultWav,
  });

  final String id;
  final DateTime createdAt;
  final int durationMs;
  final RecordingStatus status;
  final String? microphoneName;
  final RecordingOrigin origin;
  final String? warning;
  final String audioFileName;
  String get title => origin == RecordingOrigin.imported
      ? p.basenameWithoutExtension(audioFileName)
      : RecordingFileName.title(audioFileName);

  AudioRecording withFileName(String value) => AudioRecording(
    id: id,
    createdAt: createdAt,
    durationMs: durationMs,
    status: status,
    microphoneName: microphoneName,
    origin: origin,
    warning: warning,
    audioFileName: value,
  );

  Map<String, Object?> toMap() => {
    'id': id,
    'createdAt': createdAt.toUtc().toIso8601String(),
    'durationMs': durationMs,
    'status': status.name,
    'microphoneName': microphoneName,
    'origin': origin.name,
    'warning': warning,
    'audioFileName': audioFileName,
  };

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
    }) {
      final Object? microphone = value['microphoneName'];
      final Object? source = value['origin'];
      final RecordingOrigin? origin = source == null
          ? RecordingOrigin.capture
          : RecordingOrigin.values
                .where((item) => item.name == source)
                .firstOrNull;
      final DateTime? created = DateTime.tryParse(date);
      final RecordingStatus? state = RecordingStatus.values
          .where((RecordingStatus item) => item.name == status)
          .firstOrNull;
      final Object? warning = value['warning'];
      final Object? fileName = value['audioFileName'];
      if (validId(id) &&
          created != null &&
          duration >= 0 &&
          state != null &&
          origin != null &&
          (microphone is String ||
              (origin == RecordingOrigin.imported && microphone == null)) &&
          (warning == null || warning is String) &&
          ((fileName == null && origin == RecordingOrigin.capture) ||
              (fileName is String && RecordingFileName.valid(fileName)))) {
        return AudioRecording(
          id: id,
          createdAt: created,
          durationMs: duration,
          status: state,
          microphoneName: microphone is String ? microphone : null,
          origin: origin,
          warning: warning as String?,
          audioFileName: fileName is String
              ? fileName
              : RecordingFileName.legacy,
        );
      }
    }
    throw const FormatException('Некорректные сведения о записи.');
  }
}
