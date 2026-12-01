import Foundation

public struct SubtitleCut: Equatable, Sendable {
  public let committed: String?
  public let dropSeconds: Double
  public let pending: Bool
}

extension SubtitleCut {
  private static let settledSeconds = 1.0
  private static let forcedSeconds = 12.0
  private static let keptSeconds = 2.0
  private static let sentenceEnds: Set<Character> = [".", "?", "!"]
  private static let glued: Set<Character> = [".", ",", "?", "!", ";", ":"]

  public init(words: [TimedText], duration: Double, quietTail: Bool) {
    if let last = words.last, quietTail, Self.endsSentence(last) {
      self.init(committing: words.count, of: words, drop: duration)
    } else if let i = words.lastIndex(where: {
      Self.endsSentence($0) && duration - $0.end >= Self.settledSeconds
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

  public static func join(_ words: ArraySlice<TimedText>) -> String {
    words.reduce(into: "") { text, word in
      if !text.isEmpty, !(word.text.first.map(glued.contains) ?? false) { text += " " }
      text += word.text
    }
  }

  private init(committing count: Int, of words: [TimedText], drop: Double) {
    let text = Self.join(words.prefix(count))
    self.init(
      committed: text.isEmpty ? nil : text, dropSeconds: drop, pending: count < words.count)
  }

  private static func endsSentence(_ word: TimedText) -> Bool {
    word.text.last.map(sentenceEnds.contains) ?? false
  }
}
