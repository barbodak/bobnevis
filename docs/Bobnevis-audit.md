# Bobnevis · Swift and Rust comparison

Bobnevis · Rust a94fafa · Swift local checkout · 28 December 2026

[Open the offline review form](Bobnevis-review.html) and choose Swift, Rust or Custom independently for each decision. Export the JSON to preserve images and editable annotations.

This Mac comparison used a separate Swift demo with an in-memory library and an isolated Rust preview with test data. The live apps and real recordings were left alone. Some controls were inspected only in source. Automation resets interrupted some checks. The builds disabled global shortcuts and production capture or other startup services. Microphone and system capture, external typing into the receiving app, real speaker detection, transcription quality, audio playback timing and performance on long sessions remain unverified end to end. Destructive operations on real data, permission changes and remote integrations were excluded. The gallery contains selected test screenshots. The logs reference additional local files in build/parity. No Windows or Linux GUI was tested.

224 decisions. Each check below describes how to test the behavior. Only entries marked **Observed** record an in-app check. A check of a menu or button does not verify its entire downstream workflow.

- Swift · 39 observed entries out of 169 audit entries.
- Rust · 37 observed entries out of 205 audit entries.

## Dictation

### B001 · Tap the shortcut, then let go · Critical

You reported that the first tap should keep listening. Choose Swift for both gestures on one shortcut.

In isolated handler tests, a 90 ms Swift tap left listening active. The second tap stopped it. A 750 ms hold stopped on release. Rust’s transition test confirmed stop-on-release for Hold and release ignored for Toggle. The harness used simulated listening state, without global hooks or a microphone.

- **Swift** The first key-down starts listening. Release within 0.6 seconds and listening continues hands-free. A second press stops it.
- **Rust** Hold is the default. Releasing stops even a very short press. Toggle is a separate mode in Settings → Dictation.
- **Check** Tap once, wait two seconds with your hands off the keyboard and speak. Tap again to stop.
- **Evidence** S002 · R007, R008, R011, R194, R195 · rust/desktop/src/voice.rs:35–62

### B002 · Dictate at the cursor in another app · Critical

You flagged this as a dealbreaker. The destination app and exact reason for the failed write are unconfirmed.

The reported failure is unresolved. The isolated test harness had no Accessibility grant. This says nothing about the permissions of your installed app. No permissions were changed.

- **Swift** Posts Unicode key events at keyboard focus as speech arrives. It does not depend on the target app supporting a writable Accessibility text attribute.
- **Rust** The global shortcut tries one Accessibility write to the original element’s selected text when recording ends. If the app rejects that write, Bobnevis shows the text for manual copying.
- **Check** In a disposable text field, type “left right”, place the caret between the words, dictate “middle” and finish. Check the exact position and spacing.
- **Evidence** S012 · R016, R018, R020, R034 · rust/desktop/src/Mac.swift:75–93 rust/desktop/src/voice.rs:193–233

### B003 · Where should the on-screen Dictate control write? · Critical

Swift starts this from its dictation menu or menu-bar item. If the bottom button should return to your last field, describe that under Custom.

A native test of the actual Mac sheet insertion function inserted “middle ” between “left ” and “right”. It refused a nonempty selection and a hidden editor. External app delivery uses a different path and was not tested live.

- **Swift** Start from a menu or the menu-bar icon. Live typing targets the field that has focus when the typing session begins.
- **Rust** The bottom Dictate button targets the open sheet’s body in Insert mode. It does not remember the field you clicked in another app. A nonempty selection in the sheet can also trigger Review.
- **Check** Click into another app, start using the on-screen control and finish. Then try with a sheet title focused.
- **Evidence** S008 · R013, R014, R015, R194 · rust/desktop/src/voice.rs:123–130,209–233 rust/desktop/src/Mac.swift:500–506

### B004 · Hold the same shortcut and release

In isolated handler tests, a 90 ms Swift tap left listening active. The second tap stopped it. A 750 ms hold stopped on release. Rust’s transition test confirmed stop-on-release for Hold and release ignored for Toggle. The harness used simulated listening state, without global hooks or a microphone.

- **Swift** Holding the same shortcut longer than 0.6 seconds stops dictation on release. This is enabled alongside quick-tap by default.
- **Rust** Hold stops on release. Toggle keeps listening on release even after a long hold. The two behaviors are mutually exclusive.
- **Check** Hold for one second, speak and release. Repeat with Toggle selected.
- **Evidence** S003 · R007, R008 · rust/desktop/src/voice.rs:48–63

### B005 · Disable push-to-talk while keeping taps

- **Swift** Turning off hold leaves tap-to-toggle active. Key release no longer stops dictation for the standard shortcut.
- **Rust** Select Toggle instead of Hold. Off disables the global shortcut while keeping the on-screen button.
- **Check** Disable hold, then try a quick tap, a long press and the on-screen button.
- **Evidence** S004 · R008, R009, R195, R196 · rust/desktop/src/settings.rs:217–248

### B006 · Default global shortcut

- **Swift** The registered and reset shortcut is Option-F5. A one-time migration also changes old defaults to Option-F5. However, completing or skipping the initial tour without choosing a shortcut sets Option-Space.
- **Rust** Option-Shift-D on Mac. A failed registration is shown in Dictation settings.
- **Check** Compare the shortcut on a clean profile and when another app owns it.
- **Evidence** S001 · R010, R012, R194 · rust/desktop/src/main.rs:147–159 rust/desktop/src/settings.rs:217–233

### B007 · Rebind the shortcut

- **Swift** A keyboard recorder displays the keys as you press them, accepts shortcut combinations or a lone supported modifier, and can restore the default.
- **Rust** A fixed shortcut is displayed. The control changes its behavior, not the key combination.
- **Check** Assign a different shortcut, relaunch and try it.
- **Evidence** S006 · R010, R012 · rust/desktop/src/settings.rs:217–248

### B008 · Use one modifier as the trigger

- **Swift** Supports a separately assigned lone modifier with Accessibility approval. Tap toggles. A 0.3-second hold starts listening and releasing stops. Using it in a chord suppresses the tap or cancels an active hold.
- **Rust** Only the fixed key combination is registered. There is no single-modifier recorder.
- **Check** Try a modifier alone, then use it as part of another shortcut.
- **Evidence** S005 · R010 · rust/desktop/src/main.rs:147–159

### B009 · Keep shortcut setup from starting dictation

- **Swift** Suspends both global shortcuts and the modifier listener while recording a new shortcut, then resumes them.
- **Rust** There is no remapping session. Turn the global shortcut off manually to release it.
- **Check** Start remapping and press the previous shortcut. Check whether a session starts.
- **Evidence** S007 · R009 · rust/desktop/src/settings.rs:97–120

### B010 · Start dictation during recording

- **Swift** Starting dictation during recording shows a specific failure in the floating indicator.
- **Rust** The request returns without starting a second capture. The handler also ignores it during processing or metadata editing.
- **Check** Try Dictate during a test recording and while editing tags. Check feedback.
- **Evidence** S009 · R023 · rust/desktop/src/voice.rs:95–101

### B011 · Request permission for dictation

- **Swift** Requests microphone access first. An unavailable microphone raises an error. Missing Accessibility access prompts for trust and still permits transcription.
- **Rust** Opens the default microphone stream and reports failures. Settings shows the Accessibility status. The insertion path checks existing trust without prompting for it.
- **Check** Compare first use with microphone allowed and Accessibility unavailable.
- **Evidence** S010 · R019, R034 · rust/desktop/src/sound.rs:23–42 rust/desktop/src/settings.rs:250–256 rust/desktop/src/Mac.swift:77–93

### B012 · Which moment locks in the destination?

- **Swift** Records the app name at start. After engine preparation, captures the frontmost app and focused Accessibility element for typing.
- **Rust** The shortcut records the frontmost process and focused Accessibility element before opening the microphone.
- **Check** Switch focus while the engine is preparing and check which field receives text.
- **Evidence** S011 · R016, R017 · rust/desktop/src/voice.rs:123–132 rust/desktop/src/Mac.swift:84–93

### B013 · Show words in the destination while speaking · Critical

- **Swift** Enabled by default. Types confirmed speech plus tentative words except the last unstable word. The last word still appears in the HUD.
- **Rust** Buffers microphone audio, recognizes it when the session ends and delivers one completed result. No live typing while you speak.
- **Check** Speak two sentences with a pause. Check the other app before pressing Stop.
- **Evidence** S013 · R027 · rust/desktop/src/voice.rs:103–122 rust/desktop/src/sound.rs:23–67

### B014 · Wait for confirmed phrases

- **Swift** Turning off immediate typing waits for confirmed phrases, which can still arrive before stopping.
- **Rust** No intermediate phrase output. Insert, Review and Copy all work with the final result.
- **Check** Turn off tentative typing and compare when the first stable phrase arrives.
- **Evidence** S014 · R027 · rust/desktop/src/voice.rs:103–122 rust/desktop/src/settings.rs:234–254

### B015 · Revise provisional text in place

- **Swift** Applies edits using backspaces and typed text. Limits live erasure to 24 characters. Larger rewrites are deferred until finalization.
- **Rust** There is no provisional text or live correction pass. One final write is attempted.
- **Check** Correct yourself mid-sentence. Inspect the target before and after finishing.
- **Evidence** S015 · R027 · rust/desktop/src/voice.rs:182–234

### B016 · Switch fields partway through dictation

- **Swift** Before every update the target app must still be frontmost and exposed field identities must match. A detected change abandons typing. If the element cannot be read, the app ID check still applies.
- **Rust** On completion both process and element must match the captured target. If either check fails, Review appears. Moving away and back can pass the final check.
- **Check** Move from field A to B while speaking, then repeat returning to A before stopping.
- **Evidence** S016 · R017, R036 · rust/desktop/src/Mac.swift:75–93 rust/desktop/src/voice.rs:209–233

### B017 · Protect secure fields · Critical

A safe custom choice could forbid both typing and automatic copying in password fields.

- **Swift** Refuses to type in a detected password field. The general clipboard fallback still applies when speech is recognized.
- **Rust** The Mac insertion path checks identity and permission. It has no explicit secure-field exclusion before attempting the write. The target app may still block it.
- **Check** Use only a dummy secure field with a harmless test string. Confirm no speech is inserted and check clipboard behavior.
- **Evidence** S017 · R018 · rust/desktop/src/Mac.swift:75–93

### B018 · Recover text after an insertion failure

- **Swift** If live typing is unavailable by stop time, copies the final text with bidirectional control characters stripped and explains why in the HUD.
- **Rust** Insert falls back to a floating Review panel with a Copy button. Automatic clipboard replacement requires selecting Copy as the output mode.
- **Check** Use a read-only test field and inspect the fallback. Check whether the prior clipboard content changes.
- **Evidence** S018 · R020, R021, R022 · rust/desktop/src/voice.rs:203–234,396–417

### B019 · Cancel with Escape outside Bobnevis

- **Swift** Escape is registered during dictation. It cancels the session and skips history. Live text already typed into another field is not rolled back.
- **Rust** The panel has cancel and local Escape actions. Only the dictation key is registered globally. Cancellation invalidates any late result.
- **Check** While another app has focus press Escape. Repeat with the panel active. Check history.
- **Evidence** S019 · R028, R039 · rust/desktop/src/main.rs:147–159 rust/desktop/src/voice.rs:83–94,345–366

### B020 · Paste the previous dictation again

- **Swift** Control-Command-V copies the last successful dictation to the clipboard and sends Command-V to the current app. Only available when idle. Shortcut can be changed.
- **Rust** Settings offers Copy Last while a result is in memory. Individual history items can also be copied. There is no paste-last global key.
- **Check** In a new field use Control-Command-V, then look for the manual fallback.
- **Evidence** S020 · R030, R044 · rust/desktop/src/settings.rs:259–281 rust/desktop/src/organize.rs:174–269

### B021 · Stop after a pause

- **Swift** The initial timeout is Never. The menu offers Never, 2, 3 or 5 seconds. Selecting 3 seconds updated the displayed timeout.
- **Rust** Never is the default. Two, three and five seconds are available.
- **Check** Compare all silence options and whether the selection persists.
- **Evidence** S021 · R025, R197, R198, R199 · rust/desktop/src/settings.rs:248–253 rust/desktop/src/voice.rs:35–38

### B022 · Maximum session length

- **Swift** Automatically stops at five minutes.
- **Rust** Stops at five minutes. The microphone buffer and elapsed timer both impose the limit.
- **Check** Compare the automatic stop limit and final result handling.
- **Evidence** S022 · R026 · rust/desktop/src/sound.rs:42–56 rust/desktop/src/voice.rs:147–161

### B023 · Play start and stop sounds

- **Swift** Tink on start and Pop on stop. Enabled by default with a settings switch.
- **Rust** Uses the panel and level bars. No start and stop sound preference is exposed.
- **Check** Start and finish a session, then look for the sound setting.
- **Evidence** S023 · R037 · rust/desktop/src/voice.rs:95–177 rust/desktop/src/settings.rs:215–284

### B024 · Handle a session with no speech

- **Swift** Shows a missed-speech message, skips history and preserves the previous last dictation.
- **Rust** Displays an error and returns before saving or replacing the previous successful result.
- **Check** Finish an empty session. Check history and the previous result.
- **Evidence** S024 · R029 · rust/desktop/src/voice.rs:191–202


## History & floating panel

### B025 · Save dictations by default · Prior request

You explicitly asked for history to be on by default.

- **Swift** Saving history in the Dictations project is enabled by default. The switch can be turned off. This check covered the setting only.
- **Rust** Saves nonempty successful results locally by default. Turning off history affects future entries.
- **Check** Compare a fresh profile, a cancelled result and a session after disabling history.
- **Evidence** S025 · R031, R032, R194, R198, R199 · rust/src/library.rs:51–70 rust/desktop/src/voice.rs:228–233

### B026 · Where dictation history lives

- **Swift** Uses a dedicated built-in Dictations project. Each entry includes the target app name, start time, transcript, cleaned text and model ID.
- **Rust** A dedicated sidebar list shows local time and text. Fetches 30 results per page. It does not keep the target app name or model ID.
- **Check** Open history, inspect a row, page back, and reopen after relaunch.
- **Evidence** S026 · R042, R043, R046 · rust/desktop/src/organize.rs:174–275 rust/src/library.rs:51–70

### B027 · Retain microphone audio from dictation

- **Swift** Does not keep microphone audio from dictation.
- **Rust** Holds samples in memory for recognition and stores only finished text and time in history.
- **Check** Check whether a dictation appears as a playable audio file.
- **Evidence** S027 · R033 · rust/desktop/src/voice.rs:103–122 rust/src/library.rs:51–69

### B028 · Where the floating panel appears

- **Swift** Appears just below the text caret when exposed, otherwise near the bottom center. Clamps position inside the visible screen.
- **Rust** A small panel is centered near the bottom of the primary display, regardless of caret position.
- **Check** Move a caret near the top edge and to a second display. Compare placements.
- **Evidence** S028 · R035 · rust/desktop/src/voice.rs:241–261

### B029 · Should the floating panel be clickable?

- **Swift** The floating panel does not take focus, ignores clicks and follows fullscreen spaces. Control stays with the shortcut and menus.
- **Rust** The panel requests no initial focus, but has clickable Finish, Cancel and Copy controls. External insertion checks focus again after processing.
- **Check** Click Finish while another app is active. Verify where focus lands.
- **Evidence** S029 · R036, R038, R039 · rust/desktop/src/voice.rs:257–279,345–417

### B030 · Feedback during listening and processing

- **Swift** Shows preparation, audio level, elapsed time, listening, finishing, success and failure states.
- **Rust** Shows elapsed time, bars, processing, errors and a review state. Successful delivery goes straight back to idle.
- **Check** Compare listening, processing and the moment text is delivered.
- **Evidence** S030 · R037 · rust/desktop/src/voice.rs:325–418

### B031 · Read the transcript in the floating panel

- **Swift** Displays the latest two lines with confirmed and tentative words in different colors. Persian switches the preview to right-to-left.
- **Rust** Shows a meter while listening. Review shows a single truncated result line with a Copy action after transcription.
- **Check** Dictate a long mixed-language sentence. Check how much is visible before and after stopping.
- **Evidence** S031 · R040 · rust/desktop/src/voice.rs:333–416

### B032 · When the floating panel disappears

- **Swift** Ordinary success clears after 0.9 seconds. Other messages clear after 2.6 seconds unless a new session starts.
- **Rust** Successful insertion or copying returns to idle. Review and errors remain interactive until dismissed or a new operation takes over.
- **Check** Wait after a success, a failure and an uninserted result.
- **Evidence** S032 · R040 · rust/desktop/src/voice.rs:176–234,320–417


## Window & navigation

### B033 · First launch

- **Swift** Shows an introductory tour until onboarding is complete. It can be opened again in a separate window.
- **Rust** Opens the recording-storage setup on a new Mac profile. No multi-step introductory tour.
- **Check** Start from a fresh test library. Inspect what is required before writing.
- **Evidence** S033 · R001, R002 · rust/desktop/src/organize.rs:26–46

### B034 · No sheet selected

- **Swift** Shows a penguin, welcome message, New Project action and current dictation shortcut tips.
- **Rust** Uses an empty editable sheet or opens the latest saved section. The first-run storage pane can appear first.
- **Check** Open an empty library and a populated one separately.
- **Evidence** S034 · R064 · rust/desktop/src/main.rs:211–269 rust/desktop/src/view.rs:245–284

### B035 · Window size and title bar

- **Swift** Uses a unified native title bar with the window title hidden and standard Mac window controls. Window opens at 1100 × 760 with a 760 × 520 minimum.
- **Rust** A transparent title bar preserves standard Mac controls. Initial size is 1040 × 710, minimum 760 × 460.
- **Check** Resize to the minimum, drag the title bar and inspect the traffic lights.
- **Evidence** S035 · R060 · rust/desktop/src/main.rs:771–806

### B036 · Hide or resize the sidebar

- **Swift** The sidebar toolbar button hides the sidebar. It changes to Show Sidebar and restores the list when clicked again.
- **Rust** The right sidebar is part of the window layout. No split-view handle or collapse command is exposed.
- **Check** Drag the divider and look for a hide command.
- **Evidence** S036 · R059 · rust/desktop/src/view.rs:478–651

### B037 · Search inside transcripts

- **Swift** Searching for lowercase pdf found a project with uppercase PDF in the second transcript, outside its title and sidebar preview. The clear button restored the full list.
- **Rust** Offers tags, people and recent sheets. There is no sidebar search box for a title or a word in the body.
- **Check** Search for a word that appears only inside a recording.
- **Evidence** S037 · R063 · rust/desktop/src/view.rs:519–649 rust/desktop/src/organize.rs:96–146

### B038 · Clear search and handle zero results

- **Swift** Search hid People. Clicking the clear button brought people and projects back.
- **Rust** No text-search state. Tag and people filters can be reset by returning to All Sheets.
- **Check** Filter a list and return to all sheets. Look for an empty-state hint.
- **Evidence** S038 · R062 · rust/desktop/src/organize.rs:64–95,120–147

### B039 · Sidebar ordering

- **Swift** Search comes first, then pinned Dictations and Telegram feeds when present, then New Project, people and recent projects.
- **Rust** New Sheet, All Sheets, Tags, People and Dictation History sit above recent sheets. Settings is at the bottom.
- **Check** Compare what stays pinned above and below a long list.
- **Evidence** S039 · R061 · rust/desktop/src/organize.rs:96–148 rust/desktop/src/view.rs:514–655

### B040 · Sort and group recent sheets

- **Swift** Sorts by last edit and groups projects into Today, Yesterday, Previous 7 Days and Older. Hides empty groups.
- **Rust** One flat list of sheet roots, ordered by descending creation ID. Editing an older sheet does not promote it to Today.
- **Check** Edit an older sheet and check its position on reopening.
- **Evidence** S040 · R063 · rust/src/library.rs:194–235 rust/desktop/src/organize.rs:46–56

### B041 · What appears on a sheet row?

- **Swift** Shows title plus a one-line transcript preview when available. Hover changes the background and the selection pill moves between rows.
- **Rust** A title and metadata line show note or language plus the root section’s duration. The selected row is tinted.
- **Check** Compare a typed note and a sheet with two recordings.
- **Evidence** S041 · R063 · rust/desktop/src/view.rs:566–623

### B042 · Close the last window

- **Swift** Keeps running in the menu bar for dictation. Hides the Dock icon after the last normal window closes.
- **Rust** Closing the main window ends the desktop app. Active work can block closing.
- **Check** Close the window when idle, then check whether a global shortcut is still available.
- **Evidence** S042 · R065 · rust/desktop/src/main.rs:770–822 rust/desktop/src/commands.rs:146–162

### B043 · Command-Q while idle or busy

- **Swift** Hides normal app windows and the Dock icon. System logout and shutdown allow a real quit.
- **Rust** Routes Quit through a close guard. When idle the main window closes and the app exits. During work it reports that you must finish first.
- **Check** Try Quit on an idle demo and inspect the work-in-progress guard.
- **Evidence** S043 · R066 · rust/desktop/src/commands.rs:146–162,217–241

### B044 · Menu-bar presence

- **Swift** Penguin silhouette when idle, waveform during dictation. The menu displays the shortcut and start/stop action.
- **Rust** There is an application menu while the window is open. No persistent status item or menu-bar waveform.
- **Check** Look in the right side of the Mac menu bar with the window open and closed.
- **Evidence** S044 · R065 · rust/desktop/src/commands.rs:73–110 rust/desktop/src/main.rs:771–821

### B045 · Reopen and open Settings from the menu bar

- **Swift** Open Bobnevis restores the Dock icon and main window. The menu can also open Settings directly.
- **Rust** Use the app window or Dock and Command-comma. There is no dedicated status-menu path.
- **Check** Close the main window and try to reach settings from the menu bar.
- **Evidence** S045 · R047, R048 · rust/desktop/src/commands.rs:73–110 rust/desktop/src/main.rs:771–821

### B046 · Quit the app completely

- **Swift** An explicit Quit Bobnevis command in the menu-bar menu permits termination.
- **Rust** Command-Q and closing the last main window both exit when work is idle.
- **Check** Compare the explicit Quit command with closing the last window.
- **Evidence** S046 · R065, R066 · rust/desktop/src/commands.rs:221–241 rust/desktop/src/main.rs:771–821

### B047 · Recover unfinished work at startup

- **Swift** On normal launch resumes interrupted recordings, reconciles missing files and schedules automatic speaker detection.
- **Rust** Checks the local pending list and exposes a Recovery route for manual retry. Speaker analysis runs on request.
- **Check** Open a test library with one unfinished recording. Check for automatic work versus a retry control.
- **Evidence** S047 · R082 · rust/desktop/src/main.rs:205–270 rust/desktop/src/organize.rs:279–324 rust/desktop/src/people.rs:350–373


## Sheets & titles

