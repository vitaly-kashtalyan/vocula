import Foundation
import Testing

@testable import VoculaKit

final class RecognizerLog: @unchecked Sendable {
  private let lock = NSLock()
  private var madeCount = 0
  private var releasedCount = 0
  private var sizes: [Int] = []
  private var levels: [Float] = []
  var failures: [Int: any Error] = [:]
  var stall: TestClock?
  var words: [TimedText]?
  var onCall: (@Sendable (Int) async -> Void)?

  var made: Int { lock.withLock { madeCount } }
  var released: Int { lock.withLock { releasedCount } }
  var calls: [Int] { lock.withLock { sizes } }
  var peaks: [Float] { lock.withLock { levels } }

  func didMake() { lock.withLock { madeCount += 1 } }
  func didRelease() { lock.withLock { releasedCount += 1 } }

  func called(_ samples: [Float]) throws -> Int {
    try lock.withLock {
      sizes.append(samples.count)
      levels.append(PCMSamples.peak(samples))
      if let failure = failures[sizes.count] { throw failure }
      return sizes.count
    }
  }
}

final class PassRecognizer: MeetingRecognizing, @unchecked Sendable {
  private let log: RecognizerLog

  init(_ log: RecognizerLog) {
    self.log = log
    log.didMake()
  }

  deinit { log.didRelease() }

  func recognize(_ samples: [Float], languages: LanguageSelection) async throws -> [TimedText] {
    let call = try log.called(samples)
    await log.onCall?(call)
    if let clock = log.stall { try await clock.sleep(for: .seconds(3_600)) }
    return log.words ?? [TimedText(start: 0.1, end: 0.3, text: "w\(call)")]
  }
}

final class DetectorLog: @unchecked Sendable {
  private let lock = NSLock()
  private var madeCount = 0
  private var releasedCount = 0
  private var callCount = 0
  var failures: [Int: any Error] = [:]
  var always: (any Error)?
  var deafBelowPeak: Float = 0
  var hearsNothingOn: Set<Int> = []

  var made: Int { lock.withLock { madeCount } }
  var released: Int { lock.withLock { releasedCount } }

  func didMake() { lock.withLock { madeCount += 1 } }
  func didRelease() { lock.withLock { releasedCount += 1 } }

  func called() throws -> Bool {
    try lock.withLock {
      callCount += 1
      if let always { throw always }
      if let failure = failures[callCount] { throw failure }
      return !hearsNothingOn.contains(callCount)
    }
  }
}

final class PassDetector: SpeechDetecting, @unchecked Sendable {
  private let log: DetectorLog

  init(_ log: DetectorLog) {
    self.log = log
    log.didMake()
  }

  deinit { log.didRelease() }

  func markup(_ samples: [Float]) async throws -> SpeechMarkup {
    guard try log.called() else {
      return SpeechMarkup(segments: [], totalDuration: .milliseconds(samples.count / 16))
    }
    let floor = PCMSamples.peak(samples) * log.deafBelowPeak
    var segments: [SpeechSegment] = []
    var start: Int?
    for (index, sample) in samples.enumerated() {
      let heard = abs(sample) > floor
      if heard, start == nil { start = index }
      if !heard, let from = start {
        segments.append(segment(from, index))
        start = nil
      }
    }
    if let from = start { segments.append(segment(from, samples.count)) }
    return SpeechMarkup(segments: segments, totalDuration: .milliseconds(samples.count / 16))
  }

  private func segment(_ from: Int, _ to: Int) -> SpeechSegment {
    SpeechSegment(start: .milliseconds(from / 16), end: .milliseconds(to / 16), probability: 0.9)
  }
}

final class Published: @unchecked Sendable {
  private let lock = NSLock()
  private var values: [MeetingTranscription] = []

  var all: [MeetingTranscription] { lock.withLock { values } }
  func add(_ value: MeetingTranscription) { lock.withLock { values.append(value) } }
}

final class CallLog: @unchecked Sendable {
  private let lock = NSLock()
  private var names: [String] = []

