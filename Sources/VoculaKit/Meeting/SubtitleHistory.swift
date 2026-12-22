public struct SubtitleHistory: Equatable, Sendable {
  private static let limit = 500

  public private(set) var lines: [SubtitleLine]

  public init(_ lines: [SubtitleLine] = []) {
    self.lines = lines
  }

  public mutating func add(_ line: SubtitleLine) {
    lines = Array((lines + [line]).suffix(Self.limit))
  }

  public mutating func name(_ names: [SubtitleName]) {
    for name in names {
      guard let index = lines.lastIndex(where: { $0.id == name.line }) else { continue }
      lines[index].speaker = name.speaker
    }
  }

  public mutating func forgetNames() {
    for index in lines.indices where !lines[index].mine { lines[index].speaker = nil }
  }
}
