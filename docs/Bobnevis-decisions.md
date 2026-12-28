# Bobnevis product decisions

28 December 2026 · Interpreted from 224 [Swift and Rust comparisons](Bobnevis-audit.md), including 137 selections, 31 notes and one sidebar reference. This describes the intended product. A decision here does not mean it has shipped. The original review remains private.

A student should be able to record a class, dictate a thought into another app, find a name a month later and play that precise sentence. All four should work without managing a model, a database or a queue. The test for a new build is whether those actions still work the way the person learned them. A matching button label is weak evidence.

## Where the first Mac build stands

| Workflow | In this build | Still to check or build |
| --- | --- | --- |
| Dictation | Hybrid tap and hold, configurable combination, floating preview, local history, separate recognition worker, finish-time target, copy fallback | Verify the actual global gesture, external insertion, microphone and cancellation with a signed, permissioned app. Windows and Linux lack cross-app typing. |
| Navigation | Five-step Persian tour with replay, optional storage cap, native search on Mac, recent groups, collapsible sidebar, Mac menu-bar control | Verify full quit, hide and reopen during a real capture. Add English interface and launch at login. |
| Recording | Two-hour default and warning, missing-app alternatives, automatic or manual Persian and English | Live preview for ordinary recordings, recovery automation and attribution of overlapping tracks are open. |
| Editing and playback | Moving Mac word highlight, edited anchors, asynchronous playback, movie decoding, bounded progress preview | One editor is mounted at a time. Continuous editable sections, protected speaker labels, sticky controls and full-length performance tests remain. |
| Organization and export | Existing tags and profiles, filtered word counts, whole-sheet copy, edited Markdown and SRT with section offsets | Finish contact and tag interactions. Evaluate title suggestions and styled subtitles separately. |

The existing waveform stays for now. A new penguin needs to work at small sizes before it replaces the mark. The review does not justify adding a large title model, more speech engines or a network service.

## What to preserve

- Keep the expressive, Persian-first Mac experience of Swift, particularly its continuous document, search, dictation and people workflows. Keep Rust’s sheet vocabulary, inline titles, editable blank pages, compact controls, tags, app-specific capture and local operation.
- Use Swift interaction behavior as the starting point for gaps. Keep new capabilities where the user relied on them. A note can change the meaning of a selection. Technical choices are delegated. The inferred choices below resolve conflicts and omissions.
- Stay small and responsive on older computers. Long jobs must leave the app usable, stoppable and safe to close. A failed operation should leave a route back to the work.
- Keep the existing recordings, model assets and libraries isolated across builds. Never silently change what is being captured, type into an unrelated window, or delete an imported original.

## Dictation is a system tool

**B001–009, B164, B170, B179** · Default to Option-Shift-D on Mac and Alt-Shift-D elsewhere. Tap to latch, tap again to finish. Hold the same combination for more than 600 ms to speak only while pressed. Disable holding independently. Keep an off switch and let people rebind a combination during setup or later. Ignore repeats and suspend the active binding during rebinding. Skip lone modifiers. Pause playback when dictation starts.

**B002–003, B011–018, B173–177, B220** · All entry points share a destination policy. A shortcut and a visible button can both end in another app. Capture the intended field at Finish, including deliberate moves since Start. The small panel must leave that field focused. During the recognition delay, recheck the destination and refuse to send if it changed. Send the completed result once. Use ordinary typing where possible, preserve Unicode, and avoid injecting formatting marks in code editors. Never auto-type into a known password control. If no suitable target exists, copy once with clear feedback. The original app selection for B017 did not explicitly request typing passwords. Avoid a mandatory review step. Keep deliberate copy-only mode. Inside a sheet, respect the focused title or body and native undo. Avoid overwriting a selection by accident.

**B010, B019–032, B073, B171–172** · Give dictation its own low-latency recognition work independent of long imports and recording. A small clickable panel at bottom center shows levels, time and a rolling preview with stable and tentative words. Play optional start and end sounds. Finish delivers. Escape or × suppresses both insertion and clipboard writes, and keeps any recognized words in local history when enabled. Silence never ends dictation by default. Offer 2, 3 and 5 seconds and keep a five-minute safety stop. Dismiss success quickly, leave useful feedback for failures. A preview in settings never opens the mic.

History is on by default and accessible from the sidebar. Save successful text, time and target app when available, without model ID or dictation audio. Keep entry copy, delete with cancel, prior history when saving is switched off and an easy way to paste the last result. Do not retain empty sessions. A failed insertion must never lose a result.

## Navigation should work without housekeeping

