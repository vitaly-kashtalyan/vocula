import Foundation
import Testing

@testable import VoculaKit

private struct Noise {
  var state: UInt64

  mutating func next() -> Float {
    state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
    return Float(state >> 40) / Float(1 << 24) * 2 - 1
  }
}

private let rate = 16_000

func syntheticVoice(seconds: Double, seed: UInt64, pitch: Float, level: Float = 0.1) -> [Float] {
  var noise = Noise(state: seed)
  let count = Int(seconds * Double(rate))
  var out = [Float](repeating: 0, count: count)
  var phase: Float = 0
  var start = 0
  while start < count {
    let syllable = 2_000 + Int((noise.next() + 1) * 2_000)
    defer { start += syllable + Int((noise.next() + 1) * 1_500) }
    let tone = pitch * (1 + 0.2 * noise.next())
    for index in start..<min(count, start + syllable) {
      let envelope = sin(Float.pi * Float(index - start) / Float(syllable))
      phase += 2 * Float.pi * tone / Float(rate)
      var sample: Float = 0
      for harmonic in 1...8 { sample += sin(Float(harmonic) * phase) / Float(harmonic) }
      out[index] = level * envelope * envelope * sample
    }
  }
  return out
}

private func silence(seconds: Double) -> [Float] {
  [Float](repeating: 0, count: Int(seconds * Double(rate)))
}

func roomEcho(_ signal: [Float], delay: Int = 480, seed: UInt64 = 7) -> [Float] {
  var noise = Noise(state: seed)
  var taps: [(at: Int, gain: Float)] = [(delay, 0.6)]
  for _ in 0..<24 {
    let at = delay + Int((noise.next() + 1) * 2_000)
    taps.append((at, 0.25 * noise.next() * exp(-Float(at - delay) / 1_500)))
  }
  var out = [Float](repeating: 0, count: signal.count)
  for tap in taps where tap.at < signal.count {
    for index in tap.at..<signal.count { out[index] += tap.gain * signal[index - tap.at] }
  }
  return out
}

func speakerRoom(_ call: [Float]) -> [Float] {
  var noise = Noise(state: 5)
  var previous: Float = 0
  var high: Float = 0
  var low: Float = 0
  let played = call.map { sample -> Float in
    high = 0.95 * (high + sample - previous)
    previous = sample
    low += 0.3 * (high - low)
    return tanh(4 * low) / 4
  }
  let warmup = rate / 2
  return roomEcho(played, delay: 1_600, seed: 5).enumerated().map { index, sample in
    let gain = index < warmup ? 0.35 + 0.65 * Float(index) / Float(warmup) : 1
    return gain * sample + 0.003 * noise.next()
  }
}

private func plus(_ a: [Float], _ b: [Float]) -> [Float] {
  zip(a, b).map { $0 + $1 }
}

private func pcm(_ signal: [Float]) -> [Int16] { signal.map(MeetingRun.sample) }

private func energy<C: Collection>(_ samples: C) -> Double where C.Element == Int16 {
  samples.reduce(0) { $0 + Double($1) * Double($1) }
}

private func difference(_ a: [Int16], _ b: [Int16]) -> [Int16] {
  zip(a, b).map { Int16(clamping: Int($0) - Int($1)) }
}

@Suite struct EchoSuppressorTests {
  @Test func theTransformMatchesTheDefinitionAndInverts() {
    var noise = Noise(state: 3)
    let input = (0..<16).map { _ in noise.next() }
    var real = input
    var imaginary = [Float](repeating: 0, count: 16)
    FourierTransform(size: 16).forward(&real, &imaginary)
    for bin in 0..<16 {
      let angles = (0..<16).map { -2 * Float.pi * Float(bin * $0) / 16 }
      let expectedReal = zip(input, angles).reduce(Float(0)) { $0 + $1.0 * cos($1.1) }
      let expectedImaginary = zip(input, angles).reduce(Float(0)) { $0 + $1.0 * sin($1.1) }
      #expect(abs(real[bin] - expectedReal) < 1e-4)
      #expect(abs(imaginary[bin] - expectedImaginary) < 1e-4)
    }
    FourierTransform(size: 16).inverse(&real, &imaginary)
    #expect(zip(real, input).allSatisfy { abs($0 - $1) < 1e-5 })
  }

  @Test func theirVoiceFromTheSpeakersIsSilenced() {
    let theirs = syntheticVoice(seconds: 10, seed: 1, pitch: 140)
    let heard = pcm(roomEcho(theirs))
    var suppressor = EchoSuppressor()
    let cleaned = suppressor.clean(heard, reference: pcm(theirs))
    #expect(cleaned.suppressed)
    #expect(energy(cleaned.samples) < energy(heard) / 1_000)
  }

