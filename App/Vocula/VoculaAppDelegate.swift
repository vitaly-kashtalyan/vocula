import AppKit
import VoculaKit

@MainActor
final class VoculaAppDelegate: NSObject, NSApplicationDelegate {
  let menu = MenuBarController()
  let updater = UpdaterController()
  let downloader: ModelDownloader
  private(set) var subtitleServices: SubtitleServices?
  private lazy var subtitlesPanel = SubtitlesPanel(isSecondCopy: Self.isSecondCopy)
  lazy var coordinator = AppCoordinator(menu: menu)
  let settingsNavigation = SettingsNavigationModel()
  private var _historyModel: HistoryWindowModel?
  var historyModel: HistoryWindowModel {
    if let model = _historyModel { return model }
    let model = HistoryWindowModel(store: coordinator.historyStore)
    _historyModel = model
    return model
  }
  private let wasFirstLaunch = !AppSettings().hasCompletedOnboarding
  let onboarding = OnboardingModelObservable()

  var presentOnboarding: (() -> Void)? {
    didSet { Task { presentOnboardingIfNeeded() } }
  }
  private var launchDidFinish = false
  private var modelFetches = 0
  private var didDecideOnboarding = false
  private var relaunchedByUpdate = false

  override init() {
    let store = ModelStore.app()
    let settings = AppSettings()
    downloader = ModelDownloader(
      store: store,
      requiredModels: { [settings.transcriptionModel, .speechDetector] },
      isWanted: { RefinementSwitch.isWanted($0, intent: settings.refineEnabled) })
    super.init()
  }

  nonisolated static let isHostingTests = NSClassFromString("XCTestCase") != nil

  nonisolated static let isUITesting = ProcessInfo.processInfo.arguments.contains("-VoculaUITest")

  nonisolated static let isCapturingScreenshots =
    ProcessInfo.processInfo.arguments.contains("-VoculaScreenshot")

  // Tests and the screenshot tool run a SECOND copy of this app, out of
  // DerivedData and under the same bundle identifier. Asking TCC for Input
  // Monitoring or opening the microphone from there rewrites which binary macOS
  // records as holding the grant, so the copy in /Applications silently loses
  // its record key — with no error and no clue when it broke. Guarded at the
  // two places that reach the system, not at each caller, because a caller can
  // always be added.
  nonisolated static let isSecondCopy =
    isHostingTests || isUITesting || isCapturingScreenshots

  static let bindingDefaults: UserDefaults =
    isUITesting
    ? UserDefaults(suiteName: "app.vocula.mac.uitest")!
    : .standard

  static let menuBarIconVisibleKey = "menuBarIconVisible"

  private static var anotherCopyIsRunning: Bool {
    guard !isHostingTests, !isUITesting,
      let id = Bundle.main.bundleIdentifier
    else { return false }
    // A quitting process is still listed. Sparkle relaunches the moment it has
    // asked the old copy to quit, so without !isTerminated the new copy defers
    // to a corpse and exits, leaving none running.
    return NSRunningApplication.runningApplications(withBundleIdentifier: id)
      .contains {
        $0.processIdentifier != ProcessInfo.processInfo.processIdentifier && !$0.isTerminated
      }
  }

  func applicationDidFinishLaunching(_ notification: Notification) {
    NSApp.setActivationPolicy(.regular)
    guard !Self.isHostingTests else { return }
    AppSettings().appearance.apply()
    if Self.anotherCopyIsRunning {
      NSRunningApplication.runningApplications(
        withBundleIdentifier: Bundle.main.bundleIdentifier ?? ""
      )
      .first { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }?
      .activate()
      _exit(0)
    }
    downloader.diagnose = { [weak self] kind, detail in
      self?.coordinator.log(kind, detail)
    }
    updater.diagnose = { [weak self] kind, detail in
      self?.coordinator.log(kind, detail)
    }
    coordinator.modelsChangedOnDisk = { [weak self] in
      Task { await self?.downloader.refreshStatuses() }
    }
    coordinator.fetchMissingModels = { [weak self] in self?.fetchMissingModels() }
    installSubtitles(into: coordinator.subtitles)
    Task {
      if Self.isUITesting {
        coordinator.startMonitorOnly()
      } else {
        if !Self.isSecondCopy {
          AppSettings().chooseTranscriptionModelIfUnset(systemLanguages: Self.systemLanguages)
        }
        await coordinator.start()
        fetchMissingModels()
      }
      launchDidFinish = true
      _ = LaunchInterfaceLanguage.code
      presentOnboardingIfNeeded()
      reopenSettingsIfAsked()
      openSettingsIfTheMenuBarIconIsHidden()
      startUpdaterIfAllowed()
      coordinator.callWatch.start()
      coordinator.subtitles.launched()
    }
  }