### B048 · Create a sheet with Command-N · Prior request

Your requested shortcut and terminology are already part of Rust.

- **Swift** Command-N immediately created and selected a project without a dialog. In the demo the search field had focus afterward.
- **Rust** Opens a blank sheet with keyboard focus on the title. No naming dialog.
- **Check** Press Command-N with the body focused. Begin typing immediately.
- **Evidence** S048 · R057, R085, R086, R127 · rust/desktop/src/main.rs:463–482 rust/desktop/src/commands.rs:39–48

### B049 · Keep empty drafts out of the library · Prior request

- **Swift** A new empty project stayed in the sidebar when I switched to a populated project. Persistence across a restart was not tested.
- **Rust** A blank draft is not stored as a recent sheet. A title alone does not save it. An empty standalone note disappears from Recent.
- **Check** Create a sheet, type just a title and switch away. Then repeat with body text.
- **Evidence** S049 · R092, R094, R128, R131 · rust/desktop/src/main.rs:323–364 rust/src/library.rs:161–231

### B050 · Date placeholder on a new sheet · Prior request

You asked for this placeholder and blur behavior.

- **Swift** Writes New Project plus month, day and time immediately as a real title.
- **Rust** A muted Persian date is the placeholder. Typing replaces it. Clearing restores it. Leaving the field commits the date as editable text.
- **Check** Type a title, clear it, tab into the body and return. Verify that the date is now real text.
- **Evidence** S050 · R087, R088, R089, R127, R128, R129, R130 · rust/desktop/src/Mac.swift:304–346 rust/desktop/src/main.rs:463–482

### B051 · Edit the title and move to the body

- **Swift** Editing the inline project title and pressing Return updated both the window title and its sidebar row.
- **Rust** A separate native title editor accepts a single line. Return or Tab moves to the body. The sheet title is shared by all its sections.
- **Check** Rename from a later section, press Return and reopen the first section.
- **Evidence** S051 · R090, R091, R130 · rust/desktop/src/Mac.swift:310–361 rust/desktop/src/main.rs:299–329

### B052 · Rename from the sidebar

- **Swift** The regular project context menu opens a prefilled Rename dialog with confirm and cancel actions.
- **Rust** The title is edited on the page. Sidebar rows open sheets and have no rename context menu.
- **Check** Right-click a recent sheet and compare rename options.
- **Evidence** S052 · R091 · rust/desktop/src/view.rs:559–625

### B053 · Generate titles automatically

- **Swift** Where Apple Foundation Models are available, generates a title at each new 50-word threshold while automatic naming remains on. Keeps the current title on failure.
- **Rust** The core can suggest a local title from transcript content. The new sheet’s date or explicit title takes priority. There is no repeating 50-word language-model update.
- **Check** Pass 50 and 100 words, then edit a title yourself. Check whether it changes.
- **Evidence** S053 · R093, R125 · rust/desktop/src/main.rs:550–627 rust/src/library.rs:264–300

### B054 · Regenerate a title on demand

- **Swift** Right-click the title or sidebar project to generate a new title and resume automatic updates. Only offered on supported Macs.
- **Rust** There is no regenerate command on the title or sidebar.
- **Check** Right-click both title and sidebar item.
- **Evidence** S054 · rust/desktop/src/commands.rs:73–110 rust/desktop/src/view.rs:204–243

### B055 · Delete a whole sheet

- **Swift** Regular project context menu deletes it with cascading entries and clears active selection. No confirmation dialog is wired here.
- **Rust** There is no sidebar delete-sheet action. Section removal is confirmed individually. Removing the root promotes a surviving section.
- **Check** Inspect removal for a single note and a multi-section sheet using disposable data.
- **Evidence** S055 · rust/desktop/src/organize.rs:504–604 rust/src/library.rs:798–833

### B056 · Show sheet totals under the title

- **Swift** Shows the creation date when empty, then the total transcript count and combined audio duration.
- **Rust** Tags and people appear under the title. Durations belong to individual sections, without one combined total.
- **Check** Compare the title area before and after adding two recordings.
- **Evidence** S056 · rust/desktop/src/people.rs:251–338 rust/desktop/src/view.rs:370–406

### B057 · Start by typing before adding audio · Prior request

You asked for the sheet to work as a text editor.

- **Swift** An empty project displays drop guidance and a Choose files button. It does not expose a blank freeform body editor.
- **Rust** A blank native editor accepts a note directly. File import, recording and dictation are available below it.
- **Check** Create a blank sheet, type a paragraph and reopen it.
- **Evidence** S057 · R096, R131 · rust/desktop/src/view.rs:265–290 rust/desktop/src/Mac.swift:307–317

### B058 · Read several sections in one sheet

- **Swift** A project with three sample transcripts showed all three as separate expanded editable sections with slim dividers in one scrolling document.
- **Rust** Only the selected section has a full editor. Other sections are compact clickable rows above and below it.
- **Check** Add three sections and try reading from the end of one into the next without clicking.
- **Evidence** S058 · R095, R115, R149 · rust/desktop/src/timeline.rs:169–240 rust/desktop/src/view.rs:384–398

### B059 · Follow new content automatically

- **Swift** Scrolls to the bottom when section count changes or more live words are confirmed.
- **Rust** The new section becomes active on completion. During file transcription a dedicated preview replaces the document area.
- **Check** Add a recording while viewing the first section. Observe the scroll position during and after transcription.
- **Evidence** S059 · R114 · rust/desktop/src/main.rs:398–422 rust/desktop/src/view.rs:246–273

### B060 · Which actions belong in the bottom pill?

- **Swift** The bottom pill contained Add file, split Record, a divider and spoken language. No dictation button appeared in the pill.
- **Rust** Dictate, the split Record control and Add File share a compact bottom group. Language selection is automatic.
- **Check** Compare the bottom controls and their order at narrow and wide sizes.
- **Evidence** S060 · R059 · rust/desktop/src/view.rs:47–184

### B061 · Drop files on a sheet

- **Swift** A highlighted drop target accepts multiple files and submits them to the currently selected project.
- **Rust** Files dropped on the native editor or window enter the sheet’s queue. Multiple files are accepted.
- **Check** Drop two short supported files onto the text editor. Check section order.
- **Evidence** S061 · R112, R113 · rust/desktop/src/Mac.swift:282–305 rust/desktop/src/main.rs:532–550

### B062 · Choose files and formats

- **Swift** The picker allows multiple audio and movie files. Listed types include Ogg, Opus, MKV, WebM, AVI and FLAC.
- **Rust** A multi-file picker accepts files broadly. Decoding depends on Symphonia codecs, so acceptance by the picker does not guarantee playback or transcription.
- **Check** Check a WAV, MP3, Opus voice note and video container separately.
- **Evidence** S062 · R111, R118 · rust/desktop/src/main.rs:511–538 rust/src/audio.rs:42–99

### B063 · Where is Share? · Prior request

Your requested share location is at the other end of the bottom bar.

- **Swift** The project export menu is in the top toolbar.
- **Rust** A separate bottom-right pill opposite the recording controls. It becomes usable on a saved, idle sheet.
- **Check** Compare an empty sheet and a saved one. Check the compact-width label.
- **Evidence** S063 · R170, R205 · rust/desktop/src/view.rs:175–205


## Recording

### B064 · Start recording with one click

- **Swift** Click Record to start or stop. Only the adjacent chevron opens the source menu.
- **Rust** Record opens the source picker until a valid source is chosen. Afterward Record starts or stops, and the chevron changes source.
- **Check** Try the main button before and after selecting a source.
- **Evidence** S064 · R069, R080 · rust/desktop/src/main.rs:621–634 rust/desktop/src/view.rs:47–154

### B065 · First source and persistence

- **Swift** Microphone is the initial source. The chosen source persists between sheets.
- **Rust** A new profile starts with no source. The chosen mode and last system app persist across sessions.
- **Check** Start with a clean profile, choose a source, restart and open another sheet.
- **Evidence** S065 · R069, R073 · rust/desktop/src/main.rs:202–217,286–295

### B066 · Which capture modes are available?

- **Swift** The source list offered Microphone, System audio and Mic + system. Selecting system and combined changed the Record icon. No capture was started.
- **Rust** Microphone, system audio and both. The latter two open submenus on Mac.
- **Check** Compare both menu structure and selected checkmarks.
- **Evidence** S066 · R070 · rust/desktop/src/Mac.swift:39–59

### B067 · Assign an individual app to system audio

- **Swift** The Audio from app submenu offered All apps and individual running apps. Choosing Helium displayed its name on Record.
- **Rust** System and Both each open a nested submenu. Choose All Apps or one application inside the intended mode.
- **Check** Switch between Helium alone and Helium plus microphone.
- **Evidence** S067 · R071 · rust/desktop/src/Mac.swift:39–59

### B068 · Refresh the application list

- **Swift** Refresh the alphabetized app list when the bar appears, an app launches or an app quits. Ignore self and duplicate bundles.
- **Rust** Build the list from running apps when opening the menu. Reopen to refresh.
- **Check** Open a new app, reopen the list, then quit that app.
- **Evidence** S068 · R072 · rust/desktop/src/Mac.swift:39–59

### B069 · Show the active recording target

- **Swift** The selected Helium name was still shown next to Record after opening a different project and creating a new one.
- **Rust** Remember the identifier and name. Append up to 12 characters to Record at wider widths. Compact mode hides the name.
- **Check** Pick an app with a long name and shrink the window.
- **Evidence** S069 · R073 · rust/desktop/src/view.rs:47–66 rust/desktop/src/main.rs:286–295

### B070 · Remember an app that has quit

- **Swift** Keep a closed target disabled in the list. Block recording with guidance until the user picks another target or reopens that app.
- **Rust** The menu lists running apps. Starting with a saved, missing app returns an error asking you to reopen it or choose another.
- **Check** Quit a selected test app. Confirm recording cannot switch to all apps silently.
- **Evidence** S070 · R074 · rust/desktop/src/Mac.swift:39–59,139–147

### B071 · System audio permission denied

- **Swift** Request access only for sources including system sound. If denied, open the relevant macOS privacy pane and prompt to reopen Bobnevis.
- **Rust** Check access when starting system capture and show instructions to allow the Rust app and reopen it. No automatic navigation to the privacy pane was found.
- **Check** Deny access on a fresh test profile and inspect the recovery action.
- **Evidence** S071 · R078, R084 · rust/desktop/src/Mac.swift:129–135

### B072 · Microphone permission denied

- **Swift** Request access for microphone and combined modes. If denied, explain the macOS microphone setting and return to idle.
- **Rust** Request microphone permission for microphone or combined mode. Show a localized message on denial.
- **Check** Try mic, then both, with permission denied.
- **Evidence** S072 · R077, R084 · rust/desktop/src/Mac.swift:106–112,232–250

### B073 · Record while dictation is active

- **Swift** Ignore a recording start while dictation is active. Only one recording can run.
- **Rust** Recording cannot start while the dictation microphone is active or the app is busy.
- **Check** Start dictating and click Record.
- **Evidence** S073 · R023 · rust/desktop/src/main.rs:621–624

### B074 · Live transcript during a normal recording

- **Swift** An off-by-default menu toggle explains the power cost of live text and recommends transcription after stopping for long recordings.
- **Rust** Record to disk and run recognition after Stop. There is no live transcription switch in the source menu.
- **Check** Look for a live-text switch and check for words before stopping.
- **Evidence** S074 · R081 · rust/desktop/src/main.rs:388–397,621–664 rust/desktop/src/Mac.swift:39–59

### B075 · Manual or automatic language selection · Prior request

The engine picker was explicitly removed. A language override is a separate decision.

- **Swift** The bottom menu offered Auto, Persian and English. Persian was initially selected and choosing Auto updated the bar.
- **Rust** No language picker. Detect Persian or English from audio, falling back to Persian when detection is inconclusive.
- **Check** Compare a short English clip, a Persian clip and a mixed-language clip.
- **Evidence** S075 · R120 · rust/src/lib.rs:139–155

### B076 · Lock other controls while recording

- **Swift** Disable Add file and Language in the recording sheet. Hide the source chevron and disable Record on other sheets.
- **Rust** Hide the source arrow. Import and navigation have activity guards. Dropping a file while recording shows a try-again message.
- **Check** While recording, try Add File, another sheet and a file drop.
- **Evidence** S076 · R066, R113 · rust/desktop/src/main.rs:463–543 rust/desktop/src/view.rs:94–170

### B077 · Feedback while recording

- **Swift** A pulsing Stop button shows elapsed time. Starting and finishing use an inline spinner. Errors take precedence over the queue count above the bar.
- **Rust** The pill changes to Stop with a warning color. Status messages show startup, source and saving. The pill has no elapsed timer.
- **Check** Observe the first and last seconds of capture.
- **Evidence** S077 · rust/desktop/src/view.rs:47–154 rust/desktop/src/main.rs:386–395,642–654

### B078 · File created on Stop

- **Swift** Stream samples to disk during normal recording. Stop closes and compresses the audio, adds a dated section and queues transcription.
- **Rust** Write raw samples, finalize a mono WAV, then transcribe. Add the saved section after successful recognition.
- **Check** Observe disk use and section visibility before and after recognition.
- **Evidence** S078 · R079, R081, R084 · rust/desktop/src/platform.rs:93–208 rust/desktop/src/main.rs:391–413,588–616

### B079 · Interrupted recording recovery

- **Swift** On relaunch, use the stored filename, start time and sheet identifier to rescue interrupted disk captures and queue them.
- **Rust** Register the capture path before recording. On relaunch show a Recovery count and let the user retry a pending file. The recovery list does not identify the original sheet.
- **Check** Interrupt a disposable capture, relaunch, and check where its recovered section lands.
- **Evidence** S079 · R082 · rust/desktop/src/platform.rs:174–209 rust/desktop/src/organize.rs:294–320 rust/desktop/src/main.rs:564–584

### B080 · Recording time limit

- **Swift** In live transcript mode, silence has no timeout. The session stops automatically after three hours.
- **Rust** No three-hour auto-stop in the normal recording path. Dictation has its own limit.
- **Check** Inspect time limits for recording separately from dictation.
- **Evidence** S080 · rust/desktop/src/main.rs:621–664 rust/desktop/src/platform.rs:168–208

### B081 · Keep audio when no transcript is produced

- **Swift** Save a live-transcribed section and its audio only when the transcript text is nonempty. An empty result skips both.
- **Rust** An empty raw file is discarded. A captured file with samples can remain pending for recovery after recognition fails.
- **Check** Compare a zero-byte capture with a nonempty but silent one.
- **Evidence** S081 · R082 · rust/desktop/src/platform.rs:197–209 rust/desktop/src/main.rs:392–417


## Queue & progress

### B082 · Create a queued section for each file

- **Swift** Filter by supported extension, create an independent queued section per accepted file, save a bookmark and derive the section type from the file.
- **Rust** Queue paths in memory. Persist a section and canonical file path only after recognition succeeds.
- **Check** Drop multiple clips and inspect the sheet before the second starts.
- **Evidence** S082 · R114, R116 · rust/desktop/src/main.rs:532–617

### B083 · Process batches in order and handle failure

- **Swift** Process files serially, taking one waiting entry at a time in submission order.
- **Rust** Process in order. A failure clears the remaining queue. Retry applies to the failing file.
- **Check** Drop valid, invalid and valid files in one batch. Check if the last runs.
- **Evidence** S083 · R114, R117 · rust/desktop/src/main.rs:402–421,532–549 rust/desktop/src/view.rs:676–687

### B084 · Resume a queued batch after relaunch

- **Swift** On relaunch, retry queued or interrupted recorded sections with existing audio. The recovery loop excludes imported files.
- **Rust** Imported paths are in memory. Only registered captures are listed for manual recovery.
- **Check** Restart mid-import and check remaining items.
- **Evidence** S084 · R082 · rust/desktop/src/main.rs:217,532–549 rust/desktop/src/organize.rs:294–320

### B085 · Where progress appears

- **Swift** Show a spinner and a waiting, reading or transcribing label per section. Show a percentage only during transcription.
- **Rust** The active job gets a large progress view with a percentage if duration is known or elapsed processing time otherwise.
- **Check** Compare a known-duration file and one with no duration metadata.
- **Evidence** S085 · R144, R145 · rust/desktop/src/timeline.rs:33–96 rust/desktop/src/view.rs:245–267

### B086 · Animated text-shaped progress bars

This is the progress treatment you singled out in the Swift screenshot.

- **Swift** Draw five text-like lines before partial results, then two below the preview. Animate the fill in reading order with a moving glow on the current line.
- **Rust** Show five rounded lines, then two below the preview. Fill them from the right with an eased gradient and a moving glow.
- **Check** Watch before and after the first words. Check right-to-left movement and glow.
- **Evidence** S086 · R147 · rust/desktop/src/timeline.rs:52–164

### B087 · Preview a long transcript without rendering it all

- **Swift** Keep the latest 800 characters for progress, display up to 500 from a word boundary with an ellipsis and muted color. Present the full editable result at completion.
- **Rust** Build a tail of at most 500 characters from complete word tokens. Show muted text and add an ellipsis near the limit. Send updates at most every 100 ms.
- **Check** Observe the preview on a long recording and verify the full result is preserved.
- **Evidence** S087 · R146, R148, R123 · rust/desktop/src/timeline.rs:6–20,93–109 rust/desktop/src/main.rs:585–595

### B088 · Meter and live words during a recording

- **Swift** Show a blinking dot, input meter and elapsed time. Limit displayed confirmed words to 600 trailing characters, with tentative words in a lighter shade.
- **Rust** The mic meter belongs to dictation. A normal recording has status text without an in-sheet live transcript or tentative word styling.
- **Check** Compare live capture with dictation feedback.
- **Evidence** S088 · rust/desktop/src/view.rs:47–184 rust/desktop/src/main.rs:388–397 rust/desktop/src/voice.rs:123–183

### B089 · Explain when recognition starts

- **Swift** Explain that transcription starts after Stop and replace the explanation with a saving message during finalization.
- **Rust** Startup, source and saving status appear in the app. No dedicated message explaining post-stop recognition appears in the recording pill.
- **Check** Check whether a first-time user can tell when words will arrive.
- **Evidence** S089 · R081 · rust/desktop/src/main.rs:388–397,645–654

### B090 · Transcribe an existing section again

- **Swift** The section menu can transcribe a finished or failed file, video or retained recording again using the current model if audio resolves.
- **Rust** Open section actions and confirm Retry. For an unarchived source the app tries to replace the transcript. A failed new import has a separate Retry action.
- **Check** Edit a section, retry and check when the previous text changes.
- **Evidence** S090 · R157 · rust/desktop/src/organize.rs:503–574 rust/desktop/src/main.rs:570–606

### B091 · Handle moved or missing imported files

- **Swift** Resolve imported audio by bookmark. Hide retry when audio cannot resolve and report a missing original if bookmark resolution later fails.
- **Rust** Store a canonical path. Actions can still be offered for missing files and fail on access. There is no Mac bookmark lookup in this path.
- **Check** Move a borrowed file, then try Play, Reveal and Retry.
- **Evidence** S091 · R116 · rust/desktop/src/main.rs:583–612 rust/desktop/src/organize.rs:503–577

### B092 · Distinguish silence from recognition failure

- **Swift** TinyASR suggests retrying with Whisper. Other empty results identify recording versus file. Failed tasks show a warning and the localized error.
- **Rust** Check peak level, then try a second decode for detected speech with no words. Distinct error messages cover silence and undecodable speech. No Whisper fallback.
- **Check** Try silence, very quiet speech and ordinary Persian speech.
- **Evidence** S092 · R121, R122 · rust/src/lib.rs:139–188


## Sections & playback

### B093 · Section identity and edit badge

- **Swift** Each section header shows a source icon and name, date and time, duration if known, and an Edited chip for revised text.
- **Rust** Inactive sections show a compact source row, date, duration and icon. The selected section has a separate transport. No Edited chip was found.
- **Check** Edit the second of three sections and inspect its identity.
- **Evidence** S093 · R150 · rust/desktop/src/timeline.rs:169–260 rust/desktop/src/view.rs:285–395

### B094 · Reveal section actions

- **Swift** Actions remain visible at reduced opacity until hover or copy confirmation.
- **Rust** Click the ellipsis to open a strip of text actions. Hover highlights the button.
- **Check** Hover and then click the ellipsis.
- **Evidence** S094 · R152 · rust/desktop/src/timeline.rs:250–274 rust/desktop/src/organize.rs:503–555

### B095 · Remove a section and decide what happens to audio

- **Swift** Remove the section and any managed audio directly from the ellipsis menu, stopping its playback first.
- **Rust** Confirm Remove Section. The action explicitly keeps the file. Trashing app-recorded audio is separate.
- **Check** Remove a disposable section and check whether its audio remains.
- **Evidence** S095 · R161 · rust/desktop/src/organize.rs:517–592

### B096 · Play control location

- **Swift** Show a compact Play button in each section header when both timed segments and accessible audio exist.
- **Rust** Small play icons appear for available inactive audio rows. The selected section has a play/pause button, time and a clickable progress track.
- **Check** Compare the selected and collapsed sections.
- **Evidence** S096 · R151, R162 · rust/desktop/src/timeline.rs:196–227,241–328

### B097 · Switch playback between sections

- **Swift** Play starts a new section at zero and stops the previous player. Clicking the same button toggles pause and resume.
- **Rust** Starting another section selects it and replaces the previous player. The current transport toggles pause and resume.
- **Check** Play A, start B and pause and resume B.
- **Evidence** S097 · R162 · rust/desktop/src/main.rs:480–508,665–701 rust/desktop/src/timeline.rs:209–220

### B098 · Fallback for incompatible playback formats

- **Swift** Play supported formats directly. For incompatible media, decode a temporary WAV. An unreadable source quietly skips playback.
- **Rust** Open a streaming decoder. Report errors through the app state. There is no conversion to a temporary playback WAV in this route.
- **Check** Try a file that transcribes but cannot be played by the output decoder.
- **Evidence** S098 · rust/desktop/src/sound.rs:98–123 rust/desktop/src/main.rs:665–701

### B099 · Highlight progress inside the text

- **Swift** Update playback position at 30 Hz. Highlight the current timed segment and separately style the portion already spoken.
- **Rust** Poll every 50 ms. Use short phrases of up to 24 words, with a separate already-spoken range in the Mac editor.
- **Check** Watch a sentence crossing punctuation and a phrase boundary.
- **Evidence** S099 · R166, R167 · rust/desktop/src/main.rs:701–735 rust/src/document.rs:92–130 rust/desktop/src/Mac.swift:450–498

### B100 · Word timing during pauses

- **Swift** Use actual word starts to extend the highlight through the current word and hold through pauses. Matching depends on the text still mapping to timed words.
- **Rust** The displayed highlight follows the latest word start through silence while the player is present. The page tracker separately checks the word end.
- **Check** Pause between words and inspect the last highlight.
- **Evidence** S100 · rust/desktop/src/view.rs:285–305 rust/desktop/src/main.rs:721–735

