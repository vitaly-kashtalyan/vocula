import Foundation

public struct SubtitleScroll: Equatable, Sendable {
  static let slack = 24.0

  public let offset: Double
  public let visible: Double
  public let content: Double

  public init(offset: Double, visible: Double, content: Double) {
    self.offset = offset
    self.visible = visible
    self.content = content
  }

  public var atBottom: Bool { offset + visible >= content - Self.slack }

  public static func following(_ following: Bool, from old: Self, to new: Self) -> Bool {
    old.content == new.content && old.visible == new.visible ? new.atBottom : following
  }
}
