import 'package:flutter_test/flutter_test.dart';
import 'package:veles_desktop/data/models/waveform_data.dart';

void main() {
  WaveformData decode(List<double> values) => WaveformData.decode({
    'durationMs': values.length * 50,
    'intervalMs': 50,
    'peaks': values,
    'rms': values,
  });
  test('silence stays quiet and louder audio produces taller bars', () {
    final bars = decode([0, 0.001, 0.05, 0.5]).bars(4);
    expect(bars[0], 0);
    expect(bars[1], lessThan(bars[2]));
    expect(bars[2], lessThan(bars[3]));
  });
  test('short audio fills the waveform width when enlarged', () {
    final bars = decode([0, 0.5]).bars(100);
    expect(bars, hasLength(100));
    expect(bars.take(50).every((double value) => value == 0), isTrue);
    expect(bars.skip(50).every((double value) => value > 0), isTrue);
  });
  test('downsampling preserves a short peak', () {
    expect(decode([0, 0, 0.8, 0, 0, 0]).bars(2).first, greaterThan(0.9));
  });
  test('rejects malformed or non-finite waveform samples', () {
    expect(
      () => WaveformData.decode({
        'durationMs': 10000,
        'intervalMs': 50,
        'peaks': [0.2],
        'rms': [0.2],
      }),
      throwsFormatException,
    );
    expect(() => decode([double.nan]), throwsFormatException);
    expect(() => decode([-0.5]), throwsFormatException);
    expect(
      () => WaveformData.decode({
        'durationMs': 50,
        'intervalMs': 50,
        'peaks': [0.2],
        'rms': <double>[],
      }),
      throwsFormatException,
    );
  });
}
