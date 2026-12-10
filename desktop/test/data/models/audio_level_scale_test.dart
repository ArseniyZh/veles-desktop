import 'package:flutter_test/flutter_test.dart';
import 'package:veles_desktop/data/models/audio_level_scale.dart';

void main() {
  test(
    'Quiet signals use a visible part of the meter without amplifying audio',
    () {
      expect(AudioLevelScale.normalize(0.001), closeTo(0, 0.000001));
      expect(AudioLevelScale.normalize(0.01), closeTo(1 / 3, 0.000001));
      expect(AudioLevelScale.normalize(0.1), closeTo(2 / 3, 0.000001));
      expect(AudioLevelScale.normalize(1), 1);
    },
  );

  test(
    'Silence, background below the floor and invalid input stay inactive',
    () {
      for (final double value in [0, -1, 0.0001, double.nan, double.infinity]) {
        expect(AudioLevelScale.normalize(value), 0);
      }
      expect(AudioLevelScale.normalize(2), 1);
    },
  );
}
