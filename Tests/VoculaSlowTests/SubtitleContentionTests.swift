import Foundation
import Testing
import VoculaKit
import VoculaParakeet

private let modelDirectory = FileManager.default.homeDirectoryForCurrentUser
  .appendingPathComponent(
    "Library/Application Support/app.vocula.mac/Models/parakeet-ultra-95eaa59")

private let liveDiarizerModel =
  ProcessInfo.processInfo.environment["VOCULA_LIVE_DIARIZER_MODEL"].map(URL.init(fileURLWithPath:))
  ?? modelDirectory.deletingLastPathComponent().appendingPathComponent("live-diarizer-25a90f9")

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

  private struct Feed {
    var fed = 0
    var drained = ContinuousClock.now
  }

  private let voices: [Int16]
  private let lock = NSLock()
  private var call = Feed()
  private var mine = Feed()
  private var drains = 0
  private var yield = SubtitleYield()
  private var yielding = true
  private var passes = 0
  private var minePasses = 0
  private var predictions = 0
  private var mineDrainedLast = false

  init(voices: [Int16]) { self.voices = voices }

  var completedPasses: Int { lock.withLock { passes } }

  var completedMinePasses: Int { lock.withLock { minePasses } }

  var completedPredictions: Int { lock.withLock { predictions } }

  func predicted() { lock.withLock { predictions += 1 } }

  var dictationStarts: Int { lock.withLock { yielding ? yield.starts : 0 } }

  var drainCount: Int { lock.withLock { drains } }

  var dictationActive: Bool {
    lock.withLock { yielding && yield.isActive(at: DispatchTime.now().uptimeNanoseconds) }
  }

  func yields(_ yielding: Bool) { lock.withLock { self.yielding = yielding } }

  func send(_ signal: DictationSignal) {
    lock.withLock { yield.apply(signal, at: DispatchTime.now().uptimeNanoseconds) }
  }

  func passed() {
    lock.withLock {
      if mineDrainedLast { minePasses += 1 } else { passes += 1 }
    }
  }

  func drain() -> [MeetingRun] {
    lock.withLock {
      drains += 1
      mineDrainedLast = false
      return due(&call)
    }
  }

  func drainMine() -> [MeetingRun] {
    lock.withLock {
      mineDrainedLast = true
      return due(&mine)
    }
  }

  private func due(_ feed: inout Feed) -> [MeetingRun] {
    let due = Int((ContinuousClock.now - feed.drained) / Self.chunk)
    feed.drained += Self.chunk * due
    return (0..<due).map { _ in nextChunk(&feed) }
  }

  private func nextChunk(_ feed: inout Feed) -> MeetingRun {
    let count = Int(Double(MeetingRecording.sampleRate) * (Self.chunk / .seconds(1)))
    let samples = (0..<count).map { voices[(feed.fed + $0) % voices.count] }
    defer { feed.fed += count }
    return MeetingRun(start: UInt64(feed.fed) * MeetingRun.nanosPerSample, samples: samples)
  }
}

struct CountedRecognizer: MeetingRecognizing {
  let recognizer: ParakeetMeetingRecognizer
  let passed: @Sendable () -> Void

  func recognize(_ samples: [Float], languages: LanguageSelection) async throws -> [TimedText] {
    let words = try await recognizer.recognize(samples, languages: languages)
    passed()
    return words
  }
}

private struct CountedDiarizer: LiveDiarizing {
  let diarizer: NemotronLiveDiarizer
  let predicted: @Sendable () -> Void

  func hear(_ samples: [Float]) async throws -> LiveTurns {
    let turns = try await diarizer.hear(samples)
    predicted()
    return turns
  }

  func startOver() async { await diarizer.startOver() }
}

