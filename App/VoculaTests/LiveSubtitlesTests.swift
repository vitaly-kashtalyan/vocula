import AppKit
import Combine
import Foundation
import Observation
import SwiftUI
import Synchronization
import Testing

@testable import Vocula
@testable import VoculaKit

private let enabledKey = "meeting.subtitles.enabled"
private let sourceKey = "meeting.subtitles.source"
private let targetKey = "meeting.subtitles.target"
private let mineKey = "meeting.subtitles.mine"
private let speakersKey = "meeting.subtitles.speakers"

private func sound(_ seconds: Double, level: Int16 = 3_000) -> MeetingRun {
  MeetingRun(start: 0, samples: Array(repeating: level, count: Int((seconds * 16_000).rounded())))
}

@MainActor
private func until(_ condition: () -> Bool) async {
  while !condition(), !Task.isCancelled { await Task.yield() }
}

private final class Probe: @unchecked Sendable {
  struct State {
    var now: UInt64 = 1_000
    var instant = ContinuousClock.now
    var opened = 0
    var closed = 0
    var pauses = 0
    var resumes = 0
    var callbacks = 0
    var failsToOpen = false
    var queued: [[MeetingRun]] = []
    var queuedMine: [[MeetingRun]] = []
    var drains = 0
    var words: [[TimedText]] = []
    var passes = 0
    var loads = 0
    var alive = 0
    var mostAlive = 0
    var holdsLoads = false
    var heldLoads: [CheckedContinuation<Void, Never>] = []
    var holdsOpen = false
    var heldOpens: [CheckedContinuation<Void, Never>] = []
    var identifierReads = 0
    var emptyIdentifierReads = 0
    var statuses: [String: SubtitleAvailability] = [:]
    weak var recognizer: FakeRecognizer?
  }

  private let lock = NSLock()
  private var state = State()

  func with<T>(_ body: (inout State) throws -> T) rethrows -> T {
    try lock.withLock { try body(&state) }
  }

  func say(_ text: String) {
    with {
      $0.queued.append([sound(1), sound(0.5, level: 0)])
      $0.words.append([TimedText(start: 0.5, end: 0.9, text: text)])
    }
  }

  func drain() -> [MeetingRun] {
    with {
      $0.drains += 1
      return $0.queued.isEmpty ? [] : $0.queued.removeFirst()
    }
  }

  func sayMine(_ text: String) {
    with {
      $0.queuedMine.append([sound(1), sound(0.5, level: 0)])
      $0.words.append([TimedText(start: 0.5, end: 0.9, text: text)])
    }
  }

  func drainMine() -> [MeetingRun] {
    let runs = with { $0.queuedMine.isEmpty ? [] : $0.queuedMine.removeFirst() }
    return runs.map { MeetingRun(start: $0.start + Self.mineApart, samples: $0.samples) }
  }

  private static let mineApart: UInt64 = 3_600_000_000_000

  func load() async -> any MeetingRecognizing {
    await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
      let held = with {
        if $0.holdsLoads { $0.heldLoads.append(continuation) }
        return $0.holdsLoads
      }
      if !held { continuation.resume() }
    }
    let recognizer = FakeRecognizer(self)
    with {
      $0.loads += 1
      $0.alive += 1
      $0.mostAlive = max($0.mostAlive, $0.alive)
      $0.recognizer = recognizer
    }
    return recognizer
  }

  func identifiers() -> [String] {
    with {
      $0.identifierReads += 1
      guard $0.emptyIdentifierReads == 0 else {
        $0.emptyIdentifierReads -= 1
        return []
      }
      return ["de", "en", "ru"]
    }
  }

  func status(_ source: SubtitleLanguage, _ target: SubtitleLanguage) -> SubtitleAvailability {
    with { $0.statuses["\(source.code)>\(target.code)"] ?? .installed }
  }

  func open() async {
    await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
      let held = with {
        $0.opened += 1
        if $0.holdsOpen { $0.heldOpens.append(continuation) }
        return $0.holdsOpen
      }
      if !held { continuation.resume() }
    }
  }

  func answerThePrompt() {
    let held = with {
      $0.holdsOpen = false
      defer { $0.heldOpens = [] }
      return $0.heldOpens
    }
    held.forEach { $0.resume() }
  }

  func releaseLoads() {
    let held = with {
      $0.holdsLoads = false
      defer { $0.heldLoads = [] }
      return $0.heldLoads
    }
    held.forEach { $0.resume() }
  }
}

private final class ProbeTap: PausableTrackSource {
  private let probe: Probe

  init(_ probe: Probe) { self.probe = probe }

  var callbacks: Int {
    probe.with {
      $0.callbacks += 1
      return $0.callbacks
    }
  }

  func start() async throws {
    await probe.open()
    if probe.with({ $0.failsToOpen }) { throw MeetingFailure.failed(step: "output", code: 7) }
  }

  func pause() async { probe.with { $0.pauses += 1 } }

  func resume() async throws { probe.with { $0.resumes += 1 } }

  func stop() {}

  func finished() async { probe.with { $0.closed += 1 } }

  func drain() -> TrackDrain { TrackDrain(runs: probe.drain()) }
}

private final class FakeRecognizer: MeetingRecognizing, @unchecked Sendable {
  private let probe: Probe

  init(_ probe: Probe) { self.probe = probe }

  deinit { probe.with { $0.alive -= 1 } }

  func recognize(_ samples: [Float], languages: LanguageSelection) async throws -> [TimedText] {
    probe.with {
      $0.passes += 1
      return $0.words.isEmpty ? [] : $0.words.removeFirst()
    }
  }
}

private final class FakeVoices: @unchecked Sendable {
  struct State {
    var voice = "first"
    var loads = 0
    var alive = 0
    var mostAlive = 0
    var holdsLoads = false
    var holdsPredictions = false
    var failsToLoad = false
    var failsToHear = false
    var held: [CheckedContinuation<Void, Never>] = []
  }

  private let lock = NSLock()
  private var state = State()

  func with<T>(_ body: (inout State) throws -> T) rethrows -> T {
    try lock.withLock { try body(&state) }
  }

  func pass(_ holds: @Sendable (State) -> Bool) async {
    await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
      let held = with {
        guard holds($0) else { return false }
        $0.held.append(continuation)
        return true
      }
      if !held { continuation.resume() }
    }
  }

  func release() {
    let held = with {
      $0.holdsLoads = false
      $0.holdsPredictions = false
      defer { $0.held = [] }
      return $0.held
    }
    held.forEach { $0.resume() }
  }

  func load() async throws -> any LiveDiarizing {
    await pass { $0.holdsLoads }
    if with({ $0.failsToLoad }) { throw MeetingFailure.failed(step: "speakers", code: 9040) }
    return FakeDiarizer(self)
  }
}

private actor FakeDiarizer: LiveDiarizing {
  private let voices: FakeVoices
  private var heard = 0.0

  init(_ voices: FakeVoices) {
    self.voices = voices
    voices.with {
      $0.loads += 1
      $0.alive += 1
      $0.mostAlive = max($0.mostAlive, $0.alive)
    }
  }

  deinit { voices.with { $0.alive -= 1 } }

  func hear(_ samples: [Float]) async throws -> LiveTurns {
    await voices.pass { $0.holdsPredictions }
    if voices.with({ $0.failsToHear }) {
      throw MeetingFailure.failed(step: "speakers", code: 9041)
    }
    let start = heard
    heard += Double(samples.count) / 16_000
    let voice = voices.with { $0.voice }
    return LiveTurns(turns: [SpeakerTurn(speaker: voice, start: start, end: heard)], heard: heard)
  }

  func startOver() { heard = 0 }
}

@MainActor
private final class FakeModelSource {
  var ready = true
  var claimed = false
  var holds = false
  private(set) var fetches = 0
  private(set) var watching = 0
  private(set) var cancels = 0
  private var held: CheckedContinuation<Void, Never>?
  private var reporter: (@MainActor (Double?, Bool) -> Void)?

  var source: SubtitleModelSource {
    SubtitleModelSource(
      ready: { self.ready }, claimedElsewhere: { self.claimed }, fetch: { await self.fetch() },
      follow: { report in
        self.reporter = report
        self.watching += 1
        return AnyCancellable {
          self.reporter = nil
          self.watching -= 1
        }
      },
      cancel: {
        self.cancels += 1
        self.finish()
      })
  }

  func report(_ fraction: Double?, waiting: Bool = false) {
    reporter?(fraction, waiting)
  }

  func finish() {
    held?.resume()
    held = nil
  }

  private func fetch() async -> Bool {
    fetches += 1
    if holds {
      await withCheckedContinuation { held = $0 }
    }
    return ready
  }
}

@MainActor
private final class Rig {
  let suite = UUID().uuidString
  let defaults: UserDefaults
  let probe = Probe()
  let sleeper = ManualSleeper()
  let capturing = ManualSleeper()
  let freeing = ManualSleeper()
  let fanout = StreamFanout<DictationSignal>(bufferingPolicy: .unbounded)
  let log: DiagnosticLog
  let model = FakeModelSource()
  let speakerModel = FakeModelSource()
  let voices = FakeVoices()
  var logs = true
  var playing = false
  var preferred: [String] = []
  private(set) var shown = 0
  private(set) var hidden = 0
  private(set) var discards = 0
  private(set) var announced: [String] = []
  private let temporary: URL

