import Combine
import Foundation
import Sparkle
import Testing

@testable import Vocula

@Suite("The updater refuses every copy that is not the installed one")
struct UpdaterGuardTests {
  @Test("a second copy never starts the updater")
  func secondCopy() {
    #expect(UpdaterController.mayStart(isSecondCopy: true, argumentsDisableUpdates: false) == false)
  }

  @Test("the explicit argument never starts the updater")
  func argument() {
    #expect(UpdaterController.mayStart(isSecondCopy: false, argumentsDisableUpdates: true) == false)
  }

  @Test("the installed, unflagged copy is the only one that starts it")
  func installed() {
    #expect(UpdaterController.mayStart(isSecondCopy: false, argumentsDisableUpdates: false) == true)
  }

}

@Suite("A found update survives a postponement and not a refusal")
struct FoundUpdateChoiceTests {
  @Test("skipping the version takes the row away")
  func skipClears() {
    #expect(UpdaterController.clearsFoundUpdate(.skip))
  }

  @Test("dismissing the window is a postponement and keeps it")
  func dismissKeeps() {
    #expect(UpdaterController.clearsFoundUpdate(.dismiss) == false)
  }

  @Test("choosing to install keeps it until the new version is running")
  func installKeeps() {
    #expect(UpdaterController.clearsFoundUpdate(.install) == false)
  }
}

@MainActor
@Suite("A scheduled check never opens a window: a probe replaces it")
struct UpdateCycleTests {
  private final class Spy {
    var probes = 0
    var lines: [String] = []
  }

  private final class CountingUpdater: SPUUpdater {
    var information = 0
    override func checkForUpdateInformation() { information += 1 }
  }

  private let updater = SPUUpdater(
    hostBundle: .main, applicationBundle: .main,
    userDriver: SPUStandardUserDriver(hostBundle: .main, delegate: nil), delegate: nil)
  private let offline = NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet)
  private let noUpdate = NSError(
    domain: SUSparkleErrorDomain, code: Int(SUError.noUpdateError.rawValue))

  private func wired() -> (UpdaterController, Spy) {
    let controller = UpdaterController()
    let spy = Spy()
    controller.startProbe = { _ in spy.probes += 1 }
    controller.diagnose = { kind, _ in spy.lines.append(kind) }
    return (controller, spy)
  }

  @Test("a scheduled check is refused before the feed is read")
  func scheduledCheckIsRefused() {
    let (controller, _) = wired()
    #expect(throws: UpdateRefusal.probeInstead) {
      try controller.updater(updater, mayPerform: .updatesInBackground)
    }
  }

  @Test("a check the user asked for goes ahead")
  func userCheckIsAllowed() {
    let (controller, _) = wired()
    #expect(throws: Never.self) { try controller.updater(updater, mayPerform: .updates) }
  }

  @Test("the probe itself goes ahead")
  func probeIsAllowed() {
    let (controller, _) = wired()
    #expect(throws: Never.self) { try controller.updater(updater, mayPerform: .updateInformation) }
  }

  @Test("the refusal starts exactly one probe and logs nothing")
  func refusalStartsOneProbe() {
    let (controller, spy) = wired()
    controller.updater(
      updater, didFinishUpdateCycleFor: .updatesInBackground, error: UpdateRefusal.probeInstead)
    #expect(spy.probes == 1)
    #expect(spy.lines.isEmpty)
  }

  @Test("the refusal is recognised by its domain and code, not by its Swift type")
  func refusalAsPlainErrorProbes() {
    let (controller, spy) = wired()
    let refusal = UpdateRefusal.probeInstead as NSError
    controller.updater(
      updater, didFinishUpdateCycleFor: .updatesInBackground,
      error: NSError(domain: refusal.domain, code: refusal.code))
    #expect(spy.probes == 1)
    #expect(refusal.code == 0)
  }

  @Test("a scheduled check that failed for another reason is logged and not probed")
  func otherBackgroundErrorDoesNotProbe() {
    let (controller, spy) = wired()
    controller.updater(updater, didFinishUpdateCycleFor: .updatesInBackground, error: offline)
    #expect(spy.probes == 0)
    #expect(spy.lines == ["update.failed"])
  }

  @Test("a finished probe starts no other")
  func finishedProbeDoesNotProbe() {
    let (controller, spy) = wired()
    controller.updater(updater, didFinishUpdateCycleFor: .updateInformation, error: nil)
    #expect(spy.probes == 0)
  }

  @Test("a refusal reported for a probe starts no loop and logs nothing")
  func refusalAfterProbeDoesNotLoop() {
    let (controller, spy) = wired()
    controller.updater(
      updater, didFinishUpdateCycleFor: .updateInformation, error: UpdateRefusal.probeInstead)
    #expect(spy.probes == 0)
    #expect(spy.lines.isEmpty)
  }

  @Test("finding nothing is routine and logs nothing")
  func noUpdateIsRoutine() {
    let (controller, spy) = wired()
    controller.updater(updater, didFinishUpdateCycleFor: .updates, error: noUpdate)
    #expect(spy.lines.isEmpty)
  }

  @Test("a probe that failed is logged")
  func probeFailureIsLogged() {
    let (controller, spy) = wired()
    controller.updater(updater, didFinishUpdateCycleFor: .updateInformation, error: offline)
    #expect(spy.lines == ["update.failed"])
    #expect(spy.probes == 0)
  }

  @Test("the probe is Sparkle's window-less check, not one that shows a window or is refused again")
  func defaultProbeIsTheWindowlessCheck() {
    let controller = UpdaterController()
    let counting = CountingUpdater(
      hostBundle: .main, applicationBundle: .main,
      userDriver: SPUStandardUserDriver(hostBundle: .main, delegate: nil), delegate: nil)
    controller.updater(
      counting, didFinishUpdateCycleFor: .updatesInBackground, error: UpdateRefusal.probeInstead)
    #expect(counting.information == 1)
  }

  @Test(
    "every Sparkle hook this flow rests on reaches the controller",
    arguments: [
      "updater:mayPerformUpdateCheck:error:",
      "updater:didFinishUpdateCycleForUpdateCheck:error:",
      "updater:didFindValidUpdate:",
      "updaterDidNotFindUpdate:",
      "updater:userDidMakeChoice:forUpdate:state:",
    ])
  func sparkleHookIsWired(selector: String) {
    #expect(UpdaterController().responds(to: NSSelectorFromString(selector)))
  }
}