**B033–041, B142–144, B161–165, B222–223** · A short, skippable and replayable tour should demonstrate one real action per page. Cover writing a sheet, dictation gesture and destination, capture source, permissions and storage. A blank library should give a useful invitation. Keep the integrated native title bar and window controls. The supplied reference shows a search icon and a separate split-panel toggle together in the sidebar header. Put the toggle within reach even when collapsed. Preserve native window conventions, Persian content direction and English UI support.

Keep compact navigation for dictations, new sheet, tags, people, recent sheets and Settings. Search titles and transcripts with clear and no-match states. Group by last meaningful edit into Today, Yesterday, Previous 7 days, Previous 30 days and Older, without overlap or empty groups. Show the title and a one-line excerpt. All Sheets is useful to clear a filter, redundant as a permanent duplicate. Keep the right sidebar in Persian. Use System, Light and the warm navy/orange Dark choices.

**B042–047, B180–188** · On Mac, closing the workspace or Command-Q hides it while a visible menu-bar control keeps dictation reachable. Show active work, reopen, Settings and an explicit full Quit. Stop safely before true quit. Use native tray equivalents where supported elsewhere. Handle window shortcuts according to focus. Escape dismisses the nearest transient UI first. Keep native menus and a single writer per library. Offer an explicit migration path before using a legacy library. Never silently adopt it.

**B048–057, B105, B183** · Command-N opens an inline sheet. Focus the title, show a muted Persian date, restore the hint if cleared and make it real editable text on blur. Enter and Tab move into the body. Typing before audio works. Title or tags alone create no permanent clutter. Show section and duration totals, allow sidebar rename and whole-sheet removal with recovery or confirmation. Save edits automatically, support Command-S, native undo and redo, and a discoverable Undo action.

**B053–054, B155** · A deliberate title wins. A committed date is a valid title. Offer an explicit local suggestion and regeneration. First improve the existing bilingual phrase ranker, using frequency across sections, coverage and stop words. Test on varied Persian, English and mixed lectures. A small embedding model can rank candidate phrases. Generating new fluent titles requires a different capability. Treat 50 MB as the ceiling for added title assets, verify quality against the existing zero-download baseline, and keep the baseline if it wins.

## Capture and transcription

**B060–062, B064–072, B075–079, B088–089, B145, B178, B189–191** · One press records from the microphone on a new profile. Remember deliberate source choices. A small adjacent menu contains microphone, system, or both, and an app target. Refresh running apps when opened, include browser helpers, exclude self and show the selected target. If the chosen app closed, offer a clearly labeled microphone alternative or choose another app before capture. Never silently broaden the source. Explain permissions at use with a direct route to OS controls. Display an unmistakable Stop, elapsed time, input level, saving state and short recovery guidance.

The bottom pill should group file and capture actions, with a compact Auto, Persian or English override synchronized with Settings. Keep dictation accessible. More languages belong in a single settings download manager if shipped. Avoid a dead download link. For combined mode, preserve separate synchronized tracks through recognition when practical. Attribute utterances by source and mark overlapping stretches. Do not interleave individual words to imply a false dialog. Keep a single listenable mix.

**B074, B080–087, B090–092, B193–195** · Prefer live preview when it keeps up. Use sentence boundaries and pauses, and fall back to post-stop recognition under load. Never block durable capture on decoding. Use a configurable recording limit with two hours as the initial setting and a warning before stopping. Keep a bounded tail, the glowing right-to-left five-line then two-line progress display, and full text at completion. Limit expensive UI work to what is changing.

Drop or select multiple audio and movie files. Give each a visible place in the sheet and process in order. A bad item must not discard the rest. Preserve successful results. Zero samples can be discarded. A captured file with samples and no words stays recoverable without adding an empty sheet. Distinguish silence, unavailable files and recognition failures. Reconcile pending work on startup, resume known jobs safely, and offer manual recovery for ambiguous or failed ones. Respect the original sheet assignment. A retry should leave the old text intact until success. Imported paths remain external. Provide a way to locate missing originals.

## One editable document with reliable playback

**B058–059, B093–109, B192–193, B209–213, B221–224** · Preserve all sections in reading order with lightweight headers, dates, source, duration and edit status. Typing, speech, speakers and progress belong in one scroll. Virtualize or defer layout of off-screen work without replacing the document with a pager. Follow new content when near the end. Respect manual scrolling. Each section has Play. Keep a small transport pinned while playing so Pause is always reachable. Changing sections stops the earlier player. Do not automatically start the next clip. Restore, reveal, retry, pin, copy and removal are contextual.

