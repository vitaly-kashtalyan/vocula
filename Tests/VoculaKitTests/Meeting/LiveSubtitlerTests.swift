import Foundation
import Testing

@testable import VoculaKit

private func sound(_ seconds: Double, level: Int16 = 3_000) -> MeetingRun {
  MeetingRun(start: 0, samples: Array(repeating: level, count: Int((seconds * 16_000).rounded())))
}

private func said(_ text: String, ending end: Double) -> TimedText {
  TimedText(start: max(0, end - 0.4), end: end, text: text)
}

final class SubtitleRig: @unchecked Sendable {
  enum Answer {
    case status(SubtitleAvailability)
    case unknown
    case hang
  }
  enum Reply {
    case error(any Error)
    case hang
  }

  struct State {
    var queued: [[MeetingRun]] = []
    var queuedMine: [[MeetingRun]] = []
    var mineShift: UInt64 = 3_600_000_000_000
    var starts = 0
    var peaks: [Float] = []
    var drains = 0
    var dictating = false
    var dictateOnPass = false
    var dictateOnMineDrain = false
    var passes: [Result<[TimedText], any Error>] = []
    var heard: [Int] = []
    var pinned: [LanguageSelection] = []
    var loads = 0
    var drainsAtLoad: [Int] = []
    var loadError: (any Error)?
    weak var recognizer: SubtitleRecognizer?
    var updates: [SubtitleUpdate] = []
    var answers: [Answer] = []
    var asked = 0
    var replies: [Reply] = []
    var translated: [String] = []
    var discarded: [String] = []
    var detections: [String?] = []
    var cancelled: [String] = []
    var logging = true
    var instant = ContinuousClock.now
  }

  static let languages = SubtitleLanguages.collapse(["de", "en", "pl", "ru"])
  static let english = SubtitleChoice(source: .language(SubtitleLanguages.english), target: nil)
  static let toGerman = SubtitleChoice(
    source: .language(SubtitleLanguages.english), target: SubtitleLanguage(identifier: "de"))

  static func pair(_ source: String, _ target: String) -> SubtitlePair {
    SubtitlePair(
      source: SubtitleLanguage(identifier: source)!, target: SubtitleLanguage(identifier: target)!)
  }

  let ticks = TestClock()
  let timers = TestClock()
  let hung = Gate()
  let translating = Latch()
  let asking = Latch()
  let log = DiagnosticLog(
    fileURL: meetingTemporaryDirectory().appendingPathComponent("diagnostics.json"))
  private let lock = NSLock()
  private var state = State()

  func with<T>(_ body: (inout State) throws -> T) rethrows -> T {
    try lock.withLock { try body(&state) }
  }

  var updates: [SubtitleUpdate] { with { $0.updates } }

  var lines: [SubtitleLine] {
    updates.compactMap { if case .line(let line) = $0 { line } else { nil } }
  }

  var pendings: [Bool] {
    updates.compactMap { if case .pending(let pending) = $0 { pending } else { nil } }
  }

  var statuses: [SubtitleStatus?] {
    updates.compactMap { if case .status(let status) = $0 { .some(status) } else { nil } }
  }

  var names: [SubtitleName] {
    updates.flatMap { update -> [SubtitleName] in
      if case .named(let names) = update { names } else { [] }
    }
  }

  var namesFailures: [Int] {
    updates.compactMap { if case .namesFailed(let code) = $0 { code } else { nil } }
  }

  func pass(_ seconds: Double) { with { $0.instant += .seconds(seconds) } }

  var missing: [SubtitlePair?] {
    updates.compactMap {
      if case .needsTranslationLanguage(let pair) = $0 { .some(pair) } else { nil }
    }
  }

  var failures: [String] {
    log.recent(100).reversed().filter { $0.kind == "subtitles.failed" }.map(\.detail)
  }

  func hear(_ runs: MeetingRun...) { with { $0.queued.append(runs) } }

  func say(_ text: String, level: Int16 = 3_000) {
    with {
      $0.queued.append([sound(1, level: level), sound(0.5, level: 0)])
      $0.passes.append(.success([said(text, ending: 0.9)]))
    }
  }

  func sayMine(_ text: String) {
    with {
      $0.queuedMine.append([sound(1), sound(0.5, level: 0)])
      $0.passes.append(.success([said(text, ending: 0.9)]))
    }
  }

  func fail(code: Int = -50) {
    with {
      $0.queued.append([sound(1.5)])
      $0.passes.append(.failure(NSError(domain: NSOSStatusErrorDomain, code: code)))
    }
  }