  var all: [String] { lock.withLock { names } }
  func add(_ name: String) { lock.withLock { names.append(name) } }
  func count(_ name: String) -> Int { lock.withLock { names.filter { $0 == name }.count } }
}

final class DiarizerLog: @unchecked Sendable {
  private let lock = NSLock()
  private var received: [[Int16]] = []
  private var cancelled = false
  let called = Latch()
  var turns: [SpeakerTurn] = []
  var error: (any Error)?
  var stall: TestClock?
  var gate: Gate?

  var calls: Int { lock.withLock { received.count } }
  var samples: [[Int16]] { lock.withLock { received } }
  var sawCancellation: Bool { lock.withLock { cancelled } }

  func called(with samples: [Int16]) {
    lock.withLock { received.append(samples) }
    called.open()
  }

  func didSeeCancellation() { lock.withLock { cancelled = true } }
}

struct FakeDiarizer: MeetingDiarizing {
  let log: DiarizerLog

  func turns(in samples: [Int16]) async throws -> [SpeakerTurn] {
    log.called(with: samples)
    if let gate = log.gate { await gate.wait() }
    if let clock = log.stall {
      do { try await clock.sleep(for: .seconds(3_600)) } catch {
        log.didSeeCancellation()
        throw error
      }
    }
    if let error = log.error { throw error }
    return log.turns
  }
}

final class TranscriberRig: @unchecked Sendable {
  let s: UInt64 = 1_000_000_000
  let root = meetingTemporaryDirectory()
  let clock = TestClock(start: 0)
  let recognizers = RecognizerLog()
  let detectors = DetectorLog()
  let published = Published()
  let log: DiagnosticLog
  let store: MeetingStore
  var cipherError: (any Error)?
  var cipherWait: TestClock?
  let cipher = MarkingCipher()
  var model: MeetingModel? = MeetingModel(model: .largeV3Turbo, languages: .default)
  var recognizerLoadError: (any Error)?
  let diarizer = DiarizerLog()
  let calls = CallLog()
  let loading = Latch()
  let state = MeetingDiarizerState()
  var diarizerInstalled = true
  var diarizerLoadError: (any Error)?
  var diarizerLoadStall: TestClock?
  var diarizerLoadGate: Gate?
  var maxTrackSeconds = MeetingDiarizationRules.maxDiarizedSeconds
  var wallNow = Date(timeIntervalSinceReferenceDate: 800_000_100)

  init() {
    log = DiagnosticLog(fileURL: root.appendingPathComponent("diagnostics.json"))
    store = MeetingStore(directory: root.appendingPathComponent("Meetings"))
  }

  var meetings: URL { root.appendingPathComponent("Meetings") }

  func transcriber() -> MeetingTranscriber {
    MeetingTranscriber(
      MeetingTranscriber.Dependencies(
        store: store,
        cipher: { [self] in
          if let cipherWait { try await cipherWait.sleep(for: .seconds(60)) }
          if let cipherError { throw cipherError }
          return cipher
        },
        model: { [self] in
          calls.add("model")
          return model
        },
        makeRecognizer: { [self] _ in
          calls.add("makeRecognizer")
          if let recognizerLoadError { throw recognizerLoadError }
          return PassRecognizer(recognizers)
        },
        makeDetector: { [self] in PassDetector(detectors) },
        diarization: MeetingDiarization(
          state: state,
          isInstalled: { [self] in
            calls.add("isInstalled")
            return diarizerInstalled
          },
          load: { [self] in
            calls.add("load")
            loading.open()
            if let diarizerLoadStall { try await diarizerLoadStall.sleep(for: .seconds(3_600)) }
            if let diarizerLoadGate { await diarizerLoadGate.wait() }
            if let diarizerLoadError { throw diarizerLoadError }
            return FakeDiarizer(log: diarizer)
          },
          discard: { [self] in calls.add("discard") },
          wallClock: { [self] in wallNow },
          maxTrackSeconds: maxTrackSeconds),
        now: { [clock] in clock.now() },
        sleep: { [clock] in try await clock.sleep(for: $0) },
        publish: { [published] in published.add($0) },
        log: log))
  }

  func run() async { await transcriber().run() }

