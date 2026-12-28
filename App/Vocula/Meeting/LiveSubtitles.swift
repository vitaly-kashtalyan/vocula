import Combine
import Foundation
import Observation
import Synchronization
import VoculaKit
import VoculaParakeet

struct NamedSubtitleLanguage: Hashable {
  let language: SubtitleLanguage
  let name: String
}

struct SubtitleModelSource {
  var ready: @MainActor () -> Bool
  var claimedElsewhere: @MainActor () -> Bool
  var fetch: @MainActor () async -> Bool
  var follow:
    @MainActor (@escaping @MainActor (_ fraction: Double?, _ waitingForNetwork: Bool) -> Void)
      -> AnyCancellable
  var cancel: @MainActor () -> Void

  static var inert: Self {
    Self(
      ready: { false }, claimedElsewhere: { true }, fetch: { false },
      follow: { _ in AnyCancellable {} }, cancel: {})
  }
}

@MainActor @Observable
final class LiveSubtitles: SubtitleMeetingHooks {
  struct Environment {
    var defaults: UserDefaults?
    var isSecondCopy: Bool
    var loadRecognizer: @Sendable () async throws -> any MeetingRecognizing
    var loadDiarizer: @Sendable () async throws -> any LiveDiarizing
    var model: SubtitleModelSource
    var speakerModel: SubtitleModelSource
    var translate: @Sendable (String, SubtitleLanguage, SubtitleLanguage) async throws -> String
    var discard: @Sendable (SubtitleLanguage, SubtitleLanguage) async -> Void
    var status: @Sendable (SubtitleLanguage, SubtitleLanguage) async -> SubtitleAvailability?
    var identifiers: @Sendable () async -> [String]
    var detect: @Sendable (String) -> String?
    var preferredLanguages: @MainActor () -> [String]
    var interfaceLocale: @MainActor () -> Locale = { .interface }
    var clock: @Sendable () -> ContinuousClock.Instant = { .now }
    var sleep: @Sendable (Duration) async throws -> Void
    var now: @Sendable () -> UInt64
    var makeSource: @Sendable () -> any PausableTrackSource
    var othersPlay: @Sendable () async -> Bool
    var showPanel: @MainActor (LiveSubtitles) -> Void
    var hidePanel: @MainActor () -> Void
    var log: @MainActor () -> DiagnosticLog?
    var discardAll: @Sendable () async -> Void = {}
    var announce: @MainActor (String) -> Void = { _ in }
    var fixtureLines: [SubtitleLine] = []
    var fixtureMissing: SubtitlePair?

    static var inert: Environment {
      Environment(
        defaults: nil, isSecondCopy: false, loadRecognizer: { throw CancellationError() },
        loadDiarizer: { throw CancellationError() }, model: .inert, speakerModel: .inert,
        translate: { text, _, _ in text },
        discard: { _, _ in }, status: { _, _ in .unsupported }, identifiers: { [] },
        detect: { _ in nil }, preferredLanguages: { [] },
        sleep: { _ in throw CancellationError() }, now: { 0 },
        makeSource: { SystemAudioTap(queue: SystemAudioTap.subtitlesQueue) },
        othersPlay: { false }, showPanel: { _ in }, hidePanel: {}, log: { nil })
    }
  }

  private enum Keys {
    static let enabled = "meeting.subtitles.enabled"
    static let source = "meeting.subtitles.source"
    static let target = "meeting.subtitles.target"
    static let textSize = "meeting.subtitles.textSize"
    static let mine = "meeting.subtitles.mine"
    static let speakers = "meeting.subtitles.speakers"
  }

  private static let modelPoll: Duration = .seconds(1)
  private static let promptLimit: Duration = .seconds(15)
  static let freeingLimit: Duration = .seconds(10)

