import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:veles_desktop/data/models/playback_snapshot.dart';
import 'package:veles_desktop/data/services/recording/playback_native.dart';

class FakePlayback extends PlaybackNative {
  PlaybackSnapshot value = const PlaybackSnapshot();
  final List<int> seeks = [];
  int loads = 0;
  int plays = 0;
  int pauses = 0;
  int closes = 0;
  Completer<void>? loadGate;
  Completer<void>? seekGate;
  bool failLoad = false;
  bool failPause = false;
  Completer<void>? optionsGate;
  final List<(double, double)> options = [];
  bool quantizeVolume = false;

  PlaybackSnapshot update({PlaybackPhase? phase, int? position}) =>
      value = PlaybackSnapshot(
        recordingId: value.recordingId,
        phase: phase ?? value.phase,
        positionMs: position ?? value.positionMs,
        durationMs: value.durationMs,
        revision: value.revision + 1,
        volume: value.volume,
        speed: value.speed,
      );

  @override
  Future<PlaybackSnapshot> load(String id, String path) async {
    loads++;
    await loadGate?.future;
    if (failLoad) {
      throw PlatformException(code: 'playback', message: 'Файл отсутствует');
    }
    value = PlaybackSnapshot(
      recordingId: id,
      phase: PlaybackPhase.paused,
      durationMs: 120000,
      revision: value.revision + 1,
      volume: value.volume,
      speed: value.speed,
    );
    return value;
  }

  @override
  Future<PlaybackSnapshot> play(String id) async {
    plays++;
    return update(phase: PlaybackPhase.playing);
  }

  @override
  Future<PlaybackSnapshot> pause() async {
    if (failPause) {
      throw PlatformException(
        code: 'playback',
        message: 'Не удалось поставить запись на паузу.',
      );
    }
    pauses++;
    return update(phase: PlaybackPhase.paused);
  }

  @override
  Future<PlaybackSnapshot> seek(String id, int positionMs) async {
    seeks.add(positionMs);
    await seekGate?.future;
    return update(
      position: positionMs,
      phase: positionMs == value.durationMs
          ? PlaybackPhase.ended
          : PlaybackPhase.paused,
    );
  }

  @override
  Future<void> close() async {
    closes++;
    value = PlaybackSnapshot(
      volume: value.volume,
      speed: value.speed,
      revision: value.revision + 1,
    );
  }

  @override
  Future<PlaybackSnapshot> status() async => value;

  @override
  Future<PlaybackSnapshot> setOptions({
    required double volume,
    required double speed,
  }) async {
    options.add((volume, speed));
    await optionsGate?.future;
    return value = PlaybackSnapshot(
      recordingId: value.recordingId,
      phase: value.phase,
      positionMs: value.positionMs,
      durationMs: value.durationMs,
      revision: value.revision + 1,
      volume: quantizeVolume ? Float32List.fromList([volume])[0] : volume,
      speed: speed,
    );
  }
}
