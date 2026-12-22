# Reporting a security problem

Vocula installs a global event tap, holds Accessibility, pastes into whatever
application is focused, keeps a year of dictation history encrypted under a
key in your login keychain, and records and transcribes meetings on disk,
encrypted under a second key there. A defect in any of those is worth telling me about
before it is public.

**Use GitHub's private vulnerability reporting** — the *Report a vulnerability*
button under this repository's Security tab. It opens a thread only you and I
can read. Please do not open a public issue for anything in the list below.

## In scope

- Reading, decrypting or corrupting the history files, a recorded meeting or its
  transcript, or
  either of their keychain keys.
- Getting text inserted somewhere that should have been refused — a password
  field, or anything reached while secure input is up.
- Anything that makes the app record audio outside a dictation or a meeting you
  started, listen to other apps while neither a meeting records nor *Live
  Subtitles (Beta)* are on, keep recording after *Stop Meeting*, an automatic stop, sleep or
  quit, or transmit audio or a transcript at all.
- Subtitle text reaching the disk, the diagnostic log or the network, or *Live
  Subtitles (Beta)* subtitling your microphone while *Show My Speech* is off or
  no meeting records, or showing anything you say during a dictation.
- Telling voices apart while *Show Speakers* is off, or from your microphone, or
  anything about a voice reaching the disk, the log or the network.
- Code execution through a model download, a build script, or a workflow here.

## Not in scope

- Anything that needs code already running as you on an unlocked Mac. That
  threat model is stated plainly in [PRIVACY.md](PRIVACY.md) and is not
  defended against.
- The dictated text passing through the system pasteboard for about a second.
  It is how insertion works, and PRIVACY.md says so. Likewise a meeting
  transcript you copy yourself (*Copy Transcript*, *Copy*) or export to a file
  (*Export…*): from there it is yours.

## What to expect

One person, not a team. I will acknowledge within a week and say what I intend
to do about it. Pull requests are still not accepted — see
[CONTRIBUTING.md](CONTRIBUTING.md) for why — so send the finding and, if you
have one, the measurement behind it; writing the fix will be my job.
