import Combine
import Foundation
import Sparkle
import VoculaKit

enum UpdateRefusal: Error {
  case probeInstead
}

@MainActor
final class UpdaterController: NSObject, ObservableObject {
  static let disableArgument = "-VoculaNoUpdates"

  @Published private(set) var canCheck = false
  @Published private(set) var automaticallyChecks = false
  @Published private(set) var availableVersion: String? = UpdaterController.pretendedUpdate
  @Published private(set) var lastSuccessfulCheck: Date?

  var diagnose: ((String, String) -> Void)?
  var startProbe: (SPUUpdater) -> Void = { $0.checkForUpdateInformation() }

  let placementProblem: InstallPlacement? =
    UpdaterController.pretendedPlacement(
      arguments: ProcessInfo.processInfo.arguments, isSecondCopy: VoculaAppDelegate.isSecondCopy)
    ?? InstallPlacement.problem(
      bundlePath: Bundle.main.bundlePath,
      volumeIsReadOnly: UpdaterController.volumeIsReadOnly(atPath: Bundle.main.bundlePath))

  nonisolated static func pretendedPlacement(arguments: [String], isSecondCopy: Bool)
    -> InstallPlacement?
  {
    guard isSecondCopy, let flag = arguments.firstIndex(of: "-VoculaPretendPlacement") else {
      return nil
    }
    let value = arguments.index(after: flag)
    return value < arguments.endIndex ? InstallPlacement(rawValue: arguments[value]) : nil
  }

  nonisolated static func volumeIsReadOnly(atPath path: String) -> Bool {
    var info = statfs()
    guard statfs(path, &info) == 0 else { return false }
    return info.f_flags & UInt32(MNT_RDONLY) != 0
  }

  private var controller: SPUStandardUpdaterController?

  private enum Keys {
    static let lastSuccessfulCheck = "updates.lastSuccessfulCheck"
  }

  private let store: UserDefaults?
  private let now: () -> Date

  init(
    store: UserDefaults? = UpdaterController.store(
      isSecondCopy: VoculaAppDelegate.isSecondCopy,
      argumentsDisableUpdates: ProcessInfo.processInfo.arguments.contains(
        UpdaterController.disableArgument)),
    now: @escaping () -> Date = Date.init
  ) {
    self.store = store
    self.now = now
    lastSuccessfulCheck = store?.object(forKey: Keys.lastSuccessfulCheck) as? Date
    super.init()
  }

  // A found update cannot be produced without a served feed, so the one state
  // no test could otherwise reach is substituted here.
  nonisolated static var pretendedUpdate: String? {
    guard VoculaAppDelegate.isSecondCopy else { return nil }
    let arguments = ProcessInfo.processInfo.arguments
    guard let flag = arguments.firstIndex(of: "-VoculaPretendUpdate") else { return nil }
    let value = arguments.index(after: flag)
    return value < arguments.endIndex ? arguments[value] : nil
  }

  nonisolated static func clearsFoundUpdate(_ choice: SPUUserUpdateChoice) -> Bool {
    choice == .skip
  }

  nonisolated static func mayStart(isSecondCopy: Bool, argumentsDisableUpdates: Bool) -> Bool {
    guard !isSecondCopy else { return false }
    return !argumentsDisableUpdates
  }

  nonisolated static func store(isSecondCopy: Bool, argumentsDisableUpdates: Bool) -> UserDefaults?
  {
    mayStart(isSecondCopy: isSecondCopy, argumentsDisableUpdates: argumentsDisableUpdates)
      ? .standard : nil
  }

  func seed(from sparkle: Date?, relaunchedByUpdate: Bool) {
    guard relaunchedByUpdate, let sparkle, lastSuccessfulCheck == nil else { return }
    record(sparkle)
  }

  private func record(_ date: Date) {
    guard let store else { return }
    lastSuccessfulCheck = date
    store.set(date, forKey: Keys.lastSuccessfulCheck)
    store.synchronize()
  }

  func setAutomaticallyChecks(_ on: Bool) {
    controller?.updater.automaticallyChecksForUpdates = on
  }

