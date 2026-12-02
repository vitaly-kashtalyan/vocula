import Testing

@testable import VoculaKit

@Suite struct SubtitleFrameTests {
  private let screen = SubtitleRect(x: 0, y: 25, width: 1440, height: 875)
  private let second = SubtitleRect(x: 1440, y: 0, width: 1920, height: 1080)

  @Test func aSecondCopyHasNoAutosaveName() {
    #expect(SubtitleFrame.autosaveName(isSecondCopy: true) == nil)
    #expect(SubtitleFrame.autosaveName(isSecondCopy: false) == "VoculaSubtitlesPanel")
  }

  @Test func aRememberedFrameOnScreenIsKept() {
    let onSecond = SubtitleRect(x: 2000, y: 100, width: 400, height: 300)
    #expect(
      SubtitleFrame.resolve(remembered: onSecond, visibleFrames: [screen, second], main: screen)
        == onSecond)
    let overlapping = SubtitleRect(x: -300, y: 100, width: 400, height: 300)
    #expect(
      SubtitleFrame.resolve(remembered: overlapping, visibleFrames: [screen], main: screen)
        == overlapping)
  }

  @Test func anOffScreenFrameFallsBackToTheRightEdge() {
    let rightEdge = SubtitleRect(x: 1440 - 520, y: 25, width: 520, height: 875)
    let gone = SubtitleRect(x: 2000, y: 100, width: 400, height: 300)
    #expect(SubtitleFrame.width == 520)
    #expect(
      SubtitleFrame.resolve(remembered: gone, visibleFrames: [screen], main: screen) == rightEdge)
    let touching = SubtitleRect(x: 1440, y: 100, width: 400, height: 300)
    #expect(
      SubtitleFrame.resolve(remembered: touching, visibleFrames: [screen], main: screen)
        == rightEdge)
    #expect(
      SubtitleFrame.resolve(remembered: nil, visibleFrames: [screen], main: screen) == rightEdge)
    #expect(
      SubtitleFrame.resolve(remembered: nil, visibleFrames: [second, screen], main: nil)
        == SubtitleRect(x: 1440 + 1920 - 520, y: 0, width: 520, height: 1080))
  }

  @Test func noScreensGivesNil() {
    let remembered = SubtitleRect(x: 0, y: 0, width: 400, height: 300)
    #expect(SubtitleFrame.resolve(remembered: remembered, visibleFrames: [], main: nil) == nil)
    #expect(SubtitleFrame.resolve(remembered: nil, visibleFrames: [], main: nil) == nil)
  }
}