  private(set) var switchOn = false
  private(set) var running = false
  private(set) var recording = false
  private(set) var listening = false
  private var history = SubtitleHistory()
  private(set) var pending = false
  private(set) var status: SubtitleStatus?
  private(set) var missing: SubtitlePair?
  private(set) var trouble: SubtitleTrouble?
  private(set) var fetch = SubtitleModelFetch()
  private(set) var choice = SubtitleChoice(
    source: .language(SubtitleLanguages.english), target: nil)
  private(set) var sources: [NamedSubtitleLanguage] = []
  private(set) var targets: [NamedSubtitleLanguage] = []
  private(set) var textSize = SubtitleTextSize.standard
  private(set) var showsMine = false
  private(set) var showsSpeakers = false
  private var speakerFetch = SubtitleModelFetch()
  private var namesFailed = false
  private var explainsDelay = false
  private var showing: Task<Void, Never>?

  @ObservationIgnored private(set) var run: Task<Void, Never>?
  @ObservationIgnored private var capturing: Task<Void, Never>?
  @ObservationIgnored private var environment: Environment
  @ObservationIgnored private var lifecycle = SubtitleLifecycle(switchOn: false)
  @ObservationIgnored private var drainMine: (@Sendable () -> [MeetingRun]) = { [] }
  @ObservationIgnored private var signals: StreamFanout<DictationSignal>?
  @ObservationIgnored private var follower: Task<Void, Never>?
  @ObservationIgnored private let sharedYield = SharedYield()
  @ObservationIgnored private var generation = 0
  @ObservationIgnored private var subtitler: LiveSubtitler?
  @ObservationIgnored private(set) var naming: Task<Void, Never>?
  @ObservationIgnored private var named: LiveSubtitler?
  @ObservationIgnored private var languageRead: Task<[SubtitleLanguage], Never>?
  @ObservationIgnored private var picking: Task<SubtitlePair?, Never>?
  @ObservationIgnored private var announcements = SubtitleAnnouncements()
  @ObservationIgnored private var installed = false
  @ObservationIgnored private var failures = SubtitleFailures()
  @ObservationIgnored private var watchesLine = false

  init(_ environment: Environment = .inert) {
    self.environment = environment
    restoreStored()
  }

  func install(_ environment: Environment) {
    guard !installed else { return }
    installed = true
    self.environment = environment
    restoreStored()
    guard !environment.fixtureLines.isEmpty else { return }
    history = SubtitleHistory(environment.fixtureLines)
    missing = environment.fixtureMissing
    recording = true
    _ = readLanguages()
    environment.showPanel(self)
  }

  func wants(_ model: ModelID) -> Bool {
    running && (model != .liveDiarizer || showsSpeakers)
  }

  var yieldsToDictation: Bool { sharedYield.isActive(at: environment.now()) }

  var lines: [SubtitleLine] { history.lines }

  var panelLine: SubtitlePanelLine {
    SubtitlePanelLine.decide(
      trouble: trouble, status: status, fetch: fetch.state,
      names: SubtitleNamesLine.decide(
        on: showsSpeakers, explains: explainsDelay, fetch: speakerFetch.state, failed: namesFailed),
      hasLines: !lines.isEmpty, listening: listening)
  }

  func launched() { handle(.launched) }

  func setSwitch(_ on: Bool) { handle(.switchSet(on)) }

  func panelClosedByUser() { handle(.panelClosed) }

  func resize(larger: Bool) {
    guard
      let size = larger
        ? SubtitleTextSize.larger(than: textSize) : SubtitleTextSize.smaller(than: textSize)
    else { return }
    textSize = size
    store([Keys.textSize: size])
  }

  func pick(_ choice: SubtitleChoice) -> Task<SubtitlePair?, Never> {
    picking?.cancel()
    let picked = Task {
      let pair = await choose(choice)
      return Task.isCancelled ? nil : pair
    }
    picking = picked
    return picked
  }

  func preparationFailed(_ error: any Error) {
    guard !(error is CancellationError) else { return }
    logFailure(.prepare, code: SubtitleFailures.code(of: error))
  }

  func languagePrepared() async {
    guard let pair = missing,
      await pair.availability(reading: environment.status, sleep: environment.sleep) == .installed,
      missing == pair
    else { return }
    missing = nil
    await subtitler?.downloaded(pair)
  }

  func downloadOffer() async -> SubtitlePair? {
    _ = await readLanguages().value
    return await offer(for: choice)
  }

