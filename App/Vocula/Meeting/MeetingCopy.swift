import Foundation
import VoculaKit

extension MenuCopy {
  static let recordMeeting = LocalizedStringResource(
    "menu.item.recordMeeting", defaultValue: "Record Meeting (Beta)",
    comment:
      "Item in Vocula's menu bar menu; starts recording a meeting: the microphone and the sound other apps play. \"(Beta)\" marks unfinished work. Drawn on one menu line that does not wrap: a longer translation widens the whole menu, so keep it as short as the meaning allows."
  )
  static let stopMeeting = LocalizedStringResource(
    "menu.item.stopMeeting", defaultValue: "Stop Meeting",
    comment:
      "Item in Vocula's menu bar menu and in the meeting's own menu bar menu; ends the meeting recording. Drawn on one menu line that does not wrap: a longer translation widens the whole menu, so keep it as short as the meaning allows."
  )
  static let dismissMeetingNotice = LocalizedStringResource(
    "menu.item.dismissMeetingNotice", defaultValue: "Dismiss",
    comment:
      "Item in the meeting's menu bar menu after a meeting ended, after recorded meetings were turned into text, or after a transcript could not be read; clears those lines, and hides that menu bar item unless meetings are still being turned into text. Drawn on one menu line that does not wrap: a longer translation widens the whole menu, so keep it as short as the meaning allows."
  )

  static func meetingItemLabel(_ label: MeetingStatusRules.Label) -> LocalizedStringResource {
    switch label {
    case .recording: meetingLabel
    case .transcribing: transcribingLabel
    case .idle: meetingLabelNotice
    }
  }

  static let copyTranscript = LocalizedStringResource(
    "menu.item.copyTranscript", defaultValue: "Copy Transcript",
    comment:
      "Submenu in Vocula's menu bar menu, under the item that records a meeting; lists the meetings already turned into text, and choosing one copies its transcript. Drawn on one menu line that does not wrap: a longer translation widens the whole menu, so keep it as short as the meaning allows."
  )

  static let copyIncludesMe = LocalizedStringResource(
    "menu.item.copyIncludesMe", defaultValue: "Include My Lines",
    comment:
      "Checkable item at the top of the Copy Transcript submenu, and a toggle in the sheet that shows a meeting's transcript in the Meetings section. When checked, a copied transcript includes the user's own lines (what their microphone heard); when unchecked, only the other participants' lines, for someone who only listened. Drawn on one menu line that does not wrap: a longer translation widens the whole menu, so keep it as short as the meaning allows."
  )

  static func meetingSpeakerLabel(_ speaker: MeetingSpeaker) -> String {
    if speaker == .me { return String(localized: meetingSpeakerMe) }
    if speaker == .others { return String(localized: meetingSpeakerOthers) }
    return speaker.number.map { String(localized: meetingSpeakerNumbered($0)) } ?? speaker.rawValue
  }

