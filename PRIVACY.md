# Privacy

Vocula turns your speech into text on this Mac. Nothing you say and nothing you
dictate is sent anywhere.

This document describes what the app actually does, including the parts that are
not reassuring. If a sentence here is ever untrue of the code, the sentence is
the bug.

## While you dictate

The microphone is opened when you press the record key and closed when you
release it. The microphone has no wake word, no always-on capture and no buffer
running in the background. What other apps play is a separate matter while *Live
Subtitles (Beta)* are on: see *While Live Subtitles are on*, below.

**Two other things open it: a meeting you record, described in the next section,
and Settings → Microphone, only while you are looking at it.** Settings →
Microphone draws a live level meter beside the microphone in use, so you can see
that it hears you before you rely on it. That needs the input open, and macOS
shows its orange recording dot for as long as it is. It closes the moment you
leave that section or switch to another app; nothing is recorded, because the
levels are measured and the audio is dropped rather than kept; and a device
that costs something to open — a Bluetooth headset, or an iPhone offered over
Continuity Capture — is never opened this way unless you press Test, since
opening a headset takes it out of stereo.

**Dictation never saves audio.** It is recognised in memory and discarded;
there is no setting to keep it, and dictation writes no file it could be
recovered from. A meeting does save audio, and that includes what you dictate
while one records: the meeting holds the same microphone and keeps every sample
it hears, so your dictated words are in that meeting's recording, and the
meeting notes when each dictation began and ended. Once the meeting is
transcribed, those words are left out of its transcript, but they stay in its
recording, which is kept until you delete the meeting, and in any copy of it you
save. The next section says how.

Recognition runs entirely on this Mac, using a model downloaded from this
project's GitHub releases.
No audio, no text and no metadata about what you dictate leave the machine at
any point.

**Clean-up, if you switch it on, runs on this Mac as well.** A language model,
downloaded when you ask for it, rewrites the transcript to remove filler before it is pasted.
It sees that text and nothing else, and the code that runs it makes no network
request.
When its result loses a number, a negation or a question, or changes the
language, the text as recognised is pasted instead. History keeps the text as
recognised beside the cleaned-up one.

## Before you record a meeting

**While *Offer to record a call and to stop when it ends* is on** — it is until
you switch it off in *Meetings (Beta)* — Vocula asks macOS every two seconds
which apps are using the microphone and which are playing sound. That is all it
learns, never what they hear or play. When one app has done both for ten
seconds, Vocula takes it for a call and offers, in a small panel at the top
right of the screen, to record it; nothing records until you choose *Record*,
and each call is offered once. To name the app in the offer, Vocula reads where
the app sits on disk. None of this is stored or written to the diagnostic log.

## While you record a meeting

*Record Meeting (Beta)*, in Vocula's menu, records two tracks until you choose
*Stop Meeting*: your microphone, and the sound other apps play — the other side
of a call. It also stops by itself after 15 minutes in which neither track heard
anything, when the Mac goes to sleep, and when you quit Vocula. While *Offer to
record a call and to stop when it ends* is on, Vocula also offers to stop, in
the same small panel, once every app it took for a call during the recording has
not used the microphone for 30 seconds; the offer itself stops nothing until you
choose *Stop Recording*. It asks again during that recording only if the call
took the microphone back before you answered, and never during a recording in
which no app looked like a call. With the same switch on, Vocula also offers to
stop, in the same panel, any meeting in which neither track has heard anything
for two minutes, with or without a call — an in-person meeting too. That offer
rests only on the sound levels the meeting already measures for its 15-minute
stop: nothing new is read or stored, and it too stops nothing until you choose
*Stop Recording*. It goes away as soon as something is heard, and after *Keep
Recording* it asks again only once something has been heard and two more silent
minutes have passed. While it records,
and while Vocula transcribes recorded meetings afterwards, a second icon in the
menu bar says so; after a meeting that stopped by itself, stopped at sleep, or
could not start, after a transcript is ready, when one could not be made, and
when *Copy Transcript* in the menu could not read one, that icon stays to say so
until you dismiss it; a transcript that cannot be read from *Meetings (Beta)* is
reported in that window instead.

