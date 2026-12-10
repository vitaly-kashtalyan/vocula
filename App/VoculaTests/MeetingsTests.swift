import AVFoundation
import Foundation
import Testing

@testable import Vocula
@testable import VoculaKit

final class Latch: @unchecked Sendable {
  private let lock = NSLock()
  private var opened = false
  private var nextWaiter = 0
  private var cancelled: Set<Int> = []
  private var waiting: [Int: CheckedContinuation<Void, Never>] = [:]

  var isOpen: Bool { lock.withLock { opened } }

  func open() {
    let resumed = lock.withLock {
      opened = true
      defer { waiting = [:] }
      return Array(waiting.values)
    }
    resumed.forEach { $0.resume() }
  }

  func wait() async {
    let id = lock.withLock {
      defer { nextWaiter += 1 }
      return nextWaiter
    }
    await withTaskCancellationHandler {
      await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
        let already = lock.withLock {
          if opened || cancelled.remove(id) != nil { return true }
          waiting[id] = continuation
          return false
        }
        if already { continuation.resume() }
      }
    } onCancel: {
      let parked: CheckedContinuation<Void, Never>? = lock.withLock {
        guard let continuation = waiting.removeValue(forKey: id) else {
          cancelled.insert(id)
          return nil
        }
        return continuation
      }
      parked?.resume()
    }
  }
}

private final class Gate: @unchecked Sendable {
  private let lock = NSLock()
  private var opened = false
  private var waiting: [CheckedContinuation<Void, Never>] = []

  func open() {
    let resumed = lock.withLock {
      opened = true
      defer { waiting = [] }
      return waiting
    }
    resumed.forEach { $0.resume() }
  }

  func wait() async {
    await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
      let already = lock.withLock {
        if opened { return true }
        waiting.append(continuation)
        return false
      }
      if already { continuation.resume() }
    }
  }
}

final class ManualSleeper: @unchecked Sendable {
  private let lock = NSLock()
  private var count = 0
  private var parked:
    [Int: (duration: Duration, continuation: CheckedContinuation<Void, any Error>)] =
      [:]
  private var cancelledEarly: Set<Int> = []
  private var waiters: [(count: Int, latch: Latch)] = []

  var calls: Int { lock.withLock { count } }

  var sleeping: Int { lock.withLock { parked.count } }

  func sleeping(for duration: Duration) -> Bool {
    lock.withLock { parked.values.contains { $0.duration == duration } }
  }

  func sleep(for duration: Duration) async throws {
    let id = lock.withLock {
      count += 1
      return count
    }
    try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation {
        (continuation: CheckedContinuation<Void, any Error>) in
        let (cancelled, ready): (Bool, [Latch]) = lock.withLock {
          if cancelledEarly.remove(id) != nil { return (true, []) }
          parked[id] = (duration, continuation)
          let ready = waiters.filter { $0.count <= parked.count }.map(\.latch)
          waiters.removeAll { $0.count <= parked.count }
          return (false, ready)
        }
        if cancelled { continuation.resume(throwing: CancellationError()) }
        ready.forEach { $0.open() }
      }
    } onCancel: {
      let continuation: CheckedContinuation<Void, any Error>? = lock.withLock {
        guard let continuation = parked.removeValue(forKey: id)?.continuation else {
          cancelledEarly.insert(id)
          return nil
        }
        return continuation
      }
      continuation?.resume(throwing: CancellationError())
    }
  }

  func fire() {
    let woken = lock.withLock {
      defer { parked = [:] }
      return parked.values.map(\.continuation)
    }
    woken.forEach { $0.resume() }
  }

  func untilSleeping(_ count: Int = 1) async {
    let latch = Latch()
    let ready = lock.withLock {
      if parked.count >= count { return true }
      waiters.append((count, latch))
      return false
    }
    if !ready { await latch.wait() }
  }
}

private final class StubTrack: MeetingTrackSource, SubtitleListenerSource, @unchecked Sendable {
  enum Finish { case immediate, gated, never }

  static let heard = [MeetingRun(start: 7, samples: [3])]

  let finishCalled = Latch()
  private let finish: Finish
  private let gate = Gate()
  private let lock = NSLock()
  private var stops = 0
  private var returned = false
  private var listened = 0

  init(finish: Finish = .immediate) { self.finish = finish }

  var stopCount: Int { lock.withLock { stops } }
  var finishedReturned: Bool { lock.withLock { returned } }
  var listenerDrains: Int { lock.withLock { listened } }
  var callbacks: Int { 0 }

  func openFinish() { gate.open() }

  func start() async throws {}

  func stop() { lock.withLock { stops += 1 } }

  func finished() async {
    finishCalled.open()
    switch finish {
    case .immediate: break
    case .gated: await gate.wait()
    case .never: await Gate().wait()
    }
    lock.withLock { returned = true }
  }

  func drain() -> TrackDrain { TrackDrain() }

  func drainListener() -> TrackDrain {
    lock.withLock { listened += 1 }
    return TrackDrain(runs: Self.heard)
  }
}

private final class KeySource: @unchecked Sendable {
  let called = Latch()
  private let gate: DispatchSemaphore?
  private let lock = NSLock()
  private var failing: MeetingFailure?

  var failure: MeetingFailure? {
    get { lock.withLock { failing } }
    set { lock.withLock { failing = newValue } }
  }

  init(gated: Bool = false, failure: MeetingFailure? = nil) {
    gate = gated ? DispatchSemaphore(value: 0) : nil
    failing = failure
  }

  func open() { gate?.signal() }

  func cipher() throws -> any HistoryCipher {
    called.open()
    gate?.wait()
    if let failure { throw failure }
    return PassthroughCipher()
  }
}

private final class PowerSpy: @unchecked Sendable {
  private let lock = NSLock()
  private var released = 0
  private var onWillSleep: (@Sendable () async -> Void)?

  var releases: Int { lock.withLock { released } }

  func hold(onWillSleep: @escaping @Sendable () async -> Void) -> MeetingPowerHold {
    lock.withLock { self.onWillSleep = onWillSleep }
    return .held(release: { [self] in lock.withLock { released += 1 } })
  }

  func sleep() async {
    await lock.withLock { onWillSleep }?()
  }
}

private final class FakePlayer: MeetingPlayer {
  var duration: TimeInterval = 60
  var currentTime: TimeInterval = 0
  var isPlaying = false
  var stops = 0

  func play() -> Bool {
    isPlaying = true
    return true
  }

  func pause() { isPlaying = false }

  func stop() {
    isPlaying = false
    stops += 1
  }
}

private struct NoSpeech: SpeechDetecting {
  func markup(_ samples: [Float]) async throws -> SpeechMarkup {
    SpeechMarkup(segments: [], totalDuration: .zero)
  }
}

@MainActor
private final class PassProbe {
  var made = 0
  var blocking = false
  var outcome: MeetingListingOutcome = .meetings([])
  var listings = 0
  var listingGate: Latch?
  var transcript: MeetingTranscript?
  var headerResult: MeetingActionResult = .done
  var editedHeaders: [MeetingHeader] = []
  var deleteResult: MeetingActionResult = .done
  var deletes = 0
  var deleteGate: Latch?
  var writeResult: MeetingActionResult = .done
  var written: [(Data, URL)] = []
  var playable: MeetingPlayable = .wav(Data("wav".utf8))
  var loads = 0
  var loadGate: Latch?
  var players: [FakePlayer] = []
  var saveResult: MeetingActionResult = .done
  var saved: [UUID] = []
  var pasted: [String] = []
  let cipherGate = Latch()
  var states: [MeetingDiarizerState] = []
  var fetched: [DiagnosticLog?] = []
  var arrivals: [@MainActor () async -> Void] = []
  var progress: [@MainActor (Int?) -> Void] = []