  func speech(at seconds: Double, for length: Double, value: Int16 = 1_000) -> MeetingRun {
    MeetingRun(
      start: s + HostTime.nanos(seconds),
      samples: Array(repeating: value, count: Int(length * 16_000)))
  }

  @discardableResult
  func meeting(
    startedAt: TimeInterval = 800_000_000, lasting: Double = 3, mic: [MeetingRun] = [],
    system: [MeetingRun] = [], dictations: [DictationSpan] = [], raw: [String: Data] = [:]
  ) throws -> MeetingHeader {
    var header = MeetingHeader(
      id: UUID(), startedAt: Date(timeIntervalSinceReferenceDate: startedAt), anchor: s)
    header.dictations = dictations
    header.finish(atHost: s + HostTime.nanos(lasting), by: .stopped)
    var chunks = raw
    for (index, run) in mic.enumerated() {
      chunks[String(format: "audio/mic-%06d.sealed", index)] =
        MarkingCipher.mark
        + MeetingChunk(track: .mic, sequence: UInt32(index), runs: [run]).encoded()
    }
    for (index, run) in system.enumerated() {
      chunks[String(format: "audio/system-%06d.sealed", index)] =
        MarkingCipher.mark
        + MeetingChunk(track: .system, sequence: UInt32(index), runs: [run]).encoded()
    }
    try plant(header: header, chunks: chunks, in: meetings)
    return header
  }

  func transcript(of header: MeetingHeader) async -> MeetingTranscript? {
    try? await store.transcript(of: header.id, cipher: MarkingCipher())
  }

  private func audioFolder(_ header: MeetingHeader) -> URL {
    meetings.appendingPathComponent("\(header.id.uuidString)/audio")
  }

  private func chunkNames(_ header: MeetingHeader) -> [String] {
    let names = try? FileManager.default.contentsOfDirectory(atPath: audioFolder(header).path)
    return (names ?? []).filter { $0.hasSuffix(".sealed") }
  }

  func audio(of header: MeetingHeader) -> [String: Data] {
    Dictionary(
      uniqueKeysWithValues: chunkNames(header).compactMap { name in
        (try? Data(contentsOf: audioFolder(header).appendingPathComponent(name))).map { (name, $0) }
      })
  }

  func hasAudio(_ header: MeetingHeader) -> Bool { !chunkNames(header).isEmpty }

  func lines(_ kind: String) -> [String] {
    log.recent(100).reversed().filter { $0.kind == kind }.map(\.detail)
  }
}

@Suite struct MeetingTranscriberTests {
  @Test func nothingPendingLoadsNothing() async {
    let rig = TranscriberRig()
    await rig.run()
    #expect(rig.recognizers.made == 0)
    #expect(rig.detectors.made == 0)
    #expect(rig.published.all.isEmpty)
    #expect(rig.lines("meeting.transcribed").isEmpty)
    #expect(rig.calls.count("isInstalled") == 0)
    #expect(rig.calls.count("load") == 0)
  }

  @Test func transcribesNewestFirstAndKeepsTheAudio() async throws {
    let rig = TranscriberRig()
    let older = try rig.meeting(startedAt: 800_000_000, mic: [rig.speech(at: 0.5, for: 1)])
    let newer = try rig.meeting(startedAt: 800_000_600, mic: [rig.speech(at: 0.5, for: 2)])
    let recorded = [rig.audio(of: older), rig.audio(of: newer)]
    await rig.run()
    #expect(rig.recognizers.calls == [40_000, 24_000])
    #expect(await rig.transcript(of: newer)?.utterances.map(\.speaker) == [.me])
    #expect(await rig.transcript(of: older)?.utterances.map(\.speaker) == [.me])
    #expect(await rig.transcript(of: newer)?.model == "largeV3Turbo")
    #expect([rig.audio(of: older), rig.audio(of: newer)] == recorded)
    #expect(rig.hasAudio(older))
    #expect(rig.published.all.last == .finished(transcribed: 2, failed: 0))
    #expect(rig.recognizers.made == 1)
    #expect(rig.recognizers.released == 1)
    #expect(rig.detectors.made == 1)
    #expect(rig.detectors.released == 1)
  }

