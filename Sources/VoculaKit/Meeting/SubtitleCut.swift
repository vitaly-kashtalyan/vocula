import Foundation

struct SubtitleCut: Equatable, Sendable {
  let committed: String?
  let dropSeconds: Double
  let pending: Bool
  private(set) var span: ClosedRange<Double>? = nil
}

extension SubtitleCut {
  private static let settledSeconds = 1.0
  private static let forcedSeconds = 12.0
  private static let keptSeconds = 2.0

  init(words: [TimedText], duration: Double, quietTail: Bool, ended: Bool = false) {
    if let last = words.last, ended || (quietTail && last.endsSentence) {
      self.init(committing: words.count, of: words, drop: duration)
    } else if let i = words.lastIndex(where: {
      $0.endsSentence && duration - $0.end >= Self.settledSeconds
    }) {
      self.init(committing: i + 1, of: words, drop: words[i].end)
    } else if duration >= Self.forcedSeconds,
      let i = words.lastIndex(where: { $0.end <= duration - Self.keptSeconds })
    {
      self.init(committing: i + 1, of: words, drop: words[i].end)
    } else if duration >= Self.forcedSeconds {
      self.init(committing: 0, of: words, drop: duration - Self.keptSeconds)
    } else {
      self.init(committing: 0, of: words, drop: 0)
    }
  }

  static func join(_ words: ArraySlice<TimedText>) -> String {
    words.map(\.text).joined(separator: " ")
  }

  private init(committing count: Int, of words: [TimedText], drop: Double) {
    let kept = words.prefix(count)
    let text = Self.join(kept)
    self.init(
      committed: text.isEmpty ? nil : text, dropSeconds: drop, pending: count < words.count)
    if let first = kept.first, let last = kept.last {
      span = first.start...max(first.start, last.end)
    }
  }
}
