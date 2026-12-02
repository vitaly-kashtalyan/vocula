import Foundation

public struct MeetingSpeaker: RawRepresentable, Codable, Hashable, Sendable {
  public static let me = MeetingSpeaker(rawValue: "me")
  public static let others = MeetingSpeaker(rawValue: "others")

  public static func numbered(_ number: Int) -> MeetingSpeaker {
    precondition(number >= 1, "speakers are numbered from 1")
    return MeetingSpeaker(rawValue: "speaker-\(number)")
  }

  public let rawValue: String

  public init(rawValue: String) {
    self.rawValue = rawValue
  }

  public var number: Int? {
    guard let number = Int(rawValue.dropFirst("speaker-".count)), number > 0,
      Self.numbered(number) == self
    else { return nil }
    return number
  }
}

public struct TimedText: Equatable, Sendable {
  public let start: Double
  public let end: Double
  public let text: String

  public init(start: Double, end: Double, text: String) {
    self.start = start
    self.end = max(start, end)
    self.text = text
  }

  private static let sentenceEnds: Set<Character> = [
    ".", "?", "!", "…", ";", "。", "？", "！", "؟", "।",
  ]
  private static let closers: Set<Character> = ["\"", "'", "»", "”", "’", ")", "]"]

  var endsSentence: Bool {
    text.last { !Self.closers.contains($0) }.map(Self.sentenceEnds.contains) ?? false
  }
}

public struct MeetingUtterance: Codable, Equatable, Sendable {
  public let start: Double
  public let end: Double
  public let speaker: MeetingSpeaker
  public let text: String

  public init(start: Double, end: Double, speaker: MeetingSpeaker, text: String) {
    self.start = start
    self.end = max(start, end)
    self.speaker = speaker
    self.text = text
  }
}

public struct MeetingTranscript: Codable, Equatable, Sendable {
  public static let empty = MeetingTranscript(model: nil, utterances: [])

  public let model: String?
  public let utterances: [MeetingUtterance]

  public init(model: String?, utterances: [MeetingUtterance]) {
    self.model = model
    self.utterances = utterances
  }
}
