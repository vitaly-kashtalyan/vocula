import Foundation
import Network
import Observation
import Synchronization
import VoculaKit
import VoculaParakeet

@MainActor @Observable
final class LiveSubtitles: SubtitleMeetingHooks {
  struct Environment {
    var defaults: UserDefaults?
    var isSecondCopy: Bool
    var loadRecognizer: @Sendable () async throws -> any MeetingRecognizing
    var modelReady: @MainActor () -> Bool
    var claimedElsewhere: @MainActor () -> Bool
    var networkAllowed: @MainActor () -> Bool
    var fetch: @MainActor () async -> Bool
    var downloadFraction: @MainActor () -> Double?
    var translate: @Sendable (String, SubtitleLanguage, SubtitleLanguage) async throws -> String
    var discard: @Sendable (SubtitleLanguage, SubtitleLanguage) async -> Void
    var status: @Sendable (SubtitleLanguage, SubtitleLanguage) async -> SubtitleAvailability
    var identifiers: @Sendable () async -> [String]
    var detect: @Sendable (String) -> String?
    var preferredLanguages: @MainActor () -> [String]
    var interfaceLocale: @MainActor () -> Locale = { .interface }
    var sleep: @Sendable (Duration) async throws -> Void
    var now: @Sendable () -> UInt64
    var showPanel: @MainActor (LiveSubtitles) -> Void
    var hidePanel: @MainActor () -> Void
    var log: @MainActor () -> DiagnosticLog?
    var fixtureLines: [SubtitleLine] = []

    static var inert: Environment {
      Environment(
        defaults: nil, isSecondCopy: false, loadRecognizer: { throw CancellationError() },
        modelReady: { false }, claimedElsewhere: { true }, networkAllowed: { false },
        fetch: { false }, downloadFraction: { nil }, translate: { text, _, _ in text },
        discard: { _, _ in }, status: { _, _ in .unsupported }, identifiers: { [] },
        detect: { _ in nil }, preferredLanguages: { [] },
        sleep: { _ in throw CancellationError() }, now: { 0 },
        showPanel: { _ in }, hidePanel: {}, log: { nil })
    }
  }

  private enum Keys {
    static let enabled = "meeting.subtitles.enabled"
    static let source = "meeting.subtitles.source"
    static let target = "meeting.subtitles.target"
  }

  private static let modelPoll: Duration = .seconds(1)
  private static let statusBound: Duration = .seconds(1)

  private(set) var switchOn = false
  private(set) var running = false
  private(set) var lines: [SubtitleLine] = []
  private(set) var pending = false
  private(set) var status: SubtitleStatus?
  private(set) var footer = false
  private(set) var warnings: [MeetingWarning] = []
  private(set) var downloadFraction: Double?
  private(set) var downloadFailed = false
  private(set) var waitingForNetwork = false
  private(set) var choice = SubtitleChoice(
    source: .language(SubtitleLanguages.english), target: nil)
  private(set) var sources: [SubtitleLanguage] = []
  private(set) var targets: [SubtitleLanguage] = []

  @ObservationIgnored private(set) var run: Task<Void, Never>?
  @ObservationIgnored private var environment: Environment
  @ObservationIgnored private var lifecycle = SubtitleLifecycle(switchOn: false)
  @ObservationIgnored private var drain: (@Sendable () -> [MeetingRun]) = { [] }
  @ObservationIgnored private var signals: StreamFanout<DictationSignal>?
  @ObservationIgnored private var follower: Task<Void, Never>?
  @ObservationIgnored private var sharedYield = SharedYield()
  @ObservationIgnored private var generation = 0
  @ObservationIgnored private var subtitler: LiveSubtitler?
  @ObservationIgnored private var languageRead: Task<[SubtitleLanguage], Never>?

  init(_ environment: Environment = .inert) {
    self.environment = environment
    restoreSwitch()
  }

  func install(_ environment: Environment) {
    self.environment = environment
    restoreSwitch()
    guard !environment.fixtureLines.isEmpty else { return }
    lines = environment.fixtureLines
    _ = readLanguages()
    environment.showPanel(self)
  }

  var yieldsToDictation: Bool { sharedYield.isActive(at: environment.now()) }

