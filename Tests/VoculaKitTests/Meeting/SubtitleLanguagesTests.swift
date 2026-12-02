import Foundation
import Testing

@testable import VoculaKit

@Suite struct SubtitleLanguagesTests {
  private let appleIdentifiers: [String] = [
    "en-IN", "it-CH", "nb", "ko", "ms", "es-CL", "da", "en-CA",
    "es-MX", "en-SG", "fi", "uk", "nl", "es", "zh-HK", "he",
    "de-AT", "ar-AE", "zh-TW", "it", "fr-CA", "vi", "zh", "ru",
    "en-GB", "hi", "es-US", "fr", "ar-SA", "fr-CH", "en-ZA", "th",
    "de-CH", "en-AU", "nl-BE", "de", "fr-BE", "en", "pt", "pl",
    "en-IE", "en-NZ", "sv", "id", "tr", "ja", "pt-PT",
  ]
  private let expectedCollapsedCount = 26

  private func language(_ identifier: String) -> SubtitleLanguage {
    SubtitleLanguage(identifier: identifier)!
  }

  private var collapsed: [SubtitleLanguage] { SubtitleLanguages.collapse(appleIdentifiers) }

  @Test func collapsesTheMeasuredList() {
    #expect(appleIdentifiers.count == 47)
    #expect(appleIdentifiers.filter { $0.hasPrefix("en") }.count == 9)
    let entries = collapsed
    #expect(entries.count == expectedCollapsedCount)
    #expect(Set(entries).count == entries.count)
    #expect(entries.map(\.identifier) == entries.map(\.identifier).sorted())
    #expect(entries.first { $0.code == "en" }?.identifier == "en")
    #expect(entries.first { $0.code == "es" }?.identifier == "es")
    #expect(entries.first { $0.code == "pt" }?.identifier == "pt")
  }

  @Test func ruAndRuRUAreTheSame() {
    let ru = language("ru")
    let ruRU = language("ru-RU")
    #expect(ru == ruRU)
    #expect(Set([ru, ruRU]).count == 1)
    #expect(ru.code == "ru")
    #expect(ru.script == "Cyrl")
    #expect(ruRU.identifier == "ru-RU")
    #expect(language("en") != language("de"))
  }

  @Test func zhTWIsHant() {
    let tw = language("zh-TW")
    #expect(tw.code == "zh")
    #expect(tw.script == "Hant")
    #expect(tw == language("zh-HK"))
    #expect(tw != language("zh"))
    #expect(language("zh").script == "Hans")
    #expect(SubtitleLanguage(identifier: "") == nil)
  }

  @Test func chineseStaysTwoAndIsNamedByScript() {
    let entries = collapsed
    let chinese = entries.filter { $0.code == "zh" }
    #expect(chinese.map(\.script).sorted() == ["Hans", "Hant"])
    let english = Locale(identifier: "en")
    let names = chinese.map { SubtitleLanguages.name(of: $0, among: entries, locale: english) }
    #expect(Set(names).count == 2)
    #expect(names.contains { $0.contains("Simplified") })
    #expect(names.contains { $0.contains("Traditional") })
  }