  init() {
    defaults = UserDefaults(suiteName: suite)!
    temporary = FileManager.default.temporaryDirectory
      .appendingPathComponent("vocula-subtitles-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
    log = DiagnosticLog(fileURL: temporary.appendingPathComponent("diagnostics.json"))
  }

  func cleanUp() {
    defaults.removePersistentDomain(forName: suite)
    try? FileManager.default.removeItem(at: temporary)
  }

  var failures: [String] {
    log.recent(100).reversed().filter { $0.kind == "subtitles.failed" }.map(\.detail)
  }

  func environment(isSecondCopy: Bool = false) -> LiveSubtitles.Environment {
    let (probe, sleeper, capturing, freeing, voices) = (
      probe, sleeper, capturing, freeing, voices
    )
    var environment = LiveSubtitles.Environment(
      defaults: defaults, isSecondCopy: isSecondCopy,
      loadRecognizer: { await probe.load() },
      loadDiarizer: { try await voices.load() },
      model: model.source, speakerModel: speakerModel.source,
      translate: { text, _, target in "\(target.code):\(text)" }, discard: { _, _ in },
      status: { probe.status($0, $1) }, identifiers: { probe.identifiers() },
      detect: { _ in nil }, preferredLanguages: { self.preferred },
      sleep: {
        switch $0 {
        case SubtitleCapture.cadence: try await capturing.sleep(for: $0)
        case LiveSubtitles.freeingLimit: try await freeing.sleep(for: $0)
        default: try await sleeper.sleep(for: $0)
        }
      },
      now: { probe.with { $0.now } }, makeSource: { ProbeTap(probe) },
      othersPlay: { await self.playing },
      showPanel: { _ in self.shown += 1 }, hidePanel: { self.hidden += 1 },
      log: { self.logs ? self.log : nil })
    environment.clock = { probe.with { $0.instant } }
    environment.interfaceLocale = { Locale(identifier: "en") }
    environment.discardAll = { await self.discarded() }
    environment.announce = { self.announced.append($0) }
    return environment
  }

  private func discarded() { discards += 1 }

  func subtitles(isSecondCopy: Bool = false) -> LiveSubtitles {
    let subtitles = LiveSubtitles(environment(isSecondCopy: isSecondCopy))
    let probe = probe
    subtitles.listenerReady(mine: { probe.drainMine() })
    return subtitles
  }

  func untilSleeping() async {
    await until { sleeper.sleeping > 0 && capturing.sleeping > 0 }
  }

  func capture(after seconds: UInt64 = 0) async {
    probe.with { $0.now += seconds * 1_000_000_000 }
    capturing.fire()
    await until { capturing.sleeping > 0 }
    await settle()
  }

  func giveUpFreeing() async {
    await until { freeing.sleeping == 2 }
    freeing.fire()
  }

  func settle() async {
    for _ in 0..<100 { await Task.yield() }
  }

  func tick() async {
    sleeper.fire()
    await untilSleeping()
  }

  func listen() async {
    sleeper.fire()
    await until { sleeper.sleeping(for: .milliseconds(300)) && capturing.sleeping > 0 }
  }

  func stop(_ subtitles: LiveSubtitles) async {
    subtitles.setSwitch(false)
    await subtitles.run?.value
  }
}

@MainActor
@Suite("Live subtitles run while ticked and yield to dictation", .timeLimit(.minutes(1)))
struct LiveSubtitlesTests {
  @Test func inertReadsAndWritesNothing() async {
    let keys = [enabledKey, "meeting.subtitles.source", "meeting.subtitles.target"]
    let before = keys.map { UserDefaults.standard.object(forKey: $0) as? NSObject }
    let subtitles = LiveSubtitles()
    #expect(!subtitles.switchOn)
    subtitles.setSwitch(true)
    await subtitles.run?.value
    #expect(subtitles.lines.isEmpty)
    #expect(subtitles.fetch.state == .idle)
    #expect(subtitles.status == nil)
    subtitles.setSwitch(false)
    #expect(keys.map { UserDefaults.standard.object(forKey: $0) as? NSObject } == before)
  }

  @Test func onlyDictationIsFollowedUntilTheLaunchEnds() {
    let rig = Rig()
    defer { rig.cleanUp() }
    rig.defaults.set(true, forKey: enabledKey)
    let subtitles = rig.subtitles()
    subtitles.pipelineStarted(rig.fanout)
    #expect(subtitles.switchOn)
    #expect(rig.fanout.subscriberCount == 1)
    #expect(rig.shown == 0)
    #expect(subtitles.run == nil)
    #expect(!subtitles.running)
  }

  @Test func tickingStartsWithNothingRecording() async {
    let rig = Rig()
    defer { rig.cleanUp() }
    let subtitles = rig.subtitles()
    subtitles.pipelineStarted(rig.fanout)
    subtitles.launched()
    #expect(rig.shown == 0)
    subtitles.setSwitch(true)
    #expect(rig.shown == 1)
    #expect(subtitles.running)
    #expect(rig.fanout.subscriberCount == 1)
    #expect(rig.defaults.object(forKey: enabledKey) as? Bool == true)
    await rig.untilSleeping()
    #expect(rig.probe.with { $0.loads } == 1)
    rig.probe.say("Hello.")
    await rig.tick()
    #expect(subtitles.lines.map(\.text) == ["Hello."])
    await rig.stop(subtitles)
  }

  @Test func historyKeepsTheLast500() async {
    let rig = Rig()
    defer { rig.cleanUp() }
    let subtitles = rig.subtitles()
    subtitles.pipelineStarted(rig.fanout)
    subtitles.setSwitch(true)
    await rig.untilSleeping()
    for number in 1...501 {
      rig.probe.say("Line \(number).")
      await rig.tick()
    }
    #expect(subtitles.lines.count == 500)
    #expect(subtitles.lines.first?.text == "Line 2.")
    #expect(subtitles.lines.last?.text == "Line 501.")
    await rig.stop(subtitles)
  }

  @Test func untickingCancelsTheRunAndClosesTheCapture() async {
    let rig = Rig()
    defer { rig.cleanUp() }
    rig.defaults.set(true, forKey: enabledKey)
    let subtitles = rig.subtitles()
    subtitles.pipelineStarted(rig.fanout)
    subtitles.launched()
    await rig.untilSleeping()
    #expect(rig.probe.with { $0.recognizer } != nil)
    subtitles.setSwitch(false)
    #expect(!subtitles.running)
    await subtitles.run?.value
    #expect(rig.probe.with { $0.recognizer } == nil)
    #expect(rig.probe.with { $0.closed } == 1)
    #expect(rig.fanout.subscriberCount == 1)
    #expect(rig.hidden == 1)
  }

  @Test func aRestartAwaitsThePreviousRun() async {
    let rig = Rig()
    defer { rig.cleanUp() }
    rig.defaults.set(true, forKey: enabledKey)
    rig.probe.with { $0.holdsLoads = true }
    let subtitles = rig.subtitles()
    subtitles.launched()
    await until { rig.probe.with { $0.heldLoads.count } == 1 }
    subtitles.setSwitch(false)
    subtitles.setSwitch(true)
    for _ in 0..<100 { await Task.yield() }
    #expect(rig.probe.with { $0.heldLoads.count } == 1)
    rig.probe.releaseLoads()
    await rig.untilSleeping()
    #expect(rig.probe.with { $0.loads } == 2)
    #expect(rig.probe.with { $0.mostAlive } == 1)
    #expect(rig.shown == 2)
    #expect(rig.hidden == 1)
    await rig.stop(subtitles)
  }

  @Test func aPipelineTearDownLiftsTheYield() async {
    let rig = Rig()
    defer { rig.cleanUp() }
    rig.defaults.set(true, forKey: enabledKey)
    let subtitles = rig.subtitles()
    subtitles.pipelineStarted(rig.fanout)
    subtitles.launched()
    await rig.untilSleeping()
    rig.fanout.emit(.start(session: 1))
    await until { subtitles.yieldsToDictation }
    let drains = rig.probe.with { $0.drains }
    await rig.tick()
    #expect(rig.probe.with { $0.drains } == drains)
    rig.fanout.finishAll()
    await until { !subtitles.yieldsToDictation }
    await rig.tick()
    #expect(rig.probe.with { $0.drains } == drains + 1)
    await rig.stop(subtitles)
  }

  @Test func aRestartedPipelineStillYields() async {
    let rig = Rig()
    defer { rig.cleanUp() }
    rig.defaults.set(true, forKey: enabledKey)
    let subtitles = rig.subtitles()
    let first = StreamFanout<DictationSignal>(bufferingPolicy: .unbounded)
    subtitles.pipelineStarted(first)
    subtitles.launched()
    await rig.untilSleeping()
    first.finishAll()
    let recorder = rig.fanout.subscribe()
    subtitles.pipelineStarted(rig.fanout)
    #expect(rig.fanout.subscriberCount == 2)
    rig.fanout.emit(.start(session: 2))
    await until { subtitles.yieldsToDictation }
    let drains = rig.probe.with { $0.drains }
    await rig.tick()
    #expect(rig.probe.with { $0.drains } == drains)
    await rig.stop(subtitles)
    #expect(rig.fanout.subscriberCount == 2)
    _ = recorder
  }

  @Test func aDictationHeldBeforeTheStartIsYieldedTo() async throws {
    let rig = Rig()
    defer { rig.cleanUp() }
    rig.defaults.set(true, forKey: enabledKey)
    let subtitles = rig.subtitles()
    subtitles.pipelineStarted(rig.fanout)
    try #require(rig.fanout.subscriberCount == 1)
    rig.fanout.emit(.start(session: 1))
    await until { subtitles.yieldsToDictation }
    subtitles.launched()
    #expect(subtitles.yieldsToDictation)
    await rig.untilSleeping()
    #expect(rig.probe.with { $0.loads } == 0)
    #expect(rig.probe.with { $0.opened } == 0)
    rig.fanout.emit(.cancel(session: 1, reason: .escape))
    await until { !subtitles.yieldsToDictation }
    await rig.listen()
    #expect(rig.probe.with { $0.loads } == 1)
    await rig.stop(subtitles)
  }

  @Test func myLinesReachThePanelOnlyWhileTheCheckboxIsOn() async {
    let rig = Rig()
    defer { rig.cleanUp() }
    rig.defaults.set(true, forKey: enabledKey)
    let subtitles = rig.subtitles()
    await subtitles.showMine(true).value
    subtitles.launched()
    subtitles.recordingChanged(true)
    await rig.listen()
    rig.probe.sayMine("Mine.")
    await rig.tick()
    #expect(subtitles.lines.map(\.text) == ["Mine."])
    #expect(subtitles.lines.map(\.mine) == [true])
    await subtitles.showMine(false).value
    rig.probe.with { $0.queuedMine.append([sound(1.5)]) }
    await rig.tick()
    #expect(rig.probe.with { $0.queuedMine }.isEmpty)
    #expect(rig.probe.with { $0.passes } == 1)
    #expect(subtitles.lines.count == 1)
    await rig.stop(subtitles)
  }

