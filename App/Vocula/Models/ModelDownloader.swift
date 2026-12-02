import Foundation
import VoculaKit

enum ModelDownloadError: LocalizedError {
  case notEnoughSpace(SpaceVerdict)
  case capacityUnavailable
  case checksumMismatch(displayName: String)
  case unpackFailed(displayName: String)
  case transport(Error)

  var errorDescription: String? {
    switch self {
    case .notEnoughSpace(let verdict):
      return String(
        localized: "models.download.notStarted",
        defaultValue: "Download not started: \(verdict.humanReadable).",
        comment: "The argument is a sentence about free disk space, already localized.")
    case .capacityUnavailable:
      return String(
        localized: "models.download.capacityUnknown",
        defaultValue: "Download not started: free disk space could not be determined. Try again.",
        comment: "Shown when macOS will not report how much room is left.")
    case .checksumMismatch(let displayName):
      return String(
        localized: "models.download.checksumMismatch",
        defaultValue:
          "The file for “\(displayName)” did not match its checksum. It has been deleted; try again.",
        comment: "The argument is a model's display name. Keep the typographic quotes.")
    case .unpackFailed(let displayName):
      return String(
        localized: "models.download.unpackFailed",
        defaultValue:
          "The file for “\(displayName)” could not be expanded. It has been deleted; try again.",
        comment: "The argument is a model's display name. Keep the typographic quotes.")
    case .transport(let error):
      return String(
        localized: "models.downloadFailed",
        defaultValue: "Download failed: \(error.localizedDescription)",
        comment: "The argument is the system's own error message, already localized by macOS.")
    }
  }
}

@MainActor
final class ModelDownloader: NSObject, ObservableObject {
  @Published private(set) var fraction: [ModelID: Double] = [:]
  @Published private(set) var lastError: String?
  @Published private(set) var isDownloading = false
  @Published private(set) var waitingForConnectivity = false

  let store: ModelStore
  var diagnose: ((String, String) -> Void)?
  private let requiredModels: @Sendable () -> [ModelID]
  private let isWanted: (ModelID) -> Bool
  private var task: URLSessionDownloadTask?
  private var continuation: CheckedContinuation<URL, Error>?
  @Published private(set) var current: ModelID?
  private(set) var session: URLSession!
  private(set) var automaticSession: URLSession!
  private let isSecondCopy: Bool

  static let automaticRetries = 3
  let claims: ModelClaims

  init(
    store: ModelStore, requiredModels: @escaping @Sendable () -> [ModelID],
    configuration: URLSessionConfiguration = .default,
    isWanted: @escaping (ModelID) -> Bool,
    isSecondCopy: Bool = VoculaAppDelegate.isSecondCopy,
    allowsExpensiveNetworks: Bool = false,
    claims: ModelClaims = .shared
  ) {
    self.store = store
    self.claims = claims
    self.requiredModels = requiredModels
    self.isWanted = isWanted
    self.isSecondCopy = isSecondCopy
    super.init()
    self.session = URLSession(
      configuration: configuration, delegate: self,
      delegateQueue: nil)
    let waiting = configuration.copy() as! URLSessionConfiguration
    waiting.waitsForConnectivity = true
    waiting.allowsExpensiveNetworkAccess = allowsExpensiveNetworks
    waiting.allowsConstrainedNetworkAccess = false
    self.automaticSession = URLSession(
      configuration: waiting, delegate: self,
      delegateQueue: nil)
  }

  private func resumeURL(for id: ModelID) -> URL {
    store.directory.appendingPathComponent("\(id.rawValue).resume")
  }

  private func storedResumeData(for id: ModelID) -> Data? {
    try? Data(contentsOf: resumeURL(for: id))
  }

  private func keep(resumeData: Data, for id: ModelID) {
    try? resumeData.write(to: resumeURL(for: id), options: .atomic)
  }

  private func discardResumeData(for id: ModelID) {
    try? FileManager.default.removeItem(at: resumeURL(for: id))
  }

