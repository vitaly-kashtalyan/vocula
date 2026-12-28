# Known limitations

Stated here rather than discovered later.

- **Moving from Parakeet v3 to Parakeet Ultra leaves the old model behind.**
  Someone who used Parakeet v3 finds Parakeet Ultra selected, and it downloads
  by itself, 555 MB; Whisper, if it is on disk, dictates meanwhile. The app never
  deletes
  `~/Library/Application Support/app.vocula.mac/Models/parakeet-tdt-0.6b-v3/`
  (about 470 MB) or a `parakeet-tdt-0.6b-v3.zip` left beside it; delete them by
  hand once Ultra works.
- **An update moves you to Parakeet Ultra unless you picked an engine, or speak
  a language it cannot hear.** If you never chose an engine on Settings → Models,
  this version chooses one from your languages at its first launch: when all of
  them are among Parakeet's 25, it selects Parakeet Ultra and downloads it by
  itself, 555 MB. Whisper keeps dictating until Ultra arrives and then stays on
  disk (1.62 GB); the app never deletes it. Parakeet spells an English term
  inside Russian or Ukrainian speech in Latin only some of the time, and never
  when one language is pinned; for mixed technical speech Whisper is the better
  engine. To go back, pick Whisper on Settings → Models.
- **A Parakeet Ultra that will not load on your Mac is replaced by Whisper.** The
  app deletes it, selects Whisper — which hears every language — and downloads
  Whisper by itself (1.6 GB) when it is not on disk — at the next launch if the
  clean-up model is downloading. It stays on Whisper, even if
  you had picked Ultra, until you pick Ultra again on Settings → Models.
- **A dictation in progress when a model the app downloaded by itself arrives
  can be lost.** Recognition restarts on the new model, waiting at most three
  seconds for a dictation still in flight.
- **Dictation's automatic download does not say when it is waiting or has given up.**
  On an iPhone hotspot, with Low Data Mode or with no network, Status reads
  "downloading 0%" until ordinary Wi-Fi or Ethernet returns. A transfer that
  keeps failing — a lost network or a server error — stops after four attempts
  until the next launch; with too little free disk it does not start at all; and
  a file that fails its checksum or will not expand is deleted and downloaded
  again in full at every launch. Neither reaches the screen; Settings →
  Diagnostics records both, and "Download what is missing" on Settings → Models
  shows the error.
- **Turning clean-up off after its progress bar has filled does not undo the
  download.** Off while the downloaded archive is being moved into place and
  checksummed leaves the 1.49 GB archive at
  `~/Library/Application Support/app.vocula.mac/Models/vocula-cleanup-2b-v1.zip`;
  turning clean-up on again deletes it and downloads all of it again. Off once
  expansion has started leaves the finished 1.56 GB model in
  `vocula-cleanup-2b-v1/` and removes the archive. While clean-up stays off,
  nothing in the app removes either; delete them by hand.
- **One of dictation's models downloads at a time.** While the speech model's automatic
  download waits for a good network or runs, turning clean-up on starts nothing
  and its `Load` is greyed out; Settings → Models' Cancel releases it, and `Load`
  fetches the clean-up model once the downloader is free. Turning
  clean-up on first holds the speech model back until the 1.49 GB clean-up model
  is done or you turn clean-up off; the speech model then downloads at the next
  launch, or with "Download what is missing" on Settings → Models. The speaker
  separation model has a downloader of its own, which starts when a meeting
  starts and can run beside these; Parakeet for *Live Subtitles (Beta)* has one
  too, which starts when subtitles start. The model that names speakers in them
  has its own as well, which starts once Parakeet has loaded, if *Show Speakers*
  is ticked. No model is fetched by two downloaders at once: while subtitles fetch
  Parakeet, dictation's request for it is refused — Settings → Models says it is
  being downloaded for Live Subtitles, and dictation's own automatic download of
  it is not tried again until the next launch — and while dictation fetches it,
  subtitles wait and the panel does not say so.
