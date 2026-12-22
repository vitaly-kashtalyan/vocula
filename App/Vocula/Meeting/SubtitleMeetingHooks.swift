import Foundation
import Synchronization
import VoculaKit

@MainActor
protocol SubtitleMeetingHooks: AnyObject {
  func recordingChanged(_ recording: Bool)
  func pipelineStarted(_ signals: StreamFanout<DictationSignal>)
  func listenerReady(mine: @escaping @Sendable () -> [MeetingRun])
}

protocol SubtitleListenerSource: AnyObject, Sendable {
  func drainListener() -> TrackDrain
}

final class SubtitleListenerBox: Sendable {
  private let held = Mutex<(meeting: Int, source: (any SubtitleListenerSource)?)?>(nil)

  func begin(meeting: Int) {
    held.withLock { $0 = (meeting, nil) }
  }

  func set(_ source: any SubtitleListenerSource, for meeting: Int) {
    held.withLock { if $0?.meeting == meeting { $0?.source = source } }
  }

  func clear(meeting: Int) {
    held.withLock { if $0?.meeting == meeting { $0 = nil } }
  }

  func drain() -> [MeetingRun] {
    held.withLock { $0?.source }?.drainListener().runs ?? []
  }
}