  func choose(_ choice: SubtitleChoice) async -> SubtitlePair? {
    let previous = self.choice
    self.choice = choice
    missing = nil
    var changed: [String: Any] = [:]
    if choice.source != previous.source {
      changed[Keys.source] = SubtitleLanguages.encode(source: choice.source)
    }
    if choice.target != previous.target {
      changed[Keys.target] = SubtitleLanguages.encode(target: choice.target)
    }
    store(changed)
    await subtitler?.choose(choice)
    return await offer(for: choice)
  }

  @discardableResult
  func showMine(_ on: Bool) -> Task<Void, Never> {
    showsMine = on
    store([Keys.mine: on])
    return passMine()
  }

  func showSpeakers(_ on: Bool) {
    showsSpeakers = on
    explainsDelay = on
    announcements.namesRetried()
    store([Keys.speakers: on])
    if !on { history.forgetNames() }
    nameSpeakers()
  }

  private func nameSpeakers() {
    naming?.cancel()
    environment.speakerModel.cancel()
    speakerFetch = SubtitleModelFetch()
    let (previous, named) = (naming, named)
    self.named = nil
    naming = Task {
      await freed(previous, named)
      guard !Task.isCancelled else { return }
      namesFailed = false
      guard showsSpeakers, listening,
        await arrived(environment.speakerModel, \.speakerFetch, failure: .speakersFetch)
      else { return }
      while yieldsToDictation {
        do { try await environment.sleep(Self.modelPoll) } catch { return }
      }
      await loadDiarizer()
    }
  }

  private func freed(_ previous: Task<Void, Never>?, _ named: LiveSubtitler?) async {
    let freeing = Task {
      await previous?.value
      await named?.nameSpeakers(with: nil)
    }
    let inTime = await MeetingBound.wait(
      for: freeing, atMost: Self.freeingLimit, sleep: environment.sleep)
    if !inTime, !Task.isCancelled {
      namesFailed = true
      logFailure(.speakersFail, code: 0)
    }
    await freeing.value
  }

  private func loadDiarizer() async {
    do {
      let diarizer = try await environment.loadDiarizer()
      guard !Task.isCancelled, let subtitler else { return }
      named = subtitler
      await subtitler.nameSpeakers(with: diarizer)
    } catch {
      guard !Task.isCancelled else { return }
      namesFailed = true
      logFailure(.speakersLoad, code: SubtitleFailures.code(of: error))
    }
  }

  @discardableResult
  private func passMine() -> Task<Void, Never> {
    let (subtitler, previous, on) = (subtitler, showing, hearsMine)
    let next = Task {
      await previous?.value
      await subtitler?.showMine(on)
    }
    showing = next
    return next
  }

  private func offer(for choice: SubtitleChoice) async -> SubtitlePair? {
    guard let pair = SubtitleLanguages.promptPair(for: choice, status: .supported),
      let status = await pair.availability(reading: environment.status, sleep: environment.sleep)
    else { return nil }
    return SubtitleLanguages.promptPair(for: choice, status: status)
  }

  private var hearsMine: Bool { showsMine && recording }

  func recordingChanged(_ recording: Bool) {
    self.recording = recording
    passMine()
  }

  func stopForTermination() async {
    handle(.terminating)
    guard let run else { return }
    _ = await MeetingBound.wait(
      for: run, atMost: MeetingBound.termination, sleep: environment.sleep)
  }

  func pipelineStarted(_ signals: StreamFanout<DictationSignal>) {
    self.signals = signals
    sharedYield.pipelineEnded()
    follow()
  }

  func listenerReady(mine: @escaping @Sendable () -> [MeetingRun]) { drainMine = mine }

  private func restoreStored() {
    lifecycle = SubtitleLifecycle(
      switchOn: environment.defaults?.bool(forKey: Keys.enabled) ?? false)
    switchOn = lifecycle.switchOn
    textSize = SubtitleTextSize.restored(
      environment.defaults?.object(forKey: Keys.textSize) as? Double)
    showsMine = environment.defaults?.bool(forKey: Keys.mine) ?? false
    showsSpeakers = environment.defaults?.bool(forKey: Keys.speakers) ?? false
  }

  private func handle(_ event: SubtitleLifecycle.Event) {
    let effects = lifecycle.handle(event)
    switchOn = lifecycle.switchOn
    effects.forEach(perform)
  }