  func parts(store: MeetingStore) -> MeetingTranscriptionParts {
    MeetingTranscriptionParts(
      makeTranscriber: { [self] log, state, publish in
        made += 1
        states.append(state)
        guard blocking else { return nil }
        let gate = cipherGate
        return MeetingTranscriber(
          MeetingTranscriber.Dependencies(
            store: store,
            cipher: {
              await gate.wait()
              return PassthroughCipher()
            },
            model: { nil }, makeRecognizer: { _ in throw CancellationError() },
            makeDetector: { NoSpeech() },
            diarization: MeetingDiarization(
              state: MeetingDiarizerState(), isInstalled: { true },
              load: { throw CancellationError() },
              discard: {}, wallClock: { Date() }),
            now: { 0 },
            sleep: { try await Task.sleep(for: $0) }, publish: publish, log: log))
      },
      listing: { [self] _ in
        let gate = await MainActor.run {
          listings += 1
          return listingGate
        }
        await gate?.wait()
        return await self.outcome
      },
      transcript: { [self] _ in
        await self.transcript.map(MeetingReadResult.transcript) ?? .failed(step: "read", code: 5)
      },
      updateHeader: { [self] id, _, change in
        await MainActor.run {
          var header = MeetingHeader(id: id, startedAt: Date(timeIntervalSince1970: 0), anchor: 0)
          change(&header)
          editedHeaders.append(header)
          return headerResult
        }
      },
      delete: { [self] _, _ in
        let gate = await MainActor.run {
          deletes += 1
          return deleteGate
        }
        await gate?.wait()
        return await deleteResult
      },
      write: { [self] data, url in
        await MainActor.run {
          written.append((data, url))
          return writeResult
        }
      },
      playable: { [self] _ in
        let gate = await MainActor.run {
          loads += 1
          return loadGate
        }
        await gate?.wait()
        return await playable
      },
      saveRecording: { [self] id, _ in
        await MainActor.run {
          saved.append(id)
          return saveResult
        }
      },
      makePlayer: { [self] _ in
        let player = FakePlayer()
        players.append(player)
        return player
      },
      paste: { [self] in pasted.append($0) },
      fetchDiarizer: { [self] log, progressed, arrived in
        fetched.append(log)
        progress.append(progressed)
        arrivals.append(arrived)
      })
  }
}

@discardableResult
private func finishes(_ task: Task<Void, Never>?) async -> Bool {
  guard let task else { return true }
  let done = Latch()
  Task {
    await task.value
    done.open()
  }
  await done.wait()
  return done.isOpen
}

@MainActor
private final class Rig {
  let key: KeySource
  let power = PowerSpy()
  let quit = ManualSleeper()
  let ticks = ManualSleeper()
  let fanout = StreamFanout<DictationSignal>(bufferingPolicy: .unbounded)
  let passes = PassProbe()
  let hooks: SpyHooks?
  var spoken: [String] = []
  var holdsSystems = true
  private(set) weak var lastSystem: StubTrack?
  let root: URL
  let store: MeetingStore
  let log: DiagnosticLog
  private let temporary: URL
  private let systemFinishes: [StubTrack.Finish]
  private(set) var recoverFlags: [Bool] = []
  private(set) var mics: [StubTrack] = []
  private(set) var systems: [StubTrack] = []

  var mic: StubTrack { mics[0] }
  var system: StubTrack { systems[0] }

  lazy var meetings: Meetings = {
    let status = MeetingStatusModel(announce: { [weak self] in self?.spoken.append($0) })
    let make: Meetings.MakeDependencies = { [weak self] log, recover in
      self?.dependencies(log: log, recover: recover)
    }
    let sleep: @Sendable (Duration) async throws -> Void = { [quit] in
      try await quit.sleep(for: $0)
    }
    let parts = passes.parts(store: store)
    return Meetings(
      diagnosticLog: { [log] in log }, status: status, makeDependencies: make, sleep: sleep,
      transcription: parts, subtitles: hooks)
  }()

  init(key: KeySource = KeySource(), hooks: SpyHooks? = nil, systemFinish: StubTrack.Finish...) {
    let temporary = FileManager.default.temporaryDirectory
      .appendingPathComponent("vocula-meetings-\(UUID().uuidString)", isDirectory: true)
    self.key = key
    self.hooks = hooks
    self.temporary = temporary
    systemFinishes = systemFinish
    root = temporary.appendingPathComponent("Meetings", isDirectory: true)
    store = MeetingStore(directory: root)
    log = DiagnosticLog(fileURL: temporary.appendingPathComponent("diagnostics.json"))
    try? FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
  }

  deinit { try? FileManager.default.removeItem(at: temporary) }

  var meetingIDs: [UUID] {
    ((try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? [])
      .compactMap(UUID.init(uuidString:))
  }

  func headers() async -> [MeetingHeader] {
    var headers: [MeetingHeader] = []
    for id in meetingIDs {
      if let header = await store.header(of: id, cipher: PassthroughCipher()) {
        headers.append(header)
      }
    }
    return headers
  }

  func header() async -> MeetingHeader? {
    let headers = await headers()
    return headers.count == 1 ? headers[0] : nil
  }

  func record() async throws {
    await finishes(meetings.toggle())
    try #require(meetings.status.isRecording)
  }

  private func dependencies(log: DiagnosticLog?, recover: Bool) -> MeetingRecorder.Dependencies {
    recoverFlags.append(recover)
    let mic = StubTrack()
    let system = StubTrack(
      finish: mics.count < systemFinishes.count ? systemFinishes[mics.count] : .immediate)
    mics.append(mic)
    if holdsSystems { systems.append(system) }
    lastSystem = system
    let (key, power, ticks) = (key, power, ticks)
    return MeetingRecorder.Dependencies(
      store: store, cipher: { try key.cipher() }, makeMicrophone: { _ in mic },
      makeSystemAudio: { system }, holdPower: { power.hold(onWillSleep: $0) },
      watchDeviceList: { _ in nil }, now: { 1_000 }, sleep: { try await ticks.sleep(for: $0) },
      wallClock: { Date(timeIntervalSinceReferenceDate: 800_000_000) }, publish: { _ in },
      ended: {}, log: log, recover: recover)
  }
}

@MainActor
@Suite("A meeting exists from Record to its end and not a moment longer", .timeLimit(.minutes(1)))
struct MeetingsTests {
  @Test func nothingExistsUntilRecord() {
    let rig = Rig()
    rig.meetings.pipelineStarted(rig.fanout)
    rig.fanout.emit(.start(session: 1))
    rig.fanout.emit(.stop(session: 1, reason: .releasedHold))
    #expect(rig.recoverFlags.isEmpty)
    #expect(rig.fanout.subscriberCount == 0)
    #expect(!rig.meetings.holdsAMeeting)
    #expect(rig.passes.made == 0)
    #expect(rig.meetings.refreshing == nil)
  }

