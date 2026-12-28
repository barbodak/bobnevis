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
    fn bn_active_section(ptr: *mut c_void, id: i64, playing: bool);
    fn bn_editor(
        generation: i64,
        text: *const c_char,
        rtl: bool,
        date: *const c_char,
        change: Change,
    ) -> *mut c_void;
    fn bn_editor_palette(ptr: *mut c_void, paper: u32, ink: u32, accent: u32, muted: u32);
    fn bn_today() -> *mut c_char;
    fn bn_free(s: *mut c_char);
    fn bn_sheet_name(ptr: *mut c_void, text: *const c_char);
    fn bn_editor_release(ptr: *mut c_void);
    fn bn_highlight(ptr: *mut c_void, start: usize, end: usize, playing: bool);
}
static SENDER: OnceLock<async_channel::Sender<Event>> = OnceLock::new();
extern "C" fn change(generation: i64, text: *const c_char, offset: isize) {
    let Some(tx) = SENDER.get() else { return };
    let event = if offset == -3 {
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
}
pub struct TextSurface {
    pub view: NativeView,
    paper: u32,
    ptr: NonNull<c_void>,
}
impl Editor {
    pub fn new(app: &Desktop, window: &mut Window, cx: &mut App) -> Result<Self> {
        let _ = SENDER.set(app.events.clone());
        configure_font(&app.db);
        let rtl = app.transcript.as_ref().is_none_or(|t| t.language == "fa");
        let value = app
            .current
            .as_ref()
            .map(|e| e.title.as_str())
            .unwrap_or_else(|| {
                if app.draft_title == app.date_hint {
                    ""
                } else {
                    &app.draft_title
                }
            });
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
        if let Some(selected) = app.current.as_ref() {
            for e in app
                .history
                .iter()
                .rev()
                .filter(|e| e.sheet == selected.sheet)
            {
                let t = app.db.load(e)?;
                let doc = app.db.document(e.id, &t)?;
                let edited = !t.words.is_empty() && Document::from_transcript(&t).body != doc.body;
                let mut labels = String::new();
                if app.tools.show {
                    let speakers = app.db.speakers(e.id, &app.tools.contacts)?;
                    let mut previous = None;
                    for (i, slot) in app.db.word_slots(e.id)?.into_iter().enumerate() {
                        if previous == Some(slot) {
                            continue;
                        }
                        let Some(&(a, b)) = doc.spans.get(i) else {
                            continue;
                        };
                        if b <= a {
                            continue;
                        }
                        previous = Some(slot);
                        let name = speakers
                            .iter()
                            .find(|p| p.slot == slot)
                            .map(|p| p.name.clone())
                            .filter(|n| !n.is_empty())
                            .unwrap_or_else(|| format!("گوینده {}", view::digits(slot + 1)));
                        labels
                            .push_str(&format!("{a}|{slot}|{}\n", name.replace(['\r', '\n'], " ")));
                    }
                }
                let media = !e.path.as_os_str().is_empty();
                let title = CString::new(format!(
                    "{}   ·   {}{}",
                    if i18n::english() && e.recording {
                        "Recording".into()
                    } else if i18n::english() && !media {
                        "Note".into()
                    } else {
                        e.source()
                    },
                    view::digits(&e.created),
                    if media {
                        format!("   ·   {}", view::time(e.duration as f32))
                    } else {
                        String::new()
                    }
                ))?;
                let text = CString::new(doc.body)?;
                let labels = CString::new(labels)?;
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
            title: TextSurface::new(
                app.generation,
                value,
                !i18n::english(),
                Some(&date),
                window,
                cx,
            )?,
            body,
        })
    }
    pub fn refresh_theme(&mut self, cx: &mut App) {
        self.title.refresh_theme(cx);
        self.body.refresh_theme(cx);
    }
    pub fn set_title(&self, title: &str) -> Result<()> {
        let text = CString::new(title)?;
        unsafe { bn_sheet_name(self.title.ptr.as_ptr(), text.as_ptr()) };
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
        unsafe { bn_editor_palette(self.ptr.as_ptr(), p.paper, p.ink, p.accent, p.muted) }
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
unsafe extern "C" {
    fn bn_popup(mode: i32, app: *const c_char, choice: Choice);
}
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
pub fn popup(app: &Desktop, share: bool) {
    let _ = SENDER.set(app.events.clone());
    let id = app
        .source
        .as_ref()
        .map(|s| s.0.as_str())
        .unwrap_or_default();
    if let Ok(key) = CString::new(id) {
        unsafe {
            bn_popup(
                if share { -1 } else { app.mode as i32 },
                key.as_ptr(),
                menu_choice,
            )
        }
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
        fn bn_search(change: Change) -> *mut c_void;
        fn bn_search_release(p: *mut c_void);
    }
    let _ = SENDER.set(app.events.clone());
    unsafe {
        let ptr = NonNull::new(bn_search(change)).context("Search unavailable")?;
        let native = NativeView::new(ptr, window, cx);
        bn_search_release(ptr.as_ptr());
        let view = native?;
        commands::reserve(&view);
        Ok(view)
    }
}

pub fn sidebar(app: &Desktop) -> bool {
    unsafe extern "C" {
        fn bn_sidebar(
            choice: Choice,
            english: bool,
            hidden: bool,
            search: bool,
            muted: u32,
            accent: u32,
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
pub fn languages(language: &str) {
    if let Ok(key) = CString::new(language) {
        unsafe { bn_popup(-2, key.as_ptr(), menu_choice) }
    }
}

#[cfg(target_os = "macos")]
pub fn hide_workspace() {
    unsafe extern "C" {
        fn bn_hide_workspace();
    }
    unsafe { bn_hide_workspace() }
}

unsafe extern "C" {
    fn bn_sheet_menu(sheet: i64, title: *const c_char, choice: Choice);
    fn bn_field(id: i64, value: *const c_char, hint: *const c_char, change: Change) -> *mut c_void;
    fn bn_search_release(p: *mut c_void);
    fn bn_font(name: *const c_char, size: f64, english: bool);
    fn bn_login(action: i32) -> i32;
    fn bn_permission(kind: i32);
    fn bn_restore();
}
pub fn restore() {
    unsafe { bn_restore() }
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
pub fn configure_font(db: &Library) {
    let (family, weight, size) = settings::font_values(db);
    let weight = if family == "Shabnam" && weight == "ExtraLight" {
        "Light".to_owned()
    } else {
        weight
    };
    let name = if family == "Shabnam" && weight == "Regular" {
        family
    } else {
        format!("{family}-{weight}")
    };
    if let Ok(name) = CString::new(name) {
        unsafe {
            bn_font(
                name.as_ptr(),
                size,
                db.preference("ui").ok().flatten().as_deref() == Some("en"),
            )
        }
    }
}
pub fn sheet_menu(e: &Entry) {
    if let Ok(title) = CString::new(e.title.as_str()) {
        unsafe { bn_sheet_menu(e.sheet, title.as_ptr(), menu_choice) }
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
        ))
        .context("Field unavailable")?;
        let native = NativeView::new(ptr, window, cx);
        bn_search_release(ptr.as_ptr());
        let view = native?;
        commands::reserve(&view);
        Ok(view)
    }
}
