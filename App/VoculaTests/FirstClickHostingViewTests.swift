import SwiftUI
import Testing

@testable import Vocula

@MainActor
@Suite("A panel that never takes focus still takes the first click")
struct FirstClickHostingViewTests {
  @Test func theOfferPanelAcceptsTheFirstClick() {
    let host = FirstClickHostingView(
      rootView: CallOfferView(kind: .start, app: nil, icon: nil, accept: {}, dismiss: {}))
    #expect(host.acceptsFirstMouse(for: nil))
  }

  @Test func anyContentAcceptsTheFirstClick() {
    #expect(FirstClickHostingView(rootView: EmptyView()).acceptsFirstMouse(for: nil))
  }
}
