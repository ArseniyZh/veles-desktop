import 'dart:math' as math;
import 'dart:typed_data';

class WaveformData {
  static const double _peakWeight = 0.35;
  static const double _amplitudeFloor = 0.000001;
  static const double _dynamicRangeDb = 60;

  const WaveformData({
    required this.durationMs,
    required this.intervalMs,
    required this.peaks,
    required this.rms,
  });
  final int durationMs;
  final int intervalMs;
  final Float32List peaks;
  final Float32List rms;

  factory WaveformData.decode(Object? value) {
    if (value case {
      'durationMs': final int duration,
      'intervalMs': final int interval,
      'peaks': final List<Object?> peaks,
      'rms': final List<Object?> rms,
    }) {
      if (duration > 0 &&
          interval > 0 &&
          peaks.isNotEmpty &&
          peaks.length == rms.length &&
          (peaks.length - (duration / interval).ceil()).abs() <= 1) {
        Float32List samples(List<Object?> source) {
          final Float32List result = Float32List(source.length);
          for (int index = 0; index < source.length; index++) {
            final Object? sample = source[index];
            if (sample is! num ||
                !sample.isFinite ||
                sample < 0 ||
                sample > 1) {
              throw const FormatException('Некорректная амплитуда дорожки.');
            }
            result[index] = sample.toDouble();
          }
          return result;
        }

        return WaveformData(
          durationMs: duration,
          intervalMs: interval,
          peaks: samples(peaks),
          rms: samples(rms),
        );
      }
    }
    throw const FormatException('Некорректные данные звуковой дорожки.');
  }

  Float32List bars(int count) {
    final int length = math.max(1, count);
    final Float32List result = Float32List(length);
    for (int bar = 0; bar < length; bar++) {
      final int from = bar * peaks.length ~/ length;
      final int to = math.min(
        peaks.length,
        math.max(from + 1, (bar + 1) * peaks.length ~/ length),
      );
      double amplitude = 0;
      for (int index = from; index < to; index++) {
        amplitude = math.max(
          amplitude,
          math.max(rms[index], peaks[index] * _peakWeight),
        );
      }
      // Общая шкала в dB сохраняет тихие участки тихими при любой ширине карточки.
      result[bar] =
          ((20 * math.log(math.max(amplitude, _amplitudeFloor)) / math.ln10 +
                      _dynamicRangeDb) /
                  _dynamicRangeDb)
              .clamp(0, 1);
    }
    return result;
  }
}