  private func expand(_ archive: URL, into name: String, model: ModelDescriptor) async throws {
    let directory = store.directory
    try await Task.detached(priority: .utility) {
      // Foundation cannot read a zip archive; ditto is the system's own expander.
      let staging = directory.appendingPathComponent("\(name).unpacking")
      try? FileManager.default.removeItem(at: staging)
      defer { try? FileManager.default.removeItem(at: staging) }

      let ditto = Process()
      ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
      ditto.arguments = ["-x", "-k", archive.path, staging.path]
      do {
        try ditto.run()
      } catch {
        try? FileManager.default.removeItem(at: archive)
        throw ModelDownloadError.unpackFailed(displayName: model.displayName)
      }
      ditto.waitUntilExit()

      let produced = staging.appendingPathComponent(name)
      guard ditto.terminationStatus == 0,
        FileManager.default.fileExists(atPath: produced.path)
      else {
        try? FileManager.default.removeItem(at: archive)
        throw ModelDownloadError.unpackFailed(displayName: model.displayName)
      }

      let installed = directory.appendingPathComponent(name)
      try? FileManager.default.removeItem(at: installed)
      try FileManager.default.moveItem(at: produced, to: installed)
      try? FileManager.default.removeItem(at: archive)
    }.value
  }

  private func unclaimed(_ ids: [ModelID]) -> [ModelID] {
    ids.filter { !claims.isClaimed($0) }
  }

  private func spaceRefusal(for ids: [ModelID], cleaning: [ModelID]) async -> String? {
    let store = self.store
    let verdict = await Task.detached(priority: .utility) {
      // Before the verdict, not after: a quit during ditto leaves a staging
      // directory larger than the archive, and refusing for want of room while
      // holding it is a refusal nothing inside the app can lift.
      for id in cleaning {
        guard let unpacked = store.descriptor(for: id).unpacked else { continue }
        try? FileManager.default.removeItem(
          at: store.directory.appendingPathComponent("\(unpacked).unpacking"))
      }
      return store.spaceVerdict(for: ids)
    }.value
    switch verdict {
    case .enough:
      return nil
    case .short(let byBytes):
      diagnose?(
        "model.download", ["outcome=noSpace", "bytes=\(byBytes)"].joined(separator: " "))
      return ModelDownloadError.notEnoughSpace(verdict).errorDescription
    case .unknown:
      diagnose?("model.download", "outcome=noCapacity")
      return ModelDownloadError.capacityUnavailable.errorDescription
    }
  }

  private func admits(_ ids: [ModelID]) -> Bool {
    guard !isDownloading else { return false }
    guard !ids.contains(where: claims.isClaimed) else {
      lastError = String(localized: ModelScreenCopy.busyElsewhere)
      return false
    }
    return true
  }

  func downloadMissing() async {
    let ids = requiredModels()
    guard admits(ids) else { return }
    lastError = nil
    await refreshStatuses()
    if let refusal = await spaceRefusal(for: ids, cleaning: unclaimed(ids)) {
      lastError = refusal
      return
    }
    for id in ids where statuses[id] != .ready {
      do { try await download(id) } catch is CancellationError {
        await refreshStatuses()
        return
      } catch {
        lastError = error.localizedDescription
        await refreshStatuses()
        return
      }
    }
    await refreshStatuses()
    lastError = nil
  }

  func downloadAutomatically() async -> Bool {
    guard !isSecondCopy, !isDownloading else { return false }
    let store = self.store
    let ids = requiredModels()
    let ready = await Task.detached(priority: .utility) { store.isReady(ids) }.value
    guard !ready else { return false }
    await refreshStatuses()
    guard await spaceRefusal(for: ids, cleaning: unclaimed(ids)) == nil else { return false }
    var downloaded = false
    for id in ids where statuses[id] != .ready {
      guard await fetchRetrying(id) else { break }
      downloaded = true
    }
    await refreshStatuses()
    return downloaded && allReady
  }

  private func fetchRetrying(_ id: ModelID) async -> Bool {
    for _ in 0...Self.automaticRetries {
      do {
        return try await download(id, over: automaticSession)
      } catch ModelDownloadError.transport {
      } catch {
        return false
      }
    }
    return false
  }

  @discardableResult
  func downloadOne(_ id: ModelID) async -> Bool {
    guard admits([id]) else { return false }
    lastError = nil
    await refreshStatuses()
    guard statuses[id] != .ready, !isDownloading, !claims.isClaimed(id) else { return false }
    if let refusal = await spaceRefusal(for: [id], cleaning: unclaimed([id])) {
      lastError = refusal
      return false
    }
    let ran: Bool
    do { ran = try await download(id) } catch is CancellationError {
      await refreshStatuses()
      return false
    } catch {
      lastError = error.localizedDescription
      await refreshStatuses()
      return false
    }
    await refreshStatuses()
    lastError = nil
    return ran && statuses[id] == .ready
  }

