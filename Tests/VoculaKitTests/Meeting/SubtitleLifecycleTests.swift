import Testing

@testable import VoculaKit

@Suite struct SubtitleLifecycleTests {
  private func recording(switchOn: Bool) -> SubtitleLifecycle {
    var life = SubtitleLifecycle(switchOn: switchOn)
    _ = life.handle(.recordingStarted)
    return life
  }

  private func ended() -> SubtitleLifecycle {
    var life = recording(switchOn: true)
    _ = life.handle(.recordingEnded)
    return life
  }

  @Test func switchOnWithoutRecordingOnlyStores() {
    var life = SubtitleLifecycle(switchOn: false)
    #expect(life.handle(.switchSet(true)) == [.storeSwitch(true)])
    #expect(life.switchOn)
    #expect(!life.panelOpen)
    #expect(life.handle(.switchSet(true)) == [])
  }

  @Test func recordingStartsWithSwitchOn() {
    var closed = SubtitleLifecycle(switchOn: true)
    #expect(closed.handle(.recordingStarted) == [.openPanel, .startRunning])
    #expect(closed.panelOpen)
    #expect(closed.recording)

    var open = ended()
    #expect(open.panelOpen)
    #expect(open.handle(.recordingStarted) == [.emptyPanel, .startRunning])
    #expect(open.panelOpen)
  }

  @Test func recordingStartsWithSwitchOffClosesAnOldPanel() {
    var life = SubtitleLifecycle(switchOn: false)
    life.panelOpen = true
    #expect(life.handle(.recordingStarted) == [.closePanel])
    #expect(!life.panelOpen)

    var nothingOpen = SubtitleLifecycle(switchOn: false)
    #expect(nothingOpen.handle(.recordingStarted) == [])
    #expect(nothingOpen.recording)
  }

  @Test func switchOnDuringRecording() {
    var life = recording(switchOn: false)
    #expect(life.handle(.switchSet(true)) == [.storeSwitch(true), .openPanel, .startRunning])
    #expect(life.switchOn)
    #expect(life.panelOpen)
  }

  @Test func switchOffDuringRecording() {
    var life = recording(switchOn: true)
    #expect(life.handle(.switchSet(false)) == [.storeSwitch(false), .stopRunning, .closePanel])
    #expect(!life.switchOn)
    #expect(!life.panelOpen)
    #expect(life.recording)
  }

  @Test func panelClosedDuringRecording() {
    var life = recording(switchOn: true)
    #expect(life.handle(.panelClosed) == [.storeSwitch(false), .stopRunning])
    #expect(!life.switchOn)
    #expect(!life.panelOpen)
    #expect(life.handle(.recordingEnded) == [])
  }

  @Test func recordingEndsKeepsThePanel() {
    var life = recording(switchOn: true)
    #expect(life.handle(.recordingEnded) == [.stopRunning])
    #expect(life.panelOpen)
    #expect(life.switchOn)
    #expect(!life.recording)
  }

  @Test func closingAfterTheEndKeepsTheSwitch() {
    var life = ended()
    #expect(life.handle(.panelClosed) == [])
    #expect(!life.panelOpen)
    #expect(life.switchOn)
  }

  @Test func switchOffAfterTheEndClosesThePanel() {
    var life = ended()
    #expect(life.handle(.switchSet(false)) == [.storeSwitch(false), .closePanel])
    #expect(!life.panelOpen)
    #expect(!life.switchOn)
  }

  @Test func recordingEndedWithoutAStartChangesNothing() {
    var life = SubtitleLifecycle(switchOn: true)
    let before = life
    #expect(life.handle(.recordingEnded) == [])
    #expect(life == before)
  }

  @Test func edges() {
    #expect(SubtitleLifecycle.edge(wasRecording: false, isRecording: true) == .recordingStarted)
    #expect(SubtitleLifecycle.edge(wasRecording: true, isRecording: false) == .recordingEnded)
    #expect(SubtitleLifecycle.edge(wasRecording: true, isRecording: true) == nil)
    #expect(SubtitleLifecycle.edge(wasRecording: false, isRecording: false) == nil)
  }