- **A language Parakeet cannot hear, missing from your Mac's language list,
  lands you on Parakeet.** The engine is chosen from the languages ticked in
  Vocula and the ones listed in System Settings → Language & Region. Someone on
  an English Mac who speaks Japanese — or another language outside Parakeet's
  25 — starts on Parakeet, and that language is absent from Languages until
  Whisper is picked on Settings → Models; it then downloads with "Download what is
  missing", or by itself at the next launch.
- **A copy run from its disk image, or from the folder it was downloaded to,
  never updates.** The updater refuses to replace an app on a read-only volume —
  the mounted disk image, or the read-only copy macOS runs a downloaded app from
  until the Finder has moved it — and such a copy does not even ask whether a
  newer version exists. Settings → Permissions says so at the top. Quit Vocula,
  drag it by itself into Applications in the Finder (if it is already there, drag
  it out and back in), and open it from there.
- **Record Meeting is a beta.** After a meeting ends, Vocula transcribes it on
  this Mac into lines labelled *Me* (your microphone, however many people sit at
  it) and *Speaker 1*, *Speaker 2*… (the people in what other apps played,
  numbered in the order they first spoke and told apart on this Mac) — a line no
  single speaker can be given, two people at once, reads *Others*, and so does the
  whole call when the separation fails, takes too long, or the meeting ran over
  two hours. On speakers your microphone hears the other side too, so before your
  lines are recognised, what the call played is silenced on your track, found by
  comparing the two; a word you say over the other side can go with it unless
  you are clearly louder at your microphone than the speakers. Speech the model misses is
  missing from the transcript, and so is a reply of yours that repeats, two words
  or more in a row, what the other side just said, which is dropped as echo; a very faint reply of theirs that mostly repeats what you just said is dropped too, as your own voice coming back; what you dictate during it is left out. A meeting ended by quitting Vocula, or one whose transcription a quit
  interrupted, is transcribed after the next meeting you record ends. A meeting
  that ends before the speaker separation model has arrived shows as not
  transcribed, under a line saying how much of the model has arrived, and is
  transcribed as soon as the model arrives — it is fetched when
  a meeting starts, over any connection, a personal hotspot included, but never
  in Low Data Mode; if 24 hours pass first, the next meeting's end transcribes it with *Others*. A copy of that model that will not load is
  deleted and fetched again at the next meeting's start, once per launch.
  *Meetings (Beta)*, in the window below *Clean-up*, lists every meeting it can
  open and
  opens, renames, pins, exports as Markdown, copies and deletes one, and plays
  or saves its recording; a pinned meeting cannot be deleted. *Copy Transcript* in the menu copies a transcript
  as Markdown, with or without your own lines (*Include My Lines*); after Vocula
  restarts it is absent until you open *Meetings (Beta)* or record a meeting,
  because the meeting key is not read before then. A meeting keeps its
  recording, encrypted, until you delete it — a waveform on its row says it
  has one — and is transcribed once. *Play Recording* plays its two tracks
  mixed into one, and stops when any meeting starts recording; *Save
  Recording…* writes them to an Apple Lossless `.m4a`, 16 kHz, your
  microphone on the left channel and the other apps on the right, for use
  elsewhere. This version still cannot transcribe a meeting again, and a
  meeting transcribed by a version that deleted its audio has none to play. A
  Bluetooth headset's or an iPhone's microphone is never recorded in a meeting:
  when dictation uses one, the meeting records other apps alone, and *Show My
  Speech* shows nothing.
