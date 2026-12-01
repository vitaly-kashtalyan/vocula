import Foundation

public struct SubtitleYield: Equatable, Sendable {
  public static let tail: UInt64 = 3_000_000_000
  public static let bound: UInt64 = HostTime.adding(DictationSpans.cap, tail)

  private var lifts: [Int: UInt64] = [:]

  public init() {}

  public mutating func apply(_ signal: DictationSignal, at now: UInt64) {
    lifts = lifts.filter { $0.value > now }
    switch signal {
    case .start(let session):
      lifts[session] = HostTime.adding(now, Self.bound)
    case .stop(let session, _):
      guard let lift = lifts[session] else { return }
      lifts[session] = min(lift, HostTime.adding(now, Self.tail))
    case .cancel(let session, _):
      lifts[session] = nil
    }
  }

  public mutating func pipelineEnded() {
    lifts.removeAll()
  }

  public func isActive(at now: UInt64) -> Bool {
    lifts.values.contains { now < $0 }
  }

  public func liftsAt() -> UInt64? {
    lifts.values.max()
  }
}
