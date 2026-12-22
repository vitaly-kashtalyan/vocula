import Foundation

public struct SubtitleFailures: Sendable {
  public enum Kind: String, Sendable {
    case capture, fetch, load, recognize, translate, prepare
    case speakersFetch, speakersLoad, speakersFail
  }

  private static let troubleAfter = 3
  private static let codedDomains: Set<String> = [
    NSOSStatusErrorDomain, NSCocoaErrorDomain, NSPOSIXErrorDomain, NSURLErrorDomain,
  ]

  private var logged: Set<Kind> = []
  private var failedPasses = 0

  public init() {}

  public mutating func record(_ kind: Kind, code: Int, in log: DiagnosticLog?) {
    guard logged.insert(kind).inserted else { return }
    log?.record("subtitles.failed", "step=\(kind.rawValue) code=\(code)")
  }

  mutating func passFailed() {
    failedPasses += 1
  }

  mutating func passSucceeded() {
    failedPasses = 0
  }

  public var cannotRecognise: Bool { failedPasses >= Self.troubleAfter }

  public static func code(of error: any Error) -> Int {
    let bridged = error as NSError
    return codedDomains.contains(bridged.domain) ? bridged.code : MeetingFailure.code(of: error)
  }
}
