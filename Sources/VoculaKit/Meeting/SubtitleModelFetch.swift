import Foundation

public struct SubtitleModelFetch: Equatable, Sendable {
  public enum Action: Equatable, Sendable {
    case wait, fetch, start, showFailed
  }

  public enum State: Equatable, Sendable {
    case idle, waitingForNetwork
    case downloading(Double)
    case failed
  }

  public private(set) var state = State.idle

  public init() {}

  public static func downloadFraction(
    current: ModelID?, fractions: [ModelID: Double], model: ModelID
  ) -> Double? {
    current == model ? fractions[model] : nil
  }

  private var fetching: Bool {
    switch state {
    case .waitingForNetwork, .downloading: true
    case .idle, .failed: false
    }
  }

  public mutating func next(modelReady: Bool, downloaderBusy: Bool) -> Action {
    if modelReady {
      state = .idle
      return .start
    }
    guard state == .idle, !downloaderBusy else { return .wait }
    state = .downloading(0)
    return .fetch
  }

  public mutating func progress(_ fraction: Double?, waitingForNetwork: Bool) {
    guard fetching else { return }
    state = waitingForNetwork ? .waitingForNetwork : .downloading(fraction ?? 0)
  }

  public mutating func fetchReturned(modelReady: Bool, downloaderBusy: Bool) -> Action {
    guard fetching else { return .wait }
    if modelReady {
      state = .idle
      return .start
    }
    if downloaderBusy {
      state = .idle
      return .wait
    }
    state = .failed
    return .showFailed
  }

  public mutating func stop() {
    if fetching { state = .idle }
  }
}
