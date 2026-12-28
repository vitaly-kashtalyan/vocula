import Foundation
import Testing

@testable import Vocula
@testable import VoculaKit

@Suite struct MeetingCopyTests {
  static let lines: [LocalizedStringResource] =
    [
      MenuCopy.recordMeeting, MenuCopy.stopMeeting, MenuCopy.dismissMeetingNotice,
      MenuCopy.meetingItemLabel(.recording), MenuCopy.meetingItemLabel(.idle),
      MenuCopy.meetingSince(Date(timeIntervalSince1970: 1_000)),
    ]
    + MeetingWarning.allCases.map(MenuCopy.meetingWarning)
    + MeetingNotice.allCases.map(MenuCopy.meetingNotice)
    + [
      MenuCopy.copyTranscript, MenuCopy.copyIncludesMe, MenuCopy.meetingSpeakerMe,
      MenuCopy.meetingSpeakerOthers,
      MenuCopy.meetingSpeakerNumbered(7),
      MenuCopy.meetingTranscribing(40), MenuCopy.transcriptUnreadable,
      MenuCopy.meetingItemLabel(.transcribing),
    ]
    + MenuCopy.meetingTranscription(.finished(transcribed: 1, failed: 1))
    + [
      MenuCopy.meetingsSection, MenuCopy.meetingsReading, MenuCopy.meetingsEmpty,
      MenuCopy.meetingStatusTranscribed, MenuCopy.meetingStatusWaiting,
      MenuCopy.meetingStatusRecording, MenuCopy.meetingPinned, MenuCopy.meetingOpen,
      MenuCopy.meetingRename, MenuCopy.meetingPin, MenuCopy.meetingUnpin, MenuCopy.meetingExport,
      MenuCopy.meetingCopy, MenuCopy.meetingDelete, MenuCopy.meetingActions(for: "Sync"),
      MenuCopy.meetingRenameTitle, MenuCopy.meetingRenameSave, MenuCopy.meetingRenameField,
      MenuCopy.meetingDeleteTitle, MenuCopy.meetingDeleteMessage, MenuCopy.meetingsDeleteWaits,
      MenuCopy.meetingSheetClose, MenuCopy.meetingsListFailed, MenuCopy.meetingNotSaved,
      MenuCopy.meetingExportFailed,
    ]
    + [
      MenuCopy.liveSubtitles, MenuCopy.subtitlesTitle, MenuCopy.subtitlesTextSmaller,
      MenuCopy.subtitlesTextLarger, MenuCopy.subtitlesNewLines,
      MenuCopy.subtitlesSourceLabel, MenuCopy.subtitlesDetect, MenuCopy.subtitlesTargetLabel,
      MenuCopy.subtitlesDontTranslate, MenuCopy.subtitlesEmpty, MenuCopy.downloading(0.42),
      MenuCopy.subtitlesWaitingForNetwork, MenuCopy.subtitlesDownloadFailed,
      MenuCopy.subtitlesModelFailed, MenuCopy.subtitlesCannotRecognise,
      MenuCopy.subtitlesNeedsLanguage, MenuCopy.subtitlesDownloadLanguage,
      MenuCopy.subtitlesNotDownloaded,
      MenuCopy.subtitlesUnsupported, MenuCopy.subtitlesCouldNotTranslate,
      MenuCopy.subtitlesWaitingForPermission, MenuCopy.subtitlesNothingHeardYet,
    ]

  private func text(_ resource: LocalizedStringResource, in identifier: String) -> String {
    var resource = resource
    resource.locale = Locale(identifier: identifier)
    return String(localized: resource)
  }

  @Test func theSystemAudioUsageDescriptionIsLocalized() throws {
    let english = try #require(
      Bundle.main.path(forResource: "en", ofType: "lproj").flatMap(Bundle.init(path:)))
    let german = try #require(
      Bundle.main.path(forResource: "de", ofType: "lproj").flatMap(Bundle.init(path:)))
    let key = "NSAudioCaptureUsageDescription"
    let englishValue = english.localizedString(forKey: key, value: nil, table: "InfoPlist")
    #expect(
      englishValue
        == "Vocula hears other apps only while you record a meeting or have Live Subtitles on.")
    #expect(german.localizedString(forKey: key, value: nil, table: "InfoPlist") != englishValue)
    let localized = Bundle.main.localizedInfoDictionary?[key]
    #expect((localized as? String)?.isEmpty == false)
  }

  @Test func labelsFollowTheSpeaker() {
    #expect(MenuCopy.meetingSpeakerLabel(.me) == String(localized: MenuCopy.meetingSpeakerMe))
    #expect(
      MenuCopy.meetingSpeakerLabel(.others) == String(localized: MenuCopy.meetingSpeakerOthers))
    #expect(
      MenuCopy.meetingSpeakerLabel(.numbered(3))
        == String(localized: MenuCopy.meetingSpeakerNumbered(3)))
    #expect(MenuCopy.meetingSpeakerLabel(MeetingSpeaker(rawValue: "x")) == "x")
  }

  @Test func theCopyRowUsesTheNameWhenSet() {
    let started = Date(timeIntervalSince1970: 0)
    let plain = text(MenuCopy.transcriptRow(startedAt: started, duration: 125), in: "en")
    let length = plain.components(separatedBy: " · ").last
    let named = MeetingListing(id: UUID(), startedAt: started, duration: 125, title: "Sync")
    #expect(text(MenuCopy.transcriptRow(for: named), in: "en") == "Sync · " + (length ?? ""))
    let unnamed = MeetingListing(id: UUID(), startedAt: started, duration: 125)
    #expect(text(MenuCopy.transcriptRow(for: unnamed), in: "en") == plain)
  }

  @Test(arguments: ["de", "es", "fr", "it", "pl", "pt-BR", "ru", "uk"])
  func numberedSpeakerLabelCarriesTheNumber(locale: String) {
    let english = text(MenuCopy.meetingSpeakerNumbered(7), in: "en")
    let translated = text(MenuCopy.meetingSpeakerNumbered(7), in: locale)
    #expect(english == "Speaker 7")
    #expect(translated.contains("7"))
    #expect(translated != english)
  }

  @Test(arguments: lines)
  func everyMeetingLineIsTranslated(resource: LocalizedStringResource) {
    let english = text(resource, in: "en")
    #expect(english != resource.key)
    #expect(text(resource, in: "de") != english)
  }
}
