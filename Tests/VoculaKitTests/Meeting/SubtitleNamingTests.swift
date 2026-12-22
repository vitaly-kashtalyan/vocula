import Foundation
import Testing

@testable import VoculaKit

private func sound(_ seconds: Double, level: Int16 = 3_000) -> MeetingRun {
  MeetingRun(start: 0, samples: Array(repeating: level, count: Int((seconds * 16_000).rounded())))
}

private func name(_ line: Int, _ number: Int) -> SubtitleName {
  SubtitleName(line: line, speaker: .numbered(number))
}

private final class FakeLiveDiarizer: LiveDiarizing, @unchecked Sendable {
  struct State {
    var pieces: [[Float]] = []
    var startOvers: [Int] = []
    var heard = 0
    var active = 0
    var mostActive = 0
    var gate: Gate?
    var error: (any Error)?
    var failsOnce = false
  }

  let asked = Latch()
  private let lock = NSLock()
  private var state = State()

  init(gate: Gate? = nil, error: (any Error)? = nil) {
    state.gate = gate
    state.error = error
  }

  func with<T>(_ body: (inout State) throws -> T) rethrows -> T {
    try lock.withLock { try body(&state) }
  }

  func hear(_ samples: [Float]) async throws -> LiveTurns {
    let gate = with {
      $0.pieces.append(samples)
      $0.active += 1
      $0.mostActive = max($0.mostActive, $0.active)
      return $0.gate
    }
    asked.open()
    await gate?.wait()
    return try with {
      $0.active -= 1
      if let error = $0.error {
        if $0.failsOnce { $0.error = nil }
        throw error
      }
      let before = $0.heard
      $0.heard += samples.count
      return LiveTurns(
        turns: Self.turns(samples, after: before), heard: Double($0.heard) / 16_000)
    }
  }

  func failsOnce() { with { $0.failsOnce = true } }

  func startOver() async {
    with {
      $0.startOvers.append($0.pieces.count)
      $0.heard = 0
    }
  }

  private static func turns(_ samples: [Float], after before: Int) -> [SpeakerTurn] {
    var turns: [SpeakerTurn] = []
    var from = 0
    for index in samples.indices
    where index + 1 == samples.count || samples[index + 1] != samples[index] {
      if samples[index] != 0 {
        turns.append(
          SpeakerTurn(
            speaker: "\(samples[index])", start: Double(before + from) / 16_000,
            end: Double(before + index + 1) / 16_000))
      }
      from = index + 1
    }
    return turns
  }
}

