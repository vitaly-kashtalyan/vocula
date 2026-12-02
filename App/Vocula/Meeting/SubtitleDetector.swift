import NaturalLanguage
import VoculaKit

enum SubtitleDetector {
  static func detect(_ text: String) -> String? {
    let recognizer = NLLanguageRecognizer()
    recognizer.languageConstraints = SubtitleLanguages.detectable.map(NLLanguage.init(rawValue:))
    recognizer.processString(text)
    return recognizer.dominantLanguage?.rawValue
  }
}
