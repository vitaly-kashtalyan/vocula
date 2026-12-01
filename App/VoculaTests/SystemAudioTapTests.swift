import CoreAudio
import Foundation
import Testing
import VoculaKit

@testable import Vocula

private func pcm(rate: Double, channels: UInt32 = 1, float: Bool = true, bits: UInt32 = 32)
  -> AudioStreamBasicDescription
{
  let flags = float ? kAudioFormatFlagIsFloat : kAudioFormatFlagIsSignedInteger
  return AudioStreamBasicDescription(
    mSampleRate: rate, mFormatID: kAudioFormatLinearPCM,
    mFormatFlags: flags | kAudioFormatFlagIsPacked, mBytesPerPacket: bits / 8 * channels,
    mFramesPerPacket: 1, mBytesPerFrame: bits / 8 * channels, mChannelsPerFrame: channels,
    mBitsPerChannel: bits, mReserved: 0)
}

private func feed(_ block: AudioDeviceIOBlock, _ frames: [Float], host: UInt64) {
  var frames = frames
  frames.withUnsafeMutableBytes { bytes in
    var input = AudioBufferList(
      mNumberBuffers: 1,
      mBuffers: AudioBuffer(
        mNumberChannels: 1, mDataByteSize: UInt32(bytes.count), mData: bytes.baseAddress))
    var output = AudioBufferList()
    var stamp = AudioTimeStamp()
    stamp.mHostTime = host
    stamp.mFlags = .hostTimeValid
    var now = AudioTimeStamp()
    var outputTime = AudioTimeStamp()
    block(&now, &input, &stamp, &output, &outputTime)
  }
}

private let pinnedHost: UInt64 = 1_000_000_000
private let pinnedCallbacks: [(frames: [Float], host: UInt64)] = [
  ([0, 0.25, -0.25, 0.5], pinnedHost),
  ([-0.5, 1, -1, 0.125], pinnedHost + 2_000),
  ([0.75, -0.75, 0.0625, -0.0625], pinnedHost + 48_000_000),
]
private let pinnedSamples: [[Int16]] = [
  [0, 8192, -8192, 16384, -16384, 32767, -32767, 4096],
  [24575, -24575, 2048, -2048],
]
private let pinnedStarts = [pinnedHost, pinnedHost + 48_000_000].map(AudioConvertHostTimeToNanos)

private func identityDrain(_ buffer: TrackBuffer) -> TrackDrain {
  buffer.drain { samples, _ in Array(samples) }
}

private func feedThePinnedPattern(_ block: AudioDeviceIOBlock) {
  for callback in pinnedCallbacks { feed(block, callback.frames, host: callback.host) }
}

@Suite struct SystemAudioTapTests {
  @Test func aSecondCopyCreatesNoTap() async {
    let calls = MeetingCallCounter()
    let tap = SystemAudioTap(outputs: {
      calls.increment()
      return ([], nil)
    })
    await #expect(throws: MeetingFailure.secondCopy) { try await tap.start() }
    #expect(calls.value == 0)
  }