### B101 · Unmatched words and edits

- **Swift** When word-to-text matching fails, estimate progress proportionally across the timed segment.
- **Rust** Keep mapped spans when possible. A multi-word rewrite can invalidate spans, leaving those words without highlighting or a proportional timing fallback.
- **Check** Replace three words with one and replay that phrase.
- **Evidence** S101 · R105, R106 · rust/src/document.rs:35–79,92–106

### B102 · Click transcript text to seek

- **Swift** A single click in the active section jumps to the word start or the segment start when no word maps. Seeking while paused resumes playback.
- **Rust** A single click with a player loaded or Command-click while idle seeks to a mapped word and resumes. Unmapped text has no segment jump fallback.
- **Check** Try an ordinary click while idle, Command-click, then click while paused.
- **Evidence** S102 · R164, R165 · rust/desktop/src/Mac.swift:362–370 rust/desktop/src/main.rs:364–379,665–700

### B103 · Drag to select during playback

- **Swift** Dragging a selection avoids the playback jump. Clicks in inactive sections only edit the document.
- **Rust** The native editor intercepts a single mouse-down while the player is loaded before it can distinguish a drag. Selecting text can trigger a seek.
- **Check** Drag over a sentence during playback. Check selection and the playhead.
- **Evidence** S103 · rust/desktop/src/Mac.swift:362–370 rust/desktop/src/view.rs:295–305


## Transcript editing

### B104 · Edit transcript text directly

- **Swift** Edit the transcript in place using a growing native plain-text field with undo enabled and automatic quotes, dashes and text replacements disabled.
- **Rust** The active Mac section uses a plain native text view with selection, undo and a scrollable viewport.
- **Check** Type and undo a mixed Persian and English edit.
- **Evidence** S104 · R096, R099, R100, R101 · rust/desktop/src/Mac.swift:405–435 rust/desktop/src/view.rs:296–311

### B105 · When edits reach storage

- **Swift** Update the visible draft while typing. Commit after 600 ms of inactivity or immediately when editing ends.
- **Rust** Each body change sends the current text to Rust. The app updates word spans and writes the document on the edit event.
- **Check** Type continuously in a long section and immediately switch sheets.
- **Evidence** S105 · R102 · rust/desktop/src/Mac.swift:350–361 rust/desktop/src/main.rs:328–360 rust/src/document.rs:34–74

### B106 · Protect speaker labels while editing

- **Swift** Reject edits that cross an inline speaker label and beep. Exclude label attachments from plain-text selections copied by the editor.
- **Rust** Speaker chips live outside the body. Typing cannot overwrite them. Copying the body omits these names.
- **Check** Select across a speaker change and copy the selection.
- **Evidence** S106 · rust/desktop/src/people.rs:239–321 rust/desktop/src/timeline.rs:353–400

### B107 · Restore original transcript

- **Swift** Restore original initially restored the transcript. With the editor still focused, moving to Search brought the discarded edit back. A second restore with focus elsewhere stuck.
- **Rust** The section menu offers Restore even before an edit. Confirm to rebuild the document from saved words.
- **Check** Check the command before and after editing. Confirm on a scratch copy.
- **Evidence** S107 · R156 · rust/desktop/src/organize.rs:504–511,562–576 rust/desktop/src/timeline.rs:401–423

### B108 · Reveal audio in Finder

- **Swift** Show recording or original file in Finder when the section has resolvable media.
- **Rust** Show File is offered for unarchived sources. It uses the stored path.
- **Check** Reveal a recording and an imported clip.
- **Evidence** S108 · R158 · rust/desktop/src/organize.rs:510–516,572–580

### B109 · Delete only recorded audio

- **Swift** Delete managed recording audio independently, stop active playback and preserve the section text. The command is absent for borrowed files.
- **Rust** On Mac, confirm trash for an app recording. Stop playback and archive the audio while keeping text. The command is absent for borrowed files.
- **Check** Compare an imported file and a disposable recording. Verify retained text.
- **Evidence** S109 · R160 · rust/desktop/src/organize.rs:512–526,577–585


## Speakers & profiles

### B110 · Show speakers per sheet or per section

- **Swift** The Speakers pill removed the inline labels and retained its two-speaker count.
- **Rust** The title-row button runs detection for the selected audio section on Mac. A text note offers People instead. No always-visible detected count.
- **Check** Switch sections and compare the toggle, count and labels.
- **Evidence** S110 · R177 · rust/desktop/src/people.rs:282–304,354–376

### B111 · Schedule speaker detection

- **Swift** Queue eligible sections for speaker analysis, process one at a time and defer for other work. Show a detecting label while waiting with speakers visible.
- **Rust** Start analysis on the current audio section when requested. The app enters a busy state and shows detection status. No multi-section analysis queue was found.
- **Check** Enable speakers on a sheet with two recordings while one job is busy.
- **Evidence** S111 · R177 · rust/desktop/src/people.rs:354–374,774–795 rust/desktop/src/main.rs:382–387

### B112 · Place names beside speech or above the transcript

- **Swift** Speaker labels appear inline inside the same editable transcript, keeping playback highlighting and click-to-seek available.
- **Rust** The title area has speaker chips. With detected speakers enabled, paged original words and speaker controls replace the editable Mac transcript. Turn speakers off to resume editing.
- **Check** Locate a speaker change halfway through a long section and rename that speaker.
- **Evidence** S112 · R178 · rust/desktop/src/people.rs:239–253,306–339 rust/desktop/src/view.rs:307–398

### B113 · Fallback name of an unknown speaker

- **Swift** Resolve a confirmed contact first, then a recording-only alias, then Speaker N. An unassigned speaker has an Unknown label.
- **Rust** Display the linked name or local alias, then a numbered speaker label. The title row also supports manual people.
- **Check** Compare unnamed, linked and local names.
- **Evidence** S113 · rust/desktop/src/people.rs:231–238 rust/src/people.rs:200–203

### B114 · Search for a contact by typing

- **Swift** Click an inline label to open a searchable contact picker. Return on an exact case-insensitive name links that contact.
- **Rust** Click a speaker chip and filter names or identifiers. Clicking a result links it. Return submits the typed name as a permanent contact.
- **Check** Search by name, by identifier and with different capitalization. Check duplicates.
- **Evidence** S114 · R180 · rust/desktop/src/people.rs:154–171,538–571 rust/src/people.rs:60–67

### B115 · Create and link a permanent contact

- **Swift** Create a permanent contact from a typed name and immediately link the current speaker.
- **Rust** Use Add to Contacts in the picker. A contact with that name is reused or created and linked.
- **Check** Type a new name and confirm. Inspect Contacts.
- **Evidence** S115 · R181 · rust/desktop/src/people.rs:573–593 rust/src/people.rs:170–192

### B116 · Name a speaker just for this conversation

- **Swift** Assign a name only within the current talk through the speaker picker without adding a contact.
- **Rust** A local-only button stores an alias for the selected section. Its wording refers to the sheet.
- **Check** Assign a local name, check another section and look for a permanent contact.
- **Evidence** S116 · R182 · rust/desktop/src/people.rs:592–610 rust/src/people.rs:170–192

### B117 · Assign the same person to another speaker

- **Swift** Linking removes the same contact from any other speaker in that section, clears a local alias, learns an available voice embedding and refreshes suggestions.
- **Rust** Move the link within the clip, replace a local alias, reload available voice samples and recalculate suggestions.
- **Check** Assign one test person to two slots and check the first slot.
- **Evidence** S117 · R183 · rust/src/people.rs:121–157,170–236 rust/desktop/src/people.rs:147–154

### B118 · When to suggest a known voice

- **Swift** Only suggest an unlinked contact for a sufficiently close, clearly preferred voice match. Suggest a given person once per section.
- **Rust** Rank eligible contacts by voice distance. Use a distance under 0.4 and a lead of at least 0.08 over the runner-up. Each suggestion is unique within the clip.
- **Check** Compare a clear match with two nearly identical candidates.
- **Evidence** S118 · R186 · rust/src/people.rs:201–236

### B119 · Accept a voice suggestion

- **Swift** Use the inline accept action to confirm a suggested contact and add the voice sample to their profile.
- **Rust** Confirm with Yes inside the speaker picker and link the existing contact. A stored voice sample then contributes to that contact.
- **Check** Confirm from a test recording and check the learned count.
- **Evidence** S119 · R187 · rust/desktop/src/people.rs:503–530 rust/src/people.rs:121–155

### B120 · Reject and remember a suggestion

- **Swift** Rejecting stores the rejected identity for this speaker, removes the link and attempts another match.
- **Rust** No records the declined contact for this clip and speaker. Reloading excludes it from later suggestions.
- **Check** Reject a suggestion and reopen the same picker.
- **Evidence** S120 · R187 · rust/desktop/src/people.rs:528–540 rust/src/people.rs:193–219

### B121 · Open the profile from a linked name

- **Swift** Open a linked profile directly from the speaker picker.
- **Rust** Choose Open Profile in the picker to show the contact group and profile.
- **Check** Open a linked profile from a selected section.
- **Evidence** S121 · R184 · rust/desktop/src/people.rs:610–621

### B122 · Correct a wrong assignment

- **Swift** The Not this person action lets the user correct a previously confirmed assignment from the picker.
- **Rust** Remove Name clears the assignment. Declining a suggestion is a different action. The prior person may be suggested again.
- **Check** Unlink a mistaken assignment and reopen the speaker.
- **Evidence** S122 · R185 · rust/desktop/src/people.rs:621–636 rust/src/people.rs:170–199

### B123 · Browse contacts from the sidebar

- **Swift** Show up to five alphabetically sorted contacts with colored initial avatars and voice status. Expand or collapse the full list.
- **Rust** Open the People list. Rows include an avatar, name, permanent tag, learned-voice icon where available and sheet count. No five-contact expander.
- **Check** Inspect six or more contacts and access the last one.
- **Evidence** S123 · rust/desktop/src/people.rs:750–773 rust/desktop/src/organize.rs:389–459

### B124 · Rename a contact

- **Swift** Choosing Rename from the profile menu displayed an editable name popover with the current name selected and a Save button. Escape closed it.
- **Rust** Use Rename on the profile. Submit with the button or Return. Empty input closes the editor. The name itself has no double-click binding.
- **Check** Double-click, try the explicit rename action, then test Return and Escape.
- **Evidence** S124 · R190 · rust/desktop/src/people.rs:155–181,637–666

### B125 · Copy a permanent contact ID

- **Swift** The profile showed a permanent export tag. Its tooltip stated that it never changes.
- **Rust** An identifier appears in the list, picker and profile and follows a rename. The profile uses a static label without an explicit copy button.
- **Check** Try selecting the identifier and compare the Markdown export.
- **Evidence** S125 · rust/desktop/src/people.rs:637–660,750–773 rust/src/people.rs:60–66 rust/src/library.rs:700–713

### B126 · Voice training and last seen

- **Swift** The profile showed a learned voice, talk count and time last heard.
- **Rust** The profile shows the number of learned recordings or an unlearned message. Last-heard time is absent.
- **Check** Inspect an untrained person and a trained one.
- **Evidence** S126 · R188 · rust/desktop/src/people.rs:697–706

### B127 · What the speaker statistics include

- **Swift** The profile summarizes speaking time and share, words, pace, talks and projects.
- **Rust** Display word count, speaking time and words per minute when available. Related sheets appear below. No explicit percentage share is shown.
- **Check** Check stats for a two-person conversation of known duration.
- **Evidence** S127 · R188 · rust/desktop/src/people.rs:705–717 rust/src/people.rs:292–333

### B128 · Follow a conversation partner

- **Swift** Show common conversation partners with clickable links to their profiles.
- **Rust** Partner chips with counts open the other profile and group.
- **Check** Follow a partner, then try returning to the first person.
- **Evidence** S128 · R189 · rust/desktop/src/people.rs:725–747

### B129 · Frequent word counts

- **Swift** Show the person's frequent words and counts inside the profile.
- **Rust** Display common words as a line separated by dots. The UI discards the numeric counts.
- **Check** Look for how often a repeated word was spoken.
- **Evidence** S129 · R189 · rust/desktop/src/people.rs:716–726

### B130 · Navigate back to a talk from a profile

- **Swift** Click a profile talk to return to the associated project.
- **Rust** Related sheets appear under the profile. Selecting a sheet opens it, without a dedicated per-utterance jump.
- **Check** Open a profile with more than one recording in one sheet and navigate back.
- **Evidence** S130 · rust/desktop/src/organize.rs:391–450

### B131 · Delete a person safely

- **Swift** Ask for confirmation. Remove the contact and links while retaining recording entries.
- **Rust** Confirm deletion in the profile. Keep sheets and audio and clear the associated contact references.
- **Check** Cancel first, then confirm only on an isolated sample contact.
- **Evidence** S131 · R191 · rust/desktop/src/people.rs:665–695 rust/src/people.rs:166–169

### B132 · Delete straight from a sidebar row

- **Swift** The sidebar context menu deletes a contact directly, bypassing the profile's confirmation dialog.
- **Rust** Removal lives in the profile and requires confirmation. No sidebar shortcut to bypass it was found.
- **Check** Right-click a contact row and compare the options.
- **Evidence** S132 · rust/desktop/src/people.rs:663–695,750–773


## Copy & Markdown

### B133 · Copy edited text from one section

- **Swift** The section copy icon copies the nonempty edited text and switches to a checkmark for 1.4 seconds.
- **Rust** Copy is in section actions and in the Share menu. It copies the current document and gives status feedback.
- **Check** Edit the second section and copy it. Inspect the confirmation.
- **Evidence** S133 · R154 · rust/desktop/src/main.rs:296–303 rust/desktop/src/organize.rs:505–511,568–573

### B134 · Copy timestamps and names

- **Swift** Copy a section with timestamps when segments exist, optionally including speaker names when available.
- **Rust** Copy with Time and Speaker groups original timed words at speaker changes, pauses or 15-second intervals. Linked contacts can include IDs.
- **Check** Change a transcript word and compare timed copy with plain copy.
- **Evidence** S134 · R155 · rust/desktop/src/timeline.rs:353–400

### B135 · Copy one section or the entire sheet

- **Swift** The toolbar export menu copies all text or copies all with timestamps and speakers.
- **Rust** Share → Copy Text copies only the active document. The Markdown file contains the whole sheet.
- **Check** Make two sections with unique text and inspect the clipboard.
- **Evidence** S135 · R171 · rust/desktop/src/Mac.swift:35–38 rust/desktop/src/main.rs:297–303 rust/src/library.rs:678–721

### B136 · Markdown structure

- **Swift** The sheet title becomes a first-level heading. Nonempty sections get second-level headings with their transcript text in order.
- **Rust** Include sheet metadata, tags and named people. Include source and date subheadings for multiple sections. Use the edited body for each.
- **Check** Export one section, then two. Check ordering, names, tags and edited text.
- **Evidence** S136 · R172, R173 · rust/src/library.rs:379–411,678–721

### B137 · File export types · Prior request

You requested Markdown-only file export.

- **Swift** The export menu offered Markdown, plain TXT, TXT with timestamps and speakers, and SRT. No file was written.
- **Rust** Save Markdown only. Copying text to the clipboard remains available.
- **Check** Compare Save menu choices and the file extension.
- **Evidence** S137 · rust/desktop/src/Mac.swift:35–38 rust/desktop/src/organize.rs:598–645

### B138 · Subtitles spanning multiple recordings · Prior request

Covered by your Markdown-only request.

- **Swift** SRT joins section timings end to end. Sections without timestamps get one cue covering at least a second.
- **Rust** No concatenated subtitle export. Timestamps can be copied for individual sections.
- **Check** Check how a second section’s timestamps are represented.
- **Evidence** S138 · rust/desktop/src/timeline.rs:353–400 rust/desktop/src/organize.rs:503–527

### B139 · Per-section subtitle action · Prior request

Covered by your Markdown-only request.

- **Swift** Timed media sections offer subtitle export from the section menu. File and video sections also get a captions shortcut.
- **Rust** No subtitle file command in section actions.
- **Check** Inspect a video section’s actions.
- **Evidence** S139 · rust/desktop/src/organize.rs:503–528

### B140 · Write beside the original video · Prior request

Covered by your Markdown-only request.

- **Swift** For videos, offer saving subtitles beside the source. A preference also supports automatic saving after successful transcription.
- **Rust** No automatic subtitle sidecar or adjacent-save prompt. Export uses a user-chosen destination.
- **Check** Check the source folder after importing a test video.
- **Evidence** S140 · rust/desktop/src/organize.rs:598–645 rust/desktop/src/settings.rs:181–215


## Settings & typography

### B141 · Settings layout and tabs · Prior request

These are the three settings tabs you specified.

- **Swift** The dedicated Settings window has General, Models, Dictation, Integrations, AI tools, Storage and About tabs.
- **Rust** Separate window with General, Dictation and About. Recording source, appearance, disk cap and shortcuts appear in General on Mac.
- **Check** Open settings twice, switch tabs and close just that window.
- **Evidence** S141 · R047, R048, R049, R193 · rust/desktop/src/settings.rs:19–72,181–215,348–405

### B142 · Interface language

- **Swift** The default is Persian with Iranian number and date formatting. English is selectable. A restart applies language changes.
- **Rust** The interface is primarily Persian. Some runtime errors are in English. There is no interface language switch.
- **Check** Try changing the interface without changing speech recognition.
- **Evidence** S142 · rust/desktop/src/settings.rs:181–214 rust/desktop/src/view.rs:34–46 rust/src/lib.rs:147–188

### B143 · Sidebar direction and writing direction

- **Swift** In the Persian macOS demo the sidebar appeared on the right, with the project document to its left. This also matched the RTL order inside the bottom control pill.
- **Rust** The Mac editor uses right-to-left Persian and natural direction otherwise. The sidebar is a fixed part of the window layout.
- **Check** Compare mixed text, title alignment and physical sidebar placement.
- **Evidence** S143 · R059, R098 · rust/desktop/src/Mac.swift:437–444 rust/desktop/src/editor.rs:67 rust/desktop/src/view.rs:445–610

### B144 · Theme controls

- **Swift** System was initially selected. Clicking Light and then Dark changed the active appearance selection immediately.
- **Rust** General offers System, Light and Dark. Dark uses the Swift navy and orange colors. Light uses blue accents.
- **Check** Switch all three themes and check the sheet, settings, menus and floating panel.
- **Evidence** S144 · R050, R203, R204 · rust/desktop/src/settings.rs:97–124,198–202 rust/desktop/src/theme.rs:54–91

### B145 · Sync speech language across settings and toolbar

- **Swift** The Auto choice made in the sheet was also selected in General settings.
- **Rust** Automatic Persian or English detection. There is no shared manual preference to synchronize.
- **Check** Check Settings and the bottom bar for a manual override.
- **Evidence** S145 · rust/src/lib.rs:139–156 rust/desktop/src/settings.rs:181–215

### B146 · Persian half-space cleanup

- **Swift** Offer a separate half-space cleanup switch, on by default.
- **Rust** No separate cleanup toggle or corresponding normalization step was found in the transcript-to-document path.
- **Check** Compare Persian compound words and verb prefixes in the saved document.
- **Evidence** S146 · rust/src/document.rs:10–33 rust/desktop/src/settings.rs:181–215

### B147 · Convert digits in transcribed text

- **Swift** Offer a separate Persian-digit conversion switch, on by default.
- **Rust** The UI localizes some numbers. There is no separate conversion preference for transcript digits.
- **Check** Check a spoken date and phone number inside the text and the exported file.
- **Evidence** S147 · rust/src/document.rs:10–33 rust/desktop/src/view.rs:34–45

### B148 · Normalize Arabic letter variants

- **Swift** Always convert Arabic yeh and kaf to the Persian variants, regardless of optional cleanup switches.
- **Rust** The document builder keeps the recognizer’s characters. No explicit replacement step appears there.
- **Check** Compare Arabic and Persian letter forms in the output.
- **Evidence** S148 · rust/src/document.rs:10–33 rust/src/lib.rs:155–185

### B149 · Choose a Persian typeface

- **Swift** Offer Vazirmatn by default plus IBM Plex Sans Arabic, Estedad and Shabnam.
- **Rust** Use bundled Vazirmatn for the Mac editor where available, with a system fallback. No font picker.
- **Check** Check the editor and available font controls.
- **Evidence** S149 · R097 · rust/desktop/src/Mac.swift:441–445 rust/desktop/src/main.rs:765–775

### B150 · Choose body weight

- **Swift** Offer Thin, Extra Light, Light and Regular. Default to Light.
- **Rust** Regular body and bold title in the native Mac editor. No weight setting.
- **Check** Compare the weight of the same paragraph side by side.
- **Evidence** S150 · rust/desktop/src/Mac.swift:441–445

### B151 · Choose text size and preview it

- **Swift** The size slider started at 17 and accepted 22. General settings included a mixed Persian and English text preview.
- **Rust** Fixed 18-point body and 24-point title on Mac. No adjustable sample in General.
- **Check** Compare readability at ordinary and high display scaling.
- **Evidence** S151 · R097 · rust/desktop/src/Mac.swift:441–445 rust/desktop/src/settings.rs:181–215

### B152 · Launch at login

- **Swift** Register or unregister Bobnevis with the macOS login service using a toggle.
- **Rust** No login-item control in the current settings window.
- **Check** Look for a way to start dictation automatically at login.
- **Evidence** S152 · rust/desktop/src/settings.rs:181–215

### B153 · Replay the introduction

- **Swift** General settings can reopen the introduction in its own window. Replay permits skipping model setup.
- **Rust** No replay control. Preferences are directly accessible in the settings window.
- **Check** Try to re-open first-use guidance without resetting preferences.
- **Evidence** S153 · rust/desktop/src/settings.rs:181–215

### B154 · About screen and logo

- **Swift** Show the animated penguin, app name, version and third-party credits.
- **Rust** A wave icon, version, operating system, short description, technology credits and license text. The About screen has no animated penguin.
- **Check** Compare the About graphic separately from the executable’s icon.
- **Evidence** S154 · R055, R202 · rust/desktop/src/settings.rs:283–311

### B155 · Configure AI title generation

- **Swift** Show on-device title engine availability. Edit or reset the prompt under AI tools.
- **Rust** The local title logic has no prompt editor or model availability indicator.
- **Check** Check whether a title prompt can be changed or reset.
- **Evidence** S155 · rust/src/title.rs:1–85 rust/desktop/src/settings.rs:181–215

### B156 · Connect desktop AI tools

- **Swift** Provide copy buttons for a Claude Code command and desktop or Cursor JSON configuration.
- **Rust** No AI tool setup or configuration-copy controls in the current settings.
- **Check** Look for configuration buttons for external clients.
- **Evidence** S156 · rust/desktop/src/settings.rs:181–312

### B157 · Install a command-line helper

