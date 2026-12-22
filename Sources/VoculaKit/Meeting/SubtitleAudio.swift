import Foundation

struct SubtitleAudio: Sendable {
  static let capSeconds = 14.0
  static let callFloorPeak: Float = 0.001
  static let mineFloorPeak: Float = 0.01

  private static let floorSeconds = 1.0

  private let floorPeak: Float
  private(set) var samples: [Float] = []
  private var gone = 0

  init(floorPeak: Float = SubtitleAudio.callFloorPeak) {
    self.floorPeak = floorPeak
  }

  var duration: Double { Double(samples.count) / Double(MeetingRecording.sampleRate) }

  var start: Double { Double(gone) / Double(MeetingRecording.sampleRate) }

  var end: Double { Double(gone + samples.count) / Double(MeetingRecording.sampleRate) }

  var peak: Float { PCMSamples.peak(samples) }

  var canRecognise: Bool { duration >= Self.floorSeconds && peak >= floorPeak }

  var isInaudible: Bool { duration >= Self.floorSeconds && peak < floorPeak }

  mutating func append(_ runs: [MeetingRun]) {
    for run in runs {
      samples.append(contentsOf: run.samples.map(MeetingRun.value))
    }
    let cap = Int(Self.capSeconds) * MeetingRecording.sampleRate
    if samples.count > cap { remove(samples.count - cap) }
  }

  mutating func drop(seconds: Double) {
    let wanted = (seconds * Double(MeetingRecording.sampleRate)).rounded()
    guard wanted > 0 else { return }
    remove(wanted < Double(samples.count) ? Int(wanted) : samples.count)
  }

  mutating func empty() {
    remove(samples.count)
  }

  private mutating func remove(_ count: Int) {
    samples.removeFirst(count)
    gone += count
  }

  func boosted() -> [Float] {
    PCMSamples.boostedIfQuiet(samples)
  }

  static func quietTail(_ boosted: [Float]) -> Bool {
    let tail = MeetingRecording.sampleRate / 2
    guard boosted.count >= tail else { return false }
    return rms(boosted.suffix(tail)) < 0.1 * rms(boosted[...])
  }

  private static func rms(_ samples: ArraySlice<Float>) -> Float {
    guard !samples.isEmpty else { return 0 }
    return (samples.reduce(0) { $0 + $1 * $1 } / Float(samples.count)).squareRoot()
  }
}