**While a meeting records, the Mac does not go to sleep by itself.** Vocula
holds an assertion against idle sleep for as long as the meeting lasts —
`pmset -g assertions` lists it as `vocula.meeting` — so the screen can still
sleep, but the Mac does not. Closing the lid or choosing Sleep still sleeps it,
and that ends the meeting. Any sound any app plays, however faint, counts as
something heard, so a meeting you forgot beside music or a video never reaches
its 15 silent minutes, and keeps the Mac awake until you stop it.

**The microphone stays open for the whole meeting**, and macOS shows its orange
dot for as long as it is. It is the microphone dictation would use at that
moment, taken from your order on Settings → Microphone, which the meeting reads
and never changes. A Bluetooth headset or an iPhone offered over Continuity
Capture is never opened for a meeting — holding one would take a headset out of
stereo for the whole call — so when dictation's microphone is one of those, the
meeting records other apps alone and says so.

**The sound other apps play is captured through macOS's System Audio Recording
permission**, which macOS asks for the first time you record a meeting or turn on *Live
Subtitles (Beta)*. That is everything this Mac plays, from every app, except Vocula's own sounds.

**After a meeting ends, Vocula transcribes it on this Mac**, together with any
earlier meeting still waiting, using its own copy of the recognition model
dictation uses and a speaker separation model — loaded only while it
transcribes, and nothing is sent anywhere. What your microphone heard becomes
lines labelled *Me*. What other apps played is split by voice into *Speaker 1*,
*Speaker 2*… numbered in the order they first spoke; a line no single speaker
can be given, and a whole call that could not be split (a failure, a split that
took too long, a meeting over two hours), is labelled *Others*. Two or more words of yours in a row that repeat what
other apps played within a second and a half are left out, as the call heard
back through your speakers — so a reply that repeats the other side's words
loses them. A very faint stretch of the call that mostly repeats what you said
within the last second and a half is left out whole, as your own voice coming
back from the other side. What you dictate during the meeting is left out too.
It runs alongside your dictation and alongside a meeting you record meanwhile,
which is transcribed after it. Quitting Vocula stops it, and a meeting that
ended because you quit is not transcribed then: both wait, audio and all, until
the next meeting you record ends. A meeting that ends before the speaker
separation model has arrived waits for it and is transcribed as soon as it
arrives; if 24 hours pass first, the next meeting's end transcribes it without
speakers, as *Others*. A meeting is transcribed once: after its transcript is written and
read back, Vocula never transcribes it again, so speech the model missed or
misheard — with Whisper, including speech in a language you have not ticked —
stays missing from the transcript, as does any piece of the recording that could
not be opened. Its audio is not deleted then: it stays, encrypted, until you
delete the meeting, and *Meetings (Beta)* can play it back and save a copy of
it. *Recorded meetings*, below, says where the recordings and transcripts are
kept, under which key, and how to play, save and delete them.

## While Live Subtitles are on

**With *Live Subtitles (Beta)* on** — a switch in Vocula's menu, below *Record
Meeting (Beta)* — a floating *Subtitles* panel shows what is said in the sound
other apps play, a call or a video, while they play it, whether or not a meeting
records. **The switch is remembered: while it is on, Vocula opens the panel and
listens to other apps by itself every time it starts**, at login too if it opens
at login, until you turn the switch off or close the panel, which turns it off.

It captures only while another app holds the Mac's sound output open or a
meeting records: it checks twice a second, and stops about ten seconds after the
last of them ends. When subtitles start it captures for about ten seconds either
way. While you dictate, and for up to about three seconds after, it neither
starts nor stops capturing by itself. The Mac does not go to sleep by itself
while it captures. The capture goes through the same System Audio Recording permission a meeting uses,
which macOS asks for the first time subtitles or a meeting start.

**Subtitles never open the microphone.** Only while a meeting records, and only
while *Show My Speech* is ticked in the panel's footer — it is there only then,
and not ticked at first — the panel also shows what you say into the microphone
the meeting records, each such line starting with *Me*, whether or not you are
muted in the call, since Vocula hears the microphone, not the call app; nothing
you say is shown from the sentence under way when a dictation starts until about
three seconds after it ends.