  @Test func aQuietVoiceAfterALoudOneOnTheCallIsRecognised() async throws {
    let rig = TranscriberRig()
    rig.detectors.deafBelowPeak = 0.05
    rig.recognizers.words = [TimedText(start: 0.6, end: 0.8, text: "w")]
    let header = try rig.meeting(
      lasting: 20,
      system: [
        rig.speech(at: 1, for: 2, value: 10_000), rig.speech(at: 8, for: 1, value: 100),
        rig.speech(at: 14, for: 2, value: 10_000),
      ])
    await rig.run()
    #expect(await rig.transcript(of: header)?.utterances.map(\.text) == ["w w w"])
    #expect(rig.recognizers.calls == [48_000, 32_000, 40_000])
    #expect(rig.recognizers.peaks[1] > 0.1)
  }

  @Test func myVoiceReturnedFaintlyByTheCallStaysMine() async throws {
    let rig = TranscriberRig()
    rig.detectors.deafBelowPeak = 0.05
    rig.recognizers.words = [
      TimedText(start: 0.6, end: 0.8, text: "hello"),
      TimedText(start: 0.9, end: 1.1, text: "there"),
    ]
    let header = try rig.meeting(
      lasting: 12, mic: [rig.speech(at: 8, for: 1)],
      system: [rig.speech(at: 1, for: 1, value: 10_000), rig.speech(at: 8.3, for: 1, value: 100)])
    await rig.run()
    let lines = try #require(await rig.transcript(of: header)).utterances
    #expect(lines.map(\.speaker) == [.others, .me])
    #expect(lines.map(\.text) == ["hello there", "hello there"])
  }

  @Test func aQuietPlaceOnMyMicrophoneIsNotLiftedBesideMyVoice() async throws {
    let rig = TranscriberRig()
    rig.detectors.deafBelowPeak = 0.05
    try rig.meeting(
      lasting: 12,
      mic: [rig.speech(at: 1, for: 2, value: 10_000), rig.speech(at: 8, for: 1, value: 100)])
    await rig.run()
    #expect(rig.recognizers.calls == [48_000])
  }

  @Test func aDetectorThatFailsOnTheQuietPartFailsTheMeeting() async throws {
    let rig = TranscriberRig()
    rig.detectors.deafBelowPeak = 0.05
    rig.detectors.failures = [2: SpeechDetectorError.failed("x")]
    let header = try rig.meeting(
      lasting: 12,
      system: [rig.speech(at: 1, for: 2, value: 10_000), rig.speech(at: 8, for: 1, value: 100)])
    await rig.run()
    #expect(await rig.transcript(of: header) == nil)
    #expect(rig.lines("meeting.transcribeFailed") == ["step=vad code=0"])
  }

  @Test func wordsLandAtTheirTimeAndDictationIsLeftOut() async throws {
    let rig = TranscriberRig()
    rig.recognizers.words = [TimedText(start: 0.6, end: 0.8, text: "w")]
    let header = try rig.meeting(
      lasting: 12,
      mic: [rig.speech(at: 1, for: 1), rig.speech(at: 8, for: 1)],
      system: [rig.speech(at: 5, for: 1)],
      dictations: [DictationSpan(start: rig.s + rig.s / 2, end: rig.s * 5 / 2)])
    await rig.run()
    let utterances = try #require(await rig.transcript(of: header)?.utterances)
    #expect(utterances.map(\.speaker) == [.others, .me])
    #expect(abs(utterances[0].start - 5.1) < 0.001)
    #expect(abs(utterances[1].start - 8.1) < 0.001)
  }

  @Test func aWordStretchedPastTheSpeechEndsWhereTheSpeechEnds() async throws {
    let rig = TranscriberRig()
    rig.recognizers.words = [TimedText(start: 0.6, end: 3.0, text: "stretched")]
    let header = try rig.meeting(lasting: 6, mic: [rig.speech(at: 1, for: 1)])
    await rig.run()
    let utterance = try #require(await rig.transcript(of: header)?.utterances.first)
    #expect(abs(utterance.start - 1.1) < 0.001)
    #expect(abs(utterance.end - 2.0) < 0.001)
  }