- **Swift** Copy a terminal example or install a command symlink in the user's local bin folder.
- **Rust** No terminal setup or symlink installer in Settings. A Rust CLI exists separately.
- **Check** Compare access to a command-line workflow from the desktop app.
- **Evidence** S157 · rust/desktop/src/settings.rs:181–312 rust/src/main.rs


## Recording storage

### B158 · Storage details and folder shortcuts

- **Swift** Show recording count and disk usage plus model size. Explain which inputs are never copied. Offer Finder shortcuts to both folders.
- **Rust** General shows decimal GB used by recordings and the protection rules. No model footprint, recording count or folder buttons in this panel.
- **Check** Check which files count toward the displayed usage and which folders can be opened.
- **Evidence** S158 · R052 · rust/desktop/src/settings.rs:201–210

### B159 · Recording retention rule · Prior request

You requested a limit only for app-made recordings. The limit can be exceeded by protected files.

- **Swift** Keep recorded project audio until manually deleted. Storage presents a bulk cleanup action with no age or quota controls.
- **Rust** On Mac, choose Unlimited, 1, 5 or 10 GB. After a successful recording transcription, move eligible old captures to Trash when over the cap. Protect imports, pins, incomplete work and the newest recording.
- **Check** Choose a small limit in a disposable library and check which recordings would qualify.
- **Evidence** S159 · R002, R003, R004, R005, R006, R052, R083 · rust/desktop/src/settings.rs:204–209 rust/src/library.rs:452–496 rust/desktop/src/main.rs:598–606

### B160 · Clear all recorded audio at once

- **Swift** Disable cleanup at zero recordings. Confirm deletion, stop playback, remove managed recording audio and retain transcripts.
- **Rust** No bulk clear control in General. Individual recordings can be trashed and the cap can manage older audio.
- **Check** Inspect cleanup choices at zero and multiple recordings.
- **Evidence** S160 · R083 · rust/desktop/src/settings.rs:181–215 rust/desktop/src/organize.rs:512–526

### B161 · Handle recordings removed outside the app

- **Swift** Forget links to externally deleted recording files while preserving the original transcript.
- **Rust** Playback and retry use the stored path. The current section actions do not expose a dedicated command to forget a missing file.
- **Check** Move a scratch recording out of the library, then inspect recovery and playback.
- **Evidence** S161 · rust/desktop/src/organize.rs:503–591 rust/desktop/src/main.rs:665–700


## First run

### B162 · First-run guidance and navigation

- **Swift** A ten-step tour includes Back and Next. Left and right arrow shortcuts follow the language direction.
- **Rust** A single Mac storage panel offers size choices and Save. No tour, step count or directional controls.
- **Check** Check forward and back gestures on a clean profile.
- **Evidence** S162 · R001 · rust/desktop/src/organize.rs:322–389

### B163 · Skip or defer setup

- **Swift** First-run Skip takes users to model setup when needed, otherwise to the final page. Replay Skip exits.
- **Rust** The storage view sits in the main window. Save commits the selection. Other navigation remains visible. Without a persisted limit, setup can reappear.
- **Check** Leave setup without saving, then relaunch.
- **Evidence** S163 · R001, R126 · rust/desktop/src/organize.rs:26–46,58–85,322–389

### B164 · Choose dictation keys during setup

- **Swift** Choose Option-Space, Option-F5, right Option or a custom shortcut in the introduction.
- **Rust** No shortcut choice on first run. General shows key combinations and Dictation offers trigger modes.
- **Check** Check what a first-time user learns about tap and hold.
- **Evidence** S164 · R001, R010 · rust/desktop/src/settings.rs:181–254 rust/desktop/src/organize.rs:322–389

### B165 · Explain permissions before first use

- **Swift** The final page exposes permission actions and a separate finish button.
- **Rust** Source-specific requests happen at use. Settings reports Accessibility status. No onboarding permission checklist.
- **Check** Compare the steps before the first external dictation.
- **Evidence** S165 · R019, R078 · rust/desktop/src/Mac.swift:75–93,106–112,130–135 rust/desktop/src/settings.rs:215–262


## Earlier scope decisions

### B166 · Show a transcription model picker · Prior request

You explicitly asked to remove model selection.

- **Swift** The Models tab groups installed and downloadable models and displays machine guidance. Click an installed model to switch.
- **Rust** No model selector. A single TinyASR pipeline loads bundled language assets on demand.
- **Check** Check available models and first offline start.
- **Evidence** S166 · R119 · rust/src/lib.rs:65–119 rust/desktop/src/settings.rs:181–311

### B167 · Install a custom Whisper model · Prior request

You asked to remove the other large models.

- **Swift** Add a WhisperKit repository and variant with an optional display name. Require the repository and variant.
- **Rust** No WhisperKit repository form or additional model download path in Settings.
- **Check** Look for custom repository inputs.
- **Evidence** S167 · rust/desktop/src/settings.rs:181–311

### B168 · Delete or reveal individual model files · Prior request

Part of the single-engine design.

- **Swift** A model context menu offers Delete download, remove custom entry when applicable and Show in Finder.
- **Rust** Bundled resources have no visible per-model management menu.
- **Check** Inspect the settings and resources workflow.
- **Evidence** S168 · rust/desktop/src/settings.rs:181–311 rust/src/lib.rs:65–119

### B169 · Telegram bot and pairing · Prior request

You explicitly excluded the bot and Telegram attachments.

- **Swift** Integrations provides BotFather access, bot configuration and removal, a pairing link, paired user removal and a run-while-open switch.
- **Rust** No bot configuration, pairing or remote queue. Local recognition does not require Telegram.
- **Check** Check Settings and what happens when the desktop window closes.
- **Evidence** S169 · rust/desktop/src/settings.rs:181–311 rust/desktop/src/main.rs:163–185


## Additional dictation choices

### B170 · Starting dictation during playback

- **Swift** The dictation start handler checks the recorder. No explicit playback stop was found there.
- **Rust** The player is dropped when dictation begins.
- **Check** Play a disposable clip, then start dictation. Check whether audio stops.
- **Evidence** S009 · R024 · App/Core/DictationController.swift:149–193 · rust/desktop/src/voice.rs:119–132

### B171 · Preview the dictation panel in Settings

- **Swift** The dictation settings describe the shortcut and feedback controls. There is no separate panel preview.
- **Rust** Settings can open a mock panel with an illustrative meter and a close control. It does not record.
- **Check** Try the preview without giving microphone access.
- **Evidence** S028, S030 · R041, R200, R201 · rust/desktop/src/settings.rs:270–282

### B172 · Remove one dictation from history

- **Swift** History items are entries in a built-in project with the standard section actions.
- **Rust** Each item can be deleted after a second click. An explicit Cancel appears. No bulk clear button.
- **Check** Delete a disposable history item and inspect the confirmation and Cancel behavior.
- **Evidence** S026, S095 · R045 · rust/desktop/src/organize.rs:216–269

### B173 · Select automatic clipboard output

- **Swift** Type into the destination when possible. Clipboard copying is a fallback when typing is unavailable.
- **Rust** Writes the recognized text to the clipboard instead of inserting into a field.
- **Check** Choose Copy, dictate a sample and check the destination and clipboard.
- **Evidence** S018 · R021, R196 · rust/desktop/src/voice.rs:196–229

### B174 · Choose a review step before sending

- **Swift** There is no dedicated review-before-delivery mode in the standard live typing workflow.
- **Rust** Review leaves the result in the floating panel for manual copying.
- **Check** Finish a sample and decide whether to send it, copy it or dismiss it.
- **Evidence** S018, S031 · R022, R197 · rust/desktop/src/voice.rs:196–232

### B175 · Replace selected text in a sheet

In a native test with dummy text, the Rust Mac editor inserted at a caret, rejected a nonempty selection and rejected a hidden field. This tested the insertion function without audio.

A native test of the actual Mac sheet insertion function inserted “middle ” between “left ” and “right”. It refused a nonempty selection and a hidden editor. External app delivery uses a different path and was not tested live.

- **Swift** The typing mechanism sends keyboard events to the focused control. Replacement depends on the receiving editor’s selection behavior.
- **Rust** Toolbar dictation uses the body view only. It refuses to overwrite a selection or insert while hidden or composing marked text.
- **Check** Select a word in the sheet, dictate and inspect both selection and result.
- **Evidence** S012 · R015 · rust/desktop/src/editor.rs:186–192 rust/desktop/src/Mac.swift:500–506

### B176 · Stop retaining future dictations

- **Swift** Disabling the history switch prevents new entries. The separate last-result shortcut can still use the most recent text in memory.
- **Rust** Turning history off stops new entries without clearing existing ones. The session’s last result remains in memory.
- **Check** Turn history off after a test entry, then check saved and last-result controls.
- **Evidence** S025, S020 · R032 · rust/src/library.rs:51–70

### B177 · Click Finish without losing the target

- **Swift** The floating panel ignores clicks. The global shortcut and menu commands end dictation.
- **Rust** The panel asks to open without activating. Clicking Finish could change external focus and fail the later same-field check. This needs a live test.
- **Check** Use the floating Finish control while the cursor is in another app. Check where keyboard focus ends up.
- **Evidence** S029 · R036 · rust/desktop/src/voice.rs:254–277,363–402


## Additional controls

### B178 · Pick the recording source in Settings

- **Swift** Use the composer’s recording menu. General does not include that same source picker.
- **Rust** General has a button to open the recording source picker.
- **Check** Try changing the target without opening a sheet.
- **Evidence** S066 · R051 · rust/desktop/src/settings.rs:198–207

### B179 · Keyboard shortcut reference

- **Swift** Dictation has shortcut recorders. Other key equivalents appear in native menus and guidance.
- **Rust** A static ten-item shortcut reference appears in General. It has no editing controls.
- **Check** Check whether a user can find commands and discover which keys can be reassigned.
- **Evidence** S006 · R053 · rust/desktop/src/settings.rs:181–215

### B180 · When settings changes are blocked

- **Swift** Many preferences use live settings bindings. No common busy guard was found around all General controls.
- **Rust** Preferences save when changed. Active recording, dictation or processing blocks edits and shows an error.
- **Check** Compare controls before and during processing.
- **Evidence** S141, S144 · R054 · rust/desktop/src/settings.rs:97–124

### B181 · Dismiss only the settings window

- **Swift** Uses a native Settings scene with platform window behavior. Escape behavior needs a live check.
- **Rust** Escape or Command-W closes just Settings. Command-comma activates the same window.
- **Check** Try Escape and Command-W, then open preferences twice.
- **Evidence** S141 · R056 · rust/desktop/src/settings.rs:331–342

### B182 · Quit from inside Settings

- **Swift** The app-level Command-Q command hides the app to the menu bar. Settings-specific handling needs a live check.
- **Rust** Command-Q quits only while idle. No busy explanation here.
- **Check** Use Command-Q with the Settings window active in a scratch instance.
- **Evidence** S043 · R058 · App/BobnevisApp.swift:162–181 · rust/desktop/src/settings.rs:338–347

### B183 · Manual save and what it saves

- **Swift** Body edits autosave after the editor delay. No custom multi-purpose Command-S action was found.
- **Rust** Cmd+S submits the current inline edit, saves the storage limit, or writes the current document. It ignores blank drafts and active tasks.
- **Check** Use Command-S with a title, tag picker, text editor and setup panel active.
- **Evidence** S105 · R103 · rust/desktop/src/commands.rs:185–214

### B184 · Application menu organization

- **Swift** SwiftUI adds New Project, a dedicated Dictation menu, Hide to Menu Bar and Show the Intro to standard menus.
- **Rust** App, File, Edit, Audio and Window menus expose settings, quit, file operations, native edits, audio controls and window actions.
- **Check** Compare control placement and menu keyboard shortcuts.
- **Evidence** S044 · R108 · App/BobnevisApp.swift:162–181 · rust/desktop/src/commands.rs:72–110

### B185 · Escape precedence

- **Swift** Escape cancels active dictation globally. Individual native controls handle their own cancellation.
- **Rust** Escape closes a picker or section menu first, then cancels visible dictation, otherwise returns to the sheet and clears filters while idle.
- **Check** Try Escape in a picker, a filtered list and the floating panel separately.
- **Evidence** S019 · R109 · rust/desktop/src/commands.rs:210–227

### B186 · Window management shortcuts

- **Swift** Uses native macOS window commands and an app-specific hide-to-menu-bar shortcut.
- **Rust** Cmd+M minimizes, Ctrl+Cmd+F toggles full screen, Cmd+W closes and Cmd+Q quits. Zoom is also in the Window menu.
- **Check** Minimize, zoom, toggle full screen and close a scratch window.
- **Evidence** S035, S042 · R110 · App/BobnevisApp.swift:162–181 · rust/desktop/src/commands.rs:42–68

### B187 · Opening a library from the other version

- **Swift** Swift keeps projects and entries in its own SwiftData library.
- **Rust** The Rust library is stored in its own application support directory. There is no automatic SwiftData migration.
- **Check** Inspect the initial library and whether projects can appear without manual import.
- **Evidence** S047 · R067 · rust/desktop/src/main.rs:125–146

### B188 · Launch a second instance

- **Swift** Uses the macOS app and SwiftData lifecycle. An equivalent explicit file lock was not identified in the startup code.
- **Rust** An exclusive instance lock prevents two processes from opening the same library.
- **Check** Check how the app prevents simultaneous access to a single library without opening live user data.
- **Evidence** S042 · R068 · rust/desktop/src/main.rs:739–765


## Capture & performance

### B189 · Capture browser helper audio

The Swift helper also walks parent process IDs. This may matter for helpers with unrelated bundle identifiers.

- **Swift** Match bundle identifiers, Safari WebKit helpers and child processes descended from the selected app.
- **Rust** Application filters include matching child bundle identifiers. Safari also includes WebKit processes.
- **Check** Pick Helium and a browser with a separate helper process. Check whether helper sound reaches the recording.
- **Evidence** S067 · R075 · Packages/BobnevisKit/Sources/BobnevisCore/Audio/SystemAudioCapture.swift:19–32,52–75,100–128 · rust/desktop/src/Mac.swift:136–148

### B190 · Exclude Bobnevis from system audio

- **Swift** ScreenCaptureKit is configured to exclude the app’s own output.
- **Rust** System audio capture excludes sound from Bobnevis itself.
- **Check** Play local test audio while capturing all apps and check for a loopback.
- **Evidence** S067 · R076 · Packages/BobnevisKit/Sources/BobnevisCore/Audio/SystemAudioCapture.swift:19–32,52–75,100–128 · rust/desktop/src/Mac.swift:150–154

### B191 · Mix microphone and system audio

- **Swift** The combined source passes microphone and system streams into a live mixer. Microphone voice processing is off for that combination.
- **Rust** Combined mode keeps separate mic and system tracks until stop, then mixes once into 16 kHz mono WAV.
- **Check** Use a test impulse and headphones. Check track alignment and whether each signal appears once.
- **Evidence** S066 · R079 · Packages/BobnevisKit/Sources/BobnevisCore/Audio/SystemAudioCapture.swift:19–32,52–75,100–128 · rust/desktop/src/platform.rs:94–164

### B192 · Paragraph breaks inside a transcript

- **Swift** The editor uses transcript text assembled from the recognizer’s segments, then applies the text cleanup settings.
- **Rust** A gap longer than 1.5 seconds inserts a paragraph break. Joined tokens have no extra space.
- **Check** Compare a brief pause and a long silence in the same transcript.
- **Evidence** S104 · R104 · Packages/BobnevisKit/Sources/BobnevisCore/Transcription/TinyASREngine.swift:34–125,139–190 · rust/src/document.rs:9–33

### B193 · Layout cost of very long transcripts

No performance benchmark was run on a live class recording.

- **Swift** Only a short preview is laid out during processing. The completed timeline places growing editors for all sections in one scrolling document.
- **Rust** The macOS editor enables noncontiguous layout. The text change path still compares the old and new full strings and rewrites all timing spans.
- **Check** Open an hour-long sample. Measure first paint, scrolling, typing near the end and memory separately.
- **Evidence** S058, S087, S104 · R107 · rust/desktop/src/Mac.swift:411–416 rust/src/document.rs:32–74

### B194 · Memory during recognition

- **Swift** The Swift TinyASR file API takes the decoded sample array, feeds its sliding decoder and accumulates segments.
- **Rust** Language detection stops at the first voiced chunk. Recognition starts again at zero and consumes roughly five seconds at a time, retaining words as it goes.
- **Check** Compare peak memory at the start and end of an hour-long test clip.
- **Evidence** S087 · R123 · Packages/BobnevisKit/Sources/BobnevisCore/Transcription/TinyASREngine.swift:34–125,139–190 · rust/src/lib.rs:133–186

### B195 · Worker thread budget

- **Swift** Swift’s TinyASR implementation configures four threads for language detection and recognition.
- **Rust** Detection and recognition are configured for three threads. File recognition runs on a worker thread.
- **Check** Measure CPU, temperature and wall time with the same test clip.
- **Evidence** S087 · R124 · Packages/BobnevisKit/Sources/BobnevisCore/Transcription/TinyASREngine.swift:34–125,139–190 · rust/src/lib.rs:65–119


## Tags & groups

### B196 · Position of the tag editor · Prior request

You asked for a tag button to the left of the title.

- **Swift** The original header offers speaker controls without a sheet tag editor.
- **Rust** The tag button beside the title opens an inline search and add field below the title. It takes space above the note.
- **Check** Click beside the title and check how much the editor moves.
- **Evidence** R132 · App/UI/Timeline/ProjectView.swift and App/UI/Sidebar/SidebarView.swift · no project tag control found in these views. · rust/desktop/src/people.rs:255–281

### B197 · Create a nested tag · Prior request

- **Swift** No nested project tag entry in the original UI.
- **Rust** Typing class/math and clicking Add created a selected #class/math chip and changed the tag count to one.
- **Check** Add class/math and inspect the chip, count and parent group.
- **Evidence** R133 · App/UI/Timeline/ProjectView.swift and App/UI/Sidebar/SidebarView.swift · no project tag control found in these views. · rust/src/people.rs:33–52

### B198 · Spacing and order of multiple tags

- **Swift** No sheet-tag chips. Speaker information appears inline as labels.
- **Rust** Typing second and pressing Return left the field open with both tag chips side by side and the count at two.
- **Check** Add a short and long tag. Check spacing, ordering, wrapping and direction in the picker and below the title.
- **Evidence** R134 · App/UI/Timeline/ProjectView.swift and App/UI/Sidebar/SidebarView.swift · no project tag control found in these views. · rust/desktop/src/people.rs:470–503

### B199 · Remove one tag

- **Swift** There is no tag removal action in the original project.
- **Rust** Clicking the second selected chip removed it immediately and changed the count to one.
- **Check** Click a selected tag, then reopen the group and check the count.
- **Evidence** R135 · App/UI/Timeline/ProjectView.swift and App/UI/Sidebar/SidebarView.swift · no project tag control found in these views. · rust/desktop/src/people.rs:126–146

### B200 · View tags as groups · Prior request

- **Swift** The sidebar groups projects by date and has no separate tag index.
- **Rust** The sidebar Tags view lists parent class and nested class/math as separate rows with sheet counts.
- **Check** Assign two child tags to a single sheet and check that its parent counts the sheet only once.
- **Evidence** R136 · App/UI/Timeline/ProjectView.swift and App/UI/Sidebar/SidebarView.swift · no project tag control found in these views. · rust/desktop/src/organize.rs:451–491

### B201 · Include descendants when selecting a parent · Prior request

- **Swift** Search can match text. It has no hierarchy of assigned tags.
- **Rust** Opening class included the child-tagged sheet. The sidebar filtered to the group too.
- **Check** Open a parent tag and verify the child-tagged sheets are included.
- **Evidence** R137 · App/UI/Timeline/ProjectView.swift and App/UI/Sidebar/SidebarView.swift · no project tag control found in these views. · rust/desktop/src/organize.rs:46–56

### B202 · Navigate from a child tag back to the index

- **Swift** No child-tag navigation.
- **Rust** Back to all tags then class/math opened the matching sheet list with a tag heading and count.
- **Check** Open a child, go back, then inspect the parent and selected group.
- **Evidence** R138 · App/UI/Timeline/ProjectView.swift and App/UI/Sidebar/SidebarView.swift · no project tag control found in these views. · rust/desktop/src/organize.rs:389–415

### B203 · Keep filters after opening a sheet

- **Swift** The original app offers search and contacts without a separate persistent tag filter.
- **Rust** Clicking a result reopened the editor with the tag under the title. The sidebar retained the tag filter.
- **Check** Open a tagged result, then return to All Sheets. Observe the sidebar.
- **Evidence** R139 · App/UI/Timeline/ProjectView.swift and App/UI/Sidebar/SidebarView.swift · no project tag control found in these views. · rust/desktop/src/organize.rs:46–56

### B204 · Keyboard access to tags

- **Swift** No project tags command.
- **Rust** Cmd+I opens the sheet's tag editor.
- **Check** Press Command-I while typing. Check what receives focus.
- **Evidence** R140 · App/UI/Timeline/ProjectView.swift and App/UI/Sidebar/SidebarView.swift · no project tag control found in these views. · rust/desktop/src/commands.rs:45–49

### B205 · Tag syntax and duplicates

- **Swift** A hash in a transcript remains ordinary text.
- **Rust** Whitespace and English or Persian commas split tags. Leading hashes are stripped, duplicates removed and names lowercased. Slash creates nested groups.
- **Check** Try repeated tags, uppercase names, nested paths and both kinds of comma.
- **Evidence** R141 · App/UI/Timeline/ProjectView.swift and App/UI/Sidebar/SidebarView.swift · no project tag control found in these views. · rust/src/people.rs:33–52

### B206 · Set tags before the first content

- **Swift** New projects have no draft tag list.
- **Rust** The picker keeps unsaved tag choices in the draft until its first content is saved.
- **Check** Tag a blank sheet and leave without adding text. Repeat with a line of content.
- **Evidence** R142 · App/UI/Timeline/ProjectView.swift and App/UI/Sidebar/SidebarView.swift · no project tag control found in these views. · rust/desktop/src/people.rs:118–145

### B207 · Text editing inside tag and contact pickers

- **Swift** The contact picker uses a native text field. Project tags do not have a separate input.
- **Rust** The custom search input appends characters, accepts paste, supports replace-all, Backspace, Escape and Enter, and stops at 200 characters. It lacks native caret navigation.
- **Check** Type a name, move the caret left, select one word and paste a correction.
- **Evidence** R143 · App/UI/Timeline/ProjectView.swift and App/UI/Sidebar/SidebarView.swift · no project tag control found in these views. · rust/desktop/src/people.rs:183–230

### B208 · Purpose of All Sheets

You asked whether this is redundant when every sheet is already in the sidebar.

