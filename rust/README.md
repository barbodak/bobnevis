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

The [product decisions](../docs/Bobnevis-decisions.md) record the review choices. A new empty library opens a five-step tour. Skip it at any time or replay it from General settings. Command-F searches titles and transcripts, including later sections. The sidebar toggle is beside Search. Search can reopen the collapsed sidebar. Recent sheets are grouped by their last edit. Select People, Tags or Dictation History again to return to the sheet. Use the × on a filter to clear it.

- Command-N starts a new sheet. Type a title or leave the field to accept the current Persian calendar date. Return or Tab moves to the body. Blank drafts stay out of Recent.
- Drop files onto the sheet or use Command-O. Each file or recording adds a section to the current sheet. All sections are editable in a single document. Right-click a sheet to rename it, suggest a title or remove it. The transcription preview shows at most 500 characters. The progress bars show an estimate when media duration is known.
- Click the small triangle to play a section. Seek on its track, click a timed word during playback or Command-click a word while editing. A rounded highlight moves to each spoken word in the Mac editor. Large edits can remove timing for a changed passage. The section menu offers timestamped copy, restore, retranscription and file controls. Removing a recorded section moves its managed audio to Trash after confirmation. Imported files are retained. The separate audio removal action keeps the transcript.
- The tag button to the left of the title opens inline search. Press Return to add a tag. Click a selected tag to remove it. Parent tags include sheets under nested tags. Markdown export includes each section in order, tags and contact links.
- On macOS, click Speakers to run SpeakerKit on missing sections in the selected sheet, one at a time. It can reuse locally cached models from the previous Mac app read-only, or download the separate speaker models on first use. SpeakerKit runs in a short-lived helper and processes the selected recording in memory. It does not scan the rest of the library. It does not use a Whisper transcription model.
- Click a speaker label to find a contact, add one, or use a name only for that recording. Linked voices can produce suggestions in other recordings. Accept or reject suggestions explicitly. Profiles have stable tags, rename, delete, linked sheets and statistics from assigned words. Inline speaker labels are protected during edits. Click a label to manage its assignment.
- The arrow beside Record opens a native menu with microphone, system and combined capture. The two system modes offer an app submenu. Headphones help prevent speaker bleed when using both sources. The recording preview yields when decoding falls behind. Combined capture keeps the tracks separate until recognition, marks overlapping turns by source and saves one mix for playback. Known interrupted recordings return to the original sheet. Older and failed recordings remain available for manual recovery. The last choice is remembered. The Mac may request separate permission. Dictation uses the microphone. Tap Option-Shift-D once to start hands-free and again to finish. Hold for more than 600 ms to stop on release. The small panel previews speech. In Insert mode, the destination is the focused text field when you finish. In other apps this requires Accessibility permission. In Herdr, which exposes only a window to Accessibility, Bobnevis uses Command-V in the same foreground window and leaves the text on the clipboard. It cannot distinguish two panes inside that window. Keep the intended input focused until the popup closes. If Bobnevis cannot identify a supported target or insert, it copies the result. Escape or × cancels delivery and keeps recognized text when history is on. Dictation has a five-minute limit. Sessions are processed in memory. Finished dictations are stored locally by default in Dictation History. Turn history off in Dictation settings to stop saving future results. You can copy or remove individual entries. The last result also stays available in memory until you quit.
- Command-comma opens a separate Settings window. General includes language, appearance, login, typography, Persian text cleanup, storage and recording controls. The recording limit defaults to two hours. Select one, two or four hours, or unlimited. Click the shortcut in Dictation to record another combination. Choose tap and hold, hold only, toggle only or off. Saved preferences are preserved. Dictation also controls silence timeout, sounds, history, insertion and automatic copy. About shows version and credits.
- The Export pill offers whole-sheet copy, Markdown, SRT and word-highlight ASS subtitles. Command-E opens the Markdown save dialog. For a single section, use the section menu. The subtitle dialog for a single imported movie starts in its original folder. Choose a new name to preserve existing files.
- When dictation copies instead of typing, check Settings → Dictation → Insert. The permission line below the options reports the running process’s actual access. For local ad hoc builds, a new executable can require approval again even when an older Bobnevis entry is enabled. Use the permission button and add the current `rust/dist/Bobnevis.app` in macOS Privacy & Security. Leave any separate Swift install unchanged.
- In the Mac release, closing the workspace or pressing Command-Q leaves dictation in the waveform menu. Use that menu to reopen, dictate, open Settings or quit fully. Finish active work before full quit.
- The storage setting defaults to keeping everything. Optional 1, 5 and 10 GB limits move eligible recordings to Trash after successful transcription. The cap excludes imports and unfinished audio. Pinned and newest files can push usage above the cap. Emptying Trash is separate. Recovery retries unfinished files from this library.
- On macOS, GPUI hosts AppKit for text editing. Windows uses WASAPI for microphone and system capture. Linux capture and packaging are incomplete. Playback streams from disk through Rodio. Movie playback may need time and temporary disk space to decode a mono track before starting. For long lectures, test memory use, capture interruptions and word alignment before replacing an existing recorder.

## Subtitles and automation

Export the edited sheet as Markdown, SRT, or word-highlight ASS. SRT follows speech and edit anchors. ASS uses short groups with a separate event for each highlighted word. Use an ASS-capable player and install Vazirmatn for matching appearance. Auto-save beside videos is off by default and never replaces an existing SRT.

Settings → About copies the command for the bundled Mac CLI. Append a quoted audio or video path. With `--json`, standard output contains one versioned JSON object per file with transcript, language, duration in seconds and word timings. The CLI runs locally and omits desktop library access unless explicitly configured.
