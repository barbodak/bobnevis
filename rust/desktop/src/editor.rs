use super::*;
use std::ffi::{CStr, CString, c_char, c_void};
use std::ptr::NonNull;
use std::sync::OnceLock;
type Change = extern "C" fn(i64, *const c_char, isize);
unsafe extern "C" {
    fn bn_section(
        ptr: *mut c_void,
        id: i64,
        title: *const c_char,
        body: *const c_char,
        rtl: bool,
        audio: bool,
        edited: bool,
        labels: *const c_char,
        active: bool,
    );
    fn bn_badges(ptr: *mut c_void, id: i64, labels: *const c_char);
    fn bn_apply_badges(ptr: *mut c_void);
    fn bn_active_section(ptr: *mut c_void, id: i64, playing: bool);
    fn bn_editor(
        generation: i64,
        text: *const c_char,
        rtl: bool,
        date: *const c_char,
        change: Change,
    ) -> *mut c_void;
    fn bn_editor_palette(
        ptr: *mut c_void,
        paper: u32,
        ink: u32,
        accent: u32,
        muted: u32,
        workspace: u32,
        dark: bool,
    );
    fn bn_today() -> *mut c_char;
    fn bn_free(s: *mut c_char);
    fn bn_sheet_name(ptr: *mut c_void, text: *const c_char, animate: bool);
    fn bn_editor_release(ptr: *mut c_void);
    fn bn_highlight(ptr: *mut c_void, start: usize, end: usize, playing: bool);
}
static SENDER: OnceLock<async_channel::Sender<Event>> = OnceLock::new();
extern "C" fn change(generation: i64, text: *const c_char, offset: isize) {
    let Some(tx) = SENDER.get() else { return };
    let event = if offset == -25 {
        Event::PaperScroll(generation)
    } else if offset == -3 {
        Event::FocusBody(generation)
    } else if text.is_null() {
        Event::Seek(generation, offset as u32)
    } else {
        // AppKit provides this UTF-8 buffer only for the duration of this call.
        let value = unsafe { CStr::from_ptr(text) }
            .to_string_lossy()
            .into_owned();
        if offset <= -14 {
            Event::Field(generation, offset, value)
        } else if offset <= -6 {
            let Some((id, data)) = value.split_once('|') else {
                return;
            };
            let Ok(id) = id.parse() else { return };
            Event::Section(generation, id, offset, data.to_owned())
        } else if offset == -5 {
            Event::Search(value)
        } else if offset == -4 {
            Event::Dropped(generation, PathBuf::from(value))
        } else if offset == -2 {
            Event::Title(generation, value)
        } else {
            Event::Edited(generation, value)
        }
    };
    let _ = tx.try_send(event);
}
pub fn today() -> String {
    // Foundation uses the local timezone, Persian calendar and Persian digits.
    unsafe {
        let ptr = bn_today();
        if ptr.is_null() {
            return crate::i18n::tr("برگه جدید").into();
        }
        let date = CStr::from_ptr(ptr).to_string_lossy().into_owned();
        bn_free(ptr);
        date
    }
}
pub struct Editor {
    pub title: TextSurface,
    pub body: TextSurface,
    snapshot: Option<(i64, (u64, i64))>,
    // Keep only turn boundaries. Never decode a lecture again on a visibility change.
    turns: std::collections::BTreeMap<i64, Vec<(usize, i64, u32)>>,
}
pub struct TextSurface {
    pub view: NativeView,
    paper: u32,
    ptr: NonNull<c_void>,
}
impl Desktop {
    // Reuse only unchanged, already typeset pages in this window. Always
    // reload the document model and rebind callbacks to the new selection.
    pub fn restore_recent_editor(&mut self, previous: Option<Editor>) {
        let Ok(revision) = self.db.revision() else {
            self.recent_editors.clear();
            return;
        };
        let current = self.current.as_ref().map(|e| e.id);
        self.recent_editors
            .retain(|v| v.snapshot.is_some_and(|(_, rev)| rev == revision));
        if !self.viewing_work()
            && !self.tools.show
            && let Some(index) = self
                .recent_editors
                .iter()
                .position(|v| v.snapshot.map(|(id, _)| id) == current)
            && let Some(editor) = self.recent_editors.remove(index)
        {
            unsafe extern "C" {
                fn bn_reopen_editor(title: *mut c_void, body: *mut c_void, generation: i64)
                -> bool;
            }
            if unsafe {
                bn_reopen_editor(
                    editor.title.ptr.as_ptr(),
                    editor.body.ptr.as_ptr(),
                    self.generation,
                )
            } {
                self.editor = Some(editor);
            }
        }
        if let Some(editor) = previous
            && let Some((id, rev)) = editor.snapshot
            && rev == revision
            && Some(id) != current
        {
            self.recent_editors.push_front(editor);
            self.recent_editors.truncate(2);
        }
    }
}
impl Editor {
    pub fn new(app: &Desktop, window: &mut Window, cx: &mut App) -> Result<Self> {
        let _ = SENDER.set(app.events.clone());
        let rtl = app.transcript.as_ref().is_none_or(|t| t.language == "fa");
        let value = app
            .current
            .as_ref()
            .map(|e| e.title.as_str())
            .unwrap_or(&app.draft_title);
        let date = CString::new(app.date_hint.as_str())?;
        let body = TextSurface::new(
            app.generation,
            if app.current.is_some() {
                ""
            } else {
                &app.doc.body
            },
            rtl,
            None,
            window,
            cx,
        )?;
        let mut turns = std::collections::BTreeMap::new();
        if let Some(selected) = app.current.as_ref() {
            for e in app
                .history
                .iter()
                .rev()
                .filter(|e| e.sheet == selected.sheet)
            {
                // The selected section is already loaded, including any edits.
                let owned;
                let (t, doc, slots) = if e.id == selected.id
                    && let Some(t) = &app.transcript
                {
                    (t, &app.doc, &app.tools.slots)
                } else {
                    let t = app.db.load(e)?;
                    let doc = app.db.document(e.id, &t)?;
                    owned = (t, doc, app.db.word_slots(e.id)?);
                    (&owned.0, &owned.1, &owned.2)
                };
                let edited = !t.words.is_empty()
                    && app.db.section_features(e.id)?.2
                    && Document::from_transcript(t).body != doc.body;
                let starts = boundaries(slots, doc);
                let labels = if app.tools.show {
                    labels(app, e.id, &starts)?
                } else {
                    CString::default()
                };
                turns.insert(e.id, starts);
                let media = !e.path.as_os_str().is_empty();
                let title = CString::new(format!(
                    "{}\t{}{}\t{}",
                    if i18n::english() && e.recording && e.recording_name.is_none() {
                        "Recording".into()
                    } else if i18n::english() && !media {
                        "Note".into()
                    } else {
                        e.source().replace('\t', " ")
                    },
                    e.created,
                    if media {
                        format!("   ·   {}", view::time(e.duration as f32))
                    } else {
                        String::new()
                    },
                    if e.recording {
                        "mic.fill"
                    } else if media {
                        "waveform"
                    } else {
                        "note.text"
                    }
                ))?;
                let text = CString::new(doc.body.as_str())?;
                unsafe {
                    bn_section(
                        body.ptr.as_ptr(),
                        e.id,
                        title.as_ptr(),
                        text.as_ptr(),
                        e.language == "fa",
                        media && !e.archived,
                        edited,
                        labels.as_ptr(),
                        selected.id == e.id,
                    );
                }
            }
        }
        Ok(Self {
            snapshot: app
                .current
                .as_ref()
                .filter(|_| !app.tools.show)
                .and_then(|e| Some((e.id, app.db.revision().ok()?))),
            title: TextSurface::new(
                app.generation,
                value,
                !i18n::english(),
                Some(&date),
                window,
                cx,
            )?,
            body,
            turns,
        })
    }
    pub fn edited(&mut self, id: i64, doc: &Document) {
        if let Some(starts) = self.turns.get_mut(&id) {
            for (index, _, at) in starts {
                *at = offset(doc, *index);
            }
        }
    }
    pub fn detected(&mut self, id: i64, slots: &[i64], doc: &Document) {
        self.turns.insert(id, boundaries(slots, doc));
    }
    pub fn refresh_theme(&mut self, cx: &mut App) {
        self.title.refresh_theme(cx);
        self.body.refresh_theme(cx);
    }
    pub fn search_backdrop(&self, active: bool) {
        unsafe extern "C" {
            fn bn_editor_search(ptr: *mut c_void, active: bool);
        }
        unsafe {
            bn_editor_search(self.title.ptr.as_ptr(), active);
            bn_editor_search(self.body.ptr.as_ptr(), active);
        }
    }
    pub fn set_title(&self, title: &str, animate: bool) -> Result<()> {
        let text = CString::new(title)?;
        unsafe { bn_sheet_name(self.title.ptr.as_ptr(), text.as_ptr(), animate) };
        Ok(())
    }
}
fn offset(doc: &Document, index: usize) -> u32 {
    doc.spans
        .get(index)
        .filter(|(a, b)| b > a)
        .map_or(u32::MAX, |s| s.0)
}
fn boundaries(slots: &[i64], doc: &Document) -> Vec<(usize, i64, u32)> {
    slots
        .iter()
        .enumerate()
        .filter(|(i, slot)| *i == 0 || slots[*i - 1] != **slot)
        .map(|(i, &slot)| (i, slot, offset(doc, i)))
        .collect()
}
fn labels(app: &Desktop, id: i64, turns: &[(usize, i64, u32)]) -> Result<CString> {
    if turns.is_empty() {
        return Ok(CString::default());
    }
    let speakers = app.db.speakers(id, &app.tools.contacts)?;
    let mut shown = std::collections::HashSet::new();
    let mut raw = String::new();
    for &(_, slot, start) in turns {
        if start == u32::MAX {
            continue;
        }
        let speaker = speakers.iter().find(|s| s.slot == slot);
        let name = speaker
            .map(|s| s.name.clone())
            .filter(|n| !n.is_empty())
            .unwrap_or_else(|| {
                format!(
                    "{} {}",
                    if i18n::english() {
                        "Speaker"
                    } else {
                        "گوینده"
                    },
                    view::digits(slot + 1)
                )
            });
        let linked = speaker
            .and_then(|s| s.person)
            .map(|id| id.to_string())
            .unwrap_or_default();
        let suggested = speaker
            .and_then(|s| s.suggestion)
            .filter(|_| shown.insert(slot))
            .and_then(|id| app.tools.contacts.iter().find(|p| p.id == id))
            .map(|p| format!("{}|{}", p.id, p.name.replace(['\n', '\r', '|'], " ")))
            .unwrap_or_default();
        raw.push_str(&format!(
            "{start}|{slot}|{}|{linked}|{suggested}\n",
            name.replace(['\n', '\r', '|'], " ")
        ));
    }
    Ok(CString::new(raw)?)
}
impl Desktop {
    pub fn refresh_badges(&self, only: Option<i64>) -> Result<()> {
        let Some(editor) = &self.editor else {
            return Ok(());
        };
        let ptr = editor.body.ptr.as_ptr();
        let updates = editor
            .turns
            .iter()
            .filter(|(id, _)| only.is_none_or(|v| v == **id))
            .map(|(&id, turns)| {
                let raw = if self.tools.show {
                    labels(self, id, turns)?
                } else {
                    CString::default()
                };
                Ok((id, raw))
            })
            .collect::<Result<Vec<_>>>()?;
        // Each string is copied synchronously. Finish all sections in one layout pass.
        unsafe {
            for (id, raw) in updates {
                bn_badges(ptr, id, raw.as_ptr())
            }
            bn_apply_badges(ptr)
        }
        Ok(())
    }
}
impl TextSurface {
    fn new(
        generation: i64,
        value: &str,
        rtl: bool,
        date: Option<&CString>,
        window: &mut Window,
        cx: &mut App,
    ) -> Result<Self> {
        let text = CString::new(value)?;
        // The returned NSScrollView is retained until GPUI takes its own reference.
        unsafe {
            let ptr = NonNull::new(bn_editor(
                generation,
                text.as_ptr(),
                rtl,
                date.map_or(std::ptr::null(), |v| v.as_ptr()),
                change,
            ))
            .context(crate::i18n::tr("ویرایشگر در دسترس نیست"))?;
            let result = NativeView::new(ptr, window, cx);
            bn_editor_release(ptr.as_ptr());
            let view = result?;
            commands::reserve(&view);
            Ok(Self {
                view,
                ptr,
                paper: 0,
            })
        }
    }
    pub fn refresh_theme(&mut self, cx: &mut App) {
        let p = palette();
        if self.paper == p.paper {
            return;
        }
        self.paper = p.paper;
        self.view.set_background(rgb(p.paper), cx);
        unsafe {
            bn_editor_palette(
                self.ptr.as_ptr(),
                p.paper,
                p.ink,
                p.accent,
                p.muted,
                p.bg,
                theme::dark(),
            )
        }
    }
    pub fn paper_offset(&self) -> (f32, bool) {
        unsafe extern "C" {
            fn bn_page_offset(ptr: *mut c_void, bottom: *mut bool) -> f64;
        }
        let mut bottom = true;
        let y = unsafe { bn_page_offset(self.ptr.as_ptr(), &mut bottom) };
        (y as f32, bottom)
    }
    pub fn paper_inset(
        &self,
        heading: &Self,
        height: f32,
        bottom: f32,
        gutter: f32,
        top: f32,
        preview: f32,
    ) {
        unsafe extern "C" {
            fn bn_page_inset(
                ptr: *mut c_void,
                heading: *mut c_void,
                height: f64,
                bottom: f64,
                gutter: f64,
                top: f64,
                preview: f64,
            );
        }
        unsafe {
            bn_page_inset(
                self.ptr.as_ptr(),
                heading.ptr.as_ptr(),
                height.into(),
                bottom.into(),
                gutter.into(),
                top.into(),
                preview.into(),
            )
        }
    }
    pub fn size_for_first_layout(&self, width: f32, height: f32) {
        unsafe extern "C" {
            fn bn_first_layout(ptr: *mut c_void, width: f64, height: f64);
        }
        unsafe { bn_first_layout(self.ptr.as_ptr(), width.into(), height.into()) }
    }
    pub fn paper_height(&self) -> f32 {
        unsafe extern "C" {
            fn bn_paper_height(ptr: *mut c_void) -> f64;
        }
        unsafe { bn_paper_height(self.ptr.as_ptr()) as f32 }
    }
    pub fn preview_bottom(&self) -> f32 {
        unsafe extern "C" {
            fn bn_preview_bottom(ptr: *mut c_void) -> f64;
        }
        unsafe { bn_preview_bottom(self.ptr.as_ptr()) as f32 }
    }
    pub fn jump_to_end(&self) {
        unsafe extern "C" {
            fn bn_page_end(ptr: *mut c_void);
        }
        unsafe { bn_page_end(self.ptr.as_ptr()) }
    }
    pub fn paper_wheel(&self, delta: f32) {
        unsafe extern "C" {
            fn bn_page_wheel(ptr: *mut c_void, delta: f64);
        }
        unsafe { bn_page_wheel(self.ptr.as_ptr(), delta.into()) }
    }
    pub fn read_position(&self) -> Option<f64> {
        unsafe extern "C" {
            fn bn_read_position(ptr: *mut c_void) -> f64;
        }
        let y = unsafe { bn_read_position(self.ptr.as_ptr()) };
        (y >= 0.).then_some(y)
    }
    pub fn restore_position(&self, y: f64) {
        unsafe extern "C" {
            fn bn_restore_position(ptr: *mut c_void, y: f64);
        }
        unsafe { bn_restore_position(self.ptr.as_ptr(), y) }
    }
    pub fn active(&self, id: i64, playing: bool) {
        unsafe { bn_active_section(self.ptr.as_ptr(), id, playing) }
    }
    pub fn highlight(&self, range: Option<(u32, u32)>, playing: bool) {
        let (a, b) = range.unwrap_or_default();
        // self.view retains the AppKit view on the UI thread.
        unsafe { bn_highlight(self.ptr.as_ptr(), a as usize, b as usize, playing) }
    }
}