- **Swift** Search, contacts and the project list share the sidebar. Clearing search restores the list.
- **Rust** Returns to the sheet pane, clears group filtering, cancels playback and resets navigation state.
- **Check** Filter to a tag, click a result and press All Sheets. Check what becomes visible.
- **Evidence** S038, S039 · R062 · rust/desktop/src/organize.rs:58–90


## Section details

### B209 · How confirmation works

- **Swift** The section menu performs some changes immediately, including removing a section.
- **Rust** Restore, remove, trash and retranscribe relabel the clicked button for confirmation. A second click commits the action.
- **Check** Try Remove, then click away. Verify the first click does no damage.
- **Evidence** S095 · R153 · rust/desktop/src/organize.rs:543–568

### B210 · Pin a recording to exclude it from cleanup · Prior request

- **Swift** All retained recordings are manually managed. There is no per-recording exemption toggle.
- **Rust** Pin or unpin appears only for unarchived, app-owned recordings. Pinning protects audio from automatic cleanup.
- **Check** Pin and unpin a saved recording. Compare an imported file.
- **Evidence** S159 · R159 · rust/desktop/src/organize.rs:512–524

### B211 · Click the playback time bar

- **Swift** Play from the header and seek through the transcript. No separate clickable time rail in the section.
- **Rust** Clicking the bar maps left to right across the recording and starts or resumes playback from that offset. The code only handles clicks.
- **Check** Click at 25%, then try dragging to 75%. Compare right-to-left text and time direction.
- **Evidence** S096, S102 · R163 · rust/desktop/src/timeline.rs:288–326

### B212 · When a section finishes

- **Swift** The playback controller stops at the end of that entry without starting the next.
- **Rust** The player is cleared when its audio runs out. The next play opens the current section again rather than automatically advancing to the next.
- **Check** Play the end of one section and see whether the next starts.
- **Evidence** S097 · R168 · rust/desktop/src/main.rs:701–734

### B213 · After audio has been removed

- **Swift** A section without accessible media keeps the text and loses its playback action.
- **Rust** A visible archived label replaces the player and scrubber. Text remains available.
- **Check** Open a section whose recording was removed separately.
- **Evidence** S109 · R169 · rust/desktop/src/timeline.rs:266–337

### B214 · Proposed export filename

- **Swift** The native save panel proposes the project title and the chosen format’s extension.
- **Rust** The save dialog starts in the home directory with a sanitized title limited to 64 characters followed by .md.
- **Check** Export a long title with characters unsuitable for a file path.
- **Evidence** S136 · R174 · App/Core/TranscriptExport.swift:109–115 · rust/desktop/src/organize.rs:598–645

### B215 · Overwrite an existing export

- **Swift** The native Save panel handles replacement. The app attempts an atomic write and suppresses write errors.
- **Rust** The export checks for lowercase .md and refuses to overwrite an existing file. Success or errors appear as status text.
- **Check** Choose a pre-existing disposable .md file and check the confirmation and error.
- **Evidence** S136 · R175 · App/Core/TranscriptExport.swift:109–115 · rust/desktop/src/organize.rs:598–645

### B216 · Add people to a text-only sheet

- **Swift** The primary assignment route is a speaker label in an existing transcript.
- **Rust** If the sheet has no media or previous names, the People button opens a manual assignment field.
- **Check** Create a plain note, then add a person before attaching any recording.
- **Evidence** S112 · R176 · rust/desktop/src/people.rs:354–376

### B217 · Add a person without a timed speaker

- **Swift** Contact assignment is tied to a speaker in a talk.
- **Rust** Add People creates an additional manual slot. It does not split a timed speaker's words.
- **Check** Compare a manually added person with one detected from audio.
- **Evidence** S114 · R179 · rust/desktop/src/people.rs:342–354

### B218 · Contact name validation

- **Swift** Blank renames are discarded. No equivalent 96-character rule was identified in the profile UI.
- **Rust** Contact names are limited to 96 characters and cannot contain brackets, newlines or vertical bars.
- **Check** Try a blank name, bracketed text and a very long name.
- **Evidence** S124 · R192 · rust/src/people.rs:51–66


## Other visual & workflow choices

### B219 · Telegram messages and attachments · Prior request

You specifically excluded the Telegram attachment workflow.

- **Swift** The pinned Telegram feed groups received messages by chat and provides its own sidebar and message views.
- **Rust** No chat sidebar, bot avatar, Telegram feed, received voice-note processing or attachment view.
- **Check** Inspect the sidebar, incoming audio sources and attachment actions.
- **Evidence** S169 · App/UI/Telegram/TelegramFeedView.swift:89–190,268–450 · rust/desktop/src/view.rs:514–650 rust/desktop/src/organize.rs:96–151

### B220 · Bidirectional text in code editors

- **Swift** Swift strips bidirectional controls for recognized terminal and code-editor apps when typing.
- **Rust** The final string goes to the same Accessibility insertion method regardless of editor identity.
- **Check** Compare mixed Persian and English in a prose field and a code editor. Inspect invisible directional controls.
- **Evidence** S012 · R018 · Packages/BobnevisKit/Sources/BobnevisDictation/LiveTyper.swift:93–107,164–176 · rust/desktop/src/Mac.swift:89–93 rust/desktop/src/voice.rs:196–227

### B221 · Follow playback while reading

- **Swift** The transcript updates the spoken highlight inline. The sheet also scrolls down as new sections and live confirmed text arrive.
- **Rust** The Mac editor scrolls the spoken range into view. Speaker mode follows timed pages with up to 66 words each.
- **Check** Scroll away while playing and see whether playback takes you back.
- **Evidence** S059, S099 · R166 · rust/desktop/src/Mac.swift:459–479 rust/desktop/src/main.rs:701–735 rust/desktop/src/view.rs:310–407

### B222 · Sheet width and paper shape

- **Swift** A centered paper panel limits line length and gives sections broad margins with a small dot and dividing lines between them.
- **Rust** A single active editor fills the available region beside a fixed sidebar. A separate transport and compact rows surround it.
- **Check** Resize a wide window and compare line length and reading comfort.
- **Evidence** S058 · R149 · App/UI/Timeline/ProjectView.swift:15–68 · rust/desktop/src/view.rs:245–410

### B223 · Visual guidance on an empty page

- **Swift** A penguin and an add-file call to action appear in the empty project.
- **Rust** A date hint and a text prompt appear directly in the native title and body editors.
- **Check** Open a blank sheet and look for the first useful action.
- **Evidence** S057 · R127 · rust/desktop/src/Mac.swift:307–317

### B224 · Render speaker labels on long transcripts

This is distinct from the question of where the speaker picker opens.

- **Swift** Swift caches label attachments and timeline mappings inside the editable document. Speaker labels and text share the same scrolling surface.
- **Rust** The Mac text editor gives way to pages of original timed words while speaker assignments are shown. Clickable labels and word buttons are separate from editable text.
- **Check** Edit a phrase, enable speakers and compare the visible wording and ability to type.
- **Evidence** S112 · R178 · App/UI/Timeline/EntryCard.swift:175–220 · rust/desktop/src/view.rs:299–405

## Swift evidence log

