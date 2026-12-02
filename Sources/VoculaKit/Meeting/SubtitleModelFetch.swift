import Foundation

public struct SubtitleModelFetch: Equatable, Sendable {
  public enum Action: Equatable, Sendable {
    case wait, fetch, start, showFailed
  }

  private enum Phase {
    case idle, fetching, failed
  }

  private var phase = Phase.idle
  public private(set) var waitingForNetwork = false

  public init() {}

  public static func networkAllowed(isExpensive: Bool?, isConstrained: Bool?) -> Bool {
    isExpensive == false && isConstrained == false
  }

  public static func downloadFraction(
    current: ModelID?, fractions: [ModelID: Double], model: ModelID
  ) -> Double? {
    current == model ? fractions[model] : nil
  }

  public mutating func next(modelReady: Bool, downloaderBusy: Bool, networkAllowed: Bool)
    -> Action
  {
    waitingForNetwork = false
    if modelReady { return .start }
    guard phase == .idle, !downloaderBusy else { return .wait }
    guard networkAllowed else {
      waitingForNetwork = true
      return .wait
    }
    phase = .fetching
    return .fetch
  }

  public mutating func fetchReturned(modelReady: Bool, downloaderBusy: Bool) -> Action {
    guard phase == .fetching else { return .wait }
    if modelReady {
      phase = .idle
      return .start
    }
    if downloaderBusy {
      phase = .idle
      return .wait
    }
    phase = .failed
    return .showFailed
  }
}