**Voices are told apart only while *Show Speakers* is ticked** in the panel's
footer; it is not ticked at first. Another model on this Mac then listens to
the same sound of other apps, never to your microphone, and a line starts with
*Speaker 1*, *Speaker 2*… in the order they are first named. It gives each
voice a number, does not know who anyone is, and does not recognise a voice from
one time to the next. Nothing about
a voice is written to disk, to the meeting or to the diagnostic log. What the
model keeps to tell the voices apart stays in memory only. It is dropped when you
untick the box or turn subtitles off and, after five minutes without sound, as
soon as sound returns. If the model hangs, it is dropped only when you quit
Vocula.

What is heard is recognised on this Mac by a Parakeet model that subtitles load
for themselves while they are on, and translated on this Mac by Apple's
Translation framework into a language macOS has installed, or not at all. The
sound stays in memory, a few minutes of it at most, until newer sound replaces it
or subtitles are turned off, and the text too — the last 500 lines, until
subtitles start again or Vocula quits. Neither is ever written
to disk, to the meeting or to the diagnostic log, and the recording and its
transcript are the same with subtitles or without. So that *Show My Speech* can
be ticked in the middle of a call, every recording, subtitles on or off, keeps
in memory a second buffer of the microphone's sound, which only subtitles read.

The panel floats over every Space and over full-screen apps; it carries macOS's
flag asking that other apps not be shown its contents, but whether a screen
share honours that has not been measured (see *What this does not protect you from*). The switch, the
two languages, the text size, *Show My Speech*, *Show Speakers* and where the
panel sits are remembered in Vocula's settings.

## Putting the text in place

Text is inserted by writing it to the system clipboard and sending ⌘V. That
means a dictation passes briefly through the macOS pasteboard, which other
applications can read. The app restores your previous clipboard contents a
second later — long enough for the app you dictated into to have read the
paste. The one exception: if your clipboard held more than 16 MB, it was never
copied and cannot be put back, so the clipboard is emptied instead. Losing what
you had there is a real loss, and the app records it in its diagnostic log; the
dictated text is not left behind.

Before inserting, Vocula checks what is focused. If the cursor is in a field
macOS identifies as a password field, the text is not inserted at all. Secure
input is treated differently, and the difference matters: if it is switched on
*while* you are dictating, the insert is refused; if it was already on when you
started, it is not treated as a block. A background terminal or password manager
holds that flag all day, so refusing on its value would refuse every dictation.

## What is stored on this Mac

**Your dictation history**, if you leave it switched on, in
`~/Library/Application Support/app.vocula.mac/History/` — one file per day.

Each file is encrypted. The key is held in your login Keychain and tied to this
app — but NOT, as this sentence claimed until it was measured, to this Mac; the
last point below says exactly what that costs. So:

- another program running under your account cannot read it silently;
- a copy of the file — in a backup, on another computer, on a USB stick — cannot
  be opened without the key;
- **re-signing the app can put the key out of reach and make the history
  unreadable.** The app never destroys the key to tidy up after that: it leaves
  such days on disk and skips them, so the situation is bad but not final. It
  does still delete them when *you* ask: a day you delete and a "delete
  everything" both remove the file whether or not it can be opened. The
  retention window does not, and that is deliberate — it can only see days it
  managed to read, and a login keychain still locked at startup makes every day
  unreadable at once, so a window that deleted what it could not open would
  destroy a whole history over a temporary condition. The cost is that
  ciphertext under a key you have lost may outlive the year. There is no
  export.

  **The key is NOT bound to this Mac, and we would rather say so than imply
  otherwise.** It is asked for as device-only, but measured: the attribute is not
  stored at all in the keychain the item actually lands in, and the keychain that
  would enforce it refuses this app for want of an entitlement it does not carry.
  So if you migrate this Mac to a new one and your login keychain comes along,
  the history is readable there. What still holds is narrower and worth stating
  exactly: the files alone are useless without the key, another program running
  as you cannot read the key silently, and the key is never put into iCloud
  Keychain.

Deleting is real. Removing a dictation rewrites that day's file without it;
clearing the whole history, or letting the retention window expire, deletes the
file outright. Anything left behind in unreclaimed disk blocks is encrypted and
cannot be read.

