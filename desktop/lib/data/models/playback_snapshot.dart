enum PlaybackPhase { idle, preparing, paused, playing, seeking, ended, failed }

class PlaybackSnapshot {
  const PlaybackSnapshot({
    this.recordingId,
    this.phase = PlaybackPhase.idle,
    this.positionMs = 0,
    this.durationMs = 0,
    this.revision = 0,
    this.visible = true,
    this.volume = 1,
    this.speed = 1,
    this.error,
  });
  final String? recordingId;
  final PlaybackPhase phase;
  final int positionMs;
  final int durationMs;
  final int revision;
  final bool visible;
  final double volume;
  final double speed;
  static const List<double> speeds = [0.5, 1, 1.5, 2];
  final String? error;

  factory PlaybackSnapshot.decode(Object? value) {
    if (value case {
      'phase': final String phase,
      'positionMs': final int position,
      'durationMs': final int duration,
      'revision': final int revision,
    }) {
      final PlaybackPhase? state = PlaybackPhase.values
          .where((PlaybackPhase item) => item.name == phase)
          .firstOrNull;
      final Object? id = value['recordingId'];
      final Object? error = value['error'];
      final Object? visible = value['visible'];
      final Object volume = value['volume'] ?? 1;
      final Object speed = value['speed'] ?? 1;
      if (state != null &&
          position >= 0 &&
          duration >= 0 &&
          revision >= 0 &&
          (id == null || id is String) &&
          (error == null || error is String) &&
          (visible == null || visible is bool) &&
          volume is num &&
          volume.isFinite &&
          volume >= 0 &&
          volume <= 1 &&
          speed is num &&
          speeds.contains(speed)) {
        return PlaybackSnapshot(
          recordingId: id as String?,
          phase: state,
          positionMs: position.clamp(0, duration),
          durationMs: duration,
          revision: revision,
          visible: visible != false,
          volume: volume.toDouble(),
          speed: speed.toDouble(),
          error: error as String?,
        );
      }
    }
    throw const FormatException('Некорректное состояние плеера.');
  }
}