  @Test func aDictationStartedAndCancelledDiscardsMySpeech() async {
    let rig = Rig()
    defer { rig.cleanUp() }
    rig.defaults.set(true, forKey: enabledKey)
    rig.defaults.set(true, forKey: mineKey)
    let subtitles = rig.subtitles()
    subtitles.pipelineStarted(rig.fanout)
    subtitles.launched()
    subtitles.recordingChanged(true)
    await rig.listen()
    rig.probe.with { $0.queuedMine.append([sound(1.5)]) }
    rig.fanout.emit(.start(session: 1))
    await until { subtitles.yieldsToDictation }
    rig.fanout.emit(.cancel(session: 1, reason: .escape))
    await until { !subtitles.yieldsToDictation }
    await rig.tick()
    await rig.tick()
    #expect(rig.probe.with { $0.passes } == 0)
    rig.probe.sayMine("After.")
    await rig.tick()
    #expect(subtitles.lines.map(\.text) == ["After."])
    await rig.stop(subtitles)
  }

  @Test func showingMySpeechIsOffByDefaultAndRemembered() async {
    let rig = Rig()
    defer { rig.cleanUp() }
    let subtitles = rig.subtitles()
    #expect(!subtitles.showsMine)
    await subtitles.showMine(true).value
    #expect(subtitles.showsMine)
    #expect(rig.defaults.object(forKey: mineKey) as? Bool == true)
    #expect(rig.subtitles().showsMine)
  }

  @Test func aSecondCopyKeepsMySpeechInMemoryOnly() async {
    let rig = Rig()
    defer { rig.cleanUp() }
    let subtitles = rig.subtitles(isSecondCopy: true)
    await subtitles.showMine(true).value
    #expect(subtitles.showsMine)
    #expect(rig.defaults.object(forKey: mineKey) == nil)
  }

  @Test func tickingMySpeechShowsAtOnce() {
    let subtitles = Rig().subtitles()
    subtitles.showMine(true)
    #expect(subtitles.showsMine)
  }

  @Test func myLineStartsWithTheMeLabelInTheSecondaryColour() {
    let me = MenuCopy.meetingSpeakerLabel(.me)
    let mine = SubtitlesView.attributedLine(
      SubtitleLine(id: 0, text: "Hello.", marker: nil, speaker: .me))
    #expect(String(mine.characters) == "\(me): Hello.")
    #expect(mine.runs.first?.foregroundColor == Theme.textSecondary)
    #expect(mine.runs.last?.foregroundColor == nil)
    let theirs = SubtitlesView.attributedLine(SubtitleLine(id: 0, text: "Hello.", marker: nil))
    #expect(theirs == AttributedString("Hello."))
  }

  @Test func aSpeakersNameIsDrawnLikeMe() {
    let name = MenuCopy.meetingSpeakerLabel(.numbered(2))
    let line = SubtitlesView.attributedLine(
      SubtitleLine(id: 0, text: "Hello.", marker: nil, speaker: .numbered(2)))
    #expect(String(line.characters) == "\(name): Hello.")
    #expect(line.runs.first?.foregroundColor == Theme.textSecondary)
    #expect(line.runs.last?.foregroundColor == nil)
  }

  @Test func aNewPipelineLiftsTheYield() async {
    let rig = Rig()
    defer { rig.cleanUp() }
    rig.defaults.set(true, forKey: enabledKey)
    let subtitles = rig.subtitles()
    let first = StreamFanout<DictationSignal>(bufferingPolicy: .unbounded)
    subtitles.pipelineStarted(first)
    subtitles.launched()
    await rig.untilSleeping()
    first.emit(.start(session: 1))
    await until { subtitles.yieldsToDictation }
    subtitles.pipelineStarted(rig.fanout)
    #expect(!subtitles.yieldsToDictation)
    await rig.stop(subtitles)
  }

  @Test func aSecondInstallIsRefused() async {
    let first = Rig()
    defer { first.cleanUp() }
    let second = Rig()
    defer { second.cleanUp() }
    first.defaults.set(true, forKey: enabledKey)
    let subtitles = LiveSubtitles()
    subtitles.install(first.environment())
    subtitles.install(second.environment())
    #expect(subtitles.switchOn)
    subtitles.launched()
    #expect(first.shown == 1)
    #expect(second.shown == 0)
    await first.stop(subtitles)
  }

  @Test func theRunReadsTheLogWhenItFails() async {
    let rig = Rig()
    defer { rig.cleanUp() }
    rig.defaults.set(true, forKey: enabledKey)
    rig.logs = false
    var environment = rig.environment()
    environment.translate = { _, _, _ in throw NSError(domain: NSCocoaErrorDomain, code: 4) }
    let subtitles = LiveSubtitles(environment)
    let probe = rig.probe
    subtitles.listenerReady(mine: { [] })
    subtitles.launched()
    await rig.untilSleeping()
    rig.logs = true
    _ = await subtitles.choose(
      SubtitleChoice(
        source: .language(SubtitleLanguages.english), target: SubtitleLanguage(identifier: "de")))
    rig.probe.say("One.")
    await rig.listen()
    #expect(subtitles.lines.last?.marker == .couldNotTranslate)
    #expect(rig.failures == ["step=translate code=4"])
    await rig.stop(subtitles)
  }

  @Test func aRepeatedReportDoesNotRedrawThePanel() async {
    let rig = Rig()
    defer { rig.cleanUp() }
    rig.defaults.set(true, forKey: enabledKey)
    rig.model.ready = false
    rig.model.holds = true
    let subtitles = rig.subtitles()
    subtitles.launched()
    await until { rig.model.watching == 1 }
    rig.model.report(0.5)
    #expect(subtitles.panelLine == .downloading(0.5))
    let redraws = Mutex(0)
    withObservationTracking {
      _ = subtitles.panelLine
    } onChange: {
      redraws.withLock { $0 += 1 }
    }
    rig.model.report(0.5)
    rig.model.report(0.5, waiting: false)
    #expect(redraws.withLock { $0 } == 0)
    rig.model.report(0.6)
    #expect(redraws.withLock { $0 } == 1)
    #expect(subtitles.panelLine == .downloading(0.6))
    await rig.stop(subtitles)
  }

  @Test func aClaimedModelIsWaitedOutNotFetched() async {
    let rig = Rig()
    defer { rig.cleanUp() }
    rig.defaults.set(true, forKey: enabledKey)
    rig.model.ready = false
    rig.model.claimed = true
    let subtitles = rig.subtitles()
    subtitles.launched()
    await rig.untilSleeping()
    await rig.tick()
    #expect(rig.model.fetches == 0)
    #expect(rig.probe.with { $0.loads } == 0)
    rig.model.claimed = false
    rig.model.ready = true
    await rig.tick()
    #expect(rig.model.fetches == 0)
    #expect(rig.probe.with { $0.loads } == 1)
    await rig.stop(subtitles)
  }

  @Test func aFailedFetchShowsTheLineLogsOnceAndRetriesNextRun() async {
    let rig = Rig()
    defer { rig.cleanUp() }
    rig.defaults.set(true, forKey: enabledKey)
    rig.model.ready = false
    let subtitles = rig.subtitles()
    subtitles.launched()
    await rig.untilSleeping()
    #expect(rig.model.fetches == 1)
    #expect(subtitles.fetch.state == .failed)
    await rig.tick()
    await rig.tick()
    #expect(rig.model.fetches == 1)
    #expect(rig.failures == ["step=fetch code=0"])
    await rig.stop(subtitles)
    subtitles.setSwitch(true)
    #expect(subtitles.fetch.state == .idle)
    await rig.untilSleeping()
    #expect(rig.model.fetches == 2)
    #expect(subtitles.fetch.state == .failed)
    #expect(rig.failures == ["step=fetch code=0", "step=fetch code=0"])
    await rig.stop(subtitles)
  }

  @Test func theModelArrivingMidRecordingStartsSubtitles() async {
    let rig = Rig()
    defer { rig.cleanUp() }
    rig.defaults.set(true, forKey: enabledKey)
    rig.model.ready = false
    rig.model.holds = true
    let subtitles = rig.subtitles()
    subtitles.launched()
    await until { rig.model.fetches == 1 }
    #expect(subtitles.fetch.state == .downloading(0))
    #expect(rig.model.watching == 1)
    rig.model.report(nil, waiting: true)
    #expect(subtitles.panelLine == .waitingForNetwork)
    rig.model.report(0.4)
    #expect(subtitles.panelLine == .downloading(0.4))
    rig.model.report(0.8)
    #expect(subtitles.panelLine == .downloading(0.8))
    rig.model.ready = true
    rig.model.finish()
    await until { rig.probe.with { $0.loads } == 1 }
    await rig.untilSleeping()
    #expect(subtitles.fetch.state == .idle)
    #expect(rig.model.watching == 0)
    #expect(rig.model.fetches == 1)
    await rig.stop(subtitles)
  }

  @Test func aRecordingThatStartsAndEndsLeavesThePanelAlone() async {
    let rig = Rig()
    defer { rig.cleanUp() }
    rig.defaults.set(true, forKey: enabledKey)
    let subtitles = rig.subtitles()
    subtitles.launched()
    await rig.untilSleeping()
    rig.probe.say("Before.")
    await rig.tick()
    subtitles.recordingChanged(true)
    rig.probe.say("During.")
    await rig.tick()
    subtitles.recordingChanged(false)
    rig.probe.say("After.")
    await rig.tick()
    #expect(subtitles.lines.map(\.text) == ["Before.", "During.", "After."])
    #expect(subtitles.running)
    #expect(rig.shown == 1)
    #expect(rig.hidden == 0)
    #expect(rig.probe.with { $0.loads } == 1)
    #expect(rig.probe.with { $0.opened } == 1)
    await rig.stop(subtitles)
  }

