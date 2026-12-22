import Testing

@testable import VoculaKit

@Suite struct SubtitleSpeakersTests {
  private func turn(_ voice: String, _ start: Double, _ end: Double) -> SpeakerTurn {
    SpeakerTurn(speaker: voice, start: start, end: end)
  }

  private func names(_ turns: [SpeakerTurn], in span: ClosedRange<Double>) -> [MeetingSpeaker] {
    var speakers = SubtitleSpeakers(origin: 0)
    _ = speakers.expect(1, in: span)
    return speakers.hear(LiveTurns(turns: turns, heard: 100)).map(\.speaker)
  }

  @Test func aVoiceThatHoldsSeventyPercentOfTheTalkNamesTheLine() {
    #expect(names([turn("0", 0, 7.1), turn("1", 7.1, 10)], in: 0...10) == [.numbered(1)])
    #expect(names([turn("0", 0, 7), turn("1", 7, 10)], in: 0...10) == [.numbered(1)])
    #expect(names([turn("0", 0, 6.9), turn("1", 6.9, 10)], in: 0...10).isEmpty)
  }

  @Test func whenTwoTalkAtOnceBothCount() {
    #expect(names([turn("0", 0, 10), turn("1", 2, 7)], in: 0...10).isEmpty)
    #expect(names([turn("0", 0, 10), turn("1", 2, 6)], in: 0...10) == [.numbered(1)])
  }

  @Test func onlyTheTalkInsideTheLineCounts() {
    #expect(names([turn("0", 0, 5), turn("1", 5, 60)], in: 4...5) == [.numbered(1)])
    #expect(names([turn("0", 0, 3), turn("1", 6, 60)], in: 4...5).isEmpty)
  }

  @Test func silenceInsideTheLineDoesNotCount() {
    #expect(names([turn("0", 4.4, 4.6)], in: 0...10) == [.numbered(1)])
  }

  @Test func thePiecesOfOneVoiceAddUp() {
    let turns = [turn("0", 0, 2), turn("1", 2, 3), turn("0", 3, 5)]
    #expect(names(turns, in: 0...5) == [.numbered(1)])
  }

  @Test func aLineWaitsUntilItsEndIsHeard() {
    var speakers = SubtitleSpeakers(origin: 0)
    #expect(speakers.expect(7, in: 1...4).isEmpty)
    #expect(speakers.hear(LiveTurns(turns: [turn("0", 1, 2.5)], heard: 2.5)).isEmpty)
    #expect(
      speakers.hear(LiveTurns(turns: [turn("0", 2.5, 4)], heard: 5))
        == [SubtitleName(line: 7, speaker: .numbered(1))])
    #expect(speakers.hear(LiveTurns(turns: [turn("0", 5, 6)], heard: 7.5)).isEmpty)
  }

  @Test func aLineAlreadyHeardIsNamedAtOnce() {
    var speakers = SubtitleSpeakers(origin: 0)
    _ = speakers.hear(LiveTurns(turns: [turn("0", 1, 4)], heard: 5))
    #expect(
      speakers.expect(3, in: 1...4) == [SubtitleName(line: 3, speaker: .numbered(1))])
  }

  @Test func aLineLeftWithoutANameIsNotNamedLater() {
    var speakers = SubtitleSpeakers(origin: 0)
    _ = speakers.hear(LiveTurns(turns: [], heard: 5))
    #expect(speakers.expect(3, in: 1...4).isEmpty)
    #expect(speakers.hear(LiveTurns(turns: [turn("0", 1, 9)], heard: 10)).isEmpty)
  }

  @Test func voicesAreNumberedInTheOrderTheyAreNamed() {
    var speakers = SubtitleSpeakers(origin: 0)
    _ = speakers.hear(
      LiveTurns(turns: [turn("0", 0, 0.3), turn("4", 1, 2), turn("2", 3, 4)], heard: 5))
    let named = [1...2.0, 3...4, 1...2, 0...0.3].enumerated().flatMap {
      speakers.expect($0.offset, in: $0.element)
    }
    #expect(named.map(\.speaker) == [.numbered(1), .numbered(2), .numbered(1), .numbered(3)])
  }

  @Test func timesCountFromWhereTheDiarizerStarted() {
    var speakers = SubtitleSpeakers(origin: 10)
    _ = speakers.hear(LiveTurns(turns: [turn("0", 2, 3)], heard: 5))
    #expect(speakers.expect(1, in: 12...13).map(\.speaker) == [.numbered(1)])
    #expect(speakers.expect(2, in: 2...3).isEmpty)
    #expect(speakers.expect(3, in: 8...12.5).map(\.speaker) == [.numbered(1)])
  }

  @Test func oldTalkIsForgottenUnlessALineWaitsForIt() {
    var speakers = SubtitleSpeakers(origin: 0)
    _ = speakers.hear(LiveTurns(turns: [turn("0", 1, 2)], heard: 3))
    _ = speakers.hear(LiveTurns(turns: [], heard: 62.1))
    #expect(speakers.expect(1, in: 1...2).isEmpty)

    var held = SubtitleSpeakers(origin: 0)
    _ = held.expect(1, in: 1...70)
    _ = held.hear(LiveTurns(turns: [turn("0", 1, 2)], heard: 3))
    _ = held.hear(LiveTurns(turns: [], heard: 65))
    #expect(held.hear(LiveTurns(turns: [], heard: 71)).map(\.speaker) == [.numbered(1)])
  }
}
