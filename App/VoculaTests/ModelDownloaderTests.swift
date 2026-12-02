import CryptoKit
import Foundation
import Synchronization
import Testing

@testable import Vocula
@testable import VoculaKit

private final class StubProtocol: URLProtocol {
  nonisolated(unsafe) static var status = 200
  nonisolated(unsafe) static var body = Data()
  nonisolated(unsafe) static var delay: TimeInterval = 0
  nonisolated(unsafe) static var failure: NSError?
  nonisolated(unsafe) static var hangs = false
  private static let requested = Mutex<[URL]>([])

  static func requests(for url: URL) -> Int {
    requested.withLock { $0.count(where: { $0 == url }) }
  }

  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

  override func startLoading() {
    if let url = request.url { Self.requested.withLock { $0.append(url) } }
    if Self.delay > 0 { Thread.sleep(forTimeInterval: Self.delay) }
    if let failure = Self.failure {
      client?.urlProtocol(self, didFailWithError: failure)
      return
    }
    let response = HTTPURLResponse(
      url: request.url!, statusCode: Self.status, httpVersion: "HTTP/1.1",
      headerFields: ["Content-Length": "\(Self.body.count)"])!
    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    // A transfer that never finishes: the only way a cancellation can be the
    // thing that ends the task rather than racing its completion.
    if Self.hangs { return }
    if !Self.body.isEmpty { client?.urlProtocol(self, didLoad: Self.body) }
    client?.urlProtocolDidFinishLoading(self)
  }

  override func stopLoading() {}
}

private func digest(_ data: Data) -> String {
  SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
}

private let payload = Data((0..<64_000).map { UInt8($0 % 251) })

private func fields(_ detail: String) -> Set<String> {
  Set(detail.split(separator: " ").map(String.init))
}

private func descriptor(
  id: ModelID = .largeV3Turbo, sha256: String, byteSize: Int64,
  remoteURL: URL = URL(string: "https://test.invalid/model.bin")!
) -> ModelDescriptor {
  ModelDescriptor(
    id: id, family: .whisper, fileName: "test-model.bin",
    remoteURL: remoteURL,
    sha256: sha256, byteSize: byteSize,
    version: "test", licence: "test", displayName: "Test model", unpacked: nil, contents: [])
}

private func uniqueURL() -> URL {
  URL(string: "https://test.invalid/\(UUID().uuidString).bin")!
}

private func archiveFixture(remoteURL: URL = uniqueURL()) throws -> (Data, ModelDescriptor) {
  let name = "test-archive"
  let directory = FileManager.default.temporaryDirectory
    .appendingPathComponent(UUID().uuidString, isDirectory: true)
  let folder = directory.appendingPathComponent(name, isDirectory: true)
  try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: directory) }
  try Data("x".utf8).write(to: folder.appendingPathComponent("a.txt"))
  let zip = directory.appendingPathComponent("\(name).zip")
  let ditto = Process()
  ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
  ditto.arguments = ["-c", "-k", "--keepParent", folder.path, zip.path]
  try ditto.run()
  ditto.waitUntilExit()
  let data = try Data(contentsOf: zip)
  let model = ModelDescriptor(
    id: .largeV3Turbo, family: .whisper, fileName: "\(name).zip",
    remoteURL: remoteURL, sha256: digest(data), byteSize: Int64(data.count),
    version: "test", licence: "test", displayName: "Test archive",
    unpacked: name, contents: ["a.txt"])
  return (data, model)
}

private struct FullDisk: ModelFileSystem {
  private let real = SystemModelFileSystem()

  func fileExists(at url: URL) -> Bool { real.fileExists(at: url) }
  func size(of url: URL) -> Int64? { real.size(of: url) }
  func availableCapacity(at url: URL) -> Int64? { 0 }
  func sha256(of url: URL) throws -> String { try real.sha256(of: url) }
}

@MainActor
private final class WantedAfter {
  private let allowed: Int
  private(set) var calls = 0

  init(_ allowed: Int) { self.allowed = allowed }

  func ask(_: ModelID) -> Bool {
    defer { calls += 1 }
    return calls < allowed
  }
}

@MainActor
@Suite("Model downloader", .serialized)
struct ModelDownloaderTests {
  private let claims = ModelClaims()

  private func makeDownloader(
    pinned: ModelDescriptor, isWanted: @escaping (ModelID) -> Bool = { _ in true }
  ) -> (ModelDownloader, ModelStore, URL) {
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
    try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let store = ModelStore(
      directory: directory, fileSystem: SystemModelFileSystem(),
      manifest: [pinned])
    return (makeDownloader(for: store, isWanted: isWanted), store, directory)
  }

  private func makeDownloader(
    for store: ModelStore, isWanted: @escaping (ModelID) -> Bool = { _ in true }
  ) -> ModelDownloader {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [StubProtocol.self]
    return ModelDownloader(
      store: store, requiredModels: { [.largeV3Turbo] },
      configuration: configuration, isWanted: isWanted, isSecondCopy: false, claims: claims)
  }

  @Test("a download that matches its pin lands in the models directory, ready")
  func successfulDownloadInstalls() async throws {
    StubProtocol.status = 200
    StubProtocol.body = payload
    let (downloader, store, directory) = makeDownloader(
      pinned: descriptor(sha256: digest(payload), byteSize: Int64(payload.count)))
    defer { try? FileManager.default.removeItem(at: directory) }

    try await downloader.download(.largeV3Turbo)

    let destination = store.url(for: .largeV3Turbo)
    #expect(FileManager.default.fileExists(atPath: destination.path))
    #expect(try Data(contentsOf: destination) == payload)
    #expect(store.status(of: .largeV3Turbo) == .ready)
    #expect(downloader.fraction[.largeV3Turbo] == 1)
  }

  @Test("the installed file is owner-only")
  func installedFileIsOwnerOnly() async throws {
    StubProtocol.status = 200
    StubProtocol.body = payload
    let (downloader, store, directory) = makeDownloader(
      pinned: descriptor(sha256: digest(payload), byteSize: Int64(payload.count)))
    defer { try? FileManager.default.removeItem(at: directory) }

    try await downloader.download(.largeV3Turbo)

    let attributes = try FileManager.default
      .attributesOfItem(atPath: store.url(for: .largeV3Turbo).path)
    #expect(attributes[.posixPermissions] as? NSNumber == 0o600)
  }