  @Test func anEmptyMeetingNeedsNoModel() async throws {
    let rig = TranscriberRig()
    rig.model = nil
    let header = try rig.meeting()
    await rig.run()
    #expect(await rig.transcript(of: header)?.utterances == [])
    #expect(rig.recognizers.made == 0)
    #expect(rig.published.all.last == .finished(transcribed: 1, failed: 0))
    #expect(rig.calls.count("isInstalled") == 0)
    #expect(rig.calls.count("load") == 0)
  }

  @Test func aTranscriptBesideItsAudioIsNeverRedone() async throws {
    let rig = TranscriberRig()
    rig.model = nil
    let header = try rig.meeting(mic: [rig.speech(at: 0.5, for: 1)])
    try await rig.store.writeTranscript(
      .empty, of: header.id, cipher: MarkingCipher())
    await rig.run()
    #expect(rig.hasAudio(header))
    #expect(await rig.transcript(of: header) == .empty)
    #expect(rig.calls.all.isEmpty)
    #expect(rig.recognizers.made == 0)
    #expect(rig.published.all.isEmpty)
    #expect(rig.lines("meeting.transcribeFailed").isEmpty)
  }

  @Test func aSecondPassLeavesTheTranscribedMeetingAlone() async throws {
    let rig = TranscriberRig()
    let header = try rig.meeting(mic: [rig.speech(at: 0.5, for: 1)])
    await rig.run()
    let transcript = await rig.transcript(of: header)
    let calls = rig.recognizers.calls
    let published = rig.published.all
    await rig.run()
    #expect(transcript != nil)
    #expect(await rig.transcript(of: header) == transcript)
    #expect(rig.recognizers.calls == calls)
    #expect(rig.published.all == published)
    #expect(rig.hasAudio(header))
  }

  @Test func aKeyFailureEndsThePass() async throws {
    let rig = TranscriberRig()
    rig.cipherError = MeetingFailure.failed(step: "key", code: -25300)
    let header = try rig.meeting(mic: [rig.speech(at: 0.5, for: 1)])
    await rig.run()
    #expect(rig.lines("meeting.transcribeFailed") == ["step=key code=-25300"])
    #expect(rig.published.all == [.finished(transcribed: 0, failed: 1)])
    #expect(rig.hasAudio(header))
    #expect(rig.recognizers.made == 0)
  }

  @Test func aCancelledKeyLookupPublishesNothing() async throws {
    let rig = TranscriberRig()
    rig.cipherWait = rig.clock
    try rig.meeting(mic: [rig.speech(at: 0.5, for: 1)])
    let pass = Task { await rig.run() }
    await rig.clock.untilSleeping(1)
    pass.cancel()
    await pass.value
    #expect(rig.published.all.isEmpty)
    #expect(rig.lines("meeting.transcribeFailed").isEmpty)
  }

  @Test func aListingFailureEndsThePass() async throws {
    let rig = TranscriberRig()
    try rig.meeting(mic: [rig.speech(at: 0.5, for: 1)])
    chmod(rig.meetings.path, 0)
    defer { chmod(rig.meetings.path, 0o700) }
    await rig.run()
    #expect(rig.lines("meeting.transcribeFailed").first?.hasPrefix("step=list") == true)
    #expect(rig.published.all == [.finished(transcribed: 0, failed: 1)])
  }

  @Test func noModelEndsThePass() async throws {
    let rig = TranscriberRig()
    rig.model = nil
    let header = try rig.meeting(mic: [rig.speech(at: 0.5, for: 1)])
    await rig.run()
    #expect(rig.lines("meeting.transcribeFailed") == ["step=model code=0"])
    #expect(rig.published.all.last == .finished(transcribed: 0, failed: 1))
    #expect(rig.hasAudio(header))
  }