  @Test func everythingIsReleasedWhenTheMeetingEnds() async throws {
    let rig = Rig()
    rig.meetings.pipelineStarted(rig.fanout)
    try await rig.record()
    #expect(rig.fanout.subscriberCount == 1)
    #expect(rig.meetings.holdsAMeeting)
    await finishes(rig.meetings.toggle())
    #expect(!rig.meetings.holdsAMeeting)
    #expect(rig.fanout.subscriberCount == 0)
    #expect(rig.mic.stopCount == 1)
    #expect(rig.system.stopCount == 1)
    #expect(rig.mic.finishedReturned)
    #expect(rig.system.finishedReturned)
    #expect(rig.power.releases == 1)
  }

  @Test func aUserStopHidesTheItemAtOnce() async throws {
    let rig = Rig()
    try await rig.record()
    #expect(rig.meetings.status.statusItemShown)
    let stop = rig.meetings.toggle()
    #expect(!rig.meetings.status.statusItemShown)
    await finishes(stop)
  }

  @Test func aPressDuringAPendingStartIsIgnored() async throws {
    let rig = Rig(key: KeySource(gated: true))
    let start = try #require(rig.meetings.toggle())
    await rig.key.called.wait()
    #expect(rig.meetings.toggle() == nil)
    rig.key.open()
    await finishes(start)
    #expect(rig.meetingIDs.count == 1)
    #expect(rig.recoverFlags.count == 1)
    await finishes(rig.meetings.toggle())
  }

  @Test func aPipelineTearDownDoesNotTouchTheMeeting() async throws {
    let rig = Rig()
    rig.meetings.pipelineStarted(rig.fanout)
    try await rig.record()
    rig.fanout.finishAll()
    #expect(rig.fanout.subscriberCount == 0)
    #expect(rig.meetings.status.isRecording)
    #expect(rig.mic.stopCount == 0)
    #expect(rig.system.stopCount == 0)
    rig.meetings.pipelineStarted(rig.fanout)
    #expect(rig.fanout.subscriberCount == 1)
    rig.fanout.emit(.start(session: 2))
    rig.fanout.finishAll()
    await finishes(rig.meetings.toggle())
    #expect(await rig.header()?.endedBy == .stopped)
  }

  @Test func theRecorderStillReceivesEverySignal() async throws {
    let rig = Rig()
    rig.meetings.pipelineStarted(rig.fanout)
    try await rig.record()
    rig.fanout.emit(.start(session: 1))
    rig.fanout.emit(.stop(session: 1, reason: .releasedHold))
    rig.fanout.emit(.start(session: 2))
    rig.fanout.emit(.cancel(session: 2, reason: .escape))
    await finishes(rig.meetings.toggle())
    #expect(await rig.header()?.dictations.count == 2)
  }

  @Test func aStopRequestsAPass() async throws {
    let rig = Rig()
    try await rig.record()
    await finishes(rig.meetings.toggle())
    #expect(rig.passes.made == 1)
  }

  @Test func aStartedMeetingAsksForTheDiarizerOnce() async throws {
    let rig = Rig()
    try await rig.record()
    #expect(rig.passes.fetched.count == 1)
    #expect(rig.passes.fetched.first.flatMap { $0 } === rig.log)
    await finishes(rig.meetings.toggle())
    #expect(rig.passes.fetched.count == 1)
  }

  @Test func aSpeakerModelThatArrivesStartsAPass() async throws {
    let rig = Rig()
    try await rig.record()
    await finishes(rig.meetings.toggle())
    #expect(rig.passes.made == 1)
    let arrived = try #require(rig.passes.arrivals.first)
    await arrived()
    #expect(rig.passes.made == 2)
  }

  @Test func theSpeakerModelsDownloadKeepsTheItemAfterTheMeeting() async throws {
    let rig = Rig()
    try await rig.record()
    await finishes(rig.meetings.toggle())
    let progressed = try #require(rig.passes.progress.first)
    progressed(40)
    #expect(rig.meetings.status.speakerModel == 40)
    #expect(rig.meetings.status.statusItemShown)
    progressed(nil)
    #expect(rig.meetings.status.speakerModel == nil)
  }

  @Test func aStartThatNeverRecordsAsksForNothing() async {
    let rig = Rig(key: KeySource(failure: .failed(step: "key", code: -25308)))
    await finishes(rig.meetings.toggle())
    await finishes(rig.meetings.stopping)
    #expect(rig.passes.fetched.isEmpty)
  }

  @Test func everyPassGetsTheSameDiarizerState() async throws {
    let rig = Rig()
    try await rig.record()
    await finishes(rig.meetings.toggle())
    await rig.meetings.pass?.value
    try await rig.record()
    await finishes(rig.meetings.toggle())
    await rig.meetings.pass?.value
    #expect(rig.passes.states.count == 2)
    #expect(rig.passes.states.first === rig.passes.states.last)
  }

  @Test func quitRequestsNoPass() async throws {
    let rig = Rig()
    try await rig.record()
    await rig.meetings.stopForTermination()
    await finishes(rig.meetings.stopping)
    #expect(rig.passes.made == 0)
  }

  @Test func recordLeavesARunningPassAloneAndTheNextStopRunsAnotherAfterIt() async throws {
    let rig = Rig()
    rig.passes.blocking = true
    try await rig.record()
    await finishes(rig.meetings.toggle())
    let first = try #require(rig.meetings.pass)
    try await rig.record()
    #expect(!first.isCancelled)
    await finishes(rig.meetings.toggle())
    #expect(rig.passes.made == 1)
    rig.passes.cipherGate.open()
    await first.value
    await rig.meetings.pass?.value
    #expect(rig.passes.made == 2)
  }

  @Test func theListingRefreshesWhenRecordingStarts() async throws {
    let rig = Rig()
    let listing = MeetingListing(
      id: UUID(), startedAt: Date(timeIntervalSince1970: 0), duration: 60)
    rig.passes.outcome = .meetings([listing])
    try await rig.record()
    await rig.meetings.refreshing?.value
    #expect(rig.meetings.status.transcripts == [listing])
    rig.passes.outcome = .unreadable(step: "key", code: -25308)
    await finishes(rig.meetings.toggle())
    await rig.meetings.refreshing?.value
    #expect(rig.meetings.status.transcripts == [listing])
  }

  @Test func renameStoresTheRuledName() async {
    let rig = Rig()
    await rig.meetings.rename(UUID(), to: "  Sync\n").value
    #expect(rig.passes.editedHeaders.map(\.title) == ["Sync"])
    await rig.meetings.rename(UUID(), to: " ").value
    #expect(rig.passes.editedHeaders.last?.title == nil)
  }

  @Test func pinIsStored() async {
    let rig = Rig()
    await rig.meetings.setPinned(UUID(), true).value
    await rig.meetings.setPinned(UUID(), false).value
    #expect(rig.passes.editedHeaders.map(\.isPinned) == [true, false])
  }

  @Test func aFailedRenameShowsTheLineAndClearsOnTheNextSuccess() async {
    let rig = Rig()
    rig.passes.headerResult = .failed(step: "write", code: 28)
    await rig.meetings.rename(UUID(), to: "Sync").value
    #expect(rig.meetings.status.sectionFailure == .notSaved)
    #expect(rig.spoken.count == 1)
    rig.passes.headerResult = .done
    await rig.meetings.setPinned(UUID(), true).value
    #expect(rig.meetings.status.sectionFailure == nil)
  }

