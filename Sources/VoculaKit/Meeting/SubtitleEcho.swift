import Foundation

struct SubtitleEcho: Sendable {
  static let jitterSamples = 2 * EchoSuppressor.hop
  static let keptSamples = 30 * MeetingRecording.sampleRate
  static let patienceSamples = 2 * MeetingRecording.sampleRate

  private var suppressor = EchoSuppressor()
  private var call: [Int16] = []
  private var callStart = 0
  private var next: Int?
  private var waiting: [MeetingRun] = []

  mutating func hear(_ runs: [MeetingRun]) {
    for run in runs {
      let at = Self.offset(of: run.start)
      let end = callStart + call.count
      if call.isEmpty || at > end + Self.keptSamples {
        call = run.samples
        callStart = at
        continue
      }
      let part = MeetingTimeline.placing(run.samples, at: at, after: end)
      call += repeatElement(0, count: part.silence)
      call += part.samples
    }
    let excess = call.count - Self.keptSamples
    if excess > 0 {
      call.removeFirst(excess)
      callStart += excess
    }
  }

  mutating func clean(_ runs: [MeetingRun]) -> [MeetingRun] {
    let pending = Self.joined(waiting + runs)
    let newest = pending.last.map { Self.offset(of: $0.start) + $0.samples.count } ?? 0
    let callEnd = callStart + call.count
    let heard = newest - callEnd > Self.patienceSamples ? newest : callEnd
    waiting = []
    var out: [MeetingRun] = []
    for run in pending {
      let ready = min(run.samples.count, max(0, heard - Self.offset(of: run.start)))
      if ready > 0 {
        out.append(cleaned(MeetingRun(start: run.start, samples: Array(run.samples.prefix(ready)))))
      }
      if ready < run.samples.count {
        waiting.append(
          MeetingRun(
            start: HostTime.adding(run.start, UInt64(ready) * MeetingRun.nanosPerSample),
            samples: Array(run.samples[ready...])))
      }
    }
    return out
  }

  mutating func forget() {
    waiting = []
  }

  private mutating func cleaned(_ run: MeetingRun) -> MeetingRun {
    let at = Self.offset(of: run.start)
    let end = at + run.samples.count
    if next.map({ abs(at - $0) > Self.jitterSamples }) ?? true {
      suppressor.restart(preceding: heardCall(at - EchoSuppressor.farSamples..<at))
    }
    next = end
    let far = heardCall(at..<end)
    let result = suppressor.clean(run.samples, reference: far)
    let unsure =
      suppressor.undecided
      && PCMSamples.peak(far.map(MeetingRun.value)) >= SubtitleAudio.callFloorPeak
    return MeetingRun(
      start: run.start,
      samples: unsure ? [Int16](repeating: 0, count: run.samples.count) : result.samples)
  }

  private func heardCall(_ span: Range<Int>) -> [Int16] {
    span.map { call.indices.contains($0 - callStart) ? call[$0 - callStart] : 0 }
  }

  private static func joined(_ runs: [MeetingRun]) -> [MeetingRun] {
    var out: [MeetingRun] = []
    for run in runs {
      if let last = out.last,
        abs(offset(of: run.start) - offset(of: last.start) - last.samples.count) <= jitterSamples
      {
        out[out.count - 1] = MeetingRun(start: last.start, samples: last.samples + run.samples)
      } else {
        out.append(run)
      }
    }
    return out
  }

  private static func offset(of host: UInt64) -> Int {
    MeetingTimeline.offset(of: host, anchor: 0)
  }
}
