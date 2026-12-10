import Foundation
import Testing
import VoculaKit
import VoculaParakeet

private let modelDirectory = FileManager.default.homeDirectoryForCurrentUser
  .appendingPathComponent(
    "Library/Application Support/app.vocula.mac/Models/parakeet-ultra-95eaa59")

private var measuring: Bool {
  FileManager.default.fileExists(atPath: modelDirectory.path)
    && ProcessInfo.processInfo.environment["VOCULA_CONTENTION"] == "1"
}

private func fixture(_ name: String) throws -> [Float] {
  let url = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .appendingPathComponent("Fixtures/\(name).f32")
  let data = try Data(contentsOf: url)
  return data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
}

private func median(_ durations: [Duration]) -> Double {
  let sorted = durations.map { $0 / .milliseconds(1) }.sorted()
  return (sorted[(sorted.count - 1) / 2] + sorted[sorted.count / 2]) / 2
}

private final class ContentionRig: @unchecked Sendable {
  private static let chunk = Duration.milliseconds(300)

  private let voices: [Int16]
  private let lock = NSLock()
  private var fed = 0
  private var drained = ContinuousClock.now
  private var drains = 0
  private var yield = SubtitleYield()
  private var yielding = true
  private var passes = 0

  init(voices: [Int16]) { self.voices = voices }

  var completedPasses: Int { lock.withLock { passes } }

  var drainCount: Int { lock.withLock { drains } }

  var dictationActive: Bool {
    lock.withLock { yielding && yield.isActive(at: DispatchTime.now().uptimeNanoseconds) }
  }

  func yields(_ yielding: Bool) { lock.withLock { self.yielding = yielding } }

  func send(_ signal: DictationSignal) {
    lock.withLock { yield.apply(signal, at: DispatchTime.now().uptimeNanoseconds) }
  }

  func passed() { lock.withLock { passes += 1 } }

  func drain() -> [MeetingRun] {
    lock.withLock {
      drains += 1
      let due = Int((ContinuousClock.now - drained) / Self.chunk)
      drained += Self.chunk * due
      return (0..<due).map { _ in nextChunk() }
    }
  }

  private func nextChunk() -> MeetingRun {
    let count = Int(Double(MeetingRecording.sampleRate) * (Self.chunk / .seconds(1)))
    let samples = (0..<count).map { voices[(fed + $0) % voices.count] }
    defer { fed += count }
    return MeetingRun(start: UInt64(fed) * MeetingRun.nanosPerSample, samples: samples)
  }
}

private struct CountedRecognizer: MeetingRecognizing {
  let recognizer: ParakeetMeetingRecognizer
  let rig: ContentionRig

  func recognize(_ samples: [Float], languages: LanguageSelection) async throws -> [TimedText] {
    let words = try await recognizer.recognize(samples, languages: languages)
    rig.passed()
    return words
  }
}

@Suite(
  "Dictation beside live subtitles",
  .enabled(if: measuring, "needs the Parakeet model and VOCULA_CONTENTION=1"))
struct SubtitleContentionTests {
  private enum Subtitles { case stopped, yielding, unyielding }

  private static let rounds = 21
  private static let orders: [[Subtitles]] = [
    [.stopped, .yielding, .unyielding],
    [.yielding, .unyielding, .stopped],
    [.unyielding, .stopped, .yielding],
  ]
  private static let idle = Duration.seconds(4)
  private static let after = Duration.seconds(4)

  @Test("Dictation's transcription takes no longer while subtitles run on a second Parakeet")
  func dictationIsNotSlowedBySubtitles() async throws {
    let phrase = try fixture("en-phrase")
    let hold = Duration.seconds(Double(phrase.count) / Double(MeetingRecording.sampleRate))
    let rig = ContentionRig(voices: try fixture("two-voices").map(MeetingRun.sample))
    let engine = ParakeetEngine(modelDirectory: modelDirectory)
    let recognizer = CountedRecognizer(
      recognizer: try await ParakeetMeetingRecognizer.load(modelDirectory: modelDirectory),
      rig: rig)
    let subtitler = LiveSubtitler(
      LiveSubtitler.Dependencies(
        drain: { rig.drain() },
        drainMine: { [] },
        loadRecognizer: { recognizer },
        translate: { text, _, _ in text },
        discard: { _, _ in },
        status: { _, _ in .installed },
        detect: { _ in nil },
        dictationActive: { rig.dictationActive },
        dictationStarts: { 0 },
        languages: [SubtitleLanguages.english],
        sleep: { try await Task.sleep(for: $0) },
        publish: { _ in },
        log: { nil }),
      choice: SubtitleChoice(source: .language(SubtitleLanguages.english), target: nil),
      showsMine: false)
    var session = 0

    func dictate(_ subtitles: Subtitles) async throws -> Duration {
      try await Task.sleep(for: Self.idle)
      rig.yields(subtitles != .unyielding)
      let drains = rig.drainCount
      let running = subtitles == .stopped ? nil : Task { await subtitler.run() }
      while running != nil && rig.drainCount == drains {
        try await Task.sleep(for: .milliseconds(1))
      }
      session += 1
      rig.send(.start(session: session))
      try await Task.sleep(for: hold)
      rig.send(.stop(session: session, reason: .releasedHold))
      let elapsed = try await ContinuousClock().measure {
        _ = try await engine.transcribe(phrase, languages: .pinned("en"), deadline: .seconds(60))
      }
      if let running {
        try await Task.sleep(for: Self.after)
        running.cancel()
        await running.value
      }
      return elapsed
    }

    for subtitles in [Subtitles.stopped, .yielding, .unyielding] {
      _ = try await dictate(subtitles)
    }
    var measured: [Subtitles: [Duration]] = [:]
    var passes = 0
    for round in 0..<Self.rounds {
      for subtitles in Self.orders[round % Self.orders.count] {
        let before = rig.completedPasses
        measured[subtitles, default: []].append(try await dictate(subtitles))
        if subtitles == .yielding { passes += rig.completedPasses - before }
      }
    }
    let a = median(measured[.stopped] ?? [])
    let b = median(measured[.yielding] ?? [])
    let c = median(measured[.unyielding] ?? [])
    print(
      "dictation median over \(Self.rounds) rounds: alone \(a) ms,"
        + " beside subtitles \(b) ms (\(passes) passes),"
        + " beside subtitles without the yield \(c) ms")
    #expect(passes >= 20)
    #expect(b <= a * 1.05)
  }
}