  @Test func aRecogniserThatCannotLoadEndsThePass() async throws {
    let rig = TranscriberRig()
    rig.recognizerLoadError = MeetingFailure.failed(step: "load", code: 3)
    try rig.meeting(startedAt: 800_000_000, mic: [rig.speech(at: 0.5, for: 1)])
    try rig.meeting(startedAt: 800_000_600, mic: [rig.speech(at: 0.5, for: 1)])
    await rig.run()
    #expect(rig.lines("meeting.transcribeFailed") == ["step=model code=3"])
    #expect(rig.published.all.last == .finished(transcribed: 0, failed: 2))
  }

  @Test func onlyMeetingErrorsCarryTheirCode() async throws {
    let rig = TranscriberRig()
    rig.recognizerLoadError = NSError(domain: NSCocoaErrorDomain, code: 260)
    try rig.meeting(mic: [rig.speech(at: 0.5, for: 1)])
    await rig.run()
    #expect(rig.lines("meeting.transcribeFailed") == ["step=model code=0"])
  }

  @Test func aDetectorThatCannotLoadEndsThePass() async throws {
    let rig = TranscriberRig()
    rig.detectors.always = SpeechDetectorError.modelNotLoaded
    try rig.meeting(startedAt: 800_000_000, mic: [rig.speech(at: 0.5, for: 1)])
    try rig.meeting(startedAt: 800_000_600, mic: [rig.speech(at: 0.5, for: 1)])
    await rig.run()
    #expect(rig.lines("meeting.transcribeFailed") == ["step=vad code=0"])
    #expect(rig.published.all.last == .finished(transcribed: 0, failed: 2))
  }

  @Test func aDetectorFailingOnAWindowFailsTheMeeting() async throws {
    let rig = TranscriberRig()
    rig.detectors.failures = [1: SpeechDetectorError.failed("x")]
    let newer = try rig.meeting(startedAt: 800_000_600, mic: [rig.speech(at: 0.5, for: 1)])
    let older = try rig.meeting(startedAt: 800_000_000, mic: [rig.speech(at: 0.5, for: 1)])
    await rig.run()
    #expect(rig.lines("meeting.transcribeFailed") == ["step=vad code=0"])
    #expect(rig.hasAudio(newer))
    #expect(await rig.transcript(of: older) != nil)
    #expect(rig.published.all.last == .finished(transcribed: 1, failed: 1))
  }

  @Test func aRecogniserErrorFailsOneMeetingAndMovesOn() async throws {
    let rig = TranscriberRig()
    rig.recognizers.failures = [1: MeetingFailure.failed(step: "whisper", code: -7)]
    let newer = try rig.meeting(startedAt: 800_000_600, mic: [rig.speech(at: 0.5, for: 1)])
    let older = try rig.meeting(startedAt: 800_000_000, mic: [rig.speech(at: 0.5, for: 1)])
    await rig.run()
    #expect(rig.lines("meeting.transcribeFailed") == ["step=recognize code=-7"])
    #expect(rig.hasAudio(newer))
    #expect(await rig.transcript(of: newer) == nil)
    #expect(await rig.transcript(of: older) != nil)
    #expect(rig.published.all.last == .finished(transcribed: 1, failed: 1))
  }

  @Test func anUnreadableChunkFileFailsTheMeetingAndMovesOn() async throws {
    let rig = TranscriberRig()
    let newer = try rig.meeting(startedAt: 800_000_600, mic: [rig.speech(at: 0.5, for: 1)])
    let older = try rig.meeting(startedAt: 800_000_000, mic: [rig.speech(at: 0.5, for: 1)])
    let file = rig.meetings.appendingPathComponent("\(newer.id.uuidString)/audio/mic-000000.sealed")
    chmod(file.path, 0)
    defer { chmod(file.path, 0o600) }
    await rig.run()
    #expect(rig.lines("meeting.transcribeFailed").first?.hasPrefix("step=read") == true)
    #expect(rig.hasAudio(newer))
    #expect(await rig.transcript(of: older) != nil)
    #expect(rig.published.all.last == .finished(transcribed: 1, failed: 1))
  }