  @Test func aLaunchWithTheTickShowsThePanel() async {
    let rig = Rig()
    defer { rig.cleanUp() }
    rig.defaults.set(true, forKey: enabledKey)
    let subtitles = rig.subtitles()
    #expect(rig.shown == 0)
    subtitles.launched()
    #expect(rig.shown == 1)
    #expect(subtitles.running)
    await rig.stop(subtitles)
    #expect(rig.defaults.object(forKey: enabledKey) as? Bool == false)
    let unticked = rig.subtitles()
    unticked.launched()
    #expect(rig.shown == 1)
    #expect(!unticked.running)
  }

  @Test func mySpeechIsHeardOnlyWhileAMeetingRecords() async {
    let rig = Rig()
    defer { rig.cleanUp() }
    rig.defaults.set(true, forKey: enabledKey)
    rig.defaults.set(true, forKey: mineKey)
    let subtitles = rig.subtitles()
    subtitles.launched()
    await rig.listen()
    rig.probe.with { $0.queuedMine.append([sound(1.5)]) }
    await rig.tick()
    #expect(rig.probe.with { $0.passes } == 0)
    subtitles.recordingChanged(true)
    await rig.settle()
    await rig.tick()
    rig.probe.sayMine("Mine.")
    await rig.tick()
    #expect(subtitles.lines.map(\.text) == ["Mine."])
    subtitles.recordingChanged(false)
    await rig.settle()
    rig.probe.with { $0.queuedMine.append([sound(1.5)]) }
    await rig.tick()
    #expect(rig.probe.with { $0.passes } == 1)
    #expect(subtitles.lines.map(\.text) == ["Mine."])
    #expect(subtitles.showsMine)
    await rig.stop(subtitles)
  }

  @Test func theCapturePausesInSilenceButNeverDuringARecording() async {
    let rig = Rig()
    defer { rig.cleanUp() }
    rig.defaults.set(true, forKey: enabledKey)
    let subtitles = rig.subtitles()
    subtitles.launched()
    await rig.untilSleeping()
    await rig.settle()
    await rig.capture(after: 11)
    #expect(rig.probe.with { $0.pauses } == 1)
    subtitles.recordingChanged(true)
    await rig.capture()
    #expect(rig.probe.with { $0.resumes } == 1)
    await rig.capture(after: 60)
    await rig.capture(after: 60)
    #expect(rig.probe.with { $0.pauses } == 1)
    subtitles.recordingChanged(false)
    await rig.capture(after: 11)
    #expect(rig.probe.with { $0.pauses } == 2)
    await rig.stop(subtitles)
  }

  @Test func anotherAppPlayingResumesTheCaptureWithNothingRecording() async {
    let rig = Rig()
    defer { rig.cleanUp() }
    rig.defaults.set(true, forKey: enabledKey)
    let subtitles = rig.subtitles()
    subtitles.launched()
    await rig.untilSleeping()
    await rig.settle()
    await rig.capture(after: 11)
    #expect(rig.probe.with { $0.pauses } == 1)
    #expect(rig.probe.with { $0.resumes } == 0)
    rig.playing = true
    await rig.capture()
    #expect(rig.probe.with { $0.resumes } == 1)
    await rig.stop(subtitles)
  }

  @Test func tickingAgainUnderAnUnansweredPromptStillExplainsIt() async {
    let rig = Rig()
    defer { rig.cleanUp() }
    rig.defaults.set(true, forKey: enabledKey)
    rig.probe.with { $0.holdsOpen = true }
    let subtitles = rig.subtitles()
    subtitles.launched()
    await until { rig.probe.with { $0.heldOpens.count } == 1 }
    subtitles.setSwitch(false)
    subtitles.setSwitch(true)
    await until { rig.sleeper.sleeping(for: .seconds(15)) }
    #expect(subtitles.panelLine == .none)
    rig.sleeper.fire()
    await until { subtitles.panelLine == .trouble(.waitingForPermission) }
    rig.probe.answerThePrompt()
    await rig.untilSleeping()
    #expect(subtitles.trouble == nil)
    #expect(rig.probe.with { $0.opened } == 2)
    await rig.stop(subtitles)
  }

  @Test func tickingAgainDuringALongLoadBlamesNoPrompt() async {
    let rig = Rig()
    defer { rig.cleanUp() }
    rig.defaults.set(true, forKey: enabledKey)
    rig.probe.with { $0.holdsLoads = true }
    let subtitles = rig.subtitles()
    subtitles.launched()
    await until { rig.probe.with { $0.heldLoads.count } == 1 }
    subtitles.setSwitch(false)
    subtitles.setSwitch(true)
    await until { rig.probe.with { $0.closed } == 1 }
    await rig.settle()
    #expect(!rig.sleeper.sleeping(for: .seconds(15)))
    #expect(subtitles.trouble == nil)
    rig.probe.releaseLoads()
    await rig.untilSleeping()
    await rig.stop(subtitles)
  }

  @Test func aModelThatWillNotLoadEndsTheCapture() async {
    let rig = Rig()
    defer { rig.cleanUp() }
    rig.defaults.set(true, forKey: enabledKey)
    rig.probe.with { $0.holdsLoads = true }
    let probe = rig.probe
    var environment = rig.environment()
    environment.loadRecognizer = {
      _ = await probe.load()
      throw CocoaError(.fileReadCorruptFile)
    }
    let subtitles = LiveSubtitles(environment)
    subtitles.launched()
    await until { probe.with { $0.heldLoads.count == 1 && $0.opened == 1 } }
    probe.releaseLoads()
    await until { probe.with { $0.closed } == 1 }
    #expect(probe.with { $0.closed } == 1)
    await subtitles.run?.value
    #expect(subtitles.status == .modelFailed)
    await rig.stop(subtitles)
  }

  @Test func quittingDoesNotWaitForAnUnansweredPrompt() async {
    let rig = Rig()
    defer { rig.cleanUp() }
    rig.defaults.set(true, forKey: enabledKey)
    rig.probe.with { $0.holdsOpen = true }
    let subtitles = rig.subtitles()
    subtitles.launched()
    await until { rig.probe.with { $0.heldOpens.count } == 1 }
    let quit = Task { await subtitles.stopForTermination() }
    await until { rig.sleeper.sleeping(for: MeetingBound.termination) }
    rig.sleeper.fire()
    await quit.value
    #expect(rig.probe.with { $0.closed } == 0)
    rig.probe.answerThePrompt()
    await subtitles.run?.value
    #expect(rig.probe.with { $0.closed } == 1)
  }

  @Test func quittingClosesTheCaptureAndKeepsTheTick() async {
    let rig = Rig()
    defer { rig.cleanUp() }
    rig.defaults.set(true, forKey: enabledKey)
    let subtitles = rig.subtitles()
    subtitles.launched()
    await rig.untilSleeping()
    await subtitles.stopForTermination()
    #expect(rig.probe.with { $0.closed } == 1)
    #expect(rig.defaults.object(forKey: enabledKey) as? Bool == true)
  }

  @Test func listeningBeginsOnceTheRecognizerHasLoaded() async {
    let rig = Rig()
    defer { rig.cleanUp() }
    rig.defaults.set(true, forKey: enabledKey)
    rig.probe.with { $0.holdsLoads = true }
    let subtitles = rig.subtitles()
    subtitles.launched()
    await until { rig.probe.with { $0.heldLoads.count } == 1 }
    #expect(subtitles.running)
    #expect(!subtitles.listening)
    #expect(subtitles.panelLine == .none)
    rig.probe.releaseLoads()
    await rig.untilSleeping()
    #expect(subtitles.listening)
    #expect(subtitles.panelLine == .empty)
    await rig.stop(subtitles)
    #expect(!subtitles.listening)
    #expect(subtitles.panelLine == .none)
  }

  @Test func aStopCancelsTheFetchAndARestartFetchesAgain() async {
    let rig = Rig()
    defer { rig.cleanUp() }
    rig.defaults.set(true, forKey: enabledKey)
    rig.model.ready = false
    rig.model.holds = true
    let subtitles = rig.subtitles()
    subtitles.launched()
    await until { rig.model.fetches == 1 }
    rig.model.report(0.3)
    #expect(subtitles.fetch.state == .downloading(0.3))
    subtitles.setSwitch(false)
    #expect(rig.model.cancels == 1)
    #expect(subtitles.fetch.state == .idle)
    rig.model.report(0.5)
    #expect(subtitles.fetch.state == .idle)
    subtitles.setSwitch(true)
    await until { rig.model.fetches == 2 }
    rig.model.report(0.3)
    #expect(subtitles.fetch.state == .downloading(0.3))
    await rig.stop(subtitles)
  }

  @Test func aStopDiscardsTheTranslationSessions() async {
    let rig = Rig()
    defer { rig.cleanUp() }
    rig.defaults.set(true, forKey: enabledKey)
    let subtitles = rig.subtitles()
    subtitles.launched()
    await rig.untilSleeping()
    #expect(rig.discards == 0)
    await rig.stop(subtitles)
    #expect(rig.discards == 1)
  }

  @Test func aStatusLineAndATroubleAreEachAnnouncedOnce() async {
    let rig = Rig()
    defer { rig.cleanUp() }
    rig.defaults.set(true, forKey: enabledKey)
    rig.model.ready = false
    rig.model.holds = true
    rig.probe.with { $0.failsToOpen = true }
    let subtitles = rig.subtitles()
    subtitles.launched()
    await until { rig.model.fetches == 1 }
    await until { rig.announced.count == 1 }
    #expect(rig.announced == [String(localized: MenuCopy.downloading(0))])
    rig.model.report(nil, waiting: true)
    await until { rig.announced.count == 2 }
    #expect(rig.announced.last == String(localized: MenuCopy.subtitlesWaitingForNetwork))
    rig.model.ready = true
    rig.model.finish()
    await until { rig.probe.with { $0.loads } == 1 }
    await rig.untilSleeping()
    await rig.capture()
    #expect(subtitles.panelLine == .trouble(.nothingDelivered))
    #expect(rig.failures == ["step=capture code=7"])
    await until { rig.announced.count == 3 }
    await rig.capture()
    #expect(rig.announced.count == 3)
    await rig.stop(subtitles)
  }
}

@MainActor
@Suite("Live subtitles name the speakers while the box is ticked", .timeLimit(.minutes(1)))
struct LiveSubtitlesSpeakersTests {
  private func listening(_ rig: Rig, ticked: Bool = false) async -> LiveSubtitles {
    rig.defaults.set(true, forKey: enabledKey)
    if ticked { rig.defaults.set(true, forKey: speakersKey) }
    let subtitles = rig.subtitles()
    subtitles.pipelineStarted(rig.fanout)
    subtitles.launched()
    await rig.listen()
    return subtitles
  }

