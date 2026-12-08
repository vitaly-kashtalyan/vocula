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

  @Test func withinTheSlackFollows() {
    #expect(SubtitleScroll.following(false, from: at(300), to: at(500), userScrolling: false))
    #expect(SubtitleScroll.following(false, from: at(300), to: at(500), userScrolling: true))
  }

  @Test func aUserScrollUpPauses() {
    #expect(!SubtitleScroll.following(true, from: at(520), to: at(300), userScrolling: true))
    #expect(SubtitleScroll.following(true, from: at(520), to: at(505), userScrolling: true))
  }

  @Test func aTrimDuringAUserScrollKeepsFollowing() {
    #expect(
      SubtitleScroll.following(true, from: at(520), to: at(470, content: 800), userScrolling: true))
  }

  @Test func aUserScrollThatDoesNotGoUpKeepsTheChoice() {
    #expect(SubtitleScroll.following(true, from: at(300), to: at(350), userScrolling: true))
    #expect(!SubtitleScroll.following(false, from: at(300), to: at(350), userScrolling: true))
    #expect(
      SubtitleScroll.following(true, from: at(520), to: at(520, content: 900), userScrolling: true))
  }

  @Test func outsideAUserScrollNothingPauses() {
    #expect(SubtitleScroll.following(true, from: at(520), to: at(300), userScrolling: false))
    #expect(
      SubtitleScroll.following(true, from: at(520), to: at(520, content: 900), userScrolling: false)
    )
    #expect(!SubtitleScroll.following(false, from: at(300), to: at(250), userScrolling: false))
  }

  @Test func scrollsDownOnlyWhileFollowingAndNotTouched() {
    #expect(SubtitleScroll.scrollsDown(following: true, at: at(400), userScrolling: false))
    #expect(!SubtitleScroll.scrollsDown(following: true, at: at(519.6), userScrolling: false))
    #expect(!SubtitleScroll.scrollsDown(following: false, at: at(400), userScrolling: false))
    #expect(!SubtitleScroll.scrollsDown(following: true, at: at(400), userScrolling: true))
  }
}
