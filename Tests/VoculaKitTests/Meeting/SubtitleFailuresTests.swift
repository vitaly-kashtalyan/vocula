import Foundation
import Testing

@testable import VoculaKit

@Suite struct SubtitleFailuresTests {
  private enum Plain: Error { case first, second }

  @Test func eachKindLogsOncePerRun() {
    var failures = SubtitleFailures()
    let kinds: [SubtitleFailures.Kind] = [
      .fetch, .fetch, .load, .recognize, .translate, .translate, .prepare, .prepare,
    ]
    let logged = kinds.map { failures.shouldLog($0) }
    #expect(logged == [true, false, true, true, true, false, true, false])
    #expect(SubtitleFailures.Kind.recognize.rawValue == "recognize")
    #expect(SubtitleFailures.Kind.prepare.rawValue == "prepare")
    var nextRun = SubtitleFailures()
    let again = nextRun.shouldLog(.fetch)
    #expect(again)
  }

  @Test func threeFailedPassesShowTrouble() {
    var failures = SubtitleFailures()
    failures.passFailed()
    failures.passFailed()
    #expect(!failures.cannotRecognise)
    failures.passFailed()
    #expect(failures.cannotRecognise)
  }

  @Test func aSuccessClearsIt() {
    var failures = SubtitleFailures()
    for _ in 0..<3 { failures.passFailed() }
    failures.passSucceeded()
    #expect(!failures.cannotRecognise)
    failures.passFailed()
    failures.passFailed()
    #expect(!failures.cannotRecognise)
  }

  @Test func codesUnwrapMeetingErrors() {
    #expect(SubtitleFailures.code(of: MeetingFailure.failed(step: "tap", code: -10875)) == -10875)
    #expect(SubtitleFailures.code(of: MeetingStoreError.failed(step: "seal", code: 17)) == 17)
  }

  @Test func osStatusKeepsItsCode() {
    #expect(SubtitleFailures.code(of: NSError(domain: NSOSStatusErrorDomain, code: -50)) == -50)
    #expect(
      SubtitleFailures.code(of: CocoaError(.fileNoSuchFile)) == CocoaError.fileNoSuchFile.rawValue)
    #expect(SubtitleFailures.code(of: POSIXError(.ENOENT)) == Int(POSIXErrorCode.ENOENT.rawValue))
    #expect(SubtitleFailures.code(of: URLError(.timedOut)) == URLError.timedOut.rawValue)
  }

  @Test func swiftEnumsLogZero() {
    #expect(SubtitleFailures.code(of: Plain.second) == 0)
    #expect(SubtitleFailures.code(of: MeetingStoreError.refused) == 0)
    #expect(SubtitleFailures.code(of: MeetingFailure.notOpened) == 0)
    #expect(SubtitleFailures.code(of: NSError(domain: "elsewhere", code: 9)) == 0)
  }
}