  @Test func aSealFailureFailsTheMeetingAndMovesOn() async throws {
    let rig = TranscriberRig()
    let newer = try rig.meeting(startedAt: 800_000_600, mic: [rig.speech(at: 0.5, for: 1)])
    let older = try rig.meeting(startedAt: 800_000_000, mic: [rig.speech(at: 0.5, for: 1)])
    rig.cipher.failNext(1)
    await rig.run()
    #expect(rig.lines("meeting.transcribeFailed") == ["step=seal code=0"])
    #expect(rig.hasAudio(newer))
    #expect(await rig.transcript(of: older) != nil)
    #expect(rig.published.all.last == .finished(transcribed: 1, failed: 1))
  }

  @Test("ACCEPTED COST: a chunk that will not open is left out of the transcript for good")
  func aCorruptChunkIsSkippedAndCounted() async throws {
    let rig = TranscriberRig()
    let header = try rig.meeting(
      mic: [rig.speech(at: 0.5, for: 1)], raw: ["audio/mic-000001.sealed": Data("junk".utf8)])
    await rig.run()
    #expect(await rig.transcript(of: header) != nil)
    #expect(rig.audio(of: header)["mic-000001.sealed"] == Data("junk".utf8))
    #expect(rig.lines("meeting.transcribed").first?.contains("skippedChunks=1") == true)
  }

  @Test func aWholeCorruptTrackFailsTheMeeting() async throws {
    let rig = TranscriberRig()
    let header = try rig.meeting(
      system: [rig.speech(at: 0.5, for: 1)], raw: ["audio/mic-000000.sealed": Data("junk".utf8)])
    await rig.run()
    #expect(rig.lines("meeting.transcribeFailed") == ["step=open code=0"])
    #expect(rig.hasAudio(header))
    #expect(rig.published.all.last == .finished(transcribed: 0, failed: 1))
  }

  @Test func aRunPastTheEndFailsTheMeeting() async throws {
    let rig = TranscriberRig()
    let header = try rig.meeting(lasting: 3, mic: [rig.speech(at: 5, for: 1)])
    await rig.run()
    #expect(rig.lines("meeting.transcribeFailed") == ["step=open code=0"])
    #expect(rig.hasAudio(header))
  }

  @Test func aStalledPieceMissesItsDeadline() async throws {
    let rig = TranscriberRig()
    rig.recognizers.stall = rig.clock
    let header = try rig.meeting(mic: [rig.speech(at: 0.5, for: 1)])
    let pass = Task { await rig.run() }
    await rig.clock.untilSleeping(2)
    rig.clock.advance(by: .seconds(30))
    await pass.value
    #expect(rig.lines("meeting.transcribeFailed") == ["step=recognize code=0"])
    #expect(rig.hasAudio(header))
  }

  @Test func cancellingWritesNothingAndReleases() async throws {
    let rig = TranscriberRig()
    rig.recognizers.stall = rig.clock
    let header = try rig.meeting(mic: [rig.speech(at: 0.5, for: 1)])
    let pass = Task { await rig.run() }
    await rig.clock.untilSleeping(2)
    pass.cancel()
    await pass.value
    #expect(await rig.transcript(of: header) == nil)
    #expect(rig.hasAudio(header))
    #expect(rig.recognizers.made == 1)
    #expect(rig.recognizers.released == 1)
  }

  @Test func aCancelledPassStillLogsWhatItDid() async throws {
    let rig = TranscriberRig()
    try rig.meeting(startedAt: 800_000_600, mic: [rig.speech(at: 0.5, for: 1)])
    try rig.meeting(startedAt: 800_000_000, mic: [rig.speech(at: 0.5, for: 1)])
    let clock = rig.clock
    rig.recognizers.onCall = { call in
      if call == 2 { rig.recognizers.stall = clock }
    }
    let pass = Task { await rig.run() }
    await rig.clock.untilSleeping(2)
    pass.cancel()
    await pass.value
    #expect(rig.lines("meeting.transcribed").first?.hasPrefix("meetings=1 ") == true)
  }