@Suite(.timeLimit(.minutes(1))) struct SubtitleNamingTests {
  private func settle(_ rig: SubtitleRig, _ subtitler: LiveSubtitler) async {
    await subtitler.feeding?.value
    await rig.tick()
  }

  @Test func aLineComesAtOnceAndItsNameLater() async {
    let rig = SubtitleRig()
    let gate = Gate()
    let subtitler = rig.subtitler()
    await subtitler.nameSpeakers(with: FakeLiveDiarizer(gate: gate))
    let run = await rig.start(subtitler)
    rig.say("One.")
    await rig.tick()
    #expect(rig.lines == [SubtitleLine(id: 0, text: "One.", marker: nil)])
    #expect(rig.names.isEmpty)
    gate.open()
    await settle(rig, subtitler)
    #expect(rig.names == [name(0, 1)])
    await rig.stop(run)
  }

  @Test func voicesAreNumberedInTheOrderTheyAreNamed() async {
    let rig = SubtitleRig()
    let subtitler = rig.subtitler()
    await subtitler.nameSpeakers(with: FakeLiveDiarizer())
    let run = await rig.start(subtitler)
    for (text, level) in [("One.", 3_000), ("Two.", 5_000), ("Three.", 3_000)] {
      rig.say(text, level: Int16(level))
      await rig.tick()
      await settle(rig, subtitler)
    }
    #expect(rig.names == [name(0, 1), name(1, 2), name(2, 1)])
    await rig.stop(run)
  }

  @Test func aNameNeverComesBeforeItsLine() async {
    let rig = SubtitleRig()
    rig.with { $0.replies = [.hang] }
    let subtitler = rig.subtitler(SubtitleRig.toGerman)
    await subtitler.nameSpeakers(with: FakeLiveDiarizer())
    let run = await rig.start(subtitler)
    rig.say("One.")
    rig.ticks.advance(by: .milliseconds(300))
    await rig.translating.wait()
    await subtitler.feeding?.value
    #expect(rig.names.isEmpty)
    rig.hung.open()
    await rig.ticks.untilSleeping()
    #expect(
      rig.updates.suffix(2) == [
        .line(SubtitleLine(id: 0, text: "One.", marker: nil)), .named([name(0, 1)]),
      ])
    await rig.stop(run)
  }

  @Test func theDiarizerGetsExactlyTheSoundOfTheCall() async {
    let rig = SubtitleRig()
    let diarizer = FakeLiveDiarizer()
    let subtitler = rig.subtitler(showsMine: true)
    await subtitler.nameSpeakers(with: diarizer)
    let run = await rig.start(subtitler)
    let call = [[sound(20)], [sound(1.2, level: 0)], [], [], [], [sound(2, level: 5_000)]]
    rig.with {
      $0.queued = call
      $0.queuedMine = Array(repeating: [sound(0.3, level: 700)], count: call.count)
    }
    for _ in call { await rig.tick() }
    await settle(rig, subtitler)
    let expected = call.joined().flatMap(\.samples).map(MeetingRun.value)
    #expect(diarizer.with { Array($0.pieces.joined()) } == expected)
    await rig.stop(run)
  }

  @Test func aHungDiarizerDoesNotHoldUpSubtitles() async {
    let rig = SubtitleRig()
    let gate = Gate()
    let diarizer = FakeLiveDiarizer(gate: gate)
    let subtitler = rig.subtitler()
    await subtitler.nameSpeakers(with: diarizer)
    let run = await rig.start(subtitler)
    rig.say("One.")
    await rig.tick()
    await diarizer.asked.wait()
    rig.say("Two.")
    await rig.tick()
    #expect(rig.lines.map(\.text) == ["One.", "Two."])
    #expect(diarizer.with { $0.pieces.count } == 1)
    gate.open()
    await rig.stop(run)
  }

  @Test func aDiarizerThatArrivesInMidSpeechNamesWhatItHeard() async {
    let rig = SubtitleRig()
    let subtitler = rig.subtitler()
    let run = await rig.start(subtitler)
    let begun = TimedText(start: 0.1, end: 0.9, text: "And then")
    rig.with {
      $0.queued = [[sound(1)]]
      $0.passes = [
        .success([begun]), .success([begun, TimedText(start: 1.1, end: 1.9, text: "stop.")]),
      ]
    }
    await rig.tick()
    await subtitler.nameSpeakers(with: FakeLiveDiarizer())
    rig.hear(sound(1, level: 5_000), sound(0.5, level: 0))
    await rig.tick()
    await settle(rig, subtitler)
    #expect(rig.lines.map(\.text) == ["And then stop."])
    #expect(rig.names == [name(0, 1)])
    await rig.stop(run)
  }

  @Test func aBacklogIsFedInPiecesOneAtATime() async {
    let rig = SubtitleRig()
    let gate = Gate()
    let diarizer = FakeLiveDiarizer(gate: gate)
    let subtitler = rig.subtitler()
    await subtitler.nameSpeakers(with: diarizer)
    let run = await rig.start(subtitler)
    rig.hear(sound(1))
    await rig.tick()
    await diarizer.asked.wait()
    rig.hear(sound(30))
    await rig.tick()
    gate.open()
    await subtitler.feeding?.value
    #expect(
      diarizer.with { $0.pieces.map(\.count) } == [16_000] + Array(repeating: 40_000, count: 12))
    #expect(diarizer.with { $0.mostActive } == 1)
    await rig.stop(run)
  }

  @Test func aDictationStopsTheFeedingUntilItEnds() async {
    let rig = SubtitleRig()
    let gate = Gate()
    let diarizer = FakeLiveDiarizer(gate: gate)
    let subtitler = rig.subtitler()
    await subtitler.nameSpeakers(with: diarizer)
    let run = await rig.start(subtitler)
    rig.hear(sound(1))
    await rig.tick()
    await diarizer.asked.wait()
    rig.hear(sound(5))
    await rig.tick()
    rig.with { $0.dictating = true }
    gate.open()
    await subtitler.feeding?.value
    await rig.tick()
    await subtitler.feeding?.value
    #expect(diarizer.with { $0.pieces.count } == 1)
    rig.with { $0.dictating = false }
    await rig.tick()
    await subtitler.feeding?.value
    #expect(diarizer.with { $0.pieces.joined().count } == 96_000)
    await rig.stop(run)
  }

  @Test func aFailureIsToldOnceAndLinesGoOn() async {
    let rig = SubtitleRig()
    var diarizer: FakeLiveDiarizer? = FakeLiveDiarizer(
      error: NSError(domain: NSOSStatusErrorDomain, code: -42))
    weak let left = diarizer
    let subtitler = rig.subtitler()
    await subtitler.nameSpeakers(with: diarizer)
    diarizer = nil
    let run = await rig.start(subtitler)
    for text in ["One.", "Two."] {
      rig.say(text)
      await rig.tick()
      await settle(rig, subtitler)
    }
    #expect(rig.namesFailures == [-42])
    #expect(rig.lines.map(\.text) == ["One.", "Two."])
    #expect(rig.names.isEmpty)
    #expect(left == nil)
    await rig.stop(run)
  }

  @Test func moreThanTwoMinutesBehindIsAFailure() async {
    let rig = SubtitleRig()
    let gate = Gate()
    let diarizer = FakeLiveDiarizer(gate: gate)
    let subtitler = rig.subtitler()
    await subtitler.nameSpeakers(with: diarizer)
    let run = await rig.start(subtitler)
    rig.hear(sound(1))
    await rig.tick()
    await diarizer.asked.wait()
    rig.hear(sound(120))
    await rig.tick()
    #expect(rig.namesFailures.isEmpty)
    rig.hear(sound(0.3))
    await rig.tick()
    #expect(rig.namesFailures == [0])
    gate.open()
    await subtitler.feeding?.value
    #expect(diarizer.with { $0.pieces.count } == 1)
    await rig.stop(run)
  }

  @Test func fiveQuietMinutesStartOverAtTheNextLine() async {
    let rig = SubtitleRig()
    let diarizer = FakeLiveDiarizer()
    let subtitler = rig.subtitler()
    await subtitler.nameSpeakers(with: diarizer)
    let run = await rig.start(subtitler)
    rig.say("One.")
    await rig.tick()
    await settle(rig, subtitler)
    rig.pass(200)
    rig.hear(sound(0.3, level: 0))
    await rig.tick()
    await settle(rig, subtitler)
    rig.pass(100)
    let before = diarizer.with { $0.pieces.count }
    rig.hear(sound(1, level: 5_000))
    await rig.tick()
    await settle(rig, subtitler)
    #expect(diarizer.with { $0.startOvers } == [before])
    #expect(!rig.updates.contains(.namesForgotten))
    rig.say("Two.", level: 5_000)
    await rig.tick()
    await settle(rig, subtitler)
    #expect(rig.names == [name(0, 1), name(1, 1)])
    #expect(rig.updates.filter { $0 == .namesForgotten }.count == 1)
    let forgotten = rig.updates.firstIndex(of: .namesForgotten)
    let line = rig.updates.firstIndex(of: .line(SubtitleLine(id: 1, text: "Two.", marker: nil)))
    #expect(forgotten.map { $0 + 1 } == line)
    await rig.stop(run)
  }

  @Test func aShorterQuietKeepsTheNumbers() async {
    let rig = SubtitleRig()
    let diarizer = FakeLiveDiarizer()
    let subtitler = rig.subtitler()
    await subtitler.nameSpeakers(with: diarizer)
    let run = await rig.start(subtitler)
    rig.say("One.")
    await rig.tick()
    await settle(rig, subtitler)
    rig.pass(299)
    rig.say("Two.", level: 5_000)
    await rig.tick()
    await settle(rig, subtitler)
    #expect(rig.names == [name(0, 1), name(1, 2)])
    #expect(diarizer.with { $0.startOvers }.isEmpty)
    #expect(!rig.updates.contains(.namesForgotten))
    await rig.stop(run)
  }

  @Test(arguments: [false, true])
  func anAnswerFromBeforeTheQuietNamesNothing(cameInTime: Bool) async {
    let rig = SubtitleRig()
    let gate = Gate()
    let diarizer = FakeLiveDiarizer(gate: gate)
    let subtitler = rig.subtitler()
    await subtitler.nameSpeakers(with: diarizer)
    let run = await rig.start(subtitler)
    rig.say("One.")
    await rig.tick()
    await diarizer.asked.wait()
    if cameInTime {
      gate.open()
      await subtitler.feeding?.value
    }
    rig.pass(300)
    rig.say("Two.", level: 5_000)
    await rig.tick()
    gate.open()
    await settle(rig, subtitler)
    #expect(rig.names == [name(1, 1)])
    #expect(diarizer.with { $0.startOvers } == [1])
    await rig.stop(run)
  }

  @Test func myOwnLineIsNeverGivenACallersName() async {
    let rig = SubtitleRig()
    let subtitler = rig.subtitler(showsMine: true)
    await subtitler.nameSpeakers(with: FakeLiveDiarizer())
    let run = await rig.start(subtitler)
    rig.say("One.")
    rig.sayMine("Mine.")
    await rig.tick()
    await settle(rig, subtitler)
    #expect(rig.lines.map(\.mine) == [false, true])
    #expect(rig.names == [name(0, 1)])
    await rig.stop(run)
  }

  @Test func aFailureFromBeforeTheQuietStopsNothing() async {
    let rig = SubtitleRig()
    let gate = Gate()
    let diarizer = FakeLiveDiarizer(gate: gate, error: CocoaError(.fileReadUnknown))
    let subtitler = rig.subtitler()
    await subtitler.nameSpeakers(with: diarizer)
    let run = await rig.start(subtitler)
    rig.say("One.")
    await rig.tick()
    await diarizer.asked.wait()
    rig.pass(300)
    rig.say("Two.", level: 5_000)
    await rig.tick()
    diarizer.failsOnce()
    gate.open()
    await settle(rig, subtitler)
    #expect(rig.namesFailures.isEmpty)
    #expect(rig.names == [name(1, 1)])
    await rig.stop(run)
  }

  @Test(arguments: [false, true])
  func lettingGoWaitsForThePredictionThatIsOut(afterAFailure: Bool) async {
    let rig = SubtitleRig()
    let gate = Gate()
    var diarizer: FakeLiveDiarizer? = FakeLiveDiarizer(gate: gate)
    weak let left = diarizer
    let subtitler = rig.subtitler()
    await subtitler.nameSpeakers(with: diarizer)
    let run = await rig.start(subtitler)
    rig.say("One.")
    await rig.tick()
    await diarizer?.asked.wait()
    diarizer = nil
    if afterAFailure {
      rig.hear(sound(121))
      await rig.tick()
      #expect(rig.namesFailures == [0])
    }
    let gone = Latch()
    let letting = Task {
      await subtitler.nameSpeakers(with: nil)
      gone.open()
    }
    for _ in 0..<3 { await rig.tick() }
    #expect(!gone.isOpen)
    #expect(left != nil)
    gate.open()
    await letting.value
    #expect(left == nil)
    await rig.tick()
    #expect(rig.names.isEmpty)
    await rig.stop(run)
  }
}