@Suite(
  "Dictation beside live subtitles", .serialized,
  .enabled(
    if: measuring, "needs the Parakeet and live speaker models and VOCULA_CONTENTION=1"))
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

  private static func subtitler(
    _ rig: ContentionRig, _ recognizer: CountedRecognizer, showsMine: Bool
  ) -> LiveSubtitler {
    LiveSubtitler(
      LiveSubtitler.Dependencies(
        drain: { rig.drain() },
        drainMine: { rig.drainMine() },
        loadRecognizer: { recognizer },
        translate: { text, _, _ in text },
        discard: { _, _ in },
        status: { _, _ in .installed },
        detect: { _ in nil },
        dictationActive: { rig.dictationActive },
        dictationStarts: { rig.dictationStarts },
        languages: [SubtitleLanguages.english],
        sleep: { try await Task.sleep(for: $0) },
        clock: { .now },
        publish: { _ in },
        log: { nil }),
      choice: SubtitleChoice(source: .language(SubtitleLanguages.english), target: nil),
      showsMine: showsMine)
  }

  @Test(
    "Dictation's transcription takes no longer while both subtitle streams run on a second Parakeet"
  )
  func dictationIsNotSlowedBySubtitles() async throws {
    let phrase = try fixture("en-phrase")
    let hold = Duration.seconds(Double(phrase.count) / Double(MeetingRecording.sampleRate))
    let rig = ContentionRig(voices: try fixture("two-voices").map(MeetingRun.sample))
    let engine = ParakeetEngine(modelDirectory: modelDirectory)
    let recognizer = CountedRecognizer(
      recognizer: try await ParakeetMeetingRecognizer.load(modelDirectory: modelDirectory),
      passed: { rig.passed() })
    let subtitler = Self.subtitler(rig, recognizer, showsMine: true)
    await subtitler.nameSpeakers(
      with: CountedDiarizer(
        diarizer: try await NemotronLiveDiarizer.load(modelDirectory: liveDiarizerModel),
        predicted: { rig.predicted() }))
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
    var predictions: [Int] = []
    for round in 0..<Self.rounds {
      for subtitles in Self.orders[round % Self.orders.count] {
        let (before, predicted) = (rig.completedPasses, rig.completedPredictions)
        measured[subtitles, default: []].append(try await dictate(subtitles))
        if subtitles == .yielding {
          passes += rig.completedPasses - before
          predictions.append(rig.completedPredictions - predicted)
        }
      }
    }
    let a = median(measured[.stopped] ?? [])
    let b = median(measured[.yielding] ?? [])
    let c = median(measured[.unyielding] ?? [])
    print(
      "dictation median over \(Self.rounds) rounds: alone \(a) ms,"
        + " beside subtitles \(b) ms (\(passes) passes of the call, \(rig.completedMinePasses) of mine,"
        + " \(predictions) pieces heard for speakers),"
        + " beside subtitles without the yield \(c) ms")
    #expect(passes >= 20)
    #expect(predictions.allSatisfy { $0 > 0 })
    #expect(b <= a * 1.05)
  }

  @Test("Dictation's transcription takes no longer while the live speaker model loads")
  func dictationIsNotSlowedByALoad() async throws {
    let phrase = try fixture("en-phrase")
    let engine = ParakeetEngine(modelDirectory: modelDirectory)
    func dictate(loading: Bool) async throws -> Duration {
      try await Task.sleep(for: .seconds(1))
      let load =
        loading
        ? Task { try await NemotronLiveDiarizer.load(modelDirectory: liveDiarizerModel) } : nil
      let elapsed = try await ContinuousClock().measure {
        _ = try await engine.transcribe(phrase, languages: .pinned("en"), deadline: .seconds(60))
      }
      _ = try await load?.value
      return elapsed
    }
    for loading in [false, true] { _ = try await dictate(loading: loading) }
    var measured: [Bool: [Duration]] = [:]
    for round in 0..<Self.rounds {
      for loading in [round % 2 == 0, round % 2 != 0] {
        measured[loading, default: []].append(try await dictate(loading: loading))
      }
    }
    let (alone, beside) = (median(measured[false] ?? []), median(measured[true] ?? []))
    print(
      "dictation median over \(Self.rounds) rounds: alone \(alone) ms, beside a load \(beside) ms")
    #expect(beside <= alone * 1.05)
  }
}