  @Test func progressIsPublishedAsAWholePercent() async throws {
    let rig = TranscriberRig()
    let header = try rig.meeting(
      lasting: 2, mic: [rig.speech(at: 0, for: 2)], system: [rig.speech(at: 0, for: 2)])
    await rig.run()
    #expect(rig.published.all.first == .running(percent: 0))
    #expect(
      rig.published.all.contains(.running(percent: 50, meeting: header.id, meetingPercent: 50)))
    #expect(rig.published.all.last == .finished(transcribed: 1, failed: 0))
  }

  @Test func eachMeetingReportsItsOwnPercent() async throws {
    let rig = TranscriberRig()
    let first = try rig.meeting(
      startedAt: 800_000_000, lasting: 2, mic: [rig.speech(at: 0, for: 2)],
      system: [rig.speech(at: 0, for: 2)])
    let second = try rig.meeting(
      startedAt: 800_000_600, lasting: 2, mic: [rig.speech(at: 0, for: 2)],
      system: [rig.speech(at: 0, for: 2)])
    await rig.run()
    let seen = rig.published.all
    for header in [first, second] {
      #expect(seen.contains { $0.percent(of: header.id) == 0 })
      #expect(seen.contains { $0.percent(of: header.id) == 100 })
    }
    #expect(seen.contains { if case .running(50, _, 100) = $0 { true } else { false } })
    #expect(MeetingTranscription.running(percent: 10).percent(of: first.id) == nil)
    #expect(MeetingTranscription.finished(transcribed: 1, failed: 0).percent(of: first.id) == nil)
  }

  @Test func silentTrackYieldsNoUtterances() async throws {
    let rig = TranscriberRig()
    let header = try rig.meeting(
      mic: [rig.speech(at: 0.5, for: 1)], system: [rig.speech(at: 0, for: 2, value: 0)])
    await rig.run()
    #expect(await rig.transcript(of: header)?.utterances.map(\.speaker) == [.me])
    #expect(rig.recognizers.calls.count == 1)
  }

  @Test func aCarryAtTheTrackEndIsRecognised() async throws {
    let rig = TranscriberRig()
    var samples = [Int16](repeating: 0, count: 960_000)
    for index in 952_000..<960_000 { samples[index] = 1_000 }
    let header = try rig.meeting(lasting: 60, mic: [MeetingRun(start: rig.s, samples: samples)])
    await rig.run()
    #expect(rig.recognizers.calls == [16_000])
    #expect(await rig.transcript(of: header)?.utterances.count == 1)
  }

  @Test func oneLinePerPass() async throws {
    let rig = TranscriberRig()
    try rig.meeting(startedAt: 800_000_000, mic: [rig.speech(at: 0.5, for: 1)])
    try rig.meeting(startedAt: 800_000_600, mic: [rig.speech(at: 0.5, for: 1)])
    await rig.run()
    let lines = rig.lines("meeting.transcribed")
    #expect(lines.count == 1)
    #expect(
      lines.first
        == "meetings=2 audioSeconds=3 pieces=2 utterances=2 echoDropped=0 echoSeconds=0"
        + " skippedChunks=0 tookSeconds=0 model=largeV3Turbo")
  }

  @Test func theCallHeardFromTheSpeakersIsSuppressedOnMyTrack() async throws {
    let rig = TranscriberRig()
    let theirs = syntheticVoice(seconds: 8, seed: 1, pitch: 140)
    try rig.meeting(
      lasting: 9,
      mic: [MeetingRun(start: rig.s, samples: roomEcho(theirs).map(MeetingRun.sample))],
      system: [MeetingRun(start: rig.s, samples: theirs.map(MeetingRun.sample))])
    await rig.run()
    #expect(rig.lines("meeting.transcribed").first?.contains(" echoSeconds=8 ") == true)
  }

  @Test func myVoiceBesideAnUnrelatedCallIsNotSuppressed() async throws {
    let rig = TranscriberRig()
    let theirs = syntheticVoice(seconds: 8, seed: 1, pitch: 140)
    let mine = syntheticVoice(seconds: 8, seed: 2, pitch: 210)
    try rig.meeting(
      lasting: 9,
      mic: [MeetingRun(start: rig.s, samples: mine.map(MeetingRun.sample))],
      system: [MeetingRun(start: rig.s, samples: theirs.map(MeetingRun.sample))])
    await rig.run()
    #expect(rig.lines("meeting.transcribed").first?.contains(" echoSeconds=0 ") == true)
  }
}