| Ref | Basis | Action | Behavior | Evidence |
|---|---|---|---|---|
| S001 | Source | Default dictation shortcut | The registered and reset shortcut is Option-F5. A one-time migration also changes old defaults to Option-F5. However, completing or skipping the initial tour without choosing a shortcut sets Option-Space. | App/Core/DictationController.swift:9-16,74-84, App/UI/Onboarding/IntroTour.swift:166-191,911-941, UI only: build/parity/swift-evidence/dictation.jpg |
| S002 | Source | Quick tap | The first key-down starts listening. Release within 0.6 seconds and listening continues hands-free. A second press stops it. | App/Core/DictationController.swift:125-141, UI only: build/parity/swift-evidence/dictation.jpg |
| S003 | Source | Hold to talk | Holding the same shortcut longer than 0.6 seconds stops dictation on release. This is enabled alongside quick-tap by default. | App/Core/DictationController.swift:134-140, App/Core/Preferences.swift:77, UI only: build/parity/swift-evidence/dictation.jpg |
| S004 | Source | Disable hold to talk | Turning off hold leaves tap-to-toggle active. Key release no longer stops dictation for the standard shortcut. | App/Core/DictationController.swift:134-140, UI only: build/parity/swift-evidence/hold-off.jpg |
| S005 | Source | Single modifier trigger | Supports a separately assigned lone modifier with Accessibility approval. Tap toggles. A 0.3-second hold starts listening and releasing stops. Using it in a chord suppresses the tap or cancels an active hold. | Packages/BobnevisKit/Sources/BobnevisDictation/ModifierHotkey.swift:8-17,45,116-150 |
| S006 | Source | Change dictation shortcut | A keyboard recorder displays the keys as you press them, accepts shortcut combinations or a lone supported modifier, and can restore the default. | App/UI/Settings/ShortcutRecorderOverlay.swift:108-163,190-239 |
| S007 | Source | Pause shortcuts during remapping | Suspends both global shortcuts and the modifier listener while recording a new shortcut, then resumes them. | App/Core/DictationController.swift:112-121, App/UI/Settings/ShortcutRecorderOverlay.swift:171-184 |
| S008 | Source | Start from menu | The Dictation menu and menu-bar icon both provide a start/stop toggle independent of how long you press. | App/BobnevisApp.swift:169-171, App/UI/MenuBar.swift:55-60 |
| S009 | Source | Recording conflict | Starting dictation during recording shows a specific failure in the floating indicator. | App/Core/DictationController.swift:149-154 |
| S010 | Source | Permission flow | Requests microphone access first. An unavailable microphone raises an error. Missing Accessibility access prompts for trust and still permits transcription. | App/Core/DictationController.swift:163-175 |
| S011 | Source | When focus is captured | Records the app name at start. After engine preparation, captures the frontmost app and focused Accessibility element for typing. | App/Core/DictationController.swift:155-174, Packages/BobnevisKit/Sources/BobnevisDictation/LiveTyper.swift:61-79 |
| S012 | Source | Type into the clicked text field | Posts Unicode key events at keyboard focus as speech arrives. It does not depend on the target app supporting a writable Accessibility text attribute. | Packages/BobnevisKit/Sources/BobnevisDictation/LiveTyper.swift:93-114,140-161 |
| S013 | Source | Immediate typing | Enabled by default. Types confirmed speech plus tentative words except the last unstable word. The last word still appears in the HUD. | App/Core/DictationController.swift:244-260, App/Core/Preferences.swift:76, UI only: build/parity/swift-evidence/dictation.jpg |
| S014 | Source | Confirmed phrases only | Turning off immediate typing waits for confirmed phrases, which can still arrive before stopping. | App/Core/DictationController.swift:244-260, UI only: build/parity/swift-evidence/immediate-off.jpg |
| S015 | Source | Revise live text | Applies edits using backspaces and typed text. Limits live erasure to 24 characters. Larger rewrites are deferred until finalization. | Packages/BobnevisKit/Sources/BobnevisDictation/LiveTyper.swift:37-38,82-105 |
| S016 | Source | Switch focus during dictation | Before every update the target app must still be frontmost and exposed field identities must match. A detected change abandons typing. If the element cannot be read, the app ID check still applies. | Packages/BobnevisKit/Sources/BobnevisDictation/LiveTyper.swift:93-115 |
| S017 | Source | Secure text fields | Refuses to type in a detected password field. The general clipboard fallback still applies when speech is recognized. | Packages/BobnevisKit/Sources/BobnevisDictation/LiveTyper.swift:64-79, App/Core/DictationController.swift:206-226 |
| S018 | Source | Clipboard fallback | If live typing is unavailable by stop time, copies the final text with bidirectional control characters stripped and explains why in the HUD. | App/Core/DictationController.swift:206-229 |
| S019 | Source | Cancel dictation | Escape is registered during dictation. It cancels the session and skips history. Live text already typed into another field is not rolled back. | App/Core/DictationController.swift:63-69,233-240 |
| S020 | Source | Paste last dictation | Control-Command-V copies the last successful dictation to the clipboard and sends Command-V to the current app. Only available when idle. Shortcut can be changed. | App/Core/DictationController.swift:15-16,228,299-309, App/UI/Settings/SettingsView.swift:229-232 |
| S021 | Observed | Automatic silence stop | The initial timeout is Never. The menu offers Never, 2, 3 or 5 seconds. Selecting 3 seconds updated the displayed timeout. | build/parity/swift-evidence/silence-options.jpg, App/Core/Preferences.swift:73,96-99, App/UI/Settings/SettingsView.swift:220-225 |
| S022 | Source | Maximum dictation duration | Automatically stops at five minutes. | App/Core/DictationController.swift:174-185 |
| S023 | Source | Start and stop sounds | Tink on start and Pop on stop. Enabled by default with a settings switch. | App/Core/DictationController.swift:317-325, App/Core/Preferences.swift:82, UI only: build/parity/swift-evidence/sounds-off.jpg |
| S024 | Source | No speech at stop | Shows a missed-speech message, skips history and preserves the previous last dictation. | App/Core/DictationController.swift:206-230,266-275 |
| S025 | Observed | History default | Saving history in the Dictations project is enabled by default. The switch can be turned off. This check covered the setting only. | build/parity/swift-evidence/dictation.jpg, App/Core/Preferences.swift:81, App/Core/DictationController.swift:266-275 |
| S026 | Source | History organization | Uses a dedicated built-in Dictations project. Each entry includes the target app name, start time, transcript, cleaned text and model ID. | App/Core/AppModel.swift:145-154, App/Core/DictationController.swift:266-275 |
| S027 | Source | Dictation audio retention | Does not keep microphone audio from dictation. | App/UI/Settings/SettingsView.swift:308-314 |
| S028 | Source | HUD placement | Appears just below the text caret when exposed, otherwise near the bottom center. Clamps position inside the visible screen. | App/UI/HUD/DictationHUD.swift:42-57 |
| S029 | Source | HUD focus and mouse behavior | The floating panel does not take focus, ignores clicks and follows fullscreen spaces. Control stays with the shortcut and menus. | App/UI/HUD/DictationHUD.swift:14-25 |
| S030 | Source | HUD feedback | Shows preparation, audio level, elapsed time, listening, finishing, success and failure states. | App/UI/HUD/DictationHUD.swift:103-126 |
| S031 | Source | HUD transcript preview | Displays the latest two lines with confirmed and tentative words in different colors. Persian switches the preview to right-to-left. | App/UI/HUD/DictationHUD.swift:129-137 |
| S032 | Source | HUD dismissal | Ordinary success clears after 0.9 seconds. Other messages clear after 2.6 seconds unless a new session starts. | App/Core/DictationController.swift:277-286 |
| S033 | Source | First launch | Shows an introductory tour until onboarding is complete. It can be opened again in a separate window. | App/UI/RootView.swift:5-24, App/BobnevisApp.swift:27-36 |
| S034 | Source | Home with no selection | Shows a penguin, welcome message, New Project action and current dictation shortcut tips. | App/UI/RootView.swift:98-172 |
| S035 | Source | Window chrome | Uses a unified native title bar with the window title hidden and standard Mac window controls. Window opens at 1100 × 760 with a 760 × 520 minimum. | App/BobnevisApp.swift:15-25 |
| S036 | Observed | Sidebar visibility | The sidebar toolbar button hides the sidebar. It changes to Show Sidebar and restores the list when clicked again. | build/parity/swift-evidence/collapsed.jpg, App/UI/RootView.swift:28-50 |
| S037 | Observed | Search scope | Searching for lowercase pdf found a project with uppercase PDF in the second transcript, outside its title and sidebar preview. The clear button restored the full list. | build/parity/swift-evidence/search-text.jpg, App/UI/Sidebar/SidebarView.swift:106-113,162-185 |
| S038 | Observed | Search state | Search hid People. Clicking the clear button brought people and projects back. | build/parity/swift-evidence/clear-search.jpg, App/UI/Sidebar/SidebarView.swift:34-47 |
| S039 | Source | Sidebar order | Search comes first, then pinned Dictations and Telegram feeds when present, then New Project, people and recent projects. | App/UI/Sidebar/SidebarView.swift:17-52 |
| S040 | Source | Grouping by recency | Sorts by last edit and groups projects into Today, Yesterday, Previous 7 Days and Older. Hides empty groups. | App/UI/Sidebar/SidebarView.swift:11,117-133 |
| S041 | Source | Sidebar row content | Shows title plus a one-line transcript preview when available. Hover changes the background and the selection pill moves between rows. | App/UI/Sidebar/SidebarView.swift:205-249 |
| S042 | Source | Close the final window | Keeps running in the menu bar for dictation. Hides the Dock icon after the last normal window closes. | App/BobnevisApp.swift:95-97,128-145 |
| S043 | Source | Command-Q behavior | Hides normal app windows and the Dock icon. System logout and shutdown allow a real quit. | App/BobnevisApp.swift:102-125,172-176 |
| S044 | Source | Menu bar status | Penguin silhouette when idle, waveform during dictation. The menu displays the shortcut and start/stop action. | App/UI/MenuBar.swift:5-15,55-60 |
| S045 | Source | Reopen from menu bar | Open Bobnevis restores the Dock icon and main window. The menu can also open Settings directly. | App/UI/MenuBar.swift:62-68 |
| S046 | Source | Quit completely | An explicit Quit Bobnevis command in the menu-bar menu permits termination. | App/UI/MenuBar.swift:69-74, App/BobnevisApp.swift:99-108 |
| S047 | Source | Startup recovery | On normal launch resumes interrupted recordings, reconciles missing files and schedules automatic speaker detection. | App/BobnevisApp.swift:68-85 |
| S048 | Observed | New sheet shortcut | Command-N immediately created and selected a project without a dialog. In the demo the search field had focus afterward. | build/parity/swift-evidence/new-sheet.jpg, App/BobnevisApp.swift:165-168, App/Core/AppModel.swift:125-132 |
| S049 | Observed | Empty draft persistence | A new empty project stayed in the sidebar when I switched to a populated project. Persistence across a restart was not tested. | build/parity/swift-evidence/sections.jpg, App/Core/AppModel.swift:125-132 |
| S050 | Observed | Default title | Writes New Project plus month, day and time immediately as a real title. | build/parity/swift-evidence/new-sheet.jpg, App/Core/AppModel.swift:245-249 |
| S051 | Observed | Edit title inline | Editing the inline project title and pressing Return updated both the window title and its sidebar row. | build/parity/swift-evidence/retitled.jpg, App/UI/Timeline/ProjectView.swift:122-132 |
| S052 | Source | Rename from sidebar | The regular project context menu opens a prefilled Rename dialog with confirm and cancel actions. | App/UI/Sidebar/SidebarView.swift:56-65,136-145 |
| S053 | Source | Automatic titles | Where Apple Foundation Models are available, generates a title at each new 50-word threshold while automatic naming remains on. Keeps the current title on failure. | App/Core/AutoTitler.swift:41-74 |
| S054 | Source | Regenerate title | Right-click the title or sidebar project to generate a new title and resume automatic updates. Only offered on supported Macs. | App/UI/Timeline/ProjectView.swift:138-142, App/UI/Sidebar/SidebarView.swift:141-143, App/Core/AutoTitler.swift:24-38 |
| S055 | Source | Delete a whole sheet | Regular project context menu deletes it with cascading entries and clears active selection. No confirmation dialog is wired here. | App/UI/Sidebar/SidebarView.swift:136-145, App/Core/AppModel.swift:233-237, Packages/BobnevisKit/Sources/BobnevisStorage/Models.swift:28 |
| S056 | Observed | Title summary | Shows the creation date when empty, then the total transcript count and combined audio duration. | build/parity/swift-evidence/new-sheet.jpg, App/UI/Timeline/ProjectView.swift:152-159 |
| S057 | Observed | Empty sheet actions | An empty project displays drop guidance and a Choose files button. It does not expose a blank freeform body editor. | build/parity/swift-evidence/new-sheet.jpg, App/UI/Timeline/ProjectView.swift:24-31,163-176 |
| S058 | Observed | Multiple sections | A project with three sample transcripts showed all three as separate expanded editable sections with slim dividers in one scrolling document. | build/parity/swift-evidence/sections.jpg, App/UI/Timeline/ProjectView.swift:17-53 |
| S059 | Source | Auto-scroll when content arrives | Scrolls to the bottom when section count changes or more live words are confirmed. | App/UI/Timeline/ProjectView.swift:54-59 |
| S060 | Observed | Bottom composer | The bottom pill contained Add file, split Record, a divider and spoken language. No dictation button appeared in the pill. | build/parity/swift-evidence/sections.jpg, App/UI/Timeline/ComposerBar.swift:42-56, App/UI/MenuBar.swift:55-74 |
| S061 | Source | Drop files | A highlighted drop target accepts multiple files and submits them to the currently selected project. | App/UI/Timeline/ProjectView.swift:70-79 |
| S062 | Source | Choose files | The picker allows multiple audio and movie files. Listed types include Ogg, Opus, MKV, WebM, AVI and FLAC. | App/UI/Timeline/ProjectView.swift:75-89 |
| S063 | Observed | Share location | The project export menu is in the top toolbar. | build/parity/swift-evidence/output-menu.jpg, App/UI/Timeline/ProjectView.swift:80-83 |
| S064 | Source | Record vs source picker | Click Record to start or stop. Only the adjacent chevron opens the source menu. | App/UI/Timeline/ComposerBar.swift:118-140 |
| S065 | Source | Default capture source | Microphone is the initial source. The chosen source persists between sheets. | App/UI/Timeline/ComposerBar.swift:13-17, App/Core/LiveRecorder.swift:59-65 |
| S066 | Observed | Choose recording inputs | The source list offered Microphone, System audio and Mic + system. Selecting system and combined changed the Record icon. No capture was started. | build/parity/swift-evidence/source-menu.jpg, App/UI/Timeline/ComposerBar.swift:213-221 |
| S067 | Observed | Select a single app | The Audio from app submenu offered All apps and individual running apps. Choosing Helium displayed its name on Record. | build/parity/swift-evidence/helium.jpg, App/UI/Timeline/ComposerBar.swift:205-235 |
| S068 | Source | Refresh recording targets | Refresh the alphabetized app list when the bar appears, an app launches or an app quits. Ignore self and duplicate bundles. | App/UI/Timeline/ComposerBar.swift:60-62,195-204 |
| S069 | Observed | Remember recording target | The selected Helium name was still shown next to Record after opening a different project and creating a new one. | build/parity/swift-evidence/new-sheet.jpg, App/UI/Timeline/ComposerBar.swift:16-17,178-185 |
| S070 | Source | Missing target app | Keep a closed target disabled in the list. Block recording with guidance until the user picks another target or reopens that app. | App/UI/Timeline/ComposerBar.swift:225-227, App/Core/LiveRecorder.swift:82-93 |
| S071 | Source | System capture permission | Request access only for sources including system sound. If denied, open the relevant macOS privacy pane and prompt to reopen Bobnevis. | App/Core/LiveRecorder.swift:69-80 |
| S072 | Source | Microphone permission | Request access for microphone and combined modes. If denied, explain the macOS microphone setting and return to idle. | App/Core/LiveRecorder.swift:64-69 |
| S073 | Source | Start while dictating | Ignore a recording start while dictation is active. Only one recording can run. | App/Core/LiveRecorder.swift:59-62 |
| S074 | Source | Transcribe while recording | An off-by-default menu toggle explains the power cost of live text and recommends transcription after stopping for long recordings. | App/UI/Timeline/ComposerBar.swift:15,237-239 |
| S075 | Observed | Transcription language | The bottom menu offered Auto, Persian and English. Persian was initially selected and choosing Auto updated the bar. | build/parity/swift-evidence/languages.jpg, App/UI/Timeline/ComposerBar.swift:13,259-285, Packages/BobnevisKit/Sources/BobnevisCore/Transcription/TranscriptionTypes.swift:3-19 |
| S076 | Source | Controls while recording | Disable Add file and Language in the recording sheet. Hide the source chevron and disable Record on other sheets. | App/UI/Timeline/ComposerBar.swift:109-110,130-139,253,283-284 |
| S077 | Source | Recording feedback | A pulsing Stop button shows elapsed time. Starting and finishing use an inline spinner. Errors take precedence over the queue count above the bar. | App/UI/Timeline/ComposerBar.swift:33-41,148-178 |
| S078 | Source | Deferred transcription | Stream samples to disk during normal recording. Stop closes and compresses the audio, adds a dated section and queues transcription. | App/Core/LiveRecorder.swift:139-193 |
| S079 | Source | Recover unfinished recordings | On relaunch, use the stored filename, start time and sheet identifier to rescue interrupted disk captures and queue them. | App/Core/LiveRecorder.swift:194-208 |
| S080 | Source | Live recording duration | In live transcript mode, silence has no timeout. The session stops automatically after three hours. | App/Core/LiveRecorder.swift:103-110,125 |
| S081 | Source | Live recording with no text | Save a live-transcribed section and its audio only when the transcript text is nonempty. An empty result skips both. | App/Core/LiveRecorder.swift:211-239 |
| S082 | Source | File intake | Filter by supported extension, create an independent queued section per accepted file, save a bookmark and derive the section type from the file. | App/Core/TranscriptionQueue.swift:32-47 |
| S083 | Source | Queue order | Process files serially, taking one waiting entry at a time in submission order. | App/Core/TranscriptionQueue.swift:100-109 |
| S084 | Source | Queue recovery | On relaunch, retry queued or interrupted recorded sections with existing audio. The recovery loop excludes imported files. | App/Core/TranscriptionQueue.swift:56-64 |
| S085 | Source | Transcription phases | Show a spinner and a waiting, reading or transcribing label per section. Show a percentage only during transcription. | App/UI/Timeline/EntryCard.swift:141-155,245-253 |
| S086 | Source | Animated progress lines | Draw five text-like lines before partial results, then two below the preview. Animate the fill in reading order with a moving glow on the current line. | App/UI/Timeline/EntryCard.swift:155-165, App/Design/Motion.swift:210-264 |
| S087 | Source | Long transcription preview | Keep the latest 800 characters for progress, display up to 500 from a word boundary with an ellipsis and muted color. Present the full editable result at completion. | App/Core/TranscriptionQueue.swift:124-136, App/UI/Timeline/EntryCard.swift:155-165,296-326 |
| S088 | Source | Live recording preview | Show a blinking dot, input meter and elapsed time. Limit displayed confirmed words to 600 trailing characters, with tentative words in a lighter shade. | App/UI/Timeline/EntryCard.swift:330-361 |
| S089 | Source | Deferred recording preview | Explain that transcription starts after Stop and replace the explanation with a saving message during finalization. | App/UI/Timeline/EntryCard.swift:347-356 |
| S090 | Source | Retry a section | The section menu can transcribe a finished or failed file, video or retained recording again using the current model if audio resolves. | App/UI/Timeline/EntryCard.swift:101-103, App/Core/TranscriptionQueue.swift:67-89 |
| S091 | Source | Missing original | Resolve imported audio by bookmark. Hide retry when audio cannot resolve and report a missing original if bookmark resolution later fails. | App/Core/TranscriptionQueue.swift:73-89, App/Core/PlaybackController.swift:29-36 |
| S092 | Source | Empty transcript | TinyASR suggests retrying with Whisper. Other empty results identify recording versus file. Failed tasks show a warning and the localized error. | App/Core/TranscriptionQueue.swift:135-146, App/UI/Timeline/EntryCard.swift:167-175 |
| S093 | Observed | Section identity | Each section header shows a source icon and name, date and time, duration if known, and an Edited chip for revised text. | build/parity/swift-evidence/edited-section.jpg, App/UI/Timeline/EntryCard.swift:32-61,230-245 |
| S094 | Source | Section action visibility | Actions remain visible at reduced opacity until hover or copy confirmation. | App/UI/Timeline/EntryCard.swift:68-71 |
| S095 | Source | Delete one section | Remove the section and any managed audio directly from the ellipsis menu, stopping its playback first. | App/UI/Timeline/EntryCard.swift:119-123 |
| S096 | Source | Play eligibility | Show a compact Play button in each section header when both timed segments and accessible audio exist. | App/UI/Timeline/EntryCard.swift:62-67, App/Core/PlaybackController.swift:23-36 |
| S097 | Source | Switch active audio | Play starts a new section at zero and stops the previous player. Clicking the same button toggles pause and resume. | App/Core/PlaybackController.swift:40-51 |
| S098 | Source | Playback compatibility | Play supported formats directly. For incompatible media, decode a temporary WAV. An unreadable source quietly skips playback. | App/Core/PlaybackController.swift:48-62,85-103 |
| S099 | Source | Playback tracking | Update playback position at 30 Hz. Highlight the current timed segment and separately style the portion already spoken. | App/Core/PlaybackController.swift:61-73, App/UI/Document/DocumentTextView.swift:206-225 |
| S100 | Source | Word highlight | Use actual word starts to extend the highlight through the current word and hold through pauses. Matching depends on the text still mapping to timed words. | App/Core/PlaybackController.swift:124-177 |
| S101 | Source | Fallback highlighting | When word-to-text matching fails, estimate progress proportionally across the timed segment. | App/Core/PlaybackController.swift:124-138,164-177 |
| S102 | Source | Click text to seek | A single click in the active section jumps to the word start or the segment start when no word maps. Seeking while paused resumes playback. | App/UI/Timeline/EntryCard.swift:220-226, App/Core/PlaybackController.swift:76-82,179-184 |
| S103 | Source | Select text while playing | Dragging a selection avoids the playback jump. Clicks in inactive sections only edit the document. | App/UI/Document/DocumentTextView.swift:355-365, App/UI/Timeline/EntryCard.swift:220-226 |
| S104 | Source | Inline editing | Edit the transcript in place using a growing native plain-text field with undo enabled and automatic quotes, dashes and text replacements disabled. | App/UI/Document/DocumentTextView.swift:64-81, App/UI/Timeline/EntryCard.swift:183-195 |
| S105 | Source | Commit text edits | Update the visible draft while typing. Commit after 600 ms of inactivity or immediately when editing ends. | App/UI/Document/DocumentTextView.swift:315-339, UI only: build/parity/swift-evidence/edited-section.jpg |
| S106 | Source | Protect speaker badges | Reject edits that cross an inline speaker label and beep. Exclude label attachments from plain-text selections copied by the editor. | App/UI/Document/DocumentTextView.swift:300-312,405-414 |
| S107 | Observed | Restore original | Restore original initially restored the transcript. With the editor still focused, moving to Search brought the discarded edit back. A second restore with focus elsewhere stuck. | build/parity/swift-evidence/after-blur.jpg, App/UI/Timeline/EntryCard.swift:87-91 |
| S108 | Source | Reveal audio | Show recording or original file in Finder when the section has resolvable media. | App/UI/Timeline/EntryCard.swift:104-109 |
| S109 | Source | Keep text only | Delete managed recording audio independently, stop active playback and preserve the section text. The command is absent for borrowed files. | App/UI/Timeline/EntryCard.swift:109-116 |
| S110 | Observed | Speaker visibility | The Speakers pill removed the inline labels and retained its two-speaker count. | build/parity/swift-evidence/speaker-toggle.jpg, App/UI/Timeline/ProjectView.swift:203-241 |
| S111 | Source | Background speaker detection | Queue eligible sections for speaker analysis, process one at a time and defer for other work. Show a detecting label while waiting with speakers visible. | App/Core/SpeakerService.swift:24-84, App/UI/Timeline/EntryCard.swift:176-182 |
| S112 | Source | Labels during playback | Speaker labels appear inline inside the same editable transcript, keeping playback highlighting and click-to-seek available. | App/UI/Timeline/EntryCard.swift:176-195 |
| S113 | Source | Default speaker names | Resolve a confirmed contact first, then a recording-only alias, then Speaker N. An unassigned speaker has an Unknown label. | App/Core/PeopleService.swift:49-57 |
| S114 | Source | Pick a contact | Click an inline label to open a searchable contact picker. Return on an exact case-insensitive name links that contact. | App/UI/Timeline/EntryCard.swift:381-427 |
| S115 | Source | Create from a speaker | Create a permanent contact from a typed name and immediately link the current speaker. | App/UI/Timeline/EntryCard.swift:429-433,463-468 |
| S116 | Source | Recording-only name | Assign a name only within the current talk through the speaker picker without adding a contact. | App/UI/Timeline/EntryCard.swift:433-442 |
| S117 | Source | Link a voice | Linking removes the same contact from any other speaker in that section, clears a local alias, learns an available voice embedding and refreshes suggestions. | App/Core/PeopleService.swift:69-84 |
| S118 | Source | Voice suggestions | Only suggest an unlinked contact for a sufficiently close, clearly preferred voice match. Suggest a given person once per section. | App/Core/PeopleService.swift:125-150 |
| S119 | Source | Accept a suggestion | Use the inline accept action to confirm a suggested contact and add the voice sample to their profile. | App/UI/Timeline/EntryCard.swift:198-204, App/Core/PeopleService.swift:69-84 |
| S120 | Source | Reject a suggestion | Rejecting stores the rejected identity for this speaker, removes the link and attempts another match. | App/UI/Timeline/EntryCard.swift:201-205, App/Core/PeopleService.swift:93-101 |
| S121 | Source | Open from speaker | Open a linked profile directly from the speaker picker. | App/UI/Timeline/EntryCard.swift:444-449 |
| S122 | Source | Correct a linked speaker | The Not this person action lets the user correct a previously confirmed assignment from the picker. | App/UI/Timeline/EntryCard.swift:450-457 |
| S123 | Source | People in sidebar | Show up to five alphabetically sorted contacts with colored initial avatars and voice status. Expand or collapse the full list. | App/UI/People/PeopleViews.swift:6-85, App/Core/PeopleService.swift:31-34, UI only: build/parity/swift-evidence/profile.jpg |
| S124 | Observed | Rename a person | Choosing Rename from the profile menu displayed an editable name popover with the current name selected and a Save button. Escape closed it. | build/parity/swift-evidence/rename-person.jpg, App/UI/People/PeopleViews.swift:135-149,169-173, App/Core/PeopleService.swift:103-108 |
| S125 | Observed | Contact export tag | The profile showed a permanent export tag. Its tooltip stated that it never changes. | build/parity/swift-evidence/profile.jpg, App/UI/People/PeopleViews.swift:150-155 |
| S126 | Observed | Voice profile status | The profile showed a learned voice, talk count and time last heard. | build/parity/swift-evidence/profile.jpg, App/UI/People/PeopleViews.swift:156-164 |
| S127 | Observed | Contact statistics | The profile summarizes speaking time and share, words, pace, talks and projects. | build/parity/swift-evidence/profile.jpg, App/UI/People/PeopleViews.swift:196-206 |
| S128 | Observed | Frequent co-speakers | Show common conversation partners with clickable links to their profiles. | build/parity/swift-evidence/co-speaker.jpg, App/UI/People/PeopleViews.swift:208-224 |
| S129 | Observed | Frequent vocabulary | Show the person's frequent words and counts inside the profile. | build/parity/swift-evidence/profile.jpg, App/UI/People/PeopleViews.swift:225-242 |
| S130 | Observed | Open a person's talk | Click a profile talk to return to the associated project. | build/parity/swift-evidence/talk.jpg, App/UI/People/PeopleViews.swift:243-257 |
| S131 | Source | Delete from a profile | Ask for confirmation. Remove the contact and links while retaining recording entries. | App/UI/People/PeopleViews.swift:120-128,171-172, App/Core/PeopleService.swift:110-121 |
| S132 | Source | Delete from sidebar | The sidebar context menu deletes a contact directly, bypassing the profile's confirmation dialog. | App/UI/People/PeopleViews.swift:84-87 |
| S133 | Source | Copy section text | The section copy icon copies the nonempty edited text and switches to a checkmark for 1.4 seconds. | App/UI/Timeline/EntryCard.swift:77-82,255-268 |
| S134 | Source | Copy timestamped text | Copy a section with timestamps when segments exist, optionally including speaker names when available. | App/UI/Timeline/EntryCard.swift:91-95, App/Core/TranscriptExport.swift:28-64, UI only: build/parity/swift-evidence/section-actions.jpg |
| S135 | Source | Copy whole sheet | The toolbar export menu copies all text or copies all with timestamps and speakers. | App/Core/TranscriptExport.swift:118-142, UI only: build/parity/swift-evidence/output-menu.jpg |
| S136 | Source | Markdown layout | The sheet title becomes a first-level heading. Nonempty sections get second-level headings with their transcript text in order. | App/Core/TranscriptExport.swift:65-73,92-101 |
| S137 | Observed | Other document formats | The export menu offered Markdown, plain TXT, TXT with timestamps and speakers, and SRT. No file was written. | build/parity/swift-evidence/output-menu.jpg, App/Core/TranscriptExport.swift:7-26,118-126 |
| S138 | Source | Whole-sheet subtitles | SRT joins section timings end to end. Sections without timestamps get one cue covering at least a second. | App/Core/TranscriptExport.swift:74-89 |
| S139 | Source | Save section subtitles | Timed media sections offer subtitle export from the section menu. File and video sections also get a captions shortcut. | App/UI/Timeline/EntryCard.swift:82-100 |
| S140 | Source | Video subtitle placement | For videos, offer saving subtitles beside the source. A preference also supports automatic saving after successful transcription. | App/UI/Timeline/EntryCard.swift:97-99, App/Core/TranscriptionQueue.swift:138-143 |
| S141 | Observed | Settings navigation | The dedicated Settings window has General, Models, Dictation, Integrations, AI tools, Storage and About tabs. | build/parity/swift-evidence/general.jpg, App/UI/Settings/SettingsView.swift:20-43 |
| S142 | Source | App language | The default is Persian with Iranian number and date formatting. English is selectable. A restart applies language changes. | App/Core/Preferences.swift:39-55, App/UI/Settings/SettingsView.swift:63-68 |
| S143 | Observed | Layout direction | In the Persian macOS demo the sidebar appeared on the right, with the project document to its left. This also matched the RTL order inside the bottom control pill. | build/parity/swift-evidence/expanded.jpg, App/Core/Preferences.swift:42-56, App/UI/Timeline/EntryCard.swift:308-320 |
| S144 | Observed | Appearance | System was initially selected. Clicking Light and then Dark changed the active appearance selection immediately. | build/parity/swift-evidence/dark.jpg, App/Core/Preferences.swift:57-64, App/UI/Settings/SettingsView.swift:69-75 |
| S145 | Observed | Shared speech language | The Auto choice made in the sheet was also selected in General settings. | build/parity/swift-evidence/general.jpg, App/UI/Settings/SettingsView.swift:50-53,76-78, App/UI/Timeline/ComposerBar.swift:13,259-265 |
| S146 | Observed | Persian half-spaces | Offer a separate half-space cleanup switch, on by default. | build/parity/swift-evidence/halfspace.jpg, App/Core/Preferences.swift:74-75, App/UI/Settings/SettingsView.swift:79-81 |
| S147 | Observed | Persian digits | Offer a separate Persian-digit conversion switch, on by default. | build/parity/swift-evidence/digits.jpg, App/Core/Preferences.swift:74-76, App/UI/Settings/SettingsView.swift:79-82 |
| S148 | Source | Persian character cleanup | Always convert Arabic yeh and kaf to the Persian variants, regardless of optional cleanup switches. | App/UI/Settings/SettingsView.swift:79-84 |
| S149 | Observed | Transcript typeface | Offer Vazirmatn by default plus IBM Plex Sans Arabic, Estedad and Shabnam. | build/parity/swift-evidence/typeface.jpg, App/Design/Theme.swift:96-106, App/Core/Preferences.swift:82-85, App/UI/Settings/SettingsView.swift:85-88 |
| S150 | Observed | Transcript weight | Offer Thin, Extra Light, Light and Regular. Default to Light. | build/parity/swift-evidence/weight.jpg, App/Core/Preferences.swift:82-85, App/UI/Settings/SettingsView.swift:89-91 |
| S151 | Observed | Transcript size | The size slider started at 17 and accepted 22. General settings included a mixed Persian and English text preview. | build/parity/swift-evidence/size.jpg, App/Core/Preferences.swift:82-85, App/UI/Settings/SettingsView.swift:92-95 |
| S152 | Source | Open at login | Register or unregister Bobnevis with the macOS login service using a toggle. | App/UI/Settings/SettingsView.swift:97-100 |
| S153 | Source | Replay the intro | General settings can reopen the introduction in its own window. Replay permits skipping model setup. | App/UI/Settings/SettingsView.swift:101-107, App/UI/Onboarding/IntroTour.swift:153-183 |
| S154 | Observed | About page | Show the animated penguin, app name, version and third-party credits. | build/parity/swift-evidence/about.jpg, App/UI/Settings/SettingsView.swift:368-383 |
| S155 | Source | Automatic title instructions | Show on-device title engine availability. Edit or reset the prompt under AI tools. | App/UI/Settings/AIToolsSettings.swift:48-68 |
| S156 | Source | Assistant integration setup | Provide copy buttons for a Claude Code command and desktop or Cursor JSON configuration. | App/UI/Settings/AIToolsSettings.swift:26-34,94-108 |
| S157 | Source | Terminal integration | Copy a terminal example or install a command symlink in the user's local bin folder. | App/UI/Settings/AIToolsSettings.swift:34-44,74-84 |
| S158 | Source | Storage dashboard | Show recording count and disk usage plus model size. Explain which inputs are never copied. Offer Finder shortcuts to both folders. | App/UI/Settings/SettingsView.swift:292-315,328-353 |
| S159 | Source | Audio retention policy | Keep recorded project audio until manually deleted. Storage presents a bulk cleanup action with no age or quota controls. | App/UI/Settings/SettingsView.swift:292-324, App/Core/AudioLibrary.swift:49-84 |
| S160 | Source | Bulk audio cleanup | Disable cleanup at zero recordings. Confirm deletion, stop playback, remove managed recording audio and retain transcripts. | App/UI/Settings/SettingsView.swift:300-325 |
| S161 | Source | External deletion | Forget links to externally deleted recording files while preserving the original transcript. | App/Core/AudioLibrary.swift:58-69 |
| S162 | Source | Intro navigation | A ten-step tour includes Back and Next. Left and right arrow shortcuts follow the language direction. | App/UI/Onboarding/IntroTour.swift:39,90-157 |
| S163 | Source | Skip setup | First-run Skip takes users to model setup when needed, otherwise to the final page. Replay Skip exits. | App/UI/Onboarding/IntroTour.swift:176-191 |
| S164 | Source | Intro shortcut choice | Choose Option-Space, Option-F5, right Option or a custom shortcut in the introduction. | App/UI/Onboarding/IntroTour.swift:911-942,1016-1030 |
| S165 | Source | Intro permission requests | The final page exposes permission actions and a separate finish button. | App/UI/Onboarding/IntroTour.swift:1100-1143,1195-1207 |
| S166 | Source | Model management | The Models tab groups installed and downloadable models and displays machine guidance. Click an installed model to switch. | App/UI/Settings/SettingsView.swift:119-146 |
| S167 | Source | Custom models | Add a WhisperKit repository and variant with an optional display name. Require the repository and variant. | App/UI/Settings/SettingsView.swift:147-166 |
| S168 | Source | Remove model | A model context menu offers Delete download, remove custom entry when applicable and Show in Finder. | App/UI/Settings/SettingsView.swift:175-190 |
| S169 | Source | Telegram setup | Integrations provides BotFather access, bot configuration and removal, a pairing link, paired user removal and a run-while-open switch. | App/UI/Settings/TelegramSetupView.swift:23-94 |

## Rust evidence log