- **Live Subtitles (Beta) is a beta.** Ticked in the menu below *Record Meeting
  (Beta)*, it opens a floating *Subtitles* panel showing what is said in the
  sound other apps play, at once and each time Vocula starts, until you untick it
  or close the panel. It hears every app at once and cannot be told to follow
  one; only Vocula's own sounds are left out, so VoiceOver's speech is probably
  subtitled too (not measured). Unless a meeting records, it listens only while
  something plays, so up to
  about half a second at the start of a sound after a silence is not heard, and a
  sound that starts after a silence while you dictate is not heard until about
  three seconds after you finish. A program that keeps the sound output open in
  silence keeps it listening, and the Mac awake. Once its model has arrived, the
  panel says when it cannot listen: after 15 seconds of an unanswered permission
  dialog, after a minute of listening if it has heard nothing but silence since it
  started, or when listening fails or delivers nothing; only then does it try again by
  itself, at most once a minute. A Parakeet that failed to download or load is not
  tried again until you turn subtitles off and on, or restart Vocula. While a
  meeting records, *Show My Speech* appears in the panel's footer (it is not
  ticked at first) and adds what you say into the meeting's microphone, each such
  line starting with *Me*; without a recording your own speech is never shown.
  Other apps' sound and your speech are both recognised by a Parakeet Ultra of its own (never Whisper, whatever
  dictation uses, so only Parakeet's 25 languages) and translated by
  Apple's Translation framework into a language macOS has installed; a line it
  cannot translate is shown as said, with a note saying why. When a language is
  missing, *Download Language…* opens macOS's own offer; macOS does not say how
  far a download has got, so the panel cannot either. *Speech* tells the
  translator what is spoken — English unless you pick another — and never steers
  recognition; *Automatic* never detects Estonian, Latvian,
  Lithuanian, Maltese or Slovenian, and gives a sentence under 30 characters the
  last language it detected. Your own lines are always detected automatically,
  whatever *Speech* says, so yours in one of those five languages are not
  translated correctly. A new choice applies from the next line; earlier lines
  are never translated again. A line ends where a meeting's transcript would end
  a sentence, so an abbreviation such as "Dr." can split one. While you dictate,
  subtitles pause, and only the last 14 seconds they heard of the other side
  before they resume are subtitled; of yours, nothing is shown from the sentence under way
  when a dictation starts until about three seconds after it ends, or just after
  you cancel it. The panel floats over every Space and full-screen app; whether
  a screen share shows it is not measured. It cannot be reached from the
  keyboard — the mouse and VoiceOver only — and VoiceOver hears each of its
  status lines once each time subtitles start, and those about speaker names again
  each time you tick *Show Speakers*, except, while a meeting records,
  those about hearing other apps, and never the subtitles. The text stays in memory, the
  last 500 lines, and is never saved. The switch, the languages, the
  text size, *Show My Speech*, *Show Speakers* and where the panel sits are
  remembered. A Parakeet that will not load says so in the panel and is not deleted. Once
  subtitles have installed Parakeet, dictation may run it while its own model is
  not ready, and a dictation that finds it unreadable deletes the copy subtitles
  use. On speakers the microphone also hears the other side, so the panel
  silences what the call played on your line the same way the transcript does;
  until it has heard enough of the call to tell whether your microphone hears
  it — usually the first four seconds — what you say while they talk is not
  shown. Speech of yours too quiet to reach 1% of the microphone's full scale
  is not shown live either, though it is recorded and transcribed. While *Show
  My Speech* is ticked, the other side's lines can come a little later — about a
  tenth of a second, measured — as one model recognises both in turn.
- **Speaker names in Live Subtitles are a guess, and they come late.** Tick *Show
  Speakers (+3 s)* in the panel's footer and, once the model has loaded, each new
  line of the other side starts with *Speaker 1*, *Speaker 2*… in the order they
  are first named. The line itself appears when it always did; its name follows,
  up to about 3 seconds later, or after your dictation if you start one in
  between. A line in which no voice holds at least 70% of the talk, as when two
  people speak at once, stays without a name. Measured on lines that one person
  speaks: in three English meetings of four people 98.5% got a name and 98.2% of
  those names were right; in 13 Russian phone calls 95.0% got a name and 94.1% of
  those were right. Over all lines of those calls, the ones two people share
  included, 8% carried a wrong name, and 32% in the worst call, where one person
  was given two numbers. Similar voices can share a number. At most eight
  voices are told apart: a ninth takes somebody's number until you untick the box
  and tick it again. After five minutes without sound from other apps the numbers
  start from 1 again, and the older names go when the next line appears. The
  numbers need not match those in the meeting's transcript, which a different
  model writes from the whole recording. If the model cannot be downloaded, will
  not load or stops working, the panel says so, subtitles go on without names,
  and unticking and ticking the box tries again. Unticking removes *Speaker 1*,
  *Speaker 2*… from the lines already in the panel for good; ticking again names
  only new lines, from *Speaker 1*. If the message keeps coming back, quit and
  reopen Vocula. If it still does, the copy on disk may be damaged, and Vocula
  does not delete it: untick the box, delete
  `~/Library/Application Support/app.vocula.mac/Models/live-diarizer-25a90f9`
  and tick it again. Unticking alone leaves the model on disk.
