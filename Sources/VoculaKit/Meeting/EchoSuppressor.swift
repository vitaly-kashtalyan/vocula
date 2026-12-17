import Foundation

struct EchoSuppressor: Sendable {
  static let frameSize = 512
  static let hop = frameSize / 2
  static let lags = -2...31
  static let warmupFrames = 24
  static let reverbDecays: [Float] = [0.5, 0.6, 0.7, 0.8]
  static let nextFrameShare: Float = 0.5
  static let overestimate: Float = 4
  static let echoOnlyBelow: Float = 8
  static let minimumCorrelation: Float = 0.3
  static let minimumActiveFrames = 50
  static let activeLevel: Float = 0.03
  static let voiceBins = 6...128
  static let historySamples = (lags.upperBound + warmupFrames + 2) * hop
  static let contextSamples = 4 * MeetingRecording.sampleRate
  static let farSamples = contextSamples + historySamples
  static let analysisEvery = MeetingRecording.sampleRate
  static let leastExplained: Float = 0.1

  private struct Path: Sendable {
    let lag: Int
    let decay: Float
    let coupling: [Float]

    func predicted(from source: [Float]) -> Float {
      EchoSuppressor.voiceBins.reduce(0) { $0 + coupling[$1] * source[$1] }
    }
  }

  private enum Verdict: Sendable {
    case undecided
    case absent
    case echo(Path)
  }

  private enum Evidence {
    case unknown
    case absent
    case echo(lag: Int)
  }

  private static let bins = frameSize / 2 + 1
  private static let transform = FourierTransform(size: frameSize)
  private static let window = (0..<frameSize).map {
    sin(Float.pi * Float($0) / Float(frameSize))
  }

  private var history: [Float] = []
  private var heard: [Float] = []
  private var verdict = Verdict.undecided
  private var sinceAnalysis = analysisEvery

  var undecided: Bool {
    if case .undecided = verdict { true } else { false }
  }

  mutating func restart(preceding reference: [Int16]) {
    history = reference.suffix(Self.farSamples).map(MeetingRun.value)
    heard = []
  }

  mutating func clean(_ mic: [Int16], reference: [Int16]) -> (samples: [Int16], suppressed: Bool) {
    let far = (0..<mic.count).map { $0 < reference.count ? MeetingRun.value(reference[$0]) : 0 }
    let signal = [Float](repeating: 0, count: Self.farSamples - history.count) + history + far
    let near = heard + mic.map(MeetingRun.value)
    let fresh = heard.count
    history = Array(signal.suffix(Self.farSamples))
    heard = Array(near.suffix(Self.contextSamples))
    sinceAnalysis = min(Self.analysisEvery, sinceAnalysis + mic.count)
    guard mic.contains(where: { $0 != 0 }), signal.contains(where: { $0 != 0 }) else {
      return (mic, false)
    }
    let frames = near.count / Self.hop + 2
    let analyse =
      near.count >= Self.contextSamples && (undecided || sinceAnalysis >= Self.analysisEvery)
    let firstFrame = analyse ? 0 : max(0, fresh / Self.hop - 1)
    var spectra = (firstFrame..<frames).map {
      Self.spectrum(of: near, from: ($0 - 1) * Self.hop)
    }
    let nearPower = spectra.map(Self.power)
    let farStart = signal.count - near.count
    let firstFar = -(Self.lags.upperBound + Self.warmupFrames)
    let farPower = ((firstFrame + firstFar)...(frames - Self.lags.lowerBound)).map {
      Self.power(Self.spectrum(of: signal, from: farStart + ($0 - 1) * Self.hop))
    }
    if analyse {
      sinceAnalysis = 0
      verdict = Self.judged(verdict, near: nearPower, far: farPower, firstFar: firstFar)
    }
    guard case .echo(let path) = verdict else { return (mic, false) }
    let echo = Self.aligned(
      farPower, decay: path.decay, lag: path.lag, frames: nearPower.count, firstFar: firstFar)
    var out = [Float](repeating: 0, count: mic.count)
    for (frame, local) in zip(firstFrame..<frames, nearPower.indices) {
      let start = (frame - 1) * Self.hop
      guard start + Self.frameSize > fresh else { continue }
      let source = echo[local]
      let echoOnly =
        Self.voiceSum(nearPower[local]) < Self.echoOnlyBelow * path.predicted(from: source)
      var (real, imaginary) = spectra[local]
      spectra[local] = ([], [])
      for bin in 0..<Self.bins {
        let power = nearPower[local][bin]
        guard power > 0 else { continue }
        let gain =
          echoOnly ? 0 : max(0, 1 - Self.overestimate * path.coupling[bin] * source[bin] / power)
        let amplitude = gain.squareRoot()
        real[bin] *= amplitude
        imaginary[bin] *= amplitude
        guard bin > 0, bin < Self.frameSize / 2 else { continue }
        real[Self.frameSize - bin] *= amplitude
        imaginary[Self.frameSize - bin] *= amplitude
      }
      Self.transform.inverse(&real, &imaginary)
      for index in 0..<Self.frameSize where out.indices.contains(start + index - fresh) {
        out[start + index - fresh] += real[index] * Self.window[index]
      }
    }
    return (out.map(MeetingRun.sample), true)
  }

  private static func judged(_ verdict: Verdict, near: [[Float]], far: [[Float]], firstFar: Int)
    -> Verdict
  {
    let kept: Path? = if case .echo(let path) = verdict { path } else { nil }
    func stillHeard() -> Bool {
      guard let kept else { return false }
      let echo = aligned(
        far, decay: kept.decay, lag: kept.lag, frames: near.count, firstFar: firstFar)
      return explains(ratios(of: kept, echo: echo, near: near))
    }
    switch evidence(near: near, far: far, firstFar: firstFar) {
    case .unknown: return verdict
    case .absent: return stillHeard() ? verdict : .absent
    case .echo(let lag):
      if let kept, abs(kept.lag - lag) > 1, stillHeard() { return verdict }
      return fit(lag: lag, near: near, far: far, firstFar: firstFar).map(Verdict.echo) ?? verdict
    }
  }