  private func perform(_ effect: SubtitleLifecycle.Effect) {
    switch effect {
    case .start:
      history = SubtitleHistory()
      _ = readLanguages()
      watchLine()
      environment.showPanel(self)
      start()
    case .stop:
      stop()
    case .closePanel:
      environment.hidePanel()
    case .storeSwitch(let on):
      store([Keys.enabled: on])
    }
  }

  private func store(_ values: [String: Any]) {
    guard !values.isEmpty,
      !environment.isSecondCopy,
      let defaults = environment.defaults
    else { return }
    for (key, value) in values { defaults.set(value, forKey: key) }
    defaults.synchronize()
  }

  private func readLanguages() -> Task<[SubtitleLanguage], Never> {
    if let languageRead { return languageRead }
    let identifiers = environment.identifiers
    let read = Task {
      let languages = SubtitleLanguages.collapse(await identifiers())
      if languages.isEmpty { languageRead = nil } else { restoreChoice(among: languages) }
      return languages
    }
    languageRead = read
    return read
  }

  private func restoreChoice(among languages: [SubtitleLanguage]) {
    let defaults = environment.defaults
    let locale = environment.interfaceLocale()
    targets = languages.map {
      NamedSubtitleLanguage(
        language: $0, name: SubtitleLanguages.name(of: $0, among: languages, locale: locale))
    }
    .sorted { $0.name.compare($1.name, locale: locale) == .orderedAscending }
    let spoken = Set(SubtitleLanguages.sources(languages))
    sources = targets.filter { spoken.contains($0.language) }
    choice = SubtitleLanguages.decode(
      source: defaults?.string(forKey: Keys.source), target: defaults?.string(forKey: Keys.target),
      among: languages, preferred: environment.preferredLanguages())
  }

  private func start() {
    generation += 1
    running = true
    listening = false
    pending = false
    status = nil
    missing = nil
    trouble = nil
    explainsDelay = false
    fetch = SubtitleModelFetch()
    failures = SubtitleFailures()
    announcements = SubtitleAnnouncements()
    let previous = run
    let generation = generation
    run = Task {
      await captureEnded(generation)
      await previous?.value
      guard !Task.isCancelled else { return }
      let capture = SubtitleCapture(captureDependencies(generation))
      let capturing = Task { await capture.run() }
      self.capturing = capturing
      await withTaskCancellationHandler {
        await subtitle(from: capture, generation)
      } onCancel: {
        capturing.cancel()
      }
      capturing.cancel()
      await capturing.value
    }
  }

  private func captureEnded(_ generation: Int) async {
    guard let capturing,
      !(await MeetingBound.wait(
        for: capturing, atMost: Self.promptLimit, sleep: environment.sleep))
    else { return }
    troubled(.waitingForPermission, generation)
    await capturing.value
    troubled(nil, generation)
  }

  private func subtitle(from capture: SubtitleCapture, _ generation: Int) async {
    guard await arrived(environment.model, \.fetch, failure: .fetch) else { return }
    let languages = await readLanguages().value
    guard !Task.isCancelled else { return }
    let subtitler = LiveSubtitler(
      dependencies(capture, languages, generation), choice: choice, showsMine: hearsMine)
    self.subtitler = subtitler
    await subtitler.run()
    self.subtitler = nil
    await environment.discardAll()
  }

  private func stop() {
    running = false
    listening = false
    pending = false
    fetch.stop()
    run?.cancel()
    environment.model.cancel()
    nameSpeakers()
  }

  private func follow() {
    follower?.cancel()
    follower = nil
    guard let signals else { return }
    let stream = signals.subscribe()
    let (sharedYield, now) = (sharedYield, environment.now)
    follower = Task {
      for await signal in stream { sharedYield.apply(signal, at: now()) }
      if !Task.isCancelled { sharedYield.pipelineEnded() }
    }
  }

