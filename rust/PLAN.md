# Bobnevis · Rust desktop plan

See [the interactive plan](plan.html) and [the build guide](README.md). The Persian workspace keeps a right-hand sheet sidebar and a continuous editable page. Use a compact bottom-left bar for dictation, system recording with an app selector, and file import. Use a fresh blue and white palette and simple line icons. Leave out Telegram integration, model selection, Python and external language services.

## Sheets and recordings

Start writing immediately, save only meaningful content, and keep failed captures in Recovery. Store corrections separately from timed ASR tokens. Keep the Markdown export action inside the sheet. Nest tags with slashes, group sheets under ancestor tags, and show each manually linked person's sheets and total duration. Offer an optional size limit for app recordings during setup. Recommend 5 GB, about 43 hours of 16 kHz mono audio. Protect pinned, newest and unfinished recordings. Never clean up imports or Swift library files.

The macOS preview uses GPUI with an embedded AppKit editor. The first build handles a note or one audio source per page. The next step is a shared sheet containing several editable sections with independent source files and playback anchors.

![Desktop architecture](docs/architecture.svg)

## How work moves through the app

```mermaid
flowchart TD
    G[GPUI window] -->|Choose file| D[Decode audio]
    G -->|Choose app or system| C[Native capture]
    H[Dictation shortcut] --> M[Microphone]
    C --> W[Append recoverable recording to disk]
    W -->|Stop| D
    D --> R[16 kHz mono chunks]
    M --> R
    R --> T[TinyLID then one TinyASR language]
    T -->|Dictation| P[Insert into prior app or copy]
    T -->|File or recording| S[Save text and word times in SQLite]
    S --> A[Rank title phrases locally]
    A --> L[Library and synchronized playback]
    L -->|Select a word| Q[Seek to its start time]
```

## Recording lifecycle

```mermaid
stateDiagram-v2
    [*] --> Idle
    Idle --> Capturing: Permission and source ready
    Capturing --> Finalizing: Stop
    Finalizing --> Saved: Close audio file
    Saved --> Recognizing: Background worker
    Recognizing --> Ready: Commit words and title
    Recognizing --> Retry: Empty result or error
    Retry --> Recognizing: Reuse saved audio
    Ready --> Idle
    Capturing --> Interrupted: Unexpected exit
    Interrupted --> Saved: Recover on next launch
```

The audio writer must survive recognition failure. Keep the display thread free while decoding, recording, and saving. Dispatch progress when it changes. Avoid idle polling. Preserve word boundaries when cleaning Persian punctuation and spacing. A selected app that disappears should produce a warning, with no switch to whole-system capture.

## Titles without a language model

For files and recordings only, rank meaningful two-to-six-word excerpts after transcription. Ignore filler and greetings, normalize Arabic and Persian letter variants for scoring, and prefer phrases that recur in separate sentences. Keep the original spelling for display. Prefer a meaningful filename when the transcript offers weak evidence, otherwise use the source and date. A manual rename always wins. This is phrase extraction, so it cannot invent a summary or translate the title. Do not spend CPU rewriting a title every 50 words.

## Delivery order

1. **Core.** Bundle pinned TinyASR weights at packaging time. Prove Auto, Farsi and English, real word times, silent audio handling, offline titles and durable local history. Use an isolated library.
2. **Desktop.** Prototype GPUI with import, searchable transcripts, copy, play, seek, and mixed-script text. Test Persian layout, numbers, half-spaces, long lectures and selection before committing to a full editor.
3. **Capture.** Implement app-scoped recording and microphone dictation on macOS, then Windows and Linux backends. Test screening out duplicate routes, permission denial, interrupted writes and a disappearing source. Protect the current class recording throughout.
4. **Portability and migration.** Test each OS on hardware. Build an explicit read-only importer for the Swift library and validate audio links and word times on a copy. Never write into SwiftData from Rust.

## Acceptance targets

Measure cold window time, time to first transcript, peak memory for an hour of speech, idle CPU, battery during recording and installed size including the models. Initial goals are a usable window within 500 ms on a warm filesystem, idle CPU below 1% and an installed app near 100 MB. Treat these as targets until measured. Keep runtime models local, isolate platform permissions, check GPL distribution obligations and include matching source and notices with any public build.
