struct SubtitleVoices: Sendable {
  struct Piece: Sendable {
    let samples: [Float]
    let round: Int
    let startsOver: Bool
  }

  private static let pieceSamples = MeetingRecording.sampleRate * 5 / 2
  private static let mostUnheard = MeetingRecording.sampleRate * 120
  private static let quiet: Duration = .seconds(300)

  let diarizer: any LiveDiarizing
  private(set) var round = 0
  private var speakers: SubtitleSpeakers
  private var unheard: [Float] = []
  private var lastSound: ContinuousClock.Instant?
  private var startsOver = false
  private var forgets = false

  init(_ diarizer: any LiveDiarizing, from position: Double) {
    self.diarizer = diarizer
    speakers = SubtitleSpeakers(origin: position)
  }

  var isWaiting: Bool { !unheard.isEmpty }

  var isTooFarBehind: Bool { unheard.count > Self.mostUnheard }

  mutating func hear(
    _ runs: [MeetingRun], from position: Double, at now: ContinuousClock.Instant
  ) -> Bool {
    let samples = runs.flatMap { $0.samples.map(MeetingRun.value) }
    var quietEnded = false
    if PCMSamples.peak(samples) >= SubtitleAudio.callFloorPeak {
      quietEnded = lastSound.map { now - $0 >= Self.quiet } ?? false
      lastSound = now
    }
    if quietEnded { startOver(from: position) }
    unheard += samples
    return quietEnded
  }

  mutating func next() -> Piece? {
    guard isWaiting else { return nil }
    let samples = Array(unheard.prefix(Self.pieceSamples))
    unheard.removeFirst(samples.count)
    defer { startsOver = false }
    return Piece(samples: samples, round: round, startsOver: startsOver)
  }

  mutating func hear(_ turns: LiveTurns, in round: Int) -> [SubtitleName] {
    round == self.round ? speakers.hear(turns) : []
  }

  mutating func expect(_ line: Int, in span: ClosedRange<Double>) -> [SubtitleName] {
    speakers.expect(line, in: span)
  }

  mutating func forgetsNames() -> Bool {
    defer { forgets = false }
    return forgets
  }

  private mutating func startOver(from position: Double) {
    round += 1
    speakers = SubtitleSpeakers(origin: position)
    unheard = []
    startsOver = true
    forgets = true
  }
}