  @Test("a TLS refusal reaches the diagnostic log with its own status code")
  func tlsFailureIsDiagnosed() async throws {
    StubProtocol.status = 200
    StubProtocol.body = Data()
    StubProtocol.failure = NSError(
      domain: NSURLErrorDomain, code: NSURLErrorSecureConnectionFailed,
      userInfo: ["_kCFStreamErrorCodeKey": -9836])
    defer { StubProtocol.failure = nil }
    let (downloader, _, directory) = makeDownloader(
      pinned: descriptor(sha256: digest(payload), byteSize: Int64(payload.count)))
    defer { try? FileManager.default.removeItem(at: directory) }
    var lines: [(String, String)] = []
    downloader.diagnose = { lines.append(($0, $1)) }

    await #expect(throws: ModelDownloadError.self) {
      try await downloader.download(.largeV3Turbo)
    }

    #expect(lines.count == 1)
    let (kind, detail) = try #require(lines.first)
    #expect(kind == "model.download")
    #expect(
      fields(detail) == [
        "outcome=failed", "model=largeV3Turbo", "pct=0",
        "domain=\(NSURLErrorDomain)", "code=-1200", "tls=-9836",
      ])
    #expect(
      DiagnosticLog.redact(detail) == detail,
      "a field the allow-list does not know reaches the file as <dropped>")
  }

  @Test("an HTTP status is diagnosed as itself, with no TLS status invented")
  func httpFailureIsDiagnosed() async throws {
    StubProtocol.status = 404
    StubProtocol.body = Data("<html>not found</html>".utf8)
    let (downloader, _, directory) = makeDownloader(
      pinned: descriptor(sha256: digest(payload), byteSize: Int64(payload.count)))
    defer { try? FileManager.default.removeItem(at: directory) }
    var lines: [(String, String)] = []
    downloader.diagnose = { lines.append(($0, $1)) }

    await #expect(throws: ModelDownloadError.self) {
      try await downloader.download(.largeV3Turbo)
    }

    let detail = try #require(lines.first?.1)
    let seen = fields(detail)
    #expect(seen.contains("outcome=failed"))
    #expect(seen.contains("domain=http"))
    #expect(seen.contains("code=404"))
    #expect(!seen.contains { $0.hasPrefix("tls=") })
    #expect(DiagnosticLog.redact(detail) == detail)
  }

  @Test("a transport failure carrying no TLS status omits the field")
  func transportFailureWithoutTLSStatus() async throws {
    StubProtocol.failure = NSError(
      domain: NSURLErrorDomain, code: NSURLErrorTimedOut, userInfo: [:])
    defer { StubProtocol.failure = nil }
    let (downloader, _, directory) = makeDownloader(
      pinned: descriptor(sha256: digest(payload), byteSize: Int64(payload.count)))
    defer { try? FileManager.default.removeItem(at: directory) }
    var lines: [(String, String)] = []
    downloader.diagnose = { lines.append(($0, $1)) }

    await #expect(throws: ModelDownloadError.self) {
      try await downloader.download(.largeV3Turbo)
    }

    let seen = fields(try #require(lines.first?.1))
    #expect(seen.contains("code=\(NSURLErrorTimedOut)"))
    #expect(!seen.contains { $0.hasPrefix("tls=") })
  }

  @Test("a checksum mismatch is its own outcome, not a transport failure")
  func checksumMismatchIsDiagnosed() async throws {
    StubProtocol.status = 200
    StubProtocol.body = payload
    let (downloader, _, directory) = makeDownloader(
      pinned: descriptor(
        sha256: digest(Data("something else".utf8)),
        byteSize: Int64(payload.count)))
    defer { try? FileManager.default.removeItem(at: directory) }
    var lines: [(String, String)] = []
    downloader.diagnose = { lines.append(($0, $1)) }

    await #expect(throws: ModelDownloadError.self) {
      try await downloader.download(.largeV3Turbo)
    }

    let detail = try #require(lines.first?.1)
    let seen = fields(detail)
    #expect(seen.contains("outcome=checksum"))
    #expect(!seen.contains { $0.hasPrefix("domain=") })
    #expect(DiagnosticLog.redact(detail) == detail)
  }

  @Test("a cancelled download is not written to the log")
  func cancellationIsNotDiagnosed() async throws {
    StubProtocol.status = 200
    StubProtocol.body = payload
    StubProtocol.hangs = true
    defer { StubProtocol.hangs = false }
    let (downloader, _, directory) = makeDownloader(
      pinned: descriptor(sha256: digest(payload), byteSize: Int64(payload.count)))
    defer { try? FileManager.default.removeItem(at: directory) }
    var lines: [(String, String)] = []
    downloader.diagnose = { lines.append(($0, $1)) }

    let transfer = Task { try await downloader.download(.largeV3Turbo) }
    var yields = 0
    while downloader.isDownloading == false, yields < 10_000 {
      await Task.yield()
      yields += 1
    }
    #expect(downloader.isDownloading, "the transfer never started")
    // `isDownloading` is raised before the task exists, and `cancel()` is a
    // silent no-op until it does, so the ask has to be repeated.
    var attempts = 0
    while downloader.isDownloading, attempts < 10_000 {
      downloader.cancel()
      await Task.yield()
      attempts += 1
    }

    await #expect(throws: CancellationError.self) { try await transfer.value }
    #expect(lines.isEmpty, "cancelling is routine, and the log records the anomaly")
  }

  @Test("a refusal for want of disk space says so, rather than saying nothing")
  func noSpaceIsDiagnosed() async throws {
    StubProtocol.status = 200
    StubProtocol.body = payload
    let (downloader, _, directory) = makeDownloader(
      pinned: descriptor(sha256: digest(payload), byteSize: .max))
    defer { try? FileManager.default.removeItem(at: directory) }
    var lines: [(String, String)] = []
    downloader.diagnose = { lines.append(($0, $1)) }

    #expect(await downloader.downloadOne(.largeV3Turbo) == false)

    let detail = try #require(lines.first?.1)
    #expect(fields(detail).contains("outcome=noSpace"))
    #expect(DiagnosticLog.redact(detail) == detail)
    #expect(downloader.lastError != nil)
  }

  @Test("an HTTP error is a transport failure, and nothing is installed")
  func httpErrorInstallsNothing() async throws {
    StubProtocol.status = 404
    StubProtocol.body = Data("<html>not found</html>".utf8)
    let (downloader, store, directory) = makeDownloader(
      pinned: descriptor(sha256: digest(payload), byteSize: Int64(payload.count)))
    defer { try? FileManager.default.removeItem(at: directory) }

    await #expect(throws: ModelDownloadError.self) {
      try await downloader.download(.largeV3Turbo)
    }
    #expect(FileManager.default.fileExists(atPath: store.url(for: .largeV3Turbo).path) == false)
    #expect(store.status(of: .largeV3Turbo) == .missing)
  }

  @Test("a body that does not match the pin is deleted, not left behind")
  func checksumMismatchDeletesTheFile() async throws {
    StubProtocol.status = 200
    StubProtocol.body = Data(payload.reversed())
    let (downloader, store, directory) = makeDownloader(
      pinned: descriptor(sha256: digest(payload), byteSize: Int64(payload.count)))
    defer { try? FileManager.default.removeItem(at: directory) }

    await #expect(throws: ModelDownloadError.self) {
      try await downloader.download(.largeV3Turbo)
    }
    #expect(FileManager.default.fileExists(atPath: store.url(for: .largeV3Turbo).path) == false)
  }

  @Test("a truncated body is removed too")
  func truncatedBodyIsRemoved() async throws {
    StubProtocol.status = 200
    StubProtocol.body = payload.prefix(1000)
    let (downloader, store, directory) = makeDownloader(
      pinned: descriptor(sha256: digest(payload), byteSize: Int64(payload.count)))
    defer { try? FileManager.default.removeItem(at: directory) }

    await #expect(throws: ModelDownloadError.self) {
      try await downloader.download(.largeV3Turbo)
    }
    #expect(FileManager.default.fileExists(atPath: store.url(for: .largeV3Turbo).path) == false)
  }

  @Test("a failed download leaves no state that blocks the next one")
  func aFailureDoesNotStrandTheDownloader() async throws {
    StubProtocol.status = 500
    StubProtocol.body = Data()
    let (downloader, store, directory) = makeDownloader(
      pinned: descriptor(sha256: digest(payload), byteSize: Int64(payload.count)))
    defer { try? FileManager.default.removeItem(at: directory) }

    await #expect(throws: ModelDownloadError.self) {
      try await downloader.download(.largeV3Turbo)
    }
    #expect(downloader.isDownloading == false)

    StubProtocol.status = 200
    StubProtocol.body = payload
    try await downloader.download(.largeV3Turbo)
    #expect(store.status(of: .largeV3Turbo) == .ready)
  }

  @Test("a second download request while one is in flight is refused, not a crash")
  func aSecondRequestWhileDownloadingIsRefused() async throws {
    StubProtocol.status = 200
    StubProtocol.body = payload
    StubProtocol.delay = 0.5
    defer { StubProtocol.delay = 0 }
    let (downloader, store, directory) = makeDownloader(
      pinned: descriptor(sha256: digest(payload), byteSize: Int64(payload.count)))
    defer { try? FileManager.default.removeItem(at: directory) }

    let first = Task { try await downloader.download(.largeV3Turbo) }
    var yields = 0
    while downloader.isDownloading == false, yields < 10_000 {
      await Task.yield()
      yields += 1
    }
    #expect(downloader.isDownloading, "the first transfer never started")

    #expect(try await downloader.download(.largeV3Turbo) == false)

    _ = try await first.value
    #expect(store.status(of: .largeV3Turbo) == .ready)
    #expect(try Data(contentsOf: store.url(for: .largeV3Turbo)) == payload)
  }

  @Test("a model not wanted before its transfer is never requested")
  func notWantedBeforeTheTransferRequestsNothing() async throws {
    StubProtocol.status = 200
    StubProtocol.body = payload
    let url = uniqueURL()
    let wanted = WantedAfter(0)
    let (downloader, store, directory) = makeDownloader(
      pinned: descriptor(sha256: digest(payload), byteSize: Int64(payload.count), remoteURL: url),
      isWanted: wanted.ask)
    defer { try? FileManager.default.removeItem(at: directory) }
    var lines: [(String, String)] = []
    downloader.diagnose = { lines.append(($0, $1)) }

    await #expect(throws: CancellationError.self) {
      try await downloader.download(.largeV3Turbo)
    }

    #expect(StubProtocol.requests(for: url) == 0)
    #expect(
      FileManager.default.fileExists(atPath: store.archiveURL(for: .largeV3Turbo).path) == false)
    #expect(lines.isEmpty)
    #expect(wanted.calls == 1)
  }

  @Test("a model not wanted once transferred is not moved into place")
  func notWantedAfterTheTransferInstallsNothing() async throws {
    let (zip, model) = try archiveFixture()
    let url = model.remoteURL
    StubProtocol.status = 200
    StubProtocol.body = zip
    let wanted = WantedAfter(1)
    let (downloader, store, directory) = makeDownloader(pinned: model, isWanted: wanted.ask)
    defer { try? FileManager.default.removeItem(at: directory) }

    await #expect(throws: CancellationError.self) {
      try await downloader.download(.largeV3Turbo)
    }

    #expect(StubProtocol.requests(for: url) == 1)
    #expect(
      FileManager.default.fileExists(atPath: store.archiveURL(for: .largeV3Turbo).path) == false)
    #expect(FileManager.default.fileExists(atPath: store.url(for: .largeV3Turbo).path) == false)
    #expect(store.status(of: .largeV3Turbo) == .missing)
    #expect(wanted.calls == 2)
  }

  @Test("a model not wanted once verified is not expanded")
  func notWantedAfterVerificationExpandsNothing() async throws {
    let (zip, model) = try archiveFixture()
    StubProtocol.status = 200
    StubProtocol.body = zip
    let wanted = WantedAfter(2)
    let (downloader, store, directory) = makeDownloader(pinned: model, isWanted: wanted.ask)
    defer { try? FileManager.default.removeItem(at: directory) }

    await #expect(throws: CancellationError.self) {
      try await downloader.download(.largeV3Turbo)
    }

    #expect(FileManager.default.fileExists(atPath: store.archiveURL(for: .largeV3Turbo).path))
    #expect(FileManager.default.fileExists(atPath: store.url(for: .largeV3Turbo).path) == false)
    #expect(store.status(of: .largeV3Turbo) == .missing)
    #expect(wanted.calls == 3)
  }

  @Test("an archive that stays wanted expands and is ready")
  func aWantedArchiveExpands() async throws {
    let (zip, model) = try archiveFixture()
    StubProtocol.status = 200
    StubProtocol.body = zip
    let wanted = WantedAfter(3)
    let (downloader, store, directory) = makeDownloader(pinned: model, isWanted: wanted.ask)
    defer { try? FileManager.default.removeItem(at: directory) }

    #expect(try await downloader.download(.largeV3Turbo) == true)

    #expect(store.status(of: .largeV3Turbo) == .ready)
    #expect(wanted.calls == 3)
  }

  @Test("downloadOne reports nothing downloaded for a model already ready")
  func downloadOneReportsFalseForAModelAlreadyReady() async throws {
    StubProtocol.status = 200
    StubProtocol.body = payload
    let url = uniqueURL()
    let (downloader, _, directory) = makeDownloader(
      pinned: descriptor(sha256: digest(payload), byteSize: Int64(payload.count), remoteURL: url))
    defer { try? FileManager.default.removeItem(at: directory) }
    try await downloader.download(.largeV3Turbo)

    #expect(await downloader.downloadOne(.largeV3Turbo) == false)
    #expect(StubProtocol.requests(for: url) == 1)
  }

  @Test("downloadOne reports a completed download")
  func downloadOneReportsTrueAfterADownload() async throws {
    StubProtocol.status = 200
    StubProtocol.body = payload
    let (downloader, _, directory) = makeDownloader(
      pinned: descriptor(
        sha256: digest(payload), byteSize: Int64(payload.count), remoteURL: uniqueURL()))
    defer { try? FileManager.default.removeItem(at: directory) }

    #expect(await downloader.downloadOne(.largeV3Turbo) == true)
  }

  @Test("downloadOne reports nothing downloaded when the model stops being wanted")
  func downloadOneReportsFalseWhenNotWanted() async throws {
    StubProtocol.status = 200
    StubProtocol.body = payload
    let wanted = WantedAfter(0)
    let (downloader, _, directory) = makeDownloader(
      pinned: descriptor(
        sha256: digest(payload), byteSize: Int64(payload.count), remoteURL: uniqueURL()),
      isWanted: wanted.ask)
    defer { try? FileManager.default.removeItem(at: directory) }

    #expect(await downloader.downloadOne(.largeV3Turbo) == false)
    #expect(downloader.lastError == nil)
  }

  @Test("a request that loses the guard starts no second transfer and reports nothing downloaded")
  func aRequestThatLosesTheGuardStartsNoSecondTransfer() async throws {
    StubProtocol.status = 200
    StubProtocol.body = payload
    StubProtocol.hangs = true
    defer { StubProtocol.hangs = false }
    let url = uniqueURL()
    let (downloader, _, directory) = makeDownloader(
      pinned: descriptor(sha256: digest(payload), byteSize: Int64(payload.count), remoteURL: url))
    defer { try? FileManager.default.removeItem(at: directory) }

    let first = Task { try await downloader.download(.largeV3Turbo) }
    try await waitForTheTransfer(to: url)

    #expect(await downloader.downloadOne(.largeV3Turbo) == false)
    #expect(StubProtocol.requests(for: url) == 1)

    downloader.cancel()
    await #expect(throws: CancellationError.self) { _ = try await first.value }
  }

  private func waitForTheTransfer(to url: URL) async throws {
    var waits = 0
    while StubProtocol.requests(for: url) == 0, waits < 500 {
      try await Task.sleep(for: .milliseconds(10))
      waits += 1
    }
    try #require(StubProtocol.requests(for: url) == 1, "the transfer never started")
  }

  @Test("the automatic session waits for a good network; the button's does not")
  func theAutomaticSessionWaitsAndRefusesExpensiveNetworks() {
    let (downloader, _, directory) = makeDownloader(
      pinned: descriptor(sha256: digest(payload), byteSize: Int64(payload.count)))
    defer { try? FileManager.default.removeItem(at: directory) }

    let automatic = downloader.automaticSession.configuration
    #expect(automatic.waitsForConnectivity)
    #expect(!automatic.allowsExpensiveNetworkAccess)
    #expect(!automatic.allowsConstrainedNetworkAccess)
    #expect(automatic.protocolClasses?.first == StubProtocol.self)
    let button = downloader.session.configuration
    #expect(!button.waitsForConnectivity)
    #expect(button.allowsExpensiveNetworkAccess)
    #expect(button.allowsConstrainedNetworkAccess)
  }

  @Test("a missing model is fetched by itself, and true says it arrived", .timeLimit(.minutes(1)))
  func anAutomaticDownloadInstallsAndSaysSo() async {
    StubProtocol.status = 200
    StubProtocol.body = payload
    let (downloader, store, directory) = makeDownloader(
      pinned: descriptor(
        sha256: digest(payload), byteSize: Int64(payload.count), remoteURL: uniqueURL()))
    defer { try? FileManager.default.removeItem(at: directory) }

    #expect(await downloader.downloadAutomatically())
    #expect(store.status(of: .largeV3Turbo) == .ready)
    #expect(downloader.lastError == nil)
  }

  @Test("nothing missing fetches nothing and says false", .timeLimit(.minutes(1)))
  func nothingMissingDownloadsNothing() async {
    StubProtocol.status = 200
    StubProtocol.body = payload
    let url = uniqueURL()
    let (downloader, _, directory) = makeDownloader(
      pinned: descriptor(sha256: digest(payload), byteSize: Int64(payload.count), remoteURL: url))
    defer { try? FileManager.default.removeItem(at: directory) }

    #expect(await downloader.downloadAutomatically())
    #expect(await downloader.downloadAutomatically() == false)
    #expect(StubProtocol.requests(for: url) == 1)
  }

  @Test(
    "a transport failure is retried three times and never reaches the screen",
    .timeLimit(.minutes(1)))
  func anAutomaticTransportFailureIsRetriedThreeTimesQuietly() async {
    StubProtocol.status = 500
    StubProtocol.body = Data()
    defer {
      StubProtocol.status = 200
      StubProtocol.body = payload
    }
    let url = uniqueURL()
    let (downloader, _, directory) = makeDownloader(
      pinned: descriptor(sha256: digest(payload), byteSize: Int64(payload.count), remoteURL: url))
    defer { try? FileManager.default.removeItem(at: directory) }
    var lines: [(String, String)] = []
    downloader.diagnose = { lines.append(($0, $1)) }

    #expect(await downloader.downloadAutomatically() == false)

    #expect(StubProtocol.requests(for: url) == 1 + ModelDownloader.automaticRetries)
    #expect(downloader.lastError == nil)
    #expect(lines.count == 1 + ModelDownloader.automaticRetries)
    #expect(lines.allSatisfy { $0.0 == "model.download" && $0.1.contains("outcome=failed") })
  }

  @Test("a checksum failure is not retried", .timeLimit(.minutes(1)))
  func anAutomaticChecksumFailureIsNotRetried() async {
    StubProtocol.status = 200
    StubProtocol.body = payload
    let url = uniqueURL()
    let (downloader, _, directory) = makeDownloader(
      pinned: descriptor(
        sha256: String(repeating: "0", count: 64), byteSize: Int64(payload.count), remoteURL: url))
    defer { try? FileManager.default.removeItem(at: directory) }

    #expect(await downloader.downloadAutomatically() == false)
    #expect(StubProtocol.requests(for: url) == 1)
  }

  @Test("a second copy fetches nothing by itself", .timeLimit(.minutes(1)))
  func aSecondCopyDownloadsNothingByItself() async {
    #expect(VoculaAppDelegate.isSecondCopy)
    StubProtocol.status = 200
    StubProtocol.body = payload
    let url = uniqueURL()
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
    try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = ModelStore(
      directory: directory, fileSystem: SystemModelFileSystem(),
      manifest: [
        descriptor(sha256: digest(payload), byteSize: Int64(payload.count), remoteURL: url)
      ])
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [StubProtocol.self]
    let downloader = ModelDownloader(
      store: store, requiredModels: { [.largeV3Turbo] },
      configuration: configuration, isWanted: { _ in true }, claims: claims)

    #expect(await downloader.downloadAutomatically() == false)
    #expect(StubProtocol.requests(for: url) == 0)
  }

  @Test(
    "a busy downloader starts no automatic download and leaves an expansion's staging directory alone",
    .timeLimit(.minutes(1)))
  func aBusyDownloaderStartsNoAutomaticDownload() async throws {
    StubProtocol.status = 200
    StubProtocol.body = payload
    StubProtocol.hangs = true
    defer { StubProtocol.hangs = false }
    let url = uniqueURL()
    let (_, model) = try archiveFixture(remoteURL: url)
    let (downloader, store, directory) = makeDownloader(pinned: model)
    defer { try? FileManager.default.removeItem(at: directory) }

    let first = Task { try await downloader.download(.largeV3Turbo) }
    try await waitForTheTransfer(to: url)
    #expect(await downloader.session.allTasks.count == 1)
    #expect(await downloader.automaticSession.allTasks.isEmpty)
    let staging = store.directory.appendingPathComponent(
      "test-archive.unpacking", isDirectory: true)
    try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)

    #expect(await downloader.downloadAutomatically() == false)
    #expect(FileManager.default.fileExists(atPath: staging.path))
    #expect(StubProtocol.requests(for: url) == 1)

    downloader.cancel()
    await #expect(throws: CancellationError.self) { _ = try await first.value }
  }

  @Test(
    "a second instance neither fetches a model another one is fetching nor touches its files",
    .timeLimit(.minutes(1)))
  func aSecondInstanceDoesNotFetchAClaimedModel() async throws {
    StubProtocol.status = 200
    StubProtocol.hangs = true
    defer { StubProtocol.hangs = false }
    let url = uniqueURL()
    let (zip, model) = try archiveFixture(remoteURL: url)
    let (first, store, directory) = makeDownloader(pinned: model)
    defer { try? FileManager.default.removeItem(at: directory) }
    let second = makeDownloader(for: store)

    let fetch = Task { try await first.download(.largeV3Turbo) }
    try await waitForTheTransfer(to: url)
    StubProtocol.hangs = false
    StubProtocol.body = zip
    let staging = store.directory.appendingPathComponent(
      "test-archive.unpacking", isDirectory: true)
    try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
    let progress = first.fraction

    #expect(await second.downloadOne(.largeV3Turbo) == false)
    #expect(StubProtocol.requests(for: url) == 1)
    #expect(FileManager.default.fileExists(atPath: staging.path))
    #expect(second.fraction[.largeV3Turbo] == nil)
    #expect(second.lastError == String(localized: ModelScreenCopy.busyElsewhere))
    #expect(first.fraction == progress)

    first.cancel()
    await #expect(throws: CancellationError.self) { _ = try await fetch.value }
  }

  @Test(
    "a model another instance holds is refused before its space is checked",
    .timeLimit(.minutes(1)))
  func aClaimedModelIsRefusedBeforeTheSpaceCheck() async throws {
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = ModelStore(
      directory: directory, fileSystem: FullDisk(),
      manifest: [descriptor(sha256: digest(payload), byteSize: Int64(payload.count))])
    let holder = makeDownloader(for: store)
    #expect(claims.claim(.largeV3Turbo, by: holder))
    defer { claims.release(.largeV3Turbo, by: holder) }
    let second = makeDownloader(for: store)

    #expect(await second.downloadOne(.largeV3Turbo) == false)
    #expect(second.lastError == String(localized: ModelScreenCopy.busyElsewhere))
  }

  @Test(
    "a transfer waiting for connectivity says so until data arrives or it ends",
    .timeLimit(.minutes(1)))
  func theWaitForConnectivityIsPublished() async {
    let (downloader, _, directory) = makeDownloader(
      pinned: descriptor(sha256: digest(payload), byteSize: Int64(payload.count)))
    defer { try? FileManager.default.removeItem(at: directory) }
    let session = downloader.automaticSession!
    let task = session.downloadTask(with: uniqueURL())
    #expect(!downloader.waitingForConnectivity)

    downloader.urlSession(session, taskIsWaitingForConnectivity: task)
    while !downloader.waitingForConnectivity { await Task.yield() }
    downloader.urlSession(
      session, downloadTask: task, didWriteData: 1, totalBytesWritten: 1,
      totalBytesExpectedToWrite: 10)
    while downloader.waitingForConnectivity { await Task.yield() }

    downloader.urlSession(session, taskIsWaitingForConnectivity: task)
    while !downloader.waitingForConnectivity { await Task.yield() }
    downloader.urlSession(session, task: task, didCompleteWithError: nil)
    while downloader.waitingForConnectivity { await Task.yield() }
  }

  @Test(
    "a model another instance holds keeps its staging folder, whichever way this one fetches",
    .timeLimit(.minutes(1)), arguments: ["one", "automatic", "all"])
  func aClaimedModelsStagingIsLeftAlone(entry: String) async throws {
    let url = uniqueURL()
    let (_, model) = try archiveFixture(remoteURL: url)
    let (holder, store, directory) = makeDownloader(pinned: model)
    defer { try? FileManager.default.removeItem(at: directory) }
    #expect(claims.claim(.largeV3Turbo, by: holder))
    defer { claims.release(.largeV3Turbo, by: holder) }
    let staging = store.directory.appendingPathComponent(
      "test-archive.unpacking", isDirectory: true)
    try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)

    await fetch(.largeV3Turbo, through: entry, makeDownloader(for: store))

    #expect(FileManager.default.fileExists(atPath: staging.path))
    #expect(StubProtocol.requests(for: url) == 0)
  }

  @Test(
    "a staging folder nobody holds is cleaned before the space check, whichever way",
    .timeLimit(.minutes(1)), arguments: ["one", "automatic", "all"])
  func anUnclaimedModelsStagingIsStillCleaned(entry: String) async throws {
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let (_, model) = try archiveFixture()
    let store = ModelStore(directory: directory, fileSystem: FullDisk(), manifest: [model])
    let staging = directory.appendingPathComponent("test-archive.unpacking", isDirectory: true)
    try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)

    await fetch(.largeV3Turbo, through: entry, makeDownloader(for: store))

    #expect(!FileManager.default.fileExists(atPath: staging.path))
  }

  private func fetch(_ id: ModelID, through entry: String, _ downloader: ModelDownloader) async {
    switch entry {
    case "one": _ = await downloader.downloadOne(id)
    case "automatic": _ = await downloader.downloadAutomatically()
    default: await downloader.downloadMissing()
    }
  }

  @Test("every downloader shares one register of claims unless given its own")
  func theClaimsAreSharedByDefault() {
    let store = ModelStore(
      directory: FileManager.default.temporaryDirectory, fileSystem: SystemModelFileSystem(),
      manifest: [])
    let downloader = ModelDownloader(
      store: store, requiredModels: { [] }, isWanted: { _ in true }, isSecondCopy: true)
    #expect(downloader.claims === ModelClaims.shared)
  }

  @Test("two instances fetch two different models at once", .timeLimit(.minutes(1)))
  func twoInstancesFetchDifferentModels() async throws {
    StubProtocol.status = 200
    StubProtocol.body = payload
    StubProtocol.hangs = true
    defer { StubProtocol.hangs = false }
    let firstURL = uniqueURL()
    let secondURL = uniqueURL()
    let (first, _, firstDirectory) = makeDownloader(
      pinned: descriptor(
        sha256: digest(payload), byteSize: Int64(payload.count), remoteURL: firstURL))
    defer { try? FileManager.default.removeItem(at: firstDirectory) }
    let (second, _, secondDirectory) = makeDownloader(
      pinned: descriptor(
        id: .parakeetUltra, sha256: digest(payload), byteSize: Int64(payload.count),
        remoteURL: secondURL))
    defer { try? FileManager.default.removeItem(at: secondDirectory) }

    let firstFetch = Task { try await first.download(.largeV3Turbo) }
    try await waitForTheTransfer(to: firstURL)
    let secondFetch = Task { await second.downloadOne(.parakeetUltra) }
    try await waitForTheTransfer(to: secondURL)

    first.cancel()
    second.cancel()
    await #expect(throws: CancellationError.self) { _ = try await firstFetch.value }
    #expect(await secondFetch.value == false)
  }

  @Test("once a fetch ends, another instance may fetch the same model", .timeLimit(.minutes(1)))
  func theClaimIsReleasedWhenTheFetchEnds() async throws {
    StubProtocol.status = 500
    StubProtocol.body = Data()
    let (first, store, directory) = makeDownloader(
      pinned: descriptor(
        sha256: digest(payload), byteSize: Int64(payload.count), remoteURL: uniqueURL()))
    defer { try? FileManager.default.removeItem(at: directory) }

    await #expect(throws: ModelDownloadError.self) {
      try await first.download(.largeV3Turbo)
    }
    StubProtocol.status = 200
    StubProtocol.body = payload

    #expect(await makeDownloader(for: store).downloadOne(.largeV3Turbo))
    #expect(store.status(of: .largeV3Turbo) == .ready)
  }

  @Test(
    "an automatic download travels on the waiting session, never the button's",
    .timeLimit(.minutes(1)))
  func anAutomaticDownloadTravelsOnTheWaitingSession() async throws {
    StubProtocol.status = 200
    StubProtocol.body = payload
    StubProtocol.hangs = true
    defer { StubProtocol.hangs = false }
    let url = uniqueURL()
    let (downloader, _, directory) = makeDownloader(
      pinned: descriptor(sha256: digest(payload), byteSize: Int64(payload.count), remoteURL: url))
    defer { try? FileManager.default.removeItem(at: directory) }

    let automatic = Task { await downloader.downloadAutomatically() }
    try await waitForTheTransfer(to: url)
    #expect(await downloader.automaticSession.allTasks.count == 1)
    #expect(await downloader.session.allTasks.isEmpty)

    downloader.cancel()
    #expect(await automatic.value == false)
  }

  private func hangingTransfer() async throws -> (ModelDownloader, Task<Bool, any Error>, URL) {
    StubProtocol.status = 200
    StubProtocol.body = payload
    let url = uniqueURL()
    let (downloader, _, directory) = makeDownloader(
      pinned: descriptor(sha256: digest(payload), byteSize: Int64(payload.count), remoteURL: url))
    let transfer = Task { try await downloader.download(.largeV3Turbo) }
    try await waitForTheTransfer(to: url)
    return (downloader, transfer, directory)
  }

  private func written(
    _ bytes: Int64, of expected: Int64 = 10_000, to downloader: ModelDownloader
  ) {
    downloader.urlSession(
      downloader.session, downloadTask: downloader.session.downloadTask(with: uniqueURL()),
      didWriteData: 1, totalBytesWritten: bytes, totalBytesExpectedToWrite: expected)
  }

  @Test(
    "progress inside one percent, or a wait already over, publishes nothing",
    .timeLimit(.minutes(1)))
  func unchangedProgressPublishesNothing() async throws {
    StubProtocol.hangs = true
    defer { StubProtocol.hangs = false }
    let (downloader, transfer, directory) = try await hangingTransfer()
    defer { try? FileManager.default.removeItem(at: directory) }
    var changes = 0
    let watch = downloader.objectWillChange.sink { changes += 1 }

    for bytes in 1...50 { written(Int64(bytes), to: downloader) }
    downloader.urlSession(
      downloader.session, task: downloader.session.downloadTask(with: uniqueURL()),
      didCompleteWithError: nil)
    written(150, to: downloader)
    while downloader.fraction[.largeV3Turbo] != 0.015 { await Task.yield() }
    watch.cancel()

    #expect(changes == 1)
    downloader.cancel()
    await #expect(throws: CancellationError.self) { _ = try await transfer.value }
  }

  @Test(
    "a transfer of unknown length publishes no fraction yet ends the wait for the network",
    .timeLimit(.minutes(1)), arguments: [Int64(-1), 0])
  func anUnknownLengthEndsTheWaitWithoutAFraction(expected: Int64) async throws {
    StubProtocol.hangs = true
    defer { StubProtocol.hangs = false }
    let (downloader, transfer, directory) = try await hangingTransfer()
    defer { try? FileManager.default.removeItem(at: directory) }
    var published: [Double?] = []
    let watch = downloader.$fraction.dropFirst().sink { published.append($0[.largeV3Turbo]) }

    downloader.urlSession(
      downloader.session,
      taskIsWaitingForConnectivity: downloader.session.downloadTask(
        with: uniqueURL()))
    while !downloader.waitingForConnectivity { await Task.yield() }
    written(500, of: expected, to: downloader)
    while downloader.waitingForConnectivity { await Task.yield() }
    watch.cancel()

    #expect(published.isEmpty)
    #expect(downloader.fraction[.largeV3Turbo] == 0)
    downloader.cancel()
    await #expect(throws: CancellationError.self) { _ = try await transfer.value }
  }

  @Test(
    "a known length publishes each new whole percent and nothing in between",
    .timeLimit(.minutes(1)))
  func aKnownLengthPublishesEachNewWholePercent() async throws {
    StubProtocol.hangs = true
    defer { StubProtocol.hangs = false }
    let (downloader, transfer, directory) = try await hangingTransfer()
    defer { try? FileManager.default.removeItem(at: directory) }
    var published: [Double?] = []
    let watch = downloader.$fraction.dropFirst().sink { published.append($0[.largeV3Turbo]) }

    for bytes: Int64 in [150, 170, 199, 250, 260] { written(bytes, to: downloader) }
    while downloader.fraction[.largeV3Turbo] != 0.025 { await Task.yield() }
    for _ in 0..<100 { await Task.yield() }
    watch.cancel()

    #expect(published == [0.015, 0.025])
    downloader.cancel()
    await #expect(throws: CancellationError.self) { _ = try await transfer.value }
  }

  @Test(
    "a Models download refused for another instance's fetch says so",
    .timeLimit(.minutes(1)), arguments: ["one", "all"])
  func aClaimHeldElsewhereIsSaid(entry: String) async throws {
    StubProtocol.status = 200
    StubProtocol.body = payload
    let url = uniqueURL()
    let (holder, store, directory) = makeDownloader(
      pinned: descriptor(sha256: digest(payload), byteSize: Int64(payload.count), remoteURL: url))
    defer { try? FileManager.default.removeItem(at: directory) }
    #expect(claims.claim(.largeV3Turbo, by: holder))
    defer { claims.release(.largeV3Turbo, by: holder) }
    let second = makeDownloader(for: store)

    await fetch(.largeV3Turbo, through: entry, second)

    #expect(second.lastError == String(localized: ModelScreenCopy.busyElsewhere))
    #expect(StubProtocol.requests(for: url) == 0)
  }

  @Test(
    "a request refused while this downloader is busy leaves the error on screen",
    .timeLimit(.minutes(1)), arguments: ["one", "all"])
  func aBusyDownloaderKeepsTheErrorOnScreen(entry: String) async throws {
    StubProtocol.status = 500
    StubProtocol.body = Data()
    let url = uniqueURL()
    let (downloader, _, directory) = makeDownloader(
      pinned: descriptor(sha256: digest(payload), byteSize: Int64(payload.count), remoteURL: url))
    defer { try? FileManager.default.removeItem(at: directory) }
    #expect(await downloader.downloadOne(.largeV3Turbo) == false)
    let shown = try #require(downloader.lastError)
    StubProtocol.status = 200
    StubProtocol.body = payload
    StubProtocol.hangs = true
    defer { StubProtocol.hangs = false }
    let transfer = Task { try await downloader.download(.largeV3Turbo) }
    var waits = 0
    while StubProtocol.requests(for: url) < 2, waits < 500 {
      try await Task.sleep(for: .milliseconds(10))
      waits += 1
    }
    try #require(downloader.isDownloading)

    await fetch(.largeV3Turbo, through: entry, downloader)

    #expect(downloader.lastError == shown)
    downloader.cancel()
    await #expect(throws: CancellationError.self) { _ = try await transfer.value }
  }

  @Test(
    "a fetch stopped before its transfer frees the claim, and the next one runs",
    .timeLimit(.minutes(1)))
  func aFetchStoppedBeforeItsTransferFreesTheClaim() async throws {
    StubProtocol.status = 200
    StubProtocol.body = payload
    let url = uniqueURL()
    var running = false
    let (downloader, store, directory) = makeDownloader(
      pinned: descriptor(sha256: digest(payload), byteSize: Int64(payload.count), remoteURL: url),
      isWanted: { _ in running })
    defer { try? FileManager.default.removeItem(at: directory) }

    #expect(await downloader.downloadAutomatically() == false)
    #expect(StubProtocol.requests(for: url) == 0)
    #expect(!claims.isClaimed(.largeV3Turbo))

    running = true
    #expect(await downloader.downloadAutomatically())
    #expect(store.status(of: .largeV3Turbo) == .ready)
  }
}