  private func say(_ text: String, _ rig: Rig) async {
    rig.probe.say(text)
    await rig.listen()
  }

  private func sayNamed(_ text: String, _ rig: Rig, _ subtitles: LiveSubtitles) async {
    await say(text, rig)
    while subtitles.lines.last?.speaker == nil, !Task.isCancelled { await rig.listen() }
  }

  @Test func theBoxIsOffAtFirstAndRemembered() {
    let rig = Rig()
    defer { rig.cleanUp() }
    let subtitles = rig.subtitles()
    #expect(!subtitles.showsSpeakers)
    subtitles.showSpeakers(true)
    #expect(subtitles.showsSpeakers)
    #expect(rig.defaults.object(forKey: speakersKey) as? Bool == true)
    #expect(rig.subtitles().showsSpeakers)
  }

  @Test func aSecondCopyKeepsTheBoxInMemoryOnly() {
    let rig = Rig()
    defer { rig.cleanUp() }
    let subtitles = rig.subtitles(isSecondCopy: true)
    subtitles.showSpeakers(true)
    #expect(subtitles.showsSpeakers)
    #expect(rig.defaults.object(forKey: speakersKey) == nil)
  }

  @Test func withoutTheBoxNoModelIsFetchedOrLoaded() async {
    let rig = Rig()
    defer { rig.cleanUp() }
    rig.speakerModel.ready = false
    let subtitles = await listening(rig)
    await say("Hello.", rig)
    await rig.settle()
    #expect(rig.speakerModel.fetches == 0)
    #expect(rig.voices.with { $0.loads } == 0)
    #expect(subtitles.lines.map(\.speaker) == [nil])
    await rig.stop(subtitles)
  }

  @Test func theBoxWaitsForSubtitlesToListen() async {
    let rig = Rig()
    defer { rig.cleanUp() }
    rig.defaults.set(true, forKey: enabledKey)
    rig.defaults.set(true, forKey: speakersKey)
    rig.probe.with { $0.holdsLoads = true }
    rig.speakerModel.ready = false
    let subtitles = rig.subtitles()
    subtitles.launched()
    await until { rig.probe.with { $0.heldLoads.count } == 1 }
    await rig.settle()
    #expect(rig.speakerModel.fetches == 0)
    rig.probe.releaseLoads()
    await until { rig.speakerModel.fetches == 1 }
    await rig.stop(subtitles)
  }

  @Test func aMissingModelIsFetchedThenLoadedAndNamesTheLines() async {
    let rig = Rig()
    defer { rig.cleanUp() }
    rig.speakerModel.ready = false
    rig.speakerModel.holds = true
    let subtitles = await listening(rig)
    subtitles.showSpeakers(true)
    await until { rig.speakerModel.watching == 1 }
    rig.speakerModel.report(0.4)
    #expect(subtitles.panelLine == .names(.downloading(0.4)))
    rig.speakerModel.report(nil, waiting: true)
    #expect(subtitles.panelLine == .names(.waitingForNetwork))
    await say("Before.", rig)
    #expect(subtitles.lines.map(\.text) == ["Before."])
    rig.speakerModel.ready = true
    rig.speakerModel.finish()
    await subtitles.naming?.value
    #expect(subtitles.panelLine == .names(.delay))
    await sayNamed("After.", rig, subtitles)
    #expect(subtitles.lines.map(\.speaker) == [nil, .numbered(1)])
    #expect(subtitles.panelLine == .none)
    #expect(rig.model.fetches == 0)
    await rig.stop(subtitles)
  }

  @Test func aRememberedTickExplainsNothing() async {
    let rig = Rig()
    defer { rig.cleanUp() }
    let subtitles = await listening(rig, ticked: true)
    await until { rig.voices.with { $0.loads } == 1 }
    #expect(subtitles.panelLine == .empty)
    await rig.stop(subtitles)
  }

  @Test func aFailedFetchIsLoggedAsItsOwnAndTickingAgainTriesAgain() async {
    let rig = Rig()
    defer { rig.cleanUp() }
    rig.speakerModel.ready = false
    let subtitles = await listening(rig, ticked: true)
    await until { subtitles.panelLine == .names(.downloadFailed) }
    #expect(rig.failures == ["step=speakersFetch code=0"])
    await say("Still here.", rig)
    #expect(subtitles.lines.map(\.text) == ["Still here."])
    #expect(subtitles.panelLine == .names(.downloadFailed))
    subtitles.showSpeakers(false)
    #expect(subtitles.panelLine == .none)
    subtitles.showSpeakers(true)
    await until { rig.speakerModel.fetches == 2 }
    await rig.stop(subtitles)
  }

  @Test func aModelThatWillNotLoadSaysSoAndTickingAgainTriesAgain() async {
    let rig = Rig()
    defer { rig.cleanUp() }
    rig.voices.with { $0.failsToLoad = true }
    let subtitles = await listening(rig, ticked: true)
    await until { subtitles.panelLine == .names(.notWorking) }
    #expect(rig.failures == ["step=speakersLoad code=9040"])
    rig.voices.with { $0.failsToLoad = false }
    subtitles.showSpeakers(false)
    subtitles.showSpeakers(true)
    await subtitles.naming?.value
    await sayNamed("Hello.", rig, subtitles)
    #expect(subtitles.panelLine == .none)
    await rig.stop(subtitles)
  }

  @Test func aRetryThatFailsIsSpokenAgain() async {
    let rig = Rig()
    defer { rig.cleanUp() }
    rig.voices.with { $0.failsToLoad = true }
    let subtitles = await listening(rig, ticked: true)
    await until { rig.announced.count == 1 }
    let failure = rig.announced
    subtitles.showSpeakers(false)
    await subtitles.naming?.value
    subtitles.showSpeakers(true)
    await subtitles.naming?.value
    await until { rig.announced.count > 1 && rig.announced.last == failure.last }
    #expect(rig.announced.count(where: { $0 == failure.last }) == 2)
    await rig.stop(subtitles)
  }

  @Test func aFailedPredictionStopsTheNamesNotTheLines() async {
    let rig = Rig()
    defer { rig.cleanUp() }
    let subtitles = await listening(rig, ticked: true)
    await subtitles.naming?.value
    await sayNamed("One.", rig, subtitles)
    rig.voices.with { $0.failsToHear = true }
    await say("Two.", rig)
    while subtitles.panelLine != .names(.notWorking), !Task.isCancelled { await rig.listen() }
    #expect(rig.failures == ["step=speakersFail code=9041"])
    await say("Three.", rig)
    #expect(subtitles.lines.map(\.text) == ["One.", "Two.", "Three."])
    #expect(subtitles.lines.map(\.speaker) == [.numbered(1), nil, nil])
    await rig.settle()
    #expect(rig.voices.with { $0.alive } == 0)
    await rig.stop(subtitles)
  }

  @Test func aDictationPutsTheLoadOff() async {
    let rig = Rig()
    defer { rig.cleanUp() }
    let subtitles = await listening(rig)
    rig.fanout.emit(.start(session: 1))
    await until { subtitles.yieldsToDictation }
    subtitles.showSpeakers(true)
    await rig.settle()
    await rig.listen()
    await rig.settle()
    #expect(rig.voices.with { $0.loads } == 0)
    rig.fanout.emit(.cancel(session: 1, reason: .escape))
    await until { !subtitles.yieldsToDictation }
    await rig.listen()
    await until { rig.voices.with { $0.loads } == 1 }
    await rig.stop(subtitles)
  }

  @Test func untickingDuringALoadThrowsItAwayAndNeverHoldsTwo() async {
    let rig = Rig()
    defer { rig.cleanUp() }
    rig.voices.with { $0.holdsLoads = true }
    let subtitles = await listening(rig, ticked: true)
    await until { rig.voices.with { $0.held.count } == 1 }
    subtitles.showSpeakers(false)
    subtitles.showSpeakers(true)
    await rig.settle()
    #expect(rig.voices.with { $0.held.count } == 1)
    rig.voices.release()
    await until { rig.voices.with { $0.loads } == 2 }
    await rig.settle()
    #expect(rig.voices.with { $0.mostAlive } == 1)
    subtitles.showSpeakers(false)
    await until { rig.voices.with { $0.alive } == 0 }
    await rig.stop(subtitles)
  }

  @Test func aHungPredictionHoldsUpNeitherAStopNorARestart() async {
    let rig = Rig()
    defer { rig.cleanUp() }
    let subtitles = await listening(rig, ticked: true)
    await subtitles.naming?.value
    rig.voices.with { $0.holdsPredictions = true }
    await say("One.", rig)
    await until { rig.voices.with { $0.held.count } == 1 }
    await rig.stop(subtitles)
    subtitles.setSwitch(true)
    await rig.listen()
    await say("Two.", rig)
    #expect(subtitles.lines.map(\.text) == ["Two."])
    #expect(rig.voices.with { $0.loads } == 1)
    await rig.giveUpFreeing()
    await until { subtitles.panelLine == .names(.notWorking) }
    rig.voices.release()
    await subtitles.naming?.value
    #expect(subtitles.panelLine == .none)
    #expect(rig.voices.with { $0.loads } == 2)
    #expect(rig.voices.with { $0.mostAlive } == 1)
    await rig.stop(subtitles)
    await until { rig.voices.with { $0.alive } == 0 }
  }