  @Test func aFailedRenameLogsItsStepButNeverTheName() async {
    let rig = Rig()
    rig.passes.headerResult = .failed(step: "write", code: 28)
    await rig.meetings.rename(UUID(), to: "Quarterly review").value
    let lines = rig.log.recent(10).filter { $0.kind == "meeting.storeFailed" }.map(\.detail)
    #expect(lines == ["action=rename step=write code=28"])
    #expect(rig.log.recent(10).allSatisfy { !$0.detail.contains("Quarterly") })
  }

  @Test func aRefusedRenameShowsNothingAndRelists() async {
    let rig = Rig()
    rig.passes.headerResult = .refused
    await rig.meetings.rename(UUID(), to: "Sync").value
    await rig.meetings.refreshing?.value
    #expect(rig.meetings.status.sectionFailure == nil)
    #expect(rig.spoken.isEmpty)
    #expect(rig.passes.listings == 1)
  }

  private func listed(_ rig: Rig) -> UUID {
    let id = UUID()
    rig.meetings.status.update(
      listing: .meetings([
        MeetingListing(id: id, startedAt: Date(timeIntervalSince1970: 0), duration: 60)
      ]))
    return id
  }

  @Test func deleteIsRefusedDuringAPass() async throws {
    let rig = Rig()
    rig.passes.blocking = true
    try await rig.record()
    await finishes(rig.meetings.toggle())
    let id = listed(rig)
    await rig.meetings.delete(id).value
    #expect(rig.passes.deletes == 0)
    rig.passes.cipherGate.open()
    await rig.meetings.pass?.value
  }

  @Test func aPassWaitsForADeleteInFlight() async throws {
    let rig = Rig()
    let gate = Latch()
    rig.passes.deleteGate = gate
    try await rig.record()
    let id = listed(rig)
    let deleting = rig.meetings.delete(id)
    for _ in 0..<50 where rig.passes.deletes == 0 { await Task.yield() }
    await finishes(rig.meetings.toggle())
    #expect(rig.passes.made == 0)
    gate.open()
    await deleting.value
    #expect(rig.passes.made == 1)
  }

  @Test func aRefusedDeleteShowsNothingAndRelists() async {
    let rig = Rig()
    rig.passes.deleteResult = .refused
    await rig.meetings.delete(listed(rig)).value
    await rig.meetings.refreshing?.value
    #expect(rig.passes.deletes == 1)
    #expect(rig.meetings.status.sectionFailure == nil)
    #expect(rig.spoken.isEmpty)
    #expect(rig.passes.listings == 1)
  }

  @Test func aPinnedMeetingIsNeverSentToTheStore() async {
    let rig = Rig()
    let id = UUID()
    rig.meetings.status.update(
      listing: .meetings([
        MeetingListing(
          id: id, startedAt: Date(timeIntervalSince1970: 0), duration: 60, isPinned: true)
      ]))
    await rig.meetings.delete(id).value
    #expect(rig.passes.deletes == 0)
  }

  private func named(_ rig: Rig, _ title: String?) -> UUID {
    let id = UUID()
    rig.meetings.status.update(
      listing: .meetings([
        MeetingListing(
          id: id, startedAt: Date(timeIntervalSince1970: 0), duration: 3, title: title)
      ]))
    rig.passes.transcript = MeetingTranscript(
      model: "m", utterances: [MeetingUtterance(start: 1, end: 2, speaker: .others, text: "hi")])
    return id
  }

  @Test func aNamedMeetingCopiesWithItsTitle() async {
    let rig = Rig()
    let id = named(rig, "Sync")
    await rig.meetings.copyTranscript(id, includeMe: true).value
    await rig.meetings.copyFromSection(id, includeMe: true).value
    #expect(rig.passes.pasted.count == 2)
    #expect(rig.passes.pasted.allSatisfy { $0.hasPrefix("---\ntitle: \"Sync\"\ndate: ") })
  }

  @Test func anUnnamedMeetingCopiesWithoutATitle() async {
    let rig = Rig()
    await rig.meetings.copyFromSection(named(rig, nil), includeMe: true).value
    #expect(rig.passes.pasted.first?.hasPrefix("---\ndate: ") == true)
  }

  @Test func exportDataIsTheCopyMarkdown() async {
    let rig = Rig()
    let id = named(rig, "Sync")
    await rig.meetings.copyFromSection(id, includeMe: false).value
    let data = await rig.meetings.exportData(id, includeMe: false)
    #expect(data.map { String(decoding: $0, as: UTF8.self) } == rig.passes.pasted.first)
  }

  @Test func anExportThatCannotBeWrittenShowsTheLine() async {
    let rig = Rig()
    rig.passes.writeResult = .failed(step: "write", code: 13)
    await rig.meetings.write(Data("x".utf8), to: URL(fileURLWithPath: "/tmp/x.md")).value
    #expect(rig.meetings.status.sectionFailure == .exportNotWritten)
    #expect(
      rig.log.recent(10).filter { $0.kind == "meeting.storeFailed" }.map(\.detail)
        == ["action=export step=write code=13"])
  }