  @Test func aLanguageIsNamedWithoutItsScriptWhenAlone() {
    let english = Locale(identifier: "en")
    #expect(
      SubtitleLanguages.name(of: language("ru"), among: collapsed, locale: english) == "Russian")
    let zh = language("zh-TW")
    #expect(SubtitleLanguages.name(of: zh, among: [zh], locale: english) == "Chinese")
  }

  @Test func tiesBreakLexicographically() {
    #expect(SubtitleLanguages.collapse(["zh-TW", "zh-HK"]).map(\.identifier) == ["zh-HK"])
    #expect(SubtitleLanguages.collapse(["ar-SA", "ar-AE"]).map(\.identifier) == ["ar-AE"])
    #expect(SubtitleLanguages.collapse(["en-GB", "en", "en-AU"]).map(\.identifier) == ["en"])
  }

  @Test func sourcesAreParakeetLanguages() {
    let sources = SubtitleLanguages.sources(collapsed)
    #expect(
      sources.map(\.identifier) == [
        "da", "de", "en", "es", "fi", "fr", "it", "nl", "pl", "pt", "ru", "sv", "uk",
      ])
    #expect(sources.allSatisfy { EngineLanguages.parakeetCodes.contains($0.code) })
  }

  @Test func detectableExcludesFive() {
    let detectable = SubtitleLanguages.detectable
    #expect(detectable.count == EngineLanguages.parakeetCodes.count - 5)
    #expect(detectable.isDisjoint(with: ["et", "lt", "lv", "mt", "sl"]))
    #expect(detectable.isSubset(of: EngineLanguages.parakeetCodes))
  }

  @Test func defaultTargetFollowsPreferredLanguages() {
    let target = SubtitleLanguages.defaultTarget(preferred: ["en-GB", "ru-RU"], among: collapsed)
    #expect(target?.identifier == "ru")
    let skipsUnlisted = SubtitleLanguages.defaultTarget(
      preferred: ["be-BY", "de-AT"], among: collapsed)
    #expect(skipsUnlisted?.identifier == "de")
  }

  @Test func defaultTargetIsDontTranslateForEnglishOnly() {
    #expect(
      SubtitleLanguages.defaultTarget(preferred: ["en-US", "en-GB"], among: collapsed) == nil)
    #expect(SubtitleLanguages.defaultTarget(preferred: [], among: collapsed) == nil)
  }

  @Test func detectionFallbacks() {
    let long = 30
    #expect(SubtitleLanguages.detected("de", length: long, last: "fr") == "de")
    #expect(SubtitleLanguages.detected("de", length: long - 1, last: "fr") == "fr")
    #expect(SubtitleLanguages.detected(nil, length: long, last: "fr") == "fr")
    #expect(SubtitleLanguages.detected("und", length: long, last: "fr") == "fr")
    #expect(SubtitleLanguages.detected(nil, length: long, last: nil) == "en")
    #expect(SubtitleLanguages.detected("de", length: 5, last: nil) == "en")
  }

  @Test func aDetectedCodeMapsToTheCollapsedEntry() {
    let among = SubtitleLanguages.collapse(["pt-PT", "en-GB", "ru"])
    #expect(
      SubtitleLanguages.effectiveSource(.detect, detected: "pt", among: among).identifier == "pt-PT"
    )
    #expect(
      SubtitleLanguages.effectiveSource(.detect, detected: nil, among: among).identifier == "en-GB")
    #expect(
      SubtitleLanguages.effectiveSource(.language(language("ru-RU")), detected: "pt", among: among)
        .identifier == "ru")
  }

  @Test func outcomes() {
    let en = language("en")
    let ru = language("ru")
    for status in [SubtitleAvailability.installed, .supported, .unsupported] {
      #expect(SubtitleLanguages.outcome(source: en, target: nil, status: status) == .original)
      #expect(
        SubtitleLanguages.outcome(source: en, target: language("en-GB"), status: status)
          == .original)
    }
    #expect(SubtitleLanguages.outcome(source: en, target: ru, status: .installed) == .translate)
    #expect(SubtitleLanguages.outcome(source: en, target: ru, status: .supported) == .notDownloaded)
    #expect(SubtitleLanguages.outcome(source: en, target: ru, status: .unsupported) == .unsupported)
  }

  @Test func aPromptOnlyForAPickedSupportedPair() {
    let choice = SubtitleChoice(source: .language(language("de")), target: language("ru"))
    let pair = SubtitleLanguages.promptPair(for: choice, status: .supported, picked: true)
    #expect(pair?.source.identifier == "de")
    #expect(pair?.target.identifier == "ru")
    #expect(SubtitleLanguages.promptPair(for: choice, status: .supported, picked: false) == nil)
    #expect(SubtitleLanguages.promptPair(for: choice, status: .installed, picked: true) == nil)
    #expect(SubtitleLanguages.promptPair(for: choice, status: .unsupported, picked: true) == nil)
    let none = SubtitleChoice(source: .language(language("de")), target: nil)
    #expect(SubtitleLanguages.promptPair(for: none, status: .supported, picked: true) == nil)
  }

  @Test func promptPairUsesEnglishForDetect() {
    let choice = SubtitleChoice(source: .detect, target: language("ja"))
    let pair = SubtitleLanguages.promptPair(for: choice, status: .supported, picked: true)
    #expect(pair == SubtitlePair(source: SubtitleLanguages.english, target: language("ja")))
  }

  @Test func aChoiceRoundTrips() {
    let entries = collapsed
    let choices = [
      SubtitleChoice(source: .language(language("ru")), target: language("zh-HK")),
      SubtitleChoice(source: .detect, target: nil),
      SubtitleChoice(source: .language(language("en")), target: language("zh")),
    ]
    for choice in choices {
      let decoded = SubtitleLanguages.decode(
        source: SubtitleLanguages.encode(source: choice.source),
        target: SubtitleLanguages.encode(target: choice.target), among: entries,
        preferred: ["de"])
      #expect(decoded == choice)
      #expect(decoded.target?.identifier == choice.target?.identifier)
    }
    let regional = SubtitleLanguages.decode(
      source: "ru-RU", target: "zh-TW", among: entries, preferred: [])
    #expect(regional.source == .language(language("ru")))
    #expect(regional.target?.identifier == "zh-HK")
  }

  @Test func aStoredChoiceIsCodeAndScript() {
    #expect(SubtitleLanguages.encode(source: .language(language("pt-BR"))) == "pt-Latn")
    #expect(SubtitleLanguages.encode(target: language("pt-PT")) == "pt-Latn")
    #expect(SubtitleLanguages.encode(target: language("pt")) == "pt-Latn")
    #expect(SubtitleLanguages.encode(target: language("zh-TW")) == "zh-Hant")
    #expect(SubtitleLanguages.encode(target: language("zh-HK")) == "zh-Hant")
    #expect(SubtitleLanguages.encode(target: language("zh")) == "zh-Hans")
    #expect(SubtitleLanguages.encode(source: .detect) == "detect")
    #expect(SubtitleLanguages.encode(target: nil) == "none")
  }

  @Test func aStoredChoiceNeverChangesThroughADecode() {
    let entries = collapsed
    let spoken =
      ["detect", "pt-Latn", "ru-Cyrl"]
      + SubtitleLanguages.sources(entries).map { SubtitleLanguages.encode(source: .language($0)) }
    for source in spoken {
      let decoded = SubtitleLanguages.decode(
        source: source, target: "none", among: entries, preferred: [])
      #expect(SubtitleLanguages.encode(source: decoded.source) == source)
    }
    let written =
      ["none", "pt-Latn", "zh-Hans", "zh-Hant"]
      + entries.map { SubtitleLanguages.encode(target: $0) }
    for target in written {
      let decoded = SubtitleLanguages.decode(
        source: "detect", target: target, among: entries, preferred: [])
      #expect(SubtitleLanguages.encode(target: decoded.target) == target)
    }
    for variant in ["pt-BR", "pt-PT", "zh-TW", "zh-HK", "zh-CN"] {
      let decoded = SubtitleLanguages.decode(
        source: "detect", target: variant, among: entries, preferred: [])
      let canonical = SubtitleLanguages.encode(target: decoded.target)
      #expect(canonical == SubtitleLanguages.encode(target: language(variant)))
      let again = SubtitleLanguages.decode(
        source: "detect", target: canonical, among: entries, preferred: [])
      #expect(again == decoded)
      #expect(again.target?.identifier == decoded.target?.identifier)
    }
  }

  @Test func anUnresolvedDefaultIsNotPersistedAsDontTranslate() {
    let entries = collapsed
    let unresolved = SubtitleLanguages.decode(
      source: nil, target: nil, among: entries, preferred: ["en-US"])
    #expect(unresolved.target == nil)
    let pickedSource = SubtitleLanguages.encode(source: .language(language("de")))
    let later = SubtitleLanguages.decode(
      source: pickedSource, target: nil, among: entries, preferred: ["en-US", "ru-RU"])
    #expect(later.source == .language(language("de")))
    #expect(later.target?.identifier == "ru")
    let dontTranslate = SubtitleLanguages.decode(
      source: pickedSource, target: SubtitleLanguages.encode(target: nil), among: entries,
      preferred: ["ru-RU"])
    #expect(dontTranslate.target == nil)
  }

  @Test func aDefaultAppearsOnceALanguageIsAdded() {
    let withoutRussian = collapsed.filter { $0.code != "ru" }
    let unlisted = SubtitleLanguages.decode(
      source: nil, target: nil, among: withoutRussian, preferred: ["ru-RU"])
    #expect(unlisted.target == nil)
    let listed = SubtitleLanguages.decode(
      source: nil, target: nil, among: collapsed, preferred: ["ru-RU"])
    #expect(listed.target?.identifier == "ru")
    let englishOnly = SubtitleLanguages.decode(
      source: nil, target: nil, among: collapsed, preferred: ["en-US"])
    #expect(englishOnly.target == nil)
    let added = SubtitleLanguages.decode(
      source: nil, target: nil, among: collapsed, preferred: ["en-US", "fr-FR"])
    #expect(added.target?.identifier == "fr")
  }

  @Test func aStaleStoredChoiceFallsBack() {
    let entries = collapsed
    let stale = SubtitleLanguages.decode(
      source: "ja", target: "xx", among: entries, preferred: ["en-US", "pl-PL"])
    #expect(stale.source == .language(SubtitleLanguages.english))
    #expect(stale.target?.identifier == "pl")
    let missing = SubtitleLanguages.decode(
      source: nil, target: nil, among: entries, preferred: ["ru"])
    #expect(missing.source == .language(SubtitleLanguages.english))
    #expect(missing.target?.identifier == "ru")
    let unreadable = SubtitleLanguages.decode(
      source: "", target: "", among: entries, preferred: [])
    #expect(unreadable.source == .language(SubtitleLanguages.english))
    #expect(unreadable.target == nil)
  }
}
