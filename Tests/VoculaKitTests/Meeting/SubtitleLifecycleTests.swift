import Testing

@testable import VoculaKit

@Suite struct SubtitleLifecycleTests {
  private func running() -> SubtitleLifecycle {
    var life = SubtitleLifecycle(switchOn: false)
    _ = life.handle(.switchSet(true))
    return life
  }

  @Test func tickingStartsAtOnce() {
    var life = SubtitleLifecycle(switchOn: false)
    #expect(life.handle(.switchSet(true)) == [.storeSwitch(true), .start])
    #expect(life.switchOn)
    #expect(life.running)
    #expect(life.handle(.switchSet(true)) == [])
  }

  @Test func untickingStopsAndClosesThePanel() {
    var life = running()
    #expect(life.handle(.switchSet(false)) == [.storeSwitch(false), .stop, .closePanel])
    #expect(!life.switchOn)
    #expect(!life.running)
  }

  @Test func closingThePanelIsUnticking() {
    var life = running()
    #expect(life.handle(.panelClosed) == [.storeSwitch(false), .stop])
    #expect(!life.switchOn)
    #expect(!life.running)
    #expect(life.handle(.panelClosed) == [])
  }

  @Test func aLaunchStartsOnlyWithTheTickStored() {
    var ticked = SubtitleLifecycle(switchOn: true)
    #expect(!ticked.running)
    #expect(ticked.handle(.launched) == [.start])
    #expect(ticked.running)
    var unticked = SubtitleLifecycle(switchOn: false)
    #expect(unticked.handle(.launched) == [])
    #expect(!unticked.running)
  }

  @Test func aTickBeforeTheLaunchEndsStartsOnce() {
    var life = running()
    #expect(life.handle(.launched) == [])
    #expect(life.running)
  }

  @Test func quittingKeepsTheTickAndStartsNothingAgain() {
    var life = running()
    #expect(life.handle(.terminating) == [.stop])
    #expect(life.switchOn)
    #expect(!life.running)
    #expect(life.handle(.switchSet(false)) == [])
    #expect(life.handle(.switchSet(true)) == [])
    #expect(life.handle(.launched) == [])
    #expect(life.handle(.panelClosed) == [])
    #expect(life.switchOn)
  }

  @Test func untickingBeforeTheLaunchEndsStartsNothing() {
    var life = SubtitleLifecycle(switchOn: true)
    #expect(life.handle(.switchSet(false)) == [.storeSwitch(false), .closePanel])
    #expect(life.handle(.launched) == [])
  }

  private func line(
    trouble: SubtitleTrouble? = nil, status: SubtitleStatus? = nil,
    fetch: SubtitleModelFetch.State = .idle, names: SubtitleNamesLine? = nil,
    hasLines: Bool = false, listening: Bool = true
  ) -> SubtitlePanelLine {
    SubtitlePanelLine.decide(
      trouble: trouble, status: status, fetch: fetch, names: names, hasLines: hasLines,
      listening: listening)
  }

  private func names(
    _ on: Bool, explains: Bool = false, fetch: SubtitleModelFetch.State = .idle,
    failed: Bool = false
  ) -> SubtitleNamesLine? {
    SubtitleNamesLine.decide(on: on, explains: explains, fetch: fetch, failed: failed)
  }

  @Test func theNamesLineTellsWhatHoldsThemUp() {
    #expect(names(true) == nil)
    #expect(names(true, explains: true) == .delay)
    #expect(names(true, explains: true, fetch: .downloading(0.3)) == .downloading(0.3))
    #expect(names(true, explains: true, fetch: .waitingForNetwork) == .waitingForNetwork)
    #expect(names(true, explains: true, fetch: .failed) == .downloadFailed)
    #expect(names(true, explains: true, failed: true) == .notWorking)
    #expect(names(false, explains: true, fetch: .failed, failed: true) == nil)
  }

