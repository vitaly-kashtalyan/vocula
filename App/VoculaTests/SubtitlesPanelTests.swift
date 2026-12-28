import AppKit
import SwiftUI
import Testing

@testable import Vocula
@testable import VoculaKit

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

  @Test(.timeLimit(.minutes(1))) func showingThePanelChecksTheChosenPair() async {
    let (asked, ask) = AsyncStream<String>.makeStream()
    var environment = LiveSubtitles.Environment.inert
    environment.identifiers = { ["en", "ru"] }
    environment.preferredLanguages = { ["ru-RU"] }
    environment.status = { source, target in
      ask.yield("\(source.code)>\(target.code)")
      return .installed
    }
    let subtitles = LiveSubtitles(environment)
    let panel = SubtitlesPanel(isSecondCopy: true)
    panel.show(subtitles)
    defer { panel.hide() }
    var reads = asked.makeAsyncIterator()
    #expect(await reads.next() == "en>ru")
  }

  @Test func thePanelOwnsItsSize() async throws {
    let panel = SubtitlesPanel(isSecondCopy: true)
    panel.show(LiveSubtitles())
    defer { panel.hide() }
    let small = NSSize(width: 320, height: 200)
    panel.setContentSize(small)
    try await Task.sleep(for: .milliseconds(300))
    #expect(panel.contentMinSize == small)
    #expect(panel.contentRect(forFrameRect: panel.frame).size == small)
  }

  @Test func tooltipsShowWhileAnotherAppIsActive() {
    #expect(SubtitlesPanel(isSecondCopy: true).allowsToolTipsWhenApplicationIsInactive)
  }

  @Test(
    .timeLimit(.minutes(1)), arguments: ["en", "de", "es", "fr", "it", "pl", "pt-BR", "ru", "uk"])
  func theFooterFitsTheDefaultPanel(language: String) async throws {
    let locale = Locale(identifier: language)
    var environment = LiveSubtitles.Environment.fixture { nil }
    environment.interfaceLocale = { locale }
    environment.fixtureMissing = nil
    environment.identifiers = { ["da", "fi", "nl", "pt", "zh-Hans", "zh-Hant"] }
    let subtitles = LiveSubtitles()
    subtitles.install(environment)
    while subtitles.targets.isEmpty, !Task.isCancelled { await Task.yield() }
    let source = try #require(subtitles.sources.max { $0.name.count < $1.name.count })
    let target = try #require(subtitles.targets.max { $0.name.count < $1.name.count })
    _ = await subtitles.choose(
      SubtitleChoice(source: .language(source.language), target: target.language))
    #expect(subtitles.recording)
    let footer = NSHostingView(
      rootView: SubtitlesFooter(subtitles: subtitles).fixedSize().environment(\.locale, locale))
    let width = footer.fittingSize.width
    #expect(width > 200)
    #expect(width <= SubtitleFrame.width)
  }

  @Test(arguments: ["en", "de", "es", "fr", "it", "pl", "pt-BR", "ru", "uk"])
  func theDownloadOfferFitsTheNarrowestPanel(language: String) {
    let panel = SubtitlesPanel(isSecondCopy: true)
    panel.show(LiveSubtitles())
    defer { panel.hide() }
    let width = panel.contentMinSize.width - 28
    func size(_ view: some View) -> NSSize {
      NSHostingView(rootView: view.environment(\.locale, Locale(identifier: language))).fittingSize
    }
    func sentence(lines: Int?) -> CGFloat {
      size(
        Text(MenuCopy.subtitlesNeedsLanguage).font(.callout).lineLimit(lines).frame(width: width)
      ).height
    }
    #expect(sentence(lines: 3) == sentence(lines: nil))
    let button = Button(MenuCopy.subtitlesDownloadLanguage) {}
      .buttonStyle(.bordered).controlSize(.small).fixedSize()
    #expect((40...width).contains(size(button).width))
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