  func subtitler(_ choice: SubtitleChoice = english, showsMine: Bool = false) -> LiveSubtitler {
    let ticks = ticks
    let timers = timers
    return LiveSubtitler(
      .init(
        drain: { self.drain() },
        drainMine: { self.drainMine() },
        loadRecognizer: { try self.load() },
        translate: { try await self.translate($0, from: $1, to: $2) },
        discard: { source, target in
          self.with { $0.discarded.append("\(source.code)>\(target.code)") }
        },
        status: { _, _ in await self.status() },
        detect: { _ in self.with { $0.detections.isEmpty ? nil : $0.detections.removeFirst() } },
        dictationActive: { self.with { $0.dictating } },
        dictationStarts: { self.with { $0.starts } },
        languages: Self.languages,
        sleep: { try await ($0 == .milliseconds(300) ? ticks : timers).sleep(for: $0) },
        clock: { self.with { $0.instant } },
        publish: { update in self.with { $0.updates.append(update) } },
        log: { [log] in self.with { $0.logging } ? log : nil }),
      choice: choice, showsMine: showsMine)
  }

  func start(_ subtitler: LiveSubtitler) async -> Task<Void, Never> {
    let task = Task { await subtitler.run() }
    await ticks.untilSleeping()
    return task
  }

  func tick() async {
    await ticks.untilSleeping()
    ticks.advance(by: .milliseconds(300))
    await ticks.untilSleeping()
  }

  func stop(_ task: Task<Void, Never>) async {
    task.cancel()
    await task.value
    hung.open()
  }

  fileprivate func recognized(_ samples: [Float], _ languages: LanguageSelection) throws
    -> [TimedText]
  {
    try with { state in
      state.heard.append(samples.count)
      state.pinned.append(languages)
      state.peaks.append(PCMSamples.peak(samples))
      if state.dictateOnPass {
        state.dictating = true
        state.starts += 1
      }
      return try state.passes.isEmpty ? [] : state.passes.removeFirst().get()
    }
  }

  private func drainMine() -> [MeetingRun] {
    with { state in
      if state.dictateOnMineDrain { state.starts += 1 }
      let runs = state.queuedMine.isEmpty ? [] : state.queuedMine.removeFirst()
      return runs.map { MeetingRun(start: $0.start + state.mineShift, samples: $0.samples) }
    }
  }

  private func drain() -> [MeetingRun] {
    with { state in
      state.drains += 1
      return state.queued.isEmpty ? [] : state.queued.removeFirst()
    }
  }

  private func load() throws -> any MeetingRecognizing {
    try with { state in
      state.loads += 1
      state.drainsAtLoad.append(state.drains)
      if let error = state.loadError { throw error }
      let made = SubtitleRecognizer(self)
      state.recognizer = made
      return made
    }
  }

  private func status() async -> SubtitleAvailability? {
    let answer = with { state -> Answer in
      state.asked += 1
      return state.answers.isEmpty ? .status(.installed) : state.answers.removeFirst()
    }
    switch answer {
    case .status(let status): return status
    case .unknown: return nil
    case .hang:
      asking.open()
      await hang("status")
      return .installed
    }
  }

  private func translate(
    _ text: String, from source: SubtitleLanguage, to target: SubtitleLanguage
  ) async throws -> String {
    let reply = with { state -> Reply? in
      state.translated.append("\(source.code)>\(target.code) \(text)")
      return state.replies.isEmpty ? nil : state.replies.removeFirst()
    }
    switch reply {
    case nil: return "\(target.code):\(text)"
    case .error(let error)?: throw error
    case .hang?:
      translating.open()
      await hang("translate")
      return text
    }
  }

  private func hang(_ name: String) async {
    await withTaskCancellationHandler {
      await hung.wait()
    } onCancel: {
      self.with { $0.cancelled.append(name) }
    }
  }
}

final class SubtitleRecognizer: MeetingRecognizing, @unchecked Sendable {
  private let rig: SubtitleRig

  init(_ rig: SubtitleRig) { self.rig = rig }

  func recognize(_ samples: [Float], languages: LanguageSelection) async throws -> [TimedText] {
    try rig.recognized(samples, languages)
  }
}