  @Test func theNamesLineGivesWayToEverythingButTheEmptyLine() {
    let named = SubtitleNamesLine.delay
    #expect(line(names: named) == .names(named))
    #expect(line(names: named, hasLines: true) == .names(named))
    #expect(line(status: .cannotRecognise, names: named) == .status(.cannotRecognise))
    #expect(line(status: .modelFailed, names: named) == .status(.modelFailed))
    #expect(line(trouble: .nothingDelivered, names: named) == .trouble(.nothingDelivered))
    #expect(line(fetch: .downloading(0.2), names: named) == .downloading(0.2))
  }

  @Test func eachNamesLineIsSpokenOncePerRun() {
    var spoken = SubtitleAnnouncements()
    let first = SubtitlePanelLine.names(.downloading(0.1))
    #expect(spoken.speak(first, footer: false) == [.line(first)])
    #expect(spoken.speak(.names(.downloading(0.5)), footer: false) == [])
    for line in [SubtitleNamesLine.delay, .waitingForNetwork, .downloadFailed, .notWorking] {
      #expect(spoken.speak(.names(line), footer: false) == [.line(.names(line))])
      #expect(spoken.speak(.names(line), footer: false) == [])
    }
  }

  @Test func aRetrySpeaksTheNamesLinesAgainAndNothingElse() {
    var spoken = SubtitleAnnouncements()
    let failed = SubtitlePanelLine.names(.notWorking)
    #expect(spoken.speak(failed, footer: false) == [.line(failed)])
    #expect(spoken.speak(.downloadFailed, footer: true) == [.line(.downloadFailed), .footer])
    spoken.namesRetried()
    #expect(spoken.speak(.downloadFailed, footer: true) == [])
    #expect(spoken.speak(failed, footer: false) == [.line(failed)])
  }