  private func arrived(
    _ source: SubtitleModelSource,
    _ fetch: ReferenceWritableKeyPath<LiveSubtitles, SubtitleModelFetch>,
    failure: SubtitleFailures.Kind
  ) async -> Bool {
    while !Task.isCancelled {
      var action = self[keyPath: fetch].next(
        modelReady: source.ready(), downloaderBusy: source.claimedElsewhere())
      if action == .fetch {
        let progress = source.follow { [weak self] in self?.progressed(fetch, $0, $1) }
        _ = await source.fetch()
        progress.cancel()
        guard !Task.isCancelled else { return false }
        action = self[keyPath: fetch].fetchReturned(
          modelReady: source.ready(), downloaderBusy: source.claimedElsewhere())
      }
      switch action {
      case .start:
        return true
      case .showFailed:
        logFailure(failure, code: 0)
      case .wait, .fetch:
        break
      }
      do { try await environment.sleep(Self.modelPoll) } catch { return false }
    }
    return false
  }

  private func progressed(
    _ fetch: ReferenceWritableKeyPath<LiveSubtitles, SubtitleModelFetch>, _ fraction: Double?,
    _ waitingForNetwork: Bool
  ) {
    var next = self[keyPath: fetch]
    next.progress(fraction, waitingForNetwork: waitingForNetwork)
    if next != self[keyPath: fetch] { self[keyPath: fetch] = next }
  }

  private func captureDependencies(_ generation: Int) -> SubtitleCapture.Dependencies {
    let (sharedYield, now, othersPlay) = (sharedYield, environment.now, environment.othersPlay)
    return SubtitleCapture.Dependencies(
      makeSource: environment.makeSource,
      isNeeded: { [weak self] in
        if await self?.recording == true { return true }
        return await othersPlay()
      },
      dictationActive: { sharedYield.isActive(at: now()) }, now: now, sleep: environment.sleep,
      publish: { [weak self] in await self?.troubled($0, generation) },
      failed: { [weak self] in await self?.logFailure(.capture, code: $0) })
  }

  private func troubled(_ trouble: SubtitleTrouble?, _ generation: Int) {
    guard running, generation == self.generation else { return }
    self.trouble = trouble
  }

  private func dependencies(
    _ capture: SubtitleCapture, _ languages: [SubtitleLanguage], _ generation: Int
  ) -> LiveSubtitler.Dependencies {
    let (sharedYield, now, load) = (sharedYield, environment.now, environment.loadRecognizer)
    return LiveSubtitler.Dependencies(
      drain: { capture.drain() },
      drainMine: drainMine,
      loadRecognizer: { [weak self] in
        let recognizer = try await load()
        await self?.loaded(generation)
        return recognizer
      },
      translate: environment.translate,
      discard: environment.discard, status: environment.status, detect: environment.detect,
      dictationActive: { sharedYield.isActive(at: now()) },
      dictationStarts: { sharedYield.starts }, languages: languages,
      sleep: environment.sleep, clock: environment.clock,
      publish: { [weak self] in await self?.receive($0, from: generation) },
      log: { [weak self] in await self?.currentLog() })
  }

  private func currentLog() -> DiagnosticLog? { environment.log() }

  private func logFailure(_ kind: SubtitleFailures.Kind, code: Int) {
    failures.record(kind, code: code, in: environment.log())
  }

  private func loaded(_ generation: Int) {
    guard running, generation == self.generation else { return }
    listening = true
    nameSpeakers()
  }

  private func watchLine() {
    guard !watchesLine else { return }
    watchesLine = true
    announceLineChanges()
  }

  private func announceLineChanges() {
    let (line, footerShown) = withObservationTracking {
      (panelLine, missing != nil)
    } onChange: { [weak self] in
      Task { @MainActor in self?.announceLineChanges() }
    }
    guard lifecycle.running else { return }
    for speech in announcements.speak(line, footer: footerShown, recording: recording) {
      if let spoken = Self.spoken(speech) { environment.announce(String(localized: spoken)) }
    }
  }

  private static func spoken(_ speech: SubtitleAnnouncements.Speech) -> LocalizedStringResource? {
    switch speech {
    case .line(let line): MenuCopy.subtitlesLine(line)
    case .footer: MenuCopy.subtitlesNeedsLanguage
    }
  }

