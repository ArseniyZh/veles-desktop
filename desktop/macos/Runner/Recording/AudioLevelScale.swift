import Foundation

/// Пиковая амплитуда и шкала −60…0 dBFS одинаковы для записи и диктовки.
enum AudioLevelScale {
  static let holdSeconds = 0.5
  private static let dynamicRangeDb = 60.0

  static func peak(_ samples: UnsafeBufferPointer<Float>) -> Double {
    var maximum: Float = 0
    for value in samples where value.isFinite { maximum = max(maximum, abs(value)) }
    return Double(min(1, maximum))
  }

  static func peak(_ samples: UnsafeBufferPointer<Int16>) -> Double {
    var maximum: Int32 = 0
    for value in samples { maximum = max(maximum, abs(Int32(value))) }
    return Double(maximum) / 32768
  }

  static func normalized(_ amplitude: Double) -> Double {
    guard amplitude.isFinite, amplitude > 0 else { return 0 }
    let decibels = 20 * log10(min(1, amplitude))
    return max(0, min(1, (decibels + dynamicRangeDb) / dynamicRangeDb))
  }
}