  @Test func panelLineOrder() {
    let sound = SubtitleTrouble.nothingHeardYet
    #expect(
      line(trouble: sound, status: .modelFailed, fetch: .downloading(0.4)) == .downloading(0.4))
    #expect(
      line(trouble: sound, status: .modelFailed, fetch: .waitingForNetwork) == .waitingForNetwork)
    #expect(line(trouble: sound, status: .modelFailed, fetch: .failed) == .downloadFailed)
    #expect(line(trouble: sound, status: .modelFailed) == .status(.modelFailed))
    #expect(line(trouble: sound, status: .cannotRecognise) == .trouble(.nothingHeardYet))
    #expect(line(status: .cannotRecognise, hasLines: true) == .status(.cannotRecognise))
    #expect(line() == .empty)
  }

  @Test func emptyOnlyWhileTheRecognizerListens() {
    #expect(line(listening: true) == .empty)
    #expect(line(listening: false) == .none)
    #expect(line(hasLines: true, listening: true) == .none)
  }

  @Test func onlyStatusLinesAreAnnounced() {
    #expect(SubtitlePanelLine.trouble(.nothingDelivered).announces)
    #expect(SubtitlePanelLine.status(.modelFailed).announces)
    #expect(SubtitlePanelLine.status(.cannotRecognise).announces)
    #expect(SubtitlePanelLine.downloading(0.5).announces)
    #expect(SubtitlePanelLine.waitingForNetwork.announces)
    #expect(SubtitlePanelLine.downloadFailed.announces)
    #expect(!SubtitlePanelLine.empty.announces)
    #expect(!SubtitlePanelLine.none.announces)
  }

  @Test func theFetchStateIsShownOverEverything() {
    let states: [SubtitleModelFetch.State] = [.downloading(0), .waitingForNetwork, .failed]
    let expected: [SubtitlePanelLine] = [.downloading(0), .waitingForNetwork, .downloadFailed]
    for (state, shown) in zip(states, expected) {
      #expect(line(fetch: state, hasLines: true, listening: false) == shown)
      #expect(
        line(trouble: .waitingForPermission, status: .cannotRecognise, fetch: state) == shown)
    }
  }

  @Test func eachStatusKindIsSpokenOncePerRun() {
    var spoken = SubtitleAnnouncements()
    #expect(spoken.speak(.downloading(0.1), footer: false) == [.line(.downloading(0.1))])
    #expect(spoken.speak(.downloading(0.5), footer: false) == [])
    #expect(spoken.speak(.waitingForNetwork, footer: false) == [.line(.waitingForNetwork)])
    #expect(spoken.speak(.downloading(0.6), footer: false) == [])
    #expect(spoken.speak(.downloadFailed, footer: false) == [.line(.downloadFailed)])
    #expect(spoken.speak(.status(.modelFailed), footer: false) == [.line(.status(.modelFailed))])
    let trouble = SubtitlePanelLine.status(.cannotRecognise)
    #expect(spoken.speak(trouble, footer: false) == [.line(trouble)])
    #expect(spoken.speak(.none, footer: false) == [])
    #expect(spoken.speak(trouble, footer: false) == [])
    var nextRun = SubtitleAnnouncements()
    #expect(nextRun.speak(trouble, footer: false) == [.line(trouble)])
  }

  @Test func eachTroubleIsSpokenOnceAndTheEmptyLineNever() {
    var spoken = SubtitleAnnouncements()
    for trouble in SubtitleTrouble.allCases {
      let line = SubtitlePanelLine.trouble(trouble)
      #expect(spoken.speak(line, footer: false) == [.line(line)])
      #expect(spoken.speak(line, footer: false) == [])
    }
    #expect(spoken.speak(.empty, footer: false) == [])
  }

  @Test func aMeetingSpeaksForItselfWhileItRecords() {
    var spoken = SubtitleAnnouncements()
    let line = SubtitlePanelLine.trouble(.nothingDelivered)
    #expect(spoken.speak(line, footer: false, recording: true) == [])
    #expect(
      spoken.speak(.downloadFailed, footer: false, recording: true) == [.line(.downloadFailed)])
    #expect(spoken.speak(line, footer: false) == [.line(line)])
  }

  @Test func theFooterIsSpokenOncePerRun() {
    var spoken = SubtitleAnnouncements()
    #expect(spoken.speak(.none, footer: false) == [])
    #expect(spoken.speak(.none, footer: true) == [.footer])
    #expect(spoken.speak(.none, footer: false) == [])
    #expect(spoken.speak(.none, footer: true) == [])
    var both = SubtitleAnnouncements()
    let trouble = SubtitlePanelLine.status(.cannotRecognise)
    #expect(both.speak(trouble, footer: true) == [.line(trouble), .footer])
  }

  @Test(arguments: [false, true])
  func everySequenceKeepsTheInvariants(switchOn: Bool) {
    let events: [SubtitleLifecycle.Event] = [
      .launched, .switchSet(true), .switchSet(false), .panelClosed, .terminating,
    ]
    func walk(_ life: SubtitleLifecycle, running: Bool, path: [SubtitleLifecycle.Event]) {
      guard path.count < 5 else { return }
      for event in events {
        let path = path + [event]
        var next = life
        var running = running
        let effects = next.handle(event)
        for effect in effects {
          switch effect {
          case .start:
            #expect(!running, "\(path)")
            running = true
          case .stop:
            #expect(running, "\(path)")
            running = false
          case .closePanel:
            #expect(!running, "\(path)")
          case .storeSwitch(let on):
            #expect(on == next.switchOn, "\(path)")
          }
        }
        let switched = next.switchOn != life.switchOn
        #expect(effects.contains(.storeSwitch(next.switchOn)) == switched, "\(path)")
        #expect(running == next.running, "\(path)")
        #expect(!running || next.switchOn, "\(path)")
        if path.contains(.terminating) {
          #expect(!running, "\(path)")
        } else if path.contains(.launched) {
          #expect(running == next.switchOn, "\(path)")
        }
        walk(next, running: running, path: path)
      }
    }
    walk(SubtitleLifecycle(switchOn: switchOn), running: false, path: [])
  }
}
