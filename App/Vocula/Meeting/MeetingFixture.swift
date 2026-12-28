import Foundation
import VoculaKit

@MainActor
final class MeetingFixture {
  static let subtitleLines = [
    SubtitleLine(id: 0, text: "Let's start with the release.", marker: nil),
    SubtitleLine(id: 1, text: "The build is green.", marker: .notDownloaded),
    SubtitleLine(id: 2, text: "Then we ship on Friday.", marker: nil),
    SubtitleLine(id: 3, text: "Who writes the release notes?", marker: nil),
    SubtitleLine(id: 4, text: "I can take them this time.", marker: nil, speaker: .me),
    SubtitleLine(id: 5, text: "Good, and the screenshots need a refresh too.", marker: nil),
    SubtitleLine(id: 6, text: "The settings window changed since the last ones.", marker: nil),
    SubtitleLine(id: 7, text: "Let's also check the German copy before Friday.", marker: nil),
    SubtitleLine(id: 8, text: "Agreed. Anything else for today?", marker: nil),
    SubtitleLine(id: 9, text: "Only the support inbox, it's quiet this week.", marker: nil),
    SubtitleLine(id: 10, text: "Then we're done, thanks everyone.", marker: nil),
    SubtitleLine(id: 11, text: "Thanks, see you on Friday.", marker: nil),
  ]

  private static let start = Date(timeIntervalSinceReferenceDate: 816_000_000)

  private var meetings = [
    MeetingListing(
      id: UUID(uuidString: "00000000-0000-0000-0000-00000000000A")!, startedAt: start,
      duration: 2832, title: "Weekly sync", hasAudio: true),
    MeetingListing(
      id: UUID(uuidString: "00000000-0000-0000-0000-00000000000B")!,
      startedAt: start.addingTimeInterval(-86_400), duration: 312, isPinned: true),
    MeetingListing(
      id: UUID(uuidString: "00000000-0000-0000-0000-00000000000C")!,
      startedAt: start.addingTimeInterval(3_600), duration: 95, hasTranscript: false,
      hasAudio: true),
  ]

  private let transcript = MeetingTranscript(
    model: "fixture",
    utterances: [
      MeetingUtterance(start: 4, end: 6, speaker: .me, text: "Let's start with the release."),
      MeetingUtterance(
        start: 11, end: 12, speaker: .numbered(1), text: "The build is green."),
      MeetingUtterance(
        start: 14, end: 16, speaker: .numbered(2), text: "Then we ship on Friday."),
    ])

  func parts() -> MeetingTranscriptionParts {
    MeetingTranscriptionParts(
      makeTranscriber: { _, _, _ in nil },
      listing: { _ in await .meetings(self.meetings) },
      transcript: { id in await self.read(id) },
      updateHeader: { id, _, change in await self.update(id, change) },
      delete: { id, _ in await self.delete(id) },
      write: { _, _ in .done },
      playable: { id in await self.playable(id) },
      saveRecording: { _, _ in .done },
      makePlayer: { MeetingTranscriptionParts.livePlayer($0) },
      paste: { _ in },
      fetchDiarizer: { _, _, _ in })
  }

  private func read(_ id: UUID) -> MeetingReadResult {
    meetings.contains { $0.id == id && $0.hasTranscript }
      ? .transcript(transcript) : .failed(step: "read", code: 0)
  }

  private func playable(_ id: UUID) -> MeetingPlayable {
    meetings.contains { $0.id == id && $0.hasAudio }
      ? .wav(MeetingRecording.wav(Array(repeating: 0, count: 30 * MeetingRecording.sampleRate)))
      : .failed(step: "read", code: 0)
  }

  private func update(_ id: UUID, _ change: (inout MeetingHeader) -> Void) -> MeetingActionResult {
    guard let index = meetings.firstIndex(where: { $0.id == id }) else { return .refused }
    let old = meetings[index]
    var header = MeetingHeader(id: id, startedAt: old.startedAt, anchor: 0)
    header.title = old.title
    header.pinned = old.isPinned
    change(&header)
    meetings[index] = MeetingListing(
      id: id, startedAt: old.startedAt, duration: old.duration, hasEnd: old.hasEnd,
      title: header.title, isPinned: header.isPinned, isRecordingState: old.isRecordingState,
      hasTranscript: old.hasTranscript, hasAudio: old.hasAudio)
    return .done
  }

  private func delete(_ id: UUID) -> MeetingActionResult {
    guard let index = meetings.firstIndex(where: { $0.id == id }), !meetings[index].isPinned
    else { return .refused }
    meetings.remove(at: index)
    return .done
  }
}

extension LiveSubtitles.Environment {
  @MainActor static func fixture(panel: @escaping @MainActor () -> SubtitlesPanel?) -> Self {
    var environment = Self.inert
    environment.isSecondCopy = true
    environment.identifiers = { ["de", "en", "fr", "ru", "zh-Hans", "zh-Hant"] }
    environment.fixtureLines = MeetingFixture.subtitleLines
    environment.fixtureMissing = SubtitleLanguage(identifier: "de").map {
      SubtitlePair(source: SubtitleLanguages.english, target: $0)
    }
    environment.showPanel = { panel()?.show($0) }
    environment.hidePanel = { panel()?.hide() }
    return environment
  }
}
