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

private final class TickFeed: @unchecked Sendable {
  private static let chunk = MeetingRecording.sampleRate * 3 / 10
  private static let origin: UInt64 = 5_000_000_000

  private let call: [Int16]
  private let mic: [Int16]
  private let lock = NSLock()
  private var now = 0
  private var callFed = 0
  private var micFed = 0
  private var shown: [SubtitleLine] = []
  private var recognised = 0

  init(call: [Int16] = [], mic: [Int16]) {
    self.call = call
    self.mic = mic
  }

  var finished: Bool { lock.withLock { now > max(call.count, mic.count) + 10 * Self.chunk } }
  var lines: [SubtitleLine] { lock.withLock { shown } }
  var passes: Int { lock.withLock { recognised } }

  func tick() { lock.withLock { now += Self.chunk } }

  func drainCall() -> [MeetingRun] {
    lock.withLock {
      defer { callFed = min(now, call.count) }
      return Self.runs(call, from: callFed, to: now)
    }
  }

  func drainMic() -> [MeetingRun] {
    lock.withLock {
      defer { micFed = min(now, mic.count) }
      return Self.runs(mic, from: micFed, to: now)
    }
  }

  func passed() { lock.withLock { recognised += 1 } }

  func publish(_ update: SubtitleUpdate) {
    guard case .line(let line) = update else { return }
    lock.withLock { shown.append(line) }
  }

  func subtitler(_ recognizer: any MeetingRecognizing) -> LiveSubtitler {
    LiveSubtitler(
      LiveSubtitler.Dependencies(
        drain: { self.drainCall() },
        drainMine: { self.drainMic() },
        loadRecognizer: { recognizer },
        translate: { text, _, _ in text },
        discard: { _, _ in },
        status: { _, _ in .installed },
        detect: { _ in nil },
        dictationActive: { false },
        dictationStarts: { 0 },
        languages: [SubtitleLanguages.english],
        sleep: { _ in
          self.tick()
          if self.finished { throw CancellationError() }
          await Task.yield()
        },
        clock: { .now },
        publish: { self.publish($0) },
        log: { nil }),
      choice: SubtitleChoice(source: .language(SubtitleLanguages.english), target: nil),
      showsMine: true)
  }

  private static func runs(_ samples: [Int16], from fed: Int, to now: Int) -> [MeetingRun] {
    let end = min(now, samples.count)
    guard fed < end else { return [] }
    return [
      MeetingRun(
        start: origin + UInt64(fed) * MeetingRun.nanosPerSample,
        samples: Array(samples[fed..<end]))
    ]
  }
}

@Suite(
  "My speech in the subtitles: room noise",
  .enabled(if: FileManager.default.fileExists(atPath: ultra.path), "needs Parakeet Ultra"))
struct MySpeechNoiseTests {
  @Test("A minute of pink noise on the microphone shows no line of mine", arguments: [0.01, 0.03])
  func pinkNoiseShowsNoLine(peak: Float) async throws {
    let feed = TickFeed(mic: pinkNoise(seconds: 60, peak: peak, seed: 20_261_210))
    let recognizer = CountedRecognizer(
      recognizer: try await ParakeetMeetingRecognizer.load(modelDirectory: ultra),
      passed: { feed.passed() })
    await feed.subtitler(recognizer).run()
    print("pink noise at peak \(peak): \(feed.passes) passes, lines \(feed.lines.map(\.text))")
    #expect(feed.passes > 0)
    #expect(feed.lines.isEmpty)
  }
}

@Suite(
  "My speech in the subtitles: the call from the speakers",
  .enabled(if: FileManager.default.fileExists(atPath: ultra.path), "needs Parakeet Ultra"))
struct MySpeechEchoTests {
  @Test func theCallFromTheSpeakersIsNotShownAsMine() async throws {
    let (call, mic) = try speakerScenario()
    let feed = TickFeed(call: call.map(MeetingRun.sample), mic: mic.map(MeetingRun.sample))
    await feed.subtitler(try await ParakeetMeetingRecognizer.load(modelDirectory: ultra)).run()
    let lines = feed.lines
    print("ECHO-LIVE \(lines.map { "\($0.mine ? "me" : "them"): \($0.text)" })")
    let myLines = lines.filter(\.mine).map(\.text)
    #expect(myLines.contains(where: hasCyrillic))
    #expect(!myLines.contains(where: hasLatin))
    #expect(lines.filter { !$0.mine }.map(\.text).contains(where: hasLatin))
  }
}