@MainActor
@Suite("Resume data survives the process, and a dead one does not strand it", .serialized)
struct ResumeDataTests {
  private func makeDownloader() -> (ModelDownloader, ModelStore, URL) {
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
    try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let store = ModelStore(
      directory: directory, fileSystem: SystemModelFileSystem(),
      manifest: [descriptor(sha256: digest(payload), byteSize: Int64(payload.count))])
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [StubProtocol.self]
    return (
      ModelDownloader(
        store: store, requiredModels: { [.largeV3Turbo] },
        configuration: configuration, isWanted: { _ in true }, claims: ModelClaims()), store,
      directory
    )
  }

  private func resumeURL(in directory: URL) -> URL {
    directory.appendingPathComponent("\(ModelID.largeV3Turbo.rawValue).resume")
  }

  @Test("a download that finishes leaves no resume file behind")
  func successLeavesNothing() async throws {
    StubProtocol.status = 200
    StubProtocol.body = payload
    let (downloader, store, directory) = makeDownloader()
    defer { try? FileManager.default.removeItem(at: directory) }

    try await downloader.download(.largeV3Turbo)
    #expect(store.status(of: .largeV3Turbo) == .ready)
    #expect(FileManager.default.fileExists(atPath: resumeURL(in: directory).path) == false)
  }

