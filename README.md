<div align="center">

<img src="App/Vocula/Assets.xcassets/AppIcon.appiconset/icon_256x256.png" width="112" height="112" alt="">

<h1>Vocula</h1>

<p><b>Hold a key. Speak. The words appear where the caret is.</b><br>
Free dictation for macOS that runs entirely on your Mac.</p>

<a href="https://github.com/vitaly-kashtalyan/vocula/releases/latest/download/Vocula.dmg"><img src="Design/readme/download.svg" width="270" alt="Download Vocula for macOS"></a>

<sub>macOS 26 or later · Apple Silicon · no account, no trial, no paid version</sub>

<img src="Design/readme/demo.gif" width="760" alt="A TextEdit window. Three spoken phrases, in English, Polish and Russian, each appear as text a moment after they end.">

<sub>A real recording at real speed. Voices: Mozilla Common Voice (CC0).</sub>

[![Latest release](https://img.shields.io/github/v/release/vitaly-kashtalyan/vocula?style=flat-square)](https://github.com/vitaly-kashtalyan/vocula/releases/latest)
[![CI](https://img.shields.io/github/actions/workflow/status/vitaly-kashtalyan/vocula/ci.yml?style=flat-square&label=tests)](https://github.com/vitaly-kashtalyan/vocula/actions/workflows/ci.yml)
[![Licence: GPL-3.0](https://img.shields.io/badge/licence-GPL--3.0-blue?style=flat-square)](LICENSE)

<a href="#install">Install</a> ·
<a href="PRIVACY.md">Privacy</a> ·
<a href="LIMITATIONS.md">Limitations</a> ·
<a href="#build-it-yourself">Build it yourself</a>

</div>

## One gesture

<img src="Design/readme/gesture.svg" width="100%" alt="Hold the key in any app, speak, release: the text is at the caret.">

| Key | What it does |
| :-: | --- |
| <kbd>fn</kbd> | Hold to record. A press under 300 ms is discarded. |
| <kbd>esc</kbd> | Cancels the recording. |
| <kbd>⌃</kbd> <kbd>⇧</kbd> <kbd>L</kbd> | Switches to your next language. |

## Text in 32–36 ms, by running Parakeet Ultra on the Neural Engine

<img src="Design/readme/speed.svg" width="100%" alt="Time to recognise a phrase of 1.4 to 2.5 seconds on one M5 Pro: Parakeet Ultra 32 to 36 ms, Whisper 217 to 230 ms.">

<sub>Whisper was measured on whisper.cpp 1.9.2. M1 to M4 are unmeasured. <a href="https://vocula.app/parakeet-dictation-mac/">How it was measured</a></sub>

## 0 words sent out, by doing every step on your Mac

<img src="Design/readme/private.svg" width="100%" alt="The microphone, speech detector, recognition, clean-up and paste all run on your Mac. No words or sounds are sent. Models and updates come in from GitHub, subtitle languages from Apple.">

No telemetry, no analytics, no crash reports. [PRIVACY.md](PRIVACY.md) names
everything the app stores and every exception, such as a meeting you choose to
record.

<details>
<summary><b>Check it yourself</b></summary>

<br>

Watch the app's connections while you dictate, once the model is on disk:

```sh
nettop -p Vocula
```

Or find every place this repository's code reaches the network:

```sh
git grep -l "URLSession\|SUFeedURL" -- App/Vocula App/project.yml Sources
# App/Vocula/Meeting/MeetingDiarizerFetcher.swift  the speaker separation model
# App/Vocula/Models/ModelDownloader.swift          the speech, clean-up and subtitle models
# App/Vocula/Updates/UpdaterController.swift       hands the update check to Sparkle
# App/project.yml                                  the address of that check
```

One request is macOS's own, so the grep cannot find it: `.translationTask` in
`App/Vocula/Meeting/SubtitlesView.swift` lets macOS offer to download a subtitle
language from Apple.

The update check runs once a day until you switch it off, and sends nothing about
you. GitHub does count downloads, so the number of copies asking is public.

</details>

## 3.9 to 6.8 word errors per 100, by using a model built for European languages

<img src="Design/readme/accuracy.svg" width="100%" alt="Word errors per 100 words with Parakeet Ultra: Russian 3.9, German 4.2, English 4.9, Ukrainian 6.1, Polish 6.8.">

<details>
<summary><b>Which engine will I get?</b></summary>

<br>

| | Parakeet Ultra | Whisper Large v3 Turbo |
| --- | --- | --- |
| **You get it when** | all your languages are among its 25 | any of them is not |
| **Languages** | 25, all European | about 100 |
| **Runs on** | Neural Engine | GPU |
| **Download** | 555 MB | 1.6 GB |
| **English terms inside Russian or Ukrainian** | kept only some of the time | kept |

Change it any time in Settings → Models. The accuracy figures are Parakeet's;
Whisper was not run on that test.

</details>

## And the rest

| You get | Measured by | Because |
| --- | --- | --- |
| **A cleaner sentence** | about ½ s more per dictation | an optional local model drops filler words, and your own words are pasted if it loses a number, a "not" or a question |
| **No accidental commands** | 1 line per paste | line breaks become spaces, so a shell runs nothing by itself |
| **An encrypted history** | 1 sealed file per day, kept a year | the key is in your login keychain |
| **Calls written down** (beta) | speakers told apart in calls up to 2 hours | the recording is transcribed on your Mac when the call ends |
| **Live subtitles** (beta) | 25 languages heard | a second Parakeet listens to any call or video, Apple's Translation translates on your Mac, and another model on your Mac numbers the speakers if you ask |
| **Code you can check** | 2177 tests | every decision lives in a kit that needs no hardware to test |

## Install

1. [Download Vocula.dmg](https://github.com/vitaly-kashtalyan/vocula/releases/latest/download/Vocula.dmg), signed, and notarised by Apple.
2. Drag Vocula into Applications and open it from there. A copy opened from the
   disk image cannot update itself.
3. Allow Accessibility and Microphone. The speech model downloads by itself.

<details>
<summary><b>Permissions and disk space</b></summary>

<br>

| Permission | Why |
| --- | --- |
| Accessibility | to see the record key in other apps and paste with ⌘V |
| Microphone | to hear you |
| System Audio Recording | asked only when you first record a meeting or turn on Live Subtitles |

| On disk | Size |
| --- | --- |
| Parakeet Ultra | about 630 MB, and 1.2 GB free while it unpacks |
| or Whisper | about 1.6 GB |
| Clean-up, if you switch it on | about 1.5 GB |
| Speaker separation, for meetings | about 22 MB |
| Speaker names in live subtitles, if you tick them | about 200 MB |
| A recorded meeting | about 230 MB an hour, computed |

Memory use and the fine print are in [LIMITATIONS.md](LIMITATIONS.md#disk-and-memory).

</details>

## Good to know

- Speaking Russian or Ukrainian with many English terms? Choose Whisper.
- The interface comes in nine languages. Only English has been checked by a
  native reader.
- A dictated command waits at the shell prompt until you press Return. In vim's
  normal mode, letters are commands.

[Every known limitation](LIMITATIONS.md) is written down.

## Build it yourself

The download and this source are the same app. You need Xcode 27.2 or later.

```sh
brew install xcodegen                         # once
xcodebuild -downloadComponent MetalToolchain  # once
(cd App && xcodegen generate)                 # required on a fresh clone
xcodebuild -project App/Vocula.xcodeproj -scheme Vocula -configuration Debug \
  -skipPackagePluginValidation build
```

`./scripts/install-local.sh` builds a copy and installs it into `/Applications`.

> [!IMPORTANT]
> Your own build is signed ad-hoc, so macOS asks for Accessibility and Microphone
> again after every rebuild, and the encrypted history does not survive one. Point
> `App/Local.xcconfig` at your own Apple team to stop that; see
> `App/Local.xcconfig.example`.

<details>
<summary><b>Why Xcode 27.2, and what the build downloads</b></summary>

<br>

Xcode 26 builds a dependency's package trait without its compile condition,
which leaves FluidAudio's speaker separation out of the app.

Every dependency is pinned by version, commit or checksum in `App/project.yml`
and `Package.swift`: whisper.cpp, FluidAudio, MLX with swift-transformers, and
Sparkle. MLX compiles its Metal kernels from source, which needs the Metal
Toolchain, and ships a build-tool plugin, which needs
`-skipPackagePluginValidation`.

`App/Vocula.xcodeproj` is generated and is not in the tree. The binary is
`arm64` only: recognition needs the Neural Engine or the GPU of an Apple Silicon
Mac.

`git config core.hooksPath .githooks` turns on the formatting hooks. CI runs the
same checks.

</details>

<details>
<summary><b>Tests</b></summary>

<br>

```sh
swift test                       # the kit and both engines — no app, no hardware
./scripts/check-purity.sh        # VoculaKit must import Foundation only
./scripts/check-localization.sh  # every key has a translator comment
xcodebuild test -project App/Vocula.xcodeproj -scheme Vocula \
  -skipPackagePluginValidation -only-testing:VoculaAppTests
```

2177 tests: 1583 from `swift test` (the sum of the totals it prints, one per
test target), 560 in the hosted app bundle, 34 driving the real interface.
`swift test` never compiles `App/`, so a green run says nothing about whether
the app builds.

The UI tests take over the screen, so they run only with
`TEST_RUNNER_VOCULA_UI_TESTS=1`. `TEST_RUNNER_VOCULA_UI_LANG=de` runs them
against a translated interface; three of the 34 check English copy and skip then.

</details>

<details>
<summary><b>Where things are</b></summary>

<br>

| Path | What lives there |
| --- | --- |
| `Sources/VoculaKit` | Every decision. Foundation only, and all of it tested. |
| `Sources/VoculaWhisper` | Adapters over whisper.cpp. |
| `Sources/VoculaParakeet` | Adapters over FluidAudio, which runs Parakeet and separates speakers. |
| `App/` | Event taps, audio, Accessibility, pasteboard, Translation, UI. |

</details>

## Help wanted, except pull requests

A merged patch leaves its author's copyright in the tree, and the licence could
then never change without them. So pull requests are not accepted, but these are
welcome as [issues](https://github.com/vitaly-kashtalyan/vocula/issues):

- bug reports;
- measurements that contradict a number on this page;
- corrections to the eight translations no native reader has checked.

Forking needs no permission; a fork stays GPL-3.0. Report security problems
through [SECURITY.md](SECURITY.md).

## Licence

Copyright © 2026 Vitali Kashtalyan.

Vocula is free software: you may redistribute it and modify it under the terms
of the **GNU General Public License, version 3**, as published by the Free
Software Foundation. It is distributed in the hope that it will be useful, but
WITHOUT ANY WARRANTY — without even the implied warranty of MERCHANTABILITY or
FITNESS FOR A PARTICULAR PURPOSE. The full text is in [LICENSE](LICENSE), and
a copy travels inside every build.

The licences of the third-party components are in
`App/Vocula/Licenses/THIRD-PARTY.txt` and in Settings → Models.