| Ref | Basis | Action | Behavior | Evidence |
|---|---|---|---|---|
| R001 | Observed | Initial screen | A recording storage choice occupies the main sheet area. The sidebar, new sheet, settings and bottom toolbar are already visible. | build/parity/rust-evidence/first.jpg |
| R002 | Observed | Default retention | Keep all recordings is selected. The 5 GB alternative is labeled recommended. | build/parity/rust-evidence/first.jpg |
| R003 | Observed | Choose 1 GB | 1 GB selects an estimated nine hours of app recordings. | build/parity/rust-evidence/cap-1.jpg |
| R004 | Observed | Choose 5 GB | 5 GB selects an estimated 43 hours of app recordings. | build/parity/rust-evidence/cap-5.jpg |
| R005 | Observed | Choose 10 GB | 10 GB selects an estimated 87 hours of app recordings. | build/parity/rust-evidence/cap-10.jpg |
| R006 | Observed | Choose unlimited | The keep-all option can be reselected after picking a cap. | build/parity/rust-evidence/cap-all.jpg |
| R007 | Source | Default shortcut gesture | Hold to talk. Releasing stops the shortcut session even after a short tap. No automatic tap-to-toggle threshold. | rust/desktop/src/voice.rs:35-63 |
| R008 | Source | Toggle mode | Pick Toggle in Dictation settings. First press starts and second press finishes. Releasing does nothing. | rust/desktop/src/voice.rs:48-63, rust/desktop/src/settings.rs:242-244 |
| R009 | Source | Disable shortcut | Off unregisters the global shortcut. The in-app dictation button stays usable. | rust/desktop/src/settings.rs:103-124 |
| R010 | Source | Shortcut assignment | Option+Shift+D is hard-coded. There is no shortcut recorder. | rust/desktop/src/main.rs:142-156, rust/desktop/src/settings.rs:217-231 |
| R011 | Source | Repeated key events | Repeated presses or releases are ignored. A key release cannot stop a session started from the toolbar. | rust/desktop/src/voice.rs:48-75 |
| R012 | Source | Unavailable shortcut | Failed registration falls back to the toolbar. Settings shows a status message. | rust/desktop/src/main.rs:194-201, rust/desktop/src/settings.rs:224-228 |
| R013 | Source | Default output | Insert is the initial output choice. Review and Automatic Copy are alternatives. | rust/desktop/src/voice.rs:35-37, rust/desktop/src/settings.rs:245-247 |
| R014 | Source | Toolbar destination | The toolbar starts with a sheet-only target. It does not remember a previously clicked text field in another app. | rust/desktop/src/voice.rs:121-130, rust/desktop/src/voice.rs:204-225 |
| R015 | Source | Sheet insertion point | Toolbar dictation uses the body view only. It refuses to overwrite a selection or insert while hidden or composing marked text. | rust/desktop/src/editor.rs:177-186, rust/desktop/src/Mac.swift:495-503 |
| R016 | Source | Global shortcut destination | Only the shortcut in Insert mode captures the frontmost app and its focused Accessibility element before listening. | rust/desktop/src/voice.rs:123-129, rust/desktop/src/Mac.swift:72-88 |
| R017 | Source | Focus changes | External insertion requires the same frontmost app and exactly the same focused element at completion. Switching fields results in Review. | rust/desktop/src/Mac.swift:77-92, rust/desktop/src/voice.rs:204-232 |
| R018 | Source | Insertion mechanism | Only sets the macOS Accessibility selected-text attribute. No simulated paste or second insertion strategy when the field rejects it. | rust/desktop/src/Mac.swift:89-93 |
| R019 | Source | Missing Accessibility permission | The field cannot be captured. The result remains available to copy, and Settings displays an access hint. | rust/desktop/src/Mac.swift:77-91, rust/desktop/src/settings.rs:254-255 |
| R020 | Source | Failed external insertion | Fallback opens Review with the recognized text. No automatic retry into another field. | rust/desktop/src/voice.rs:204-232 |
| R021 | Source | Automatic Copy output | Writes the recognized text to the clipboard instead of inserting into a field. | rust/desktop/src/voice.rs:204-208 |
| R022 | Source | Review output | Review leaves the result in the floating panel for manual copying. | rust/desktop/src/voice.rs:226-232 |
| R023 | Source | Start restrictions | Cannot start while processing, recording, or using the inline tag or contact editor. | rust/desktop/src/voice.rs:95-102 |
| R024 | Source | Playback when dictation starts | The player is dropped when dictation begins. | rust/desktop/src/voice.rs:120-122 |
| R025 | Source | Silence detection default | Automatic silence stop defaults to Never. Available delays are 2, 3 or 5 seconds. | rust/desktop/src/voice.rs:37, rust/desktop/src/settings.rs:248-249 |
| R026 | Source | Duration ceiling | Dictation stops after five minutes. The silence timer and ceiling continue while the floating panel is hidden. | rust/desktop/src/voice.rs:139-164 |
| R027 | Source | Dictation recognition timing | Speech is transcribed after finishing the capture. A worker receives the buffered samples. | rust/desktop/src/voice.rs:103-119 |
| R028 | Source | Cancel while processing | Cancel invalidates the result token. A late worker result is ignored and cannot be inserted. | rust/desktop/src/voice.rs:83-94, rust/desktop/src/voice.rs:189-191 |
| R029 | Source | No speech | An empty result brings up the error panel. No history entry is written. | rust/desktop/src/voice.rs:193-204 |
| R030 | Source | Last result | The last successful result remains in memory and can be copied from Dictation settings. | rust/desktop/src/voice.rs:228-232, rust/desktop/src/settings.rs:261-272 |
| R031 | Source | History default | Successful text is saved locally by default, including results that fall back to Review. | rust/desktop/src/voice.rs:228-232, rust/src/library.rs:53-62 |
| R032 | Source | Disable history | Turning history off stops new entries without clearing existing ones. The session’s last result remains in memory. | rust/desktop/src/settings.rs:250-253, rust/desktop/src/voice.rs:228-231 |
| R033 | Source | History audio | History stores text and a timestamp. Microphone samples are processed in memory. | rust/src/library.rs:30-34, rust/desktop/src/sound.rs:40-60 |
| R034 | Unverified | Microphone field test | Real focus, microphone and global shortcuts are disabled in the isolated preview. The reported failure requires a live test with the actual receiving application. | rust/desktop/src/voice.rs:99-101, rust/desktop/src/main.rs:194-201 |
| R035 | Source | Panel position | A 323 × 56 floating panel appears 26 points above the bottom of the primary display. | rust/desktop/src/voice.rs:245-263 |
| R036 | Source | Panel focus | The panel asks to open without activating. Clicking Finish could change external focus and fail the later same-field check. This needs a live test. | rust/desktop/src/voice.rs:255-275, rust/desktop/src/Mac.swift:89-93 |
| R037 | Source | Listening feedback | The panel shows elapsed time and six moving bars, with no live transcription draft while listening. | rust/desktop/src/voice.rs:333-339, rust/desktop/src/voice.rs:377-388 |
| R038 | Source | Finish button | Finish ends listening and transcribes the buffered recording using its original destination. | rust/desktop/src/voice.rs:389-398, rust/desktop/src/voice.rs:103-118 |
| R039 | Source | Close button | Closing cancels the recording or pending result. The dismissal action also calls cancel. | rust/desktop/src/voice.rs:268-270, rust/desktop/src/voice.rs:320-366 |
| R040 | Source | Review presentation | The last text appears truncated in a single non-editable label. Copy transfers the full text and closes the panel. | rust/desktop/src/voice.rs:333-338, rust/desktop/src/voice.rs:369-375, rust/desktop/src/voice.rs:400-416 |
| R041 | Source | Panel preview | Settings can open a mock panel with an illustrative meter and a close control. It does not record. | rust/desktop/src/settings.rs:274-280, rust/desktop/src/voice.rs:76-82 |
| R042 | Observed | History location | Dictation History has a separate microphone row in the main sidebar. | build/parity/rust-evidence/first.jpg |
| R043 | Source | History ordering | Newest entries first, with local date and time. Pages show up to 30 entries. | rust/desktop/src/organize.rs:175-199, rust/src/library.rs:62-69 |
| R044 | Source | History copy | Each item has an individual copy action and a copied confirmation. | rust/desktop/src/organize.rs:201-215 |
| R045 | Source | History deletion | Each item can be deleted after a second click. An explicit Cancel appears. No bulk clear button. | rust/desktop/src/organize.rs:217-266 |
| R046 | Source | History pagination | Newer and Older buttons move 30 entries at a time. Opening another sidebar pane resets the offset. | rust/desktop/src/organize.rs:265-292, rust/desktop/src/organize.rs:64-77 |
| R047 | Observed | Settings entry point | A gear and Settings label sit at the bottom of the right-hand sidebar. | build/parity/rust-evidence/first.jpg |
| R048 | Source | Settings window | Command-comma or the gear opens a separate 660 × 584 window. Existing settings come to the front. | rust/desktop/src/settings.rs:19-55, rust/desktop/src/commands.rs:45 |
| R049 | Source | Settings tabs | The three tabs are General, Dictation and About. A new window starts on General. | rust/desktop/src/settings.rs:19-55, rust/desktop/src/settings.rs:313-388 |
| R050 | Source | Appearance | General offers System, Light and Dark. The initial setting follows the OS. | rust/desktop/src/settings.rs:199-200, rust/desktop/src/theme.rs:9-34 |
| R051 | Source | General recording source | General has a button to open the recording source picker. | rust/desktop/src/settings.rs:201-204 |
| R052 | Source | General storage controls | General displays current usage and Unlimited, 1, 5 and 10 GB recording limits. | rust/desktop/src/settings.rs:205-207 |
| R053 | Source | Keyboard guide | A static ten-item shortcut reference appears in General. It has no editing controls. | rust/desktop/src/settings.rs:184-213 |
| R054 | Source | Saving preferences | Preferences save when changed. Active recording, dictation or processing blocks edits and shows an error. | rust/desktop/src/settings.rs:97-130 |
| R055 | Source | About panel | Shows a wave symbol, product name, package version, OS, supported languages, technology credits and license. | rust/desktop/src/settings.rs:283-310 |
| R056 | Source | Close settings | Escape or Command-W closes just Settings. Command-comma activates the same window. | rust/desktop/src/settings.rs:335-337 |
| R057 | Source | New sheet from settings | Command-N creates a sheet in the main window and brings that window forward. | rust/desktop/src/settings.rs:345-353 |
| R058 | Source | Quit from settings | Command-Q quits only while idle. No busy explanation here. | rust/desktop/src/settings.rs:338-344 |
| R059 | Observed | Main workspace | Persian interface, dark navy sheet surface, orange accents, right sidebar and grouped bottom-left dictation, record and import controls. | build/parity/rust-evidence/first.jpg |
| R060 | Source | Default window size | The main window starts at 1040 × 710, minimum 760 × 460, with an integrated transparent Mac title bar. | rust/desktop/src/main.rs:783-805 |
| R061 | Observed | Sidebar order | New sheet, All sheets, Tags, People, Dictation History, Recent sheets, Settings. | build/parity/rust-evidence/first.jpg |
| R062 | Source | All sheets | Returns to the sheet pane, clears group filtering, cancels playback and resets navigation state. | rust/desktop/src/organize.rs:64-77, rust/desktop/src/organize.rs:112-142 |
| R063 | Source | Recent sheets | Sidebar lists only root entries. Filter by selected person or tag. No search control here. | rust/desktop/src/organize.rs:46-55, rust/desktop/src/view.rs:573-646 |
| R064 | Source | Startup selection | With existing history the newest entry is loaded automatically. No saved last-viewed selection is read. | rust/desktop/src/main.rs:259-275, rust/src/library.rs:206-228 |
| R065 | Source | Window closing | Closing the main desktop terminates the application when no other desktop window remains. No separate status-item mode. | rust/desktop/src/main.rs:784-826 |
| R066 | Source | Protection while busy | Closing, quitting or changing panes is blocked during recording, transcription or dictation. | rust/desktop/src/commands.rs:153-160, rust/desktop/src/main.rs:809-821, rust/desktop/src/organize.rs:64-74 |
| R067 | Source | Separate data store | The Rust library is stored in its own application support directory. There is no automatic SwiftData migration. | rust/desktop/src/main.rs:125-140, rust/desktop/src/main.rs:739-770 |
| R068 | Source | Duplicate instance | An exclusive instance lock prevents two processes from opening the same library. | rust/desktop/src/main.rs:745-756 |
| R069 | Source | First recording click | With no saved source, the main Record action requests a source first. A selection does not start recording. | rust/desktop/src/main.rs:202-216, rust/desktop/src/main.rs:286-300, rust/desktop/src/main.rs:620-639 |
| R070 | Source | Source picker | An arrow next to Record opens native options for microphone, system, or both. Command-Shift-R opens the same picker. | rust/desktop/src/view.rs:107-155, rust/desktop/src/commands.rs:50, rust/desktop/src/Mac.swift:39-60 |
| R071 | Source | System capture target | System and combined choices each open a submenu for All apps or one running app. | rust/desktop/src/Mac.swift:48-59 |
| R072 | Source | App list | Lists running regular applications with display names, excluding this app. Deduplicates bundle identifiers and sorts by name. | rust/desktop/src/Mac.swift:41-47 |
| R073 | Source | Remember source | Both mode and selected app are stored. Selecting mic leaves the previous app saved for later. | rust/desktop/src/main.rs:202-216, rust/desktop/src/main.rs:286-296 |
| R074 | Source | Running app unavailable | If the saved app is closed, capture returns an error asking for another source. It does not silently capture the whole system. | rust/desktop/src/Mac.swift:139-147 |
| R075 | Source | Browser audio | Application filters include matching child bundle identifiers. Safari also includes WebKit processes. | rust/desktop/src/Mac.swift:140-143 |
| R076 | Source | Own output | System audio capture excludes sound from Bobnevis itself. | rust/desktop/src/Mac.swift:150-155 |
| R077 | Source | Microphone device | Uses the default microphone and prompts for permission at start. There is no input device chooser. | rust/desktop/src/Mac.swift:106-116 |
| R078 | Source | System permissions | Checks Screen Capture access and requests it when needed. Denial directs the user to settings and relaunch. | rust/desktop/src/Mac.swift:130-134 |
| R079 | Source | Mixed recording | Combined mode keeps separate mic and system tracks until stop, then mixes once into 16 kHz mono WAV. | rust/desktop/src/Mac.swift:169-174, rust/desktop/src/platform.rs:99-165 |
| R080 | Source | Record hotkey | Command-R starts or stops recording, using the remembered route when available. | rust/desktop/src/commands.rs:48, rust/desktop/src/main.rs:620-662 |
| R081 | Source | Recording transcription | Recording is saved and then transcribed. There is no live text switch on the record menu. | rust/desktop/src/main.rs:383-399, rust/desktop/src/Mac.swift:39-60 |
| R082 | Source | Recovery | Unfinished recordings are kept as pending entries, with a manual retry action from the recovery pane. | rust/desktop/src/main.rs:217, rust/desktop/src/organize.rs:293-321, rust/desktop/src/platform.rs:80-101 |
| R083 | Source | Storage cleanup | After successful capture transcription, the cap moves verified old app recordings to Trash, skipping imports, pinned, newest and unfinished recordings. | rust/desktop/src/main.rs:596-608, rust/src/library.rs:452-510 |
| R084 | Unverified | Capture device validation | Mic and system capture, recording stop and interruption behavior were not exercised in preview mode. | rust/desktop/src/main.rs:630-633 |
| R085 | Source | New sheet command | Cmd+N, New Sheet in File, and the sidebar open an inline draft. An active recording or processing task blocks a new sheet. | rust/desktop/src/commands.rs:41-46, rust/desktop/src/commands.rs:79-85, rust/desktop/src/main.rs:463-479 |
| R086 | Source | Initial focus | The app asks macOS to focus the title editor on creation. There is no naming dialog. | rust/desktop/src/main.rs:463-479, rust/desktop/src/view.rs:431-443 |
| R087 | Source | Default title | The hint uses today's Persian calendar date, day, full month and year. The draft already stores that date as its fallback. | rust/desktop/src/Mac.swift:393-399, rust/desktop/src/main.rs:469-474 |
| R088 | Source | Clear title | Clearing the field restores the muted date hint. The change callback sends the date as the fallback value. | rust/desktop/src/Mac.swift:311-328, rust/desktop/src/Mac.swift:351-359 |
| R089 | Source | Commit title on blur | Leaving an empty title inserts the date as regular editable text. Returning requires deleting it to replace it. | rust/desktop/src/Mac.swift:317-329 |
| R090 | Source | Title Return or Tab | Return and Tab in the title focus the body. Pasting several lines into the title joins them with spaces. | rust/desktop/src/Mac.swift:331-343, rust/desktop/src/main.rs:304-308 |
| R091 | Source | Rename propagation | Changing a saved title updates the root sheet and every section's displayed title. | rust/desktop/src/main.rs:311-329 |
| R092 | Source | Title-only draft | Entering a title or tags alone does not save a new sheet. First nonblank text or successful transcription persists it. | rust/desktop/src/main.rs:328-361, rust/desktop/src/main.rs:597-616 |
| R093 | Source | Automatic note name | Notes created without a draft name use up to 55 characters of the first line. An explicit date or name takes precedence. | rust/src/library.rs:141-160, rust/src/library.rs:165-189 |
| R094 | Source | Empty sheet handling | Deleting the last text hides an empty note from recent sheets. A sheet with words or other sections still appears. | rust/src/library.rs:196-215, rust/desktop/src/main.rs:347-352 |
| R095 | Source | Switching sheets | Opening another sheet loads its edited text, resets playback, returns to page one, and refreshes speaker information. | rust/desktop/src/main.rs:480-510 |
| R096 | Source | Text entry | macOS uses a native, editable, selectable plain-text view, with undo enabled and an auto-hiding vertical scroll bar. | rust/desktop/src/Mac.swift:405-423 |
| R097 | Source | Editor typography | Body uses 18 pt Vazirmatn and 8 pt line spacing. Title uses 24 pt bold and truncates to one line. | rust/desktop/src/Mac.swift:434-449 |
| R098 | Source | Writing direction | RTL fields align right. Other fields use natural writing direction and alignment. | rust/desktop/src/Mac.swift:440-443 |
| R099 | Source | Automatic text changes | Smart quotes, smart dashes, automatic spelling corrections and automatic text replacements are disabled. | rust/desktop/src/Mac.swift:418-421 |
| R100 | Source | Native shortcuts | Cmd+A, X, C, V, Z and Shift+Z handle select all, cut, copy, plain-text paste, undo and redo in the focused native field. | rust/desktop/src/Mac.swift:370-383 |
| R101 | Source | Composition | The text change callback waits for marked IME composition to finish before sending changes. | rust/desktop/src/Mac.swift:351-359 |
| R102 | Source | Autosave | Each committed text change updates the active section and persists the full body with its word mapping in SQLite. | rust/desktop/src/main.rs:331-362, rust/src/library.rs:121-160 |
| R103 | Source | Explicit save | Cmd+S submits the current inline edit, saves the storage limit, or writes the current document. It ignores blank drafts and active tasks. | rust/desktop/src/commands.rs:192-210 |
| R104 | Source | Paragraph breaks | A gap longer than 1.5 seconds inserts a paragraph break. Joined tokens have no extra space. | rust/src/document.rs:9-29 |
| R105 | Source | Single-word edits | Timing spans use UTF-16 offsets. Editing within a mapped word resizes the span and moves subsequent spans. | rust/src/document.rs:32-65 |
| R106 | Source | Multi-word edits | Replacing several words removes the affected timing links. Other words keep theirs. | rust/src/document.rs:55-70 |
| R107 | Source | Long document layout | The macOS editor enables noncontiguous layout. The text change path still compares the old and new full strings and rewrites all timing spans. | rust/desktop/src/Mac.swift:413, rust/src/document.rs:32-70, rust/src/library.rs:121-139 |
| R108 | Source | Menu bar | App, File, Edit, Audio and Window menus expose settings, quit, file operations, native edits, audio controls and window actions. | rust/desktop/src/commands.rs:73-108 |
| R109 | Source | Escape behavior | Escape closes a picker or section menu first, then cancels visible dictation, otherwise returns to the sheet and clears filters while idle. | rust/desktop/src/commands.rs:211-225 |
| R110 | Source | Window shortcuts | Cmd+M minimizes, Ctrl+Cmd+F toggles full screen, Cmd+W closes and Cmd+Q quits. Zoom is also in the Window menu. | rust/desktop/src/commands.rs:53-65, rust/desktop/src/commands.rs:101-107 |
| R111 | Source | File picker | Add File or Cmd+O opens a multi-file picker. Directories are excluded. The picker is disabled during an active task. | rust/desktop/src/commands.rs:42, rust/desktop/src/main.rs:512-531 |
| R112 | Source | Drag and drop | Dropping files starts transcription without a second confirmation. Non-file items cause rejection of the whole drop. | rust/desktop/src/main.rs:532-551, rust/desktop/src/Mac.swift:282-309 |
| R113 | Source | Drop while busy | Additional drops during transcription join a queue. Other busy states reject the drop and ask for another attempt. | rust/desktop/src/main.rs:532-548 |
| R114 | Source | Batch order | Files process one at a time in input order. Each success opens the new section before the next file starts. | rust/desktop/src/main.rs:537-547, rust/desktop/src/main.rs:402-421 |
| R115 | Source | Append destination | An import attaches to the open sheet. Without a saved sheet, the first import creates one and later files become sections of it. | rust/desktop/src/main.rs:568-575, rust/desktop/src/main.rs:598-616 |
| R116 | Source | Imported media location | Imported files keep a canonical reference to the original path. They are marked as externally owned. | rust/desktop/src/main.rs:580-584, rust/desktop/src/main.rs:601-611, rust/src/library.rs:289-296 |
| R117 | Source | Import failure | A failure clears the rest of the queue. The failed file remains available for Retry unless the operation was a replacement. | rust/desktop/src/main.rs:402-414, rust/desktop/src/main.rs:569-571, rust/desktop/src/view.rs:677-691 |
| R118 | Source | Audio track choice | Symphonia uses the first decodable audio track and skips the other tracks. Missing, empty or changing formats produce errors. | rust/src/audio.rs:76-128 |
| R119 | Source | Model choice | TinyASR loads Persian or English recognition data as needed. There is no user-facing model selector. | rust/src/lib.rs:75-108 |
| R120 | Source | Automatic language | The first detected spoken chunk selects Persian or English for the entire input. If detection is inconclusive, Persian is the fallback. | rust/src/lib.rs:133-156 |
| R121 | Source | Silence error | Near-zero peak amplitude produces a specific silent-recording error asking the user to check the source. | rust/src/lib.rs:141-152 |
| R122 | Source | No recognized words | If speech was detected but generated no words, a second decode runs with beam size one. Empty results produce an error and no saved transcript. | rust/src/lib.rs:153-186, rust/src/library.rs:271-274 |
| R123 | Source | Long audio processing | Language detection stops at the first voiced chunk. Recognition starts again at zero and consumes roughly five seconds at a time, retaining words as it goes. | rust/src/lib.rs:133-170, rust/src/audio.rs:113-128 |
| R124 | Source | Processing load | Detection and recognition are configured for three threads. File recognition runs on a worker thread. | rust/src/lib.rs:79-106, rust/desktop/src/main.rs:578-596 |
| R125 | Source | Transcription title | The library suggests a title from recognized text, falling back to filename or recording timestamp. A draft's explicit title or date overrides it. | rust/src/library.rs:275-289, rust/desktop/src/main.rs:612-615 |
| R126 | Observed | Save a storage preference | Saving the test profile switched to a blank sheet with a confirmation message above the editor. | build/parity/rust-evidence/main.jpg |
| R127 | Observed | Cmd+N from the main window | Command-N opened a fresh sheet with the insertion cursor on the dim Persian date. The sidebar stayed visible. | build/parity/rust-evidence/new.jpg |
| R128 | Observed | Type a title | Typing Review replaced the date hint immediately. No sheet appeared in the sidebar yet. | build/parity/rust-evidence/named.jpg |
| R129 | Observed | Clear a typed title | Cmd+A and Backspace restored the muted date hint and left the caret in the title. | build/parity/rust-evidence/clear-title.jpg |
| R130 | Observed | Tab from the empty title | Tab committed the date in a solid color and moved the caret to the body. | build/parity/rust-evidence/title-blur.jpg |
| R131 | Observed | Type the first line | Entering Review sample immediately created a sidebar entry named by the date and enabled sharing and people controls. | build/parity/rust-evidence/body.jpg |
| R132 | Observed | Tag button location | The tag button beside the title opens an inline search and add field below the title. It takes space above the note. | build/parity/rust-evidence/tag-picker.jpg |
| R133 | Observed | Add a nested tag | Typing class/math and clicking Add created a selected #class/math chip and changed the tag count to one. | build/parity/rust-evidence/tag-added.jpg |
| R134 | Observed | Second tag layout | Typing second and pressing Return left the field open with both tag chips side by side and the count at two. | build/parity/rust-evidence/tag-added-two.jpg |
| R135 | Observed | Remove a tag | Clicking the second selected chip removed it immediately and changed the count to one. | build/parity/rust-evidence/tag-toggle.jpg |
| R136 | Observed | Tag group index | The sidebar Tags view lists parent class and nested class/math as separate rows with sheet counts. | build/parity/rust-evidence/tag-list.jpg |
| R137 | Observed | Parent tag selection | Opening class included the child-tagged sheet. The sidebar filtered to the group too. | build/parity/rust-evidence/tag-filter.jpg |
| R138 | Observed | Child tag selection | Back to all tags then class/math opened the matching sheet list with a tag heading and count. | build/parity/rust-evidence/tag-child.jpg |
| R139 | Observed | Open a tagged sheet | Clicking a result reopened the editor with the tag under the title. The sidebar retained the tag filter. | build/parity/rust-evidence/tag-selected-note.jpg |
| R140 | Source | Keyboard tag editor | Cmd+I opens the sheet's tag editor. | rust/desktop/src/commands.rs:46, rust/desktop/src/commands.rs:171-174 |
| R141 | Source | Tag format | Whitespace and English or Persian commas split tags. Leading hashes are stripped, duplicates removed and names lowercased. Slash creates nested groups. | rust/src/people.rs:33-52 |
| R142 | Source | Draft tags | The picker keeps unsaved tag choices in the draft until its first content is saved. | rust/desktop/src/people.rs:112-147, rust/desktop/src/main.rs:354-358 |
| R143 | Source | Picker keyboard behavior | The custom search input appends characters, accepts paste, supports replace-all, Backspace, Escape and Enter, and stops at 200 characters. It lacks native caret navigation. | rust/desktop/src/people.rs:183-229 |
| R144 | Source | Progress location | While a file is processing, the main editor is replaced by a scrollable progress view. It keeps the sheet title when one exists. | rust/desktop/src/view.rs:245-263, rust/desktop/src/timeline.rs:75-92 |
| R145 | Source | Progress indicator | It shows a filename or live recording label, a percentage up to 99% when duration is known, or elapsed processed time otherwise. | rust/desktop/src/timeline.rs:33-92 |
| R146 | Source | Visible snippet | Only the trailing 500 characters of complete recognized tokens appear, with an ellipsis when nearing the limit. | rust/desktop/src/timeline.rs:6-21, rust/desktop/src/timeline.rs:92-106 |
| R147 | Source | Animated bars | Five rounded right-to-left gradient bars shrink to two once words appear. The active fill edge glows and moves. | rust/desktop/src/timeline.rs:67-73, rust/desktop/src/timeline.rs:115-162 |
| R148 | Source | Progress updates | Worker updates are throttled to about ten per second. Rendering ticks every 50 ms and smooths changes over 650 ms. | rust/desktop/src/main.rs:587-595, rust/desktop/src/view.rs:444-464, rust/desktop/src/timeline.rs:52-63 |
| R149 | Source | Section layout | Only one section fills the editor. Older and newer sections are collapsed into separate scroll areas at most 94 px tall above and below it. | rust/desktop/src/timeline.rs:169-203, rust/desktop/src/view.rs:386-393 |
| R150 | Source | Section row | Each collapsed row shows duration, date, source and an icon distinguishing typing, imports and recordings. Clicking the row changes the active section. | rust/desktop/src/timeline.rs:206-237 |
| R151 | Source | Play a collapsed section | Its small play icon selects that section and starts playback immediately. Archived and text-only entries omit this icon. | rust/desktop/src/timeline.rs:206-223 |
| R152 | Source | Section actions | An ellipsis toggles a wrapping row of actions for the active audio section. A text-only section has no corresponding row. | rust/desktop/src/timeline.rs:254-268, rust/desktop/src/view.rs:378-391, rust/desktop/src/organize.rs:504-553 |
| R153 | Source | Confirm changes | Restore, remove, trash and retranscribe relabel the clicked button for confirmation. A second click commits the action. | rust/desktop/src/organize.rs:535-566 |
| R154 | Source | Copy active text | Copy puts only the edited active section on the clipboard. | rust/desktop/src/organize.rs:568-570 |
| R155 | Source | Copy with timestamps | Timed copy uses original words, starting lines at speaker changes, pauses over 1.5 s, or 15 s intervals. It includes timestamps, speaker names and contact codes. | rust/desktop/src/timeline.rs:353-399 |
| R156 | Source | Restore original | Restore replaces the section's edited document with a reconstruction of its original words and timings. | rust/desktop/src/timeline.rs:401-416 |
| R157 | Source | Retranscribe | Retranscription replaces saved edits and timings after success. It keeps assigned contacts and maps new words to the preceding old speaker slots. | rust/desktop/src/organize.rs:572-574, rust/src/library.rs:763-797 |
| R158 | Source | Reveal media | Reveal opens the original media location in the file manager. Archived media omits this option. | rust/desktop/src/organize.rs:510-526, rust/desktop/src/organize.rs:571 |
| R159 | Source | Pin a recording | Pin or unpin appears only for unarchived, app-owned recordings. Pinning protects audio from automatic cleanup. | rust/desktop/src/organize.rs:510-524, rust/desktop/src/organize.rs:574-577, rust/src/library.rs:454-481 |
| R160 | Source | Remove audio only | macOS can move an app recording to Trash while preserving its transcript. It validates the recording's identity and rejects shared or altered paths. | rust/desktop/src/organize.rs:578-583, rust/src/library.rs:830-855 |
| R161 | Source | Delete section | Removing a section deletes the library entry and leaves the original audio. Removing the root promotes the next section with the sheet title and labels. | rust/desktop/src/organize.rs:584-592, rust/src/library.rs:798-829 |
| R162 | Source | Active play control | The active audio section uses a compact play/pause button beside elapsed time, seek bar, duration and source. Cmd+Return toggles playback. | rust/desktop/src/timeline.rs:271-333, rust/desktop/src/commands.rs:51, rust/desktop/src/commands.rs:180-191 |
| R163 | Source | Seek bar | Clicking the bar maps left to right across the recording and starts or resumes playback from that offset. The code only handles clicks. | rust/desktop/src/timeline.rs:313-326, rust/desktop/src/main.rs:676-689 |
| R164 | Source | Click a word while stopped | Cmd-clicking a timed word starts at its original start time. A plain click while stopped moves the editing caret. | rust/desktop/src/Mac.swift:362-369, rust/desktop/src/main.rs:364-378 |
| R165 | Source | Click a word after play | A plain single click on a mapped word seeks when a player exists. The native field also gets that flag when the player is paused, so clicking may resume playback. | rust/desktop/src/view.rs:285-301, rust/desktop/src/Mac.swift:362-369, rust/desktop/src/main.rs:676-689 |
| R166 | Source | Follow audio | A 50 ms update follows the playback position. The editor scrolls the spoken range into view. The tick stops when paused or finished. | rust/desktop/src/main.rs:701-734, rust/desktop/src/Mac.swift:459-478 |
| R167 | Source | Text progress | A light temporary tint marks a short phrase. A stronger tint fills the phrase through the current word, using boundaries of 24 words, pauses over 0.85 s, punctuation or lost timings. | rust/src/document.rs:93-118, rust/desktop/src/Mac.swift:459-478 |
| R168 | Source | End of playback | The player is cleared when its audio runs out. The next play opens the current section again rather than automatically advancing to the next. | rust/desktop/src/main.rs:689-698, rust/desktop/src/main.rs:714-722 |
| R169 | Source | Archived audio | A visible archived label replaces the player and scrubber. Text remains available. | rust/desktop/src/timeline.rs:271-332 |
| R170 | Source | Share position | A separate Share pill sits at the opposite end of the bottom row from Add File. The shortcut for Markdown export is Cmd+E. | rust/desktop/src/view.rs:159-203, rust/desktop/src/commands.rs:43 |
| R171 | Source | Share copy | The share menu's copy command copies the edited active body, which can differ from a full sheet export. | rust/desktop/src/main.rs:284-304 |
| R172 | Source | Markdown scope | Markdown includes the edited bodies of every section in order, adding source and date subheadings on multi-section sheets. | rust/src/library.rs:680-718 |
| R173 | Source | Markdown metadata | The front matter contains tags, wiki links for contacts, and language. Named speakers and contact codes appear before each section's body. | rust/src/library.rs:382-404, rust/src/library.rs:700-718 |
| R174 | Source | Suggested filename | The save dialog starts in the home directory with a sanitized title limited to 64 characters followed by .md. | rust/desktop/src/organize.rs:597-617 |
| R175 | Source | Save format | The export checks for lowercase .md and refuses to overwrite an existing file. Success or errors appear as status text. | rust/desktop/src/organize.rs:622-637 |
| R176 | Source | Open people on a note | If the sheet has no media or previous names, the People button opens a manual assignment field. | rust/desktop/src/people.rs:342-374 |
| R177 | Source | Speaker detection | On a Mac, opening People on unarchived audio without word assignments starts a helper for that section. It does not scan every sheet on startup. | rust/desktop/src/people.rs:354-374, rust/desktop/src/people.rs:774-811 |
| R178 | Source | Speaker mode | When speaker assignments are shown, the native editor gives way to paged original timed words. Speaker labels appear at page starts and speaker changes. | rust/desktop/src/view.rs:296-340, rust/desktop/src/view.rs:394-413 |
| R179 | Source | Manual speaker | Add People creates an additional manual slot. It does not split a timed speaker's words. | rust/desktop/src/people.rs:328-353 |
| R180 | Source | Contact search | The picker searches contact names and codes, ignoring case. Selecting a result assigns the contact to the active speaker. | rust/desktop/src/people.rs:541-580 |
| R181 | Source | New contact | Submitting a name by Return creates or reuses a saved contact. A new contact receives a six-digit hexadecimal code prefixed with a hash. | rust/desktop/src/people.rs:155-164, rust/src/people.rs:62-67 |
| R182 | Source | Local alias | Only in this Sheet stores an alias in the current section's speaker slot without creating a reusable contact. | rust/desktop/src/people.rs:582-607, rust/src/people.rs:170-189 |
| R183 | Source | Duplicate speaker assignment | Assigning the same contact to another slot in a section clears the earlier link. | rust/src/people.rs:181-189 |
| R184 | Source | Open linked profile | Selecting Profile for a linked speaker opens that contact's profile. | rust/desktop/src/people.rs:612-620 |
| R185 | Source | Unlink speaker | Remove Name detaches the contact from a detected speaker. Unnamed manual slots are removed. | rust/desktop/src/people.rs:621-632, rust/src/people.rs:176-190 |
| R186 | Source | Suggest a known voice | Only an unnamed speaker with a close, sufficiently distinct match gets a proposed contact. Already assigned and rejected contacts are excluded. | rust/src/people.rs:200-237 |
| R187 | Source | Accept or reject a suggestion | Yes links the proposed contact. No stores the decline for that speaker in that section. | rust/desktop/src/people.rs:519-538, rust/src/people.rs:193-199 |
| R188 | Source | Profile overview | A profile shows learned recording count, word count, speaking time and words per minute where available. | rust/desktop/src/people.rs:697-714 |
| R189 | Source | Vocabulary and co-speakers | Profiles show frequent words and people who appeared together, with counts. | rust/desktop/src/people.rs:715-748 |
| R190 | Source | Rename contact | Rename updates the saved contact name and reopens its group without changing the contact code. | rust/desktop/src/people.rs:164-168, rust/src/people.rs:158-165 |
| R191 | Source | Delete contact | A second click confirms deletion of a saved contact. The confirmation says that sheets and audio remain. | rust/desktop/src/people.rs:668-693, rust/src/people.rs:166-169 |
| R192 | Source | Name validation | Contact names are limited to 96 characters and cannot contain brackets, newlines or vertical bars. | rust/src/people.rs:53-61 |
| R193 | Observed | Preferences shortcut | Cmd+comma opened a separate window with General selected. The General page contained appearance, source, retention and shortcuts. | build/parity/rust-evidence/general.jpg |
| R194 | Observed | Dictation defaults shown | On a fresh profile the selected choices were Hold, Insert, Never stop for silence, and History on. The shortcut is Option+Shift+D. | build/parity/rust-evidence/dictation.jpg |
| R195 | Observed | Choose toggle | Clicking the one-press option moved the selection off Hold. This verifies the preference UI only, without invoking the real shortcut. | build/parity/rust-evidence/dictation-toggle.jpg |
| R196 | Observed | Disable shortcut and choose copy | Choosing no shortcut and Copy changed both highlighted options in the isolated profile. No actual clipboard operation was invoked. | build/parity/rust-evidence/dictation-off-copy.jpg |
| R197 | Observed | Choose review and two seconds | Review and a two-second silence limit could be selected together. The help text changed for review. | build/parity/rust-evidence/dictation-review.jpg |
| R198 | Observed | Three seconds and history off | The three-second limit and History off were independently selectable in the scratch profile. | build/parity/rust-evidence/dictation-three.jpg |
| R199 | Observed | Five seconds and history on | The five-second silence limit and History on were independently selectable. | build/parity/rust-evidence/dictation-five.jpg |
| R200 | Observed | Open dictation preview | Pressing Preview then closing Settings exposed a compact panel labeled as a dictation preview with an orange level strip and microphone. | build/parity/rust-evidence/close-settings.jpg |
| R201 | Observed | Dismiss preview | Clicking the preview's close control returned to the sheet. No recording was started. | build/parity/rust-evidence/dismiss-preview.jpg |
| R202 | Observed | About tab | The tab shows the Bobnevis name, version 0.1.0, macOS, local Persian and English processing, technology names and GPL licensing. | build/parity/rust-evidence/about.jpg |
| R203 | Observed | Light mode | Choosing Light changed the open window to pale surfaces and blue highlights immediately. | build/parity/rust-evidence/light.jpg |
| R204 | Observed | Dark mode | Choosing Dark changed the window to navy surfaces and orange highlights immediately. | build/parity/rust-evidence/dark.jpg |
| R205 | Observed | Share control placement | The Share pill was active beside a saved sheet, at the opposite end of the bottom row from the three input actions. The native popup was missing from the captured window image. | build/parity/rust-evidence/share.jpg |

