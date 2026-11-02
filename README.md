<p align="center"><img src="docs/icon.png" width="160" alt="Bobnevis icon"></p>

<h1 align="center">Bobnevis</h1>
<p align="center"><b>Farsi speech-to-text for the Mac: on-device, private, and fast.</b><br>
<a href="README.fa.md">فارسی</a></p>

Bobnevis turns Persian (and English) speech into clean text, entirely on your Mac.

- **Projects, like a chat.** Drop voice files into a project and the transcripts stack up in order:
  file name · time · duration, then the text. Add more files later and keep going.
  Telegram/WhatsApp `.ogg` voice notes, m4a, mp3, wav, flac and video files all work.
- **Live microphone.** Press the mic in a project and watch the text appear as you talk.
  Only the text is kept; the audio is thrown away.
- **Dictate into any app.** Press <kbd>⌥ Space</kbd> (changeable) in any text field and speak Farsi.
  Words are typed live as you talk. Tap to start and stop, or hold to talk.
- **Proper Persian text.** Persian «ی» and «ک», half-spaces (می‌خواهم، کتاب‌ها), and
  right-to-left text with English words kept in the right place.
- **Swappable models.** Whisper Large v3 Turbo by default, plus Large v3, a compact build
  for 8 GB Macs, Small, or any custom WhisperKit model from Hugging Face (e.g. a Persian fine-tune).
- **Private by design.** No account, no cloud, no telemetry. Models download once from
  Hugging Face; after that it works offline.

## Install

1. Download `Bobnevis.dmg` from [Releases](../../releases) and drag Bobnevis to Applications.
2. The app isn't notarized yet, so the first time **right-click Bobnevis → Open → Open**.
   If macOS still refuses, run `xattr -dr com.apple.quarantine /Applications/Bobnevis.app`.
3. Follow the welcome screens: pick a model (about 1.6 GB for the recommended one), then allow
   the Microphone and Accessibility permissions (Accessibility is what lets Bobnevis type into other apps).

Requires macOS 14 or later on an Apple Silicon Mac (M1 or newer).

## Build from source

```bash
git clone https://github.com/barbodak/bobnevis && cd bobnevis
open Bobnevis.xcodeproj        # then Run
```

- The project is generated from `project.yml` with [XcodeGen](https://github.com/yonaskolb/XcodeGen)
  (`brew install xcodegen && xcodegen generate`). The generated project is committed, so you only need Xcode.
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

Run the tests with `cd Packages/BobnevisKit && swift test`.

## Credits

[WhisperKit](https://github.com/argmaxinc/WhisperKit) (MIT) ·
[OpenAI Whisper](https://github.com/openai/whisper) models (MIT) ·
[KeyboardShortcuts](https://github.com/sindresorhus/KeyboardShortcuts) (MIT) ·
[libopus](https://opus-codec.org) via [swift-opus](https://github.com/alta/swift-opus) (BSD) ·
[Vazirmatn](https://github.com/rastikerdar/vazirmatn) font (OFL)

## License

MIT. See [LICENSE](LICENSE).