  @Test func aTranscriptThatWillNotOpenShowsTheLine() async {
    let rig = Rig()
    let id = named(rig, nil)
    rig.passes.transcript = nil
    #expect(await rig.meetings.open(id) == nil)
    #expect(rig.meetings.status.sectionFailure == .transcriptUnreadable)
    #expect(
      rig.log.recent(10).filter { $0.kind == "meeting.storeFailed" }.map(\.detail)
        == ["action=open step=read code=5"])
  }

  @Test func theMenuCopyStillLogsTranscribeFailed() async {
    let rig = Rig()
    let id = named(rig, nil)
    rig.passes.transcript = nil
    await rig.meetings.copyTranscript(id, includeMe: true).value
    #expect(rig.meetings.status.copyFailed)
    #expect(rig.meetings.status.sectionFailure == nil)
    #expect(
      rig.log.recent(10).filter { $0.kind == "meeting.transcribeFailed" }.map(\.detail)
        == ["step=read code=5"])
  }

  @Test func theSectionAppearingLists() async {
    let rig = Rig()
    let listing = MeetingListing(
      id: UUID(), startedAt: Date(timeIntervalSince1970: 0), duration: 60)
    rig.passes.outcome = .meetings([listing])
    rig.meetings.sectionAppeared()
    await rig.meetings.refreshing?.value
    #expect(rig.passes.listings == 1)
    #expect(rig.meetings.status.meetings == [listing])
    #expect(rig.meetings.status.sectionContent == .list)
  }

  @Test func listingsNeverOverlapAndRunOnceMore() async {
    let rig = Rig()
    let gate = Latch()
    rig.passes.listingGate = gate
    rig.meetings.sectionAppeared()
    for _ in 0..<50 where rig.passes.listings == 0 { await Task.yield() }
    rig.meetings.sectionAppeared()
    rig.meetings.sectionAppeared()
    #expect(rig.passes.listings == 1)
    rig.passes.listingGate = nil
    gate.open()
    await rig.meetings.refreshing?.value
    #expect(rig.passes.listings == 2)
  }

  @Test func noKeyWithAnEmptyFolderIsEmptyAndUnlogged() async {
    let rig = Rig()
    rig.passes.outcome = .noKey(holdsMeetings: false)
    rig.meetings.sectionAppeared()
    await rig.meetings.refreshing?.value
    #expect(rig.meetings.status.sectionContent == .empty)
    #expect(rig.log.recent(10).allSatisfy { !$0.kind.hasPrefix("meeting.") })
  }

  @Test func noKeyWithMeetingsIsLoggedOnce() async {
    let rig = Rig()
    rig.passes.outcome = .noKey(holdsMeetings: true)
    for _ in 0..<2 {
      rig.meetings.sectionAppeared()
      await rig.meetings.refreshing?.value
    }
    #expect(rig.meetings.status.sectionContent == .lineAlone)
    #expect(
      rig.log.recent(10).filter { $0.kind == "meeting.transcribeFailed" }.map(\.detail)
        == ["step=key code=-25300"])
  }

  @Test func anUnreadableListingLogsOnChangeOnly() async {
    let rig = Rig()
    rig.passes.outcome = .unreadable(step: "key", code: -25308)
    for _ in 0..<2 {
      rig.meetings.sectionAppeared()
      await rig.meetings.refreshing?.value
    }
    #expect(
      rig.log.recent(10).filter { $0.kind == "meeting.transcribeFailed" }.map(\.detail)
        == ["step=key code=-25308"])
    rig.passes.outcome = .meetings([])
    rig.meetings.sectionAppeared()
    await rig.meetings.refreshing?.value
    rig.passes.outcome = .unreadable(step: "key", code: -25308)
    rig.meetings.sectionAppeared()
    await rig.meetings.refreshing?.value
    #expect(rig.log.recent(10).filter { $0.kind == "meeting.transcribeFailed" }.count == 2)
  }

  @Test func aStopFinishingLists() async throws {
    let rig = Rig()
    rig.passes.blocking = true
    try await rig.record()
    await rig.meetings.refreshing?.value
    let before = rig.passes.listings
    await finishes(rig.meetings.toggle())
    await rig.meetings.refreshing?.value
    #expect(rig.passes.listings == before + 1)
    rig.passes.cipherGate.open()
    await rig.meetings.pass?.value
  }

  @Test func busyCoversOverlappingStops() async throws {
    let rig = Rig(systemFinish: .gated, .gated)
    try await rig.record()
    #expect(rig.meetings.status.busy)
    rig.meetings.toggle()
    await rig.systems[0].finishCalled.wait()
    try await rig.record()
    let second = rig.meetings.toggle()
    await rig.systems[1].finishCalled.wait()
    rig.systems[0].openFinish()
    for _ in 0..<200 where rig.passes.made == 0 { await Task.yield() }
    #expect(rig.meetings.status.busy)
    rig.systems[1].openFinish()
    await finishes(second)
    #expect(!rig.meetings.status.busy)
  }

  @Test func passRunningIsMirrored() async throws {
    let rig = Rig()
    rig.passes.blocking = true
    try await rig.record()
    await finishes(rig.meetings.toggle())
    #expect(rig.meetings.status.passRunning)
    rig.passes.cipherGate.open()
    await rig.meetings.pass?.value
    #expect(!rig.meetings.status.passRunning)
  }

  @Test func copyPutsMarkdownOnThePasteboard() async {
    let rig = Rig()
    let id = UUID()
    rig.meetings.status.transcriptUnreadable()
    rig.meetings.status.update(
      listing: .meetings([
        MeetingListing(id: id, startedAt: Date(timeIntervalSince1970: 0), duration: 3)
      ]))
    rig.passes.transcript = MeetingTranscript(
      model: "largeV3Turbo",
      utterances: [
        MeetingUtterance(start: 1, end: 2, speaker: .me, text: "hello")
      ])
    await rig.meetings.copyTranscript(id, includeMe: true).value
    let me = String(localized: MenuCopy.meetingSpeakerMe)
    #expect(rig.passes.pasted.count == 1)
    #expect(rig.passes.pasted.first?.hasPrefix("---\ndate: 1970-01-01T00:00:00Z\n") == true)
    #expect(rig.passes.pasted.first?.contains("**\(me)** [00:00:01]: hello") == true)
    #expect(!rig.meetings.status.copyFailed)
    #expect(!rig.meetings.status.statusItemShown)
  }

  @Test func aCopyCanLeaveMyLinesOut() async {
    let rig = Rig()
    let id = UUID()
    rig.meetings.status.update(
      listing: .meetings([
        MeetingListing(id: id, startedAt: Date(timeIntervalSince1970: 0), duration: 9)
      ]))
    rig.passes.transcript = MeetingTranscript(
      model: "largeV3Turbo",
      utterances: [
        MeetingUtterance(start: 1, end: 2, speaker: .me, text: "mine"),
        MeetingUtterance(start: 3, end: 4, speaker: .others, text: "theirs"),
      ])
    await rig.meetings.copyTranscript(id, includeMe: false).value
    #expect(rig.passes.pasted.first?.contains("theirs") == true)
    #expect(rig.passes.pasted.first?.contains("mine") == false)
  }

  @Test func anUnreadableCopyIsShown() async {
    let rig = Rig()
    let id = UUID()
    rig.meetings.status.update(
      listing: .meetings([
        MeetingListing(id: id, startedAt: Date(timeIntervalSince1970: 0), duration: 3)
      ]))
    await rig.meetings.copyTranscript(id, includeMe: true).value
    #expect(rig.passes.pasted.isEmpty)
    #expect(rig.meetings.status.copyFailed)
    #expect(rig.meetings.status.statusItemShown)
  }

  @Test func recordClearsAFinishedPass() async throws {
    let rig = Rig()
    rig.meetings.status.update(transcription: .finished(transcribed: 1, failed: 0))
    try await rig.record()
    #expect(rig.meetings.status.transcription == nil)
    await finishes(rig.meetings.toggle())
  }

  @Test func theRecoveryFlagReachesTheDependencies() async throws {
    let rig = Rig()
    try await rig.record()
    await finishes(rig.meetings.toggle())
    try await rig.record()
    #expect(rig.recoverFlags == [true, false])
    await finishes(rig.meetings.toggle())
  }

  @Test func aMeetingThatFailedToStartLeavesItsNotice() async {
    let rig = Rig(key: KeySource(failure: .failed(step: "key", code: -25308)))
    await finishes(rig.meetings.toggle())
    #expect(rig.meetings.status.notice == .cannotStart)
    #expect(rig.meetings.status.statusItemShown)
    await finishes(rig.meetings.stopping)
    #expect(!rig.meetings.holdsAMeeting)
    #expect(rig.meetings.status.statusItemShown)
    #expect(rig.passes.made == 0)
  }

  @Test func aRefusedStartDoesNotSuppressTheNextMeetingsPass() async throws {
    let rig = Rig(key: KeySource(failure: .failed(step: "key", code: -25308)))
    await finishes(rig.meetings.toggle())
    await finishes(rig.meetings.stopping)
    #expect(rig.passes.made == 0)
    rig.key.failure = nil
    try await rig.record()
    await finishes(rig.meetings.toggle())
    #expect(rig.passes.made == 1)
  }

  @Test func aStatusTrailingTheFinalOneIsDropped() async throws {
    let rig = Rig()
    try await rig.record()
    let trailing = MeetingStatus(isRecording: true, startedAt: rig.meetings.status.startedAt)
    rig.meetings.apply(MeetingStatus(notice: .autoStopped), of: 1)
    rig.meetings.apply(trailing, of: 1)
    #expect(!rig.meetings.status.isRecording)
    #expect(rig.meetings.status.notice == .autoStopped)
    await finishes(rig.meetings.toggle())
  }

  @Test func aStatusOfAnEarlierMeetingChangesNothing() async throws {
    let rig = Rig()
    try await rig.record()
    await finishes(rig.meetings.toggle())
    try await rig.record()
    let startedAt = rig.meetings.status.startedAt
    rig.meetings.apply(MeetingStatus(notice: .autoStopped), of: 1)
    rig.meetings.apply(
      MeetingStatus(
        isRecording: true, startedAt: Date(timeIntervalSince1970: 1), warnings: [.noSystemAudio]),
      of: 1)
    #expect(rig.meetings.status.isRecording)
    #expect(rig.meetings.status.notice == nil)
    #expect(rig.meetings.status.warnings.isEmpty)
    #expect(rig.meetings.status.startedAt == startedAt)
    await finishes(rig.meetings.toggle())
    #expect(!rig.meetings.status.isRecording)
    #expect(rig.mics[1].stopCount == 1)
  }

  @Test func aStartWithNoDependenciesLeavesTheSwitchIdle() {
    let calls = MeetingCallCounter()
    let meetings = Meetings(
      diagnosticLog: { nil }, status: MeetingStatusModel(announce: { _ in }),
      makeDependencies: { _, _ in
        calls.increment()
        return nil
      })
    #expect(meetings.toggle() == nil)
    #expect(meetings.toggle() == nil)
    #expect(calls.value == 2)
    #expect(!meetings.holdsAMeeting)
  }

  private func recorded(_ rig: Rig, count: Int = 1, audio: Bool = true) -> [UUID] {
    let ids = (0..<count).map { _ in UUID() }
    let listed = MeetingListingOutcome.meetings(
      ids.map {
        MeetingListing(
          id: $0, startedAt: Date(timeIntervalSince1970: 0), duration: 60, hasAudio: audio)
      })
    rig.passes.outcome = listed
    rig.meetings.status.update(listing: listed)
    return ids
  }

  @Test func playStartsThePlayerOfAMeetingWithAudio() async {
    let rig = Rig()
    let id = recorded(rig)[0]
    await rig.meetings.play(id).value
    #expect(rig.meetings.playback.meeting == id)
    #expect(rig.meetings.playback.phase == .playing)
    #expect(rig.passes.players.count == 1)
    #expect(rig.passes.players.first?.isPlaying == true)
  }

  @Test func aMeetingWithoutAudioIsNeverLoaded() async {
    let rig = Rig()
    await rig.meetings.play(recorded(rig, audio: false)[0]).value
    #expect(rig.passes.loads == 0)
    #expect(rig.meetings.playback.meeting == nil)
  }

  @Test func oneMeetingPlaysAtATime() async {
    let rig = Rig()
    let ids = recorded(rig, count: 2)
    await rig.meetings.play(ids[0]).value
    await rig.meetings.play(ids[1]).value
    #expect(rig.passes.players.map(\.stops) == [1, 0])
    #expect(rig.meetings.playback.meeting == ids[1])
  }

  @Test func deletingThePlayingMeetingStopsItAndAnotherDeleteDoesNot() async {
    let rig = Rig()
    let ids = recorded(rig, count: 2)
    await rig.meetings.play(ids[0]).value
    await rig.meetings.delete(ids[1]).value
    #expect(rig.meetings.playback.meeting == ids[0])
    await rig.meetings.delete(ids[0]).value
    #expect(rig.meetings.playback.meeting == nil)
    #expect(rig.passes.players.first?.stops == 1)
  }

  @Test func recordingStopsPlaybackAndRefusesItUntilTheMeetingEnds() async throws {
    let rig = Rig()
    let id = recorded(rig)[0]
    await rig.meetings.play(id).value
    try await rig.record()
    #expect(rig.meetings.playback.meeting == nil)
    #expect(rig.passes.players.first?.isPlaying == false)
    await rig.meetings.play(id).value
    #expect(rig.passes.loads == 1)
    await finishes(rig.meetings.toggle())
  }

  @Test func aRecordingStartedWhileLoadingNeverPlays() async throws {
    let rig = Rig()
    let gate = Latch()
    rig.passes.loadGate = gate
    let id = recorded(rig)[0]
    let playing = rig.meetings.play(id)
    for _ in 0..<50 where rig.passes.loads == 0 { await Task.yield() }
    try await rig.record()
    gate.open()
    await playing.value
    #expect(rig.passes.players.isEmpty)
    #expect(rig.meetings.playback.meeting == nil)
    await finishes(rig.meetings.toggle())
  }

  @Test func aRecordingThatWillNotOpenShowsTheLineAndLogsTheStep() async {
    let rig = Rig()
    rig.passes.playable = .failed(step: "open", code: 0)
    await rig.meetings.play(recorded(rig)[0]).value
    #expect(rig.meetings.status.sectionFailure == .recordingUnreadable)
    #expect(rig.meetings.playback.meeting == nil)
    #expect(
      rig.log.recent(10).filter { $0.kind == "meeting.storeFailed" }.map(\.detail)
        == ["action=play step=open code=0"])
  }

  @Test func aSaveThatFailsShowsTheLineForWhatFailed() async {
    let rig = Rig()
    let id = recorded(rig)[0]
    rig.passes.saveResult = .failed(step: "write", code: 13)
    await rig.meetings.saveRecording(id, to: URL(fileURLWithPath: "/tmp/x.m4a")).value
    #expect(rig.meetings.status.sectionFailure == .exportNotWritten)
    rig.passes.saveResult = .failed(step: "read", code: 2)
    await rig.meetings.saveRecording(id, to: URL(fileURLWithPath: "/tmp/x.m4a")).value
    #expect(rig.meetings.status.sectionFailure == .recordingUnreadable)
    #expect(
      rig.log.recent(10).filter { $0.kind == "meeting.storeFailed" }.map(\.detail).reversed()
        == ["action=saveRecording step=write code=13", "action=saveRecording step=read code=2"])
    #expect(rig.passes.saved == [id, id])
  }

  @Test func theSavingLineShowsOnlyWhileASaveRuns() async {
    let rig = Rig()
    let saving = rig.meetings.saveRecording(recorded(rig)[0], to: URL(fileURLWithPath: "/tmp/x"))
    #expect(rig.meetings.status.savingRecording)
    await saving.value
    #expect(!rig.meetings.status.savingRecording)
  }

  @Test func pauseResumeAndSeekReachThePlayer() async {
    let player = FakePlayer()
    let playback = MeetingPlayback(load: { _ in .wav(Data()) }, makePlayer: { _ in player })
    #expect(await playback.play(UUID()) == .started)
    playback.pauseOrResume()
    #expect(playback.phase == .paused)
    #expect(!player.isPlaying)
    playback.seek(to: 90)
    #expect(player.currentTime == 60)
    #expect(playback.position == 60)
    playback.seek(to: 12)
    playback.pauseOrResume()
    #expect(playback.phase == .playing)
    #expect(player.isPlaying)
    #expect(player.currentTime == 12)
    playback.stop()
  }

  @Test func theEndOfTheRecordingClosesThePlayer() async {
    let player = FakePlayer()
    let ticks = ManualSleeper()
    let playback = MeetingPlayback(
      load: { _ in .wav(Data()) }, makePlayer: { _ in player },
      tick: { try await ticks.sleep(for: $0) })
    #expect(await playback.play(UUID()) == .started)
    await ticks.untilSleeping()
    player.currentTime = 7
    ticks.fire()
    await ticks.untilSleeping()
    #expect(playback.position == 7)
    player.isPlaying = false
    ticks.fire()
    for _ in 0..<200 where playback.meeting != nil { await Task.yield() }
    #expect(playback.meeting == nil)
  }

  @Test func aPlayerThatWillNotStartIsAFailure() async {
    let playback = MeetingPlayback(load: { _ in .wav(Data()) }, makePlayer: { _ in nil })
    #expect(await playback.play(UUID()) == .failed(step: "player", code: 0))
    #expect(playback.meeting == nil)
  }

  @Test func theKitsWAVOpensInTheSystemPlayer() throws {
    let player = try AVAudioPlayer(
      data: MeetingRecording.wav(Array(repeating: 0, count: MeetingRecording.sampleRate)),
      fileTypeHint: AVFileType.wav.rawValue)
    #expect(abs(player.duration - 1) < 0.01)
  }

  @Test func aSavedRecordingIsLosslessStereoWithTheMicrophoneOnTheLeft() throws {
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("vocula-recording-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let url = directory.appendingPathComponent("meeting.m4a")
    let frames = 1_000_000
    let mic = (0..<frames).map { Int16(truncatingIfNeeded: $0 &* 7) }
    let system = (0..<25_000).map { Int16(truncatingIfNeeded: -$0 &* 3) }
    try MeetingAudioFile.writeLossless(mic: mic, system: system, to: url)
    let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatInt16, interleaved: false)
    #expect(file.fileFormat.streamDescription.pointee.mFormatID == kAudioFormatAppleLossless)
    #expect(file.fileFormat.sampleRate == 16_000)
    #expect(file.fileFormat.channelCount == 2)
    #expect(file.length == AVAudioFramePosition(frames))
    let buffer = try #require(
      AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(frames)))
    try file.read(into: buffer)
    let channels = try #require(buffer.int16ChannelData)
    #expect(Array(UnsafeBufferPointer(start: channels[0], count: frames)) == mic)
    #expect(
      Array(UnsafeBufferPointer(start: channels[1], count: frames))
        == system + Array(repeating: 0, count: frames - system.count))
  }

  @Test func aSecondCopyListsNoTranscripts() async {
    #expect(await MeetingTranscriptionParts.liveListing(log: nil) == .meetings([]))
    #expect(await MeetingTranscriptionParts.liveRead(UUID()) == .unavailable)
    #expect(
      await MeetingTranscriptionParts.liveUpdateHeader(UUID(), busy: false) { _ in } == .refused)
    #expect(await MeetingTranscriptionParts.liveDelete(UUID(), busy: false) == .refused)
    #expect(await MeetingTranscriptionParts.livePlayable(UUID()) == .failed(step: "read", code: 0))
    #expect(
      await MeetingTranscriptionParts.liveSaveRecording(UUID(), to: URL(fileURLWithPath: "/"))
        == .refused)
  }

  @Test func aSecondCopyCreatesNoStore() {
    #expect(Meetings.makeStore() == nil)
    #expect(
      MeetingTranscriptionParts.liveTranscriber(
        log: nil, state: MeetingDiarizerState(), publish: { _ in }) == nil)
    #expect(Meetings.live(log: nil, recover: true) == nil)
  }

  @Test func quitWithNoMeetingReturnsAtOnce() async throws {
    let rig = Rig()
    #expect(await finishes(Task { await rig.meetings.stopForTermination() }))
    #expect(rig.quit.calls == 0)
    try await rig.record()
    await finishes(rig.meetings.toggle())
    await finishes(rig.meetings.stopping)
    #expect(await finishes(Task { await rig.meetings.stopForTermination() }))
  }

  @Test func quitAwaitsAQuickTeardown() async throws {
    let rig = Rig(systemFinish: .gated)
    try await rig.record()
    let returned = Latch()
    let quit = Task {
      await rig.meetings.stopForTermination()
      returned.open()
    }
    await rig.system.finishCalled.wait()
    await rig.quit.untilSleeping()
    #expect(!returned.isOpen)
    rig.system.openFinish()
    #expect(await finishes(quit))
    #expect(await rig.header()?.endedBy == .quit)
  }

  @Test func quitAbandonsAHungTeardownAtTheBound() async throws {
    let rig = Rig(systemFinish: .never)
    try await rig.record()
    let quit = Task { await rig.meetings.stopForTermination() }
    await rig.system.finishCalled.wait()
    await rig.quit.untilSleeping()
    rig.quit.fire()
    #expect(await finishes(quit))
    let header = await rig.header()
    #expect(header?.state == .recorded)
    #expect(header?.endedBy == .quit)
  }

  @Test func quitAwaitsAUserStartedStop() async throws {
    let rig = Rig(systemFinish: .gated)
    try await rig.record()
    let stop = rig.meetings.toggle()
    let returned = Latch()
    let quit = Task {
      await rig.meetings.stopForTermination()
      returned.open()
    }
    await rig.system.finishCalled.wait()
    await rig.quit.untilSleeping()
    #expect(!returned.isOpen)
    rig.system.openFinish()
    #expect(await finishes(quit))
    #expect(await rig.header()?.endedBy == .stopped)
    #expect(await finishes(stop))
  }

  @Test func aHungTeardownDoesNotHoldUpTheNextMeetingsStop() async throws {
    let rig = Rig(systemFinish: .never)
    try await rig.record()
    rig.meetings.toggle()
    await rig.systems[0].finishCalled.wait()
    try await rig.record()
    rig.meetings.toggle()
    await rig.systems[1].finishCalled.wait()
    #expect(rig.mics[1].stopCount == 1)
    let headers = await rig.headers()
    #expect(headers.map(\.state) == [.recorded, .recorded])
    #expect(headers.map(\.endedBy) == [.stopped, .stopped])
  }

  @Test func aHungTeardownDoesNotHoldUpTheNextMeetingsQuit() async throws {
    let rig = Rig(systemFinish: .never)
    try await rig.record()
    rig.meetings.toggle()
    await rig.systems[0].finishCalled.wait()
    try await rig.record()
    let quit = Task { await rig.meetings.stopForTermination() }
    await rig.systems[1].finishCalled.wait()
    await rig.quit.untilSleeping()
    rig.quit.fire()
    #expect(await finishes(quit))
    let headers = await rig.headers()
    #expect(headers.map(\.state) == [.recorded, .recorded])
    #expect(Set(headers.compactMap(\.endedBy)) == [.stopped, .quit])
  }
}