@Suite("The menu names a found update's version in every language")
struct InstallUpdateCopyTests {
  @Test("the item reads 'Install Update' and the version, with an ellipsis")
  func englishItem() {
    var item = MenuCopy.installUpdate("9.9.9")
    item.locale = Locale(identifier: "en")
    #expect(String(localized: item) == "Install Update 9.9.9…")
  }

  @Test(
    "a translated item keeps the version and is not the English",
    arguments: ["de", "es", "fr", "it", "pl", "pt-BR", "ru", "uk"])
  func translatedItemKeepsTheVersion(locale code: String) {
    var item = MenuCopy.installUpdate("9.9.9")
    item.locale = Locale(identifier: code)
    let translated = String(localized: item)
    #expect(translated.contains("9.9.9"))
    #expect(translated != "Install Update 9.9.9…")
  }
}

@MainActor
@Suite("Last checked records only a check that read the feed", .serialized)
struct LastSuccessfulCheckTests {
  final class CountingDefaults: UserDefaults, @unchecked Sendable {
    var synchronizations = 0
    override func synchronize() -> Bool {
      synchronizations += 1
      return super.synchronize()
    }
  }

  enum Ending: CaseIterable, Sendable {
    case refusedSchedule, cancelledCheck, offlineProbe, unparsableFeed, diskImage, translocated

    var check: SPUUpdateCheck {
      switch self {
      case .refusedSchedule: return .updatesInBackground
      case .cancelledCheck, .diskImage, .translocated: return .updates
      case .offlineProbe, .unparsableFeed: return .updateInformation
      }
    }

    var error: NSError? {
      let sparkle = { (code: SUError) in
        NSError(domain: SUSparkleErrorDomain, code: Int(code.rawValue))
      }
      switch self {
      case .refusedSchedule: return UpdateRefusal.probeInstead as NSError
      case .cancelledCheck: return nil
      case .offlineProbe:
        return NSError(
          domain: SUSparkleErrorDomain, code: Int(SUError.downloadError.rawValue),
          userInfo: [
            NSUnderlyingErrorKey: NSError(
              domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet)
          ])
      case .unparsableFeed: return sparkle(.appcastParseError)
      case .diskImage: return sparkle(.runningFromDiskImageError)
      case .translocated: return sparkle(.runningTranslocated)
      }
    }
  }

  private let key = "updates.lastSuccessfulCheck"
  private let clock = Date(timeIntervalSince1970: 1_800_000_000)
  private let earlier = Date(timeIntervalSince1970: 1_700_000_000)
  private let updater = SPUUpdater(
    hostBundle: .main, applicationBundle: .main,
    userDriver: SPUStandardUserDriver(hostBundle: .main, delegate: nil), delegate: nil)

  private func withStore(_ body: (CountingDefaults) -> Void) {
    let name = "test.updater.lastcheck"
    let store = CountingDefaults(suiteName: name)!
    store.removePersistentDomain(forName: name)
    defer { store.removePersistentDomain(forName: name) }
    body(store)
  }

