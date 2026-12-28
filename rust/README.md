# Bobnevis

Open [the design and diagrams](plan.html) locally. The Rust app has a separate app identity and stores its own library in `~/Library/Application Support/Bobnevis Rust`. The app does not import the Swift database or reuse its recording configuration.

## Build on macOS 14 or newer

Use a current stable Rust toolchain, Xcode tools, Git, curl and shasum. Install rsvg-convert for icon generation. Run from this folder.

```sh
./prepare.sh
cargo test --locked --lib -- --include-ignored
cargo test --locked --manifest-path desktop/Cargo.toml
./package-macos.sh
```

The ad hoc signed build is `dist/Bobnevis.app`. The preparation script stages a pinned TinyASR source tree and verifies four model files. It can read cached weights from the existing checkout or download missing inputs during the build. Bundled speech transcription runs offline. Optional speaker analysis has a separate model cache. Keep the third-party licenses and prepare corresponding source before distribution.

For a file-only CLI check, run `BOBNEVIS_TIMES=1 cargo run --locked -- /path/to/lecture.wav`. The CLI only writes history if given a `BOBNEVIS_HISTORY` database path. To isolate desktop tests set `BOBNEVIS_DATA` to an empty test directory and `BOBNEVIS_PREVIEW=1` to disable device capture, playback and global shortcuts.

## Windows test build

See [Windows instructions and limitations](windows/README.md). In Git Bash with a native Windows x64 Rust toolchain, Windows SDK (including fxc), zip, unzip, tar and shasum, run `./package-windows.sh` to prepare a portable desktop and CLI ZIP. To package prebuilt binaries, supply the desktop and CLI executable paths relative to this directory. The cross-build helper in `windows/cross-renderer.py` stages GPUI's Windows renderer for hosts without fxc. Only cross-builds need that local Cargo patch.

## Working with a sheet on macOS

The [product decisions](../docs/Bobnevis-decisions.md) describe the intended behavior and remaining work. A new empty library opens a five-step tour. Skip it at any time or replay it from General settings. Command-F searches titles and transcripts, including later sections. The sidebar toggle is beside Search. Recent sheets are grouped by their last edit.

- Command-N starts a new sheet. Type a title or leave the field to accept the current Persian calendar date. Return or Tab moves to the body. Blank drafts stay out of Recent.
- Drop files onto the sheet or use Command-O. Each file or recording adds a section to the current sheet. Click a section header to expand it. Only one full editor is mounted at a time. The transcription preview shows at most 500 characters. The progress bars show an estimate when media duration is known.
- Click the small triangle to play a section. Seek on its track, click a timed word during playback or Command-click a word while editing. A rounded highlight moves to each spoken word in the Mac editor. Large edits can remove timing for a changed passage. The section menu offers timestamped copy, restore, retranscription and file controls. Removing a section leaves its audio file on disk. Moving audio to Trash is a separate action only for recordings owned by this app.
- The tag button to the left of the title opens inline search. Press Return to add a tag. Click a selected tag to remove it. Parent tags include sheets under nested tags. Markdown export includes each section in order, tags and contact links.
- On macOS, click Speakers to run SpeakerKit on the selected audio. It can reuse locally cached models from the previous Mac app read-only, or download the separate speaker models on first use. SpeakerKit runs in a short-lived helper and processes the selected recording in memory. It does not scan the rest of the library. It does not use a Whisper transcription model.
- Click a speaker label to find a contact, add one, or use a name only for that recording. Linked voices can produce suggestions in other recordings. Accept or reject suggestions explicitly. Profiles have stable tags, rename, delete, linked sheets and statistics from assigned words. Speaker view shows the original timed words. Toggle it off to edit the document.
- The arrow beside Record opens a native menu with microphone, system and combined capture. The two system modes offer an app submenu. Headphones help prevent speaker bleed when using both sources. Mixed recordings use separate on-disk tracks and a streaming mix at stop. The last choice is remembered. The Mac may request separate permission. Dictation uses the microphone. Tap Option-Shift-D once to start hands-free and again to finish. Hold for more than 600 ms to stop on release. The small panel previews speech. In Insert mode, the destination is the focused text field when you finish. In other apps this requires Accessibility permission. If Bobnevis cannot confirm the field or insert, it copies the result. Escape or × cancels delivery and keeps recognized text when history is on. Dictation has a five-minute limit. Sessions are processed in memory. Finished dictations are stored locally by default in Dictation History. Turn history off in Dictation settings to stop saving future results. You can copy or remove individual entries. The last result also stays available in memory until you quit.
- Command-comma opens a separate Settings window. General holds appearance, capture source, recording storage, speech language, recording limit and keyboard help. The recording limit defaults to two hours. Select one, two or four hours, or unlimited. Click the shortcut in Dictation to record another combination. Choose tap and hold, hold only, toggle only or off. Saved preferences are preserved. Dictation also controls silence timeout, sounds, history, insertion, review and automatic copy. About shows version and credits.
- The Export pill offers whole-sheet copy, Markdown and SRT subtitles. Command-E opens the Markdown save dialog. For a single section, use the section menu. The subtitle dialog for a single imported movie starts in its original folder. Choose a new name to preserve existing files.
- In the Mac release, closing the workspace or pressing Command-Q leaves dictation in the waveform menu. Use that menu to reopen, dictate, open Settings or quit fully. Finish active work before full quit.
- The storage setting defaults to keeping everything. Optional 1, 5 and 10 GB limits move eligible recordings to Trash after successful transcription. The cap excludes imports and unfinished audio. Pinned and newest files can push usage above the cap. Emptying Trash is separate. Recovery retries unfinished files from this library.
- On macOS, GPUI hosts AppKit for text editing. Windows uses WASAPI for microphone and system capture. Linux capture and packaging are incomplete. Playback streams from disk through Rodio. Movie playback may need time and temporary disk space to decode a mono track before starting. For long lectures, test memory use, capture interruptions and word alignment before replacing an existing recorder.
