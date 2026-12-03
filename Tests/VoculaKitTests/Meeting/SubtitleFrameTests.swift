import Testing

@testable import VoculaKit

@Suite struct SubtitleFrameTests {
  private let screen = SubtitleRect(x: 0, y: 25, width: 1440, height: 875)
  private let second = SubtitleRect(x: 1440, y: 0, width: 1920, height: 1080)
  private let corner = SubtitleRect(x: 1440 - 520, y: 25, width: 520, height: 300)

  private func resolve(_ remembered: SubtitleRect?, on screens: [SubtitleRect]) -> SubtitleRect? {
    SubtitleFrame.resolve(remembered: remembered, visibleFrames: screens, main: screens.first)
  }

  @Test func aSecondCopyHasNoAutosaveName() {
    #expect(SubtitleFrame.autosaveName(isSecondCopy: true) == nil)
    #expect(SubtitleFrame.autosaveName(isSecondCopy: false) == "VoculaSubtitlesPanel")
  }

  @Test func aRememberedFrameOnScreenIsKept() {
    let onSecond = SubtitleRect(x: 2000, y: 100, width: 400, height: 300)
    #expect(resolve(onSecond, on: [screen, second]) == onSecond)
  }

  @Test func aRememberedFrameIsFittedIntoItsScreen() {
    let tall = SubtitleRect(x: 1300, y: -200, width: 520, height: 1400)
    #expect(resolve(tall, on: [screen]) == SubtitleRect(x: 920, y: 25, width: 520, height: 875))
    let overlapping = SubtitleRect(x: -300, y: 100, width: 400, height: 300)
    #expect(
      resolve(overlapping, on: [screen]) == SubtitleRect(x: 0, y: 100, width: 400, height: 300))
  }

  @Test func theScreenItOverlapsMostHoldsIt() {
    let mostlyLeft = SubtitleRect(x: 1200, y: 100, width: 400, height: 300)
    #expect(
      resolve(mostlyLeft, on: [screen, second])
        == SubtitleRect(x: 1040, y: 100, width: 400, height: 300))
    let mostlyRight = SubtitleRect(x: 1300, y: 100, width: 400, height: 300)
    #expect(
      resolve(mostlyRight, on: [screen, second])
        == SubtitleRect(x: 1440, y: 100, width: 400, height: 300))
  }

  @Test func anOffScreenFrameFallsBackToTheBottomRightCorner() {
    #expect(SubtitleFrame.width == 520)
    #expect(SubtitleFrame.height == 300)
    let gone = SubtitleRect(x: 2000, y: 100, width: 400, height: 300)
    #expect(resolve(gone, on: [screen]) == corner)
    let touching = SubtitleRect(x: 1440, y: 100, width: 400, height: 300)
    #expect(resolve(touching, on: [screen]) == corner)
    #expect(resolve(nil, on: [screen]) == corner)
    #expect(
      SubtitleFrame.resolve(remembered: nil, visibleFrames: [second, screen], main: nil)
        == SubtitleRect(x: 1440 + 1920 - 520, y: 0, width: 520, height: 300))
    let small = SubtitleRect(x: 0, y: 0, width: 400, height: 250)
    #expect(resolve(nil, on: [small]) == small)
  }

  @Test func noScreensGivesNil() {
    let remembered = SubtitleRect(x: 0, y: 0, width: 400, height: 300)
    #expect(SubtitleFrame.resolve(remembered: remembered, visibleFrames: [], main: nil) == nil)
    #expect(SubtitleFrame.resolve(remembered: nil, visibleFrames: [], main: nil) == nil)
  }
}
