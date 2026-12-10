import Foundation
import Testing
import VoculaKit
import VoculaParakeet

private let ultra = FileManager.default.homeDirectoryForCurrentUser
  .appendingPathComponent(
    "Library/Application Support/app.vocula.mac/Models/parakeet-ultra-95eaa59")

private func pinkNoise(seconds: Double, peak: Float, seed: UInt64) -> [Int16] {
  var state = seed
  var (b0, b1, b2): (Float, Float, Float) = (0, 0, 0)
  let raw = (0..<Int(seconds * Double(MeetingRecording.sampleRate))).map { _ -> Float in
    state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
    let white = Float(state >> 40) / Float(1 << 23) - 1
    b0 = 0.99765 * b0 + white * 0.0990460
    b1 = 0.96300 * b1 + white * 0.2965164
    b2 = 0.57000 * b2 + white * 1.0526913
    return b0 + b1 + b2 + white * 0.1848
  }
  let scale = peak / (raw.map(abs).max() ?? 1)
  return raw.map { MeetingRun.sample($0 * scale) }
}

private final class NoiseFeed: @unchecked Sendable {
  private static let chunk = MeetingRecording.sampleRate * 3 / 10

  private let samples: [Int16]
  private let lock = NSLock()
  private var fed = 0
  private var idle = 0
  private var heard: [String] = []
  private var recognised = 0

  init(_ samples: [Int16]) { self.samples = samples }

  var finished: Bool { lock.withLock { idle > 10 } }
  var lines: [String] { lock.withLock { heard } }
  var passes: Int { lock.withLock { recognised } }

  func drain() -> [MeetingRun] {
    lock.withLock {
      guard fed < samples.count else {
        idle += 1
        return []
      }
      let end = min(fed + Self.chunk, samples.count)
      defer { fed = end }
      return [
        MeetingRun(
          start: UInt64(fed) * MeetingRun.nanosPerSample, samples: Array(samples[fed..<end]))
      ]
    }
  }

  func passed() { lock.withLock { recognised += 1 } }

  func publish(_ update: SubtitleUpdate) {
    guard case .line(let line) = update else { return }
    lock.withLock { heard.append(line.text) }
  }
}

private struct CountingRecognizer: MeetingRecognizing {
  let recognizer: ParakeetMeetingRecognizer
  let feed: NoiseFeed

  func recognize(_ samples: [Float], languages: LanguageSelection) async throws -> [TimedText] {
    defer { feed.passed() }
    return try await recognizer.recognize(samples, languages: languages)
  }
}

@Suite(
  "My speech in the subtitles: room noise",
  .enabled(if: FileManager.default.fileExists(atPath: ultra.path), "needs Parakeet Ultra"))
struct MySpeechNoiseTests {
  @Test("A minute of pink noise on the microphone shows no line of mine", arguments: [0.01, 0.03])
  func pinkNoiseShowsNoLine(peak: Float) async throws {
    let feed = NoiseFeed(pinkNoise(seconds: 60, peak: peak, seed: 20_261_210))
    let recognizer = CountingRecognizer(
      recognizer: try await ParakeetMeetingRecognizer.load(modelDirectory: ultra), feed: feed)
    let subtitler = LiveSubtitler(
      LiveSubtitler.Dependencies(
        drain: { [] },
        drainMine: { feed.drain() },
        loadRecognizer: { recognizer },
        translate: { text, _, _ in text },
        discard: { _, _ in },
        status: { _, _ in .installed },
        detect: { _ in nil },
        dictationActive: { false },
        dictationStarts: { 0 },
        languages: [SubtitleLanguages.english],
        sleep: { _ in
          if feed.finished { throw CancellationError() }
          await Task.yield()
        },
        publish: { feed.publish($0) },
        log: { nil }),
      choice: SubtitleChoice(source: .language(SubtitleLanguages.english), target: nil),
      showsMine: true)
    await subtitler.run()
    print("pink noise at peak \(peak): \(feed.passes) passes, lines \(feed.lines)")
    #expect(feed.passes > 0)
    #expect(feed.lines.isEmpty)
  }
}
