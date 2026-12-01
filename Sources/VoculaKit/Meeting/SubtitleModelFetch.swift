import Foundation

public struct SubtitleModelFetch: Equatable, Sendable {
  public enum Action: Equatable, Sendable {
    case wait, fetch, start, showFailed
  }

  private var tried = false
  private var failed = false
  public private(set) var waitingForNetwork = false

  public init() {}

  public mutating func next(modelReady: Bool, downloaderBusy: Bool, networkAllowed: Bool)
    -> Action
  {
    waitingForNetwork = false
    if modelReady { return .start }
    if failed || downloaderBusy { return .wait }
    guard networkAllowed else {
      waitingForNetwork = true
      return .wait
    }
    guard !tried else { return .wait }
    tried = true
    return .fetch
  }

  public mutating func fetchReturned(modelReady: Bool, downloaderBusy: Bool) -> Action {
    if modelReady { return .start }
    if downloaderBusy {
      tried = false
      return .wait
    }
    failed = true
    return .showFailed
  }
}
