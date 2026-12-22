import Testing

@testable import VoculaKit

@Suite(.timeLimit(.minutes(1))) struct SubtitleAudioTests {
  private func run(seconds: Double, value: Int16, start: UInt64 = 0) -> MeetingRun {
    MeetingRun(start: start, samples: Array(repeating: value, count: Int(seconds * 16_000)))
  }

  private func loud(seconds: Double) -> [Float] {
    (0..<Int(seconds * 16_000)).map { $0.isMultiple(of: 2) ? 0.5 : -0.5 }
  }

  @Test func runsAreConcatenatedIgnoringGaps() {
    var audio = SubtitleAudio()
    audio.append([
      MeetingRun(start: 0, samples: [1, 2]),
      MeetingRun(start: 60_000_000_000, samples: [3]),
    ])
    audio.append([MeetingRun(start: 1, samples: [4])])
    #expect(audio.samples == [1, 2, 3, 4].map { Float($0) / 32767 })
    #expect(audio.duration == 4.0 / 16_000)
  }

  @Test func int16IsScaledToUnitFloat() {
    var audio = SubtitleAudio()
    audio.append([MeetingRun(start: 0, samples: [-32767, 0, 32767])])
    #expect(audio.samples == [-1, 0, 1])
    #expect(audio.peak == 1)
  }

  @Test func theBufferIsCappedAt14Seconds() {
    var audio = SubtitleAudio()
    audio.append([run(seconds: 1, value: 1)])
    audio.append([run(seconds: 13, value: 2), run(seconds: 1, value: 3)])
    #expect(audio.samples.count == 14 * 16_000)
    #expect(audio.duration == SubtitleAudio.capSeconds)
    #expect(audio.samples.first == 2.0 / 32767)
    #expect(audio.samples.last == 3.0 / 32767)
  }

  @Test func dropIsClamped() {
    var audio = SubtitleAudio()
    audio.append([run(seconds: 0.5, value: 1), run(seconds: 0.5, value: 2)])
    audio.drop(seconds: -1)
    #expect(audio.samples.count == 16_000)
    audio.drop(seconds: .nan)
    #expect(audio.samples.count == 16_000)
    audio.drop(seconds: 0.5)
    #expect(audio.samples == Array(repeating: 2.0 / 32767, count: 8_000))
    audio.drop(seconds: 100)
    #expect(audio.samples.isEmpty)
    audio.append([run(seconds: 1, value: 1)])
    audio.drop(seconds: .infinity)
    #expect(audio.samples.isEmpty)
  }

  @Test func positionSurvivesTheCap() {
    var audio = SubtitleAudio()
    audio.append([run(seconds: 9, value: 1)])
    #expect(audio.start == 0)
    #expect(audio.end == 9)
    audio.append([run(seconds: 11, value: 1)])
    #expect(audio.start == 6)
    #expect(audio.end == 20)
  }

  @Test func positionSurvivesDropAndEmpty() {
    var audio = SubtitleAudio()
    audio.append([run(seconds: 5, value: 1)])
    audio.drop(seconds: 2)
    #expect(audio.start == 2)
    audio.empty()
    #expect(audio.start == 5)
    audio.append([run(seconds: 1, value: 1)])
    #expect(audio.start == 5)
    #expect(audio.end == 6)
    audio.drop(seconds: 100)
    #expect(audio.start == 6)
    #expect(audio.end == 6)
  }

  @Test func noPassUnderOneSecond() {
    var audio = SubtitleAudio()
    audio.append([run(seconds: 0.99, value: 16384)])
    #expect(!audio.canRecognise)
    #expect(!audio.isInaudible)
    audio.append([run(seconds: 0.01, value: 16384)])
    #expect(audio.canRecognise)
    audio.empty()
    #expect(audio.samples.isEmpty)
    #expect(!audio.canRecognise)
  }

  @Test func quietSpeechIsBoostedNotDropped() {
    var audio = SubtitleAudio()
    audio.append([run(seconds: 1, value: 33)])
    #expect(audio.peak >= 0.001)
    #expect(audio.canRecognise)
    #expect(!audio.isInaudible)
    #expect(PCMSamples.peak(audio.boosted()) >= 0.049)
  }

  @Test func belowTheFloorIsInaudible() {
    var audio = SubtitleAudio()
    audio.append([run(seconds: 1, value: 29)])
    #expect(audio.peak < 0.001)
    #expect(audio.isInaudible)
    #expect(!audio.canRecognise)
  }

  @Test func myFloorIsAboveRoomNoise() {
    var audio = SubtitleAudio(floorPeak: SubtitleAudio.mineFloorPeak)
    audio.append([run(seconds: 1, value: 300)])
    #expect(audio.isInaudible)
    #expect(!audio.canRecognise)
    audio.empty()
    audio.append([run(seconds: 1, value: 330)])
    #expect(audio.canRecognise)
  }

  @Test func quietTailDetected() {
    #expect(SubtitleAudio.quietTail(loud(seconds: 2) + Array(repeating: 0, count: 8_000)))
    #expect(!SubtitleAudio.quietTail(loud(seconds: 2.5)))
    #expect(!SubtitleAudio.quietTail(Array(repeating: 0, count: 7_999)))
    #expect(!SubtitleAudio.quietTail([]))
  }
}
