# Bobnevis

Open [the design and diagrams](plan.html) locally. The Rust app has a separate app identity and stores its own library in `~/Library/Application Support/Bobnevis Rust`. The app does not import the Swift database or reuse its recording configuration.

## Build on macOS 14 or newer

Use a current stable Rust toolchain, Xcode tools, Git, curl and shasum. Run from this folder.

```sh
./prepare.sh
cargo test --locked --lib -- --include-ignored
cargo test --locked --manifest-path desktop/Cargo.toml
./package-macos.sh
```

The default ad hoc signed build is `dist/Bobnevis.app`. To sign updates consistently, set `BOBNEVIS_SIGN_IDENTITY` to an installed Apple signing identity before packaging. Use the same identity and bundle identifier across releases. Ad hoc rebuilds can require new permissions even when an older copy is enabled. For app audio, use Screen & System Audio Recording. If the running copy reports denied access, use Enable to locate its exact bundle in Finder and add that copy in Privacy & Security. The preparation script stages a pinned TinyASR source tree and verifies four speech assets and two text assets. It can read cached weights from the existing checkout or download missing inputs during the build. Bundled speech transcription runs offline. Optional speaker analysis has a separate model cache. Keep the third-party licenses and prepare corresponding source before distribution.

For a file-only CLI check, run `BOBNEVIS_TIMES=1 cargo run --locked -- /path/to/lecture.wav`. The CLI only writes history if given a `BOBNEVIS_HISTORY` database path. To isolate desktop tests set `BOBNEVIS_DATA` to an empty test directory and `BOBNEVIS_PREVIEW=1` to disable device capture, playback and global shortcuts.

## Offline titles and tags

New recordings and imports receive a title when the app is idle. A manual rename takes precedence. Right-click a sheet and choose **Generate AI title** to apply a new title directly. If analysis is pending, the title updates when the app is idle. Accept or dismiss the suggested tag beneath the heading. The tag picker shows up to three suggestions. A tag is saved only when you choose it. Existing titles, dates and tags stay in place when you append recordings.

