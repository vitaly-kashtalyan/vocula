import Testing

@testable import VoculaKit

@Suite struct SubtitleModelFetchTests {
  @Test func aReadyModelStarts() {
    var fetch = SubtitleModelFetch()
    #expect(fetch.next(modelReady: true, downloaderBusy: false, networkAllowed: false) == .start)
    #expect(fetch.next(modelReady: true, downloaderBusy: true, networkAllowed: true) == .start)
    #expect(!fetch.waitingForNetwork)
  }

  @Test func aBusyDownloaderIsWaitedOutNotCalled() {
    var fetch = SubtitleModelFetch()
    #expect(fetch.next(modelReady: false, downloaderBusy: true, networkAllowed: true) == .wait)
    #expect(fetch.next(modelReady: false, downloaderBusy: true, networkAllowed: false) == .wait)
    #expect(!fetch.waitingForNetwork)
    #expect(fetch.next(modelReady: false, downloaderBusy: false, networkAllowed: true) == .fetch)
    #expect(fetch.fetchReturned(modelReady: false, downloaderBusy: true) == .wait)
    #expect(fetch.next(modelReady: false, downloaderBusy: true, networkAllowed: true) == .wait)
    #expect(fetch.next(modelReady: false, downloaderBusy: false, networkAllowed: true) == .fetch)
  }

  @Test func anIdleMissingModelIsFetchedOnce() {
    var fetch = SubtitleModelFetch()
    #expect(fetch.next(modelReady: false, downloaderBusy: false, networkAllowed: true) == .fetch)
    #expect(fetch.next(modelReady: false, downloaderBusy: false, networkAllowed: true) == .wait)
    #expect(fetch.fetchReturned(modelReady: true, downloaderBusy: false) == .start)
  }

  @Test func anExpensiveNetworkWaitsAndSaysSo() {
    var fetch = SubtitleModelFetch()
    #expect(fetch.next(modelReady: false, downloaderBusy: false, networkAllowed: false) == .wait)
    #expect(fetch.waitingForNetwork)
    #expect(fetch.next(modelReady: false, downloaderBusy: false, networkAllowed: true) == .fetch)
    #expect(!fetch.waitingForNetwork)
  }

  @Test func aFailedFetchShowsFailedAndDoesNotRetryThisRun() {
    var fetch = SubtitleModelFetch()
    #expect(fetch.next(modelReady: false, downloaderBusy: false, networkAllowed: true) == .fetch)
    #expect(fetch.fetchReturned(modelReady: false, downloaderBusy: false) == .showFailed)
    #expect(fetch.next(modelReady: false, downloaderBusy: false, networkAllowed: true) == .wait)
    #expect(fetch.next(modelReady: false, downloaderBusy: false, networkAllowed: false) == .wait)
    #expect(!fetch.waitingForNetwork)
    #expect(fetch.next(modelReady: true, downloaderBusy: false, networkAllowed: true) == .start)
    var nextRun = SubtitleModelFetch()
    #expect(nextRun.next(modelReady: false, downloaderBusy: false, networkAllowed: true) == .fetch)
  }

  @Test func aReturnWithoutAFetchChangesNothing() {
    var fetch = SubtitleModelFetch()
    #expect(fetch.fetchReturned(modelReady: false, downloaderBusy: false) == .wait)
    #expect(fetch.fetchReturned(modelReady: true, downloaderBusy: false) == .wait)
    #expect(fetch == SubtitleModelFetch())
    #expect(fetch.next(modelReady: false, downloaderBusy: false, networkAllowed: true) == .fetch)
    #expect(fetch.fetchReturned(modelReady: false, downloaderBusy: false) == .showFailed)
    let failed = fetch
    #expect(fetch.fetchReturned(modelReady: false, downloaderBusy: true) == .wait)
    #expect(fetch.fetchReturned(modelReady: false, downloaderBusy: false) == .wait)
    #expect(fetch == failed)
  }

  @Test func onlyAKnownUnmeteredNetworkAllowsTheFetch() {
    #expect(SubtitleModelFetch.networkAllowed(isExpensive: false, isConstrained: false))
    #expect(!SubtitleModelFetch.networkAllowed(isExpensive: true, isConstrained: false))
    #expect(!SubtitleModelFetch.networkAllowed(isExpensive: false, isConstrained: true))
    #expect(!SubtitleModelFetch.networkAllowed(isExpensive: nil, isConstrained: nil))
    #expect(!SubtitleModelFetch.networkAllowed(isExpensive: nil, isConstrained: false))
    #expect(!SubtitleModelFetch.networkAllowed(isExpensive: false, isConstrained: nil))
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

  @Test func aModelArrivingWhileWaitingStarts() {
    var fetch = SubtitleModelFetch()
    #expect(fetch.next(modelReady: false, downloaderBusy: false, networkAllowed: false) == .wait)
    #expect(fetch.next(modelReady: true, downloaderBusy: false, networkAllowed: false) == .start)
    #expect(!fetch.waitingForNetwork)
    var busy = SubtitleModelFetch()
    #expect(busy.next(modelReady: false, downloaderBusy: true, networkAllowed: true) == .wait)
    #expect(busy.next(modelReady: true, downloaderBusy: false, networkAllowed: true) == .start)
  }
}