@MainActor
private final class SpyHooks: SubtitleMeetingHooks {
  var events: [SubtitleLifecycle.Event] = []
  var warnings: [[MeetingWarning]] = []
  var handed: [StreamFanout<DictationSignal>] = []
  var onEvent: (SubtitleLifecycle.Event) -> Void = { _ in }
  private var drain: (@Sendable () -> [MeetingRun])?
  private var drainMine: (@Sendable () -> [MeetingRun])?

  func recordingEdge(_ event: SubtitleLifecycle.Event) {
    events.append(event)
    onEvent(event)
  }

  func warningsChanged(_ warnings: [MeetingWarning]) { self.warnings.append(warnings) }

  func pipelineStarted(_ signals: StreamFanout<DictationSignal>) { handed.append(signals) }

  func listenerReady(
    call: @escaping @Sendable () -> [MeetingRun], mine: @escaping @Sendable () -> [MeetingRun]
  ) {
    drain = call
    drainMine = mine
  }

  func drained() -> [MeetingRun]? { drain?() }

  func drainedMine() -> [MeetingRun]? { drainMine?() }
}

@MainActor
@Suite("Meetings tell subtitles what happened and change nothing else", .timeLimit(.minutes(1)))
struct MeetingSubtitleHookTests {
  @Test func aRecordingWithInertSubtitlesBehavesAsBefore() async throws {
    let rig = Rig()
    rig.meetings.pipelineStarted(rig.fanout)
    try await rig.record()
    #expect(rig.fanout.subscriberCount == 1)
    await finishes(rig.meetings.toggle())
    #expect(rig.fanout.subscriberCount == 0)
  }