  @Test func historyKeepsTheLast500() {
    var lines: [Int] = []
    for line in 1...501 { lines = SubtitleLifecycle.appending(line, to: lines) }
    #expect(SubtitleLifecycle.historyLimit == 500)
    #expect(lines.count == 500)
    #expect(lines.first == 2)
    #expect(lines.last == 501)
  }

  private func line(
    warnings: [MeetingWarning] = [], status: SubtitleStatus? = nil, downloading: Double? = nil,
    waitingForNetwork: Bool = false, downloadFailed: Bool = false, hasLines: Bool = false,
    listening: Bool = true
  ) -> SubtitlePanelLine {
    SubtitlePanelLine.decide(
      warnings: warnings, status: status, downloading: downloading,
      waitingForNetwork: waitingForNetwork, downloadFailed: downloadFailed, hasLines: hasLines,
      listening: listening)
  }

  @Test func panelLineOrder() {
    let sound: [MeetingWarning] = [.noSystemAudioYet]
    #expect(line(warnings: sound, status: .cannotRecognise, downloading: 0.4) == .downloading(0.4))
    #expect(line(warnings: sound, waitingForNetwork: true) == .waitingForNetwork)
    #expect(line(warnings: sound, downloadFailed: true) == .downloadFailed)
    #expect(line(warnings: sound, status: .modelFailed) == .status(.modelFailed))
    #expect(line(warnings: sound, status: .cannotRecognise) == .warning(.noSystemAudioYet))
    #expect(
      line(warnings: [.waitingForPermission, .noSystemAudio]) == .warning(.waitingForPermission))
    #expect(line(warnings: [.noSystemAudio]) == .warning(.noSystemAudio))
    #expect(line(status: .cannotRecognise, hasLines: true) == .status(.cannotRecognise))
    #expect(line() == .empty)
  }

  @Test func emptyOnlyWhileTheRecognizerListens() {
    #expect(line(listening: true) == .empty)
    #expect(line(listening: false) == .none)
    #expect(line(hasLines: true, listening: true) == .none)
  }

  @Test func otherWarningsAreNotShown() {
    let others: [MeetingWarning] = [
      .microphoneNotOpened, .microphoneStopped, .autoStopSoon, .cannotSave,
    ]
    #expect(line(warnings: others) == .empty)
    #expect(line(warnings: others, hasLines: true) == .none)
  }

  @Test func onlyStatusLinesAreAnnounced() {
    #expect(SubtitlePanelLine.status(.modelFailed).announces)
    #expect(SubtitlePanelLine.status(.cannotRecognise).announces)
    #expect(SubtitlePanelLine.downloading(0.5).announces)
    #expect(SubtitlePanelLine.waitingForNetwork.announces)
    #expect(SubtitlePanelLine.downloadFailed.announces)
    #expect(!SubtitlePanelLine.warning(.noSystemAudio).announces)
    #expect(!SubtitlePanelLine.empty.announces)
    #expect(!SubtitlePanelLine.none.announces)
  }

  @Test func signalsOnlyWhileRunning() {
    var life = SubtitleLifecycle(switchOn: true)
    #expect(!life.wantsSignals)
    _ = life.handle(.recordingStarted)
    #expect(life.wantsSignals)
    _ = life.handle(.recordingEnded)
    #expect(!life.wantsSignals)
    var off = recording(switchOn: false)
    #expect(!off.wantsSignals)
    _ = off.handle(.switchSet(true))
    #expect(off.wantsSignals)
    _ = off.handle(.panelClosed)
    #expect(!off.wantsSignals)
  }

  @Test func aSecondCopyWritesNoDefaults() {
    #expect(!SubtitleLifecycle.writesDefaults(isSecondCopy: true))
    #expect(SubtitleLifecycle.writesDefaults(isSecondCopy: false))
  }
}
