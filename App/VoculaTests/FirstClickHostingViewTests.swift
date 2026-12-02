import SwiftUI
import Testing

@testable import Vocula

@MainActor
@Suite("A panel that never takes focus still takes the first click")
struct FirstClickHostingViewTests {
  @Test func theOfferPanelAcceptsTheFirstClick() {
    let content = CallOfferPanel.content(.start, app: nil, icon: nil, accept: {}, dismiss: {})
    #expect(content.acceptsFirstMouse(for: nil))
  }

  @Test func theSubtitlesPanelAcceptsTheFirstClick() {
    #expect(SubtitlesPanel.content(LiveSubtitles()).acceptsFirstMouse(for: nil))
  }

  @Test func anyContentAcceptsTheFirstClick() {
    #expect(FirstClickHostingView(rootView: EmptyView()).acceptsFirstMouse(for: nil))
  }
}