History is kept for **one year**, and there is no setting for the length: a
dictation is deleted 365 days after it was made. (It used to default to seven
days with a stepper to change it — that stepper is gone, and the window is
longer, so a copy of this document you remember is out of date.) You can switch
history off entirely, delete a single day, or delete everything at any moment —
all in Settings → History.

**Recorded meetings**, in `~/Library/Application Support/app.vocula.mac/Meetings/`
— a folder per meeting, named by a random identifier, holding the recording in
pieces three seconds long, its transcript once the meeting is transcribed, and
a header that says when the meeting started and ended, how it ended —
stopped by you, by itself, at sleep, at quit, or cut off — and when you dictated
during it. Nothing reaches that folder unencrypted: each piece, the transcript
and the header are sealed with AES-GCM in memory before they are written. The key is a second one in
your login Keychain — service `app.vocula.mac`, account `meetings`, separate from
the history's, account `history` — and what is said above about the history key
(what protects it, and that it is not bound to this Mac) is true of this one. It
is read when a meeting starts — if it cannot be read, the meeting does not
start — and again when Vocula transcribes meetings, after each meeting ends, while
*Meetings (Beta)* is showing in its window (when you open it, each time Vocula
comes back to the front on it, and around each thing you do there: open,
rename, pin, export, copy, play, save a recording, delete); those later reads
never create a key. A
meeting's header also holds the name you give it and whether you pinned it,
sealed like the rest. The folders' dates still show when a meeting was recorded and roughly how
long it ran.

A meeting's audio stays there, beside its transcript, until you delete the
meeting, and it is not small: each track is kept whole as 16 kHz mono 16-bit
samples — the sound of other apps through its silences too — which comes to
about 115 MB per track per hour, so about 230 MB for every hour of meeting you
keep. That is computed from the format, not measured. (Earlier versions deleted
the audio once the transcript was written, and a meeting they transcribed has no
audio left; a copy of this document you remember saying so is out of date.) If a
meeting cannot be transcribed, Vocula tries again after the next meeting you
record ends. The recording and the transcript stay until you delete the meeting
in *Meetings (Beta)* — that takes it out of the list at once and removes its
folder, recording and transcript from disk right after (if that removal fails,
the folder, still encrypted, waits for the next time the list is read); it
cannot be undone, and a pinned meeting cannot be deleted until you unpin it —
and nothing deletes one on a timer. Deleting the `Meetings` folder deletes
every meeting in it. The
History switch does not apply to meetings, and neither does deleting history — a
day or everything — nor the one-year retention.

*Copy Transcript*, in Vocula's menu below *Record Meeting* and *Live Subtitles*, and *Copy* in
*Meetings (Beta)* put the transcript you choose on the clipboard as Markdown — a
front-matter header with the meeting's name if you gave it one, its start in
UTC, its length and who spoke, then each line with its time from the start; with
*Include My Lines* unticked, only the other participants' lines (*Speaker N* and
*Others*). *Export…* writes the same
Markdown to a file you choose. After Vocula restarts the menu item is absent
until you open *Meetings (Beta)* or record a meeting, because the meeting key is
not read before then. *Open* shows a transcript in the window without writing it
anywhere. What you copy or export is yours, like anything you copy: Vocula's
encryption does not follow it.

A meeting that still has its recording shows a waveform on its row in
*Meetings (Beta)*. *Play Recording* decrypts its two tracks into memory, lays
them on the meeting's timeline with its silences, mixes them into one and plays
that through your Mac's output; nothing is written to disk to play it, one
meeting plays at a time, and playing stops when that meeting is deleted or any
meeting starts recording. A meeting never records Vocula's own sound as other
apps' sound, and because playing has stopped before a meeting starts, the
microphone does not hear it either. **Save Recording… writes the recording to a file you choose, and
that file is not encrypted**: Apple Lossless audio in an `.m4a`, 16 kHz, your
microphone on the left channel and the other apps on the right, everything the
meeting heard — what you dictated during it included. It is the one way a
meeting's audio leaves Vocula's encryption, and only when you ask for it; like
an export, the copy is yours.

