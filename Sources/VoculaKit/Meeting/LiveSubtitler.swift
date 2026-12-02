import Foundation

public enum SubtitleMarker: Equatable, Sendable {
  case notDownloaded, unsupported, couldNotTranslate
}

public struct SubtitleLine: Equatable, Sendable, Identifiable {
  public let id: Int
  public let text: String
  public let marker: SubtitleMarker?

  public init(id: Int, text: String, marker: SubtitleMarker?) {
    self.id = id
    self.text = text
    self.marker = marker
  }
}

public enum SubtitleUpdate: Equatable, Sendable {
  case line(SubtitleLine)
  case pending(Bool)
  case status(SubtitleStatus?)
  case needsTranslationLanguage(Bool)
}

public actor LiveSubtitler {
  public struct Dependencies: Sendable {
    public var drain: @Sendable () -> [MeetingRun]
    public var loadRecognizer: @Sendable () async throws -> any MeetingRecognizing
    public var translate:
      @Sendable (String, SubtitleLanguage, SubtitleLanguage) async throws -> String
    public var discard: @Sendable (SubtitleLanguage, SubtitleLanguage) async -> Void
    public var status: @Sendable (SubtitleLanguage, SubtitleLanguage) async -> SubtitleAvailability?
    public var detect: @Sendable (String) -> String?
    public var dictationActive: @Sendable () async -> Bool
    public var languages: [SubtitleLanguage]
    public var sleep: @Sendable (Duration) async throws -> Void
    public var publish: @Sendable (SubtitleUpdate) async -> Void
    public var log: @Sendable () async -> DiagnosticLog?

    public init(
      drain: @escaping @Sendable () -> [MeetingRun],
      loadRecognizer: @escaping @Sendable () async throws -> any MeetingRecognizing,
      translate:
        @escaping @Sendable (String, SubtitleLanguage, SubtitleLanguage) async throws -> String,
      discard: @escaping @Sendable (SubtitleLanguage, SubtitleLanguage) async -> Void,
      status:
        @escaping @Sendable (SubtitleLanguage, SubtitleLanguage) async -> SubtitleAvailability?,
      detect: @escaping @Sendable (String) -> String?,
      dictationActive: @escaping @Sendable () async -> Bool,
      languages: [SubtitleLanguage],
      sleep: @escaping @Sendable (Duration) async throws -> Void,
      publish: @escaping @Sendable (SubtitleUpdate) async -> Void,
      log: @escaping @Sendable () async -> DiagnosticLog?
    ) {
      self.drain = drain
      self.loadRecognizer = loadRecognizer
      self.translate = translate
      self.discard = discard
      self.status = status
      self.detect = detect
      self.dictationActive = dictationActive
      self.languages = languages
      self.sleep = sleep
      self.publish = publish
      self.log = log
    }
  }

  private struct Pair: Hashable {
    let source: SubtitleLanguage
    let target: SubtitleLanguage
  }

  private static let cadence: Duration = .milliseconds(300)
  private static let statusBound: Duration = .seconds(1)
  private static let translationBound: Duration = .seconds(3)

  private let deps: Dependencies
  private var choice: SubtitleChoice
  private var audio = SubtitleAudio()
  private var failures = SubtitleFailures()
  private var status: SubtitleStatus?
  private var pending = false
  private var nextLine = 0
  private var lastDetected: String?
  private var lastStatus: [Pair: SubtitleAvailability] = [:]

  public init(_ dependencies: Dependencies, choice: SubtitleChoice) {
    deps = dependencies
    self.choice = choice
  }

  public func choose(_ choice: SubtitleChoice) {
    self.choice = choice
  }

  public func run() async {
    guard await yielded() else { return }
    let recognizer: any MeetingRecognizing
    do { recognizer = try await deps.loadRecognizer() } catch {
      guard !Task.isCancelled else { return }
      await failed(.load, code: SubtitleFailures.code(of: error))
      await show(.modelFailed)
      return
    }
    guard await yielded() else { return }
    _ = deps.drain()
    while !Task.isCancelled {
      do { try await deps.sleep(Self.cadence) } catch { return }
      guard !(await deps.dictationActive()) else { continue }
      audio.append(deps.drain())
      if audio.isInaudible {
        audio.empty()
        await setPending(false)
      } else if audio.canRecognise {
        await pass(recognizer)
      }
    }
  }

  private func yielded() async -> Bool {
    while await deps.dictationActive() {
      do { try await deps.sleep(Self.cadence) } catch { return false }
    }
    return !Task.isCancelled
  }

  private func pass(_ recognizer: any MeetingRecognizing) async {
    let boosted = audio.boosted()
    let words: [TimedText]
    do { words = try await recognizer.recognize(boosted, languages: .default) } catch {
      guard !Task.isCancelled else { return }
      audio.empty()
      failures.passFailed()
      await failed(.recognize, code: SubtitleFailures.code(of: error))
      await setPending(false)
      if failures.cannotRecognise { await show(.cannotRecognise) }
      return
    }
    failures.passSucceeded()
    await show(nil)
    let cut = SubtitleCut(
      words: words, duration: audio.duration, quietTail: SubtitleAudio.quietTail(boosted))
    audio.drop(seconds: cut.dropSeconds)
    if let text = cut.committed { await commit(text) }
    await setPending(cut.pending)
  }

  private func commit(_ text: String) async {
    guard await yielded(), let (shown, marker) = await rendered(text, choice: choice) else {
      return
    }
    let line = SubtitleLine(id: nextLine, text: shown, marker: marker)
    nextLine += 1
    await deps.publish(.line(line))
  }

  private func rendered(_ text: String, choice: SubtitleChoice) async
    -> (String, SubtitleMarker?)?
  {
    let source = SubtitleLanguages.effectiveSource(
      choice.source, detected: detected(text, for: choice.source), among: deps.languages)
    guard let target = choice.target, target != source else {
      await deps.publish(.needsTranslationLanguage(false))
      return (text, nil)
    }
    let pair = Pair(source: source, target: target)
    let status = await availability(of: pair)
    await deps.publish(.needsTranslationLanguage(status == .supported))
    guard let status else { return (text, .couldNotTranslate) }
    switch SubtitleLanguages.outcome(source: source, target: target, status: status) {
    case .original: return (text, nil)
    case .translate: return await translation(of: text, pair)
    case .notDownloaded: return (text, .notDownloaded)
    case .unsupported: return (text, .unsupported)
    }
  }

  private func detected(_ text: String, for source: SubtitleSourceChoice) -> String? {
    guard source == .detect else { return nil }
    let code = SubtitleLanguages.detected(deps.detect(text), length: text.count, last: lastDetected)
    lastDetected = code
    return code
  }

  private func availability(of pair: Pair) async -> SubtitleAvailability? {
    let status = deps.status
    let read = Task { await status(pair.source, pair.target) }
    guard await MeetingBound.wait(for: read, atMost: Self.statusBound, sleep: deps.sleep) else {
      read.cancel()
      return lastStatus[pair]
    }
    let answer = await read.value
    lastStatus[pair] = answer
    return answer
  }

  private func translation(of text: String, _ pair: Pair) async -> (String, SubtitleMarker?)? {
    let translate = deps.translate
    let work = Task { () -> Result<String, any Error> in
      do { return .success(try await translate(text, pair.source, pair.target)) } catch {
        return .failure(error)
      }
    }
    let code: Int
    if await MeetingBound.wait(for: work, atMost: Self.translationBound, sleep: deps.sleep) {
      switch await work.value {
      case .success(let translated): return (translated, nil)
      case .failure(let error):
        code = SubtitleFailures.code(of: error)
      }
    } else {
      work.cancel()
      code = 0
    }
    guard !Task.isCancelled else { return nil }
    await deps.discard(pair.source, pair.target)
    await failed(.translate, code: code)
    return (text, .couldNotTranslate)
  }

  private func setPending(_ pending: Bool) async {
    guard pending != self.pending else { return }
    self.pending = pending
    await deps.publish(.pending(pending))
  }

  private func show(_ status: SubtitleStatus?) async {
    guard status != self.status else { return }
    self.status = status
    await deps.publish(.status(status))
  }

  private func failed(_ kind: SubtitleFailures.Kind, code: Int) async {
    guard failures.shouldLog(kind) else { return }
    await deps.log()?.record("subtitles.failed", "step=\(kind.rawValue) code=\(code)")
  }
}
