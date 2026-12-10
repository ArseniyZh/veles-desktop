import 'package:flutter/services.dart';
import 'package:veles_desktop/data/models/waveform_data.dart';
import 'package:veles_desktop/data/services/recording/audio_channel.dart';

class WaveformNative {
  const WaveformNative();
  static const MethodChannel _channel = audioChannel;
  Future<WaveformData> extract(String id, String path) async =>
      WaveformData.decode(
        await _channel.invokeMethod<Object?>('waveform', {
          'id': id,
          'path': path,
        }),
      );
  Future<void> cancel() => _channel.invokeMethod<void>('cancelWaveform');
  Future<void> forget(String id) =>
      _channel.invokeMethod<void>('forgetWaveform', {'id': id});
}
