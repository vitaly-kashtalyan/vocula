import Testing

@testable import VoculaKit

@Suite struct SubtitleYieldTests {
  let s: UInt64 = 1_000_000_000
  let ms: UInt64 = 1_000_000

  @Test func aStartYields() {
    var yield = SubtitleYield()
    #expect(!yield.isActive(at: 10 * s))
    yield.apply(.start(session: 1), at: 10 * s)
    #expect(yield.isActive(at: 10 * s))
    #expect(yield.isActive(at: 70 * s))
  }

  @Test func aStopYieldsForThreeMoreSeconds() {
    var yield = SubtitleYield()
    yield.apply(.start(session: 1), at: 10 * s)
    yield.apply(.stop(session: 1, reason: .releasedHold), at: 12 * s)
    #expect(yield.isActive(at: 14 * s + 900 * ms))
    #expect(!yield.isActive(at: 15 * s))
    #expect(!yield.isActive(at: 15 * s + 100 * ms))
  }

  @Test func aCancelLiftsAtOnce() {
    var yield = SubtitleYield()
    yield.apply(.start(session: 1), at: 10 * s)
    yield.apply(.cancel(session: 1, reason: .tooShort), at: 11 * s)
    #expect(!yield.isActive(at: 11 * s))
  }

  @Test func aCancelOfALaterSessionKeepsTheEarlierTail() {
    var yield = SubtitleYield()
    yield.apply(.start(session: 1), at: 10 * s)
    yield.apply(.stop(session: 1, reason: .releasedHold), at: 12 * s)
    yield.apply(.start(session: 2), at: 13 * s)
    yield.apply(.cancel(session: 2, reason: .tooShort), at: 13 * s + 500 * ms)
    #expect(yield.isActive(at: 14 * s))
    #expect(!yield.isActive(at: 15 * s))
  }

  @Test func aStartNeverStoppedLiftsAtTheBound() {
    var yield = SubtitleYield()
    yield.apply(.start(session: 1), at: 0)
    #expect(SubtitleYield.bound == 183 * s)
    #expect(yield.isActive(at: 182 * s + 900 * ms))
    #expect(!yield.isActive(at: 183 * s + 100 * ms))
  }

  @Test func aTornDownPipelineLiftsTheYield() {
    var yield = SubtitleYield()
    yield.apply(.start(session: 1), at: 10 * s)
    yield.apply(.start(session: 2), at: 11 * s)
    yield.apply(.stop(session: 2, reason: .releasedHold), at: 12 * s)
    yield.pipelineEnded()
    #expect(!yield.isActive(at: 12 * s))
  }

  @Test func everyStartIsCountedEvenOnceCancelledOrTornDown() {
    var yield = SubtitleYield()
    #expect(yield.starts == 0)
    yield.apply(.start(session: 1), at: 10 * s)
    yield.apply(.cancel(session: 1, reason: .escape), at: 10 * s + 100 * ms)
    yield.apply(.stop(session: 2, reason: .releasedHold), at: 11 * s)
    yield.apply(.start(session: 3), at: 12 * s)
    yield.pipelineEnded()
    #expect(yield.starts == 2)
    #expect(!yield.isActive(at: 12 * s))
  }

  @Test func aStaleStopIsIgnored() {
    var yield = SubtitleYield()
    yield.apply(.stop(session: 1, reason: .releasedHold), at: 10 * s)
    #expect(!yield.isActive(at: 10 * s))
    yield.apply(.start(session: 2), at: 20 * s)
    yield.apply(.cancel(session: 2, reason: .escape), at: 21 * s)
    yield.apply(.stop(session: 2, reason: .releasedHold), at: 22 * s)
    #expect(!yield.isActive(at: 22 * s))
    yield.apply(.start(session: 3), at: 30 * s)
    yield.apply(.stop(session: 3, reason: .releasedHold), at: 31 * s)
    yield.apply(.stop(session: 3, reason: .releasedHold), at: 33 * s)
    #expect(!yield.isActive(at: 34 * s))
  }
}