- **A meeting keeps the Mac awake.** While one records, Vocula holds an
  assertion against idle sleep, `vocula.meeting` in `pmset -g assertions`;
  closing the lid or choosing Sleep still sleeps the Mac, and ends the meeting.
  A meeting stops by itself only after 15 minutes in which nothing was heard,
  and any sound from any app counts, however faint — so a meeting forgotten
  beside music or a video keeps the Mac awake until you choose *Stop Meeting*.
- **A dictated command lands at a shell prompt; it does not run itself.** The
  transcript is folded to one line before it is pasted — and so is whatever the
  clean-up model returns — so nothing in it carries a Return. A modal editor is the exception that remains: in vim's normal mode
  the letters are commands, and what protects you there is the terminal's
  bracketed paste rather than anything this app does. Measured: Terminal.app
  performs it, tmux does not.
- **Word counts split on whitespace**, which is honest for the languages this
  has been measured in and wrong for Chinese.
- **The interface is translated into nine languages and reviewed in one.**
  English is the source; German, Spanish, French, Italian, Polish, Portuguese
  (Brazil), Russian and Ukrainian are complete drafts waiting on a native
  reader. Correcting one is the single most useful thing you could send.

## Disk and memory

- Disk for the speech model, which downloads by itself at first launch: about
  630 MB for Parakeet Ultra once installed (a 555 MB download that needs about
  1.2 GB free while it expands), or about 1.6 GB for Whisper
  Large v3 Turbo when one of your languages is outside Parakeet's 25 or macOS
  does not list them, plus the
  voice-activity detector either way; and about 1.5 GB more for the clean-up
  model, downloaded when you ask for it — by switching clean-up on, or with its
  `Load` button. Recording a meeting adds about 22 MB for the speaker separation
  model (a 19 MB download), and *Live Subtitles (Beta)* need Parakeet Ultra — the
  same 630 MB dictation uses, downloaded for subtitles even when dictation uses
  Whisper. Ticking *Show Speakers* there adds about 200 MB for the model that
  names speakers (a 153 MB download). A recorded meeting takes about 230 MB an hour, and that space
  stays taken until you delete the meeting in *Meetings (Beta)*: each of its two
  tracks is stored whole as 16 kHz mono 16-bit samples, the other apps' track
  through its silences too, which is about 115 MB per track per hour, computed
  from that format, not measured; the transcript beside it adds little. Transcribing holds a second
  copy of the recognition model in memory for as long as it runs, and while it
  splits a call into speakers up to about 0.8 GB more for a meeting of an hour
  (measured: 0.65 GB at 30 minutes, 0.77 GB at an hour); a meeting over two
  hours is not split. Every recording also holds one more buffer of the
  microphone's sound for subtitles, on or off, and subtitles hold one of other
  apps' sound while they are on: each two 30-second halves at the rate its sound
  arrives, about
  11.5 MB at 48 kHz and up to about 92 MB at 384 kHz — computed, not measured.
  For as long as they are on, subtitles hold a Parakeet of their own in memory,
  which has not been measured. While *Show Speakers* is ticked they also hold the
  model that names speakers, about 140 MB, measured on the model alone, and up to
  two minutes of sound it has not reached yet, about 8 MB, computed. Playing a recording holds it decrypted in memory, about
  230 MB per hour of meeting while it is put together and about 115 MB while it
  plays; saving one holds about 230 MB per hour while it is written — computed
  from the format, not measured.
