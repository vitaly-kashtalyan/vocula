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

  func intersects(_ other: SubtitleRect) -> Bool {
    x < other.x + other.width && other.x < x + width
      && y < other.y + other.height && other.y < y + height
  }
}

public enum SubtitleFrame {
  public static let width = 520.0

  public static func autosaveName(isSecondCopy: Bool) -> String? {
    isSecondCopy ? nil : "VoculaSubtitlesPanel"
  }

  public static func resolve(
    remembered: SubtitleRect?, visibleFrames: [SubtitleRect], main: SubtitleRect?
  ) -> SubtitleRect? {
    if let remembered, visibleFrames.contains(where: remembered.intersects) { return remembered }
    guard let screen = main ?? visibleFrames.first else { return nil }
    let width = min(Self.width, screen.width)
    return SubtitleRect(
      x: screen.x + screen.width - width, y: screen.y, width: width, height: screen.height)
  }
}
