// Workaround: TranslationSession is not Sendable; this actor keeps every session and none leaves it.
@preconcurrency import Translation
import VoculaKit

actor SubtitleTranslator {
  private struct Pair: Hashable {
    let source: SubtitleLanguage
    let target: SubtitleLanguage
  }

  private var sessions: [Pair: TranslationSession] = [:]

  func translate(_ text: String, from source: SubtitleLanguage, to target: SubtitleLanguage)
    async throws -> String
  {
    let pair = Pair(source: source, target: target)
    let session =
      sessions[pair]
      ?? TranslationSession(installedSource: Self.language(source), target: Self.language(target))
    sessions[pair] = session
    return try await session.translate(text).targetText
  }

  func status(from source: SubtitleLanguage, to target: SubtitleLanguage) async
    -> SubtitleAvailability
  {
    let status = await LanguageAvailability().status(
      from: Self.language(source), to: Self.language(target))
    switch status {
    case .installed: return .installed
    case .supported: return .supported
    case .unsupported: return .unsupported
    @unknown default: return .unsupported
    }
  }

  func discard(from source: SubtitleLanguage, to target: SubtitleLanguage) {
    sessions.removeValue(forKey: Pair(source: source, target: target))?.cancel()
  }

  func discardAll() {
    sessions.values.forEach { $0.cancel() }
    sessions = [:]
  }

  static func identifiers() async -> [String] {
    await LanguageAvailability().supportedLanguages.map(\.minimalIdentifier)
  }

  private static func language(_ language: SubtitleLanguage) -> Locale.Language {
    Locale.Language(identifier: language.identifier)
  }
}