Use saved word times and stable text offsets. Move a soft rounded marker between adjacent spoken words. Fade across line breaks or distant seeks, respect reduced motion, and leave the editing selection intact. A click seeks while following. A drag selects, even while playing. Preserve times through local edits and use a nearby phrase estimate when precise mapping is lost. No full transcript reshaping on every tick. Use streamed playback and an off-thread decode fallback for incompatible video. Failure, cancellation or late completion must never strand the user in a busy state.

## People, tags and exports

**B110–132, B175, B196–208, B216–218** · Show speakers across the sheet and schedule only missing analyses around more urgent work. Keep names inline with speech as protected annotations. Editing the text must remain possible. A small searchable picker should offer per-talk aliases, permanent contacts, accept, decline, unlink and open profile. Preserve unique assignments, explicit confirmation before learning a voice and remembered declines. Add manual people to text-only notes. Show compact avatars, identifiers and linked sheet counts. Profiles support rename, copy ID, learned status, last heard, speaking time, share, pace, words, related people and links back to the exact talk. Filter common Persian and English filler from frequent words and show counts. A daily view can wait for reliable per-day data. Removing a contact keeps recordings and text.

Tags belong beside the title. Use a small native-feeling picker with keyboard editing, suggestions, consistent chip spacing and multi-tag entry. Keep Command-I, slash nesting, deduplication, parent groups including descendants, group counts and links from chips. Draft tags follow the first saved content. Preserve the active filter until cleared. Avoid an extra metadata screen.

**B063, B133–140, B214–215** · Call the smaller opposite bottom pill Export. Whole-sheet Markdown uses the title and ordered edited sections. Keep clip copy, whole-sheet copy and timed copy separate. The later subtitle choices explicitly add SRT to Markdown. Leave TXT out. Offer a single section, a continuous timeline across recordings and an explicit save beside a source movie. Never silently overwrite existing subtitles.

For readable SRT, group at punctuation, pauses and speaker changes. Use word starts and ends, at most two lines, and avoid long or flashing cues. For short-form video, keep exact word timing in a separate styling-capable workflow. Plain SRT players cannot be relied on to animate each word. Preserve the original language and direction.

## Settings and small details

**B141–154, B158–160, B210** · Separate General, Dictation and About with accessible settings from the relevant actions. Keep language, launch at login, replay tour, default capture, audio limit and storage controls together. Preserve Persian letter normalization and independent half-space and digit settings. Offer typography controls with a mixed script sample. Storage choices cover only verified app-owned captures. Keep pins, imports, pending jobs and the newest capture safe from automatic trimming. Bulk removal requires a clear count and confirmation. Preserve the transcripts.

Use a penguin only if a small, polished cel-shaded illustration earns its place. Keep motion restrained and optional. A simple mark is preferable to a rough animation. Evaluate the mark at icon scale and in the empty state independently.

**B156–157, B166–169, B219** · The existing local file CLI is a useful starting point for agents. Expose a stable machine-readable result and an easy command to copy. No always-on server or setup wizard is needed for file transcription. Explicitly grant library access separately. Keep TinyASR offline and avoid model management, Whisper, Python, the Telegram bot and Telegram attachments.

## Release checks

1. Tap, release, speak, switch between two test fields, finish, and expect exactly one insertion in the second. Change focus during final processing and expect clipboard fallback. Cancel and verify history without a paste.
2. Dictate during a long import. Hide and reopen the workspace. Check keyboard shortcuts from a second app and while a title, tag or body field has focus.
3. Drop good, bad and good files. Verify ordering, retry and recovery after interruption. Play a movie with video track first. Immediately seek, pause, open another sheet and close the window.
4. Edit Persian and English words, drag a selection during playback, seek, enable speakers and read across section boundaries. Check CPU and memory on a full-length class separately from short fixtures.
5. Rename a contact, follow a nested tag, clear search and export the complete sheet. Validate subtitle time offsets and non-overwriting behavior. Test cleanup with an imported original, a pin, an interrupted capture and an eligible old recording.

Design references include [Telegram’s Android spoken-word renderer](https://github.com/DrKLO/Telegram/blob/master/TMessagesProj/src/main/java/org/telegram/ui/Cells/ChatMessageCell.java#L20380-L20425), [Netflix timed text guidance](https://partnerhelp.netflixstudios.com/hc/en-us/articles/215758617-Timed-Text-Style-Guide-General-Requirements) and [the Library of Congress SRT description](https://www.loc.gov/preservation/digital/formats/fdd/fdd000569.shtml).