  private static func evidence(near: [[Float]], far: [[Float]], firstFar: Int) -> Evidence {
    let nearLevel = near.map { voiceSum($0).squareRoot() }
    let farLevel = far.map { voiceSum($0).squareRoot() }
    let loudest = farLevel.max() ?? 0
    guard loudest > 0 else { return .unknown }
    let floor = loudest * activeLevel * activeLevel
    let nearLog = nearLevel.map { log($0 + floor) }
    let farLog = farLevel.map { log($0 + floor) }
    let best = lags.compactMap { lag -> (lag: Int, correlation: Float)? in
      var nearPart: [Float] = []
      var farPart: [Float] = []
      for frame in near.indices {
        let index = frame - lag - firstFar
        guard farLevel.indices.contains(index), farLevel[index] >= loudest * activeLevel else {
          continue
        }
        nearPart.append(nearLog[frame])
        farPart.append(farLog[index])
      }
      guard nearPart.count >= minimumActiveFrames else { return nil }
      return (lag, correlation(nearPart, farPart))
    }.max { $0.correlation < $1.correlation }
    guard let best else { return .unknown }
    return best.correlation >= minimumCorrelation ? .echo(lag: best.lag) : .absent
  }

  private static func fit(lag: Int, near: [[Float]], far: [[Float]], firstFar: Int) -> Path? {
    let best = reverbDecays.map { decay -> (path: Path, ratios: [Float]) in
      let echo = aligned(far, decay: decay, lag: lag, frames: near.count, firstFar: firstFar)
      let sounding = active(echo)
      let coupling = (0..<bins).map { bin in
        median(sounding.compactMap { echo[$0][bin] > 0 ? near[$0][bin] / echo[$0][bin] : nil })
      }
      let path = Path(lag: lag, decay: decay, coupling: coupling)
      return (path, ratios(of: path, echo: echo, near: near))
    }.min { overshoot($0.ratios) < overshoot($1.ratios) }
    guard let best, explains(best.ratios) else { return nil }
    return best.path
  }

  private static func aligned(
    _ far: [[Float]], decay: Float, lag: Int, frames: Int, firstFar: Int
  ) -> [[Float]] {
    let echo = reverberant(far, decay: decay)
    return (0..<frames).map { echo[$0 - lag - firstFar] }
  }

  private static func active(_ echo: [[Float]]) -> [Int] {
    let levels = echo.map(voiceSum)
    let loudest = levels.max() ?? 0
    return levels.indices.filter {
      levels[$0] > 0 && levels[$0] >= loudest * activeLevel * activeLevel
    }
  }

  private static func ratios(of path: Path, echo: [[Float]], near: [[Float]]) -> [Float] {
    active(echo).compactMap { frame -> Float? in
      let predicted = path.predicted(from: echo[frame])
      return predicted > 0 ? voiceSum(near[frame]) / predicted : nil
    }.sorted()
  }

  private static func overshoot(_ ratios: [Float]) -> Float {
    quantile(ratios, tenths: 9) ?? .infinity
  }

  private static func explains(_ ratios: [Float]) -> Bool {
    (quantile(ratios, tenths: 1) ?? 0) >= leastExplained
  }

  private static func median(_ values: [Float]) -> Float {
    quantile(values.sorted(), tenths: 5) ?? 0
  }

  private static func quantile(_ sorted: [Float], tenths: Int) -> Float? {
    sorted.isEmpty ? nil : sorted[sorted.count * tenths / 10]
  }

  private static func reverberant(_ power: [[Float]], decay: Float) -> [[Float]] {
    var out = power
    var tail = [Float](repeating: 0, count: bins)
    for frame in power.indices {
      for bin in 0..<bins {
        tail[bin] = power[frame][bin] + tail[bin] * decay
        let next = frame + 1 < power.count ? power[frame + 1][bin] * nextFrameShare : 0
        out[frame][bin] = tail[bin] + next
      }
    }
    return out
  }

  private static func spectrum(of signal: [Float], from start: Int) -> (
    real: [Float], imaginary: [Float]
  ) {
    var real = [Float](repeating: 0, count: frameSize)
    var imaginary = [Float](repeating: 0, count: frameSize)
    for index in 0..<frameSize where signal.indices.contains(start + index) {
      real[index] = signal[start + index] * window[index]
    }
    transform.forward(&real, &imaginary)
    return (real, imaginary)
  }

  private static func power(_ spectrum: (real: [Float], imaginary: [Float])) -> [Float] {
    (0..<bins).map {
      spectrum.real[$0] * spectrum.real[$0] + spectrum.imaginary[$0] * spectrum.imaginary[$0]
    }
  }

  private static func voiceSum(_ power: [Float]) -> Float {
    voiceBins.reduce(0) { $0 + power[$1] }
  }

  private static func correlation(_ a: [Float], _ b: [Float]) -> Float {
    let count = Float(a.count)
    let meanA = a.reduce(0, +) / count
    let meanB = b.reduce(0, +) / count
    var product: Float = 0
    var squareA: Float = 0
    var squareB: Float = 0
    for index in a.indices {
      let x = a[index] - meanA
      let y = b[index] - meanB
      product += x * y
      squareA += x * x
      squareB += y * y
    }
    return squareA > 0 && squareB > 0 ? product / (squareA * squareB).squareRoot() : 0
  }
}
