import Foundation
import Testing

@testable import VoculaKit

private final class FakeTap: PausableTrackSource, @unchecked Sendable {
  enum Start { case succeeds, fails, waits }

  private struct State {
    var delivers = true
    var count = 0
    var pauses = 0
    var resumes = 0
    var stops = 0
    var finishes = 0
    var queued: [TrackDrain] = []
  }

  let answered = Gate()
  let opened = Latch()
  private let lock = NSLock()
  private let start: Start
  private let failsToPause: Bool
  private let failsToResume: Bool
  private var state = State()

  init(_ start: Start = .succeeds, failsToPause: Bool = false, failsToResume: Bool = false) {
    self.start = start
    self.failsToPause = failsToPause
    self.failsToResume = failsToResume
  }

  var callbacks: Int {
    lock.withLock {
      if state.delivers { state.count += 1 }
      return state.count
    }
  }

  var pauses: Int { lock.withLock { state.pauses } }
  var resumes: Int { lock.withLock { state.resumes } }
  var stops: Int { lock.withLock { state.stops } }
  var finishes: Int { lock.withLock { state.finishes } }

  func stall() { lock.withLock { state.delivers = false } }

  func queue(_ level: Int16, seconds: Int) {
    let samples = Array(repeating: level, count: seconds * MeetingRecording.sampleRate)
    lock.withLock {
      state.queued.append(TrackDrain(runs: [MeetingRun(start: 0, samples: samples)]))
    }
  }

  func start() async throws {
    opened.open()
    switch start {
    case .succeeds: return
    case .fails: throw MeetingFailure.failed(step: "output", code: 7)
    case .waits: await answered.wait()
    }
  }

  func pause() async throws {
    lock.withLock { state.pauses += 1 }
    if failsToPause { throw MeetingFailure.failed(step: "stop", code: 8) }
  }

  func resume() async throws {
    lock.withLock { state.resumes += 1 }
    if failsToResume { throw MeetingFailure.failed(step: "start", code: 9) }
  }

  func stop() { lock.withLock { state.stops += 1 } }

  func finished() async { lock.withLock { state.finishes += 1 } }

  func drain() -> TrackDrain {
    lock.withLock { state.queued.isEmpty ? TrackDrain() : state.queued.removeFirst() }
  }
}

private final class CaptureRig: @unchecked Sendable {
  private struct State {
    var playing = false
    var dictating = false
    var made = 0
    var codes: [Int] = []
    var troubles: [SubtitleTrouble?] = []
  }

  let clock = TestClock()
  private(set) var capture: SubtitleCapture!
  private let lock = NSLock()
  private let taps: [FakeTap]
  private var state = State()
  private var running: Task<Void, Never>?

  init(_ taps: FakeTap...) {
    self.taps = taps
    capture = SubtitleCapture(
      SubtitleCapture.Dependencies(
        makeSource: { [unowned self] in next() },
        isNeeded: { [unowned self] in with { $0.playing } },
        dictationActive: { [unowned self] in with { $0.dictating } },
        now: { [clock] in clock.now() }, sleep: { [clock] in try await clock.sleep(for: $0) },
        publish: { [unowned self] trouble in with { $0.troubles.append(trouble) } },
        failed: { [unowned self] code in with { $0.codes.append(code) } }))
  }

  var made: Int { with { $0.made } }
  var codes: [Int] { with { $0.codes } }
  var troubles: [SubtitleTrouble?] { with { $0.troubles } }

  func playing(_ on: Bool) { with { $0.playing = on } }
  func dictating(_ on: Bool) { with { $0.dictating = on } }

  func begin() async {
    let capture = capture!
    running = Task { await capture.run() }
    await clock.untilSleeping()
    await settle()
  }

  func pass(_ seconds: Double) async {
    for _ in 0..<Int(seconds * 2) {
      clock.advance(by: SubtitleCapture.cadence)
      await clock.untilSleeping()
    }
    await settle()
  }

  func settle() async {
    for _ in 0..<100 { await Task.yield() }
  }