  @Test func myVoiceWhileTheyAreSilentIsLeftAsItWas() {
    let theirs = syntheticVoice(seconds: 5, seed: 1, pitch: 140) + silence(seconds: 5)
    let mine = silence(seconds: 6) + syntheticVoice(seconds: 4, seed: 2, pitch: 210)
    let heard = pcm(plus(roomEcho(theirs), mine))
    var suppressor = EchoSuppressor()
    let cleaned = suppressor.clean(heard, reference: pcm(theirs))
    #expect(cleaned.suppressed)
    let untouched = Array(cleaned.samples[96_000...]) == Array(heard[96_000...])
    #expect(untouched)
    #expect(energy(cleaned.samples[..<80_000]) < energy(heard[..<80_000]) / 1_000)
  }

  @Test func withoutAnEchoNothingChanges() {
    let theirs = pcm(syntheticVoice(seconds: 10, seed: 1, pitch: 140))
    let mine = pcm(syntheticVoice(seconds: 10, seed: 2, pitch: 210))
    var suppressor = EchoSuppressor()
    let cleaned = suppressor.clean(mine, reference: theirs)
    let untouched = cleaned.samples == mine
    #expect(!cleaned.suppressed)
    #expect(untouched)
  }

  @Test func myVoiceOverTheirsSurvives() {
    let theirs = syntheticVoice(seconds: 10, seed: 1, pitch: 140)
    let mine = pcm(
      silence(seconds: 3) + syntheticVoice(seconds: 4, seed: 3, pitch: 220, level: 0.2)
        + silence(seconds: 3))
    let heard = pcm(plus(roomEcho(theirs), mine.map(MeetingRun.value)))
    var suppressor = EchoSuppressor()
    let cleaned = suppressor.clean(heard, reference: pcm(theirs))
    let overlap = 48_000..<112_000
    #expect(cleaned.suppressed)
    #expect(energy(cleaned.samples[overlap]) > energy(mine[overlap]) / 2)
    #expect(energy(difference(cleaned.samples, mine)) < energy(difference(heard, mine)) / 4)
  }

  @Test func aSecondOfTheCallCannotRuleTheEchoOut() {
    var noise = Noise(state: 11)
    let theirs = (0..<rate).map { _ in 0.1 * noise.next() }
    let mine = syntheticVoice(seconds: 1, seed: 2, pitch: 210)
    var suppressor = EchoSuppressor()
    _ = suppressor.clean(pcm(mine), reference: pcm(theirs))
    #expect(suppressor.undecided)
  }

  @Test func anotherLagDoesNotReplaceAnEchoThatStillExplainsTheMicrophone() {
    let theirs = syntheticVoice(seconds: 28, seed: 1, pitch: 140)
    let echo = roomEcho(theirs)
    let louderAndLater = roomEcho(theirs, delay: 6_400, seed: 9).map { 3 * $0 }
    let learned = 8 * rate
    let talked = 26 * rate
    var suppressor = EchoSuppressor()
    _ = suppressor.clean(pcm(Array(echo[..<learned])), reference: pcm(Array(theirs[..<learned])))
    for window in [learned..<(14 * rate), (14 * rate)..<talked] {
      _ = suppressor.clean(
        pcm(window.map { echo[$0] + louderAndLater[$0] }), reference: pcm(Array(theirs[window])))
    }
    var out: [Int16] = []
    for start in stride(from: talked, to: talked + 24_000, by: 4_800) {
      let tick = start..<(start + 4_800)
      out += suppressor.clean(pcm(Array(echo[tick])), reference: pcm(Array(theirs[tick]))).samples
    }
    #expect(energy(out) < energy(pcm(Array(echo[talked..<(talked + 24_000)]))) / 1_000)
  }

  @Test func anEchoArrivingLateIsStillFound() {
    let theirs = syntheticVoice(seconds: 10, seed: 1, pitch: 140)
    let heard = pcm(roomEcho(theirs, delay: 4_800))
    var suppressor = EchoSuppressor()
    let cleaned = suppressor.clean(heard, reference: pcm(theirs))
    #expect(cleaned.suppressed)
    #expect(energy(cleaned.samples) < energy(heard) / 1_000)
  }

  @Test func theEchoOfOneWindowIsSilencedInTheNext() {
    let theirs = syntheticVoice(seconds: 10, seed: 1, pitch: 140) + silence(seconds: 2)
    let heard = pcm(roomEcho(theirs, delay: 3_200))
    let split = 160_000
    var suppressor = EchoSuppressor()
    _ = suppressor.clean(Array(heard[..<split]), reference: pcm(Array(theirs[..<split])))
    let next = suppressor.clean(Array(heard[split...]), reference: pcm(Array(theirs[split...])))
    #expect(energy(heard[split...]) > 0)
    #expect(energy(next.samples) < energy(heard[split...]) / 1_000)
  }
}
