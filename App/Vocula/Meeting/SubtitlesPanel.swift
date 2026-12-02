import AppKit
import SwiftUI
import VoculaKit

final class SubtitlesPanel: NSPanel, NSWindowDelegate {
  private static let defaultHeight = 400.0
  private static let settle: Duration = .seconds(1)

  var closedByUser: () -> Void = {}
  private var remembered = false
  private var saving: Task<Void, Never>?

  init(isSecondCopy: Bool) {
    super.init(
      contentRect: NSRect(x: 0, y: 0, width: SubtitleFrame.width, height: Self.defaultHeight),
      styleMask: [.titled, .closable, .resizable, .utilityWindow, .hudWindow, .nonactivatingPanel],
      backing: .buffered, defer: true)
    title = String(localized: MenuCopy.subtitlesTitle)
    appearance = NSAppearance(named: .darkAqua)
    level = .floating
    collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    sharingType = .none
    hidesOnDeactivate = false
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
    host.sizingOptions = [.minSize]
    return host
  }

  func show(_ subtitles: LiveSubtitles) {
    contentView = Self.content(subtitles)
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