## Swift interaction checkpoints

| Action | Observed result | Evidence |
| --- | --- | --- |
| Open a seeded talk | Speaker badges were visible in the document. | main.png, contact-before.jpg |
| Click Speakers | Inline badges disappeared. The two-speaker count remained. | speaker-toggle.jpg |
| Open the Record chevron | Microphone, system, combined, app targeting and live transcription appeared. | source-menu.jpg |
| Select System | The record icon changed. | system-selected.jpg |
| Open the source menu and choose Helium | Helium appeared beside Record. The list also offered All apps. | helium.jpg |
| Choose combined input | The button retained the Helium target. | combined.jpg |
| Inspect the live transcript menu setting | An automation interruption prevented reliable confirmation of a toggle change. | source-menu.jpg |
| Open export and dismiss it with Escape | The menu offered text, Markdown, timestamps and speakers, SRT and two clipboard options. | output-menu.jpg |
| Open section actions and press Escape | The demo section offered timestamped copy options, subtitles and delete. | section-actions.jpg |
| Open the spoken language menu | Auto, Persian and English were present. | languages.jpg |
| Select Auto | The bottom label changed from Persian to Auto. | auto.jpg |
| Open a sidebar person | The profile showed an avatar, learned voice, export tag, last heard, speaking metrics, vocabulary, other speakers and talks. | profile.jpg |
| Open the profile menu | Rename and delete were offered. | profile-menu.jpg |
| Choose Rename, then Escape | A popover selected the existing name and included Save. Escape dismissed it. | rename-person.jpg |
| Select another speaker from the profile | Their profile opened. | co-speaker.jpg |
| Choose a profile talk | Its sheet appeared with a speaker count. | talk.jpg |
| Press Command-N | A dated empty project opened. The native focus report identified Search after creation. Auto and Helium were retained. | new-sheet.jpg |
| Set the inline title to Parity Demo | The editable title changed first. | retitle.jpg |
| Press Return | The window and sidebar titles matched the typed name. | retitled.jpg |
| Open Team meeting | The blank project persisted. All three demo transcripts were expanded. | sections.jpg |
| Edit the first transcript to Parity test and let it save | An Edited indicator appeared. | edited-section.jpg |
| Open that section's menu | Restore original became available. | restore-menu.jpg |
| Select Restore original | The original Persian transcript appeared immediately. | restored.jpg |
| Enter lowercase pdf in Search | A match in the second transcript containing uppercase PDF was found. People disappeared. | search-text.jpg |
| Click clear | All contacts and projects reappeared. The discarded edit also came back after the editor lost focus. | clear-search.jpg, after-blur.jpg |
| Choose Restore again with focus outside the editor | The original returned and survived sidebar toggling. | restored-second.jpg |
| Hide sidebar | The document expanded. Show Sidebar became available. | collapsed.jpg |
| Show sidebar | The list reappeared on the right in Persian. | expanded.jpg |
| Click settings gear | A separate seven-tab window opened. Spoken language reflected Auto. | general.jpg |
| Choose Light | The selected appearance changed despite an accessibility action error. | general-2.jpg |
| Choose Dark | Dark became selected despite the same action error. | dark.jpg |
| Toggle half-spaces | The switch went from on to off independently. | halfspace.jpg |
| Toggle Persian digits | The second switch went from on to off. | digits.jpg |
| Open Font | Four typefaces were available. | typeface.jpg |
| Choose Estedad | The sample and setting changed. | estedad.jpg |
| Open Weight | Four choices appeared with Light selected. | weight.jpg |
| Choose Regular | The weight label changed. | regular.jpg |
| Set size from 17 to 22 | The slider read 22. | size.jpg |
| Open Dictation | Option-F5, Control-Command-V, Esc, the short-tap note, and enabled history, sound, holding and live correction settings were present. | dictation.jpg |
| Turn off hold to talk | The switch turned off, and the tap note remained. | hold-off.jpg |
| Turn off immediate typing | The control turned off. | immediate-off.jpg |
| Open the silence selector | The options were Never, 2, 3 and 5 seconds. | silence-options.jpg |
| Choose 3 seconds | The selected time changed. | silence-three.jpg |
| Turn off history | The switch changed. No actual dictation was stored or removed. | history-off.jpg |
| Turn off sounds | The switch changed. | sounds-off.jpg |
| Open About | The penguin, version and credits appeared. | about.jpg |

## Rust interaction checkpoints

- first.jpg — Initial screen — A recording storage choice occupies the main sheet area. The sidebar, new sheet, settings and bottom toolbar are already visible.
- first.jpg — Default retention — Keep all recordings is selected. The 5 GB alternative is labeled recommended.
- cap-1.jpg — Choose 1 GB — 1 GB selects an estimated nine hours of app recordings.
- cap-5.jpg — Choose 5 GB — 5 GB selects an estimated 43 hours of app recordings.
- cap-10.jpg — Choose 10 GB — 10 GB selects an estimated 87 hours of app recordings.
- cap-all.jpg — Choose unlimited — The keep-all option can be reselected after picking a cap.
- first.jpg — History location — Dictation History has a separate microphone row in the main sidebar.
- first.jpg — Settings entry point — A gear and Settings label sit at the bottom of the right-hand sidebar.
- first.jpg — Main workspace — Persian interface, dark navy sheet surface, orange accents, right sidebar and grouped bottom-left dictation, record and import controls.
- first.jpg — Sidebar order — New sheet, All sheets, Tags, People, Dictation History, Recent sheets, Settings.
- main.jpg — Save a storage preference — Saving the test profile switched to a blank sheet with a confirmation message above the editor.
- new.jpg — Cmd+N from the main window — Command-N opened a fresh sheet with the insertion cursor on the dim Persian date. The sidebar stayed visible.
- named.jpg — Type a title — Typing Review replaced the date hint immediately. No sheet appeared in the sidebar yet.
- clear-title.jpg — Clear a typed title — Cmd+A and Backspace restored the muted date hint and left the caret in the title.
- title-blur.jpg — Tab from the empty title — Tab committed the date in a solid color and moved the caret to the body.
- body.jpg — Type the first line — Entering Review sample immediately created a sidebar entry named by the date and enabled sharing and people controls.
- tag-picker.jpg — Tag button location — The tag button beside the title opens an inline search and add field below the title. It takes space above the note.
- tag-added.jpg — Add a nested tag — Typing class/math and clicking Add created a selected #class/math chip and changed the tag count to one.
- tag-added-two.jpg — Second tag layout — Typing second and pressing Return left the field open with both tag chips side by side and the count at two.
- tag-toggle.jpg — Remove a tag — Clicking the second selected chip removed it immediately and changed the count to one.
- tag-list.jpg — Tag group index — The sidebar Tags view lists parent class and nested class/math as separate rows with sheet counts.
- tag-filter.jpg — Parent tag selection — Opening class included the child-tagged sheet. The sidebar filtered to the group too.
- tag-child.jpg — Child tag selection — Back to all tags then class/math opened the matching sheet list with a tag heading and count.
- tag-selected-note.jpg — Open a tagged sheet — Clicking a result reopened the editor with the tag under the title. The sidebar retained the tag filter.
- general.jpg — Preferences shortcut — Cmd+comma opened a separate window with General selected. The General page contained appearance, source, retention and shortcuts.
- dictation.jpg — Dictation defaults shown — On a fresh profile the selected choices were Hold, Insert, Never stop for silence, and History on. The shortcut is Option+Shift+D.
- dictation-toggle.jpg — Choose toggle — Clicking the one-press option moved the selection off Hold. This verifies the preference UI only, without invoking the real shortcut.
- dictation-off-copy.jpg — Disable shortcut and choose copy — Choosing no shortcut and Copy changed both highlighted options in the isolated profile. No actual clipboard operation was invoked.
- dictation-review.jpg — Choose review and two seconds — Review and a two-second silence limit could be selected together. The help text changed for review.
- dictation-three.jpg — Three seconds and history off — The three-second limit and History off were independently selectable in the scratch profile.
- dictation-five.jpg — Five seconds and history on — The five-second silence limit and History on were independently selectable.
- close-settings.jpg — Open dictation preview — Pressing Preview then closing Settings exposed a compact panel labeled as a dictation preview with an orange level strip and microphone.
- dismiss-preview.jpg — Dismiss preview — Clicking the preview's close control returned to the sheet. No recording was started.
- about.jpg — About tab — The tab shows the Bobnevis name, version 0.1.0, macOS, local Persian and English processing, technology names and GPL licensing.
- light.jpg — Light mode — Choosing Light changed the open window to pale surfaces and blue highlights immediately.
- dark.jpg — Dark mode — Choosing Dark changed the window to navy surfaces and orange highlights immediately.
- share.jpg — Share control placement — The Share pill was active beside a saved sheet, at the opposite end of the bottom row from the three input actions. The native popup was missing from the captured window image.
- The Share pill was clicked. The popup did not appear in the captured image. A computer-use session reset before the toolbar dictation click could be tested. The separate Settings preview was tested.