  @Test func tickingAgainBesideAHungPredictionSaysTheNamesDoNotWork() async {
    let rig = Rig()
    defer { rig.cleanUp() }
    let subtitles = await listening(rig, ticked: true)
    await subtitles.naming?.value
    rig.voices.with { $0.holdsPredictions = true }
    await say("One.", rig)
    await until { rig.voices.with { $0.held.count } == 1 }
    subtitles.showSpeakers(false)
    subtitles.showSpeakers(true)
    #expect(subtitles.panelLine == .names(.delay))
    await rig.giveUpFreeing()
    await until { subtitles.panelLine == .names(.notWorking) }
    #expect(rig.failures == ["step=speakersFail code=0"])
    #expect(rig.voices.with { $0.loads } == 1)
    rig.voices.release()
    await subtitles.naming?.value
    #expect(subtitles.panelLine == .names(.delay))
    #expect(rig.voices.with { $0.mostAlive } == 1)
    await rig.stop(subtitles)
  }

  @Test func afterFiveQuietMinutesTheOldNamesGo() async {
    let rig = Rig()
    defer { rig.cleanUp() }
    let subtitles = await listening(rig, ticked: true)
    await subtitles.naming?.value
    await sayNamed("One.", rig, subtitles)
    rig.probe.with { $0.instant += .seconds(300) }
    await sayNamed("Two.", rig, subtitles)
    #expect(subtitles.lines.map(\.speaker) == [nil, .numbered(1)])
    await rig.stop(subtitles)
  }

  @Test func stoppingCancelsBothDownloads() async {
    let rig = Rig()
    defer { rig.cleanUp() }
    rig.speakerModel.ready = false
    rig.speakerModel.holds = true
    let subtitles = await listening(rig, ticked: true)
    await until { rig.speakerModel.fetches == 1 }
    let cancels = rig.speakerModel.cancels
    await rig.stop(subtitles)
    #expect(rig.speakerModel.cancels == cancels + 1)
    #expect(rig.model.cancels == 1)
    await until { rig.speakerModel.watching == 0 }
    #expect(subtitles.panelLine == .none)
    #expect(rig.failures == [])
  }

  @Test func untickingRemovesTheNamesKeepsMeAndStartsFromOneAgain() async {
    let rig = Rig()
    defer { rig.cleanUp() }
    rig.defaults.set(true, forKey: mineKey)
    let subtitles = await listening(rig, ticked: true)
    subtitles.recordingChanged(true)
    await subtitles.naming?.value
    await rig.listen()
    await sayNamed("One.", rig, subtitles)
    rig.voices.with { $0.voice = "second" }
    await sayNamed("Two.", rig, subtitles)
    rig.probe.sayMine("Mine.")
    while subtitles.lines.count < 3, !Task.isCancelled { await rig.listen() }
    #expect(subtitles.lines.map(\.speaker) == [.numbered(1), .numbered(2), .me])
    subtitles.showSpeakers(false)
    #expect(subtitles.lines.map(\.speaker) == [nil, nil, .me])
    subtitles.showSpeakers(true)
    await subtitles.naming?.value
    await sayNamed("Three.", rig, subtitles)
    #expect(subtitles.lines.map(\.speaker) == [nil, nil, .me, .numbered(1)])
    await rig.stop(subtitles)
  }

  @Test func aNameThatIsLateForTheBoxIsDropped() async {
    let rig = Rig()
    defer { rig.cleanUp() }
    let subtitles = await listening(rig, ticked: true)
    await subtitles.naming?.value
    rig.voices.with { $0.holdsPredictions = true }
    await say("One.", rig)
    await until { rig.voices.with { $0.held.count } == 1 }
    subtitles.showSpeakers(false)
    rig.voices.release()
    await until { rig.voices.with { $0.alive } == 0 }
    await rig.listen()
    await rig.listen()
    #expect(subtitles.lines.map(\.speaker) == [nil])
    await rig.stop(subtitles)
  }
}

@MainActor
@Suite("Live subtitles speak a status once per run", .timeLimit(.minutes(1)))
struct LiveSubtitlesAnnouncementTests {
  @Test func aStatusKindThatComesBackIsNotSpokenTwice() async {
    let rig = Rig()
    defer { rig.cleanUp() }
    rig.defaults.set(true, forKey: enabledKey)
    rig.model.ready = false
    rig.model.holds = true
    let subtitles = rig.subtitles()
    subtitles.launched()
    await until { rig.model.fetches == 1 }
    await until { rig.announced.count == 1 }
    rig.model.report(nil, waiting: true)
    await until { rig.announced.count == 2 }
    rig.model.report(0.4)
    for _ in 0..<100 { await Task.yield() }
    let downloading = String(localized: MenuCopy.downloading(0))
    let waiting = String(localized: MenuCopy.subtitlesWaitingForNetwork)
    #expect(rig.announced == [downloading, waiting])
    await rig.stop(subtitles)
    subtitles.setSwitch(true)
    await until { rig.model.fetches == 2 }
    await until { rig.announced.count >= 3 }
    #expect(rig.announced == [downloading, waiting, downloading])
    await rig.stop(subtitles)
  }

  @Test func theFooterIsSpokenOncePerRun() async {
    let rig = Rig()
    defer { rig.cleanUp() }
    rig.defaults.set(true, forKey: enabledKey)
    rig.probe.with { $0.statuses = ["en>de": .supported] }
    let subtitles = rig.subtitles()
    subtitles.launched()
    await rig.untilSleeping()
    _ = await subtitles.choose(
      SubtitleChoice(
        source: .language(SubtitleLanguages.english), target: SubtitleLanguage(identifier: "de")))
    for (text, status) in [("One.", true), ("Two.", false), ("Three.", true)] {
      rig.probe.with { $0.statuses = ["en>de": status ? .supported : .installed] }
      rig.probe.say(text)
      await rig.listen()
      #expect(subtitles.missing?.target.code == (status ? "de" : nil))
    }
    for _ in 0..<100 { await Task.yield() }
    #expect(rig.announced == [String(localized: MenuCopy.subtitlesNeedsLanguage)])
    await rig.stop(subtitles)
  }
}

@MainActor
@Suite("Live subtitles remember the switch and the languages", .timeLimit(.minutes(1)))
struct LiveSubtitlesChoiceTests {
  private let english = SubtitleLanguages.english
  private let german = SubtitleLanguage(identifier: "de")!
  private let russian = SubtitleLanguage(identifier: "ru")!

  @Test func closingThePanelTurnsTheSwitchOff() async {
    let rig = Rig()
    defer { rig.cleanUp() }
    rig.defaults.set(true, forKey: enabledKey)
    let subtitles = rig.subtitles()
    subtitles.launched()
    subtitles.panelClosedByUser()
    #expect(rig.defaults.object(forKey: enabledKey) as? Bool == false)
    #expect(!subtitles.switchOn)
    #expect(!subtitles.running)
    #expect(rig.hidden == 0)
    await subtitles.run?.value
  }

  @Test func aSecondCopyWritesNothing() async {
    let rig = Rig()
    defer { rig.cleanUp() }
    let subtitles = rig.subtitles(isSecondCopy: true)
    subtitles.setSwitch(true)
    _ = await subtitles.choose(SubtitleChoice(source: .detect, target: german))
    subtitles.launched()
    subtitles.panelClosedByUser()
    await subtitles.run?.value
    for key in [enabledKey, sourceKey, targetKey] {
      #expect(rig.defaults.object(forKey: key) == nil)
    }
  }

  @Test func theChoiceIsStoredAndRestored() async {
    let rig = Rig()
    defer { rig.cleanUp() }
    rig.preferred = ["en-GB", "ru-RU"]
    let first = rig.subtitles()
    first.setSwitch(true)
    await until { !first.targets.isEmpty }
    #expect(first.choice == SubtitleChoice(source: .language(english), target: russian))
    let picked = SubtitleChoice(source: .detect, target: german)
    _ = await first.choose(picked)
    #expect(rig.defaults.string(forKey: sourceKey) == SubtitleLanguages.encode(source: .detect))
    #expect(rig.defaults.string(forKey: targetKey) == SubtitleLanguages.encode(target: german))
    await rig.stop(first)
    let second = rig.subtitles()
    second.setSwitch(true)
    await until { !second.targets.isEmpty }
    #expect(second.choice == picked)
    await rig.stop(second)
  }

  @Test func aPickedSupportedPairAsksForAPrompt() async {
    let rig = Rig()
    defer { rig.cleanUp() }
    rig.probe.with { $0.statuses = ["en>de": .supported] }
    let subtitles = rig.subtitles()
    let picked = await subtitles.choose(
      SubtitleChoice(source: .language(english), target: german))
    #expect(picked == SubtitlePair(source: english, target: german))
    let detected = await subtitles.choose(SubtitleChoice(source: .detect, target: german))
    #expect(detected == SubtitlePair(source: english, target: german))
    #expect(
      await subtitles.choose(SubtitleChoice(source: .language(english), target: russian)) == nil)
    #expect(await subtitles.choose(SubtitleChoice(source: .language(english), target: nil)) == nil)
  }

  @Test func theRestoredPairIsOfferedWithoutAPick() async {
    let rig = Rig()
    defer { rig.cleanUp() }
    rig.preferred = ["ru-RU"]
    rig.probe.with { $0.statuses = ["en>ru": .supported] }
    let subtitles = rig.subtitles()
    #expect(await subtitles.downloadOffer() == SubtitlePair(source: english, target: russian))
    #expect(rig.defaults.object(forKey: targetKey) == nil)
  }

  @Test func theStoredChoiceIsOfferedNotTheSystemLanguage() async {
    let rig = Rig()
    defer { rig.cleanUp() }
    rig.preferred = ["ru-RU"]
    rig.defaults.set(SubtitleLanguages.encode(source: .detect), forKey: sourceKey)
    rig.defaults.set(SubtitleLanguages.encode(target: german), forKey: targetKey)
    rig.probe.with { $0.statuses = ["en>de": .supported, "en>ru": .supported] }
    let subtitles = rig.subtitles()
    #expect(await subtitles.downloadOffer() == SubtitlePair(source: english, target: german))
  }

