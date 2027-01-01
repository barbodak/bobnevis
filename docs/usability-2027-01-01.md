# Bobnevis usability tests

1 January 2027 · macOS · Ten simulated users after the [maintenance audit](code-audit-2027-01-01.md)

**Three goals were verified, four were partly verified and three remained blocked.** These are outcomes of scripted interactions with a real app, not estimates of human success rates. Two of the three verified goals required a coordinator retry. The strongest product finding was a keyboard user unable to reach the Permissions tab. Several other apparent stalls disappeared when the test window came to the front. I found no conclusive evidence of an application deadlock.

## Setup and evidence

Ten separate agents received a skill level, a goal and one isolated copy of the updated macOS build. Each had a separate library, identifier and limited number of interactions. The first saw an empty library. The others received five sample notes, a short timed speech fixture, two tags, two past dictations and one contact. Examples included a note titled Project Atlas whose body mentioned a lunar rover. Trials 1, 5 and 8 used the Persian interface. The others used English.

Preview mode disabled live capture, playback and global shortcuts. The agents used the UI and had no source code instructions. They could neither grant permissions nor change the user's library. Initial runs included overlapping windows. I repeated selected actions with a foreground window, checked selected values in test databases and compared the reported difficulties with the code. Results below include those retries. A stale background screenshot, missing accessibility nodes or a timeout in the automation service is insufficient to identify a hung app. Two automation timeouts interrupted later checks.

## Task log

| # | Simulated user and goal | Observed behavior | Outcome |
|---|---|---|---|
| 1 | First-time Mac user, Persian, mouse only. Skip the tour and find where to write. | Skip reached the editor and its writing prompt without asking for access. The tour state persisted. The date caret and New Sheet button both drew attention away from the prompt. The tool lost the window on the body click. No typing was required or attempted. | **Verified** for discovery only |
| 2 | Beginner, English, mouse only. Recover the tickets reminder and return to Study plan. | History was easy to locate. Repeated clicks seemed inert on an inactive window. After refocus, the two saved entries included “Remember to collect the tickets by five.” Returning to Study plan could not be verified. | **Partial** |
| 3 | Student, English, familiar with tags. Filter by work, open Atlas, clear the filter. | Tags appeared after focus changed and both tags had a count of one. The help described adding tags. It did not explain filtering. The counts were at the far opposite edge. The work detail and filter removal were inconclusive. | **Partial** |
| 4 | Experienced researcher, English. Find “lunar rover” by body text. | Command-F accepted the query. The Atlas snippet contained the phrase and Atlas became selected. A capture still showed six sheets and another had the title overlapping search. Could not establish whether the query narrowed results or the overlay closed. | **Partial** |
| 5 | Regular Mac user, Persian. Find the font controls by scrolling General, then return to the top. | The initial test and retry stayed at the top or displayed a delayed tab change. In a separate active English window I scrolled General to the bottom, past the font preview to the shortcuts. This demonstrates that scrolling can move the content. The Persian round trip remains unverified. | **Partial** |
| 6 | Privacy-conscious office user, English. Choose Copy and turn history off. | After an initial stale General view, the foreground retry showed Dictation. Copy and Off highlighted immediately. The isolated database stored both values, and the previous entries were retained. | **Verified on retry** |
| 7 | Keyboard power user, English. Make a note titled Trip prep and enter a short sentence. | Command-N cleared the editor while Study plan still looked selected. New Sheet and sidebar clicks gave no reliable focus cue. The agent avoided typing into a potentially wrong sheet. The test library stayed at six rows. | **Blocked** before typing |
| 8 | Student, Persian. Choose VLC alone without starting capture. | The small arrow is close to Record. Audio → Choose Source exposed the picker. Clicking System Audio, its chevron and icon did not expose a usable list during the run. The test database contained no saved source. A retry timed out in the automation service. | **Blocked** in the picker |
| 9 | Video editor, English. Locate SRT for the Welcome recording without writing a file. | File advertised Markdown only. The first Export click appeared inert. Refocusing and opening the sheet’s Export menu showed Sheet subtitles (SRT) and Word highlights (ASS). No file was written. | **Verified on retry** |
| 10 | Keyboard-only expert, English. Inspect the system audio permission. | Command-comma opened General. Control-Tab, Tab, Left Arrow and Command-3 produced no visible tab change. The accessibility tree exposed only window controls and menus. Another shortcut timed out in the tool. Escape closed Settings and returned to the sheet. | **Blocked** on keyboard navigation |

## What to fix or reproduce next

### 1 · Make Settings reachable by keyboard

Confirmed in the UI and supported by code. In `rust/desktop/src/settings.rs:781–810,846–878` the window tracks focus and intercepts key input during shortcut recording. The tab strip changes state on click. Give tabs focus, an accessible name and selected state, arrow navigation and a visible focus ring. Keep shortcuts reserved during rebinding. Check both interface directions. A successful test opens Permissions from the keyboard, reads the status and exits with Escape without starting a permission request.

### 2 · Make the chosen recording scope unambiguous

The source submenu is a separate issue from macOS permissions. The production library already showed VLC selected. The sandbox did not reliably reach the app list. In `rust/desktop/src/menus.rs:145–193,219–243,248–275`, System Audio opens a second list containing all apps and individual processes. Check both mouse and keyboard expansion in a frontmost release window. Show the selected app adjacent to Record, increase separation between source selection and starting capture, and show an explicit no-apps state if enumeration fails. Verify choosing VLC leaves the microphone off and never silently switches to all applications.

### 3 · Reproduce stale UI before treating it as a product defect

Run one active window at a time. Compare background and foreground behavior on tag selection, search dismissal, new sheet, export and Settings. Record action, focus, application state and next presented frame separately. Search intentionally waits 170 ms in `rust/desktop/src/organize.rs:521–558`. Recheck after the query settles. A result list still showing all six titles after typing a unique phrase deserves a regression test. Make the active sheet and body caret unambiguous before entering text.

For scrolling, compare Persian and English General with Dictation under identical window sizes and libraries. Capture frame times and missed frames with Instruments on a real trackpad. The old login check alone took roughly 2 ms per redraw. The patched view avoids that and the repeated file/database reads. The test established no before-and-after frame rate. A screenshot cannot measure momentum smoothness.

### 4 · Fix visible language and menu inconsistencies

- `rust/desktop/src/people.rs:456–467` always displays “sections” for English, including “1 sections.” Use singular for one. The issue appeared in both a note and a timed recording.
- `rust/desktop/src/organize.rs:98–104,267–291` right-aligns the English organization pages and builds tag details with Persian words. Localize the summary and move counts close to names. Add a hint about selecting a tag to filter.
- `rust/desktop/src/commands.rs:88–96` exposes Markdown in File while the sheet menu offers SRT and ASS. Provide a common export entry or point File users toward the additional formats.

## Limits

These simulations did not record audio, assess transcription quality, insert into a live browser, change OS permissions or test the actual global shortcut. The test environment could not measure trackpad jitter or reliably distinguish an occluded renderer from a delayed event. No new Bobnevis crash report appeared during the checks. The QA apps were stopped after testing.
