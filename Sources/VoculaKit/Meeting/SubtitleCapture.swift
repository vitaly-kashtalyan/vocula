import Foundation

public protocol PausableTrackSource: MeetingTrackSource {
  func pause() async
  func resume() async throws
}

public enum SubtitleTrouble: CaseIterable, Equatable, Sendable {
  case waitingForPermission, nothingDelivered, nothingHeardYet
}

public actor SubtitleCapture {
  public struct Dependencies: Sendable {
    public var makeSource: @Sendable () -> any PausableTrackSource
    public var isNeeded: @Sendable () async -> Bool
    public var dictationActive: @Sendable () async -> Bool
    public var now: @Sendable () -> UInt64
    public var sleep: @Sendable (Duration) async throws -> Void
    public var publish: @Sendable (SubtitleTrouble?) async -> Void
    public var failed: @Sendable (_ code: Int) async -> Void

    public init(
      makeSource: @escaping @Sendable () -> any PausableTrackSource,
      isNeeded: @escaping @Sendable () async -> Bool,
      dictationActive: @escaping @Sendable () async -> Bool,
      now: @escaping @Sendable () -> UInt64,
      sleep: @escaping @Sendable (Duration) async throws -> Void,
      publish: @escaping @Sendable (SubtitleTrouble?) async -> Void,
      failed: @escaping @Sendable (_ code: Int) async -> Void
    ) {
      self.makeSource = makeSource
      self.isNeeded = isNeeded
      self.dictationActive = dictationActive
      self.now = now
      self.sleep = sleep
      self.publish = publish
      self.failed = failed
    }
  }

  private enum Phase { case closed, opening, running, paused }

  private final class Hearing: @unchecked Sendable {
    private let lock = NSLock()
    private var current: (any PausableTrackSource)?
    private var silentSamples = 0
    private var sound = false

    var source: (any PausableTrackSource)? {
      get { lock.withLock { current } }
      set { lock.withLock { current = newValue } }
    }

    var nothingYet: Bool {
      lock.withLock {
        !sound && silentSamples >= SubtitleCapture.silentSeconds * MeetingRecording.sampleRate
      }
    }

    func drain() -> [MeetingRun] {
      guard let drained = source?.drain() else { return [] }
      let audible = drained.peak >= MeetingTrack.system.soundFloor
      lock.withLock {
        if audible { sound = true }
        if !sound { silentSamples += drained.runs.reduce(0) { $0 + $1.samples.count } }
      }
      return drained.runs
    }
  }

  static let cadence: Duration = .milliseconds(500)
  static let silentSeconds = 60
  private static let pauseAfter = HostTime.nanos(10)
  private static let stalledAfter = HostTime.nanos(10)
  private static let permissionLimit = HostTime.nanos(15)
  private static let reopenAfter = HostTime.nanos(60)

  private let deps: Dependencies
  private let hearing = Hearing()
  private var phase = Phase.closed
  private var opening: Task<Void, Never>?
  private var openedAt: UInt64?
  private var neededAt: UInt64 = 0
  private var delivered: (count: Int, at: UInt64) = (0, 0)
  private var trouble: SubtitleTrouble?

  public init(_ dependencies: Dependencies) { deps = dependencies }

  public nonisolated func drain() -> [MeetingRun] { hearing.drain() }

  public func run() async {
    while !Task.isCancelled {
      if !(await deps.dictationActive()) { await tick() }
      do { try await deps.sleep(Self.cadence) } catch { break }
    }
    await close()
  }

  private func tick() async {
    let needed = await deps.isNeeded()
    let now = deps.now()
    if needed { neededAt = now }
    switch phase {
    case .closed:
      if let openedAt {
        if needed, HostTime.elapsed(from: openedAt, to: now) >= Self.reopenAfter { open(at: now) }
      } else {
        open(at: now)
      }
    case .opening:
      break
    case .paused:
      if needed { await resume() }
    case .running:
      await watch(at: now)
    }
    await show(trouble(at: now))
  }

  private func open(at now: UInt64) {
    let source = deps.makeSource()
    hearing.source = source
    phase = .opening
    openedAt = now
    opening = Task {
      do {
        try await source.start()
        started(source)
      } catch {
        await failed(error, source)
      }
    }
  }

  private func started(_ source: any PausableTrackSource) {
    guard phase == .opening else { return }
    let now = deps.now()
    phase = .running
    neededAt = now
    delivered = (source.callbacks, now)
  }

  private func failed(_ error: any Error, _ source: any PausableTrackSource) async {
    guard phase == .opening else { return }
    phase = .closed
    hearing.source = nil
    source.stop()
    await source.finished()
    await deps.failed(SubtitleFailures.code(of: error))
  }

  private func watch(at now: UInt64) async {
    guard let source = hearing.source else { return }
    let count = source.callbacks
    if count != delivered.count { delivered = (count, now) }
    if HostTime.elapsed(from: neededAt, to: now) >= Self.pauseAfter {
      phase = .paused
      await source.pause()
    } else if HostTime.elapsed(from: delivered.at, to: now) >= Self.stalledAfter {
      await close()
      await deps.failed(0)
    }
  }

  private func resume() async {
    guard let source = hearing.source else { return }
    do {
      try await source.resume()
      phase = .running
      delivered = (source.callbacks, deps.now())
    } catch {
      await close()
      await deps.failed(SubtitleFailures.code(of: error))
    }
  }

  private func close() async {
    phase = .closed
    guard let source = hearing.source else { return }
    hearing.source = nil
    source.stop()
    await opening?.value
    await source.finished()
  }

  private func trouble(at now: UInt64) -> SubtitleTrouble? {
    switch phase {
    case .closed:
      return .nothingDelivered
    case .opening:
      let waited = HostTime.elapsed(from: openedAt ?? now, to: now)
      return waited >= Self.permissionLimit ? .waitingForPermission : nil
    case .running, .paused:
      return hearing.nothingYet ? .nothingHeardYet : nil
    }
  }

  private func show(_ trouble: SubtitleTrouble?) async {
    guard trouble != self.trouble else { return }
    self.trouble = trouble
    await deps.publish(trouble)
  }
}