@Suite(.timeLimit(.minutes(1))) struct LiveSubtitlerTests {
  @Test func aCaptureThatPausesMidSentenceEndsTheLineOnce() async {
    let rig = SubtitleRig()
    let run = await rig.start(rig.subtitler())
    rig.with {
      $0.queued.append([sound(1.5)])
      $0.passes = Array(repeating: .success([said("And then we", ending: 1.4)]), count: 20)
    }
    await rig.tick()
    #expect(rig.lines.isEmpty)
    for _ in 0..<10 { await rig.tick() }
    #expect(rig.lines.map(\.text) == ["And then we"])
    #expect(rig.pendings == [true, false])
    #expect(rig.with { $0.heard } == [24_000, 24_000])
    rig.hear(sound(2))
    await rig.tick()
    #expect(rig.with { $0.heard.last } == 32_000)
    await rig.stop(run)
  }

  @Test func oneEmptyDrainNeitherEndsALineNorRepeatsAPass() async {
    let rig = SubtitleRig()
    let run = await rig.start(rig.subtitler())
    rig.with {
      $0.queued = [[sound(1.5)], [], [sound(0.5)]]
      $0.passes = Array(repeating: .success([said("And then we", ending: 1.4)]), count: 20)
    }
    for _ in 0..<3 { await rig.tick() }
    #expect(rig.lines.isEmpty)
    #expect(rig.with { $0.heard } == [24_000, 32_000])
    await rig.stop(run)
  }

  @Test func aLoadWaitsWhileDictating() async {
    let rig = SubtitleRig()
    rig.with { $0.dictating = true }
    let run = await rig.start(rig.subtitler())
    await rig.tick()
    #expect(rig.with { $0.loads } == 0)
    #expect(rig.with { $0.drains } == 0)
    rig.with { $0.dictating = false }
    await rig.tick()
    #expect(rig.with { $0.loads } == 1)
    await rig.stop(run)
  }

  @Test func aLoadFailureStopsWithModelFailed() async {
    let rig = SubtitleRig()
    rig.with { $0.loadError = NSError(domain: NSCocoaErrorDomain, code: 260) }
    await rig.subtitler().run()
    #expect(rig.updates == [.status(.modelFailed)])
    #expect(rig.failures == ["step=load code=260"])
    #expect(rig.with { $0.loads } == 1)
    #expect(rig.with { $0.drains } == 0)
  }

  @Test func staleAudioIsDiscardedAfterLoad() async {
    let rig = SubtitleRig()
    rig.hear(sound(5))
    let run = await rig.start(rig.subtitler())
    #expect(rig.with { $0.drainsAtLoad } == [0])
    #expect(rig.with { $0.drains } == 1)
    rig.say("Fresh.")
    await rig.tick()
    #expect(rig.with { $0.heard } == [24_000])
    #expect(rig.lines.map(\.text) == ["Fresh."])
    await rig.stop(run)
  }

  @Test func passesWaitWhileDictating() async {
    let rig = SubtitleRig()
    let run = await rig.start(rig.subtitler())
    rig.say("Later.")
    rig.with { $0.dictating = true }
    await rig.tick()
    await rig.tick()
    #expect(rig.with { $0.drains } == 1)
    #expect(rig.with { $0.heard }.isEmpty)
    rig.with { $0.dictating = false }
    await rig.tick()
    #expect(rig.lines.map(\.text) == ["Later."])
    await rig.stop(run)
  }

  @Test func neverRecognisesUnderOneSecond() async {
    let rig = SubtitleRig()
    let run = await rig.start(rig.subtitler())
    rig.hear(sound(0.9))
    await rig.tick()
    #expect(rig.with { $0.heard }.isEmpty)
    rig.hear(sound(0.1))
    await rig.tick()
    #expect(rig.with { $0.heard } == [16_000])
    await rig.stop(run)
  }

  @Test func anInaudibleBufferIsEmptiedWithoutAPass() async {
    let rig = SubtitleRig()
    let run = await rig.start(rig.subtitler())
    rig.hear(sound(1, level: 30))
    await rig.tick()
    #expect(rig.with { $0.heard }.isEmpty)
    rig.hear(sound(1))
    await rig.tick()
    #expect(rig.with { $0.heard } == [16_000])
    await rig.stop(run)
  }

  @Test func recognitionNeverPinsTheLanguage() async {
    let rig = SubtitleRig()
    let russian = SubtitleChoice(
      source: .language(SubtitleLanguage(identifier: "ru")!), target: nil)
    let run = await rig.start(rig.subtitler(russian))
    rig.say("Privet.")
    await rig.tick()
    #expect(rig.with { $0.pinned } == [.default])
    await rig.stop(run)
  }

  @Test func aFailedPassDoesNotStopTheLoop() async {
    let rig = SubtitleRig()
    let run = await rig.start(rig.subtitler())
    rig.fail()
    await rig.tick()
    rig.say("Still here.")
    await rig.tick()
    #expect(rig.with { $0.heard } == [24_000, 24_000])
    #expect(rig.lines.map(\.text) == ["Still here."])
    #expect(rig.failures == ["step=recognize code=-50"])
    await rig.stop(run)
  }

  @Test func threeFailuresPublishCannotRecogniseAndASuccessClearsIt() async {
    let rig = SubtitleRig()
    let run = await rig.start(rig.subtitler())
    rig.fail()
    await rig.tick()
    rig.fail()
    await rig.tick()
    #expect(rig.statuses.isEmpty)
    rig.fail()
    await rig.tick()
    #expect(rig.statuses == [.cannotRecognise])
    rig.fail()
    await rig.tick()
    #expect(rig.statuses == [.cannotRecognise])
    rig.say("Back.")
    await rig.tick()
    #expect(rig.statuses == [.cannotRecognise, nil])
    await rig.stop(run)
  }

  @Test func aCommitPublishesALineAndPending() async {
    let rig = SubtitleRig()
    let run = await rig.start(rig.subtitler())
    rig.with {
      $0.queued.append([sound(3)])
      $0.passes.append(.success([said("Hello.", ending: 1.0), said("there", ending: 2.9)]))
    }
    await rig.tick()
    #expect(rig.lines == [SubtitleLine(id: 0, text: "Hello.", marker: nil)])
    #expect(rig.pendings == [true])
    rig.hear(sound(0.5, level: 0))
    await rig.tick()
    #expect(rig.pendings == [true, false])
    #expect(rig.with { $0.heard } == [48_000, 40_000])
    await rig.stop(run)
  }

  @Test func cancellationEndsRunAndReleasesTheRecognizer() async {
    let rig = SubtitleRig()
    let subtitler = rig.subtitler()
    let run = await rig.start(subtitler)
    #expect(rig.with { $0.recognizer } != nil)
    run.cancel()
    await run.value
    #expect(rig.with { $0.recognizer } == nil)
    await subtitler.choose(SubtitleRig.english)
  }

  @Test func commitsTranslateThenPublishInOrder() async {
    let rig = SubtitleRig()
    let run = await rig.start(rig.subtitler(SubtitleRig.toGerman))
    rig.say("One.")
    await rig.tick()
    rig.say("Two.")
    await rig.tick()
    #expect(rig.with { $0.translated } == ["en>de One.", "en>de Two."])
    #expect(
      rig.updates == [
        .needsTranslationLanguage(nil), .line(SubtitleLine(id: 0, text: "de:One.", marker: nil)),
        .needsTranslationLanguage(nil), .line(SubtitleLine(id: 1, text: "de:Two.", marker: nil)),
      ])
    await rig.stop(run)
  }

  @Test func dontTranslateNeverReadsTheStatus() async {
    let rig = SubtitleRig()
    let run = await rig.start(rig.subtitler())
    rig.say("One.")
    await rig.tick()
    #expect(rig.with { $0.asked } == 0)
    #expect(rig.with { $0.translated }.isEmpty)
    #expect(rig.lines == [SubtitleLine(id: 0, text: "One.", marker: nil)])
    #expect(rig.missing == [nil])
    await rig.stop(run)
  }

  @Test func sameLanguageNeverTranslates() async {
    let rig = SubtitleRig()
    let austrian = SubtitleChoice(
      source: .language(SubtitleLanguage(identifier: "de-AT")!),
      target: SubtitleLanguage(identifier: "de"))
    let run = await rig.start(rig.subtitler(austrian))
    rig.say("Eins.")
    await rig.tick()
    #expect(rig.with { $0.asked } == 0)
    #expect(rig.with { $0.translated }.isEmpty)
    #expect(rig.lines == [SubtitleLine(id: 0, text: "Eins.", marker: nil)])
    await rig.stop(run)
  }

  @Test func notDownloadedMarksTheLineAndRaisesTheFooter() async {
    let rig = SubtitleRig()
    rig.with { $0.answers = [.status(.supported)] }
    let run = await rig.start(rig.subtitler(SubtitleRig.toGerman))
    rig.say("One.")
    await rig.tick()
    #expect(rig.lines == [SubtitleLine(id: 0, text: "One.", marker: .notDownloaded)])
    #expect(rig.missing == [SubtitleRig.pair("en", "de")])
    #expect(rig.with { $0.translated }.isEmpty)
    await rig.stop(run)
  }

  @Test func anUnsupportedPairMarksTheLine() async {
    let rig = SubtitleRig()
    rig.with { $0.answers = [.status(.unsupported)] }
    let run = await rig.start(rig.subtitler(SubtitleRig.toGerman))
    rig.say("One.")
    await rig.tick()
    #expect(rig.lines == [SubtitleLine(id: 0, text: "One.", marker: .unsupported)])
    #expect(rig.missing == [nil])
    #expect(rig.with { $0.translated }.isEmpty)
    await rig.stop(run)
  }

  @Test func theFooterClearsAtTheFirstInstalledLine() async {
    let rig = SubtitleRig()
    rig.with { $0.answers = [.status(.supported), .status(.installed)] }
    let run = await rig.start(rig.subtitler(SubtitleRig.toGerman))
    rig.say("One.")
    await rig.tick()
    rig.say("Two.")
    await rig.tick()
    #expect(rig.missing == [SubtitleRig.pair("en", "de"), nil])
    #expect(rig.lines.map(\.text) == ["One.", "de:Two."])
    await rig.stop(run)
  }

  @Test func aTranslationWaitsForADictationThatStartedAfterThePass() async {
    let rig = SubtitleRig()
    rig.with { $0.dictateOnPass = true }
    let run = await rig.start(rig.subtitler(SubtitleRig.toGerman))
    rig.say("One.")
    await rig.tick()
    #expect(rig.with { $0.heard } == [24_000])
    #expect(rig.with { $0.asked } == 0)
    #expect(rig.with { $0.translated }.isEmpty)
    #expect(rig.lines.isEmpty)
    rig.with {
      $0.dictating = false
      $0.dictateOnPass = false
    }
    await rig.tick()
    #expect(rig.with { $0.translated } == ["en>de One."])
    #expect(rig.lines.map(\.text) == ["de:One."])
    await rig.stop(run)
  }

  @Test func aHungTranslationIsBoundedAndReplacesTheSession() async {
    let rig = SubtitleRig()
    rig.with { $0.replies = [.hang] }
    let run = await rig.start(rig.subtitler(SubtitleRig.toGerman))
    rig.say("One.")
    rig.ticks.advance(by: .milliseconds(300))
    await rig.translating.wait()
    await rig.timers.untilSleeping()
    rig.timers.advance(by: .milliseconds(2_999))
    #expect(rig.timers.parked == 1)
    rig.timers.advance(by: .milliseconds(1))
    await rig.ticks.untilSleeping()
    #expect(rig.lines == [SubtitleLine(id: 0, text: "One.", marker: .couldNotTranslate)])
    #expect(rig.with { $0.discarded } == ["en>de"])
    #expect(rig.with { $0.cancelled } == ["translate"])
    rig.say("Two.")
    await rig.tick()
    #expect(rig.lines.map(\.text) == ["One.", "de:Two."])
    await rig.stop(run)
  }

  @Test func aThrowingTranslationMarksTheLineAndReplacesTheSession() async {
    let rig = SubtitleRig()
    rig.with { $0.replies = [.error(NSError(domain: NSOSStatusErrorDomain, code: -42))] }
    let run = await rig.start(rig.subtitler(SubtitleRig.toGerman))
    rig.say("One.")
    await rig.tick()
    #expect(rig.lines == [SubtitleLine(id: 0, text: "One.", marker: .couldNotTranslate)])
    #expect(rig.with { $0.discarded } == ["en>de"])
    #expect(rig.failures == ["step=translate code=-42"])
    await rig.stop(run)
  }

  @Test func stoppingDuringATranslationIsNotAFailure() async {
    let rig = SubtitleRig()
    rig.with { $0.replies = [.hang] }
    let run = await rig.start(rig.subtitler(SubtitleRig.toGerman))
    rig.say("One.")
    rig.ticks.advance(by: .milliseconds(300))
    await rig.translating.wait()
    await rig.timers.untilSleeping()
    run.cancel()
    rig.timers.advance(by: .seconds(3))
    await run.value
    rig.hung.open()
    #expect(rig.lines.isEmpty)
    #expect(rig.with { $0.discarded }.isEmpty)
    #expect(rig.failures.isEmpty)
  }

  @Test func aCancellationErrorFromTheTranslatorIsAFailedTranslation() async {
    let rig = SubtitleRig()
    rig.with { $0.replies = [.error(CancellationError()), .error(CancellationError())] }
    let run = await rig.start(rig.subtitler(SubtitleRig.toGerman))
    for text in ["One.", "Two.", "Three."] {
      rig.say(text)
      await rig.tick()
    }
    #expect(
      rig.lines == [
        SubtitleLine(id: 0, text: "One.", marker: .couldNotTranslate),
        SubtitleLine(id: 1, text: "Two.", marker: .couldNotTranslate),
        SubtitleLine(id: 2, text: "de:Three.", marker: nil),
      ])
    #expect(rig.with { $0.discarded } == ["en>de", "en>de"])
    #expect(rig.failures == ["step=translate code=0"])
    await rig.stop(run)
  }

  @Test(arguments: [false, true])
  func aHungStatusReadIsBoundedToOneSecond(answeredBefore: Bool) async {
    let rig = SubtitleRig()
    rig.with { $0.answers = answeredBefore ? [.status(.installed), .hang] : [.hang] }
    let run = await rig.start(rig.subtitler(SubtitleRig.toGerman))
    if answeredBefore {
      rig.say("Zero.")
      await rig.tick()
    }
    rig.say("One.")
    rig.ticks.advance(by: .milliseconds(300))
    await rig.asking.wait()
    await rig.timers.untilSleeping()
    rig.timers.advance(by: .milliseconds(999))
    #expect(rig.timers.parked == 1)
    rig.timers.advance(by: .milliseconds(1))
    await rig.ticks.untilSleeping()
    let expected =
      answeredBefore
      ? SubtitleLine(id: 1, text: "de:One.", marker: nil)
      : SubtitleLine(id: 0, text: "One.", marker: .couldNotTranslate)
    #expect(rig.lines.last == expected)
    #expect(rig.with { $0.cancelled } == ["status"])
    #expect(rig.with { $0.translated } == (answeredBefore ? ["en>de Zero.", "en>de One."] : []))
    await rig.stop(run)
  }

  @Test func anUnknownStatusIsNoAnswer() async {
    let rig = SubtitleRig()
    rig.with { $0.answers = [.unknown] }
    let run = await rig.start(rig.subtitler(SubtitleRig.toGerman))
    rig.say("One.")
    await rig.tick()
    #expect(rig.lines == [SubtitleLine(id: 0, text: "One.", marker: .couldNotTranslate)])
    #expect(rig.missing == [nil])
    #expect(rig.with { $0.translated }.isEmpty)
    await rig.stop(run)
  }

  @Test func theLogIsReadWhenAFailureHappens() async {
    let rig = SubtitleRig()
    rig.with { $0.logging = false }
    let run = await rig.start(rig.subtitler())
    rig.with { $0.logging = true }
    rig.fail()
    await rig.tick()
    #expect(rig.failures == ["step=recognize code=-50"])
    await rig.stop(run)
  }

  @Test func aChoiceChangeAppliesFromTheNextLine() async {
    let rig = SubtitleRig()
    let subtitler = rig.subtitler(SubtitleRig.toGerman)
    let run = await rig.start(subtitler)
    rig.say("One.")
    await rig.tick()
    await subtitler.choose(
      SubtitleChoice(
        source: .language(SubtitleLanguages.english), target: SubtitleLanguage(identifier: "pl")))
    rig.say("Two.")
    await rig.tick()
    #expect(rig.lines.map(\.text) == ["de:One.", "pl:Two."])
    #expect(rig.with { $0.translated } == ["en>de One.", "en>pl Two."])
    await rig.stop(run)
  }

  @Test func detectionUsesTheLastLanguageForShortLines() async {
    let rig = SubtitleRig()
    rig.with { $0.detections = ["pl", "ru", "pl"] }
    let detect = SubtitleChoice(source: .detect, target: SubtitleLanguage(identifier: "de"))
    let run = await rig.start(rig.subtitler(detect))
    let long = "This line is long enough to be classified."
    for text in ["Hi.", long, "Da."] {
      rig.say(text)
      await rig.tick()
    }
    #expect(rig.with { $0.translated } == ["en>de Hi.", "ru>de \(long)", "ru>de Da."])
    await rig.stop(run)
  }

  @Test func failuresAreLoggedOncePerRun() async {
    let rig = SubtitleRig()
    let refused = NSError(domain: NSOSStatusErrorDomain, code: -42)
    rig.with { $0.replies = [.error(refused), .error(refused)] }
    let run = await rig.start(rig.subtitler(SubtitleRig.toGerman))
    rig.fail()
    await rig.tick()
    rig.fail()
    await rig.tick()
    rig.say("One.")
    await rig.tick()
    rig.say("Two.")
    await rig.tick()
    #expect(rig.lines.map(\.marker) == [.couldNotTranslate, .couldNotTranslate])
    #expect(rig.with { $0.discarded } == ["en>de", "en>de"])
    #expect(rig.failures == ["step=recognize code=-50", "step=translate code=-42"])
    await rig.stop(run)
  }
}

