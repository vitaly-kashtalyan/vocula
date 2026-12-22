import Foundation
import Testing

@testable import VoculaKit

@Suite struct SubtitleFailuresTests {
  private enum Plain: Error { case first, second }

  @Test func eachKindLogsOncePerRun() {
    let log = DiagnosticLog(
      fileURL: meetingTemporaryDirectory().appendingPathComponent("diagnostics.json"))
    var failures = SubtitleFailures()
    let kinds: [SubtitleFailures.Kind] = [
      .fetch, .fetch, .load, .recognize, .translate, .translate, .prepare, .prepare,
      .speakersFetch, .speakersLoad, .speakersFail, .speakersFail,
    ]
    for (code, kind) in kinds.enumerated() { failures.record(kind, code: code, in: log) }
    failures.record(.load, code: 9, in: nil)
    var nextRun = SubtitleFailures()
    nextRun.record(.fetch, code: -5, in: log)
    #expect(log.recent(100).allSatisfy { $0.kind == "subtitles.failed" })
    #expect(
      log.recent(100).reversed().map(\.detail) == [
        "step=fetch code=0", "step=load code=2", "step=recognize code=3",
        "step=translate code=4", "step=prepare code=6", "step=speakersFetch code=8",
        "step=speakersLoad code=9", "step=speakersFail code=10", "step=fetch code=-5",
      ])
  }

  @Test func aFailureWithNoLogIsStillCountedAsLogged() {
    let log = DiagnosticLog(
      fileURL: meetingTemporaryDirectory().appendingPathComponent("diagnostics.json"))
    var failures = SubtitleFailures()
    failures.record(.translate, code: 1, in: nil)
    failures.record(.translate, code: 2, in: log)
    #expect(log.recent(100).isEmpty)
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
