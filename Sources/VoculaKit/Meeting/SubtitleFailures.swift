import Foundation

public struct SubtitleFailures: Sendable {
  public enum Kind: String, Sendable {
    case fetch, load, recognize, translate, prepare
  }

  private static let troubleAfter = 3
  private static let codedDomains: Set<String> = [
    NSOSStatusErrorDomain, NSCocoaErrorDomain, NSPOSIXErrorDomain, NSURLErrorDomain,
  ]

  private var logged: Set<Kind> = []
  private var failedPasses = 0

  public init() {}

  public mutating func shouldLog(_ kind: Kind) -> Bool {
    logged.insert(kind).inserted
  }

  public mutating func passFailed() {
    failedPasses += 1
  }

  public mutating func passSucceeded() {
    failedPasses = 0
  }

  public var cannotRecognise: Bool { failedPasses >= Self.troubleAfter }

  public static func code(of error: any Error) -> Int {
    switch error {
    case MeetingFailure.failed(_, let code): return Int(code)
    case MeetingStoreError.failed(_, let code): return code
    default:
      let bridged = error as NSError
      return codedDomains.contains(bridged.domain) ? bridged.code : 0
    }
  }
}