  func end() async {
    running?.cancel()
    await running?.value
  }

  private func with<T>(_ body: (inout State) -> T) -> T { lock.withLock { body(&state) } }

  private func next() -> FakeTap {
    with {
      defer { $0.made += 1 }
      return taps[min($0.made, taps.count - 1)]
    }
  }
}

@Suite("The subtitles' own capture of other apps", .timeLimit(.minutes(1)))
struct SubtitleCaptureTests {
  @Test func itOpensAtOnceEvenWithNothingPlaying() async {
    let rig = CaptureRig(FakeTap())
    await rig.begin()
    #expect(rig.made == 1)
    #expect(rig.troubles.isEmpty)
    await rig.end()
  }

  @Test func itPausesTenSecondsAfterTheLastSoundAndResumesWithTheNext() async {
    let tap = FakeTap()
    let rig = CaptureRig(tap)
    rig.playing(true)
    await rig.begin()
    await rig.pass(30)
    #expect(tap.pauses == 0)
    rig.playing(false)
    await rig.pass(9.5)
    #expect(tap.pauses == 0)
    await rig.pass(0.5)
    #expect(tap.pauses == 1)
    await rig.pass(600)
    #expect(tap.pauses == 1)
    #expect(tap.resumes == 0)
    rig.playing(true)
    await rig.pass(0.5)
    #expect(tap.resumes == 1)
    await rig.pass(30)
    #expect(tap.pauses == 1)
    #expect(rig.made == 1)
    #expect(rig.troubles.isEmpty)
    await rig.end()
  }

  @Test func nothingChangesDuringADictation() async {
    let tap = FakeTap()
    let rig = CaptureRig(tap)
    rig.playing(true)
    await rig.begin()
    rig.playing(false)
    rig.dictating(true)
    await rig.pass(60)
    #expect(tap.pauses == 0)
    rig.dictating(false)
    await rig.pass(0.5)
    #expect(tap.pauses == 1)
    rig.dictating(true)
    rig.playing(true)
    await rig.pass(5)
    #expect(tap.resumes == 0)
    rig.dictating(false)
    await rig.pass(0.5)
    #expect(tap.resumes == 1)
    await rig.end()
  }

  @Test func itDoesNotOpenDuringADictation() async {
    let rig = CaptureRig(FakeTap())
    rig.dictating(true)
    await rig.begin()
    await rig.pass(5)
    #expect(rig.made == 0)
    rig.dictating(false)
    await rig.pass(0.5)
    #expect(rig.made == 1)
    await rig.end()
  }

  @Test func aStalledCaptureIsReopenedAtMostOnceAMinute() async {
    let (dead, alive) = (FakeTap(), FakeTap())
    dead.stall()
    let rig = CaptureRig(dead, alive)
    rig.playing(true)
    await rig.begin()
    await rig.pass(9.5)
    #expect(dead.stops == 0)
    await rig.pass(0.5)
    #expect(dead.stops == 1)
    #expect(dead.finishes == 1)
    #expect(rig.codes == [0])
    #expect(rig.troubles == [.nothingDelivered])
    await rig.pass(49)
    #expect(rig.made == 1)
    await rig.pass(1)
    #expect(rig.made == 2)
    #expect(rig.troubles == [.nothingDelivered, nil])
    await rig.pass(60)
    #expect(rig.made == 2)
    await rig.end()
  }

  @Test func aClosedCaptureStaysClosedWhileNothingPlays() async {
    let dead = FakeTap()
    dead.stall()
    let rig = CaptureRig(dead, FakeTap())
    rig.playing(true)
    await rig.begin()
    await rig.pass(11)
    rig.playing(false)
    await rig.pass(300)
    #expect(rig.made == 1)
    rig.playing(true)
    await rig.pass(0.5)
    #expect(rig.made == 2)
    await rig.end()
  }