type Choice = extern "C" fn(i32, *const c_char, *const c_char);
extern "C" fn menu_choice(mode: i32, id: *const c_char, name: *const c_char) {
    let Some(tx) = SENDER.get() else { return };
    if id.is_null() || name.is_null() {
        return;
    }
    // AppKit only borrows these strings during its action callback.
    let copy = |ptr| {
        unsafe { CStr::from_ptr(ptr) }
            .to_string_lossy()
            .into_owned()
    };
    let _ = tx.try_send(Event::Menu(mode, copy(id), copy(name)));
}
pub fn audio_apps() -> Vec<(String, String)> {
    unsafe extern "C" {
        fn bn_audio_apps() -> *mut c_char;
    }
    unsafe {
        let p = bn_audio_apps();
        if p.is_null() {
            return Vec::new();
        }
        let rows = CStr::from_ptr(p)
            .to_string_lossy()
            .lines()
            .filter_map(|s| s.split_once('\t'))
            .map(|(id, name)| (id.to_string(), name.to_string()))
            .collect();
        bn_free(p);
        rows
    }
}
pub fn accessible() -> bool {
    unsafe extern "C" {
        fn bn_accessible() -> bool;
    }
    unsafe { bn_accessible() }
}
impl Editor {
    pub fn insert(&self, value: &str) -> bool {
        unsafe extern "C" {
            fn bn_type_in_sheet(ptr: *mut c_void, text: *const c_char) -> bool;
        }
        CString::new(value)
            .is_ok_and(|s| unsafe { bn_type_in_sheet(self.body.ptr.as_ptr(), s.as_ptr()) })
    }
}