  var interfaceLocale: Locale { environment.interfaceLocale() }

  func setSwitch(_ on: Bool) { handle(.switchSet(on)) }

  func panelClosedByUser() { handle(.panelClosed) }

  func choose(_ choice: SubtitleChoice) async -> (SubtitleLanguage, SubtitleLanguage)? {
    self.choice = choice
    let stored = SubtitleLanguages.encode(choice)
    store([Keys.source: stored.source, Keys.target: stored.target])
    await subtitler?.choose(choice)
    guard let pair = SubtitleLanguages.promptPair(for: choice, status: .supported, picked: true)
    else { return nil }
    let status = environment.status
    let read = Task { await status(pair.0, pair.1) }
    guard await MeetingBound.wait(for: read, atMost: Self.statusBound, sleep: environment.sleep)
    else { return nil }
    return SubtitleLanguages.promptPair(for: choice, status: await read.value, picked: true)
  }

  func recordingEdge(_ event: SubtitleLifecycle.Event) { handle(event) }

  func warningsChanged(_ warnings: [MeetingWarning]) { self.warnings = warnings }

  func pipelineStarted(_ signals: StreamFanout<DictationSignal>) {
    self.signals = signals
    if lifecycle.wantsSignals { follow() }
  }

  func listenerReady(_ drain: @escaping @Sendable () -> [MeetingRun]) { self.drain = drain }

  private func restoreSwitch() {
    lifecycle = SubtitleLifecycle(
      switchOn: environment.defaults?.bool(forKey: Keys.enabled) ?? false)
    switchOn = lifecycle.switchOn
  }

  private func handle(_ event: SubtitleLifecycle.Event) {
    let effects = lifecycle.handle(event)
    switchOn = lifecycle.switchOn
    effects.forEach(perform)
  }

  private func perform(_ effect: SubtitleLifecycle.Effect) {
    switch effect {
    case .openPanel:
      lines = []
      _ = readLanguages()
      environment.showPanel(self)
    case .emptyPanel:
      lines = []
    case .closePanel:
      environment.hidePanel()
    case .startRunning:
      start()
    case .stopRunning:
      stop()
    case .storeSwitch(let on):
      store([Keys.enabled: on])
    }
  }

