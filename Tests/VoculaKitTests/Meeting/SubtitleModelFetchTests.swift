import Testing

@testable import VoculaKit

@Suite struct SubtitleModelFetchTests {
  @Test func aReadyModelStarts() {
    var fetch = SubtitleModelFetch()
    #expect(fetch.next(modelReady: true, downloaderBusy: false) == .start)
    #expect(fetch.next(modelReady: true, downloaderBusy: true) == .start)
    #expect(fetch.state == .idle)
  }

  @Test func aBusyDownloaderIsWaitedOutNotCalled() {
    var fetch = SubtitleModelFetch()
    #expect(fetch.next(modelReady: false, downloaderBusy: true) == .wait)
    #expect(fetch.state == .idle)
    #expect(fetch.next(modelReady: false, downloaderBusy: false) == .fetch)
    #expect(fetch.fetchReturned(modelReady: false, downloaderBusy: true) == .wait)
    #expect(fetch.state == .idle)
    #expect(fetch.next(modelReady: false, downloaderBusy: true) == .wait)
    #expect(fetch.next(modelReady: false, downloaderBusy: false) == .fetch)
  }

  @Test func anIdleMissingModelIsFetchedOnce() {
    var fetch = SubtitleModelFetch()
    #expect(fetch.next(modelReady: false, downloaderBusy: false) == .fetch)
    #expect(fetch.state == .downloading(0))
    #expect(fetch.next(modelReady: false, downloaderBusy: false) == .wait)
    #expect(fetch.state == .downloading(0))
    #expect(fetch.fetchReturned(modelReady: true, downloaderBusy: false) == .start)
    #expect(fetch.state == .idle)
  }

  @Test func aFetchShowsWhatTheDownloaderReports() {
    var fetch = SubtitleModelFetch()
    _ = fetch.next(modelReady: false, downloaderBusy: false)
    fetch.progress(0.4, waitingForNetwork: false)
    #expect(fetch.state == .downloading(0.4))
    fetch.progress(0.4, waitingForNetwork: true)
    #expect(fetch.state == .waitingForNetwork)
    fetch.progress(nil, waitingForNetwork: false)
    #expect(fetch.state == .downloading(0))
    fetch.progress(0.7, waitingForNetwork: false)
    #expect(fetch.state == .downloading(0.7))
  }

  @Test func progressOutsideAFetchIsIgnored() {
    var fetch = SubtitleModelFetch()
    fetch.progress(0.4, waitingForNetwork: true)
    #expect(fetch == SubtitleModelFetch())
    _ = fetch.next(modelReady: false, downloaderBusy: false)
    _ = fetch.fetchReturned(modelReady: false, downloaderBusy: false)
    fetch.progress(0.4, waitingForNetwork: false)
    #expect(fetch.state == .failed)
  }

  @Test func aFailedFetchStaysShownUntilTheNextRun() {
    var fetch = SubtitleModelFetch()
    #expect(fetch.next(modelReady: false, downloaderBusy: false) == .fetch)
    fetch.progress(0.3, waitingForNetwork: false)
    #expect(fetch.fetchReturned(modelReady: false, downloaderBusy: false) == .showFailed)
    #expect(fetch.state == .failed)
    for busy in [false, true, false] {
      #expect(fetch.next(modelReady: false, downloaderBusy: busy) == .wait)
      #expect(fetch.state == .failed)
    }
    fetch.stop()
    #expect(fetch.state == .failed)
    var nextRun = SubtitleModelFetch()
    #expect(nextRun.state == .idle)
    #expect(nextRun.next(modelReady: false, downloaderBusy: false) == .fetch)
  }

  @Test func aModelArrivingAfterAFailureStarts() {
    var fetch = SubtitleModelFetch()
    _ = fetch.next(modelReady: false, downloaderBusy: false)
    _ = fetch.fetchReturned(modelReady: false, downloaderBusy: false)
    #expect(fetch.next(modelReady: true, downloaderBusy: false) == .start)
    #expect(fetch.state == .idle)
  }

  @Test(arguments: [false, true])
  func aStopEndsTheShownDownload(waitingForNetwork: Bool) {
    var fetch = SubtitleModelFetch()
    _ = fetch.next(modelReady: false, downloaderBusy: false)
    fetch.progress(0.5, waitingForNetwork: waitingForNetwork)
    fetch.stop()
    #expect(fetch.state == .idle)
    #expect(fetch.fetchReturned(modelReady: false, downloaderBusy: false) == .wait)
    #expect(fetch.state == .idle)
  }

  @Test func aReturnWithoutAFetchChangesNothing() {
    var fetch = SubtitleModelFetch()
    #expect(fetch.fetchReturned(modelReady: false, downloaderBusy: false) == .wait)
    #expect(fetch.fetchReturned(modelReady: true, downloaderBusy: false) == .wait)
    #expect(fetch == SubtitleModelFetch())
    #expect(fetch.next(modelReady: false, downloaderBusy: false) == .fetch)
    #expect(fetch.fetchReturned(modelReady: false, downloaderBusy: false) == .showFailed)
    let failed = fetch
    #expect(fetch.fetchReturned(modelReady: false, downloaderBusy: true) == .wait)
    #expect(fetch.fetchReturned(modelReady: false, downloaderBusy: false) == .wait)
    #expect(fetch == failed)
  }

  @Test func onlyTheSubtitlesModelShowsProgress() {
    let fractions: [ModelID: Double] = [.parakeetUltra: 0.4, .largeV3Turbo: 0.7]
    func shown(_ current: ModelID?, _ fractions: [ModelID: Double]) -> Double? {
      SubtitleModelFetch.downloadFraction(
        current: current, fractions: fractions, model: .parakeetUltra)
    }
    #expect(shown(.parakeetUltra, fractions) == 0.4)
    #expect(shown(.largeV3Turbo, fractions) == nil)
    #expect(shown(nil, fractions) == nil)
    #expect(shown(.parakeetUltra, [:]) == nil)
  }

  @Test func aModelArrivingWhileFetchingStarts() {
    var fetch = SubtitleModelFetch()
    _ = fetch.next(modelReady: false, downloaderBusy: false)
    fetch.progress(nil, waitingForNetwork: true)
    #expect(fetch.next(modelReady: true, downloaderBusy: false) == .start)
    #expect(fetch.state == .idle)
    var busy = SubtitleModelFetch()
    #expect(busy.next(modelReady: false, downloaderBusy: true) == .wait)
    #expect(busy.next(modelReady: true, downloaderBusy: false) == .start)
  }
}