  private func receive(_ update: SubtitleUpdate, from generation: Int) {
    guard running, generation == self.generation else { return }
    switch update {
    case .line(let line): history.add(line)
    case .pending(let pending): self.pending = pending
    case .status(let status): self.status = status
    case .needsTranslationLanguage(let pair): missing = pair
    case .named(let names) where named != nil:
      explainsDelay = false
      history.name(names)
    case .namesForgotten where named != nil:
      history.forgetNames()
    case .namesFailed(let code) where named != nil:
      namesFailed = true
      logFailure(.speakersFail, code: code)
    case .named, .namesForgotten, .namesFailed: break
    }
  }
}

extension LiveSubtitles.Environment {
  static func live(
    services: SubtitleServices, store: ModelStore,
    dictationMayFetch: @escaping @MainActor () -> Bool,
    dictationWarmUp: @escaping @MainActor () async -> Void,
    panel: @escaping @MainActor () -> SubtitlesPanel?,
    log: @escaping @MainActor () -> DiagnosticLog?
  ) -> Self {
    let model = store.url(for: .parakeetUltra)
    let diarizer = store.url(for: .liveDiarizer)
    return Self(
      defaults: .standard, isSecondCopy: VoculaAppDelegate.isSecondCopy,
      loadRecognizer: {
        await dictationWarmUp()
        return try await ParakeetMeetingRecognizer.load(modelDirectory: model)
      },
      loadDiarizer: { try await NemotronLiveDiarizer.load(modelDirectory: diarizer) },
      model: .live(.parakeetUltra, services: services, store: store, elsewhere: dictationMayFetch),
      speakerModel: .live(.liveDiarizer, services: services, store: store),
      translate: { try await services.translating().translate($0, from: $1, to: $2) },
      discard: { await services.translator?.discard(from: $0, to: $1) },
      status: { await services.translating().status(from: $0, to: $1) },
      identifiers: { await SubtitleTranslator.identifiers() },
      detect: { SubtitleDetector.detect($0) },
      preferredLanguages: { VoculaAppDelegate.systemLanguages },
      sleep: { try await Task.sleep(for: $0) }, now: { Meetings.hostNanos() },
      makeSource: { SystemAudioTap(queue: SystemAudioTap.subtitlesQueue) },
      othersPlay: { await CallWatch.othersPlay() },
      showPanel: { panel()?.show($0) }, hidePanel: { panel()?.hide() }, log: log,
      discardAll: { await services.translator?.discardAll() },
      announce: { Announce.say($0, priority: .medium) })
  }
}

extension SubtitleModelSource {
  static func live(
    _ model: ModelID, services: SubtitleServices, store: ModelStore,
    elsewhere: @escaping @MainActor () -> Bool = { false }
  ) -> Self {
    Self(
      ready: { !elsewhere() && store.isReady([model]) },
      claimedElsewhere: { elsewhere() || ModelClaims.shared.isClaimed(model) },
      fetch: { await services.fetcher(of: model).downloadAutomatically() },
      follow: { report in
        let downloader = services.fetcher(of: model)
        return downloader.$fraction
          .combineLatest(downloader.$isDownloading, downloader.$waitingForConnectivity)
          .sink { report($1 ? $0[model] : nil, $2) }
      },
      cancel: { services.downloaders[model]?.cancel() })
  }
}

@MainActor
final class SubtitleServices {
  private let makeDownloader: @MainActor (ModelID) -> ModelDownloader
  private(set) var downloaders: [ModelID: ModelDownloader] = [:]
  private(set) var translator: SubtitleTranslator?

  init(downloader: @escaping @MainActor (ModelID) -> ModelDownloader) {
    makeDownloader = downloader
  }

  func fetcher(of model: ModelID) -> ModelDownloader {
    if let downloader = downloaders[model] { return downloader }
    let made = makeDownloader(model)
    downloaders[model] = made
    return made
  }

  func translating() -> SubtitleTranslator {
    if let translator { return translator }
    let made = SubtitleTranslator()
    translator = made
    return made
  }
}

private final class SharedYield: Sendable {
  private let state = Mutex(SubtitleYield())

  func apply(_ signal: DictationSignal, at now: UInt64) {
    state.withLock { $0.apply(signal, at: now) }
  }

  func pipelineEnded() { state.withLock { $0.pipelineEnded() } }

  func isActive(at now: UInt64) -> Bool { state.withLock { $0.isActive(at: now) } }

  var starts: Int { state.withLock { $0.starts } }
}
