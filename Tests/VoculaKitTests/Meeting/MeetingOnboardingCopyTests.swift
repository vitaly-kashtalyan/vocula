import Testing

@testable import VoculaKit

@Suite struct MeetingOnboardingCopyTests {
  @Test func theMicrophoneLinesNameMeetings() {
    #expect(
      OnboardingModel.text(forKey: "onboarding.microphone.explanation.granted")
        == "Switched on only while you dictate or record a meeting. The rest of the time it stays off."
    )
    #expect(
      OnboardingModel.text(forKey: "onboarding.microphone.explanation.willAsk")
        == "Switched on only while you dictate or record a meeting. macOS shows this dialog once per install: if you dismiss it, the app cannot ask again."
    )
  }
}