  @discardableResult
  func download(_ id: ModelID) async throws -> Bool {
    try await download(id, over: session)
  }

  private func download(_ id: ModelID, over session: URLSession) async throws -> Bool {
    do {
      return try await perform(id, over: session)
    } catch {
      if !(error is CancellationError) {
        diagnose?("model.download", failureDetail(error, for: id))
      }
      throw error
    }
  }

  private func failureDetail(_ error: Error, for id: ModelID) -> String {
    var outcome = "failed"
    var cause: [String] = []
    switch error as? ModelDownloadError {
    case .checksumMismatch:
      outcome = "checksum"
    case .unpackFailed:
      outcome = "unpack"
    case .transport(let underlying):
      let transport = underlying as NSError
      cause = ["domain=\(transport.domain)", "code=\(transport.code)"]
      // CFNetwork keeps the handshake's own OSStatus only here; every value of
      // it collapses into the same `localizedDescription`.
      if let status = transport.userInfo["_kCFStreamErrorCodeKey"] as? Int, status != 0 {
        cause.append("tls=\(status)")
      }
    case .notEnoughSpace, .capacityUnavailable, .none:
      break
    }
    let percent = Int((fraction[id] ?? 0) * 100)
    return (["outcome=\(outcome)", "model=\(id.rawValue)", "pct=\(percent)"] + cause)
      .joined(separator: " ")
  }

  private func perform(_ id: ModelID, over session: URLSession) async throws -> Bool {
    guard !isDownloading, claims.claim(id, by: self) else { return false }
    let store = self.store
    isDownloading = true
    defer {
      isDownloading = false
      claims.release(id, by: self)
      if current == id {
        current = nil
        task = nil
        continuation = nil
      }
    }
    let model = store.descriptor(for: id)
    let destination = store.archiveURL(for: id)
    let resumeData = storedResumeData(for: id)
    await Task.detached(priority: .utility) {
      try? FileManager.default.removeItem(at: destination)
    }.value

    current = id
    fraction[id] = 0
    try stillWanted(id)
    let temporary: URL
    do {
      temporary = try await startTask(model, resumingWith: resumeData, over: session)
    } catch let error as ModelDownloadError where resumeData != nil && !Self.lostTheNetwork(error) {
      discardResumeData(for: id)
      try stillWanted(id)
      temporary = try await startTask(model, resumingWith: nil, over: session)
    }
    discardResumeData(for: id)
    defer {
      Task.detached(priority: .utility) {
        try? FileManager.default.removeItem(at: temporary)
      }
    }
    try stillWanted(id)
    try await Task.detached(priority: .utility) {
      try FileManager.default.moveItem(at: temporary, to: destination)
    }.value
    try? FileManager.default.setAttributes(
      [.posixPermissions: 0o600],
      ofItemAtPath: destination.path)

    let verified = await Task.detached(priority: .utility) {
      store.matchesChecksum(id)
    }.value
    guard verified else {
      try? FileManager.default.removeItem(at: destination)
      throw ModelDownloadError.checksumMismatch(displayName: model.displayName)
    }
    try stillWanted(id)
    if let unpacked = model.unpacked {
      try await expand(destination, into: unpacked, model: model)
    }
    fraction[id] = 1
    current = nil
    task = nil
    return true
  }

  static func lostTheNetwork(_ error: ModelDownloadError) -> Bool {
    guard case .transport(let underlying as URLError) = error else { return false }
    return [.networkConnectionLost, .notConnectedToInternet, .timedOut].contains(underlying.code)
  }

  private func stillWanted(_ id: ModelID) throws {
    guard isWanted(id) else { throw CancellationError() }
  }

  private func startTask(
    _ model: ModelDescriptor,
    resumingWith resumeData: Data?,
    over session: URLSession
  ) async throws -> URL {
    try await withCheckedThrowingContinuation { continuation in
      self.continuation = continuation
      let task =
        resumeData.map { session.downloadTask(withResumeData: $0) }
        ?? session.downloadTask(with: model.remoteURL)
      self.task = task
      task.resume()
    }
  }