  static func meetingStart(_ date: Date) -> String {
    date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(.interface))
  }

  static func meetingLength(_ duration: TimeInterval) -> String {
    Duration.seconds(max(0, duration.rounded())).formatted(
      .units(allowed: [.hours, .minutes, .seconds], width: .abbreviated).locale(.interface))
  }

  static func transcriptRow(for listing: MeetingListing) -> LocalizedStringResource {
    guard let name = listing.title else {
      return transcriptRow(startedAt: listing.startedAt, duration: listing.duration)
    }
    let length = meetingLength(listing.duration)
    return LocalizedStringResource(
      "meeting.transcript.namedRow", defaultValue: "\(name) · \(length)",
      comment:
        "One row of the Copy Transcript submenu for a meeting the user named: the name the user typed, then how long it lasted (already formatted). Drawn on one menu line that does not wrap; keep the separator short."
    )
  }

  static func transcriptRow(startedAt: Date, duration: TimeInterval) -> LocalizedStringResource {
    let when = meetingStart(startedAt)
    let length = meetingLength(duration)
    return LocalizedStringResource(
      "meeting.transcript.row", defaultValue: "\(when) · \(length)",
      comment:
        "One row of the Copy Transcript submenu: when the meeting started (date and time, already formatted), then how long it lasted (already formatted). Drawn on one menu line that does not wrap; keep the separator short."
    )
  }

  static let meetingSpeakerMe = LocalizedStringResource(
    "meeting.speaker.me", defaultValue: "Me",
    comment:
      "Label of the user's own lines: what the microphone heard. Shown in a meeting transcript (the Meetings section's transcript sheet, and pasted or exported as text wherever the user puts it, often into an AI chat) and at the start of the user's own lines in the Subtitles panel, inside the subtitle text and followed by a colon the app adds; one short word."
  )

  static let meetingSpeakerOthers = LocalizedStringResource(
    "meeting.speaker.others", defaultValue: "Others",
    comment:
      "Label of the other participants' lines in a meeting transcript: what the other apps played, the people on the call; also the call's lines that could not be given to one speaker. Shown in the Meetings section's transcript sheet, and pasted or exported as text; one short word."
  )

  static func meetingSpeakerNumbered(_ number: Int) -> LocalizedStringResource {
    LocalizedStringResource(
      "meeting.speaker.numbered", defaultValue: "Speaker \(number)",
      comment:
        "Label of one person on the call in a meeting transcript, numbered in the order they first spoke; the argument is that number, an identifier, not a count. Shown in the Meetings section's transcript sheet, and pasted or exported as text wherever the user puts it, often into an AI chat; one short word and the number. Also drawn at the start of another person's line in the Subtitles panel, inside the subtitle text and followed by a colon the app adds; there the numbers follow the order in which the voices are first named."
    )
  }

  private static func percent(_ value: Int) -> String {
    (Double(value) / 100).formatted(.percent.precision(.fractionLength(0)).locale(.interface))
  }

  static func speakerModelDownloading(_ value: Int) -> LocalizedStringResource {
    let done = percent(value)
    return LocalizedStringResource(
      "meeting.status.speakerModelDownloading",
      defaultValue: "Downloading the speaker model — \(done); transcription follows.",
      comment:
        "Line in the meeting's own menu bar menu and in the footer of the Meetings section of the Vocula window while the model that tells the people on a call apart downloads; recorded meetings are turned into text only once it has arrived. The argument is how much of it has arrived, already formatted as a percent. In the menu it is drawn on one line that does not wrap: a longer translation widens the whole menu, so keep it as short as the meaning allows."
    )
  }

  static func meetingTranscribing(_ value: Int) -> LocalizedStringResource {
    let done = percent(value)
    return LocalizedStringResource(
      "meeting.status.transcribing", defaultValue: "Transcribing meetings — \(done)",
      comment:
        "Menu line while Vocula turns recorded meetings into text; the argument is how much is done, already formatted as a percent. Drawn on one menu line that does not wrap: a longer translation widens the whole menu, so keep it as short as the meaning allows."
    )
  }

  static func meetingTranscription(_ value: MeetingTranscription) -> [LocalizedStringResource] {
    switch value {
    case .running(let percent, _, _): [meetingTranscribing(percent)]
    case .finished(let transcribed, let failed):
      (transcribed > 0 ? [transcriptReady] : []) + (failed > 0 ? [transcriptionFailed] : [])
    }
  }

  static let transcriptUnreadable = LocalizedStringResource(
    "meeting.status.transcriptUnreadable", defaultValue: "This transcript could not be read.",
    comment:
      "Line shown after a meeting's saved text could not be opened, so nothing was copied, opened or exported: in the meeting's own menu bar menu after Copy Transcript, or in the Meetings section of the Vocula window; also spoken by VoiceOver. Drawn on one menu line that does not wrap: a longer translation widens the whole menu, so keep it as short as the meaning allows."
  )

  private static let transcribingLabel = LocalizedStringResource(
    "meeting.status.labelTranscribing", defaultValue: "Vocula is transcribing meetings",
    comment:
      "VoiceOver label of the meeting's menu bar item while recorded meetings are being turned into text. Spoken, never drawn. \"Vocula\" is never translated."
  )

  private static let transcriptReady = LocalizedStringResource(
    "meeting.status.transcriptReady", defaultValue: "Meeting transcript ready",
    comment:
      "Line in the meeting's own menu bar menu after recorded meetings were turned into text, which Copy Transcript in Vocula's menu bar menu now lists; also spoken by VoiceOver. Drawn on one menu line that does not wrap: a longer translation widens the whole menu, so keep it as short as the meaning allows."
  )

  private static let transcriptionFailed = LocalizedStringResource(
    "meeting.status.transcriptionFailed",
    defaultValue:
      "Some meetings could not be transcribed; Vocula will try again after the next meeting.",
    comment:
      "Menu line when some recorded meetings could not be turned into text; their recordings are kept and retried after the next meeting ends. Also spoken by VoiceOver. Drawn on one menu line that does not wrap: a longer translation widens the whole menu, so keep it as short as the meaning allows."
  )

  static func meetingSince(_ date: Date) -> LocalizedStringResource {
    let time = date.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(.interface))
    return LocalizedStringResource(
      "meeting.status.since", defaultValue: "Recording since \(time)",
      comment:
        "Menu line while a meeting records, fixed at its start; the argument is a time of day, already formatted. Drawn on one menu line that does not wrap: a longer translation widens the whole menu, so keep it as short as the meaning allows."
    )
  }

  static func meetingWarning(_ warning: MeetingWarning) -> LocalizedStringResource {
    switch warning {
    case .waitingForPermission: waitingForPermission
    case .microphoneNotOpened: microphoneNotOpened
    case .microphoneStopped: microphoneStopped
    case .noSystemAudio: noSystemAudio
    case .noSystemAudioYet: noSystemAudioYet
    case .autoStopSoon: autoStopSoon
    case .cannotSave: cannotSave
    }
  }

  static func meetingNotice(_ notice: MeetingNotice) -> LocalizedStringResource {
    switch notice {
    case .autoStopped: autoStopped
    case .endedBySleep: endedBySleep
    case .cannotStart: cannotStart
    }
  }

  private static let meetingLabel = LocalizedStringResource(
    "meeting.status.label", defaultValue: "Vocula is recording a meeting",
    comment:
      "VoiceOver label of the meeting's menu bar item while a meeting records; also announced by VoiceOver when a meeting starts. Spoken, never drawn. \"Vocula\" is never translated."
  )
  private static let meetingLabelNotice = LocalizedStringResource(
    "meeting.status.labelNotice", defaultValue: "Vocula is not recording a meeting",
    comment:
      "VoiceOver label of the meeting's menu bar item when no meeting records and none is being turned into text, while the item still says why it is there: a meeting ended or failed to start, a transcript is ready, or one could not be made or read. Also announced by VoiceOver when the user stops a meeting. Spoken, never drawn. \"Vocula\" is never translated."
  )
  private static let waitingForPermission = LocalizedStringResource(
    "meeting.status.waitingForPermission",
    defaultValue:
      "Waiting for permission to record other apps. Answer the macOS dialog; your microphone is recorded meanwhile.",
    comment:
      "Menu line while macOS's own System Audio Recording dialog is unanswered; also spoken by VoiceOver when it appears. Drawn on one menu line that does not wrap: a longer translation widens the whole menu, so keep it as short as the meaning allows."
  )
  private static let microphoneNotOpened = LocalizedStringResource(
    "meeting.status.microphoneNotOpened",
    defaultValue:
      "Your microphone is not recorded: a meeting does not open a Bluetooth or iPhone microphone, and none other is chosen. Other apps are recorded.",
    comment:
      "Menu line for the whole meeting: why the microphone is not recorded and what still is; also spoken by VoiceOver. Drawn on one menu line that does not wrap: a longer translation widens the whole menu, so keep it as short as the meaning allows."
  )
  private static let microphoneStopped = LocalizedStringResource(
    "meeting.status.microphoneStopped",
    defaultValue: "The microphone stopped. Vocula keeps trying to reopen it.",
    comment:
      "Menu line while the microphone is lost or failed to open; also spoken by VoiceOver when it appears. Drawn on one menu line that does not wrap: a longer translation widens the whole menu, so keep it as short as the meaning allows."
  )
  private static let noSystemAudio = LocalizedStringResource(
    "meeting.status.noSystemAudio", defaultValue: "Vocula hears no other app.",
    comment:
      "Menu line while the system-audio track delivers nothing; also spoken by VoiceOver when it appears. Drawn on one menu line that does not wrap: a longer translation widens the whole menu, so keep it as short as the meaning allows. Also shown in the Subtitles panel, where it wraps."
  )
  private static let noSystemAudioYet = LocalizedStringResource(
    "meeting.status.noSystemAudioYet",
    defaultValue:
      "Vocula hasn't heard any other app yet. If your call has sound, check System Audio Recording in Privacy & Security.",
    comment:
      "Menu line after a minute without any sound from other apps; worded to be true whether or not permission was denied. \"System Audio Recording\" and \"Privacy & Security\" are Apple's names: write them as a Mac set to this language shows them (see Localization/glossary.md). Also spoken by VoiceOver. Drawn on one menu line that does not wrap: a longer translation widens the whole menu, so keep it as short as the meaning allows."
  )
  private static let autoStopSoon = LocalizedStringResource(
    "meeting.status.autoStopSoon",
    defaultValue:
      "Nothing has been heard for 14 minutes. The recording stops in a minute unless there is sound.",
    comment:
      "Menu line in the last minute before the silence stop; also spoken by VoiceOver when it appears. Drawn on one menu line that does not wrap: a longer translation widens the whole menu, so keep it as short as the meaning allows."
  )
  private static let cannotSave = LocalizedStringResource(
    "meeting.status.cannotSave",
    defaultValue:
      "Part of the recording could not be saved. Vocula keeps trying; check that the disk has free space.",
    comment:
      "Menu line while chunks fail to be written; also spoken by VoiceOver when it appears. Drawn on one menu line that does not wrap: a longer translation widens the whole menu, so keep it as short as the meaning allows."
  )
  private static let autoStopped = LocalizedStringResource(
    "meeting.status.autoStopped",
    defaultValue:
      "The meeting stopped by itself after 15 minutes without sound. What was recorded is kept.",
    comment:
      "Menu line after the meeting ended, shown until Dismiss or the next recording; also spoken by VoiceOver when it appears. Drawn on one menu line that does not wrap: a longer translation widens the whole menu, so keep it as short as the meaning allows."
  )
  private static let endedBySleep = LocalizedStringResource(
    "meeting.status.endedBySleep",
    defaultValue: "The meeting stopped when the Mac went to sleep. What was recorded is kept.",
    comment:
      "Menu line after the meeting ended, shown until Dismiss or the next recording; also spoken by VoiceOver when it appears. Drawn on one menu line that does not wrap: a longer translation widens the whole menu, so keep it as short as the meaning allows."
  )
  private static let cannotStart = LocalizedStringResource(
    "meeting.status.cannotStart",
    defaultValue:
      "The meeting did not start: Vocula could not reach its key in the login keychain or could not write to disk.",
    comment:
      "Menu line after Record failed, shown until Dismiss or the next recording; also spoken by VoiceOver when it appears. \"login keychain\" is Apple's name: write it as a Mac set to this language shows it (see Localization/glossary.md). Drawn on one menu line that does not wrap: a longer translation widens the whole menu, so keep it as short as the meaning allows."
  )

  static let meetingsListFailed = LocalizedStringResource(
    "meetings.failure.list", defaultValue: "Meetings could not be read.",
    comment:
      "Line in the Meetings section of the Vocula window, and spoken by VoiceOver, when the encrypted meetings could not be opened (for example the keychain refused the key). Shown as a row of its own, above the list when there is one; a long translation wraps."
  )

  static let meetingNotSaved = LocalizedStringResource(
    "meetings.failure.notSaved", defaultValue: "The change could not be saved.",
    comment:
      "Line in the Meetings section of the Vocula window, and spoken by VoiceOver, when renaming, pinning or deleting a meeting could not be written to disk. Shown as a row of its own, above the list when there is one; a long translation wraps."
  )

  static let meetingExportFailed = LocalizedStringResource(
    "meetings.failure.export", defaultValue: "The file could not be written.",
    comment:
      "Line in the Meetings section of the Vocula window, and spoken by VoiceOver, when writing the file the user chose failed: a meeting's transcript exported, or its recording saved. Shown as a row of its own, above the list when there is one; a long translation wraps."
  )

  static let meetingsSection = LocalizedStringResource(
    "settings.section.meetings", defaultValue: "Meetings (Beta)",
    comment:
      "Sidebar section and the window's title while it shows: the list of recorded meetings. The feature is in beta; use the language's usual word for beta. Drawn in the sidebar, which clips a long title."
  )

  static let meetingsReading = LocalizedStringResource(
    "meetings.reading", defaultValue: "Reading meetings…",
    comment:
      "Line in the Meetings section of the Vocula window while the encrypted list of meetings is being read, before it first appears."
  )

  static let meetingsEmpty = LocalizedStringResource(
    "meetings.empty", defaultValue: "No meetings yet",
    comment:
      "Line in the Meetings section of the Vocula window when no meeting has been recorded."
  )

  static let meetingStatusTranscribed = LocalizedStringResource(
    "meetings.status.transcribed", defaultValue: "Transcribed",
    comment:
      "Status of one meeting in the list of the Meetings section of the Vocula window: its transcript is ready. Short; drawn at the end of the row's last line, after the date (when the meeting has a name) and the length (when known)."
  )

  static let meetingStatusWaiting = LocalizedStringResource(
    "meetings.status.waiting", defaultValue: "Waiting for transcription",
    comment:
      "Status of one meeting in the list of the Meetings section of the Vocula window: recorded, not turned into text yet. The longest of the three statuses; drawn at the end of the row's last line, after the date (when the meeting has a name) and the length (when known); keep it short."
  )

  static func callOffer(in app: String?) -> LocalizedStringResource {
    guard let app else { return callOfferUnnamed }
    return LocalizedStringResource(
      "meeting.callOffer.named", defaultValue: "Looks like a call in \(app). Record the meeting?",
      comment:
        "Question in a small panel at the top right of the screen when an app has used the microphone and played sound for ten seconds, which Vocula takes for a call. The argument is the app's name, e.g. Zoom or Telegram. Answered by two buttons, Record and Not Now; the panel is about 320 points wide and wraps."
    )
  }

  static let callOfferUnnamed = LocalizedStringResource(
    "meeting.callOffer.unnamed", defaultValue: "Looks like a call. Record the meeting?",
    comment:
      "Question in a small panel at the top right of the screen when something on the Mac has used the microphone and played sound for ten seconds, which Vocula takes for a call, and the app cannot be named. Answered by two buttons, Record and Not Now; the panel is about 320 points wide and wraps."
  )

  static let callOfferRecord = LocalizedStringResource(
    "meeting.callOffer.record", defaultValue: "Record",
    comment:
      "Button in the panel that offers to record a call that seems to have started: starts recording the meeting. A short button beside Not Now."
  )

  static let callOfferNotNow = LocalizedStringResource(
    "meeting.callOffer.notNow", defaultValue: "Not Now",
    comment:
      "Button in the panel that offers to record a call that seems to have started: closes the panel and does not ask again during this call. A short button beside Record."
  )

  static func callEndOffer(in app: String?) -> LocalizedStringResource {
    guard let app else { return callEndOfferUnnamed }
    return LocalizedStringResource(
      "meeting.callEndOffer.named",
      defaultValue: "\(app) has stopped using the microphone. Stop recording the meeting?",
      comment:
        "Question in a small panel at the top right of the screen while a meeting records, when the app of a call heard during the recording has not used the microphone for 30 seconds, which Vocula takes for the end of the call. The argument is the app's name, e.g. Zoom or Telegram. Answered by two buttons, Keep Recording and Stop Recording; the panel is about 320 points wide and wraps."
    )
  }

  static let callEndOfferUnnamed = LocalizedStringResource(
    "meeting.callEndOffer.unnamed",
    defaultValue: "Looks like the call has ended. Stop recording the meeting?",
    comment:
      "Question in a small panel at the top right of the screen while a meeting records, when the call heard during the recording has not used the microphone for 30 seconds, which Vocula takes for the end of the call. Shown under the app's name when the app can be named, alone when it cannot. Answered by two buttons, Keep Recording and Stop Recording; the panel is about 320 points wide and wraps."
  )

  static let callEndOfferKeep = LocalizedStringResource(
    "meeting.callEndOffer.keep", defaultValue: "Keep Recording",
    comment:
      "Button in the panel that offers to stop recording a meeting, after its call seems to have ended or after two minutes in which nothing was heard: closes the panel, and the meeting goes on recording. A short button beside Stop Recording."
  )

  static let callEndOfferStop = LocalizedStringResource(
    "meeting.callEndOffer.stop", defaultValue: "Stop Recording",
    comment:
      "Button in the panel that offers to stop recording a meeting, after its call seems to have ended or after two minutes in which nothing was heard: stops the meeting, as Stop Meeting in Vocula's menu does. A short button beside Keep Recording."
  )

  static let quietOfferTitle = LocalizedStringResource(
    "meeting.quietOffer.title", defaultValue: "Nothing heard for two minutes",
    comment:
      "Title, in bold, of a small panel at the top right of the screen while a meeting records, when neither the microphone nor the sound of other apps has been heard for two minutes. A question under it asks whether to stop recording; answered by two buttons, Keep Recording and Stop Recording. The panel is about 320 points wide and wraps."
  )

  static let quietOffer = LocalizedStringResource(
    "meeting.quietOffer.question",
    defaultValue: "Looks like the meeting is over. Stop recording it?",
    comment:
      "Question in a small panel at the top right of the screen while a meeting records, under the title saying that nothing has been heard for two minutes, which Vocula takes for the end of the meeting. Answered by two buttons, Keep Recording and Stop Recording; the panel is about 320 points wide and wraps."
  )

  static let meetingsOffersOnCall = LocalizedStringResource(
    "meetings.offersOnCall", defaultValue: "Offer to record a call and to stop when it ends",
    comment:
      "Switch in the Meetings section of the Vocula window. When it is on, Vocula shows a small panel offering to record when an app seems to start a call, and, while a meeting records, one offering to stop when that call seems to have ended or when nothing has been heard for two minutes."
  )

  static let meetingsOffersOnCallFooter = LocalizedStringResource(
    "meetings.offersOnCall.footer",
    defaultValue:
      "A call is an app that uses the microphone and plays sound for ten seconds, and it ends when the app leaves the microphone for 30 seconds. Vocula also offers to stop a meeting in which nothing has been heard for two minutes. Vocula only asks: no offer records or stops anything by itself.",
    comment:
      "Explanation under the switches of the Meetings section of the Vocula window, for the switch that offers to record a call, to stop recording when it ends, and to stop recording after two minutes in which nothing was heard."
  )

  static let meetingShowsTime = LocalizedStringResource(
    "meeting.menu.showsTime", defaultValue: "Show Recording Time",
    comment:
      "Menu item with a checkmark in the meeting's own menu bar menu while a meeting records. When it is off, the meeting's menu bar item shows only its symbol, without the running time of the recording, for example while the screen is being shared. Drawn on one menu line that does not wrap: a longer translation widens the whole menu, so keep it as short as the meaning allows."
  )

  static let meetingsShowTime = LocalizedStringResource(
    "meetings.showsTime", defaultValue: "Show recording time in the menu bar",
    comment:
      "Switch in the Meetings section of the Vocula window. When it is off, the meeting's menu bar item shows only its symbol while a meeting records, without the running time, for example so that people watching a shared screen do not see it."
  )

  static func meetingStatusTranscribing(_ value: Int) -> LocalizedStringResource {
    let done = percent(value)
    return LocalizedStringResource(
      "meetings.status.transcribing", defaultValue: "Transcribing — \(done)",
      comment:
        "Status of one meeting in the list of the Meetings section of the Vocula window while it is being turned into text, in place of the status saying it waits for transcription; the argument is how much of this meeting is done, already formatted as a percent. Drawn at the end of the row's last line, after the date (when the meeting has a name) and the length (when known); keep it short."
    )
  }

  static let meetingStatusRecording = LocalizedStringResource(
    "meetings.status.recording", defaultValue: "Recording",
    comment:
      "Status of one meeting in the list of the Meetings section of the Vocula window: it is being recorded right now. Short; drawn at the end of the row's last line."
  )

  static let meetingPinned = LocalizedStringResource(
    "meetings.pinned", defaultValue: "Pinned",
    comment:
      "Spoken by VoiceOver for the pin symbol on a pinned meeting's row in the Meetings section of the Vocula window: a pinned meeting is kept and cannot be deleted. Never drawn."
  )

  static let meetingHasRecording = LocalizedStringResource(
    "meetings.hasRecording", defaultValue: "Has a recording",
    comment:
      "Spoken by VoiceOver for the waveform symbol on a meeting's row in the Meetings section of the Vocula window, and shown as its tooltip, which wraps rather than clips: the meeting still keeps its recorded audio, so it can be played and saved. Never drawn as text."
  )

  static let meetingPlay = LocalizedStringResource(
    "meetings.action.play", defaultValue: "Play Recording",
    comment:
      "Item in one meeting's menu in the Meetings section of the Vocula window: play the meeting's recorded audio — the microphone and the other apps together — in a row under the meeting. Unavailable while a meeting records."
  )

  static let meetingSaveRecording = LocalizedStringResource(
    "meetings.action.saveRecording", defaultValue: "Save Recording…",
    comment:
      "Item in one meeting's menu in the Meetings section of the Vocula window: save the meeting's recorded audio as an audio file. The ellipsis means a save panel follows."
  )

  static let meetingPlayerPause = LocalizedStringResource(
    "meetings.player.pause", defaultValue: "Pause",
    comment:
      "Spoken by VoiceOver for the button that pauses a meeting's recording while it plays, in a row under that meeting in the Meetings section of the Vocula window, and shown as its tooltip, which wraps rather than clips. The button itself shows a pause symbol."
  )

  static let meetingPlayerResume = LocalizedStringResource(
    "meetings.player.resume", defaultValue: "Resume",
    comment:
      "Spoken by VoiceOver for the button that resumes a paused meeting recording, in a row under that meeting in the Meetings section of the Vocula window, and shown as its tooltip, which wraps rather than clips. The button itself shows a play symbol."
  )

  static let meetingPlayerStop = LocalizedStringResource(
    "meetings.player.stop", defaultValue: "Stop Playing",
    comment:
      "Spoken by VoiceOver for the button that stops a meeting's recording and closes its player row in the Meetings section of the Vocula window, and shown as its tooltip, which wraps rather than clips. The button itself shows a stop symbol. It stops playing only; the meeting is not changed."
  )

  static let meetingPlayerPosition = LocalizedStringResource(
    "meetings.player.position", defaultValue: "Position",
    comment:
      "Spoken by VoiceOver for the slider that shows, and moves, how far a meeting's recording has played, in a row under that meeting in the Meetings section of the Vocula window. Never drawn."
  )

  static func meetingPlayerPositionValue(_ elapsed: TimeInterval, of total: TimeInterval)
    -> LocalizedStringResource
  {
    let played = meetingPlaybackTime(elapsed, of: total)
    let length = meetingPlaybackTime(total, of: total)
    return LocalizedStringResource(
      "meetings.player.positionValue", defaultValue: "\(played) of \(length)",
      comment:
        "Spoken by VoiceOver as the value of the slider of a meeting recording that plays: how much has played, then the recording's whole length, both already formatted as times such as 1:05. Never drawn."
    )
  }

  static let meetingPlayerLoading = LocalizedStringResource(
    "meetings.player.loading", defaultValue: "Preparing the recording…",
    comment:
      "Row under a meeting in the Meetings section of the Vocula window after Play Recording, while its recorded audio is being decrypted and put together, before it starts to play; beside a small spinner. A long translation wraps."
  )

  static let meetingRecordingUnreadable = LocalizedStringResource(
    "meetings.failure.recordingUnreadable", defaultValue: "This recording could not be read.",
    comment:
      "Line in the Meetings section of the Vocula window, and spoken by VoiceOver, when a meeting's recorded audio could not be opened, so it was neither played nor saved. Shown as a row of its own, above the list; a long translation wraps."
  )

  static let meetingSavingRecording = LocalizedStringResource(
    "meetings.savingRecording", defaultValue: "Saving the recording…",
    comment:
      "Footer in the Meetings section of the Vocula window while a meeting's recorded audio is being written to the file the user chose, which takes several seconds for a long meeting."
  )

  static func meetingPlaybackTime(_ seconds: TimeInterval, of total: TimeInterval) -> String {
    Duration.seconds(max(0, seconds.rounded(.down))).formatted(
      .time(pattern: total >= 3600 ? .hourMinuteSecond : .minuteSecond).locale(.interface))
  }

  static let meetingOpen = LocalizedStringResource(
    "meetings.action.open", defaultValue: "Open",
    comment:
      "Item in one meeting's menu in the Meetings section of the Vocula window: show its transcript."
  )

  static let meetingRename = LocalizedStringResource(
    "meetings.action.rename", defaultValue: "Rename…",
    comment:
      "Item in one meeting's menu in the Meetings section of the Vocula window: give the meeting a name. The ellipsis means a field follows."
  )

  static let meetingPin = LocalizedStringResource(
    "meetings.action.pin", defaultValue: "Pin",
    comment:
      "Item in one meeting's menu in the Meetings section of the Vocula window: keep the meeting at the top and protect it from deletion."
  )

  static let meetingUnpin = LocalizedStringResource(
    "meetings.action.unpin", defaultValue: "Unpin",
    comment:
      "Item in one meeting's menu in the Meetings section of the Vocula window: undo Pin, so the meeting can be deleted again."
  )

  static let meetingExport = LocalizedStringResource(
    "meetings.action.export", defaultValue: "Export…",
    comment:
      "Item in one meeting's menu in the Meetings section of the Vocula window, and a button in its transcript sheet: save the transcript as a Markdown file. The ellipsis means a save panel follows."
  )

  static let meetingCopy = LocalizedStringResource(
    "meetings.action.copy", defaultValue: "Copy",
    comment:
      "Item in one meeting's menu in the Meetings section of the Vocula window: put the transcript on the clipboard as Markdown."
  )

  static let meetingDelete = LocalizedStringResource(
    "meetings.action.delete", defaultValue: "Delete…",
    comment:
      "Item in one meeting's menu in the Meetings section of the Vocula window: remove the meeting. The ellipsis means a confirmation follows."
  )

  static let meetingRenameTitle = LocalizedStringResource(
    "meetings.rename.title", defaultValue: "Rename Meeting",
    comment:
      "Title of the alert that names a meeting in the Meetings section of the Vocula window."
  )

  static let meetingRenameSave = LocalizedStringResource(
    "meetings.rename.save", defaultValue: "Save",
    comment:
      "Button in the alert that names a meeting: keep the name typed."
  )

  static let meetingRenameField = LocalizedStringResource(
    "meetings.rename.field", defaultValue: "Name",
    comment:
      "Label of the text field in the alert that names a meeting: spoken by VoiceOver, usually not drawn (the field shows the meeting's date as its placeholder). One short word."
  )

  static let meetingDeleteTitle = LocalizedStringResource(
    "meetings.delete.title", defaultValue: "Delete this meeting?",
    comment:
      "Title of the confirmation before deleting a meeting in the Meetings section of the Vocula window."
  )

  static let meetingDeleteMessage = LocalizedStringResource(
    "meetings.delete.message",
    defaultValue: "Its recording and its transcript are removed. This cannot be undone.",
    comment:
      "Message of the confirmation before deleting a meeting: what is lost — the meeting's audio recording, kept encrypted on this Mac, and its transcript — and that it is permanent."
  )

  static let meetingsDeleteWaits = LocalizedStringResource(
    "meetings.deleteWaits",
    defaultValue: "Deleting is unavailable until meetings finish transcribing.",
    comment:
      "Footer in the Meetings section of the Vocula window while recorded meetings are being turned into text: Delete is disabled until that ends."
  )

  static let meetingSheetClose = LocalizedStringResource(
    "meetings.sheet.close", defaultValue: "Close",
    comment:
      "Button that closes the sheet showing a meeting's transcript."
  )

  static func meetingActions(for title: String) -> LocalizedStringResource {
    LocalizedStringResource(
      "meetings.actionsFor", defaultValue: "Actions for \(title)",
      comment:
        "Spoken by VoiceOver for the menu button at the end of a meeting's row in the Meetings section; the argument is the meeting's name or its date. Also shown as the button's tooltip, which wraps rather than clips."
    )
  }

  static let liveSubtitles = LocalizedStringResource(
    "menu.item.liveSubtitles", defaultValue: "Live Subtitles (Beta)",
    comment:
      "Checkable item in Vocula's menu bar menu, directly under the item that records a meeting. When checked, a floating panel shows the speech other apps play, a call or a video, as text, translated if the user chose a language; while a meeting records it also shows what the user says if they tick Show My Speech in the panel. \"(Beta)\" marks unfinished work. Drawn on one menu line that does not wrap: a longer translation widens the whole menu, so keep it as short as the meaning allows."
  )

  static let subtitlesTitle = LocalizedStringResource(
    "subtitles.panel.title", defaultValue: "Subtitles",
    comment:
      "Title of the floating panel that shows the speech other apps play, a call or a video, as text, translated if the user chose a language. Drawn in the panel's small title bar on one line: a long translation is cut off with an ellipsis when the panel is narrow, so keep it to a word or two."
  )

  static let subtitlesSourceLabel = LocalizedStringResource(
    "subtitles.source.label", defaultValue: "Speech",
    comment:
      "Name of the picker in the footer of the Subtitles panel that says which language is spoken in the call or video being subtitled: a language name, or Automatic. Not drawn in the footer: spoken by VoiceOver and shown as the picker's tooltip, which wraps rather than clips."
  )

  static let subtitlesDetect = LocalizedStringResource(
    "subtitles.source.detect", defaultValue: "Automatic",
    comment:
      "Choice in the picker of the Subtitles panel that says which language is spoken in the call or video being subtitled: the language of each sentence is recognised by itself. Drawn on one line in the picker's menu, which widens to fit, and as the picker's value in the panel's footer, beside a second picker and two buttons, where it is cut off with an ellipsis when the panel is narrow: keep it to one short word."
  )

  static let subtitlesTargetLabel = LocalizedStringResource(
    "subtitles.target.label", defaultValue: "Translate To",
    comment:
      "Name of the picker in the footer of the Subtitles panel that sets the language subtitles are translated into; the picker's value is a language name or Don't Translate. Not drawn in the footer: spoken by VoiceOver and shown as the picker's tooltip, which wraps rather than clips."
  )

  static let subtitlesDontTranslate = LocalizedStringResource(
    "subtitles.target.none", defaultValue: "Don't Translate",
    comment:
      "Choice in the translation picker of the Subtitles panel: subtitles show what was said in the language it was said in. Drawn on one line in the picker's menu, which widens to fit, and as the picker's value in the panel's footer, beside a second picker and two buttons, where it is cut off with an ellipsis when the panel is narrow."
  )

  static let subtitlesMine = LocalizedStringResource(
    "subtitles.mine", defaultValue: "Show My Speech",
    comment:
      "Checkbox in the footer of the Subtitles panel, there only while a meeting records. When ticked, what the user says into the microphone also appears in the panel, translated like the other lines, each such line starting with the word for Me. Drawn on one line under two pickers, after the checkbox Show Speakers, where a long translation is cut off with an ellipsis when the panel is narrow; the full text is also the checkbox's tooltip, which wraps rather than clips."
  )

  static let subtitlesSpeakers = LocalizedStringResource(
    "subtitles.speakers", defaultValue: "Show Speakers (+3 s)",
    comment:
      "Checkbox in the footer of the Subtitles panel. When ticked, each line of what the other people on a call say starts with Speaker 1, Speaker 2 and so on. The brackets warn of the cost: a name can appear about 3 seconds after its line; keep them, with this language's abbreviation for seconds. Drawn on one line under two pickers, beside the checkbox Show My Speech while a meeting records, where a long translation is cut off with an ellipsis when the panel is narrow."
  )

  static let subtitlesTextSmaller = LocalizedStringResource(
    "subtitles.textSmaller", defaultValue: "Smaller Text",
    comment:
      "Name of the button in the footer of the Subtitles panel that makes the subtitle text one step smaller. The button shows only a symbol: this is spoken by VoiceOver and shown as its tooltip, which wraps rather than clips."
  )

  static let subtitlesTextLarger = LocalizedStringResource(
    "subtitles.textLarger", defaultValue: "Larger Text",
    comment:
      "Name of the button in the footer of the Subtitles panel that makes the subtitle text one step larger. The button shows only a symbol: this is spoken by VoiceOver and shown as its tooltip, which wraps rather than clips."
  )

  static let subtitlesNewLines = LocalizedStringResource(
    "subtitles.newLines", defaultValue: "New Lines",
    comment:
      "Button that appears over the bottom of the Subtitles panel's text once the user scrolls up to read older lines while new ones keep arriving: clicking it scrolls to the newest line and keeps following new ones. Drawn on one line in a small capsule beside a downward arrow: a long translation is cut off when the panel is narrow, so keep it to a word or two."
  )

  static let subtitlesPending = LocalizedStringResource(
    "subtitles.pending", defaultValue: "…",
    comment:
      "Shown in the Subtitles panel under the last subtitle line while a sentence is still being heard and is not shown yet. Only an ellipsis: change it only if this language writes an ellipsis differently."
  )

  static let subtitlesEmpty = LocalizedStringResource(
    "subtitles.empty", defaultValue: "Listening to other apps…",
    comment:
      "Line in the Subtitles panel while subtitles run and nothing has been shown yet: Vocula is listening to the sound other apps play, a call or a video. A long translation wraps to three lines at most, then is cut off with an ellipsis."
  )

  static func subtitlesLine(_ line: SubtitlePanelLine) -> LocalizedStringResource? {
    switch line {
    case .trouble(.waitingForPermission): subtitlesWaitingForPermission
    case .trouble(.nothingDelivered): noSystemAudio
    case .trouble(.nothingHeardYet): subtitlesNothingHeardYet
    case .status(.modelFailed): subtitlesModelFailed
    case .status(.cannotRecognise): subtitlesCannotRecognise
    case .downloading(let fraction): downloading(fraction)
    case .waitingForNetwork: subtitlesWaitingForNetwork
    case .downloadFailed: subtitlesDownloadFailed
    case .names(let names): subtitlesNames(names)
    case .empty: subtitlesEmpty
    case .none: nil
    }
  }

  private static func subtitlesNames(_ line: SubtitleNamesLine) -> LocalizedStringResource {
    switch line {
    case .delay: subtitlesNamesDelay
    case .downloading(let fraction): downloadingNames(fraction)
    case .waitingForNetwork: subtitlesNamesWaitForNetwork
    case .downloadFailed: subtitlesNamesDownloadFailed
    case .notWorking: subtitlesNamesNotWorking
    }
  }

  static let subtitlesNamesDelay = LocalizedStringResource(
    "subtitles.names.delay",
    defaultValue: "A speaker's name can appear about 3 seconds after their line.",
    comment:
      "Said in the Subtitles panel once the user ticks Show Speakers, until the first name appears, and the tooltip and VoiceOver hint of that checkbox. Each line of what the other people on a call say then starts with Speaker 1, Speaker 2 and so on; the line itself is shown at once and its name follows. A long translation wraps to three lines at most, then is cut off with an ellipsis."
  )

  private static func downloadingNames(_ fraction: Double) -> LocalizedStringResource {
    let done = percent(Int(fraction * 100))
    return LocalizedStringResource(
      "subtitles.names.downloading",
      defaultValue: "Downloading the model that names speakers: \(done)",
      comment:
        "Line in the Subtitles panel after the user ticks Show Speakers, while the model that tells voices apart downloads; subtitles go on without names meanwhile. The argument is how much of the model has arrived, already formatted as a percent. A long translation wraps to three lines at most, then is cut off with an ellipsis."
    )
  }

  private static let subtitlesNamesWaitForNetwork = LocalizedStringResource(
    "subtitles.names.waitingForNetwork",
    defaultValue:
      "The model that names speakers will download on Wi-Fi or another unmetered network.",
    comment:
      "Line in the Subtitles panel after the user ticks Show Speakers while the Mac is on a network that counts its data, such as a phone's hotspot or Low Data Mode: the download waits for Wi-Fi or another network without a data limit. A long translation wraps to three lines at most, then is cut off with an ellipsis."
  )

  private static let subtitlesNamesDownloadFailed = LocalizedStringResource(
    "subtitles.names.downloadFailed",
    defaultValue:
      "The model that names speakers couldn't be downloaded. Turn Show Speakers off and on to try again.",
    comment:
      "Line in the Subtitles panel when the model that tells voices apart could not be downloaded; subtitles go on without names. \"Show Speakers\" is the checkbox in the panel's footer: use the same words as its translation, without the part in brackets. A long translation wraps to three lines at most, then is cut off with an ellipsis."
  )

  private static let subtitlesNamesNotWorking = LocalizedStringResource(
    "subtitles.names.notWorking",
    defaultValue:
      "Speaker names aren't working right now. Turn Show Speakers off and on to try again.",
    comment:
      "Line in the Subtitles panel when the model that tells voices apart could not be opened or stopped working; subtitles go on without names. \"Show Speakers\" is the checkbox in the panel's footer: use the same words as its translation, without the part in brackets. A long translation wraps to three lines at most, then is cut off with an ellipsis."
  )

  static func downloading(_ fraction: Double) -> LocalizedStringResource {
    let done = percent(Int(fraction * 100))
    return LocalizedStringResource(
      "subtitles.status.downloading",
      defaultValue: "Downloading the Parakeet model for subtitles: \(done)",
      comment:
        "Line in the Subtitles panel while the speech model subtitles use downloads; subtitles start once it has arrived. \"Parakeet\" is a product name, never translated. The argument is how much of the model has arrived, already formatted as a percent. A long translation wraps."
    )
  }

  static let subtitlesWaitingForPermission = LocalizedStringResource(
    "subtitles.status.waitingForPermission",
    defaultValue: "Waiting for permission to hear other apps. Answer the macOS dialog.",
    comment:
      "Line in the Subtitles panel while macOS's own System Audio Recording dialog is unanswered; also spoken by VoiceOver. A long translation wraps to three lines at most, then is cut off with an ellipsis."
  )

  static let subtitlesNothingHeardYet = LocalizedStringResource(
    "subtitles.status.nothingHeardYet",
    defaultValue:
      "Vocula hasn't heard any other app yet. If something is playing, check System Audio Recording in Privacy & Security.",
    comment:
      "Line in the Subtitles panel after a minute without any sound from other apps; worded to be true whether or not permission was denied. \"System Audio Recording\" and \"Privacy & Security\" are Apple's names: write them as a Mac set to this language shows them (see Localization/glossary.md). Also spoken by VoiceOver. A long translation wraps to three lines at most, then is cut off with an ellipsis."
  )

  static let subtitlesWaitingForNetwork = LocalizedStringResource(
    "subtitles.status.waitingForNetwork",
    defaultValue:
      "The Parakeet model for subtitles will download on Wi-Fi or another unmetered network.",
    comment:
      "Line in the Subtitles panel while the speech model subtitles use is missing and the Mac is on a network that counts its data, such as a phone's hotspot or Low Data Mode: the download waits for Wi-Fi or another network without a data limit. \"Parakeet\" is a product name, never translated. A long translation wraps."
  )

  static let subtitlesDownloadFailed = LocalizedStringResource(
    "subtitles.status.downloadFailed",
    defaultValue: "The Parakeet model couldn't be downloaded. Subtitles will try again next time.",
    comment:
      "Line in the Subtitles panel when the speech model subtitles use could not be downloaded; the download is tried again the next time subtitles start: when Vocula next opens, or when Live Subtitles is turned on again. \"Parakeet\" is a product name, never translated. A long translation wraps."
  )

  static let subtitlesModelFailed = LocalizedStringResource(
    "subtitles.status.modelFailed", defaultValue: "Subtitles couldn't load the Parakeet model.",
    comment:
      "Line in the Subtitles panel when the speech model is on this Mac but could not be opened, so no subtitles appear. \"Parakeet\" is a product name, never translated. A long translation wraps."
  )

  static let subtitlesCannotRecognise = LocalizedStringResource(
    "subtitles.status.cannotRecognise", defaultValue: "Subtitles can't recognise speech right now.",
    comment:
      "Line in the Subtitles panel after speech recognition failed several times in a row; it disappears once a sentence is recognised again. A long translation wraps."
  )

  static let subtitlesNeedsLanguage = LocalizedStringResource(
    "subtitles.status.needsLanguage",
    defaultValue:
      "A language needed for translation isn't on this Mac yet. New lines will be translated once you download it.",
    comment:
      "Sentence at the bottom of the Subtitles panel, above the button Download Language…, while macOS does not have a language it needs to translate what was just said. It also stays while that language downloads, so it must be true before and during the download, and it must not sound as if a download were already under way: VoiceOver speaks it without the button. Lines already shown stay untranslated. A long translation wraps to three lines at most, then is cut off with an ellipsis."
  )

  static let subtitlesDownloadLanguage = LocalizedStringResource(
    "subtitles.downloadLanguage", defaultValue: "Download Language…",
    comment:
      "Button at the bottom of the Subtitles panel, under the sentence that says a language needed for translation isn't on this Mac yet. It opens macOS's own window that offers to download the language; the ellipsis says that a window follows. Drawn on one line: a long translation is cut off with an ellipsis when the panel is narrow."
  )

  static let subtitlesNotDownloaded = LocalizedStringResource(
    "subtitles.marker.notDownloaded", defaultValue: "translation language not downloaded",
    comment:
      "Note drawn with one subtitle line in the Subtitles panel: the line is shown as it was spoken, untranslated, because the language to translate it into is not downloaded on this Mac. Lower case in English because it follows the line's text; it wraps with the line."
  )

  static let subtitlesUnsupported = LocalizedStringResource(
    "subtitles.marker.unsupported", defaultValue: "can't translate this language",
    comment:
      "Note drawn with one subtitle line in the Subtitles panel: the line is shown as it was spoken, untranslated, because macOS cannot translate between the spoken language and the chosen one. Lower case in English because it follows the line's text; it wraps with the line."
  )

  static let subtitlesCouldNotTranslate = LocalizedStringResource(
    "subtitles.marker.couldNotTranslate", defaultValue: "couldn't translate",
    comment:
      "Note drawn with one subtitle line in the Subtitles panel: the line is shown as it was spoken, untranslated, because translating it failed or took too long; later lines are translated again. Lower case in English because it follows the line's text; it wraps with the line."
  )
}
