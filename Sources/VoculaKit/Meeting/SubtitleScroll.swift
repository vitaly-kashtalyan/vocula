import Foundation

public struct SubtitleScroll: Equatable, Sendable {
  static let slack = 24.0
  static let settled = 0.5

  public let offset: Double
  public let visible: Double
  public let content: Double

  public init(offset: Double, visible: Double, content: Double) {
    self.offset = offset
    self.visible = visible
    self.content = content
  }

  public var atBottom: Bool { offset + visible >= content - Self.slack }

  public static func following(
    _ following: Bool, from old: Self, to new: Self, userScrolling: Bool
  ) -> Bool {
    if new.atBottom { return true }
    return userScrolling && new.content == old.content && new.offset < old.offset
      ? false : following
  }

  public static func scrollsDown(following: Bool, at scroll: Self, userScrolling: Bool) -> Bool {
    following && !userScrolling && scroll.content - scroll.visible - scroll.offset > settled
  }
}
