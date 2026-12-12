import 'package:veles_desktop/data/models/audio_recording.dart';

enum CapturePhase { idle, preparing, recording, finalizing, failed }

class RecordingSnapshot {
  const RecordingSnapshot({
    this.phase = CapturePhase.idle,
    this.elapsedMs = 0,
    this.systemLevel = 0,
    this.microphoneLevel = 0,
    this.systemEnabled = true,
    this.microphoneEnabled = true,
    this.dictationBusy = false,
    this.message,
    this.completed,
  });
  final CapturePhase phase;
  final int elapsedMs;
  final double systemLevel;
  final double microphoneLevel;
  final bool systemEnabled;
  final bool microphoneEnabled;
  final bool dictationBusy;
  bool get sourcesMuted => !systemEnabled && !microphoneEnabled;
  final String? message;
  final AudioRecording? completed;

  factory RecordingSnapshot.decode(Object? value) {
    if (value case {
      'phase': final String phase,
      'elapsedMs': final int elapsed,
      'systemLevel': final num system,
      'microphoneLevel': final num microphone,
      'systemEnabled': final bool systemEnabled,
      'microphoneEnabled': final bool microphoneEnabled,
      'dictationBusy': final bool dictationBusy,
    }) {
      final CapturePhase? state = CapturePhase.values
          .where((CapturePhase item) => item.name == phase)
          .firstOrNull;
      final Object? message = value['message'];
      if (state != null &&
          elapsed >= 0 &&
          system.isFinite &&
          microphone.isFinite &&
          (message == null || message is String)) {
        return RecordingSnapshot(
          phase: state,
          elapsedMs: elapsed,
          systemLevel: system.toDouble().clamp(0, 1),
          microphoneLevel: microphone.toDouble().clamp(0, 1),
          systemEnabled: systemEnabled,
          microphoneEnabled: microphoneEnabled,
          dictationBusy: dictationBusy,
          message: message as String?,
          completed: value['completed'] == null
              ? null
              : AudioRecording.fromMap(value['completed']),
        );
      }
    }
    throw const FormatException('Некорректное состояние аудиозаписи.');
  }
}
