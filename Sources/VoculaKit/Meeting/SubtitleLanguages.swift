import Foundation

public struct SubtitleLanguage: Hashable, Sendable {
  public let code: String
  public let script: String
  public let identifier: String

  public init?(identifier: String) {
    let language = Locale.Language(identifier: identifier)
    let maximal = Locale.Language(identifier: language.maximalIdentifier)
    guard let code = language.languageCode?.identifier, let script = maximal.script?.identifier
    else { return nil }
    self.code = code
    self.script = script
    self.identifier = identifier
  }

  public static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.code == rhs.code && lhs.script == rhs.script
  }

  public func hash(into hasher: inout Hasher) {
    hasher.combine(code)
    hasher.combine(script)
  }
}

public enum SubtitleAvailability: Sendable {
  case installed, supported, unsupported
}

public enum SubtitleOutcome: Equatable, Sendable {
  case original, translate, notDownloaded, unsupported
}

public enum SubtitleSourceChoice: Hashable, Sendable {
  case language(SubtitleLanguage)
  case detect
}

public struct SubtitleChoice: Equatable, Sendable {
  public var source: SubtitleSourceChoice
  public var target: SubtitleLanguage?

  public init(source: SubtitleSourceChoice, target: SubtitleLanguage?) {
    self.source = source
    self.target = target
  }
}

public struct SubtitlePair: Hashable, Sendable {
  private static let availabilityBound: Duration = .seconds(1)

  public let source: SubtitleLanguage
  public let target: SubtitleLanguage

  public init(source: SubtitleLanguage, target: SubtitleLanguage) {
    self.source = source
    self.target = target
  }

  public func availability(
    reading status:
      @escaping @Sendable (SubtitleLanguage, SubtitleLanguage) async -> SubtitleAvailability?,
    sleep: @escaping @Sendable (Duration) async throws -> Void,
    otherwise fallback: SubtitleAvailability? = nil
  ) async -> SubtitleAvailability? {
    let (source, target) = (source, target)
    let read = Task { await status(source, target) }
    guard await MeetingBound.wait(for: read, atMost: Self.availabilityBound, sleep: sleep) else {
      read.cancel()
      return fallback
    }
    return await read.value
  }
}

public enum SubtitleLanguages {
  public static let english = SubtitleLanguage(identifier: "en")!
  public static let undetectable: Set<String> = ["et", "lt", "lv", "mt", "sl"]
  public static let detectable = EngineLanguages.parakeetCodes.subtracting(undetectable)
  private static let detectStored = "detect"
  private static let noneStored = "none"
  private static let shortestDetectable = 30

  public static func collapse(_ identifiers: [String]) -> [SubtitleLanguage] {
    let grouped = Dictionary(grouping: identifiers.compactMap(SubtitleLanguage.init), by: { $0 })
    return grouped.values
      .compactMap { members in
        members.min { ($0.identifier.count, $0.identifier) < ($1.identifier.count, $1.identifier) }
      }
      .sorted { $0.identifier < $1.identifier }
  }

  public static func sources(_ languages: [SubtitleLanguage]) -> [SubtitleLanguage] {
    languages.filter { EngineLanguages.parakeetCodes.contains($0.code) }
  }

  public static func name(
    of language: SubtitleLanguage, among languages: [SubtitleLanguage], locale: Locale
  ) -> String {
    let shared = languages.filter { $0.code == language.code }.count > 1
    let name =
      shared
      ? locale.localizedString(forIdentifier: stored(language))
      : locale.localizedString(forLanguageCode: language.code)
    return name ?? language.identifier
  }

  public static func defaultTarget(preferred: [String], among languages: [SubtitleLanguage])
    -> SubtitleLanguage?
  {
    for identifier in preferred {
      guard let wanted = SubtitleLanguage(identifier: identifier), wanted.code != english.code
      else { continue }
      if let entry = languages.first(where: { $0 == wanted }) { return entry }
    }
    return nil
  }

  public static func detected(_ answer: String?, length: Int, last: String?) -> String {
    guard let answer, answer != "und", length >= shortestDetectable else {
      return last ?? english.code
    }
    return answer
  }

  public static func effectiveSource(
    _ choice: SubtitleSourceChoice, detected: String?, among languages: [SubtitleLanguage]
  ) -> SubtitleLanguage {
    let wanted: SubtitleLanguage
    switch choice {
    case .language(let language): wanted = language
    case .detect: wanted = detected.flatMap(SubtitleLanguage.init) ?? english
    }
    return languages.first { $0 == wanted } ?? wanted
  }

  public static func outcome(
    source: SubtitleLanguage, target: SubtitleLanguage?, status: SubtitleAvailability
  ) -> SubtitleOutcome {
    guard let target, target != source else { return .original }
    switch status {
    case .installed: return .translate
    case .supported: return .notDownloaded
    case .unsupported: return .unsupported
    }
  }

  public static func promptPair(
    for choice: SubtitleChoice, status: SubtitleAvailability, picked: Bool
  ) -> SubtitlePair? {
    guard picked, status == .supported, let target = choice.target else { return nil }
    switch choice.source {
    case .language(let source): return SubtitlePair(source: source, target: target)
    case .detect: return SubtitlePair(source: english, target: target)
    }
  }

  public static func encode(source: SubtitleSourceChoice) -> String {
    switch source {
    case .language(let language): stored(language)
    case .detect: detectStored
    }
  }

  public static func encode(target: SubtitleLanguage?) -> String {
    target.map(stored) ?? noneStored
  }

  private static func stored(_ language: SubtitleLanguage) -> String {
    "\(language.code)-\(language.script)"
  }

  public static func decode(
    source: String?, target: String?, among languages: [SubtitleLanguage], preferred: [String]
  ) -> SubtitleChoice {
    let sourceChoice: SubtitleSourceChoice
    if source == detectStored {
      sourceChoice = .detect
    } else {
      let stored = source.flatMap(SubtitleLanguage.init)
      sourceChoice = .language(sources(languages).first { $0 == stored } ?? english)
    }
    if target == noneStored { return SubtitleChoice(source: sourceChoice, target: nil) }
    let stored = target.flatMap(SubtitleLanguage.init)
    let entry =
      languages.first { $0 == stored } ?? defaultTarget(preferred: preferred, among: languages)
    return SubtitleChoice(source: sourceChoice, target: entry)
  }
}
