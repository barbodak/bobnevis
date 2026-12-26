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

The ad hoc signed build is `dist/Bobnevis.app`. The preparation script stages a pinned TinyASR source tree and verifies four model files. It can read cached weights from the existing checkout or download missing inputs during the build. The packaged app runs offline. Keep the third-party licenses and prepare corresponding source before distribution.

For a file-only CLI check, run `BOBNEVIS_TIMES=1 cargo run --locked -- /path/to/lecture.wav`. The CLI only writes history if given a `BOBNEVIS_HISTORY` database path. To isolate desktop tests set `BOBNEVIS_DATA` to an empty test directory and `BOBNEVIS_PREVIEW=1` to disable device capture, playback and global shortcuts.

## Windows test build

See [Windows instructions and limitations](windows/README.md). In Git Bash with a native Windows x64 Rust toolchain, Windows SDK (including fxc), zip, unzip, tar and shasum, run `./package-windows.sh` to prepare a portable desktop and CLI ZIP. To package prebuilt binaries, supply the desktop and CLI executable paths relative to this directory. The cross-build helper in `windows/cross-renderer.py` stages GPUI's Windows renderer for hosts without fxc. Only cross-builds need that local Cargo patch.

## Working with a sheet on macOS

- Command-N opens a new sheet with the title focused. Type a title or leave the field to accept the Persian calendar date. Return or Tab moves to the body. Drop one local media file anywhere in the main window to transcribe it. Blank drafts stay out of Recent. In this build each import or capture opens its own sheet. Use sheet details to rename, tag or link people by name.
- Click to edit. Command-click to seek to a timed word. During playback a click also seeks. Large replacements can remove alignment for the changed passage. The original decoded words and timestamps remain in SQLite. Copy and Markdown export use the edited document.
- A parent tag includes sheets from its descendants. Markdown includes nested tags and wiki links for people. Profiles are manual.
- The arrow beside Record opens a native menu with microphone, system and combined capture. The two system modes offer an app submenu. Headphones help prevent speaker bleed when using both sources. Mixed recordings use separate on-disk tracks and a streaming mix at stop. The last choice is remembered. The Mac may request separate permission. Dictation uses the microphone. The Dictation button targets the sheet body. Hold Option+Shift+D for dictation into the original focused field on macOS with Accessibility permission. Use the small floating bar to finish, cancel or copy a result. Voice clips stay in memory for up to five minutes. Finished dictations are stored locally by default in Dictation History. Turn history off in Dictation settings to stop saving future results. You can copy or remove individual entries. The last result also stays available in memory until you quit.
- Command-comma opens a separate Settings window. General holds appearance, capture source, recording storage and keyboard help. Dictation controls the global shortcut (hold, toggle, off), silence timeout, and insertion, review or automatic clipboard output. About shows version and credits. Share at bottom right offers Copy and Markdown export. Command-E opens the Markdown save dialog.
- The storage setting defaults to keeping everything. Optional 1, 5 and 10 GB limits move eligible recordings to Trash after successful transcription. The cap excludes imports and unfinished audio. Pinned and newest files can push usage above the cap. Emptying Trash is separate. Recovery retries unfinished files from this library.
- On macOS, GPUI hosts AppKit for text editing. Windows uses WASAPI for microphone and system capture. Linux capture and packaging are incomplete. Audio playback currently decodes an entire file into memory. For long lectures, test memory use, capture interruptions and word alignment before replacing an existing recorder.
