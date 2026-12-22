import Foundation

public struct SubtitleLifecycle: Equatable, Sendable {
  public enum Event: Equatable, Sendable {
    case launched
    case switchSet(Bool)
    case panelClosed
    case terminating
  }

  public enum Effect: Equatable, Sendable {
    case start, stop, closePanel
    case storeSwitch(Bool)
  }

  public private(set) var switchOn: Bool
  public private(set) var running = false
  private var terminated = false

  public init(switchOn: Bool) {
    self.switchOn = switchOn
  }

  public mutating func handle(_ event: Event) -> [Effect] {
    guard !terminated else { return [] }
    switch event {
    case .launched:
      return switchOn ? start() : []
    case .switchSet(let on):
      guard on != switchOn else { return [] }
      switchOn = on
      return [.storeSwitch(on)] + (on ? start() : stop() + [.closePanel])
    case .panelClosed:
      guard running else { return [] }
      switchOn = false
      return [.storeSwitch(false)] + stop()
    case .terminating:
      terminated = true
      return stop()
    }
  }

  private mutating func start() -> [Effect] {
    guard !running else { return [] }
    running = true
    return [.start]
  }

  private mutating func stop() -> [Effect] {
    guard running else { return [] }
    running = false
    return [.stop]
  }
}

public enum SubtitleStatus: Equatable, Sendable {
  case modelFailed, cannotRecognise
}

public enum SubtitleNamesLine: Equatable, Sendable {
  case delay
  case downloading(Double)
  case waitingForNetwork, downloadFailed, notWorking

  public static func decide(
    on: Bool, explains: Bool, fetch: SubtitleModelFetch.State, failed: Bool
  ) -> SubtitleNamesLine? {
    guard on else { return nil }
    switch fetch {
    case .downloading(let fraction): return .downloading(fraction)
    case .waitingForNetwork: return .waitingForNetwork
    case .failed: return .downloadFailed
    case .idle: break
    }
    if failed { return .notWorking }
    return explains ? .delay : nil
  }
}

public enum SubtitlePanelLine: Equatable, Sendable {
  case trouble(SubtitleTrouble)
  case status(SubtitleStatus)
  case downloading(Double)
  case waitingForNetwork, downloadFailed, empty, none
  case names(SubtitleNamesLine)

  public static func decide(
    trouble: SubtitleTrouble?, status: SubtitleStatus?, fetch: SubtitleModelFetch.State,
    names: SubtitleNamesLine?, hasLines: Bool, listening: Bool
  ) -> SubtitlePanelLine {
    switch fetch {
    case .downloading(let fraction): return .downloading(fraction)
    case .waitingForNetwork: return .waitingForNetwork
    case .failed: return .downloadFailed
    case .idle: break
    }
    if status == .modelFailed { return .status(.modelFailed) }
    if let trouble { return .trouble(trouble) }
    if status == .cannotRecognise { return .status(.cannotRecognise) }
    if let names { return .names(names) }
    return listening && !hasLines ? .empty : .none
  }

  var announces: Bool {
    switch self {
    case .trouble, .status, .downloading, .waitingForNetwork, .downloadFailed, .names: true
    case .empty, .none: false
    }
  }

  fileprivate var isTrouble: Bool {
    if case .trouble = self { true } else { false }
  }

  fileprivate var kind: SubtitlePanelLine {
    switch self {
    case .downloading: .downloading(0)
    case .names(.downloading): .names(.downloading(0))
    default: self
    }
  }
}

public struct SubtitleAnnouncements: Equatable, Sendable {
  public enum Speech: Equatable, Sendable {
    case line(SubtitlePanelLine)
    case footer
  }

  private var spokenKinds: [SubtitlePanelLine] = []
  private var footerSpoken = false

  public init() {}

  public mutating func namesRetried() {
    spokenKinds.removeAll { if case .names = $0 { true } else { false } }
  }

  public mutating func speak(
    _ line: SubtitlePanelLine, footer: Bool, recording: Bool = false
  ) -> [Speech] {
    var speech: [Speech] = []
    if line.announces, !(recording && line.isTrouble), !spokenKinds.contains(line.kind) {
      spokenKinds.append(line.kind)
      speech.append(.line(line))
    }
    if footer, !footerSpoken {
      footerSpoken = true
      speech.append(.footer)
    }
    return speech
  }
}