**A diagnostic log**, `diagnostics.json`, is **not** encrypted, and this is
worth being precise about. It never contains a transcript: what may be written
is restricted to a fixed list of event names and short values, and anything
else is dropped before it reaches the file. But it does record *when* the app
was used and how a dictation ended when it ended badly. Someone reading it
learns that you dictated at 14:32 and how long you held the key — never what
the text was, and never which language you spoke. A dictation that simply
worked writes no outcome line; what it can write is a measurement of how unsure
the language detector was, as bare percentages that name no language, and, with
clean-up on, how long a slow pass took or why its result was not used. Lines
about a model name the recognition engine, which says whether one of your
languages is outside the 25 that Parakeet hears. A meeting writes a line when it
starts and one when it stops, saying why it stopped and how many seconds each
track recorded and held sound; a line when it closes an earlier meeting that was
cut off, when it lets the Mac go to sleep, and when it loses the microphone or
opens it again; each transcription pass that recognised any audio or wrote a
transcript writes one line
saying how many meetings it transcribed, how many seconds of audio and pieces it
went through, how many lines the transcripts hold and how many of your words were
dropped as echo, for how many seconds of your track the call's sound was found in it and removed, how many of the recording's three-second pieces it could not open, how long it took,
and which model it used — never the text. When a call could not be split into
speakers, a line says at which step and with which error code. Renaming, pinning, opening, copying,
exporting or deleting a meeting in *Meetings (Beta)*, and playing or saving its
recording, writes a line only when it fails, saying which of those and the error
code — never the meeting's name or text. *Live Subtitles (Beta)* write a line
only when a step fails — capturing other apps' sound, fetching or loading one of
their models, recognising, telling voices apart, translating, or preparing a
translation language — at most once per kind each
time they start, with the error code: never the text, and never a language.
There is a line for each other problem it ran into. It holds the last 2,000 events.
"Reveal the Diagnostic Log in Finder" in the menu takes you to it.

## What leaves this Mac

Three kinds of thing. Two go to this project's own GitHub releases, over HTTPS;
the third goes to Apple, only when you ask, and macOS sends it.

**The speech model and its voice-activity detector, by themselves, whenever a
launch finds them missing**: the first
launch; the first after an update that changes the engine, or after you pick an
engine on Settings → Models without downloading it; the first after a model was
removed — and at once when a model that will not load is replaced by Whisper. By
itself it never uses a connection macOS marks as expensive or Low Data — an
iPhone hotspot, a cellular link — and waits for another instead; Cancel on
Settings → Models, then its button, downloads on request over whatever you are
connected to. Which file is fetched depends on the languages your Mac lists and
the ones you ticked, so GitHub can tell whether one of them is outside the 25
that Parakeet hears. **The clean-up
model only when you ask for it.** **The speaker separation model (19 MB), by
itself, when a meeting starts recording and it is not on this Mac**: your first
meeting, any meeting started before it has arrived, and the next one after a
copy that would not load was deleted (at most once per launch). Unlike the speech
model, it also downloads over a connection macOS marks as expensive, such as an
iPhone hotspot; in Low Data Mode it waits for another connection. Because it
is fetched only at a meeting's start, the request tells GitHub, from your IP
address, that a meeting began on this Mac at that moment, and the file's public
download count shows how many copies have recorded one; nothing about the
meeting travels with it. **Parakeet Ultra (555 MB), for *Live Subtitles (Beta)*,
by itself, when subtitles start and it is not on this Mac** — when you switch
them on, or when Vocula opens with them on — whatever engine dictation uses. Subtitles fetch it with a downloader of their own, which, like the speech
model's, never uses a connection macOS marks as expensive or Low Data and waits
for another (the panel says so), retries a failed transfer, and stops when
subtitles stop. The request tells GitHub, from your IP address, that this Mac
fetched that model, which dictation may use too; it says nothing about a
meeting. **The model that names speakers in subtitles (153 MB), only while *Show
Speakers* is ticked, subtitles are on and it is not on this Mac**, over the same
connections as Parakeet for subtitles. That request tells GitHub, from your IP
address, that *Show Speakers* was ticked on this Mac.
Each file is verified against a checksum built
into the app, and a file that does not match it is deleted rather than used.