  func start(relaunchedByUpdate: Bool) {
    guard controller == nil else { return }
    let controller = SPUStandardUpdaterController(
      startingUpdater: true, updaterDelegate: self, userDriverDelegate: nil)
    self.controller = controller
    seed(from: controller.updater.lastUpdateCheckDate, relaunchedByUpdate: relaunchedByUpdate)
    controller.updater.clearFeedURLFromUserDefaults()
    controller.updater.publisher(for: \.canCheckForUpdates).assign(to: &$canCheck)
    controller.updater.publisher(for: \.automaticallyChecksForUpdates)
      .assign(to: &$automaticallyChecks)
  }

  func checkForUpdates() {
    controller?.updater.checkForUpdates()
  }
}

extension UpdaterController: SPUUpdaterDelegate {
  // SUHost prefers UserDefaults over Info.plist for SUFeedURL, so any local
  // process could redirect the feed. The delegate outranks both.
  func feedURLString(for updater: SPUUpdater) -> String? {
    Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") as? String
  }

  // Sparkle holds a scheduled check's alert until the app is active and runs no
  // other check while it waits, so the scheduled check only learns the version;
  // Install starts the check that shows it.
  func updater(_ updater: SPUUpdater, mayPerform updateCheck: SPUUpdateCheck) throws {
    if updateCheck == .updatesInBackground { throw UpdateRefusal.probeInstead }
  }

  // Closing the update window tells Sparkle nothing.
  func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
    availableVersion = item.displayVersionString
    record(now())
  }

  func updaterDidNotFindUpdate(_ updater: SPUUpdater) {
    availableVersion = nil
    record(now())
  }

  // Neither choice reaches updaterDidNotFindUpdate: both abort the cycle with a
  // nil error, which didFinishUpdateCycleFor deliberately ignores.
  func updater(
    _ updater: SPUUpdater, userDidMake choice: SPUUserUpdateChoice,
    forUpdate updateItem: SUAppcastItem, state: SPUUserUpdateState
  ) {
    guard Self.clearsFoundUpdate(choice) else { return }
    availableVersion = nil
  }

  // Sparkle relaunches with no arguments, so the request cannot travel in argv.
  func updaterWillRelaunchApplication(_ updater: SPUUpdater) {
    Relaunch.request(.permissions)
  }

  func updater(
    _ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: (any Error)?
  ) {
    let failure = error as NSError?
    if updateCheck == .updatesInBackground, let failure, Self.isRefusal(failure) {
      startProbe(updater)
      return
    }
    guard let failure, !Self.isRoutine(failure) else { return }
    var detail = ["outcome=failed", "domain=\(failure.domain)", "code=\(failure.code)"]
    if let status = Self.handshakeStatus(of: failure) {
      detail.append("tls=\(status)")
    }
    diagnose?("update.failed", detail.joined(separator: " "))
  }

  // Sparkle reports "there was no update" as an ERROR on this delegate method,
  // and does not log it itself. Recording it would put a line in the diagnostic
  // file on every routine check that found nothing.
  private static func isRoutine(_ failure: NSError) -> Bool {
    if isRefusal(failure) { return true }
    guard failure.domain == SUSparkleErrorDomain else { return false }
    return [
      SUError.noUpdateError,
      SUError.installationCanceledError,
      SUError.installationAuthorizeLaterError,
    ].map { Int($0.rawValue) }.contains(failure.code)
  }

  private static func isRefusal(_ failure: NSError) -> Bool {
    let refusal = UpdateRefusal.probeInstead as NSError
    return failure.domain == refusal.domain && failure.code == refusal.code
  }

  // CFNetwork keeps the handshake's own OSStatus only here; every value of it
  // collapses into the same `localizedDescription`. Sparkle wraps the transport
  // error, so the key can be one level down.
  private static func handshakeStatus(of failure: NSError) -> Int? {
    let candidates = [failure, failure.userInfo[NSUnderlyingErrorKey] as? NSError].compactMap { $0 }
    for candidate in candidates {
      if let status = candidate.userInfo["_kCFStreamErrorCodeKey"] as? Int, status != 0 {
        return status
      }
    }
    return nil
  }

}
