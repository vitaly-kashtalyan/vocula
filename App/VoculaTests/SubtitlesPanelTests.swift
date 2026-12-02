import AppKit
import Testing

@testable import Vocula

@MainActor
@Suite("The subtitles panel floats without taking focus")
struct SubtitlesPanelTests {
  @Test func thePanelProtectsFocus() {
    let panel = SubtitlesPanel(isSecondCopy: true)
    #expect(!panel.canBecomeKey)
    #expect(panel.styleMask.contains(.nonactivatingPanel))
    #expect(panel.sharingType == .none)
    #expect(panel.level == .floating)
    #expect(panel.level.rawValue < NSWindow.Level.statusBar.rawValue)
    #expect(panel.collectionBehavior.contains([.canJoinAllSpaces, .fullScreenAuxiliary]))
    #expect(!panel.hidesOnDeactivate)
  }

  @Test func aSecondCopyPanelHasNoAutosaveName() {
    #expect(SubtitlesPanel(isSecondCopy: true).frameAutosaveName.isEmpty)
  }

  @Test func aProgrammaticHideIsNotAUserClose() {
    let panel = SubtitlesPanel(isSecondCopy: true)
    var closes = 0
    panel.closedByUser = { closes += 1 }
    panel.hide()
    #expect(closes == 0)
    panel.performClose(nil)
    #expect(closes == 1)
  }
}