  private func store(_ values: [String: Any]) {
    guard SubtitleLifecycle.writesDefaults(isSecondCopy: environment.isSecondCopy),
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
      restoreChoice(among: languages)
      return languages
    }
    languageRead = read
    return read
  }

  private func restoreChoice(among languages: [SubtitleLanguage]) {
    let defaults = environment.defaults
    sources = SubtitleLanguages.sources(languages)
    targets = languages
    choice = SubtitleLanguages.decode(
      source: defaults?.string(forKey: Keys.source), target: defaults?.string(forKey: Keys.target),
      among: languages, preferred: environment.preferredLanguages())
  }

  private func start() {
    generation += 1
    running = true
    pending = false
    status = nil
    footer = false
    downloadFailed = false
    sharedYield = SharedYield()
    follow()
    let previous = run
    let generation = generation
    run = Task {
      await previous?.value
      guard await modelArrived() else { return }
      let languages = await readLanguages().value
      guard !Task.isCancelled else { return }
      let subtitler = LiveSubtitler(dependencies(languages, generation), choice: choice)
      self.subtitler = subtitler
      await subtitler.run()
      self.subtitler = nil
    }
  }

  private func stop() {
    running = false
    pending = false
    waitingForNetwork = false
    downloadFraction = nil
    run?.cancel()
    follower?.cancel()
    follower = nil
  }

  private func follow() {
    follower?.cancel()
    follower = nil
    guard lifecycle.wantsSignals, let signals else { return }
    let stream = signals.subscribe()
    let (sharedYield, now) = (sharedYield, environment.now)
    follower = Task {
      for await signal in stream { sharedYield.apply(signal, at: now()) }
      if !Task.isCancelled { sharedYield.pipelineEnded() }
    }
  }

  private func modelArrived() async -> Bool {
    var fetch = SubtitleModelFetch()
    while !Task.isCancelled {
      var action = fetch.next(
        modelReady: environment.modelReady(), downloaderBusy: environment.claimedElsewhere(),
        networkAllowed: environment.networkAllowed())
      waitingForNetwork = fetch.waitingForNetwork
      if action == .fetch {
        await fetchShowingProgress()
        guard !Task.isCancelled else { return false }
        action = fetch.fetchReturned(
          modelReady: environment.modelReady(), downloaderBusy: environment.claimedElsewhere())
      }
      switch action {
      case .start:
        downloadFailed = false
        return true
      case .showFailed:
        downloadFailed = true
        environment.log()?.record("subtitles.failed", "step=fetch code=0")
      case .wait, .fetch:
        break
      }
      do { try await environment.sleep(Self.modelPoll) } catch { return false }
    }
    return false
  }

  private func fetchShowingProgress() async {
    await withDiscardingTaskGroup { group in
      group.addTask { await self.followProgress() }
      _ = await environment.fetch()
      group.cancelAll()
    }
    downloadFraction = nil
  }

  private func followProgress() async {
    while true {
      downloadFraction = environment.downloadFraction()
      do { try await environment.sleep(Self.modelPoll) } catch { return }
    }
  }

  private func dependencies(_ languages: [SubtitleLanguage], _ generation: Int)
    -> LiveSubtitler.Dependencies
  {
    let (sharedYield, now) = (sharedYield, environment.now)
    return LiveSubtitler.Dependencies(
      drain: drain, loadRecognizer: environment.loadRecognizer, translate: environment.translate,
      discard: environment.discard, status: environment.status, detect: environment.detect,
      dictationActive: { sharedYield.isActive(at: now()) }, languages: languages,
      sleep: environment.sleep,
      publish: { [weak self] in await self?.receive($0, from: generation) },
      log: environment.log())
  }

  private func receive(_ update: SubtitleUpdate, from generation: Int) {
    guard running, generation == self.generation else { return }
    switch update {
    case .line(let line): lines = SubtitleLifecycle.appending(line, to: lines)
    case .pending(let pending): self.pending = pending
    case .status(let status): self.status = status
    case .needsTranslationLanguage(let shown): footer = shown
    }
  }
}

extension LiveSubtitles.Environment {
  static func live(
    downloader: ModelDownloader, store: ModelStore,
    panel: @escaping @MainActor () -> SubtitlesPanel?,
    log: @escaping @MainActor () -> DiagnosticLog?
  ) -> Self {
    let translator = SubtitleTranslator()
    let network = NWPathMonitor()
    network.start(queue: .global(qos: .utility))
    let model = store.url(for: .parakeetUltra)
    return Self(
      defaults: .standard, isSecondCopy: VoculaAppDelegate.isSecondCopy,
      loadRecognizer: { try await ParakeetMeetingRecognizer.load(modelDirectory: model) },
      modelReady: { store.isReady([.parakeetUltra]) },
      claimedElsewhere: { ModelDownloader.claims.withLock { $0.contains(.parakeetUltra) } },
      networkAllowed: {
        let path = network.currentPath
        return !path.isExpensive && !path.isConstrained
      },
      fetch: { await downloader.downloadOne(.parakeetUltra) },
      downloadFraction: {
        downloader.current == .parakeetUltra ? downloader.fraction[.parakeetUltra] : nil
      },
      translate: { try await translator.translate($0, from: $1, to: $2) },
      discard: { await translator.discard(from: $0, to: $1) },
      status: { await translator.status(from: $0, to: $1) },
      identifiers: { await SubtitleTranslator.identifiers() },
      detect: { SubtitleDetector.detect($0) },
      preferredLanguages: { VoculaAppDelegate.systemLanguages },
      sleep: { try await Task.sleep(for: $0) }, now: { Meetings.hostNanos() },
      showPanel: { panel()?.show($0) }, hidePanel: { panel()?.hide() }, log: log)
  }
}

private final class SharedYield: Sendable {
  private let state = Mutex(SubtitleYield())

  func apply(_ signal: DictationSignal, at now: UInt64) {
    state.withLock { $0.apply(signal, at: now) }
  }

  func pipelineEnded() { state.withLock { $0.pipelineEnded() } }

  func isActive(at now: UInt64) -> Bool { state.withLock { $0.isActive(at: now) } }
}