pub fn search(app: &Desktop, window: &mut Window, cx: &mut App) -> Result<NativeView> {
    unsafe extern "C" {
        fn bn_search(change: Change, paper: u32, ink: u32, muted: u32) -> *mut c_void;
        fn bn_search_release(p: *mut c_void);
    }
    let _ = SENDER.set(app.events.clone());
    unsafe {
        let ptr = NonNull::new(bn_search(
            change,
            palette().paper,
            palette().ink,
            palette().muted,
        ))
        .context("Search unavailable")?;
        let native = NativeView::new(ptr, window, cx);
        bn_search_release(ptr.as_ptr());
        let view = native?;
        view.set_background(rgb(palette().paper), cx);
        commands::reserve(&view);
        Ok(view)
    }
}

pub fn sidebar(app: &Desktop, width: f32, frost: f32) -> bool {
    unsafe extern "C" {
        fn bn_sidebar(
            choice: Choice,
            english: bool,
            hidden: bool,
            search: bool,
            muted: u32,
            accent: u32,
            width: f64,
            frost: f64,
            dark: bool,
        ) -> bool;
    }
    if SENDER.get().is_none() {
        let _ = SENDER.set(app.events.clone());
    }
    unsafe {
        bn_sidebar(
            menu_choice,
            i18n::english(),
            app.org.hidden,
            app.org.search.is_some(),
            palette().muted,
            palette().accent,
            width.into(),
            frost.into(),
            theme::dark(),
        )
    }
}
pub fn install_status(events: async_channel::Sender<Event>) -> bool {
    unsafe extern "C" {
        fn bn_status(choice: Choice) -> bool;
    }
    let _ = SENDER.set(events);
    unsafe { bn_status(menu_choice) }
}
pub fn status_state(recording: bool, speaking: bool, busy: bool) {
    unsafe extern "C" {
        fn bn_status_state(recording: bool, speaking: bool, busy: bool);
    }
    unsafe { bn_status_state(recording, speaking, busy) }
}
pub fn source_running(id: &str) -> bool {
    unsafe extern "C" {
        fn bn_source_running(id: *const c_char) -> bool;
    }
    CString::new(id).is_ok_and(|value| unsafe { bn_source_running(value.as_ptr()) })
}
#[cfg(target_os = "macos")]
pub fn hide_workspace() {
    unsafe extern "C" {
        fn bn_hide_workspace();
    }
    unsafe { bn_hide_workspace() }
}