@Suite(.timeLimit(.minutes(1))) struct MySpeechSubtitlerTests {
  private let long = "This line is long enough to be classified."

  @Test func theCallHeardFromTheSpeakersNeverBecomesMine() async {
    let rig = SubtitleRig()
    let theirs = syntheticVoice(seconds: 10, seed: 1, pitch: 140)
    let heard = roomEcho(theirs)
    let tick = 4_800
    func piece(_ samples: [Float], at index: Int) -> MeetingRun {
      MeetingRun(
        start: UInt64(index) * MeetingRun.nanosPerSample,
        samples: samples[index..<min(index + tick, samples.count)].map(MeetingRun.sample))
    }
    rig.with {
      $0.mineShift = 0
      $0.passes = Array(repeating: .success([said("Words.", ending: 0.1)]), count: 100)
    }
    let run = await rig.start(rig.subtitler(showsMine: true))
    for index in stride(from: 0, to: theirs.count, by: tick) {
      rig.with {
        $0.queued.append([piece(theirs, at: index)])
        $0.queuedMine.append([piece(heard, at: index)])
      }
      await rig.tick()
    }
    let mine = rig.lines.filter(\.mine).map(\.text)
    let others = rig.lines.filter { !$0.mine }
    #expect(!others.isEmpty)
    #expect(mine.isEmpty)
    await rig.stop(run)
  }

  @Test func myAudioIsDiscardedWhileTheCheckboxIsOff() async {
    let rig = SubtitleRig()
    let run = await rig.start(rig.subtitler())
    rig.sayMine("Mine.")
    await rig.tick()
    #expect(rig.with { $0.queuedMine }.isEmpty)
    #expect(rig.with { $0.heard }.isEmpty)
    #expect(rig.lines.isEmpty)
    await rig.stop(run)
  }

  @Test func myBacklogIsDiscardedAfterLoad() async {
    let rig = SubtitleRig()
    rig.with { $0.queuedMine.append([sound(1.5)]) }
    let run = await rig.start(rig.subtitler(showsMine: true))
    await rig.tick()
    #expect(rig.with { $0.queuedMine }.isEmpty)
    #expect(rig.with { $0.heard }.isEmpty)
    await rig.stop(run)
  }

  @Test func theFirstTickAfterTurningItOnIsDiscarded() async {
    let rig = SubtitleRig()
    let subtitler = rig.subtitler()
    let run = await rig.start(subtitler)
    await subtitler.showMine(true)
    rig.with { $0.queuedMine.append([sound(1.5)]) }
    await rig.tick()
    #expect(rig.with { $0.heard }.isEmpty)
    rig.sayMine("Now.")
    await rig.tick()
    #expect(rig.lines == [SubtitleLine(id: 0, text: "Now.", marker: nil, speaker: .me)])
    await rig.stop(run)
  }

  @Test func mySilentTickRepeatsNoPass() async {
    let rig = SubtitleRig()
    let run = await rig.start(rig.subtitler(showsMine: true))
    rig.with {
      $0.queuedMine.append([sound(1.5)])
      $0.passes = Array(repeating: .success([said("And then we", ending: 1.4)]), count: 20)
    }
    for _ in 0..<5 { await rig.tick() }
    #expect(rig.with { $0.heard } == [24_000])
    await rig.stop(run)
  }

  @Test func theOtherSideIsHeardFirstAndIdsAreShared() async {
    let rig = SubtitleRig()
    let run = await rig.start(rig.subtitler(showsMine: true))
    rig.say("Theirs.")
    rig.sayMine("Mine.")
    await rig.tick()
    #expect(
      rig.lines == [
        SubtitleLine(id: 0, text: "Theirs.", marker: nil),
        SubtitleLine(id: 1, text: "Mine.", marker: nil, speaker: .me),
      ])
    await rig.stop(run)
  }

  @Test func myLineIsTranslatedFromItsDetectedLanguageWhateverSpeechIsSetTo() async {
    let rig = SubtitleRig()
    rig.with { $0.detections = ["ru"] }
    let run = await rig.start(rig.subtitler(SubtitleRig.toGerman, showsMine: true))
    rig.sayMine(long)
    await rig.tick()
    #expect(rig.with { $0.translated } == ["ru>de \(long)"])
    #expect(rig.lines == [SubtitleLine(id: 0, text: "de:\(long)", marker: nil, speaker: .me)])
    await rig.stop(run)
  }

  @Test func myAudioIsNotBoosted() async {
    let rig = SubtitleRig()
    let run = await rig.start(rig.subtitler(showsMine: true))
    rig.with { $0.queuedMine.append([sound(1.5, level: 400)]) }
    await rig.tick()
    #expect(rig.with { $0.peaks } == [MeetingRun.value(400)])
    await rig.stop(run)
  }

  @Test func myAudioBelowItsFloorRunsNoPass() async {
    let rig = SubtitleRig()
    let run = await rig.start(rig.subtitler(showsMine: true))
    rig.with { $0.queuedMine.append([sound(1.5, level: 300)]) }
    await rig.tick()
    await rig.tick()
    #expect(rig.with { $0.heard }.isEmpty)
    await rig.stop(run)
  }

  @Test func myAudioIsDiscardedWhileADictationLastsAndOneTickAfter() async {
    let rig = SubtitleRig()
    let run = await rig.start(rig.subtitler(showsMine: true))
    rig.with {
      $0.dictating = true
      $0.starts = 1
    }
    for _ in 0..<3 {
      rig.with { $0.queuedMine.append([sound(1.5)]) }
      await rig.tick()
    }
    rig.with {
      $0.dictating = false
      $0.queuedMine.append([sound(1.5)])
    }
    await rig.tick()
    #expect(rig.with { $0.queuedMine }.isEmpty)
    #expect(rig.with { $0.heard }.isEmpty)
    rig.sayMine("After.")
    await rig.tick()
    #expect(rig.lines.map(\.text) == ["After."])
    await rig.stop(run)
  }

  @Test func aDictationStartedAndCancelledBetweenTicksDiscardsMyAudio() async {
    let rig = SubtitleRig()
    let run = await rig.start(rig.subtitler(showsMine: true))
    rig.with {
      $0.queuedMine.append([sound(1.5)])
      $0.starts = 1
    }
    await rig.tick()
    await rig.tick()
    #expect(rig.with { $0.heard }.isEmpty)
    rig.sayMine("After.")
    await rig.tick()
    #expect(rig.lines.map(\.text) == ["After."])
    await rig.stop(run)
  }

  @Test func aDictationStartedDuringTheOtherSidesCommitDiscardsMyAudio() async {
    let rig = SubtitleRig()
    let run = await rig.start(rig.subtitler(showsMine: true))
    rig.say("Theirs.")
    rig.with {
      $0.queuedMine.append([sound(1.5)])
      $0.dictateOnPass = true
    }
    await rig.tick()
    rig.with {
      $0.dictating = false
      $0.dictateOnPass = false
    }
    await rig.tick()
    #expect(rig.lines.map(\.text) == ["Theirs."])
    #expect(rig.with { $0.heard } == [24_000])
    #expect(rig.with { $0.queuedMine }.isEmpty)
    await rig.stop(run)
  }

  @Test func pendingShowsWhileEitherSideHasUnfinishedText() async {
    let rig = SubtitleRig()
    let run = await rig.start(rig.subtitler(showsMine: true))
    rig.with {
      $0.queued.append([sound(3)])
      $0.passes.append(.success([said("there", ending: 2.9)]))
    }
    rig.sayMine("Mine.")
    await rig.tick()
    #expect(rig.lines.map(\.text) == ["Mine."])
    #expect(rig.pendings == [true])
    await rig.stop(run)
  }

  @Test func turningItOffClearsMyPending() async {
    let rig = SubtitleRig()
    let subtitler = rig.subtitler(showsMine: true)
    let run = await rig.start(subtitler)
    rig.with {
      $0.queuedMine.append([sound(3)])
      $0.passes.append(.success([said("half", ending: 2.9)]))
    }
    await rig.tick()
    #expect(rig.pendings == [true])
    await subtitler.showMine(false)
    await rig.tick()
    #expect(rig.pendings == [true, false])
    #expect(rig.with { $0.heard } == [48_000])
    await rig.stop(run)
  }

  @Test func aDictationStartedJustBeforeMyDrainDiscardsMyAudio() async {
    let rig = SubtitleRig()
    let run = await rig.start(rig.subtitler(showsMine: true))
    rig.sayMine("Dictated.")
    rig.with { $0.dictateOnMineDrain = true }
    await rig.tick()
    #expect(rig.with { $0.heard }.isEmpty)
    #expect(rig.lines.isEmpty)
    await rig.stop(run)
  }

  @Test func turningItOffHidesTheFooterMyLineRaised() async {
    let rig = SubtitleRig()
    rig.with {
      $0.answers = [.status(.supported)]
      $0.detections = ["ru"]
    }
    let subtitler = rig.subtitler(SubtitleRig.toGerman, showsMine: true)
    let run = await rig.start(subtitler)
    rig.sayMine(long)
    await rig.tick()
    #expect(rig.missing == [SubtitleRig.pair("ru", "de")])
    await subtitler.showMine(false)
    await rig.tick()
    #expect(rig.missing == [SubtitleRig.pair("ru", "de"), nil])
    await rig.stop(run)
  }

  @Test func myShortLineFollowsMyLastDetectedLanguageNotTheOtherSides() async {
    let rig = SubtitleRig()
    rig.with { $0.detections = ["ru", "pl"] }
    let detecting = SubtitleChoice(source: .detect, target: SubtitleLanguage(identifier: "de"))
    let run = await rig.start(rig.subtitler(detecting, showsMine: true))
    rig.say(long)
    rig.sayMine("Short.")
    await rig.tick()
    #expect(rig.with { $0.translated } == ["ru>de \(long)", "en>de Short."])
    await rig.stop(run)
  }

  @Test func theFooterShowsWhileEitherSidesLatestLineNeedsALanguage() async {
    let rig = SubtitleRig()
    rig.with {
      $0.answers = [.status(.supported), .status(.installed)]
      $0.detections = ["ru"]
    }
    let run = await rig.start(rig.subtitler(SubtitleRig.toGerman, showsMine: true))
    rig.say("Theirs.")
    rig.sayMine(long)
    await rig.tick()
    #expect(rig.lines.map(\.marker) == [.notDownloaded, nil])
    #expect(rig.missing == [SubtitleRig.pair("en", "de"), SubtitleRig.pair("en", "de")])
    await rig.stop(run)
  }

  @Test func aHeardLanguageThatIsNotDownloadedIsTheOneMissing() async {
    let rig = SubtitleRig()
    rig.with {
      $0.answers = [.status(.supported)]
      $0.detections = ["ru"]
    }
    let toEnglish = SubtitleChoice(source: .detect, target: SubtitleLanguages.english)
    let run = await rig.start(rig.subtitler(toEnglish))
    rig.say(long)
    await rig.tick()
    #expect(rig.missing == [SubtitleRig.pair("ru", "en")])
    await rig.stop(run)
  }

  @Test(arguments: [false, true])
  func aNewChoiceForgetsWhatTheOldOneMissed(iSpeakNext: Bool) async {
    let rig = SubtitleRig()
    let subtitler = rig.subtitler(SubtitleRig.toGerman, showsMine: true)
    let run = await rig.start(subtitler)
    await bothSidesMissALanguage(rig)
    await subtitler.choose(
      SubtitleChoice(
        source: .language(SubtitleLanguages.english), target: SubtitleLanguage(identifier: "pl")))
    rig.with { $0.answers = [.status(.installed)] }
    if iSpeakNext { rig.sayMine("Mine.") } else { rig.say("Theirs.") }
    await rig.tick()
    #expect(rig.missing.count == 3)
    #expect(rig.missing.last == .some(nil))
    await rig.stop(run)
  }

  @Test func aDownloadedLanguageIsNoLongerMissingOnEitherSide() async {
    let rig = SubtitleRig()
    let subtitler = rig.subtitler(SubtitleRig.toGerman, showsMine: true)
    let run = await rig.start(subtitler)
    await bothSidesMissALanguage(rig)
    await subtitler.downloaded(SubtitleRig.pair("en", "de"))
    #expect(rig.missing.last == SubtitleRig.pair("ru", "de"))
    await subtitler.downloaded(SubtitleRig.pair("ru", "de"))
    #expect(rig.missing.last == .some(nil))
    await rig.stop(run)
  }

  private func bothSidesMissALanguage(_ rig: SubtitleRig) async {
    rig.with {
      $0.answers = [.status(.supported), .status(.supported)]
      $0.detections = ["ru"]
    }
    rig.say("Theirs.")
    rig.sayMine(long)
    await rig.tick()
    #expect(rig.missing == [SubtitleRig.pair("en", "de"), SubtitleRig.pair("en", "de")])
  }
}