  @Test("resume data pointing at a file that is gone does not block the download")
  func staleResumeDataStartsOver() async throws {
    StubProtocol.status = 200
    StubProtocol.body = payload
    let (downloader, store, directory) = makeDownloader()
    defer { try? FileManager.default.removeItem(at: directory) }

    try staleBlob().write(to: resumeURL(in: directory))

    try await downloader.download(.largeV3Turbo)
    #expect(store.status(of: .largeV3Turbo) == .ready)
    #expect(FileManager.default.fileExists(atPath: resumeURL(in: directory).path) == false)
  }

  @Test("only a lost network keeps the resume data; anything else starts over")
  func onlyALostNetworkKeepsTheResumeData() {
    func transport(_ code: Int) -> ModelDownloadError {
      .transport(NSError(domain: NSURLErrorDomain, code: code))
    }
    #expect(ModelDownloader.lostTheNetwork(transport(NSURLErrorNetworkConnectionLost)))
    #expect(ModelDownloader.lostTheNetwork(transport(NSURLErrorNotConnectedToInternet)))
    #expect(ModelDownloader.lostTheNetwork(transport(NSURLErrorTimedOut)))
    #expect(!ModelDownloader.lostTheNetwork(transport(NSURLErrorCannotOpenFile)))
    #expect(
      !ModelDownloader.lostTheNetwork(
        ModelDownloadError.transport(NSError(domain: "http", code: 416))))
    #expect(!ModelDownloader.lostTheNetwork(ModelDownloadError.checksumMismatch(displayName: "x")))
  }

  @Test("a resumed transfer that loses the network keeps its resume data for the next attempt")
  func aResumeThatLosesTheNetworkKeepsItsBlob() async throws {
    StubProtocol.status = 200
    StubProtocol.body = payload
    StubProtocol.failure = NSError(domain: NSURLErrorDomain, code: NSURLErrorNetworkConnectionLost)
    defer { StubProtocol.failure = nil }
    let (downloader, _, directory) = makeDownloader()
    defer { try? FileManager.default.removeItem(at: directory) }
    let blob = try staleBlob()
    try blob.write(to: resumeURL(in: directory))

    await #expect(throws: ModelDownloadError.self) {
      try await downloader.download(.largeV3Turbo)
    }

    #expect(try Data(contentsOf: resumeURL(in: directory)) == blob)
  }

  private func staleBlob() throws -> Data {
    let stale: [String: Any] = [
      "NSURLSessionResumeInfoVersion": 2,
      "NSURLSessionResumeCurrentRequest":
        Data(base64Encoded: "YnBsaXN0MDA=") ?? Data(),
      "NSURLSessionResumeInfoTempFileName": "CFNetworkDownload_gone.tmp",
      "NSURLSessionResumeInfoLocalPath":
        NSTemporaryDirectory() + "CFNetworkDownload_gone.tmp",
      "NSURLSessionDownloadURL": "https://test.invalid/model.bin",
      "NSURLSessionResumeBytesReceived": 1024,
    ]
    return try PropertyListSerialization.data(
      fromPropertyList: stale,
      format: .binary, options: 0)
  }
}