unsafe extern "C" {
    fn bn_field(
        id: i64,
        value: *const c_char,
        hint: *const c_char,
        change: Change,
        paper: u32,
        ink: u32,
        muted: u32,
    ) -> *mut c_void;
    fn bn_search_release(p: *mut c_void);
    fn bn_font(name: *const c_char, size: f64, english: bool);
    fn bn_login(action: i32) -> i32;
    fn bn_permission(kind: i32);
    fn bn_permission_status(kind: i32) -> i32;
    fn bn_reduce_motion() -> bool;
    fn bn_restore();
}
pub fn restore() {
    unsafe { bn_restore() }
}
pub fn permissions() -> [i32; 3] {
    [1, 2, 3].map(|kind| unsafe { bn_permission_status(kind) })
}
pub fn borderless_panel(window: &Window) {
    use raw_window_handle::{HasWindowHandle, RawWindowHandle};
    unsafe extern "C" {
        fn bn_borderless_panel(view: *mut c_void);
    }
    if let Ok(handle) = HasWindowHandle::window_handle(window)
        && let RawWindowHandle::AppKit(raw) = handle.as_raw()
    {
        unsafe { bn_borderless_panel(raw.ns_view.as_ptr()) }
    }
}

pub fn reduce_motion() -> bool {
    unsafe { bn_reduce_motion() }
}
pub fn permission(kind: i32) {
    if std::env::var_os("BOBNEVIS_PREVIEW").is_none() {
        unsafe { bn_permission(kind) }
    }
}
pub fn login(action: i32) -> i32 {
    if std::env::var_os("BOBNEVIS_PREVIEW").is_some() {
        return 0;
    }
    unsafe { bn_login(action) }
}
pub fn load_font(data: &'static [u8]) {
    unsafe extern "C" {
        fn bn_load_font(bytes: *const u8, len: usize);
    }
    unsafe { bn_load_font(data.as_ptr(), data.len()) }
}