  @Test("the record exists only where the updater may start")
  func storeExistsOnlyWhereTheUpdaterMayStart() {
    #expect(UpdaterController.store(isSecondCopy: true, argumentsDisableUpdates: false) == nil)
    #expect(UpdaterController.store(isSecondCopy: false, argumentsDisableUpdates: true) == nil)
    #expect(
      UpdaterController.store(isSecondCopy: false, argumentsDisableUpdates: false)
        === UserDefaults.standard)
  }

  @Test("a check that found nothing records the clock's time")
  func findingNothingRecordsTheClock() {
    withStore { store in
      store.set(earlier, forKey: key)
      let controller = UpdaterController(store: store, now: { clock })
      var shown: [Date?] = []
      let watch = controller.$lastSuccessfulCheck.sink { shown.append($0) }
      controller.updaterDidNotFindUpdate(updater)
      watch.cancel()
      #expect(shown == [earlier, clock])
      #expect(store.object(forKey: key) as? Date == clock)
      #expect(!controller.responds(to: NSSelectorFromString("updaterDidNotFindUpdate:error:")))
    }
  }

  @Test("without a store, a success is not remembered at all")
  func noStoreRecordsNothing() {
    let controller = UpdaterController(store: nil, now: { clock })
    controller.updaterDidNotFindUpdate(updater)
    #expect(controller.lastSuccessfulCheck == nil)
  }

  @Test("a check that found an update records the clock's time")
  func findingAnUpdateRecordsTheClock() {
    withStore { store in
      store.set(earlier, forKey: key)
      let controller = UpdaterController(store: store, now: { clock })
      controller.updater(updater, didFindValidUpdate: SUAppcastItem.empty())
      #expect(controller.lastSuccessfulCheck == clock)
      #expect(store.object(forKey: key) as? Date == clock)
    }
  }

  @Test("the end of a cycle records nothing, whatever its error", arguments: Ending.allCases)
  func aCycleEndRecordsNothing(ending: Ending) {
    withStore { store in
      store.set(earlier, forKey: key)
      let controller = UpdaterController(store: store, now: { clock })
      controller.startProbe = { _ in }
      controller.updater(updater, didFinishUpdateCycleFor: ending.check, error: ending.error)
      #expect(controller.lastSuccessfulCheck == earlier)
      #expect(store.object(forKey: key) as? Date == earlier)
    }
  }

  @Test("a success is flushed before the app can quit")
  func aSuccessIsFlushed() {
    withStore { store in
      let controller = UpdaterController(store: store, now: { clock })
      let before = store.synchronizations
      controller.updaterDidNotFindUpdate(updater)
      #expect(store.synchronizations == before + 1)
    }
  }

  @Test("a stored value that is not a date reads as no record")
  func aValueOfAnotherTypeReadsAsNoRecord() {
    withStore { store in
      store.set("yesterday", forKey: key)
      #expect(UpdaterController(store: store).lastSuccessfulCheck == nil)
    }
  }

  @Test("a fresh controller reads the record back")
  func aFreshControllerReadsTheRecordBack() {
    withStore { store in
      UpdaterController(store: store, now: { clock }).updaterDidNotFindUpdate(updater)
      #expect(UpdaterController(store: store).lastSuccessfulCheck == clock)
    }
  }

  @Test("a relaunch after an update adopts Sparkle's date")
  func aRelaunchAfterAnUpdateAdoptsSparklesDate() {
    withStore { store in
      let controller = UpdaterController(store: store, now: { clock })
      let before = store.synchronizations
      controller.seed(from: earlier, relaunchedByUpdate: true)
      #expect(controller.lastSuccessfulCheck == earlier)
      #expect(store.object(forKey: key) as? Date == earlier)
      #expect(store.synchronizations == before + 1)
    }
  }

  @Test("an ordinary launch adopts nothing")
  func anOrdinaryLaunchAdoptsNothing() {
    withStore { store in
      let controller = UpdaterController(store: store, now: { clock })
      controller.seed(from: earlier, relaunchedByUpdate: false)
      #expect(controller.lastSuccessfulCheck == nil)
      #expect(store.object(forKey: key) == nil)
    }
  }

  @Test("a record is never replaced by Sparkle's date")
  func aRecordIsNeverReplacedBySparklesDate() {
    withStore { store in
      let kept = Date(timeIntervalSince1970: 1_750_000_000)
      store.set(kept, forKey: key)
      let controller = UpdaterController(store: store, now: { clock })
      controller.seed(from: earlier, relaunchedByUpdate: true)
      #expect(controller.lastSuccessfulCheck == kept)
      #expect(store.object(forKey: key) as? Date == kept)
    }
  }

  @Test("no Sparkle date adopts nothing")
  func noSparkleDateAdoptsNothing() {
    withStore { store in
      let controller = UpdaterController(store: store, now: { clock })
      controller.seed(from: nil, relaunchedByUpdate: true)
      #expect(controller.lastSuccessfulCheck == nil)
      #expect(store.object(forKey: key) == nil)
    }
  }
}
