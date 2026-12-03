import Testing

@testable import VoculaKit

@Suite struct SubtitleScrollTests {
  private func at(_ offset: Double, visible: Double = 300, content: Double = 820)
    -> SubtitleScroll
  {
    SubtitleScroll(offset: offset, visible: visible, content: content)
  }

  @Test func atTheBottomWithinSlack() {
    #expect(at(520).atBottom)
    #expect(at(500).atBottom)
    #expect(!at(400).atBottom)
    #expect(at(0, content: 200).atBottom)
  }

  @Test func onlyAScrollChangesFollowing() {
    let bottom = at(520)
    #expect(!SubtitleScroll.following(true, from: bottom, to: at(300)))
    #expect(SubtitleScroll.following(false, from: at(300), to: bottom))
    #expect(SubtitleScroll.following(true, from: bottom, to: at(520, content: 900)))
    #expect(!SubtitleScroll.following(false, from: at(300), to: at(300, content: 900)))
    #expect(SubtitleScroll.following(true, from: bottom, to: at(400, visible: 200)))
    #expect(!SubtitleScroll.following(false, from: at(300), to: at(620, visible: 200)))
  }
}