  func cancel() {
    guard let task else { return }
    let id = current
    task.cancel(byProducingResumeData: { data in
      Task { @MainActor in
        if let id, let data { self.keep(resumeData: data, for: id) }
        self.continuation?.resume(throwing: CancellationError())
        self.continuation = nil
        self.current = nil
        self.task = nil
      }
    })
  }

  private func setWaitingForConnectivity(_ waiting: Bool) {
    if waitingForConnectivity != waiting { waitingForConnectivity = waiting }
  }

  func shutdown() {
    session.invalidateAndCancel()
    automaticSession.invalidateAndCancel()
  }

  @Published private(set) var statuses: [ModelID: ModelStatus] = [:]

  var allReady: Bool {
    let ids = requiredModels()
    return !ids.isEmpty && ids.allSatisfy { statuses[$0] == .ready }
  }

  func refreshStatuses() async {
    let store = self.store
    let computed = await Task.detached(priority: .utility) {
      var result: [ModelID: ModelStatus] = [:]
      for model in store.descriptors { result[model.id] = store.status(of: model.id) }
      return result
    }.value
    statuses = computed
  }
}

extension ModelDownloader: URLSessionDownloadDelegate {
  nonisolated func urlSession(
    _ session: URLSession, downloadTask: URLSessionDownloadTask,
    didFinishDownloadingTo location: URL
  ) {
    if let response = downloadTask.response as? HTTPURLResponse,
      !(200..<300).contains(response.statusCode)
    {
      Task { @MainActor in
        self.continuation?.resume(
          throwing: ModelDownloadError.transport(
            NSError(
              domain: "http", code: response.statusCode,
              userInfo: [
                NSLocalizedDescriptionKey:
                  String(
                    localized: "models.download.httpStatus",
                    defaultValue: "the server answered \(response.statusCode)",
                    comment:
                      "Reason inside a download failure; the argument is an HTTP status code. Lower case: it is joined into a longer sentence."
                  )
              ])))
        self.continuation = nil
      }
      return
    }
    let staged = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString)
    do {
      try FileManager.default.moveItem(at: location, to: staged)
      Task { @MainActor in
        self.continuation?.resume(returning: staged)
        self.continuation = nil
      }
    } catch {
      Task { @MainActor in
        self.continuation?.resume(throwing: ModelDownloadError.transport(error))
        self.continuation = nil
      }
    }
  }

  nonisolated func urlSession(
    _ session: URLSession, downloadTask: URLSessionDownloadTask,
    didWriteData bytesWritten: Int64,
    totalBytesWritten: Int64,
    totalBytesExpectedToWrite: Int64
  ) {
    let value =
      totalBytesExpectedToWrite > 0
      ? Double(totalBytesWritten) / Double(totalBytesExpectedToWrite) : nil
    Task { @MainActor in
      self.setWaitingForConnectivity(false)
      guard let value, let id = self.current else { return }
      guard Int(value * 100) != Int((self.fraction[id] ?? -1) * 100) else { return }
      self.fraction[id] = value
    }
  }

  nonisolated func urlSession(
    _ session: URLSession, task: URLSessionTask,
    didCompleteWithError error: Error?
  ) {
    Task { @MainActor in self.setWaitingForConnectivity(false) }
    guard let error else { return }
    if (error as NSError).code == NSURLErrorCancelled { return }
    let data =
      (error as NSError)
      .userInfo[NSURLSessionDownloadTaskResumeData] as? Data
    Task { @MainActor in
      if let id = self.current, let data { self.keep(resumeData: data, for: id) }
      self.continuation?.resume(throwing: ModelDownloadError.transport(error))
      self.continuation = nil
    }
  }

  nonisolated func urlSession(
    _ session: URLSession, taskIsWaitingForConnectivity task: URLSessionTask
  ) {
    Task { @MainActor in self.setWaitingForConnectivity(true) }
  }
}

@MainActor
final class ModelClaims {
  static let shared = ModelClaims()

  private var owners: [ModelID: ObjectIdentifier] = [:]

  func claim(_ id: ModelID, by owner: AnyObject) -> Bool {
    let claimant = ObjectIdentifier(owner)
    if let holder = owners[id] { return holder == claimant }
    owners[id] = claimant
    return true
  }

  func release(_ id: ModelID, by owner: AnyObject) {
    if owners[id] == ObjectIdentifier(owner) { owners[id] = nil }
  }

  func isClaimed(_ id: ModelID) -> Bool { owners[id] != nil }
}
