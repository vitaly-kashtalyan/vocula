import Foundation
import Testing

@testable import VoculaKit

private let tick = 4_800
private let base: UInt64 = 7_000_000_000

private func runs(_ samples: [Float], from first: Int = 0) -> [MeetingRun] {
  stride(from: 0, to: samples.count, by: tick).map { index in
    MeetingRun(
      start: base + UInt64(first + index) * MeetingRun.nanosPerSample,
      samples: samples[index..<min(index + tick, samples.count)].map(MeetingRun.sample))
  }
}

private func played(
  call: [Float], mic: [Float], skipping skipped: Range<Int> = 0..<0
) -> [Float] {
  var echo = SubtitleEcho()
  var out: [Float] = []
  for (callRun, micRun) in zip(runs(call), runs(mic)) {
    echo.hear([callRun])
    let at = out.count
    guard !skipped.contains(at) else {
      out += [Float](repeating: 0, count: micRun.samples.count)
      continue
    }
    out += echo.clean([micRun]).flatMap { $0.samples.map(MeetingRun.value) }
  }
  return out
}

private func energy(_ samples: ArraySlice<Float>) -> Float {
  samples.reduce(0) { $0 + $1 * $1 }
}

struct SubtitleEchoTests {
  @Test func theirVoiceFromTheSpeakersNeverReachesMyLines() {
    let theirs = syntheticVoice(seconds: 10, seed: 1, pitch: 140)
    let mic = roomEcho(theirs)
    let out = played(call: theirs, mic: mic)
    let quiet = energy(out[...]) < energy(mic[...]) / 1_000
    #expect(quiet)
  }

  @Test func myVoiceBesideASilentCallIsUnchanged() {
    let mine = syntheticVoice(seconds: 6, seed: 2, pitch: 210)
    let out = played(call: [Float](repeating: 0, count: mine.count), mic: mine)
    let same = out.map(MeetingRun.sample) == mine.map(MeetingRun.sample)
    #expect(same)
  }

  @Test func onHeadphonesMyVoiceIsShownOnceTheCallIsRuledOut() {
    let theirs = syntheticVoice(seconds: 10, seed: 1, pitch: 140)
    let mine = syntheticVoice(seconds: 10, seed: 2, pitch: 210)
    let out = played(call: theirs, mic: mine)
    let same = out[72_000...].map(MeetingRun.sample) == mine[72_000...].map(MeetingRun.sample)
    #expect(same)
  }

  @Test func myMicrophoneReadAfterTheCallStillLosesTheirVoice() {
    let theirs = syntheticVoice(seconds: 10, seed: 1, pitch: 140)
    let mic = roomEcho(theirs)
    let late = 3_200
    var echo = SubtitleEcho()
    var out: [Float] = []
    for (index, callRun) in runs(theirs).enumerated() {
      echo.hear([callRun])
      let from = min(mic.count, index == 0 ? 0 : index * tick + late)
      let upTo = min(mic.count, (index + 1) * tick + late)
      guard from < upTo else { continue }
      let micRun = MeetingRun(
        start: base + UInt64(from) * MeetingRun.nanosPerSample,
        samples: mic[from..<upTo].map(MeetingRun.sample))
      out += echo.clean([micRun]).flatMap { $0.samples.map(MeetingRun.value) }
    }
    let quiet = energy(out[...]) < energy(mic[...]) / 1_000
    #expect(quiet)
  }

  @Test func theirVoiceFromSlowSpeakersNeverReachesMyLines() {
    let theirs = zip(
      syntheticVoice(seconds: 10, seed: 1, pitch: 140),
      syntheticVoice(seconds: 10, seed: 3, pitch: 180)
    ).map { $0 + $1 }
    let mic = roomEcho(theirs, delay: 4_800)
    let out = played(call: theirs, mic: mic)
    let quiet = energy(out[...]) < energy(mic[...]) / 1_000
    #expect(quiet)
  }

  @Test func forgettingDropsWhatWaitsForTheCall() {
    let call = runs(syntheticVoice(seconds: 1, seed: 1, pitch: 140))
    var echo = SubtitleEcho()
    echo.hear([call[0]])
    let mine = MeetingRun(start: base, samples: [Int16](repeating: 100, count: 2 * tick))
    let first = echo.clean([mine]).flatMap(\.samples).count
    echo.forget()
    echo.hear([call[1]])
    let second = echo.clean([]).flatMap(\.samples).count
    #expect(first == tick)
    #expect(second == 0)
  }

  @Test func aGapInMyMicrophoneKeepsWhatWasLearned() {
    let theirs = syntheticVoice(seconds: 12, seed: 1, pitch: 140)
    let mic = roomEcho(theirs)
    let out = played(call: theirs, mic: mic, skipping: 96_000..<128_000)
    let afterGap = 128_000..<(128_000 + 2 * tick)
    let quiet = energy(out[afterGap]) < energy(mic[afterGap]) / 1_000
    #expect(quiet)
  }

  @Test func theCallFromSmallDistortingSpeakersIsSilencedFromItsFirstWord() {
    let theirs = syntheticVoice(seconds: 10, seed: 1, pitch: 140)
    let mic = speakerRoom(theirs)
    let out = played(call: theirs, mic: mic)
    let quiet = energy(out[...]) < energy(mic[...]) / 100
    #expect(quiet)
  }

  @Test func theFirstTickAfterAGapKeepsALateEchoOut() {
    let theirs = syntheticVoice(seconds: 12, seed: 1, pitch: 140)
    let mic = roomEcho(theirs, delay: 6_400)
    let gap = 96_000..<(96_000 + 2 * tick)
    let out = played(call: theirs, mic: mic, skipping: gap)
    let afterGap = gap.upperBound..<(gap.upperBound + tick)
    let quiet = energy(out[afterGap]) < energy(mic[afterGap]) / 1_000
    #expect(quiet)
  }

  @Test func myAudioWaitsUpToTwoSecondsForACallThatStoppedArriving() {
    var echo = SubtitleEcho()
    echo.hear(runs(syntheticVoice(seconds: 3, seed: 1, pitch: 140)))
    let released = runs(syntheticVoice(seconds: 6, seed: 2, pitch: 210)).map {
      echo.clean([$0]).reduce(0) { $0 + $1.samples.count }
    }
    let covered = [Int](repeating: tick, count: 10)
    let waiting = [Int](repeating: 0, count: 6)
    #expect(released == covered + waiting + [7 * tick] + [Int](repeating: tick, count: 3))
  }
}
