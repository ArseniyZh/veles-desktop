import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:veles_desktop/data/models/audio_recording.dart';
import 'package:veles_desktop/data/models/playback_snapshot.dart';
import 'package:veles_desktop/data/services/recording/playback_native.dart';

class PlaybackController extends ChangeNotifier {
  static const Duration _pollInterval = Duration(milliseconds: 150);
  static const double _volumeTolerance = 0.000001;

  PlaybackController({
    required this.audioPath,
    this.native = const PlaybackNative(),
  });
  final String Function(AudioRecording recording) audioPath;
  final PlaybackNative native;
  final ValueNotifier<int> positionChanged = ValueNotifier<int>(0);
  final Stopwatch _clock = Stopwatch();
  PlaybackSnapshot snapshot = const PlaybackSnapshot();
  AudioRecording? selected;
  String? error;
  bool blocked = false;
  bool scrubbing = false;
  double _volume = 1;
  double _speed = 1;
  double get volume => _volume;
  double get speed => _speed;
  bool _desiredPlaying = false;
  bool _processing = false;
  bool _polling = false;
  bool _disposed = false;
  bool _collapsed = false;
  int _generation = 0;
  int? _pendingSeek;
  int? _preview;
  Future<void> _work = Future<void>.value();
  Timer? _timer;

  PlaybackPhase get phase =>
      scrubbing || _preview != null ? PlaybackPhase.seeking : snapshot.phase;
  bool get preparing => snapshot.phase == PlaybackPhase.preparing;
  bool get playing =>
      _desiredPlaying && !blocked && !scrubbing && !preparing && error == null;
  int get durationMs => snapshot.durationMs;
  bool get visible => snapshot.visible;
  bool get expanded => selected != null && !_collapsed;
  double get positionMs {
    if (_preview case final int preview) {
      return preview.toDouble();
    }
    final int elapsed = snapshot.phase == PlaybackPhase.playing
        ? _clock.elapsedMilliseconds
        : 0;
    return (snapshot.positionMs + elapsed * snapshot.speed)
        .clamp(0, durationMs)
        .toDouble();
  }

  void startPolling() {
    if (_disposed) {
      return;
    }
    _timer ??= Timer.periodic(_pollInterval, (_) => unawaited(refresh()));
  }

  Future<void> select(AudioRecording item) {
    final bool wasCollapsed = _collapsed;
    _collapsed = false;
    if (selected?.id == item.id && snapshot.phase != PlaybackPhase.failed) {
      if (wasCollapsed) {
        _notify();
      }
      return _work;
    }
    selected = item;
    _generation++;
    _desiredPlaying = false;
    scrubbing = false;
    _pendingSeek = null;
    _preview = null;
    error = null;
    snapshot = PlaybackSnapshot(
      recordingId: item.id,
      phase: PlaybackPhase.preparing,
      durationMs: item.durationMs,
      visible: snapshot.visible,
    );
    _clock.reset();
    _notify();
    _positionChanged();
    return _schedule();
  }

  Future<void> toggle() {
    if (!expanded || blocked) {
      return Future<void>.value();
    }
    error = null;
    _desiredPlaying = !_desiredPlaying;
    _notify();
    return _schedule();
  }

  Future<void> setBlocked(bool value) {
    if (blocked == value) {
      return _work;
    }
    blocked = value;
    if (value) {
      _desiredPlaying = false;
      scrubbing = false;
      _preview = null;
      _pendingSeek = null;
    }
    _notify();
    _positionChanged();
    return selected == null ? Future<void>.value() : _schedule();
  }

  void beginScrub(double position) {
    if (!_canSeek) {
      return;
    }
    scrubbing = true;
    _preview = position.round().clamp(0, durationMs);
    _notify();
    _positionChanged();
    unawaited(_schedule());
  }

  void updateScrub(double position) {
    if (!scrubbing) {
      return;
    }
    _preview = position.round().clamp(0, durationMs);
    _positionChanged();
  }

  Future<void> endScrub() {
    if (!scrubbing) {
      return _work;
    }
    scrubbing = false;
    _pendingSeek = _preview;
    _notify();
    return _schedule();
  }

  Future<void> cancelScrub() {
    if (!scrubbing) {
      return _work;
    }
    scrubbing = false;
    _preview = null;
    _notify();
    _positionChanged();
    return _schedule();
  }

  Future<void> seek(double position) {
    if (!_canSeek) {
      return Future<void>.value();
    }
    _pendingSeek = position.round().clamp(0, durationMs);
    _preview = _pendingSeek;
    error = null;
    _positionChanged();
    return _schedule();
  }

  Future<void> skip(int milliseconds) => seek(positionMs + milliseconds);

  Future<void> setVolume(double value) {
    if (!value.isFinite || value < 0 || value > 1) {
      throw ArgumentError.value(value, 'volume');
    }
    _volume = value;
    _notify();
    return _schedule();
  }

  Future<void> setSpeed(double value) {
    if (!PlaybackSnapshot.speeds.contains(value)) {
      throw ArgumentError.value(value, 'speed');
    }
    _speed = value;
    _notify();
    return _schedule();
  }

  // Нативный плеер хранит громкость как Float, канал возвращает её как double.
  bool get _optionsPending =>
      (snapshot.volume - _volume).abs() > _volumeTolerance ||
      snapshot.speed != _speed;
  bool get _canSeek =>
      selected != null &&
      !blocked &&
      !preparing &&
      snapshot.phase != PlaybackPhase.failed;

  Future<void> _schedule() {
    if (_disposed) {
      return Future<void>.value();
    }
    if (!_processing) {
      _processing = true;
      _work = _reconcile();
    }
    return _work;
  }

