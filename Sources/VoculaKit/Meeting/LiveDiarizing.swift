public struct LiveTurns: Equatable, Sendable {
  public let turns: [SpeakerTurn]
  public let heard: Double

  public init(turns: [SpeakerTurn], heard: Double) {
    self.turns = turns
    self.heard = heard
  }
}

public protocol LiveDiarizing: Sendable {
  func hear(_ samples: [Float]) async throws -> LiveTurns
  func startOver() async
}
