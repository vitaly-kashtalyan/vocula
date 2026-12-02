import Foundation

public struct SubtitleLifecycle: Equatable, Sendable {
  public enum Event: Equatable, Sendable {
    case switchSet(Bool)
    case recordingStarted, recordingEnded, panelClosed
  }

  public enum Effect: Equatable, Sendable {
    case openPanel, emptyPanel, closePanel, startRunning, stopRunning
    case storeSwitch(Bool)
  }

  public static let historyLimit = 500

  public internal(set) var switchOn: Bool
  public internal(set) var recording = false
  public internal(set) var panelOpen = false

  public init(switchOn: Bool) {
    self.switchOn = switchOn
  }

  public var wantsSignals: Bool { recording && switchOn }

  public mutating func handle(_ event: Event) -> [Effect] {
    switch event {
    case .switchSet(let on):
      guard on != switchOn else { return [] }
      switchOn = on
      guard on else { return [.storeSwitch(false)] + stop() + close() }
      return [.storeSwitch(true)] + (recording ? start() : [])
    case .recordingStarted:
      guard !recording else { return [] }
      recording = true
      return switchOn ? start() : close()
    case .recordingEnded:
      guard recording else { return [] }
      recording = false
      return switchOn ? [.stopRunning] : []
    case .panelClosed:
      guard panelOpen else { return [] }
      panelOpen = false
      guard recording, switchOn else { return [] }
      switchOn = false
      return [.storeSwitch(false), .stopRunning]
    }
  }

  private mutating func start() -> [Effect] {
    defer { panelOpen = true }
    return [panelOpen ? .emptyPanel : .openPanel, .startRunning]
  }

  private func stop() -> [Effect] {
    recording ? [.stopRunning] : []
  }

  private mutating func close() -> [Effect] {
    defer { panelOpen = false }
    return panelOpen ? [.closePanel] : []
  }

  public static func edge(wasRecording: Bool, isRecording: Bool) -> Event? {
    switch (wasRecording, isRecording) {
    case (false, true): .recordingStarted
    case (true, false): .recordingEnded
    default: nil
    }
  }

  public static func appending<T>(_ item: T, to list: [T]) -> [T] {
    Array((list + [item]).suffix(historyLimit))
  }

  public static func writesDefaults(isSecondCopy: Bool) -> Bool {
    !isSecondCopy
  }
}

public enum SubtitleStatus: Equatable, Sendable {
  case modelFailed, cannotRecognise
}

public enum SubtitlePanelLine: Equatable, Sendable {
  case warning(MeetingWarning)
  case status(SubtitleStatus)
  case downloading(Double)
  case waitingForNetwork, downloadFailed, empty, none

  private static let shownWarnings: [MeetingWarning] = [
    .waitingForPermission, .noSystemAudio, .noSystemAudioYet,
  ]

  public static func decide(
    warnings: [MeetingWarning], status: SubtitleStatus?, downloading: Double?,
    waitingForNetwork: Bool, downloadFailed: Bool, hasLines: Bool, listening: Bool
  ) -> SubtitlePanelLine {
    if let downloading { return .downloading(downloading) }
    if waitingForNetwork { return .waitingForNetwork }
    if downloadFailed { return .downloadFailed }
    if status == .modelFailed { return .status(.modelFailed) }
    if let warning = shownWarnings.first(where: warnings.contains) { return .warning(warning) }
    if status == .cannotRecognise { return .status(.cannotRecognise) }
    return listening && !hasLines ? .empty : .none
  }

  public var announces: Bool {
    switch self {
    case .status, .downloading, .waitingForNetwork, .downloadFailed: true
    case .warning, .empty, .none: false
    }
  }
}