  Future<void> _reconcile() async {
    try {
      while (!_disposed && selected != null) {
        final AudioRecording item = selected!;
        final int generation = _generation;
        try {
          if (item.status == RecordingStatus.failed) {
            await native.pause();
            if (_disposed || generation != _generation) {
              continue;
            }
            error = item.warning ?? 'В записи нет доступного аудиофайла.';
            snapshot = PlaybackSnapshot(
              recordingId: item.id,
              phase: PlaybackPhase.failed,
              durationMs: item.durationMs,
              visible: snapshot.visible,
              error: error,
            );
            _notify();
            break;
          }
          if (snapshot.recordingId != item.id ||
              preparing ||
              snapshot.phase == PlaybackPhase.failed) {
            final PlaybackSnapshot loaded = await native.load(
              item.id,
              audioPath(item),
            );
            if (_disposed || generation != _generation) {
              continue;
            }
            _apply(loaded);
          }
          if (_optionsPending) {
            final PlaybackSnapshot result = await native.setOptions(
              volume: _volume,
              speed: _speed,
            );
            if (_disposed || generation != _generation) {
              continue;
            }
            _apply(result);
          }
          if ((scrubbing ||
                  _pendingSeek != null ||
                  blocked ||
                  !_desiredPlaying) &&
              snapshot.phase == PlaybackPhase.playing) {
            final PlaybackSnapshot paused = await native.pause();
            if (_disposed || generation != _generation) {
              continue;
            }
            _apply(paused);
          }
          if (_pendingSeek case final int target) {
            _pendingSeek = null;
            final PlaybackSnapshot result = await native.seek(item.id, target);
            if (_disposed || generation != _generation) {
              continue;
            }
            _apply(result);
            if (result.phase == PlaybackPhase.ended && _pendingSeek == null) {
              _desiredPlaying = false;
            }
            if (_pendingSeek == null && !scrubbing) {
              _preview = null;
              _positionChanged();
            }
          }
          if (_pendingSeek != null || _optionsPending) {
            continue;
          }
          final bool shouldPlay = _desiredPlaying && !blocked && !scrubbing;
          if (shouldPlay != (snapshot.phase == PlaybackPhase.playing)) {
            final PlaybackSnapshot result = shouldPlay
                ? await native.play(item.id)
                : await native.pause();
            if (_disposed || generation != _generation) {
              continue;
            }
            _apply(result);
            continue;
          }
          break;
        } catch (failure) {
          if (_disposed || generation != _generation) {
            continue;
          }
          error = failure is PlatformException
              ? failure.message ?? 'Ошибка воспроизведения.'
              : failure.toString();
          _desiredPlaying = false;
          _pendingSeek = null;
          _preview = null;
          scrubbing = false;
          snapshot = PlaybackSnapshot(
            recordingId: item.id,
            phase: PlaybackPhase.failed,
            durationMs: snapshot.durationMs,
            error: error,
            visible: snapshot.visible,
          );
          _clock.reset();
          _notify();
          _positionChanged();
          break;
        }
      }
    } finally {
      _processing = false;
    }
  }

  Future<void> refresh() async {
    if (_disposed || _polling || _processing) {
      return;
    }
    _polling = true;
    final int generation = _generation;
    try {
      final PlaybackSnapshot value = await native.status();
      if (_disposed || generation != _generation || _processing) {
        return;
      }
      if (value.recordingId != selected?.id) {
        return;
      }
      if (value.revision < snapshot.revision) {
        return;
      }
      if (value.phase == PlaybackPhase.ended ||
          value.phase == PlaybackPhase.failed ||
          (snapshot.phase == PlaybackPhase.playing &&
              value.phase == PlaybackPhase.paused)) {
        _desiredPlaying = false;
      }
      _apply(value);
    } catch (failure) {
      if (!_disposed && generation == _generation) {
        error = failure is PlatformException
            ? failure.message
            : failure.toString();
        _notify();
      }
    } finally {
      _polling = false;
    }
  }

  void _apply(PlaybackSnapshot value) {
    final bool changed =
        snapshot.recordingId != value.recordingId ||
        snapshot.phase != value.phase ||
        snapshot.durationMs != value.durationMs ||
        snapshot.visible != value.visible ||
        snapshot.volume != value.volume ||
        snapshot.speed != value.speed ||
        error != value.error;
    snapshot = value;
    error = value.error;
    _clock
      ..reset()
      ..start();
    _positionChanged();
    if (changed) {
      _notify();
    }
  }

  void _positionChanged() {
    if (!_disposed) {
      positionChanged.value++;
    }
  }

  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  Future<void> collapse() async {
    if (_disposed || selected == null) {
      return;
    }
    final int generation = _generation;
    final bool hadError = error != null;
    _collapsed = true;
    await pause();
    // Новая ошибка паузы должна оставаться видимой, не меняя более поздний выбор.
    if (!_disposed &&
        generation == _generation &&
        _collapsed &&
        !hadError &&
        error != null) {
      _collapsed = false;
      _notify();
    }
  }

  Future<void> pause() async {
    _desiredPlaying = false;
    scrubbing = false;
    _pendingSeek = null;
    _preview = null;
    _notify();
    _positionChanged();
    await _schedule();
  }

  Future<void> release(String id) async {
    if (_disposed || selected?.id != id) return;
    final int generation = ++_generation;
    selected = null;
    _desiredPlaying = false;
    scrubbing = false;
    _pendingSeek = null;
    _preview = null;
    error = null;
    _clock.stop();
    _clock.reset();
    snapshot = PlaybackSnapshot(
      visible: snapshot.visible,
      volume: _volume,
      speed: _speed,
    );
    _notify();
    _positionChanged();
    await _work;
    if (!_disposed && generation == _generation && selected == null) {
      await native.close();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _clock.stop();
    positionChanged.dispose();
    super.dispose();
  }
}