  @Test func aDownloadedOrUntranslatedPairIsNotOffered() async {
    let rig = Rig()
    defer { rig.cleanUp() }
    rig.preferred = ["ru-RU"]
    #expect(await rig.subtitles().downloadOffer() == nil)
    rig.probe.with { $0.statuses = ["en>ru": .supported] }
    rig.defaults.set(SubtitleLanguages.encode(target: nil), forKey: targetKey)
    #expect(await rig.subtitles().downloadOffer() == nil)
  }

  private func missingGerman(_ rig: Rig) async -> LiveSubtitles {
    rig.defaults.set(true, forKey: enabledKey)
    rig.defaults.set(SubtitleLanguages.encode(target: german), forKey: targetKey)
    rig.defaults.set(true, forKey: mineKey)
    rig.probe.with { $0.statuses = ["en>de": .supported] }
    let subtitles = rig.subtitles()
    subtitles.launched()
    subtitles.recordingChanged(true)
    await rig.listen()
    rig.probe.say("One.")
    await rig.listen()
    #expect(subtitles.missing == SubtitlePair(source: english, target: german))
    return subtitles
  }

  @Test func theOfferGoesOnceTheLanguageIsDownloaded() async {
    let rig = Rig()
    defer { rig.cleanUp() }
    let subtitles = await missingGerman(rig)
    await subtitles.languagePrepared()
    #expect(subtitles.missing == SubtitlePair(source: english, target: german))
    rig.probe.with { $0.statuses = [:] }
    await subtitles.languagePrepared()
    #expect(subtitles.missing == nil)
    rig.probe.sayMine("Mine.")
    await rig.listen()
    #expect(subtitles.lines.map(\.text) == ["One.", "de:Mine."])
    #expect(subtitles.missing == nil)
    await rig.stop(subtitles)
  }

  @Test func aNewChoiceTakesTheOldOfferAway() async {
    let rig = Rig()
    defer { rig.cleanUp() }
    let subtitles = await missingGerman(rig)
    _ = await subtitles.choose(SubtitleChoice(source: .language(english), target: russian))
    #expect(subtitles.missing == nil)
    await rig.stop(subtitles)
  }

  @Test func aChoiceReachesTheRunningSubtitles() async {
    let rig = Rig()
    defer { rig.cleanUp() }
    rig.defaults.set(true, forKey: enabledKey)
    let subtitles = rig.subtitles()
    subtitles.launched()
    await rig.untilSleeping()
    rig.probe.say("One.")
    await rig.listen()
    _ = await subtitles.choose(SubtitleChoice(source: .language(english), target: german))
    rig.probe.say("Two.")
    await rig.listen()
    #expect(subtitles.lines.map(\.text) == ["One.", "de:Two."])
    await rig.stop(subtitles)
  }

  @Test func aPickWithAHungStatusReadIsBounded() async {
    let rig = Rig()
    defer { rig.cleanUp() }
    let hung = ManualSleeper()
    var environment = rig.environment()
    environment.status = { _, _ in
      try? await hung.sleep(for: .seconds(60))
      return .supported
    }
    let subtitles = LiveSubtitles(environment)
    let pick = Task {
      await subtitles.choose(SubtitleChoice(source: .language(english), target: german))
    }
    await until { hung.sleeping > 0 }
    for _ in 0..<100 where !rig.sleeper.sleeping(for: .seconds(1)) { await Task.yield() }
    let bounded = rig.sleeper.sleeping(for: .seconds(1))
    #expect(bounded)
    (bounded ? rig.sleeper : hung).fire()
    #expect(await pick.value == nil)
    hung.fire()
  }

  @Test func aSourcePickStoresOnlyTheSource() async {
    let rig = Rig()
    defer { rig.cleanUp() }
    let subtitles = rig.subtitles()
    _ = await subtitles.choose(SubtitleChoice(source: .detect, target: nil))
    #expect(rig.defaults.string(forKey: sourceKey) == SubtitleLanguages.encode(source: .detect))
    #expect(rig.defaults.object(forKey: targetKey) == nil)
  }

  @Test func anEmptyLanguageListIsReadAgain() async {
    let rig = Rig()
    defer { rig.cleanUp() }
    rig.model.ready = false
    rig.model.claimed = true
    rig.probe.with { $0.emptyIdentifierReads = 1 }
    let subtitles = rig.subtitles()
    subtitles.setSwitch(true)
    await until { rig.probe.with { $0.identifierReads } == 1 }
    for _ in 0..<100 { await Task.yield() }
    #expect(subtitles.targets.isEmpty)
    subtitles.setSwitch(false)
    subtitles.setSwitch(true)
    await until { !subtitles.targets.isEmpty }
    #expect(rig.probe.with { $0.identifierReads } == 2)
    await rig.stop(subtitles)
  }

  @Test func theLanguagesAreNamedWhenRead() async {
    let rig = Rig()
    defer { rig.cleanUp() }
    rig.model.ready = false
    rig.model.claimed = true
    let subtitles = rig.subtitles()
    subtitles.setSwitch(true)
    await until { !subtitles.targets.isEmpty }
    #expect(subtitles.targets.map(\.name) == ["English", "German", "Russian"])
    #expect(subtitles.sources.map(\.language) == [english, german, russian])
    await rig.stop(subtitles)
  }

  @Test func aNewPickCancelsTheOldOne() async {
    let rig = Rig()
    defer { rig.cleanUp() }
    rig.probe.with { $0.statuses = ["en>de": .supported, "en>ru": .supported] }
    let subtitles = rig.subtitles()
    let first = subtitles.pick(SubtitleChoice(source: .language(english), target: german))
    let second = subtitles.pick(SubtitleChoice(source: .language(english), target: russian))
    #expect(await first.value == nil)
    #expect(await second.value?.target == russian)
    #expect(subtitles.choice.target == russian)
  }

  @Test func aPreparationFailureIsLoggedOncePerRun() async {
    let rig = Rig()
    defer { rig.cleanUp() }
    let subtitles = rig.subtitles()
    subtitles.preparationFailed(CancellationError())
    subtitles.preparationFailed(NSError(domain: NSCocoaErrorDomain, code: 4))
    subtitles.preparationFailed(NSError(domain: NSCocoaErrorDomain, code: 5))
    #expect(rig.failures == ["step=prepare code=4"])
    subtitles.setSwitch(true)
    subtitles.preparationFailed(NSError(domain: NSCocoaErrorDomain, code: 5))
    #expect(rig.failures == ["step=prepare code=4", "step=prepare code=5"])
    await rig.stop(subtitles)
  }

  @Test func noLanguageListAtInstall() async {
    let rig = Rig()
    defer { rig.cleanUp() }
    rig.defaults.set(true, forKey: enabledKey)
    rig.model.ready = false
    rig.model.claimed = true
    let subtitles = LiveSubtitles()
    subtitles.install(rig.environment())
    subtitles.pipelineStarted(rig.fanout)
    #expect(rig.probe.with { $0.identifierReads } == 0)
    subtitles.launched()
    await until { !subtitles.targets.isEmpty }
    #expect(Set(subtitles.targets.map(\.language.code)) == ["de", "en", "ru"])
    #expect(rig.probe.with { $0.loads } == 0)
    rig.model.claimed = false
    rig.model.ready = true
    await rig.listen()
    #expect(rig.probe.with { $0.loads } == 1)
    #expect(rig.probe.with { $0.identifierReads } == 1)
    await rig.stop(subtitles)
  }
}

@MainActor
@Suite("Live subtitles fetch with their own downloader", .timeLimit(.minutes(1)))
struct LiveSubtitlesWiringTests {
  @Test func installingCreatesNothing() throws {
    let delegate = VoculaAppDelegate()
    delegate.installSubtitles(into: LiveSubtitles(), isSecondCopy: false)
    let services = try #require(delegate.subtitleServices)
    #expect(services.downloaders.isEmpty)
    #expect(services.translator == nil)
  }

  @Test func subtitlesNeverUseDictationsDownloader() throws {
    let delegate = VoculaAppDelegate()
    delegate.installSubtitles(into: LiveSubtitles(), isSecondCopy: false)
    let services = try #require(delegate.subtitleServices)
    let downloader = services.fetcher(of: .parakeetUltra)
    #expect(downloader !== delegate.downloader)
    #expect(services.fetcher(of: .parakeetUltra) === downloader)
    #expect(downloader.store.descriptors.map(\.id) == [.parakeetUltra, .liveDiarizer])
  }

  @Test func theSpeakerModelHasItsOwnDownloader() throws {
    let delegate = VoculaAppDelegate()
    delegate.installSubtitles(into: LiveSubtitles(), isSecondCopy: false)
    let services = try #require(delegate.subtitleServices)
    let downloader = services.fetcher(of: .liveDiarizer)
    #expect(downloader !== delegate.downloader)
    #expect(downloader !== services.fetcher(of: .parakeetUltra))
    #expect(services.fetcher(of: .liveDiarizer) === downloader)
  }

  @Test func aFailedSubtitlesFetchIsLoggedWithoutDictationsDownloader() throws {
    let delegate = VoculaAppDelegate()
    var lines: [(String, String)] = []
    delegate.downloader.diagnose = { lines.append(($0, $1)) }
    delegate.installSubtitles(into: LiveSubtitles(), isSecondCopy: false)
    let downloader = try #require(delegate.subtitleServices).fetcher(of: .parakeetUltra)
    let diagnose = try #require(downloader.diagnose)
    diagnose("model.download", "outcome=failed model=parakeetUltra")
    #expect(lines.isEmpty)
  }

