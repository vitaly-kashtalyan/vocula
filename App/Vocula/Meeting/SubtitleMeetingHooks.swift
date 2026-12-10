import Foundation
import Synchronization
import VoculaKit

@MainActor
protocol SubtitleMeetingHooks: AnyObject {
  func recordingEdge(_ event: SubtitleLifecycle.Event)
  func warningsChanged(_ warnings: [MeetingWarning])
  func pipelineStarted(_ signals: StreamFanout<DictationSignal>)
  func listenerReady(
    call: @escaping @Sendable () -> [MeetingRun], mine: @escaping @Sendable () -> [MeetingRun])
}

final class SubtitleListenerBox: Sendable {
  private struct Held {
    let meeting: Int
    var call: (any SubtitleListenerSource)?
    var mine: (any SubtitleListenerSource)?
  }

  private let held = Mutex<Held?>(nil)

  func begin(meeting: Int) {
    held.withLock { $0 = Held(meeting: meeting) }
  }

  func set(_ source: any SubtitleListenerSource, for meeting: Int, mine: Bool) {
    held.withLock {
      guard $0?.meeting == meeting else { return }
      if mine { $0?.mine = source } else { $0?.call = source }
    }
  }

  func clear(meeting: Int) {
    held.withLock { if $0?.meeting == meeting { $0 = nil } }
  }

  func drain(mine: Bool) -> [MeetingRun] {
    held.withLock { mine ? $0?.mine : $0?.call }?.drainListener().runs ?? []
  }
}