  static var systemLanguages: [String] {
    UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)?[
      InterfaceLanguages.defaultsKey]
      as? [String] ?? []
  }

  func installSubtitles(
    into subtitles: LiveSubtitles, isSecondCopy: Bool = VoculaAppDelegate.isSecondCopy
  ) {
    guard !isSecondCopy else {
      if Self.isUITesting, ProcessInfo.processInfo.arguments.contains("-VoculaSubtitlesFixture") {
        subtitles.install(.fixture { [weak self] in self?.subtitlesPanel })
      }
      return
    }
    let store = ModelStore.app(
      manifest: [.parakeetUltra, .liveDiarizer].map(ModelManifest.descriptor(for:)))
    let services = SubtitleServices { [weak self, weak subtitles] model in
      let downloader = ModelDownloader(
        store: store, requiredModels: { [model] },
        isWanted: { _ in subtitles?.wants(model) == true })
      downloader.diagnose = { [weak self] in self?.coordinator.log($0, $1) }
      return downloader
    }
    subtitleServices = services
    subtitles.install(
      .live(
        services: services, store: store,
        dictationMayFetch: { [weak self] in self?.dictationFetchesParakeet == true },
        dictationWarmUp: { [weak self] in await self?.coordinator.engineWarmUp?.value },
        panel: { [weak self] in self?.subtitlesPanel },
        log: { [weak self] in self?.coordinator.diagnosticLog }))
  }

  private var dictationFetchesParakeet: Bool {
    modelFetches > 0 && AppSettings().transcriptionModel == .parakeetUltra
  }

  private func fetchMissingModels() {
    modelFetches += 1
    Task {
      defer { modelFetches -= 1 }
      guard await downloader.downloadAutomatically() else { return }
      await coordinator.modelsDidBecomeReady()
    }
  }

  private func startUpdaterIfAllowed() {
    guard
      UpdaterController.mayStart(
        isSecondCopy: Self.isSecondCopy,
        argumentsDisableUpdates: ProcessInfo.processInfo.arguments
          .contains(UpdaterController.disableArgument))
    else { return }
    updater.start(relaunchedByUpdate: relaunchedByUpdate)
  }

  private func presentOnboardingIfNeeded() {
    guard launchDidFinish, !didDecideOnboarding, let present = presentOnboarding
    else { return }
    didDecideOnboarding = true
    onboarding.refresh()
    guard wasFirstLaunch || !OnboardingModel.isComplete(onboarding.rows) else { return }
    present()
  }

  private func reopenSettingsIfAsked() {
    guard !Self.isUITesting, let open = openSettings else { return }
    let afterAnUpdate =
      Self.isSecondCopy
      ? nil
      : Relaunch.sectionAfterAVersionChange(
        current: Bundle.main.build, upgradedFromAnUntrackedBuild: !wasFirstLaunch)
    let requested = Relaunch.takeRequestedSection(.standard)
    relaunchedByUpdate = requested == .permissions
    guard let section = requested ?? afterAnUpdate else { return }
    open(section)
  }

  var openSettings: ((SettingsSection) -> Void)?

  static func hasVisibleWindow(_ windows: [NSWindow]) -> Bool {
    windows.contains { $0.isVisible && !($0 is NSPanel) }
  }

  private func openSettingsIfTheMenuBarIconIsHidden() {
    guard !Self.isUITesting,
      UserDefaults.standard.object(forKey: Self.menuBarIconVisibleKey) != nil,
      !UserDefaults.standard.bool(forKey: Self.menuBarIconVisibleKey),
      !Self.hasVisibleWindow(NSApp.windows)
    else { return }
    presentOnboarding?()
  }

  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    guard !Self.isHostingTests else { return .terminateNow }
    Task { @MainActor in
      async let subtitlesStopped: Void = self.coordinator.subtitles.stopForTermination()
      await self.coordinator.meetings.stopForTermination()
      await self.coordinator.finishInFlightWork()
      await subtitlesStopped
      sender.reply(toApplicationShouldTerminate: true)
    }
    return .terminateLater
  }

  func applicationShouldHandleReopen(
    _ sender: NSApplication,
    hasVisibleWindows: Bool
  ) -> Bool {
    if !hasVisibleWindows { openMainWindow?() }
    return true
  }

  var openMainWindow: (() -> Void)?

  func applicationWillTerminate(_ notification: Notification) {
    coordinator.shutdown()
    downloader.shutdown()
    // _exit: a normal exit runs ggml's static destructors, which abort.
    _exit(0)
  }
}