The Rust core ranks phrases from the edited sections with [Bina-Embed-Fa-12M](https://huggingface.co/SamModelLab/bina-embed-fa-12m) from SamModelLab. Its INT8 table and tokenizer total 13.57 MB and ship under Apache-2.0 (see `Bina-LICENSE.txt`). The CPU implementation uses Rust throughout and loads the model on first use. It estimates word frequency from the current sheet and up to 100 other sidebar excerpts. Missing or incompatible model files leave the statistical ranker available. No Python, GPU, network access or stored vector index is needed at runtime.

## Windows test build

See [Windows instructions and limitations](windows/README.md). In Git Bash with a native Windows x64 Rust toolchain, Windows SDK (including fxc), zip, unzip, tar and shasum, run `./package-windows.sh` to prepare a portable desktop and CLI ZIP. To package prebuilt binaries, supply the desktop and CLI executable paths relative to this directory. The cross-build helper in `windows/cross-renderer.py` stages GPUI's Windows renderer for hosts without fxc. Only cross-builds need that local Cargo patch.

## Linux test build

See [Linux instructions and limitations](linux/README.md). Run `./package-linux.sh` on a Debian 12 x86-64 build host. The AppImage bundles the desktop, CLI and models.

See [Shipping updates](docs/updates.md) for all three platforms.

## Working with a sheet on macOS

The [product decisions](../docs/Bobnevis-decisions.md) record the review choices. A new empty library opens a five-step tour. Skip it at any time or replay it from General settings. Command-F searches titles and transcripts, including later sections. The sidebar toggle is beside Search. Search can reopen the collapsed sidebar. Recent sheets are grouped by their last edit. Select People, Tags or Dictation History again to return to the sheet. Use the × on a filter to clear it.

- Command-N starts a new sheet. Type a title or leave the field to accept the current Persian calendar date. Return or Tab moves to the body. Blank drafts stay out of Recent.
- Drop files onto the sheet or use Command-O. Each file or recording adds a section to the current sheet. All sections are editable in a single document. Right-click a sheet to rename it, generate a title or remove it. The transcription preview shows at most 500 characters. The progress bars show an estimate when media duration is known.
- During dictation and recording the outlined language follows speech. Click EN or Persian to lock the language, then click the selected language to return to automatic detection. Recording uses the setting at stop for the final pass over the whole file. The down arrow shows the live section without interrupting reading.
- Click the small triangle to play a section. Seek on its track, click a timed word during playback or Command-click a word while editing. A rounded highlight moves to each spoken word in the Mac editor. Large edits can remove timing for a changed passage. The section menu offers timestamped copy, restore, retranscription and file controls. Removing a recorded section moves its managed audio to Trash after confirmation. Imported files are retained. The separate audio removal action keeps the transcript.
- The tag button to the left of the title opens inline search. Press Return to add a tag. Click a selected tag in the picker or right-click its chip on the sheet and choose **Remove from sheet**. Parent tags include sheets under nested tags. Markdown export includes each section in order, tags and contact links.
- On macOS, SpeakerKit looks for recordings without speaker labels when the app is idle. Click Speakers to prioritize the current sheet and display the labels. It can reuse locally cached models from the previous Mac app read-only, or download the separate speaker models on first use. SpeakerKit runs in a short-lived helper and processes the selected recording in memory. Speaker detection, title generation and tag suggestions share one queue.
- Click a speaker label to find a contact, add one, or use a name only for that recording. Linked voices can produce suggestions in other recordings. Accept or reject suggestions explicitly. Profiles have stable tags, rename, delete, linked sheets and statistics from assigned words. Inline speaker labels are protected during edits. Click a label to manage its assignment.
- The arrow beside Record opens a native menu with microphone, system and combined capture. The two system modes offer an app submenu. Headphones help prevent speaker bleed when using both sources. The recording preview shows confirmed words and a dimmer draft beside Pip. Use Show live transcript to enable it mid-recording. If decoding falls behind, the preview catches up to recent speech and the full recording stays intact. Combined capture keeps the tracks separate until recognition, marks overlapping turns by source and saves one mix for playback. Known interrupted recordings return to the original sheet. A completed recording without speech remains playable on its sheet. Older and failed recordings are available in Settings → General → Unfinished recordings. The last choice is remembered. The Mac may request separate permission. Dictation uses the microphone. Tap Option-Shift-D once to start hands-free and again to finish. Hold for more than 600 ms to stop on release. The small panel previews speech. In Insert mode, the destination is the focused text field when you finish. In other apps this requires Accessibility permission. In Zen, Bobnevis asks the browser to expose the focused web control and prefers Command-V. In Helium it prefers the browser’s Paste menu item. “Paste requested” means Bobnevis sent the command and kept a clipboard copy. If the page stays empty, press Command-V. In Herdr, which exposes only a window to Accessibility, Bobnevis uses Command-V in the same foreground window and leaves the text on the clipboard. It cannot distinguish two panes inside that window. Keep the intended input focused until the popup closes. If Bobnevis cannot identify a supported target or insert, it copies the result. Escape cancels delivery and keeps recognized text when history is on. Dictation has a five-minute limit. Sessions are processed in memory. Finished dictations are stored locally by default in Dictation History. Turn history off in Dictation settings to stop saving future results. You can copy or remove individual entries. The last result also stays available in memory until you quit.
- Command-comma opens a separate Settings window. General includes language, System, Light and Dark appearance, login, IBM Plex transcript size and weight, Persian text cleanup, storage and recording controls. The recording limit defaults to two hours. Select one, two or four hours, or unlimited. Click the shortcut in Dictation to record another combination. Choose tap and hold, hold only, toggle only or off. Saved preferences are preserved. Dictation also controls silence timeout, sounds, history, insertion and automatic copy. About shows version and credits.
- The Export pill offers whole-sheet copy, Markdown, SRT and word-highlight ASS subtitles. Command-E opens the Markdown save dialog. For a single section, use the section menu. The subtitle dialog for a single imported movie starts in its original folder. Choose a new name to preserve existing files.
- When dictation copies instead of typing, check Settings → Dictation → Insert. The permission line below the options reports the running process’s actual access. For local ad hoc builds, a new executable can require approval again even when an older Bobnevis entry is enabled. Use the permission button to open macOS Privacy & Security for the running copy. For system audio, Bobnevis asks ScreenCaptureKit for the available sources. If access is denied, use the app selected in Finder.
- In the Mac release, closing the workspace or pressing Command-Q leaves dictation in the waveform menu. Use that menu to reopen, dictate, open Settings or quit fully. Finish active work before full quit.
- The storage setting defaults to keeping everything. Optional 1, 5 and 10 GB limits move eligible recordings to Trash after successful transcription. The cap excludes imports and unfinished audio. Pinned and newest files can push usage above the cap. Emptying Trash is separate. Recovery retries unfinished files from this library.
- On macOS, GPUI hosts AppKit for text editing. Windows uses WASAPI for microphone and system capture. Linux supports default microphone capture and AppImage packaging. System and per-app capture are unavailable on Linux. Playback streams from disk through Rodio. Movie playback may need time and temporary disk space to decode a mono track before starting. For long lectures, test memory use, capture interruptions and word alignment before replacing an existing recorder.

## Subtitles and automation

Export the edited sheet as Markdown, SRT, or word-highlight ASS. SRT follows speech and edit anchors. ASS uses short groups with a separate event for each highlighted word. Use an ASS-capable player and install Vazirmatn for matching appearance. Auto-save beside videos is off by default and never replaces an existing SRT.

Settings → About copies the command for the bundled Mac CLI. Append a quoted audio or video path. With `--json`, standard output contains one versioned JSON object per file with transcript, language, duration in seconds and word timings. The CLI runs locally and omits desktop library access unless explicitly configured.
