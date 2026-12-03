import Foundation

public struct SubtitleRect: Equatable, Sendable {
  public let x: Double
  public let y: Double
  public let width: Double
  public let height: Double

  public init(x: Double, y: Double, width: Double, height: Double) {
    self.x = x
    self.y = y
    self.width = width
    self.height = height
  }

  func overlap(_ other: SubtitleRect) -> Double {
    max(0, min(x + width, other.x + other.width) - max(x, other.x))
      * max(0, min(y + height, other.y + other.height) - max(y, other.y))
  }

  func fitted(into screen: SubtitleRect) -> SubtitleRect {
    let width = min(width, screen.width)
    let height = min(height, screen.height)
    return SubtitleRect(
      x: min(max(x, screen.x), screen.x + screen.width - width),
      y: min(max(y, screen.y), screen.y + screen.height - height), width: width, height: height)
  }
}

public enum SubtitleFrame {
  public static let width = 520.0
  public static let height = 300.0

  public static func autosaveName(isSecondCopy: Bool) -> String? {
    isSecondCopy ? nil : "VoculaSubtitlesPanel"
  }

  public static func resolve(
    remembered: SubtitleRect?, visibleFrames: [SubtitleRect], main: SubtitleRect?
  ) -> SubtitleRect? {
    if let remembered,
      let screen = visibleFrames.max(by: { remembered.overlap($0) < remembered.overlap($1) }),
      remembered.overlap(screen) > 0
    {
      return remembered.fitted(into: screen)
    }
    guard let screen = main ?? visibleFrames.first else { return nil }
    let width = min(Self.width, screen.width)
    let height = min(Self.height, screen.height)
    return SubtitleRect(
      x: screen.x + screen.width - width, y: screen.y, width: width, height: height)
  }
}
