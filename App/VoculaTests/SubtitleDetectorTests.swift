import Testing

@testable import Vocula
@testable import VoculaKit

@Suite struct SubtitleDetectorTests {
  @Test func detectsEnglish() {
    #expect(SubtitleDetector.detect("We should ship the new release on Friday") == "en")
  }

  @Test func detectsGerman() {
    #expect(SubtitleDetector.detect("Wir liefern die neue Version am Freitag.") == "de")
  }

  @Test(arguments: [
    "Tere hommikust, kas me saame koosolekut nüüd alustada?",
    "Labas rytas, ar galime dabar pradėti susitikimą?",
    "Labrīt, vai mēs tagad varam sākt sanāksmi?",
    "L-għodwa t-tajba, nistgħu nibdew il-laqgħa issa?",
    "Dobro jutro, ali lahko zdaj začnemo sestanek?",
  ])
  func neverAnswersAnUndetectableLanguage(sentence: String) {
    let answer = SubtitleDetector.detect(sentence) ?? "und"
    #expect(answer == "und" || SubtitleLanguages.detectable.contains(answer))
  }
}
