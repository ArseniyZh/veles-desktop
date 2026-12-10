import 'package:flutter/services.dart';
import 'package:veles_desktop/data/models/playback_snapshot.dart';
import 'package:veles_desktop/data/services/recording/audio_channel.dart';

class PlaybackNative {
  const PlaybackNative();
  static const MethodChannel _channel = audioChannel;

  Future<PlaybackSnapshot> load(String id, String path) async =>
      PlaybackSnapshot.decode(
        await _channel.invokeMethod<Object?>('loadPlayback', {
          'id': id,
          'path': path,
        }),
      );
  Future<PlaybackSnapshot> play(String id) async => PlaybackSnapshot.decode(
    await _channel.invokeMethod<Object?>('play', {'id': id}),
  );
  Future<PlaybackSnapshot> pause() async =>
      PlaybackSnapshot.decode(await _channel.invokeMethod<Object?>('pause'));
  Future<void> close() => _channel.invokeMethod<void>('closePlayback');
  Future<PlaybackSnapshot> seek(String id, int positionMs) async =>
      PlaybackSnapshot.decode(
        await _channel.invokeMethod<Object?>('seek', {
          'id': id,
          'positionMs': positionMs,
        }),
      );
  Future<PlaybackSnapshot> status() async => PlaybackSnapshot.decode(
    await _channel.invokeMethod<Object?>('playbackStatus'),
  );
  Future<PlaybackSnapshot> setOptions({
    required double volume,
    required double speed,
  }) async => PlaybackSnapshot.decode(
    await _channel.invokeMethod<Object?>('playbackOptions', {
      'volume': volume,
      'speed': speed,
    }),
  );
}