**A version check, once a day**, while the switch on Settings → Permissions is
on — it ships on, and you can turn it off there. A copy opened straight from its
disk image, or from the folder it was downloaded to, makes no check at all: the
updater refuses before asking. It asks for one small signed
XML file and nothing else. What GitHub learns from it is what any web server
learns from any request: your IP address, the app's name and version in the
User-Agent, and the shape of the TLS connection. Nothing about you, your
settings or your dictation travels with it. Sparkle can also attach a profile of
your Mac — the macOS version, the CPU, the model, the memory — and this app does
not enable that; the key that would is absent from its Info.plist.

Two consequences worth stating rather than burying. GitHub publishes a download
count for every release asset, so the number of copies asking is visible to
anyone who cares to look, including us — it is a count of requests and nothing
more, and we neither collect it nor act on it. And when you accept an update,
the binary you audited is replaced by one you have not; it is signed with the
same certificate and verified against a key compiled into the copy you already
trust, and it is built from this same public source, but it is a different file
than the one you checked.

An update is downloaded only when you choose to install it. Nothing is
installed until you say so. There are no accounts, no telemetry, no analytics
and no crash reporting.

**A translation language, from Apple, only when you accept it.** Subtitles
translate only between languages macOS has installed. When the Subtitles panel
opens with a pair that is not installed, or you choose one there or press
*Download Language…*, macOS offers
to download it from Apple; nothing downloads unless you accept, and the request is macOS's,
not Vocula's — Apple's terms cover it, not this document.

There is one way you can send something yourself: **Report a problem…** opens
*your* mail client with the diagnostic log attached. That log holds app and macOS
versions, the Mac model, per-dictation timings and outcomes, when a meeting
started and stopped, how much of it held sound and how long transcribing took,
and the identifier of an
audio device when one is lost or switched away from mid-dictation — never
transcript text. Nothing goes anywhere until you press Send, and you can read
and edit the attachment first.

## What this does not protect you from

Said plainly, because a privacy document that only lists its strengths is
advertising:

- **Someone using your unlocked Mac.** The key is available to the app while you
  are logged in, so anyone sitting at your machine can read your history in the
  app, and open, export, copy, play, save or delete any meeting in *Meetings
  (Beta)*, exactly as you can.
- **Software running as you with sufficient privilege.** The encryption raises
  the cost considerably, but a program that can drive the Keychain prompt or
  read this app's memory is a different class of problem.
- **A screen share showing the Subtitles panel.** It floats over every Space
  and full-screen app and carries macOS's flag asking that its contents not be
  shared with other apps, but whether Zoom, Meet or anything else sharing your
  screen shows it anyway has not been measured. Until it is, assume the people
  you share your screen with can read it — your own lines too, while *Show My
  Speech* is ticked.
- **What you dictate into.** Once text is inserted it belongs to the receiving
  application and whatever that application does with it.

FileVault is worth switching on regardless. It protects a Mac that is switched
off; the measures here protect one that is running.

## Removing everything

Delete the app, then delete
`~/Library/Application Support/app.vocula.mac/` — that folder holds the
history, the recorded meetings and their transcripts, the diagnostic log and the
downloaded models —
and `~/Library/Caches/app.vocula.mac/`, where an update is unpacked before it is
installed. The Keychain holds two keys under `app.vocula.mac`, accounts
`history` and `meetings`; both can be removed in Keychain Access, and without
the files they open nothing.

Settings and permissions are remembered elsewhere, and deleting the app does not
clear them: `defaults delete app.vocula.mac` removes your languages, key
bindings, microphone order, appearance, the *Live Subtitles (Beta)* switch with
its two languages, text size, *Show My Speech* and *Show Speakers*, and where the
Subtitles panel sits, and `tccutil reset Microphone app.vocula.mac`, `tccutil reset
Accessibility app.vocula.mac` and `tccutil reset AudioCapture app.vocula.mac`
withdraw the three permissions — quit Vocula
first: a reset under a running copy can stall the Mac's keyboard. If you built
the app yourself, `./scripts/uninstall-local.sh` does all of this and reports
what it found. A login-item registration is the one thing no script can reach —
remove it in System Settings → General → Login Items.
