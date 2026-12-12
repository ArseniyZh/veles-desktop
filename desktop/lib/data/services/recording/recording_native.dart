import 'package:flutter/services.dart';
import 'package:veles_desktop/data/models/audio_source.dart';
import 'package:veles_desktop/data/models/recording_snapshot.dart';
import 'package:veles_desktop/data/services/recording/audio_channel.dart';
import 'package:veles_desktop/data/models/audio_recording.dart';
import 'package:veles_desktop/data/models/recording_file_name.dart';

class RecordingNative {
  const RecordingNative();
  static const MethodChannel _channel = audioChannel;

  void onQuit(
    Future<void> Function()? callback, {
    void Function()? onSettings,
  }) {
    if (callback == null) {
      _channel.setMethodCallHandler(null);
      return;
    }
    _channel.setMethodCallHandler((MethodCall call) async {
      if (call.method == 'showSettings') {
        onSettings?.call();
        return;
      }
      if (call.method != 'quitRequested') {
        throw MissingPluginException();
      }
      await callback();
    });
  }

  Future<void> configure(String root) =>
      _channel.invokeMethod<void>('configure', {'root': root});
  Future<void> activate() => _channel.invokeMethod<void>('activate');
  Future<AudioRecording?> importAudio() async {
    final Object? result = await _channel.invokeMethod<Object?>('importAudio', {
      'extensions': RecordingFileName.extensions.toList(),
    });
    return result == null ? null : AudioRecording.fromMap(result);
  }

  Future<void> finishAudioImport(String id) =>
      _channel.invokeMethod<void>('finishAudioImport', {'id': id});
  Future<void> cancelAudioImport() =>
      _channel.invokeMethod<void>('cancelAudioImport');
  Future<void> start() => _channel.invokeMethod<void>('start');
  Future<void> stop() => _channel.invokeMethod<void>('stop');
  Future<RecordingSnapshot> setSourceEnabled(
    AudioSource source,
    bool enabled,
  ) async => RecordingSnapshot.decode(
    await _channel.invokeMethod<Object?>('setSourceEnabled', {
      'source': source.name,
      'enabled': enabled,
    }),
  );
  Future<RecordingSnapshot> snapshot() async =>
      RecordingSnapshot.decode(await _channel.invokeMethod<Object?>('status'));
  Future<void> acknowledge(String id) =>
      _channel.invokeMethod<void>('acknowledge', {'id': id});
  Future<AudioRecording> recover(String id) async => AudioRecording.fromMap(
    await _channel.invokeMethod<Object?>('recover', {'id': id}),
  );
  Future<void> finishQuit() => _channel.invokeMethod<void>('finishQuit');
}
