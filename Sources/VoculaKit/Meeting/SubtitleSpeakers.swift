struct SubtitleSpeakers: Sendable {
  struct Named: Equatable, Sendable {
    let line: Int
    let speaker: MeetingSpeaker
  }

  private static let share = 0.7
  private static let memory = 60.0

  private let origin: Double
  private var turns: [SpeakerTurn] = []
  private var heard = 0.0
  private var waiting: [(line: Int, span: ClosedRange<Double>)] = []
  private var numbers: [String: Int] = [:]

  init(origin: Double) {
    self.origin = origin
  }

  mutating func expect(_ line: Int, in span: ClosedRange<Double>) -> [Named] {
    waiting.append((line, (span.lowerBound - origin)...(span.upperBound - origin)))
    return settle()
  }

  mutating func hear(_ more: LiveTurns) -> [Named] {
    turns += more.turns
    heard = more.heard
    let named = settle()
    let needed = waiting.map(\.span.lowerBound).min() ?? .infinity
    turns.removeAll { $0.end < min(heard - Self.memory, needed) }
    return named
  }

  private mutating func settle() -> [Named] {
    let ready = waiting.filter { $0.span.upperBound <= heard }
    waiting.removeAll { $0.span.upperBound <= heard }
    return ready.compactMap { line, span in
      voice(in: span).map { Named(line: line, speaker: .numbered(number(of: $0))) }
    }
  }

  private func voice(in span: ClosedRange<Double>) -> String? {
    var talk: [String: Double] = [:]
    for turn in turns {
      let inside = min(span.upperBound, turn.end) - max(span.lowerBound, turn.start)
      if inside > 0 { talk[turn.speaker, default: 0] += inside }
    }
    guard let top = talk.max(by: { $0.value < $1.value }),
      top.value >= Self.share * talk.values.reduce(0, +)
    else { return nil }
    return top.key
  }

  private mutating func number(of voice: String) -> Int {
    let number = numbers[voice] ?? numbers.count + 1
    numbers[voice] = number
    return number
  }
}
