import Testing

@testable import VoculaKit

extension SubtitleCut {
  fileprivate var plain: SubtitleCut {
    SubtitleCut(committed: committed, dropSeconds: dropSeconds, pending: pending)
  }
}

@Suite struct SubtitleCutTests {
  private func w(_ text: String, _ end: Double) -> TimedText {
    TimedText(start: max(0, end - 0.4), end: end, text: text)
  }

  private func unpunctuated(through end: Double) -> [TimedText] {
    stride(from: 0.5, through: end, by: 0.5).map { w("word", $0) }
  }

  @Test func ruleA_sentenceEndAndQuietTailCommitsAll() {
    let cut = SubtitleCut(words: [w("Hello", 0.6), w("world.", 1.4)], duration: 2, quietTail: true)
    #expect(cut.plain == SubtitleCut(committed: "Hello world.", dropSeconds: 2, pending: false))
  }

  @Test func ruleA_needsTheQuietTail() {
    let cut = SubtitleCut(
      words: [w("Hello", 0.6), w("world.", 1.4)], duration: 2, quietTail: false)
    #expect(cut.plain == SubtitleCut(committed: nil, dropSeconds: 0, pending: true))
  }

  @Test func theEndOfTheSoundCommitsWhateverIsLeft() {
    let cut = SubtitleCut(
      words: [w("And", 0.6), w("then", 1.4)], duration: 2, quietTail: false, ended: true)
    #expect(cut.plain == SubtitleCut(committed: "And then", dropSeconds: 2, pending: false))
  }

  @Test func ruleB_commitsThroughTheLastOldEnoughSentenceEnd() {
    let words = [w("One.", 2.0), w("Two?", 5.0), w("three", 6.2)]
    let cut = SubtitleCut(words: words, duration: 6.5, quietTail: true)
    #expect(cut.plain == SubtitleCut(committed: "One. Two?", dropSeconds: 5.0, pending: true))
  }

  @Test func ruleB_ignoresASentenceEndUnderOneSecondOld() {
    let words = [w("Hi", 5.5), w("there!", 6.0)]
    let cut = SubtitleCut(words: words, duration: 6.5, quietTail: false)
    #expect(cut.plain == SubtitleCut(committed: nil, dropSeconds: 0, pending: true))
  }

  @Test func ruleC_forcesACutAt12Seconds() {
    let words = unpunctuated(through: 12.0)
    let cut = SubtitleCut(words: words, duration: 12.5, quietTail: false)
    let through = words.prefix { $0.end <= 10.5 }
    #expect(through.last?.end == 10.5)
    #expect(
      cut.plain
        == SubtitleCut(committed: SubtitleCut.join(through), dropSeconds: 10.5, pending: true))
  }

  @Test func ruleD_dropsAllButTwoSecondsWhenNothingCommits() {
    let late = SubtitleCut(words: [w("so", 11.5), w("then", 12.8)], duration: 13, quietTail: false)
    #expect(late.plain == SubtitleCut(committed: nil, dropSeconds: 11, pending: true))
    let none = SubtitleCut(words: [], duration: 12, quietTail: true)
    #expect(none.plain == SubtitleCut(committed: nil, dropSeconds: 10, pending: false))
  }

  @Test func ruleE_waits() {
    let cut = SubtitleCut(words: unpunctuated(through: 4.5), duration: 5, quietTail: true)
    #expect(cut.plain == SubtitleCut(committed: nil, dropSeconds: 0, pending: true))
  }

  @Test func aBeatsB() {
    let words = [w("One.", 2.0), w("Two.", 6.0)]
    let cut = SubtitleCut(words: words, duration: 6.5, quietTail: true)
    #expect(cut.plain == SubtitleCut(committed: "One. Two.", dropSeconds: 6.5, pending: false))
  }

  @Test func bBeatsC() {
    let words =
      unpunctuated(through: 4.5) + [w("end.", 5.0)]
      + unpunctuated(through: 12.0)
      .filter { $0.end > 5.0 }
    let cut = SubtitleCut(words: words, duration: 12.5, quietTail: false)
    #expect(cut.dropSeconds == 5.0)
    #expect(cut.committed == SubtitleCut.join(words.prefix { $0.end <= 5.0 }))
  }

  @Test func cBeatsD() {
    let cut = SubtitleCut(
      words: [w("early", 3.0), w("late", 12.0)], duration: 12.5, quietTail: false)
    #expect(cut.plain == SubtitleCut(committed: "early", dropSeconds: 3.0, pending: true))
  }

  @Test func anEllipsisEndsASentence() {
    let cut = SubtitleCut(words: [w("Well…", 2.0), w("so", 3.5)], duration: 4, quietTail: false)
    #expect(cut.plain == SubtitleCut(committed: "Well…", dropSeconds: 2.0, pending: true))
  }

  @Test(arguments: ["”", "»", "\"", ")"])
  func aClosingQuoteDoesNotHideTheSentenceEnd(closer: String) {
    let words = [w("Stop", 0.6), w("now.\(closer)", 1.4)]
    let cut = SubtitleCut(words: words, duration: 2, quietTail: true)
    #expect(
      cut.plain == SubtitleCut(committed: "Stop now.\(closer)", dropSeconds: 2, pending: false))
  }

  @Test func theCutSaysWhereItsWordsAre() {
    let words = [
      TimedText(start: 0.25, end: 0.5, text: "One."), TimedText(start: 1, end: 2, text: "Two."),
      TimedText(start: 3, end: 4, text: "three"),
    ]
    #expect(SubtitleCut(words: words, duration: 4.5, quietTail: false).span == 0.25...2)
    #expect(SubtitleCut(words: words, duration: 4.5, quietTail: true, ended: true).span == 0.25...4)
    #expect(SubtitleCut(words: words, duration: 2.5, quietTail: false).span == 0.25...0.5)
    #expect(SubtitleCut(words: [words[2]], duration: 4.5, quietTail: false).span == nil)
  }

  @Test func pendingWhenWordsRemain() {
    #expect(
      SubtitleCut(words: [w("One.", 1.0), w("two", 2.5)], duration: 3, quietTail: false).pending)
    #expect(!SubtitleCut(words: [w("One.", 1.0)], duration: 3, quietTail: false).pending)
    #expect(!SubtitleCut(words: [], duration: 3, quietTail: false).pending)
  }
}
