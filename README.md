<p align="center"><img src="rust/desktop/pip/icon-512.png" width="160" alt="Bobnevis icon"></p>

<h1 align="center">Bobnevis</h1>
<p align="center"><a href="README.fa.md">فارسی</a></p>

Bobnevis transcribes Persian and English audio offline on macOS, Windows and Linux.
Record a conversation or drop an audio file onto a sheet. Click a word to hear it again,
then export your transcript as Markdown or subtitles.

The desktop app is built with Rust and GPUI. Each download includes TinyASR for speech
recognition and Bina for title and tag suggestions. Dictation history is stored locally
by default. You can turn it off in Settings.

## Download the desktop preview

[Bobnevis 0.1.1 Preview 1](https://github.com/barbodak/bobnevis/releases/tag/v0.1.1-preview.1) · Manual updates

| Platform | Download | Getting started |
|---|---|---|
| macOS 14+ on Apple silicon | [DMG](https://github.com/barbodak/bobnevis/releases/download/v0.1.1-preview.1/Bobnevis-macOS-arm64.dmg) | Drag Bobnevis into Applications. The app is ad hoc signed and has no Apple notarization. |
| Windows 10/11 x64 | [Portable ZIP](https://github.com/barbodak/bobnevis/releases/download/v0.1.1-preview.1/Bobnevis-Windows-x64.zip) | Extract the entire folder and open `Bobnevis.exe`. [Windows notes](rust/windows/README.md) |
| Linux x86-64 | [AppImage 0.1.0](https://github.com/barbodak/bobnevis/releases/download/v0.1.0-preview.1/Bobnevis-x86_64.AppImage) | Mark the file executable and run it. [Linux notes](rust/linux/README.md) |

[Build and use Bobnevis](rust/README.md) · [Design and diagrams](rust/plan.html) · [Mac and Windows checksums](https://github.com/barbodak/bobnevis/releases/download/v0.1.1-preview.1/SHA256SUMS) · [Linux checksums](https://github.com/barbodak/bobnevis/releases/download/v0.1.0-preview.1/SHA256SUMS)

**Updating from the previous Rust preview?** Quit Bobnevis first. On Mac, use Quit in the menu bar, then drag the new app into Applications and choose Replace. On Windows, extract the full ZIP into a fresh folder and update your shortcuts. Your sheets, recordings, preferences and dictation history are stored separately. Keep imported files in their original locations.

On macOS, run `scripts/build-release.sh` to create `build/Bobnevis.dmg`.

## Licensing

The [Rust core](rust/Cargo.toml) and [desktop app](rust/desktop/Cargo.toml) declare
[GPL-3.0-or-later](LICENSE). The original Bobnevis source, including the legacy Swift app,
retains its [MIT notice](LICENSES/MIT.txt).

The [TinyASR runtime](https://github.com/dkaraush/tinyasr/tree/39021c5372df3d311c9968583c60331e03ab097b)
and [bundled speech models](https://huggingface.co/TelegramMessenger/TinyASR/tree/7a22af6ecb5b28aab96afb92be6b528b079a4d7d)
use GPL-3.0-or-later. Builds that link TinyASR are distributed under the GPL.
[Build instructions](rust/README.md) and the [pinned runtime and model revisions](rust/prepare.sh)
are included in this repository. The Bina model and tokenizer use [Apache-2.0](rust/Bina-LICENSE.txt).
[Font licenses](App/Resources/Fonts/FONTS-LICENSES.md) are listed separately.

## Deprecated Swift

The previous Mac app uses a separate library. Build it with `scripts/build-release.sh --deprecated-swift`.

<details>
<summary>Previous Swift documentation</summary>

Bobnevis turns Persian (and English) speech into clean text, entirely on your Mac.

- **Projects, like a chat.** Drop voice files into a project and the transcripts stack up in order:
  file name · time · duration, then the text. Add more files later and keep going.
  Telegram/WhatsApp `.ogg` voice notes, m4a, mp3, wav, flac and video files all work.
- **Live microphone.** Press the mic in a project and watch the text appear as you talk.
  Only the text is kept; the audio is thrown away.
- **Dictate into any app.** Tap <kbd>Right ⌥</kbd> (or <kbd>⌥ Space</kbd>, Fn/🌐, Right ⌘; all changeable) in any
  text field and speak Farsi. Words are typed live as you talk, and the final text is corrected in place when
  you stop. Tap to start and stop, or hold to talk. <kbd>Esc</kbd> cancels; <kbd>⌃⌘V</kbd> pastes the last dictation again.
- **Proper Persian text.** Persian «ی» and «ک», half-spaces (می‌خواهم، کتاب‌ها), and
  right-to-left text with English words kept in the right place.
- **Swappable models.** Whisper Large v3 Turbo by default, plus Large v3, a compact build
  for 8 GB Macs, Small, or any custom WhisperKit model from Hugging Face (e.g. a Persian fine-tune).
  Already have MLX Whisper models from `mlx_whisper`? Bobnevis finds them in your Hugging Face cache and
  can use them directly (needs Python with `mlx-whisper`).
- **Telegram TinyASR.** Choose **Settings → Models → Telegram TinyASR** to download about 72 MB once.
  Persian uses the dedicated Farsi pack. English uses the English/Persian pack. Auto selects one
  language per recording. Live dictation, files, playback highlighting and subtitles use on-device
  recognition with word timings. Speaker detection still uses SpeakerKit separately.
- **Private by design.** No account, no cloud, no telemetry. Models download once from
  Hugging Face; after that it works offline.

## Install

1. Download `Bobnevis.dmg` from [Releases](../../releases) and drag Bobnevis to Applications.
2. The app isn't notarized yet, so the first time **right-click Bobnevis → Open → Open**.
   If macOS still refuses, run `xattr -dr com.apple.quarantine /Applications/Bobnevis.app`.
3. Follow the welcome screens: pick a model (about 1.6 GB for the recommended one), then allow
   the Microphone and Accessibility permissions (Accessibility is what lets Bobnevis type into other apps).

Requires macOS 14 or later on an Apple Silicon Mac (M1 or newer).

## Accuracy

Measured with `bobnevis-cli bench` on 100 clips of the [FLEURS](https://huggingface.co/datasets/google/fleurs)
Persian test set, on an M4 Pro (WER and CER after removing punctuation, diacritics and half-spaces):

| Model | Engine | WER | CER | Speed |
|---|---|---|---|---|
| Whisper Large v3 Turbo + Persian prompt | WhisperKit (CoreML) | 22.3% | 6.3% | 9.5× realtime |
| Whisper Large v3 Turbo + Persian prompt | MLX | 22.3% | 6.6% | 24.8× realtime |
| Whisper Large v3 Turbo, no prompt | MLX | 28.3% | 6.9% | 24× realtime |

The Persian decoding prompt Bobnevis uses cuts word errors by about a fifth. Persian fine-tuned models
should do much better; support for them is on the roadmap.

## Build from source

```bash
git clone https://github.com/barbodak/bobnevis && cd bobnevis
scripts/prepare-tinyasr.sh     # requires Xcode and stable Rust (rustup) on Apple Silicon
open Bobnevis.xcodeproj        # then Run
```

- The project is generated from `project.yml` with [XcodeGen](https://github.com/yonaskolb/XcodeGen)
  (`brew install xcodegen && xcodegen generate`). The generated project is committed.
  Run the preparation script before opening Xcode or running SwiftPM tests on a fresh checkout.
  It builds a pinned TinyASR static XCFramework, without fetching model weights.
  End users need neither Rust nor Python for TinyASR.
- Builds are ad-hoc signed by default. macOS forgets permissions when the signature changes, so to keep
  Microphone/Accessibility across rebuilds, copy `Config/Local.example.xcconfig` to `Config/Local.xcconfig`
  and put your team ID in it.
- `scripts/build-release.sh` builds a Release `.app` and a `.dmg` in `build/`.

### Layout

| Path | What |
|---|---|
| `App/` | The SwiftUI app: UI, design system (`App/Design/Theme.swift` holds every color, font and radius), app services |
| `Packages/BobnevisKit/Sources/BobnevisCore` | Audio decoding (AVFoundation + Ogg/Opus), WhisperKit engine, live streaming, model downloads, Persian text cleanup |
| `…/BobnevisStorage` | SwiftData models (projects and transcripts) |
| `…/BobnevisDictation` | Typing into other apps (`LiveTyper`), Accessibility helpers |
| `…/BobnevisIntegrations` | The plug-in contract for add-ons, e.g. a future local Telegram bot transcriber |
| `…/bobnevis-cli` | Developer CLI: `swift run -c release bobnevis-cli transcribe file.ogg` |

To try TinyASR from the command line after the preparation step, run

```bash
cd Packages/BobnevisKit
swift run bobnevis download tinyasr
swift run bobnevis transcribe recording.ogg --model tinyasr --lang fa
swift run bobnevis transcribe recording.ogg --model tinyasr --lang auto --format srt
```

Set `BOBNEVIS_TINYASR_TEST_MODELS` to the downloaded folder printed by the CLI to include native inference in the tests.
Run the tests with `cd Packages/BobnevisKit && swift test`.

## Credits

[WhisperKit](https://github.com/argmaxinc/WhisperKit) (MIT) ·
[OpenAI Whisper](https://github.com/openai/whisper) models (MIT) ·
[KeyboardShortcuts](https://github.com/sindresorhus/KeyboardShortcuts) (MIT) ·
[libopus](https://opus-codec.org) via [swift-opus](https://github.com/alta/swift-opus) (BSD) ·
[Vazirmatn](https://github.com/rastikerdar/vazirmatn) font (OFL)

</details>
