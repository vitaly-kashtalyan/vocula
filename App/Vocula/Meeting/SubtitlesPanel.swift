import AppKit
import SwiftUI
import VoculaKit

final class SubtitlesPanel: NSPanel, NSWindowDelegate {
  private static let minimum = NSSize(width: 320, height: 200)
  private static let settle: Duration = .seconds(1)

  var closedByUser: () -> Void = {}
  private var remembered = false
  private var saving: Task<Void, Never>?

  init(isSecondCopy: Bool) {
    super.init(
      contentRect: NSRect(x: 0, y: 0, width: SubtitleFrame.width, height: SubtitleFrame.height),
      styleMask: [.titled, .closable, .resizable, .utilityWindow, .hudWindow, .nonactivatingPanel],
      backing: .buffered, defer: true)
    title = String(localized: MenuCopy.subtitlesTitle)
    appearance = NSAppearance(named: .darkAqua)
    level = .floating
    collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    sharingType = .none
    hidesOnDeactivate = false
    allowsToolTipsWhenApplicationIsInactive = true
    isReleasedWhenClosed = false
    delegate = self
    if let name = SubtitleFrame.autosaveName(isSecondCopy: isSecondCopy) {
      setFrameAutosaveName(name)
      remembered = setFrameUsingName(name)
    }
  }

  override var canBecomeKey: Bool { false }

  static func content(_ subtitles: LiveSubtitles) -> NSView {
    let host = FirstClickHostingView(rootView: SubtitlesView(subtitles: subtitles))
    host.sizingOptions = []
    host.autoresizingMask = [.width, .height]
    // Workaround: a hosting view that is the window's content view rewrites contentMinSize on every layout.
    let container = NSView()
    container.addSubview(host)
    return container
  }

  func show(_ subtitles: LiveSubtitles) {
    contentView = Self.content(subtitles)
    contentMinSize = Self.minimum
    closedByUser = { [weak subtitles] in subtitles?.panelClosedByUser() }
    place()
    orderFrontRegardless()
  }

  func hide() {
    orderOut(nil)
  }

  override func close() {
    super.close()
    save()
    closedByUser()
  }

  func windowDidEndLiveResize(_ notification: Notification) {
    save()
  }

  func windowDidMove(_ notification: Notification) {
    saving?.cancel()
    saving = Task { [weak self] in
      guard (try? await Task.sleep(for: Self.settle)) != nil else { return }
      self?.save()
    }
  }

  private func save() {
    guard !frameAutosaveName.isEmpty else { return }
    UserDefaults.standard.synchronize()
  }

  private func place() {
    let screens = NSScreen.screens.map { Self.rect($0.visibleFrame) }
    guard
      let placed = SubtitleFrame.resolve(
        remembered: remembered ? Self.rect(frame) : nil, visibleFrames: screens,
        main: NSScreen.main.map { Self.rect($0.visibleFrame) })
    else { return }
    setFrame(
      NSRect(x: placed.x, y: placed.y, width: placed.width, height: placed.height), display: true)
    remembered = true
  }

  private static func rect(_ rect: NSRect) -> SubtitleRect {
    SubtitleRect(
      x: rect.origin.x, y: rect.origin.y, width: rect.size.width, height: rect.size.height)
  }
}
