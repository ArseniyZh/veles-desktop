import 'dart:math' as math;

abstract final class AudioLevelScale {
  static const double _dynamicRangeDb = 60;

  /// Общая шкала от −60 dBFS до 0 dBFS для уровней и формы звуковой дорожки.
  static double normalize(double amplitude) {
    if (!amplitude.isFinite || amplitude <= 0) {
      return 0;
    }
    final double decibels = 20 * math.log(amplitude.clamp(0, 1)) / math.ln10;
    return ((decibels + _dynamicRangeDb) / _dynamicRangeDb).clamp(0, 1);
  }
}
