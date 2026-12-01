import Foundation

public struct SubtitleAudio: Sendable {
  public static let rate = 16_000
  public static let capSeconds = 14.0

  private static let floorSeconds = 1.0
  private static let floorPeak: Float = 0.001

  public private(set) var samples: [Float] = []

  public init() {}

  public var duration: Double { Double(samples.count) / Double(Self.rate) }

  public var peak: Float { PCMSamples.peak(samples) }

  public var canRecognise: Bool { duration >= Self.floorSeconds && peak >= Self.floorPeak }

  public var isInaudible: Bool { duration >= Self.floorSeconds && peak < Self.floorPeak }

  public mutating func append(_ runs: [MeetingRun]) {
    for run in runs {
      samples.append(contentsOf: run.samples.map { Float($0) / 32768 })
    }
    let cap = Int(Self.capSeconds) * Self.rate
    if samples.count > cap { samples.removeFirst(samples.count - cap) }
  }

  public mutating func drop(seconds: Double) {
    let wanted = (seconds * Double(Self.rate)).rounded()
    guard wanted > 0 else { return }
    samples.removeFirst(wanted < Double(samples.count) ? Int(wanted) : samples.count)
  }

  public mutating func empty() {
    samples.removeAll()
  }

  public func boosted() -> [Float] {
    PCMSamples.boostedIfQuiet(samples)
  }

  public static func quietTail(_ boosted: [Float]) -> Bool {
    let tail = rate / 2
    guard boosted.count >= tail else { return false }
    return rms(boosted.suffix(tail)) < 0.1 * rms(boosted[...])
  }

  private static func rms(_ samples: ArraySlice<Float>) -> Float {
    guard !samples.isEmpty else { return 0 }
    return (samples.reduce(0) { $0 + $1 * $1 } / Float(samples.count)).squareRoot()
  }
}
