import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:veles_desktop/data/models/audio_recording.dart';
import 'package:veles_desktop/data/models/waveform_data.dart';
import 'package:veles_desktop/data/services/recording/waveform_native.dart';

class WaveformController extends ChangeNotifier {
  WaveformController({
    required this.audioPath,
    this.native = const WaveformNative(),
  });
  final String Function(AudioRecording recording) audioPath;
  final WaveformNative native;
  WaveformData? data;
  String? recordingId;
  String? error;
  bool loading = false;
  bool _disposed = false;
  int _generation = 0;

  Future<void> load(AudioRecording item) async {
    if (_disposed) {
      return;
    }
    if (recordingId == item.id && (loading || data != null)) {
      return;
    }
    final int generation = ++_generation;
    recordingId = item.id;
    data = null;
    error = null;
    loading = item.status != RecordingStatus.failed;
    notifyListeners();
    try {
      if (!loading) {
        await native.cancel();
        return;
      }
      final WaveformData result = await native.extract(
        item.id,
        audioPath(item),
      );
      if (_disposed || generation != _generation) {
        return;
      }
      data = result;
    } catch (failure, stack) {
      if (_disposed || generation != _generation) {
        return;
      }
      if (failure is! PlatformException || failure.code != 'cancelled') {
        FlutterError.reportError(
          FlutterErrorDetails(
            exception: failure,
            stack: stack,
            library: 'Veles',
            context: ErrorDescription('при подготовке формы звука'),
          ),
        );
        error = 'Не удалось подготовить форму звука. Прослушивание и перемотка доступны.';
      }
    } finally {
      if (!_disposed && generation == _generation) {
        loading = false;
        notifyListeners();
      }
    }
  }

  Future<void> cancel() async {
    _generation++;
    loading = false;
    await native.cancel();
  }

  Future<void> clear(String id) async {
    if (_disposed || recordingId != id) return;
    _generation++;
    recordingId = null;
    data = null;
    error = null;
    loading = false;
    notifyListeners();
    await native.cancel();
  }

  Future<void> forget(String id) async {
    await clear(id);
    await native.forget(id);
  }

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    super.dispose();
  }
}
