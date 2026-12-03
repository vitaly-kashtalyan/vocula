import Testing

@testable import VoculaKit

@Suite struct SubtitleTextSizeTests {
  @Test func restoringSnapsToTheNearestStep() {
    #expect(SubtitleTextSize.steps == [13, 15, 17, 20, 24, 28, 34])
    #expect(SubtitleTextSize.standard == 15)
    let cases: [(Double?, Double)] = [
      (nil, 15), (0, 15), (-4, 15), (.nan, 15), (.infinity, 15),
      (18, 17), (16, 15), (99, 34), (1, 13), (20, 20),
    ]
    for (stored, restored) in cases {
      #expect(SubtitleTextSize.restored(stored) == restored, "\(String(describing: stored))")
    }
  }

  @Test func stepsStopAtEitherEnd() {
    #expect(SubtitleTextSize.larger(than: 15) == 17)
    #expect(SubtitleTextSize.smaller(than: 15) == 13)
    #expect(SubtitleTextSize.larger(than: 34) == nil)
    #expect(SubtitleTextSize.smaller(than: 13) == nil)
    #expect(SubtitleTextSize.larger(than: 16) == 17)
    #expect(SubtitleTextSize.smaller(than: 16) == 15)
  }
}
