import Foundation

public enum SubtitleTextSize {
  public static let steps: [Double] = [13, 15, 17, 20, 24, 28, 34]
  public static let standard = 15.0

  public static func restored(_ stored: Double?) -> Double {
    guard let stored, stored.isFinite, stored > 0 else { return standard }
    return steps.min { abs($0 - stored) < abs($1 - stored) } ?? standard
  }

  public static func larger(than size: Double) -> Double? { steps.first { $0 > size } }

  public static func smaller(than size: Double) -> Double? { steps.last { $0 < size } }
}
