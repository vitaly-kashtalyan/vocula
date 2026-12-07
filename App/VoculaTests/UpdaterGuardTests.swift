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
    var user = 0
    var background = 0
    override func checkForUpdateInformation() { information += 1 }
    override func checkForUpdates() { user += 1 }
    override func checkForUpdatesInBackground() { background += 1 }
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
    #expect(counting.user == 0)
    #expect(counting.background == 0)
  }

  @Test("the refusal answers the selector Sparkle asks before a check")
  func refusalSelectorIsWired() {
    #expect(
      UpdaterController().responds(to: NSSelectorFromString("updater:mayPerformUpdateCheck:error:"))
    )
  }

  @Test("the end of a cycle reaches the controller")
  func cycleEndSelectorIsWired() {
    #expect(
      UpdaterController().responds(
        to: NSSelectorFromString("updater:didFinishUpdateCycleForUpdateCheck:error:")))
  }

  @Test("a found version reaches the controller")
  func foundUpdateSelectorIsWired() {
    #expect(UpdaterController().responds(to: NSSelectorFromString("updater:didFindValidUpdate:")))
  }

  @Test("finding nothing reaches the controller")
  func noUpdateSelectorIsWired() {
    #expect(UpdaterController().responds(to: NSSelectorFromString("updaterDidNotFindUpdate:")))
  }
}

@Suite("The menu names a found update in English")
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