  @Test func aStartForwardsRecordingStarted() async throws {
    let hooks = SpyHooks()
    let rig = Rig(hooks: hooks)
    try await rig.record()
    #expect(hooks.events == [.recordingStarted])
    await finishes(rig.meetings.toggle())
  }

  @Test func toggleStopForwardsRecordingEnded() async throws {
    let hooks = SpyHooks()
    let rig = Rig(hooks: hooks)
    try await rig.record()
    let stop = rig.meetings.toggle()
    #expect(hooks.events == [.recordingStarted, .recordingEnded])
    await finishes(stop)
    #expect(hooks.events == [.recordingStarted, .recordingEnded])
  }

  @Test func theRecordersFinalPublishForwardsRecordingEnded() async throws {
    let hooks = SpyHooks()
    let rig = Rig(hooks: hooks)
    try await rig.record()
    rig.meetings.apply(MeetingStatus(notice: .autoStopped), of: 1)
    #expect(hooks.events == [.recordingStarted, .recordingEnded])
    await finishes(rig.meetings.toggle())
    #expect(hooks.events == [.recordingStarted, .recordingEnded])
  }

  @Test func sleepForwardsRecordingEnded() async throws {
    let hooks = SpyHooks()
    let rig = Rig(hooks: hooks)
    try await rig.record()
    await rig.power.sleep()
    #expect(hooks.events == [.recordingStarted, .recordingEnded])
    await finishes(rig.meetings.stopping)
  }

