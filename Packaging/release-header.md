**Dictation that never leaves your Mac.** Hold a key, speak, and the words land
where your cursor already was — in any application, in any of the 100 languages
Whisper knows.

No account, no subscription, no server, and nothing you say ever leaves your
Mac. That is checkable rather than promised: the app reaches the network for two
things, both from this repository's own releases — it fetches a model when one it
needs is missing (the speech model at launch, the speaker separation model when a
meeting starts recording, Parakeet when Live Subtitles start without it, and,
only if you ask for them, the clean-up model and the model that names speakers in
subtitles), and asks once a day whether a newer
version exists. A subtitle translation language this Mac lacks, picked or
already chosen when the Subtitles panel opens, lets macOS offer to download it
from Apple.

### Install

Open **Vocula.dmg**, drag Vocula into Applications and open it from there —
a copy opened straight from the disk image cannot update itself. Vocula downloads
its speech model by itself as soon as it starts — 555 MB, or 1.6 GB when one of your
languages needs Whisper; allow the microphone and Accessibility meanwhile.

Requires macOS 26 and Apple Silicon. `Vocula.zip` is the same build, for
scripts and package managers.

Free software under the GPL-3.0 · [what it stores](https://github.com/vitaly-kashtalyan/vocula/blob/main/PRIVACY.md) · [read the source](https://github.com/vitaly-kashtalyan/vocula)
