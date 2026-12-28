import Foundation

public enum SubtitleMarker: Equatable, Sendable {
  case notDownloaded, unsupported, couldNotTranslate
}

public struct SubtitleLine: Equatable, Sendable, Identifiable {
  public let id: Int
  public let text: String
  public let marker: SubtitleMarker?
  public internal(set) var speaker: MeetingSpeaker?

  public var mine: Bool { speaker == .me }

  public init(id: Int, text: String, marker: SubtitleMarker?, speaker: MeetingSpeaker? = nil) {
    self.id = id
    self.text = text
    self.marker = marker
    self.speaker = speaker
  }
}

public struct SubtitleName: Equatable, Sendable {
  public let line: Int
  public let speaker: MeetingSpeaker
}

public enum SubtitleUpdate: Equatable, Sendable {
  case line(SubtitleLine)
  case pending(Bool)
  case status(SubtitleStatus?)
  case needsTranslationLanguage(SubtitlePair?)
  case named([SubtitleName])
  case namesForgotten
  case namesFailed(code: Int)
}

public actor LiveSubtitler {
  public struct Dependencies: Sendable {
    public var drain: @Sendable () -> [MeetingRun]
    public var drainMine: @Sendable () -> [MeetingRun]
    public var loadRecognizer: @Sendable () async throws -> any MeetingRecognizing
    public var translate:
      @Sendable (String, SubtitleLanguage, SubtitleLanguage) async throws -> String
    public var discard: @Sendable (SubtitleLanguage, SubtitleLanguage) async -> Void
    public var status: @Sendable (SubtitleLanguage, SubtitleLanguage) async -> SubtitleAvailability?
    public var detect: @Sendable (String) -> String?
    public var dictationActive: @Sendable () async -> Bool
    public var dictationStarts: @Sendable () async -> Int
    public var languages: [SubtitleLanguage]
    public var sleep: @Sendable (Duration) async throws -> Void
    public var clock: @Sendable () -> ContinuousClock.Instant
    public var publish: @Sendable (SubtitleUpdate) async -> Void
    public var log: @Sendable () async -> DiagnosticLog?

    public init(
      drain: @escaping @Sendable () -> [MeetingRun],
      drainMine: @escaping @Sendable () -> [MeetingRun],
      loadRecognizer: @escaping @Sendable () async throws -> any MeetingRecognizing,
      translate:
        @escaping @Sendable (String, SubtitleLanguage, SubtitleLanguage) async throws -> String,
      discard: @escaping @Sendable (SubtitleLanguage, SubtitleLanguage) async -> Void,
      status:
        @escaping @Sendable (SubtitleLanguage, SubtitleLanguage) async -> SubtitleAvailability?,
      detect: @escaping @Sendable (String) -> String?,
      dictationActive: @escaping @Sendable () async -> Bool,
      dictationStarts: @escaping @Sendable () async -> Int,
      languages: [SubtitleLanguage],
      sleep: @escaping @Sendable (Duration) async throws -> Void,
      clock: @escaping @Sendable () -> ContinuousClock.Instant,
      publish: @escaping @Sendable (SubtitleUpdate) async -> Void,
      log: @escaping @Sendable () async -> DiagnosticLog?
    ) {
      self.drain = drain
      self.drainMine = drainMine
      self.loadRecognizer = loadRecognizer
      self.translate = translate
      self.discard = discard
      self.status = status
      self.detect = detect
      self.dictationActive = dictationActive
      self.dictationStarts = dictationStarts
      self.languages = languages
      self.sleep = sleep
      self.clock = clock
      self.publish = publish
      self.log = log
    }
  }

  private static let cadence: Duration = .milliseconds(300)
  private static let translationBound: Duration = .seconds(3)
  private static let endedAfter = 3

  private struct Stream {
    var audio: SubtitleAudio
    var pending = false
    var lastDetected: String?
    var missing: SubtitlePair?
  }

  private struct Streams {
    var call = Stream(audio: SubtitleAudio())
    var mine = Stream(audio: SubtitleAudio(floorPeak: SubtitleAudio.mineFloorPeak))

    subscript(mine isMine: Bool) -> Stream {
      get { isMine ? mine : call }
      set { if isMine { mine = newValue } else { call = newValue } }
    }

    var pending: Bool { call.pending || mine.pending }
    var missing: SubtitlePair? { call.missing ?? mine.missing }
  }

  private let deps: Dependencies
  private var choice: SubtitleChoice
  private var showsMine: Bool
  private var streams = Streams()
  private var echo = SubtitleEcho()
  private var emptyDrains = 0
  private var mineHeld = false
  private var startsSeen = 0
  private var failures = SubtitleFailures()
  private var status: SubtitleStatus?
  private var pending = false
  private var nextLine = 0
  private var lastStatus: [SubtitlePair: SubtitleAvailability] = [:]
  private var voices: SubtitleVoices?
  private var news: [SubtitleUpdate] = []
  private(set) var feeding: Task<Void, Never>?

  public init(_ dependencies: Dependencies, choice: SubtitleChoice, showsMine: Bool) {
    deps = dependencies
    self.choice = choice
    self.showsMine = showsMine
  }

  public func choose(_ choice: SubtitleChoice) {
    self.choice = choice
    streams.call.missing = nil
    streams.mine.missing = nil
  }

  public func downloaded(_ pair: SubtitlePair) async {
    if streams.call.missing == pair { streams.call.missing = nil }
    if streams.mine.missing == pair { streams.mine.missing = nil }
    await deps.publish(.needsTranslationLanguage(streams.missing))
  }

  public func showMine(_ on: Bool) {
    if on, !showsMine { mineHeld = true }
    showsMine = on
  }

  public func nameSpeakers(with diarizer: (any LiveDiarizing)?) async {
    voices = nil
    news = []
    await feeding?.value
    voices = diarizer.map { SubtitleVoices($0, from: streams.call.audio.end) }
  }

  public func run() async {
    guard await yielded() else { return }
    let recognizer: any MeetingRecognizing
    do { recognizer = try await deps.loadRecognizer() } catch {
      guard !Task.isCancelled else { return }
      await failed(.load, code: SubtitleFailures.code(of: error))
      await show(.modelFailed)
      return
    }
    guard await yielded() else { return }
    _ = deps.drain()
    _ = deps.drainMine()
    startsSeen = await deps.dictationStarts()
    while !Task.isCancelled {
      do { try await deps.sleep(Self.cadence) } catch { return }
      if !(await deps.dictationActive()) { await listenToOthers(recognizer) }
      await listenToMine(recognizer)
      while !news.isEmpty { await deps.publish(news.removeFirst()) }
    }
  }

  private func listenToOthers(_ recognizer: any MeetingRecognizing) async {
    let call = deps.drain()
    feedVoices(call)
    guard call.isEmpty else {
      emptyDrains = 0
      echo.hear(call)
      streams.call.audio.append(call)
      await advance(recognizer, mine: false)
      return
    }
    emptyDrains += 1
    guard emptyDrains == Self.endedAfter else { return }
    if streams.call.audio.canRecognise { await pass(recognizer, mine: false, ended: true) }
    streams.call.audio.empty()
    await setPending(false, mine: false)
  }

  private func listenToMine(_ recognizer: any MeetingRecognizing) async {
    let runs = deps.drainMine()
    let starts = await deps.dictationStarts()
    let active = await deps.dictationActive()
    let interrupted = !showsMine || active || starts != startsSeen
    let held = mineHeld
    startsSeen = starts
    mineHeld = interrupted
    guard !interrupted, !held else {
      echo.forget()
      streams.mine.audio.empty()
      await setPending(false, mine: true)
      if !showsMine, streams.mine.missing != nil { await needsLanguage(nil, mine: true) }
      return
    }
    let cleaned = echo.clean(runs)
    guard !cleaned.isEmpty else { return }
    streams.mine.audio.append(cleaned)
    await advance(recognizer, mine: true)
  }

  private func feedVoices(_ call: [MeetingRun]) {
    if voices?.hear(call, from: streams.call.audio.end, at: deps.clock()) == true { news = [] }
    if voices?.isTooFarBehind == true { stopNaming(code: 0) }
    guard feeding == nil, voices?.isWaiting == true else { return }
    feeding = Task { await hearVoices() }
  }

  private func hearVoices() async {
    defer { feeding = nil }
    while !(await deps.dictationActive()),
      let diarizer = voices?.diarizer, let piece = voices?.next()
    {
      do {
        if piece.startsOver { await diarizer.startOver() }
        let turns = try await diarizer.hear(piece.samples)
        tell(voices?.hear(turns, in: piece.round))
      } catch {
        if voices?.round == piece.round { stopNaming(code: SubtitleFailures.code(of: error)) }
      }
    }
  }

  private func stopNaming(code: Int) {
    voices = nil
    news.append(.namesFailed(code: code))
  }

  private func tell(_ names: [SubtitleName]?) {
    if let names, !names.isEmpty { news.append(.named(names)) }
  }

  private func advance(_ recognizer: any MeetingRecognizing, mine: Bool) async {
    if streams[mine: mine].audio.isInaudible {
      streams[mine: mine].audio.empty()
      await setPending(false, mine: mine)
    } else if streams[mine: mine].audio.canRecognise {
      await pass(recognizer, mine: mine)
    }
  }

  private func yielded() async -> Bool {
    while await deps.dictationActive() {
      do { try await deps.sleep(Self.cadence) } catch { return false }
    }
    return !Task.isCancelled
  }

  private func pass(
    _ recognizer: any MeetingRecognizing, mine: Bool, ended: Bool = false
  ) async {
    let audio = streams[mine: mine].audio
    let samples = mine ? audio.samples : audio.boosted()
    let words: [TimedText]
    do { words = try await recognizer.recognize(samples, languages: .default) } catch {
      guard !Task.isCancelled else { return }
      streams[mine: mine].audio.empty()
      failures.passFailed()
      await failed(.recognize, code: SubtitleFailures.code(of: error))
      await setPending(false, mine: mine)
      if failures.cannotRecognise { await show(.cannotRecognise) }
      return
    }
    failures.passSucceeded()
    await show(nil)
    let cut = SubtitleCut(
      words: words, duration: audio.duration, quietTail: SubtitleAudio.quietTail(samples),
      ended: ended)
    streams[mine: mine].audio.drop(seconds: cut.dropSeconds)
    if let text = cut.committed {
      let span = cut.span.map { audio.start + $0.lowerBound...audio.start + $0.upperBound }
      await commit(text, span: span, mine: mine)
    }
    await setPending(cut.pending, mine: mine)
  }

  private func commit(_ text: String, span: ClosedRange<Double>?, mine: Bool) async {
    guard await yielded() else { return }
    let choice = mine ? SubtitleChoice(source: .detect, target: choice.target) : choice
    guard let (shown, marker) = await rendered(text, choice: choice, mine: mine) else { return }
    let line = SubtitleLine(id: nextLine, text: shown, marker: marker, speaker: mine ? .me : nil)
    nextLine += 1
    if !mine, voices?.forgetsNames() == true { await deps.publish(.namesForgotten) }
    await deps.publish(.line(line))
    if !mine, let span { tell(voices?.expect(line.id, in: span)) }
  }

  private func rendered(_ text: String, choice: SubtitleChoice, mine: Bool) async
    -> (String, SubtitleMarker?)?
  {
    let source = SubtitleLanguages.effectiveSource(
      choice.source, detected: detected(text, for: choice.source, mine: mine),
      among: deps.languages)
    guard let target = choice.target, target != source else {
      await needsLanguage(nil, mine: mine)
      return (text, nil)
    }
    let pair = SubtitlePair(source: source, target: target)
    let status = await availability(of: pair)
    await needsLanguage(status == .supported ? pair : nil, mine: mine)
    guard let status else { return (text, .couldNotTranslate) }
    switch status {
    case .installed: return await translation(of: text, pair)
    case .supported: return (text, .notDownloaded)
    case .unsupported: return (text, .unsupported)
    }
  }

  private func detected(_ text: String, for source: SubtitleSourceChoice, mine: Bool) -> String? {
    guard source == .detect else { return nil }
    let code = SubtitleLanguages.detected(
      deps.detect(text), length: text.count, last: streams[mine: mine].lastDetected)
    streams[mine: mine].lastDetected = code
    return code
  }

  private func availability(of pair: SubtitlePair) async -> SubtitleAvailability? {
    let answer = await pair.availability(
      reading: deps.status, sleep: deps.sleep, otherwise: lastStatus[pair])
    lastStatus[pair] = answer
    return answer
  }

  private func translation(of text: String, _ pair: SubtitlePair) async -> (
    String, SubtitleMarker?
  )? {
    let translate = deps.translate
    let work = Task { () -> Result<String, any Error> in
      do { return .success(try await translate(text, pair.source, pair.target)) } catch {
        return .failure(error)
      }
    }
    let code: Int
    if await MeetingBound.wait(for: work, atMost: Self.translationBound, sleep: deps.sleep) {
      switch await work.value {
      case .success(let translated): return (translated, nil)
      case .failure(let error):
        code = SubtitleFailures.code(of: error)
      }
    } else {
      work.cancel()
      code = 0
    }
    guard !Task.isCancelled else { return nil }
    await deps.discard(pair.source, pair.target)
    await failed(.translate, code: code)
    return (text, .couldNotTranslate)
  }

  private func setPending(_ pending: Bool, mine: Bool) async {
    streams[mine: mine].pending = pending
    guard streams.pending != self.pending else { return }
    self.pending = streams.pending
    await deps.publish(.pending(self.pending))
  }

  private func needsLanguage(_ pair: SubtitlePair?, mine: Bool) async {
    streams[mine: mine].missing = pair
    await deps.publish(.needsTranslationLanguage(streams.missing))
  }

  private func show(_ status: SubtitleStatus?) async {
    guard status != self.status else { return }
    self.status = status
    await deps.publish(.status(status))
  }

  private func failed(_ kind: SubtitleFailures.Kind, code: Int) async {
    let log = await deps.log()
    failures.record(kind, code: code, in: log)
  }
}