  @Test func quitForwardsRecordingEnded() async throws {
    let hooks = SpyHooks()
    let rig = Rig(hooks: hooks)
    try await rig.record()
    await rig.meetings.stopForTermination()
    #expect(hooks.events == [.recordingStarted, .recordingEnded])
  }

  @Test func aRefusedStartForwardsNothing() async {
    let hooks = SpyHooks()
    let rig = Rig(key: KeySource(failure: .failed(step: "key", code: -25308)), hooks: hooks)
    await finishes(rig.meetings.toggle())
    await finishes(rig.meetings.stopping)
    #expect(hooks.events.isEmpty)
    #expect(hooks.warnings.isEmpty)
    #expect(hooks.drained() == [])
  }

  @Test func warningsAreForwarded() async throws {
    let hooks = SpyHooks()
    let rig = Rig(hooks: hooks)
    try await rig.record()
    rig.meetings.apply(
      MeetingStatus(
        isRecording: true, startedAt: rig.meetings.status.startedAt, warnings: [.noSystemAudio]),
      of: 1)
    #expect(hooks.warnings == [[.noSystemAudio]])
    await finishes(rig.meetings.toggle())
    #expect(hooks.warnings == [[.noSystemAudio], []])
  }

  @Test func pipelineStartedHandsOverTheSignals() {
    let hooks = SpyHooks()
    let rig = Rig(hooks: hooks)
    rig.meetings.pipelineStarted(rig.fanout)
    #expect(hooks.handed.count == 1)
    #expect(hooks.handed.first === rig.fanout)
    #expect(rig.fanout.subscriberCount == 0)
  }

  @Test func theListenerIsReadFromTheRecordersTap() async throws {
    let hooks = SpyHooks()
    let rig = Rig(hooks: hooks)
    try await rig.record()
    #expect(hooks.drained() == StubTrack.heard)
    #expect(rig.system.listenerDrains == 1)
    #expect(rig.mic.listenerDrains == 0)
    await finishes(rig.meetings.toggle())
  }

  @Test func myListenerIsReadFromTheMicrophone() async throws {
    let hooks = SpyHooks()
    let rig = Rig(hooks: hooks)
    try await rig.record()
    #expect(hooks.drainedMine() == StubTrack.heard)
    #expect(rig.mic.listenerDrains == 1)
    #expect(rig.system.listenerDrains == 0)
    await finishes(rig.meetings.toggle())
    #expect(hooks.drainedMine() == [])
  }

  @Test func aReopenedMicrophoneReplacesTheOldOne() {
    let box = SubtitleListenerBox()
    let (first, second) = (StubTrack(), StubTrack())
    box.begin(meeting: 1)
    box.set(first, for: 1, mine: true)
    box.set(second, for: 1, mine: true)
    box.set(StubTrack(), for: 2, mine: true)
    #expect(box.drain(mine: true) == StubTrack.heard)
    #expect(first.listenerDrains == 0)
    #expect(second.listenerDrains == 1)
    #expect(box.drain(mine: false) == [])
  }

  @Test func aDrainBeforeTheTapExistsIsEmpty() async {
    let hooks = SpyHooks()
    let rig = Rig(key: KeySource(gated: true), hooks: hooks)
    _ = rig.meetings
    #expect(hooks.drained() == [])
    let start = rig.meetings.toggle()
    await rig.key.called.wait()
    #expect(hooks.drained() == [])
    rig.key.open()
    await finishes(start)
    await finishes(rig.meetings.toggle())
  }

  @Test func aStopBetweenThePublishAndTheTapLeavesTheBoxEmpty() async {
    let hooks = SpyHooks()
    let rig = Rig(hooks: hooks)
    hooks.onEvent = { [weak rig] in
      if $0 == .recordingStarted { rig?.meetings.toggle() }
    }
    await finishes(rig.meetings.toggle())
    await finishes(rig.meetings.stopping)
    #expect(hooks.drained() == [])
    #expect(rig.system.listenerDrains == 0)
  }

  @Test func theTapIsReleasedAfterTheMeeting() async throws {
    let hooks = SpyHooks()
    let rig = Rig(hooks: hooks)
    rig.holdsSystems = false
    try await rig.record()
    #expect(rig.lastSystem != nil)
    await finishes(rig.meetings.toggle())
    #expect(hooks.drained() == [])
    #expect(rig.lastSystem == nil)
  }
}