  @Test func theSubtitlesFetchIsWantedOnlyWhileTheyRun() async throws {
    let rig = Rig()
    defer { rig.cleanUp() }
    rig.model.ready = false
    rig.model.claimed = true
    let subtitles = LiveSubtitles()
    subtitles.install(rig.environment())
    let delegate = VoculaAppDelegate()
    delegate.installSubtitles(into: subtitles, isSecondCopy: false)
    let downloader = try #require(delegate.subtitleServices).fetcher(of: .parakeetUltra)
    let speakers = try #require(delegate.subtitleServices).fetcher(of: .liveDiarizer)
    #expect(!downloader.isWanted(.parakeetUltra))
    subtitles.showSpeakers(true)
    #expect(!speakers.isWanted(.liveDiarizer))
    subtitles.setSwitch(true)
    #expect(downloader.isWanted(.parakeetUltra))
    #expect(speakers.isWanted(.liveDiarizer))
    subtitles.showSpeakers(false)
    #expect(!speakers.isWanted(.liveDiarizer))
    #expect(downloader.isWanted(.parakeetUltra))
    await rig.stop(subtitles)
    #expect(!downloader.isWanted(.parakeetUltra))
  }

  @Test func theMenuItemFollowsAProgrammaticChange() {
    let rig = Rig()
    defer { rig.cleanUp() }
    let subtitles = rig.subtitles()
    let changed = Mutex(false)
    withObservationTracking {
      _ = LiveSubtitlesMenuItem(subtitles: subtitles).body
    } onChange: {
      changed.withLock { $0 = true }
    }
    subtitles.setSwitch(true)
    #expect(changed.withLock { $0 })
  }

  @Test func theyLeaveParakeetToDictationsOwnDownloadAndWarmUp() async {
    let store = ModelStore(
      directory: FileManager.default.temporaryDirectory
        .appendingPathComponent("vocula-none-\(UUID().uuidString)"),
      fileSystem: SystemModelFileSystem(),
      manifest: [.parakeetUltra, .liveDiarizer].map(ModelManifest.descriptor(for:)))
    let services = SubtitleServices { _ in fatalError("nothing is fetched here") }
    var (fetching, warmedUp) = (true, 0)
    let environment = LiveSubtitles.Environment.live(
      services: services, store: store, dictationMayFetch: { fetching },
      dictationWarmUp: { warmedUp += 1 }, panel: { nil }, log: { nil })
    #expect(environment.model.claimedElsewhere())
    fetching = false
    #expect(!environment.model.claimedElsewhere())
    _ = try? await environment.loadRecognizer()
    #expect(warmedUp == 1)
  }

  @Test func eachModelIsReadyOnItsOwn() throws {
    let store = ModelStore(
      directory: FileManager.default.temporaryDirectory
        .appendingPathComponent("vocula-ready-\(UUID().uuidString)"),
      fileSystem: SystemModelFileSystem(),
      manifest: [.parakeetUltra, .liveDiarizer].map(ModelManifest.descriptor(for:)))
    defer { try? FileManager.default.removeItem(at: store.directory) }
    let environment = LiveSubtitles.Environment.live(
      services: SubtitleServices { _ in fatalError("nothing is fetched here") }, store: store,
      dictationMayFetch: { false }, dictationWarmUp: {}, panel: { nil }, log: { nil })
    #expect(!environment.speakerModel.ready())
    for name in ModelManifest.descriptor(for: .liveDiarizer).contents {
      try FileManager.default.createDirectory(
        at: store.url(for: .liveDiarizer).appendingPathComponent(name),
        withIntermediateDirectories: true)
    }
    #expect(environment.speakerModel.ready())
    #expect(!environment.model.ready())
  }

  @Test func theSubtitlesFollowTheirDownloadersWait() async {
    let store = ModelStore(
      directory: FileManager.default.temporaryDirectory, fileSystem: SystemModelFileSystem(),
      manifest: [.parakeetUltra, .liveDiarizer].map(ModelManifest.descriptor(for:)))
    let downloader = ModelDownloader(
      store: store, requiredModels: { [.parakeetUltra] }, isWanted: { _ in true },
      isSecondCopy: true, claims: ModelClaims())
    let environment = LiveSubtitles.Environment.live(
      services: SubtitleServices { _ in downloader }, store: store, dictationMayFetch: { false },
      dictationWarmUp: {}, panel: { nil }, log: { nil })
    var seen: [String] = []
    let progress = environment.model.follow { seen.append("\($0 ?? -1) \($1)") }
    let task = downloader.automaticSession.downloadTask(
      with: URL(string: "https://test.invalid/parakeet.zip")!)
    downloader.urlSession(downloader.automaticSession, taskIsWaitingForConnectivity: task)
    await until { seen.last == "-1.0 true" }
    progress.cancel()
    #expect(seen.first == "-1.0 false")
  }
}

@MainActor
@Suite("Subtitle text size")
struct LiveSubtitlesTextSizeTests {
  private let key = "meeting.subtitles.textSize"

  @Test func theTextSizeStepsAndIsRemembered() {
    let rig = Rig()
    defer { rig.cleanUp() }
    let subtitles = rig.subtitles()
    #expect(subtitles.textSize == 15)
    subtitles.resize(larger: true)
    #expect(subtitles.textSize == 17)
    #expect(rig.defaults.double(forKey: key) == 17)
    #expect(rig.subtitles().textSize == 17)
    rig.defaults.set(34.0, forKey: key)
    let largest = rig.subtitles()
    largest.resize(larger: true)
    #expect(largest.textSize == 34)
    largest.resize(larger: false)
    #expect(largest.textSize == 28)
  }

  @Test func aSecondCopyStoresNoTextSize() {
    let rig = Rig()
    defer { rig.cleanUp() }
    let subtitles = rig.subtitles(isSecondCopy: true)
    subtitles.resize(larger: true)
    #expect(subtitles.textSize == 17)
    #expect(rig.defaults.object(forKey: key) == nil)
  }
}

@MainActor
@Suite("The subtitles panel follows new lines", .serialized, .timeLimit(.minutes(2)))
struct SubtitlesFollowTests {
  @Test func newLinesStayInView() async {
    let rig = Rig()
    defer { rig.cleanUp() }
    let (subtitles, panel) = await shown(rig)
    defer { panel.hide() }
    for number in 1...25 {
      await say(number, rig, subtitles)
      let gap = await gap(panel)
      #expect(gap <= 1, "line \(number): \(gap) pt above the bottom")
    }
    await rig.stop(subtitles)
  }

  @Test func resizingKeepsTheNewestLineInView() async {
    let rig = Rig()
    defer { rig.cleanUp() }
    let (subtitles, panel) = await shown(rig)
    defer { panel.hide() }
    for number in 1...15 {
      await say(number, rig, subtitles)
      _ = await gap(panel)
    }
    subtitles.resize(larger: true)
    #expect(await gap(panel) <= 1, "larger text")
    panel.setContentSize(NSSize(width: 320, height: 200))
    #expect(await gap(panel) <= 1, "smaller panel")
    await say(16, rig, subtitles)
    #expect(await gap(panel) <= 1, "the line after")
    await rig.stop(subtitles)
  }

  @Test func theHistoryLimitKeepsFollowing() async {
    let rig = Rig()
    defer { rig.cleanUp() }
    let (subtitles, panel) = await shown(rig)
    defer { panel.hide() }
    for number in 1...505 {
      await say(number, rig, subtitles)
      if number > 500 { #expect(await gap(panel) <= 1, "line \(number)") }
    }
    #expect(subtitles.lines.count == 500)
    await rig.stop(subtitles)
  }

  @Test func namesArrivingAndGoingKeepFollowing() async {
    let rig = Rig()
    defer { rig.cleanUp() }
    let (subtitles, panel) = await shown(rig)
    defer { panel.hide() }
    subtitles.showSpeakers(true)
    await subtitles.naming?.value
    for number in 1...25 {
      await say(number, rig, subtitles)
      while subtitles.lines.last?.speaker == nil, !Task.isCancelled { await rig.listen() }
      #expect(await gap(panel) <= 1, "line \(number)")
    }
    subtitles.showSpeakers(false)
    #expect(subtitles.lines.allSatisfy { $0.speaker == nil })
    #expect(await gap(panel) <= 1, "after the names went")
    await say(26, rig, subtitles)
    #expect(await gap(panel) <= 1, "the line after")
    await rig.stop(subtitles)
  }

  private static func text(_ number: Int) -> String {
    "Line \(number)" + String(repeating: " word", count: number % 7 * 3) + "."
  }

  private func shown(_ rig: Rig) async -> (LiveSubtitles, SubtitlesPanel) {
    let subtitles = rig.subtitles()
    subtitles.pipelineStarted(rig.fanout)
    subtitles.setSwitch(true)
    await rig.untilSleeping()
    let panel = SubtitlesPanel(isSecondCopy: true)
    panel.show(subtitles)
    return (subtitles, panel)
  }

  private func say(_ number: Int, _ rig: Rig, _ subtitles: LiveSubtitles) async {
    rig.probe.say(Self.text(number))
    await rig.tick()
    #expect(subtitles.lines.last?.text == Self.text(number))
  }

  private func gap(_ panel: SubtitlesPanel) async -> CGFloat {
    guard let scroll = panel.contentView.flatMap(Self.scrollView),
      let document = scroll.documentView
    else {
      Issue.record("the panel shows no scroll view")
      return .infinity
    }
    try? await Task.sleep(for: .milliseconds(100))
    let clip = scroll.contentView
    var gap = CGFloat.infinity
    var last: [CGFloat] = []
    var stable = 0
    let deadline = ContinuousClock.now + .seconds(2)
    while !(stable >= 3 && gap <= 1), ContinuousClock.now < deadline {
      try? await Task.sleep(for: .milliseconds(20))
      let now = [clip.bounds.origin.y, document.frame.height]
      stable = now == last ? stable + 1 : 0
      last = now
      let bottom = max(
        -clip.contentInsets.top,
        document.frame.height + clip.contentInsets.bottom - clip.bounds.height)
      gap = bottom - clip.bounds.origin.y
    }
    return gap
  }

  private static func scrollView(_ view: NSView) -> NSScrollView? {
    if let scroll = view as? NSScrollView { return scroll }
    return view.subviews.lazy.compactMap(scrollView).first
  }
}