  @Test func aFailedStartIsReportedAndTriedAgain() async {
    let (broken, alive) = (FakeTap(.fails), FakeTap())
    let rig = CaptureRig(broken, alive)
    rig.playing(true)
    await rig.begin()
    await rig.pass(0.5)
    #expect(rig.codes == [7])
    #expect(rig.troubles == [.nothingDelivered])
    #expect(broken.finishes == 1)
    await rig.pass(60)
    #expect(rig.made == 2)
    #expect(rig.troubles == [.nothingDelivered, nil])
    await rig.end()
  }

  @Test func aCaptureThatCannotPauseIsClosed() async {
    let broken = FakeTap(failsToPause: true)
    let rig = CaptureRig(broken, FakeTap())
    await rig.begin()
    await rig.pass(10)
    #expect(rig.codes == [8])
    #expect(broken.stops == 1)
    #expect(broken.finishes == 1)
    await rig.pass(60)
    #expect(rig.made == 1)
    rig.playing(true)
    await rig.pass(0.5)
    #expect(rig.made == 2)
    await rig.end()
  }

  @Test func aStallLongAfterTheOpeningIsReopenedWithoutAWord() async {
    let tap = FakeTap()
    let rig = CaptureRig(tap, FakeTap())
    rig.playing(true)
    await rig.begin()
    await rig.pass(60)
    tap.stall()
    await rig.pass(10.5)
    #expect(rig.codes == [0])
    #expect(rig.made == 2)
    #expect(rig.troubles.isEmpty)
    await rig.end()
  }

  @Test func aFailedResumeClosesTheCapture() async {
    let broken = FakeTap(failsToResume: true)
    let rig = CaptureRig(broken, FakeTap())
    await rig.begin()
    await rig.pass(70)
    #expect(broken.pauses == 1)
    rig.playing(true)
    await rig.pass(0.5)
    #expect(rig.codes == [9])
    #expect(broken.finishes == 1)
    #expect(rig.made == 2)
    #expect(rig.troubles.isEmpty)
    await rig.end()
  }

  @Test func anUnansweredPermissionPromptIsExplainedAfterFifteenSeconds() async {
    let tap = FakeTap(.waits)
    let rig = CaptureRig(tap)
    await rig.begin()
    await rig.pass(14.5)
    #expect(rig.troubles.isEmpty)
    await rig.pass(0.5)
    #expect(rig.troubles == [.waitingForPermission])
    await rig.pass(120)
    #expect(rig.made == 1)
    tap.answered.open()
    await rig.settle()
    await rig.pass(0.5)
    #expect(rig.troubles == [.waitingForPermission, nil])
    await rig.end()
  }

  @Test func aMinuteOfZerosIsExplainedUntilTheFirstSound() async {
    let tap = FakeTap()
    let rig = CaptureRig(tap)
    rig.playing(true)
    await rig.begin()
    tap.queue(0, seconds: 59)
    #expect(rig.capture.drain().count == 1)
    await rig.pass(0.5)
    #expect(rig.troubles.isEmpty)
    tap.queue(0, seconds: 1)
    _ = rig.capture.drain()
    await rig.pass(0.5)
    #expect(rig.troubles == [.nothingHeardYet])
    tap.queue(1, seconds: 1)
    _ = rig.capture.drain()
    tap.queue(0, seconds: 90)
    _ = rig.capture.drain()
    await rig.pass(0.5)
    #expect(rig.troubles == [.nothingHeardYet, nil])
    await rig.end()
  }

  @Test func theEndTearsTheCaptureDown() async {
    let tap = FakeTap()
    let rig = CaptureRig(tap)
    await rig.begin()
    await rig.end()
    #expect(tap.stops == 1)
    #expect(tap.finishes == 1)
    #expect(rig.capture.drain().isEmpty)
  }

  @Test func theEndWaitsForAnUnansweredPrompt() async {
    let tap = FakeTap(.waits)
    let rig = CaptureRig(tap)
    await rig.begin()
    let ended = Task { await rig.end() }
    while tap.stops == 0 { await Task.yield() }
    await rig.settle()
    #expect(tap.finishes == 0)
    tap.answered.open()
    await ended.value
    #expect(tap.finishes == 1)
  }
}