  @Test func aStartAfterStopThrowsAtOnce() async {
    let calls = MeetingCallCounter()
    let tap = SystemAudioTap(outputs: {
      calls.increment()
      return ([], nil)
    })
    tap.stop()
    await #expect(throws: MeetingFailure.failed(step: "abandoned", code: 0)) {
      try await tap.start()
    }
    #expect(calls.value == 0)
  }

  @Test func theAggregateIsNamedSoDictationNeverSeesIt() throws {
    let tapUUID = UUID()
    let composition = try #require(
      SystemAudioTap.composition(
        clockUID: "spk", tapUUID: tapUUID, aggregateUID: MeetingAggregate.uid(UUID())))
    let uid = try #require(composition[kAudioAggregateDeviceUIDKey] as? String)
    let name = try #require(composition[kAudioAggregateDeviceNameKey] as? String)
    #expect(SyntheticInputDevice.isKnownSynthetic(uid: uid, name: name))
    #expect(composition[kAudioAggregateDeviceIsPrivateKey] as? Bool == true)
    #expect(composition[kAudioAggregateDeviceIsStackedKey] as? Bool == false)
    #expect(composition[kAudioAggregateDeviceMainSubDeviceKey] as? String == "spk")
    #expect(composition[kAudioAggregateDeviceTapAutoStartKey] == nil)
    #expect(
      composition[kAudioAggregateDeviceSubDeviceListKey] as? [[String: String]] == [
        [kAudioSubDeviceUIDKey: "spk"]
      ])
    let taps = try #require(composition[kAudioAggregateDeviceTapListKey] as? [[String: Any]])
    #expect(taps.count == 1)
    #expect(taps.first?[kAudioSubTapUIDKey] as? String == tapUUID.uuidString)
    #expect(taps.first?[kAudioSubTapDriftCompensationKey] as? Bool == true)
  }

  @Test func noClockDeviceMeansNoAggregate() {
    #expect(
      SystemAudioTap.composition(
        clockUID: "", tapUUID: UUID(), aggregateUID: MeetingAggregate.uid(UUID())) == nil)
  }

  @Test func theRateIsTheSingleInputStreamsVirtualFormat() {
    var asked: [AudioStreamID] = []
    let rate = SystemAudioTap.captureRate(
      inputStreams: [42],
      format: { stream in
        asked.append(stream)
        return pcm(rate: 24_000)
      })
    #expect(rate == 24_000)
    #expect(asked == [42])
  }

  @Test func anythingButOneMonoFloatStreamGivesNoRate() {
    let mono = pcm(rate: 48_000)
    #expect(SystemAudioTap.captureRate(inputStreams: [], format: { _ in mono }) == nil)
    #expect(SystemAudioTap.captureRate(inputStreams: [1, 2], format: { _ in mono }) == nil)
    #expect(SystemAudioTap.captureRate(inputStreams: [1], format: { _ in nil }) == nil)
    #expect(
      SystemAudioTap.captureRate(
        inputStreams: [1], format: { _ in pcm(rate: 48_000, channels: 2) }) == nil)
    #expect(
      SystemAudioTap.captureRate(
        inputStreams: [1], format: { _ in pcm(rate: 48_000, float: false, bits: 16) }) == nil)
  }

  @Test func theRecorderDrainIsPinned() throws {
    let buffer = try #require(TrackBuffer(rate: 48_000))
    feedThePinnedPattern(SystemAudioTap.capture(into: buffer))
    let drained = identityDrain(buffer)
    #expect(drained.runs.map(\.samples) == pinnedSamples)
    #expect(drained.runs.map(\.start) == pinnedStarts)
    #expect(drained.freshRuns == 2)
  }

  @Test func callbacksCountTheRecorderBuffer() throws {
    let buffer = try #require(TrackBuffer(rate: 48_000))
    feedThePinnedPattern(SystemAudioTap.capture(into: buffer))
    #expect(buffer.callbacks == pinnedCallbacks.count)
  }

  @Test func theListenerLeavesTheRecorderDrainIdentical() throws {
    let recorder = try #require(TrackBuffer(rate: 48_000))
    let listener = try #require(TrackBuffer(rate: 48_000))
    feedThePinnedPattern(SystemAudioTap.capture(into: recorder, listener: listener))
    let drained = identityDrain(recorder)
    #expect(drained.runs.map(\.samples) == pinnedSamples)
    #expect(drained.runs.map(\.start) == pinnedStarts)
    #expect(drained.freshRuns == 2)
    #expect(identityDrain(listener) == drained)
  }

  @Test func withAndWithoutTheListenerTheRecorderDrainsMatch() throws {
    let alone = try #require(TrackBuffer(rate: 48_000))
    let paired = try #require(TrackBuffer(rate: 48_000))
    let listener = try #require(TrackBuffer(rate: 48_000))
    let blocks = [
      SystemAudioTap.capture(into: alone), SystemAudioTap.capture(into: paired, listener: listener),
    ]
    let slice = (0..<480).map { Float(sin(Double($0) * 0.05) * 0.5) }
    for step in 0..<100 {
      for block in blocks { feed(block, slice, host: pinnedHost + UInt64(step) * 240_000) }
    }
    let expected = MeetingResampler().drain(alone)
    #expect(!expected.runs.isEmpty)
    #expect(MeetingResampler().drain(paired) == expected)
  }

  @Test func eachDrainReturnsItsOwnTrack() throws {
    let recorder = TrackPair(buffer: try #require(TrackBuffer(rate: 48_000)))
    let listener = TrackPair(buffer: try #require(TrackBuffer(rate: 48_000)))
    let tap = SystemAudioTap()
    tap.install(recorder: recorder, listener: listener)
    let tone = [Float](repeating: 0.5, count: 4_800)
    tone.withUnsafeBufferPointer {
      recorder.buffer.write($0, hostNanos: 1_000_000_000)
      listener.buffer.write($0, hostNanos: 2_000_000_000)
    }
    let source: any SubtitleListenerSource = tap
    #expect(source.drainListener().runs.map(\.start) == [2_000_000_000])
    #expect(tap.drain().runs.map(\.start) == [1_000_000_000])
    #expect(recorder.resampler !== listener.resampler)
  }

  @Test func callbacksStillCountTheRecorderBuffer() throws {
    let recorder = TrackPair(buffer: try #require(TrackBuffer(rate: 48_000)))
    let listener = TrackPair(buffer: try #require(TrackBuffer(rate: 48_000)))
    let tap = SystemAudioTap()
    tap.install(recorder: recorder, listener: listener)
    feedThePinnedPattern(SystemAudioTap.capture(into: recorder.buffer, listener: listener.buffer))
    feed(SystemAudioTap.capture(into: listener.buffer), [0.5], host: pinnedHost)
    #expect(tap.callbacks == pinnedCallbacks.count)
    #expect(listener.buffer.callbacks == pinnedCallbacks.count + 1)
  }

  @Test func aRateChangeReachesBothBuffers() throws {
    let recorder = try #require(TrackBuffer(rate: 48_000))
    let listener = try #require(TrackBuffer(rate: 48_000))
    SystemAudioTap.RateWatch(
      aggregate: AudioObjectID(kAudioObjectUnknown), recorder: recorder, listener: listener
    ).follow(24_000)
    for buffer in [recorder, listener] {
      [Float](repeating: 0.5, count: 240).withUnsafeBufferPointer {
        buffer.write($0, hostNanos: 1_000_000_000)
      }
      var rates: [Double] = []
      _ = buffer.drain { samples, rate in
        rates.append(rate)
        return Array(samples)
      }
      #expect(rates == [24_000])
    }
  }

  @Test func aTapThatNeverStartedDrainsNothing() {
    let tap = SystemAudioTap()
    #expect(tap.drain().runs.isEmpty)
    #expect(tap.drainListener().runs.isEmpty)
    #expect(tap.callbacks == 0)
  }

  @Test func aStopBeforeAnyStartTearsDownNothing() async {
    let tap = SystemAudioTap()
    tap.stop()
    await tap.finished()
    #expect(tap.callbacks == 0)
  }
}