pub fn configure_font(db: &Library) {
    let style = settings::TranscriptStyle::read(db);
    let name = format!("IBMPlexSansArabic-{}", style.weight);
    if let Ok(name) = CString::new(name) {
        unsafe {
            bn_font(
                name.as_ptr(),
                style.size.into(),
                db.preference("ui").ok().flatten().as_deref() == Some("en"),
            )
        }
    }
}
pub fn field(app: &Desktop, window: &mut Window, cx: &mut App) -> Result<NativeView> {
    let _ = SENDER.set(app.events.clone());
    let hint = CString::new(match app.tools.edit {
        Edit::Tags => crate::i18n::tr("جست‌وجو یا افزودن برچسب…"),
        Edit::Speaker(_) => crate::i18n::tr("نام یا جست‌وجوی مخاطب…"),
        _ => crate::i18n::tr("نام…"),
    })?;
    let value = CString::new(app.tools.query.as_str())?;
    unsafe {
        let ptr = NonNull::new(bn_field(
            app.tools.serial,
            value.as_ptr(),
            hint.as_ptr(),
            change,
            palette().paper,
            palette().ink,
            palette().muted,
        ))
        .context("Field unavailable")?;
        let native = NativeView::new(ptr, window, cx);
        bn_search_release(ptr.as_ptr());
        let view = native?;
        view.set_background(rgb(palette().paper), cx);
        commands::reserve(&view);
        Ok(view)
    }
}
