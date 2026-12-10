import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:veles_desktop/data/models/audio_recording.dart';
import 'package:veles_desktop/data/models/waveform_data.dart';
import 'package:veles_desktop/data/services/recording/waveform_native.dart';
import 'package:veles_desktop/ui/features/recordings/playback/waveform_controller.dart';

class _WaveformNative extends WaveformNative {
  final Map<String, Completer<WaveformData>> pending = {};
  int cancellations = 0;
  final List<String> forgotten = [];
  @override
  Future<WaveformData> extract(String id, String path) =>
      (pending[id] = Completer<WaveformData>()).future;
  @override
  Future<void> cancel() async {
    cancellations++;
  }

  @override
  Future<void> forget(String id) async {
    forgotten.add(id);
  }
}

void main() {
  AudioRecording item(String id) => AudioRecording(
    id: id,
    createdAt: DateTime.utc(2026),
    durationMs: 100,
    status: RecordingStatus.ready,
    microphoneName: 'Mic',
  );
  WaveformData data(double value) => WaveformData(
    durationMs: 100,
    intervalMs: 50,
    peaks: Float32List.fromList([value, value]),
    rms: Float32List.fromList([value, value]),
  );

  test('late waveform cannot replace the selected recording data', () async {
    final _WaveformNative native = _WaveformNative();
    final WaveformController controller = WaveformController(
      audioPath: (_) => '/audio.m4a',
      native: native,
    );
    addTearDown(controller.dispose);
    final Future<void> old = controller.load(item('a'));
    final Future<void> current = controller.load(item('b'));
    native.pending['b']!.complete(data(0.5));
    await current;
    native.pending['a']!.complete(data(0.1));
    await old;
    expect(controller.recordingId, 'b');
    expect(controller.data!.peaks.first, closeTo(0.5, 0.001));
    expect(controller.loading, isFalse);
  });

  test(
    'deleting a recording discards late waveform results and its cache',
    () async {
      final _WaveformNative native = _WaveformNative();
      final WaveformController controller = WaveformController(
        audioPath: (_) => '/audio.wav',
        native: native,
      );
      addTearDown(controller.dispose);
      final Future<void> pending = controller.load(item('a'));
      await controller.forget('a');
      native.pending['a']!.complete(data(0.9));
      await pending;
      expect(controller.recordingId, isNull);
      expect(controller.data, isNull);
      expect(controller.loading, isFalse);
      expect(native.forgotten, ['a']);
    },
  );

  test('waveform errors leave playback available and permit retry', () async {
    final List<FlutterErrorDetails> reported = [];
    final FlutterExceptionHandler? original = FlutterError.onError;
    FlutterError.onError = reported.add;
    addTearDown(() => FlutterError.onError = original);
    final _WaveformNative native = _WaveformNative();
    final WaveformController controller = WaveformController(
      audioPath: (_) => '/audio.m4a',
      native: native,
    );
    addTearDown(controller.dispose);
    final Future<void> first = controller.load(item('a'));
    native.pending['a']!.completeError(PlatformException(code: 'audio'));
    await first;
    expect(controller.error, contains('Прослушивание и перемотка доступны'));
    expect(reported.single.exception, isA<PlatformException>());
    expect(reported.single.stack, isNotNull);
    final Future<void> retry = controller.load(item('a'));
    native.pending['a']!.complete(data(0.4));
    await retry;
    expect(controller.error, isNull);
    expect(controller.data, isNotNull);
  });

  test(
    'disposing while extraction is pending does not notify disposed listeners',
    () async {
      final _WaveformNative native = _WaveformNative();
      final WaveformController controller = WaveformController(
        audioPath: (_) => '/audio.m4a',
        native: native,
      );
      final Future<void> task = controller.load(item('a'));
      controller.dispose();
      native.pending['a']!.complete(data(0.2));
      await task;
    },
  );
}
