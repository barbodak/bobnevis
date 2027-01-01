#![cfg_attr(target_os = "windows", windows_subsystem = "windows")]
mod binding;
mod commands;
#[cfg(target_os = "macos")]
mod editor;
mod i18n;
mod icons;
mod imports;
use imports::{FileJob, Target};
mod menus;
#[cfg(windows)]
mod windows;
use bobnevis_core::document::Document;
mod organize;
mod people;
mod background;
mod recovery;
mod timeline;
use people::Edit;
mod live;
mod pip;
mod platform;
mod settings;
mod sound;
mod theme;
mod view;
mod voice;
use organize::{Organize, Pane};
use theme::{Appearance, palette};

use anyhow::{Context as _, Result};
use bobnevis_core::{
    Engine, Transcript, audio,
    library::{Entry, Library},
    models_dir,
};
use global_hotkey::{
    GlobalHotKeyEvent, GlobalHotKeyManager, HotKeyState,
    hotkey::{Code, HotKey, Modifiers},
};
use gpui::{Context, prelude::*, *};
use sound::{Microphone, Player};
use std::{
    path::PathBuf,
    sync::{Arc, Mutex, mpsc},
    time::Duration,
};

const PAGE: usize = 66;
fn is_video(path: &std::path::Path) -> bool {
    path.extension()
        .and_then(|e| e.to_str())
        .is_some_and(|ext| {
            matches!(
                ext.to_ascii_lowercase().as_str(),
                "mp4" | "mov" | "m4v" | "webm" | "mkv" | "avi"
            )
        })
}
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
#[repr(i32)]
enum Mode {
    Unset = 0,
    Microphone = 1,
    System = 2,
    Both = 3,
}
impl Mode {
    fn from_number(value: i32) -> Self {
        match value {
            1 => Self::Microphone,
            2 => Self::System,
            3 => Self::Both,
            _ => Self::Unset,
        }
    }
    fn icon(self) -> &'static str {
        match self {
            Self::Microphone => "mic",
            Self::Both => "wave",
            _ => "speaker",
        }
    }
}
enum Event {
    #[cfg(target_os = "macos")]
    Detected(i64, Result<()>),
    Suggestions(i64, Result<bobnevis_core::title::Suggestions>),
    Menu(i32, String, String),
    Edited(i64, String),
    #[cfg(target_os = "macos")]
    Section(i64, i64, isize, String),
    #[cfg(target_os = "macos")]
    Title(i64, String),
    #[cfg(target_os = "macos")]
    PaperScroll(i64),
    #[cfg(target_os = "macos")]
    FocusBody(i64),
    #[cfg(target_os = "macos")]
    Dropped(i64, PathBuf),
    Seek(i64, u32),
    #[cfg(target_os = "macos")]
    Search(String),
    #[cfg(target_os = "macos")]
    Field(i64, isize, String),
    Shortcut(u32, bool, std::time::Instant),
    EscapeVoice,
    VoicePreview(u64, bobnevis_core::SpeechLanguage, String, String),
    Recording(PathBuf),
    Live(std::time::Instant, bobnevis_core::SpeechLanguage, Option<(String, String)>),
    Level(std::time::Instant, f32),
    Saved(Result<PathBuf>),
    Loaded(Result<(Entry, Transcript)>),
    Dictated(u64, Result<String>),

    Progress(f64, String, Option<f64>),
}
struct Capture {
    path: Option<PathBuf>,
    target: Target,
    language: String,
    limit: u64,
}
struct Desktop {
    capture: Option<Capture>,
    menu: Option<Entity<menus::Popup>>,
    appearance: Appearance,
    typeface: settings::TranscriptStyle,
    doc: Document,
    generation: i64,
    #[cfg(target_os = "macos")]
    editor: Option<editor::Editor>,
    #[cfg(target_os = "macos")]
    recent_editors: std::collections::VecDeque<editor::Editor>,
    org: Organize,
    tools: people::Tools,
    background: background::Background,
    progress: Option<timeline::Progress>,
    progress_animating: bool,
    file: Option<FileJob>,
    queue: std::collections::VecDeque<FileJob>,
    retry_owned: bool,
    retry_generation: Option<i64>,
    root: PathBuf,
    db: Library,
    history: Vec<Entry>,
    current: Option<Entry>,
    transcript: Option<Transcript>,
    order: Vec<usize>,
    #[cfg(target_os = "macos")]
    other: Option<(i64, Document)>,
    #[cfg(target_os = "macos")]
    scroll_y: Option<f64>,
    paper_scroll: ScrollHandle,
    page: usize,
    state: String,
    busy: bool,
    mode: Mode,
    resident: bool,
    missing_source: bool,
    denied: Option<i32>,
    failed: Vec<FileJob>,
    live: Option<live::Live>,
    live_preview: bool,
    resume: std::collections::VecDeque<PathBuf>,
    recording_since: Option<std::time::Instant>,
    record_key_down: bool,
    limit_secs: u64,
    language: String,
    draft_title: String,
    #[cfg(target_os = "macos")]
    date_hint: String,
    focus_picker: bool,
    focus_editor: bool,
    source: Option<(String, String)>,
    pending: Vec<bobnevis_core::library::Recovery>,
    dropped: Option<Vec<PathBuf>>,

    engine: Arc<Mutex<Option<Engine>>>,
    events: async_channel::Sender<Event>,
    mic: Option<Microphone>,
    stop: Option<mpsc::Sender<()>>,
    player: Option<Player>,
    clock: u64,
    binding: HotKey,
    hotkeys: Option<GlobalHotKeyManager>,
    voice: voice::Voice,
    retry: Option<PathBuf>,
}
fn data_dir() -> Result<PathBuf> {
    if let Some(path) = std::env::var_os("BOBNEVIS_DATA") {
        return Ok(path.into());
    }
    #[cfg(target_os = "macos")]
    let path = PathBuf::from(std::env::var_os("HOME").context("Missing home folder")?)
        .join("Library/Application Support/Bobnevis Rust");
    #[cfg(target_os = "windows")]
    let path =
        PathBuf::from(std::env::var_os("LOCALAPPDATA").context("Missing local data folder")?)
            .join("Bobnevis Rust");
    #[cfg(not(any(target_os = "macos", target_os = "windows")))]
    let path = std::env::var_os("XDG_DATA_HOME")
        .map(PathBuf::from)
        .unwrap_or_else(|| {
            std::env::home_dir()
                .unwrap_or_default()
                .join(".local/share")
        })
        .join("bobnevis-rust");
    Ok(path)
}
fn shortcuts(events: async_channel::Sender<Event>, key: HotKey) -> Result<GlobalHotKeyManager> {
    #[cfg(target_os = "linux")]
    anyhow::ensure!(
        std::env::var_os("WAYLAND_DISPLAY").is_none(),
        "Use the in-app button on Wayland"
    );
    let manager = GlobalHotKeyManager::new()?;
    manager.register(key)?;
    GlobalHotKeyEvent::set_event_handler(Some(move |e: GlobalHotKeyEvent| {
        if e.id == voice::escape_key().id() {
            if e.state == HotKeyState::Pressed {
                let _ = events.try_send(Event::EscapeVoice);
            }
        } else {
            let _ = events.try_send(Event::Shortcut(
                e.id,
                e.state == HotKeyState::Pressed,
                std::time::Instant::now(),
            ));
        }
    }));
    Ok(manager)
}
fn recognize<T>(
    engine: Arc<Mutex<Option<Engine>>>,
    action: impl FnOnce(&mut Engine) -> Result<T>,
) -> Result<T> {
    let mut slot = engine.lock().unwrap_or_else(|mut error| {
        **error.get_mut() = None;
        engine.clear_poison();
        error.into_inner()
    });
    if slot.is_none() {
        *slot = Some(Engine::load(models_dir())?);
    }
    match std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| action(slot.as_mut().unwrap()))) {
        Ok(result) => result,
        Err(_) => {
            *slot = None;
            anyhow::bail!("Speech processing stopped unexpectedly. Please retry.")
        }
    }
}

impl Desktop {
    fn new(root: PathBuf, db: Library, cx: &mut Context<Self>) -> Self {
        let (events, rx) = async_channel::unbounded();
        cx.spawn(async move |this, cx| {
            while let Ok(event) = rx.recv().await {
                if this
                    .update(cx, |app, cx| {
                        #[cfg(target_os = "macos")]
                        if let Event::PaperScroll(generation) = &event {
                            if *generation == app.generation {
                                cx.notify()
                            }
                            return;
                        }
                        let offscreen = matches!(event, Event::Level(..) | Event::Live(..))
                            && !app.viewing_capture()
                            || matches!(event, Event::Progress(..)) && !app.viewing_work();
                        if let Err(e) = app.receive(event, cx) {
                            app.state = format!("{e:#}");
                        }
                        if offscreen {
                            return;
                        }
                        cx.notify();
                    })
                    .is_err()
                {
                    break;
                }
            }
        })
        .detach();
        let binding = db
            .preference("binding")
            .ok()
            .flatten()
            .and_then(|v| v.parse().ok())
            .filter(binding::allowed)
            .unwrap_or_else(binding::default_key);
        let hotkeys = if std::env::var_os("BOBNEVIS_PREVIEW").is_some()
            || db.preference("trigger").ok().flatten().as_deref() == Some("off")
        {
            None
        } else {
            shortcuts(events.clone(), binding).ok()
        };
        let history = db.recent().unwrap_or_default();
        let source = db.preference("source").ok().flatten().and_then(|v| {
            let (id, name) = v.split_once('\t')?;
            Some((id.to_owned(), name.to_owned()))
        });
        #[cfg(target_os = "linux")]
        let mode = Mode::Microphone;
        #[cfg(not(target_os = "linux"))]
        let mode = db
            .preference("capture_mode")
            .ok()
            .flatten()
            .and_then(|v| v.parse().ok())
            .map(Mode::from_number)
            .unwrap_or(if source.is_some() {
                Mode::System
            } else {
                Mode::Microphone
            });
        let pending = db.recoveries().unwrap_or_default();
        let mut app = Self {
            tools: people::Tools::default(),
            background: Default::default(),
            progress: None,
            progress_animating: false,
            file: None,
            queue: Default::default(),
            typeface: settings::TranscriptStyle::read(&db),
            appearance: Appearance::from_pref(db.preference("appearance").ok().flatten()),
            doc: Document::default(),
            generation: 0,
            menu: None,
            #[cfg(target_os = "macos")]
            editor: None,
            #[cfg(target_os = "macos")]
            recent_editors: Default::default(),
            org: Organize::new(&db, cx),
            voice: voice::Voice::new(&db),
            resident: false,
            missing_source: false,
            denied: None,
            failed: vec![],
            live: None,
            live_preview: db.preference("live_preview").ok().flatten().as_deref() != Some("off"),
            resume: Default::default(),
            capture: None,
            recording_since: None,
            record_key_down: false,
            limit_secs: db
                .preference("duration")
                .ok()
                .flatten()
                .and_then(|v| v.parse().ok())
                .filter(|v| matches!(v, 3600 | 7200 | 14400 | 0))
                .unwrap_or(7200),
            language: db
                .preference("language")
                .ok()
                .flatten()
                .unwrap_or("auto".into()),
            retry_owned: false,
            retry_generation: None,
            root,
            db,
            history,
            current: None,
            transcript: None,
            order: vec![],
            #[cfg(target_os = "macos")]
            other: None,
            #[cfg(target_os = "macos")]
            scroll_y: None,
            paper_scroll: ScrollHandle::new(),
            page: 0,
            state: String::new(),
            busy: false,
            mode,
            draft_title: String::new(),
            #[cfg(target_os = "macos")]
            date_hint: editor::today(),
            focus_picker: false,
            focus_editor: false,
            source,
            pending,
            dropped: None,

            engine: Default::default(),
            events,
            mic: None,
            stop: None,
            player: None,
            clock: 0,
            binding,
            hotkeys,

            retry: None,
        };
        let _ = app.reload_people();
        if let Some(entry) = app.history.first().cloned() {
            if let Ok(t) = app.db.load(&entry) {
                app.show(entry, t);
            }
        }
        if let Some(path) = std::env::args_os()
            .nth(1)
            .map(PathBuf::from)
            .filter(|p| p.is_file())
        {
            app.enqueue(&[path]);
        }
        if std::env::var_os("BOBNEVIS_PREVIEW").is_none() {
            for path in app.db.pending().unwrap_or_default().iter().rev() {
                // The exclusive library lock is already held. A process using
                // the previous PID after a restart is not the previous owner.
                if let Ok(Some((_, _, _, false))) = app.db.capture_info(path) {
                    app.resume.push_back(path.clone());
                }
            }
            app.next_file()
        }
        app.start_background(cx);
        app
    }
    fn receive(&mut self, event: Event, cx: &mut Context<Self>) -> Result<()> {
        match event {
            #[cfg(target_os = "macos")]
            Event::Dropped(generation, path) => {
                if generation == self.generation {
                    self.drop_files(&[path]);
                }
            }
            #[cfg(target_os = "macos")]
            Event::Search(value) => self.search(value, cx),
            #[cfg(target_os = "macos")]
            Event::Field(serial, action, value) => {
                if serial == 0 && self.org.palette_open {
                    self.search_key(action, cx);
                } else if serial == self.tools.serial && self.tools.edit != Edit::Closed {
                    self.tools.query = value;
                    match action {
                        -15 => self.submit_edit()?,
                        -16 => self.close_edit(),
                        _ => {}
                    }
                }
            }
            Event::Menu(code, key, name) => match code {
                14 => {
                    if let Some(text) = self
                        .voice
                        .last
                        .clone()
                        .or_else(|| self.db.dictations(0).ok()?.first().map(|v| v.2.clone()))
                    {
                        if platform::insert(platform::target(), &text)
                            == platform::Insertion::Failed
                        {
                            cx.write_to_clipboard(ClipboardItem::new_string(text));
                            self.state = crate::i18n::tr("متن کپی شد").into();
                        }
                    }
                }
                20 | 22 if !self.dictating() && (code != 22 || !self.active()) => {
                    let sheet: i64 = key.parse()?;
                    if !self.history.iter().any(|e| e.id == sheet) {
                        return Ok(());
                    }
                    let active = self.current.as_ref().is_some_and(|e| e.sheet == sheet);
                    if code == 22 {
                        if active {
                            self.player = None;
                        }
                        anyhow::ensure!(
                            !self.db.has_capture_for(sheet)?,
                            "Recover pending recordings first"
                        );
                        #[cfg(target_os = "macos")]
                        for e in self.history.iter().filter(|e| {
                            e.sheet == sheet && e.recording && !e.archived && e.path.exists()
                        }) {
                            self.db.archive_recording(
                                e.id,
                                &self.root.join("captures"),
                                platform::trash,
                            )?;
                        }
                        self.db.delete_sheet(sheet)?;
                        self.background.suggestions.remove(&sheet);
                        self.background.requested_titles.remove(&sheet);
                        self.refresh()?;
                        if active {
                            if let Some(e) = self.history.first().cloned() {
                                self.select(e)
                            } else {
                                self.new_sheet()
                            }
                        }
                    } else {
                        let title = name.trim().to_owned();
                        if !title.is_empty() {
                            self.rename_sheet(sheet, &title)?;
                        }
                    }
                }
                1..=3 if !self.active() => {
                    let mode = Mode::from_number(code);
                    if mode != Mode::Microphone {
                        self.db.remember("source", &format!("{key}\t{name}"))?;
                        self.source = Some((key, name));
                    }
                    self.db.remember("capture_mode", &code.to_string())?;
                    self.mode = mode;
                    self.missing_source = false;
                    self.state.clear();
                }
                11 => self.dictate(false, cx),
                13 if !self.in_progress() => cx.quit(),
                #[cfg(target_os = "macos")]
                15 => {
                    self.org.hidden = !self.org.hidden;
                    if self.org.hidden {
                        self.clear_search();
                    }
                }
                10 | 12 | 13 | 16 => {
                    if code == 13 {
                        self.state =
                            crate::i18n::tr("پیش از خروج کامل، ضبط یا پردازش را به پایان برسانید.")
                                .into();
                    }
                    cx.defer(move |cx| {
                        cx.activate(true);
                        if let Some(main) =
                            cx.windows().iter().find_map(|w| w.downcast::<Desktop>())
                        {
                            let _ = main.update(cx, |app, w, cx| {
                                w.activate_window();
                                if code == 12 {
                                    app.settings(w, cx)
                                }
                                #[cfg(target_os = "macos")]
                                if code == 16 {
                                    app.toggle_search(w, cx)
                                }
                            });
                        }
                    });
                }
                9 => {
                    if let Some(e) = &self.current {
                        let text = self.sheet_timed(e.sheet)?;
                        cx.write_to_clipboard(ClipboardItem::new_string(text));
                        self.state = i18n::tr("متن کپی شد").into();
                    }
                }
                4 => self.export(cx),
                6 => self.save_file("srt", false, cx),
                8 => self.save_file("ass", false, cx),
                5 => {
                    if let Some(e) = &self.current {
                        cx.write_to_clipboard(ClipboardItem::new_string(
                            self.db.sheet_text(e.sheet)?,
                        ));
                    }
                    self.state = crate::i18n::tr("متن کپی شد").into();
                }
                _ => {}
            },
            #[cfg(target_os = "macos")]
            Event::PaperScroll(_) => {}
            #[cfg(target_os = "macos")]
            Event::FocusBody(generation) => {
                if self.generation == generation {
                    self.focus_editor = true;
                }
            }
            #[cfg(target_os = "macos")]
            Event::Title(generation, title) => {
                if self.generation != generation {
                    return Ok(());
                }
                if let Some(entry) = &mut self.current {
                    let title = if title.is_empty() { self.date_hint.clone() } else { title };
                    if entry.title != title {
                        self.db.rename(entry.sheet, &title)?;
                        self.background.requested_titles.remove(&entry.sheet);
                        entry.title = title.clone();
                        for item in self
                            .history
                            .iter_mut()
                            .filter(|item| item.sheet == entry.sheet)
                        {
                            item.title = title.clone();
                            item.age = 0;
                            item.modified = std::time::SystemTime::now()
                                .duration_since(std::time::UNIX_EPOCH)
                                .unwrap_or_default()
                                .as_secs() as i64;
                        }
                    }
                } else {
                    self.draft_name(title)?;
                }
            }
            #[cfg(target_os = "macos")]
            Event::Section(generation, id, action, data) => {
                if self.generation != generation {
                    return Ok(());
                }
                let Some(e) = self
                    .history
                    .iter()
                    .find(|e| e.id == id && Some(e.sheet) == self.current.as_ref().map(|c| c.sheet))
                    .cloned()
                else {
                    return Ok(());
                };
                if action == -6 {
                    if self.current.as_ref().is_some_and(|c| c.id == id) {
                        return self.receive(Event::Edited(generation, data), cx);
                    }
                    if self.other.as_ref().is_none_or(|(n, _)| *n != id) {
                        self.other = Some((id, self.db.document(id, &self.db.load(&e)?)?));
                    }
                    let doc = &mut self.other.as_mut().unwrap().1;
                    doc.replace(data);
                    if let Some(editor) = &mut self.editor {
                        editor.edited(id, doc);
                    }
                    self.db.write_document(id, doc)?;
                    self.background.edited(e.sheet);
                    if let Some(item) = self.history.iter_mut().find(|it| it.id == e.sheet) {
                        item.age = 0;
                        item.excerpt = doc
                            .body
                            .chars()
                            .take(100)
                            .collect::<String>()
                            .replace(['\n', '\r'], " ");
                    }
                    return Ok(());
                }
                if action == -13 {
                    let mut parts = data.split('|');
                    if let (Some(slot), Some(person), Some(choice)) = (parts.next(), parts.next(), parts.next()) {
                        self.respond_to_speaker(id, slot.parse()?, person.parse()?, choice=="1")?;
                    }
                    return Ok(());
                }
                if action == -8 {
                    if let Some((x, y)) = data.split_once(',') {
                        self.section_menu(id, point(px(x.parse()?), px(y.parse()?)), cx)
                    }
                    return Ok(());
                }
                if self.current.as_ref().is_none_or(|c| c.id != id) {
                    let t = self.db.load(&e)?;
                    self.doc = self.db.document(id, &t)?;
                    self.player = None;
                    self.current = Some(e);
                    self.set_transcript(t);
                    self.close_edit();
                    self.reload_people()?;
                }
                match action {
                    -7 => self.play(None, cx)?,
                    -9 => {
                        let slot = data.parse()?;
                        self.close_edit();
                        self.tools.edit = Edit::Speaker(slot);
                        self.focus_picker = true;
                    }
                    -10 => self.receive(Event::Seek(generation, data.parse()?), cx)?,
                    -12 => self.save_file("srt", true, cx),
                    _ => {}
                }
            }
            Event::Edited(generation, text) => {
                if generation != self.generation {
                    return Ok(());
                }
                self.doc.replace(text);
                if let Some(e) = &mut self.current {
                    #[cfg(target_os = "macos")]
                    if let Some(editor) = &mut self.editor {
                        editor.edited(e.id, &self.doc);
                    }
                    if let Some(title) = self.db.write_document(e.id, &self.doc)? {
                        #[cfg(target_os = "macos")]
                        if let Some(editor) = &self.editor {
                            editor.set_title(&title, false)?;
                        }
                        e.title = title.clone();
                        if let Some(item) = self.history.iter_mut().find(|item| item.id == e.id) {
                            item.title = title
                        }
                    }
                    if let Some(item) = self.history.iter_mut().find(|item| item.id == e.sheet) {
                        item.age = 0;
                        item.modified = std::time::SystemTime::now()
                            .duration_since(std::time::UNIX_EPOCH)
                            .unwrap_or_default()
                            .as_secs() as i64;
                        item.excerpt = self
                            .doc
                            .body
                            .chars()
                            .take(100)
                            .collect::<String>()
                            .replace(['\n', '\r'], " ");
                    }
                    if e.path.as_os_str().is_empty()
                        && (self.doc.body.trim().is_empty()
                            || !self.history.iter().any(|item| item.id == e.id))
                    {
                        self.history = self.db.recent()?;
                    }
                } else if !self.doc.body.trim().is_empty() {
                    let mut entry = self
                        .db
                        .create_note_named(&self.doc.body, &self.draft_title)?;
                    self.commit_draft_tags(&mut entry)?;
                    #[cfg(target_os = "macos")]
                    if self.draft_title.is_empty() && let Some(editor) = &self.editor {
                        editor.set_title(&entry.title, false)?;
                    }
                    self.draft_title.clear();
                    self.transcript = Some(self.db.load(&entry)?);
                    let recording = self.viewing_capture();
                    self.bind_draft(self.generation, entry.sheet);
                    if recording {
                        self.save_capture_target()?
                    }
                    self.current = Some(entry);
                    self.history = self.db.recent()?;
                }
                if let Some(e) = &self.current {
                    self.background.edited(e.sheet);
                }
            }
            Event::Seek(generation, offset) => {
                if self.generation == generation
                    && !self.current.as_ref().is_some_and(|e| e.archived)
                {
                    if let Some(i) = self
                        .doc
                        .word_at(offset)
                        .or_else(|| self.doc.word_at(offset.saturating_sub(1)))
                        .or_else(|| {
                            self.doc
                                .spans
                                .iter()
                                .enumerate()
                                .filter(|(_, r)| r.1 > r.0)
                                .min_by_key(|(_, r)| r.0.abs_diff(offset))
                                .map(|(i, _)| i)
                        })
                    {
                        if let Some(w) = self.transcript.as_ref().and_then(|t| t.words.get(i)) {
                            self.play(Some(w.start), cx)?;
                        }
                    }
                }
            }
            Event::Shortcut(id, pressed, when) => {
                if self.hotkeys.is_some() && self.binding.id() == id {
                    self.shortcut(pressed, when, cx)
                }
            }
            Event::EscapeVoice => self.cancel_voice(cx),
            Event::VoicePreview(token, lang, text, partial) => {
                self.voice_preview(token, lang, text, partial)
            }
            #[cfg(target_os = "macos")]
            Event::Detected(id, result) => self.speakers_ready(id, result)?,
            Event::Suggestions(sheet, result) => self.suggestions_ready(sheet, result)?,
            Event::Level(id, v) => {
                if let Some(l) = &mut self.live
                    && id == l.started
                {
                    l.level = v
                }
            }
            Event::Live(id, detected, text) => {
                if let Some(l) = &mut self.live
                    && id == l.started
                {
                    if let Some((text, tentative)) = text {
                        if l.enabled() {
                            l.detected = detected;
                            l.update_text(text, tentative)
                        }
                    } else {
                        l.detected = bobnevis_core::SpeechLanguage::Auto;
                        l.unavailable = true;
                        l.level = 0.
                    }
                }
            }
            Event::Recording(path) => {
                if let Some(c) = &mut self.capture {
                    c.path = Some(path.with_extension("wav"));
                }
                self.live = Some(live::Live::start(self, path));
                self.busy = false;
                self.start_timer(cx);
                self.save_capture_target()?;
            }
            Event::Saved(result) => {
                self.live = None;
                self.recording_since = None;
                self.stop = None;
                self.busy = false;
                if let Err(e) = &result {
                    self.retry_generation = self.capture.as_ref().map(|c| c.target.generation);
                    let path = self.capture.take().and_then(|capture| capture.path);
                    self.pending = self.db.recoveries()?;
                    self.retry = path.filter(|path| self.pending.iter().any(|r| r.path == *path));
                    self.retry_owned = self.retry.is_some();
                    self.next_file();
                    let reason = e.to_string().to_lowercase();
                    if reason.contains("اجازه")
                        || reason.contains("allow")
                        || reason.contains("denied")
                    {
                        self.denied = Some(
                            if self.mode == Mode::Microphone
                                || reason.contains("microphone")
                                || reason.contains("میکروفون")
                            {
                                1
                            } else {
                                3
                            },
                        );
                    }
                }
                self.start_file(result?, true);
            }
            Event::Progress(seconds, tail, total) => {
                if let Some(p) = &mut self.progress {
                    p.update(seconds, tail, total);
                }
            }
            Event::Loaded(result) => {
                self.progress = None;
                self.busy = false;
                let saved = self.finish_file(result);
                // A failed decode or library update must not strand later jobs.
                self.next_file();
                saved?;
                if !self.active() && !self.failed.is_empty() {
                    let files = self
                        .failed
                        .iter()
                        .map(|p| p.path.file_name().unwrap_or_default().to_string_lossy())
                        .collect::<Vec<_>>()
                        .join(", ");
                    self.state = format!(
                        "{} {files}",
                        if i18n::english() {
                            "Could not transcribe"
                        } else {
                            "تبدیل نشد"
                        }
                    );
                }
            }
            Event::Dictated(token, result) => self.deliver(token, result, cx),
        }
        Ok(())
    }
    fn finish_file(&mut self, result: Result<(Entry, Transcript)>) -> Result<()> {
        let captured = self.capture.take();
        let job = self.file.take();
        let (mut entry, t) = match result {
            Ok(value) => value,
            Err(error) => {
                if self.retry_owned
                    && let Some(path) = &self.retry
                {
                    self.retry_generation = captured.as_ref().map(|c| c.target.generation)
                        .or_else(|| job.as_ref().map(|j| j.target.generation));
                    self.db.failed_capture(path)?;
                    self.pending = self.db.recoveries()?;
                } else if let Some(job) = job
                    && !job.replacing
                {
                    self.failed.push(job);
                }
                return Err(error);
            }
        };
        let recovery = self.retry_owned && captured.is_none();
        let target = captured
            .as_ref()
            .map(|c| &c.target)
            .or_else(|| job.as_ref().map(|j| &j.target))
            .context("Missing transcription target")?;
        let follow = self.on_target(target);
        self.retry = None;
        if let Some(sheet) = target.sheet {
            if !recovery && entry.sheet != sheet {
                self.db.attach_transcript(entry.id, sheet)?;
                entry.sheet = sheet;
            }
        } else {
            if !recovery {
                if !target.title.trim().is_empty() && entry.title != target.title {
                    self.db.rename(entry.sheet, &target.title)?;
                }
                self.db.set_tags(entry.sheet, &target.tags.join(" "))?;
            }
            self.bind_draft(target.generation, entry.sheet);
        }
        self.pending = self.db.recoveries()?;
        self.history = self.db.recent()?;
        self.background.edited(entry.sheet);
        #[cfg(target_os = "macos")]
        if std::env::var_os("BOBNEVIS_PREVIEW").is_none() {
            self.queue_speakers(entry.sheet);
        }
        if !follow {
            return Ok(());
        }
        // Refresh from the library so title/tag edits made during decoding
        // survive. Leave other panes, search, and playback where they were.
        if let Some(saved) = self.history.iter().find(|e| e.id == entry.id) {
            entry = saved.clone();
        }
        if self.org.pane != Pane::Project
            || self.player.is_some()
            || self.tools.edit != Edit::Closed
            || self.org.palette_open
        {
            #[cfg(target_os = "macos")]
            {
                self.scroll_y = self.editor.as_ref().and_then(|e| e.body.read_position());
                self.editor = None;
            }
            if self.current.as_ref().is_none_or(|old| old.id == entry.id) {
                self.doc = self.db.document(entry.id, &t)?;
                self.current = Some(entry);
                self.set_transcript(t);
                self.draft_title.clear();
                self.tools.draft_tags.clear();
            }
            self.reload_people()?;
            return Ok(());
        }
        self.state.clear();
        let visible = self.tools.show
            || self
                .db
                .word_slots(entry.id)?
                .first()
                .is_some_and(|_| entry.recording);
        #[cfg(target_os = "macos")]
        let scroll = self
            .current
            .as_ref()
            .filter(|old| old.sheet == entry.sheet)
            .and_then(|_| self.editor.as_ref()?.body.read_position());
        self.show(entry, t);
        self.tools.show = visible;
        #[cfg(target_os = "macos")]
        {
            self.scroll_y = scroll;
        }
        Ok(())
    }
    fn save_capture_target(&self) -> Result<()> {
        if !self.busy
            && let Some(c) = &self.capture
            && let Some(path) = &c.path
        {
            self.db
                .update_capture(path, c.target.sheet, &c.target.title, &c.target.tags)?;
        }
        Ok(())
    }
    fn draft_name(&mut self, title: String) -> Result<()> {
        self.draft_title = title;
        self.sync_draft()
    }
    fn viewing_capture(&self) -> bool {
        self.capture.is_some() && self.viewing_work()
    }
    fn dictating(&self) -> bool {
        self.mic.is_some() || self.voice.working()
    }
    fn in_progress(&self) -> bool {
        self.active() || self.dictating()
    }
    fn active(&self) -> bool {
        self.busy || self.stop.is_some()
    }
    fn reset_editor(&mut self) {
        self.close_edit();
        self.tools.show = false;
        self.tools.count = 0;
        self.tools.draft_tags.clear();
        self.tools.slots.clear();
        self.tools.speakers.clear();
        self.generation += 1;
        self.paper_scroll = ScrollHandle::new();
        self.focus_editor = false;
        #[cfg(target_os = "macos")]
        {
            self.editor = None;
            self.date_hint = editor::today();
            self.scroll_y = None;
        }
    }
    fn set_recording_language(&mut self, language: bobnevis_core::SpeechLanguage) {
        self.language = language.code().into();
        if self.stop.is_some() {
            if let Some(capture) = self.capture.as_mut() {
                capture.language = self.language.clone();
            }
            if let Some(live) = self.live.as_mut() {
                live.select(language);
            }
        }
    }

    fn source_name(&self) -> String {
        let name = self
            .source
            .as_ref()
            .map(|s| s.1.as_str())
            .filter(|s| !s.is_empty())
            .unwrap_or(crate::i18n::tr("صدای سیستم"));
        match self.mode {
            Mode::Unset => crate::i18n::tr("انتخاب منبع").into(),
            Mode::Microphone => crate::i18n::tr("میکروفون").into(),
            Mode::System => name.into(),
            Mode::Both if i18n::english() => format!("Microphone + {name}"),
            Mode::Both => format!("میکروفون و {name}"),
        }
    }
    fn new_sheet(&mut self) {
        self.panel(Pane::Project);
        self.reset_editor();
        self.draft_title.clear();
        self.current = None;
        self.transcript = None;
        self.order.clear();
        #[cfg(target_os = "macos")]
        {
            self.other = None;
        }

        self.doc = Document::default();
    }
    fn show(&mut self, e: Entry, t: Transcript) {
        match self.db.document(e.id, &t) {
            Ok(doc) => self.doc = doc,
            Err(error) => {
                self.state = error.to_string();
                return;
            }
        }
        self.reset_editor();
        self.player = None;
        self.page = 0;

        self.draft_title.clear();
        self.background.request(e.sheet);
        self.current = Some(e);
        if let Err(e) = self.load_sheet_speakers() {
            self.state = e.to_string()
        }
        self.set_transcript(t);
    }
    fn set_transcript(&mut self, t: Transcript) {
        #[cfg(target_os = "macos")]
        {
            self.other = None;
        }
        self.order.clear();
        if !t.words.is_sorted_by(|a, b| a.start <= b.start) {
            self.order.extend(0..t.words.len());
            self.order
                .sort_by(|&a, &b| t.words[a].start.total_cmp(&t.words[b].start));
        }
        self.transcript = Some(t);
    }
    fn playing_word(&self, seconds: f32) -> Option<usize> {
        self.transcript
            .as_ref()?
            .ordered_marker_word(seconds, &self.order)
    }
    fn stop_recovery_player(&mut self) {
        if self.org.recovery_player.take().is_some() {
            self.player = None;
        }
    }
    fn switch_sheet(&mut self, e: Entry) {
        self.stop_recovery_player();
        if self.current.as_ref().is_some_and(|active| active.id == e.id) {
            self.org.pane = Pane::Project;
            self.close_edit();
            return;
        }
        #[cfg(target_os = "macos")]
        let previous = self.editor.take().filter(|_| !self.tools.show && !self.viewing_work());
        self.select(e);
        #[cfg(target_os = "macos")]
        self.restore_recent_editor(previous);
    }
    fn select(&mut self, e: Entry) {
        self.state.clear();
        self.org.pane = Pane::Project;
        match self.db.load(&e) {
            Ok(t) => self.show(e, t),
            Err(e) => self.state = e.to_string(),
        }
    }
    fn choose(&mut self, cx: &mut Context<Self>) {
        let result = cx.prompt_for_paths(PathPromptOptions {
            files: true,
            directories: false,
            multiple: true,
            prompt: Some(crate::i18n::tr("افزودن فایل").into()),
        });
        cx.spawn(async move |this, cx| {
            if let Ok(Ok(Some(items))) = result.await {
                let _ = this.update(cx, |s, cx| {
                    s.drop_files(&items);
                    cx.notify()
                });
            }
        })
        .detach();
    }
    fn drop_files(&mut self, paths: &[PathBuf]) {
        if paths.is_empty() || paths.iter().any(|p| !p.is_file()) {
            self.state = crate::i18n::tr("فایل صوتی یا ویدیویی را رها کنید.").into();
        } else {
            self.enqueue(paths);
        }
    }
    fn next_file(&mut self) {
        if self.active() {
            return;
        }
        if let Some(job) = self.queue.pop_front() {
            let path = job.path.clone();
            self.file = Some(job);
            self.start_file(path, false);
        } else if let Some(path) = self.resume.pop_front() {
            self.start_file(path, true)
        }
    }
    fn start_file(&mut self, path: PathBuf, owned: bool) {
        self.process_file(path, owned, None);
    }
    fn process_file(&mut self, path: PathBuf, owned: bool, replace: Option<Entry>) {
        if self.active() {
            return;
        }
        if self.active_target().is_none() {
            // Recovered recordings use their saved destination, even when
            // another sheet happens to be open. A replacement keeps its root.
            let target = if owned {
                let row = self.pending.iter().find(|r| r.path == path);
                Target {
                    sheet: row.and_then(|r| r.sheet),
                    generation: if self.retry.as_ref() == Some(&path) {
                        self.retry_generation.unwrap_or(-1)
                    } else {
                        -1
                    },
                    title: row.map(|r| r.title.clone()).unwrap_or_default(),
                    tags: vec![],
                }
            } else {
                self.target()
            };
            self.file = Some(FileJob {
                path: path.clone(),
                target,
                language: self.language.clone(),
                replacing: replace.is_some(),
            });
        }
        let target = self.active_target().unwrap();
        let parent = target.sheet;
        let draft_title = target.title.clone();
        let language = self
            .capture
            .as_ref()
            .map(|c| &c.language)
            .or_else(|| self.file.as_ref().map(|j| &j.language))
            .unwrap()
            .clone();
        if self.viewing_work() {
            self.state.clear()
        }
        self.busy = true;
        if owned {
            if self.pending.iter().any(|row| {
                Some(row.id) == self.org.recovery_player && row.path == path
            }) {
                self.stop_recovery_player();
            }
            self.pending.retain(|row| row.path != path);
        }
        self.progress = Some(timeline::Progress::new(&path, owned));
        self.retry_generation = None;
        self.retry = owned.then(|| path.clone());
        self.retry_owned = owned;
        let (tx, engine, db) = (
            self.events.clone(),
            self.engine.clone(),
            self.root.join("library.sqlite"),
        );
        std::thread::spawn(move || {
            let result = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
                let mut library = Library::open(&db)?;
                let (parent, draft_title) =
                    if owned && let Some((sheet, title, pid, _)) = library.capture_info(&path)? {
                        anyhow::ensure!(library.claim_capture(&path, pid)?, "Recording in use");
                        (sheet, title)
                    } else if owned {
                        // A legacy recovery must not inherit the currently visible sheet.
                        (None, String::new())
                    } else {
                        (parent, draft_title)
                    };
                if owned {
                    platform::recover(&db.parent().unwrap().join("captures"), &path)?;
                }
                let path = path.canonicalize()?;
                let total = audio::duration(&path);
                let mut last = None;
                let raw = path.with_extension("pcm");
                let mic = path.with_extension("mic");
                let dual = owned
                    && [&raw, &mic]
                        .iter()
                        .all(|p| p.symlink_metadata().is_ok_and(|m| m.is_file()));
                let (mut t, slots) = recognize(engine, |e| {
                    let mut report = |seconds, words: &[bobnevis_core::Word]| {
                        if last.is_some_and(|time: std::time::Instant| {
                            time.elapsed() < Duration::from_millis(100)
                        }) {
                            return;
                        }
                        last = Some(std::time::Instant::now());
                        let _ = tx.try_send(Event::Progress(seconds, timeline::tail(words), total));
                    };
                    if dual {
                        // Commit only after both routes succeeded. A quiet
                        // route is valid, an unreadable one must stay retryable.
                        let a = e.raw_track(&raw, &language, |s, w| report(s * 0.5, w))?;
                        let b = e.microphone_track(&mic, &raw, &language, |s, w| {
                            report((total.unwrap_or_default() + s) * 0.5, w)
                        })?;
                        return Ok(bobnevis_core::writing::combine(a, b));
                    }
                    let transcript = if owned && replace.is_none() {
                        e.recording_language(&path, &language, report)?
                    } else {
                        e.file_language(&path, &language, report)?
                    };
                    Ok((transcript, vec![]))
                })?;
                bobnevis_core::writing::Writing::from(&library).transcript(&mut t, &slots);
                if let Some(original) = replace {
                    return Ok((library.replace_transcript(&original, &t)?, t));
                }
                let mut entry = if owned {
                    let entry = library.store_deferred(&path, &t, true, parent, &slots)?;
                    if dual {
                        for p in [raw, mic] {
                            let _ = std::fs::remove_file(p);
                        }
                    }
                    if let Err(e) =
                        library.enforce_cap(&db.parent().unwrap().join("captures"), platform::trash)
                    {
                        eprintln!("Audio retained: {e}")
                    }
                    entry
                } else {
                    library.store_deferred(&path, &t, false, parent, &[])?
                };
                if parent.is_none() && !draft_title.is_empty() {
                    library.rename(entry.id, &draft_title)?;
                    entry.title = draft_title;
                }
                if !owned
                    && library.preference("auto_srt")?.as_deref() == Some("on")
                    && is_video(&path)
                {
                    use std::io::Write;
                    if let Ok(srt) = library.subtitles(entry.sheet, Some(entry.id))
                        && let Ok(mut file) = std::fs::File::create_new(path.with_extension("srt"))
                    {
                        let _ = file.write_all(srt.as_bytes());
                    }
                }
                Ok((entry, t))
            })).unwrap_or_else(|_| Err(anyhow::anyhow!("Transcription stopped unexpectedly. Please retry.")));
            let _ = tx.send_blocking(Event::Loaded(result));
        });
    }
    fn start_timer(&mut self, cx: &mut Context<Self>) {
        let start = std::time::Instant::now();
        self.recording_since = Some(start);
        self.state.clear();
        let limit = self.capture.as_ref().map_or(self.limit_secs, |c| c.limit);
        cx.spawn(async move |this, cx| {
            loop {
                cx.background_executor().timer(Duration::from_secs(1)).await;
                if !this
                    .update(cx, |s, cx| {
                        if s.recording_since != Some(start) || s.stop.is_none() {
                            return false;
                        }
                        let elapsed = start.elapsed().as_secs();
                        if limit > 0 && elapsed >= limit {
                            s.record(cx);
                            cx.notify();
                            return false;
                        }
                        cx.notify();
                        true
                    })
                    .unwrap_or(false)
                {
                    break;
                }
            }
        })
        .detach();
    }
    fn record(&mut self, cx: &mut Context<Self>) {
        if self.busy {
            return;
        }
        let mode = self.mode;
        if mode == Mode::Unset || (mode != Mode::Microphone && self.source.is_none()) {
            self.sources(None, cx);
            return;
        }
        if std::env::var_os("BOBNEVIS_PREVIEW").is_some() {
            self.state = crate::i18n::tr("ضبط در نسخهٔ آزمایشی غیرفعال است.").into();
            return;
        }
        let id = self
            .source
            .as_ref()
            .map(|s| s.0.clone())
            .unwrap_or_default();
        #[cfg(target_os = "macos")]
        if self.stop.is_none()
            && mode != Mode::Microphone
            && !id.is_empty()
            && !editor::source_running(&id)
        {
            self.missing_source = true;
            self.state = format!(
                "{} باز نیست. منبع دیگری را انتخاب کنید.",
                self.source_name()
            );
            return;
        }
        self.missing_source = false;
        self.denied = None;
        self.busy = true;
        self.state.clear();
        if let Some(stop) = self.stop.take() {
            self.live = None;
            self.recording_since = None;

            let _ = stop.send(());
        } else {
            self.player = None;
            self.retry = None;
            let (stop, rx) = mpsc::channel();
            self.stop = Some(stop);
            self.org.pane = Pane::Project;
            self.close_edit();
            self.capture = Some(Capture {
                path: None,
                target: self.target(),
                language: self.language.clone(),
                limit: self.limit_secs,
            });
            let (tx, root) = (self.events.clone(), self.root.join("captures"));
            let sheet = self.current.as_ref().map(|e| e.sheet);
            let title = self.draft_title.clone();
            std::thread::spawn(move || {
                let result = platform::record(
                    &root,
                    mode,
                    &id,
                    sheet,
                    &title,
                    |path| {
                        let _ = tx.send_blocking(Event::Recording(path.to_owned()));
                    },
                    rx,
                );
                let _ = tx.send_blocking(Event::Saved(result));
            });
        }
    }
    fn play(&mut self, at: Option<f32>, cx: &mut Context<Self>) -> Result<()> {
        if self.stop.is_some() {
            return Ok(());
        }
        if std::env::var_os("BOBNEVIS_PREVIEW").is_some() {
            self.state = crate::i18n::tr("صدا در نسخهٔ آزمایشی غیرفعال است.").into();
            return Ok(());
        }
        let Some(entry) = &self.current else {
            return Ok(());
        };
        if self.org.recovery_player.take().is_some() {
            self.player = None;
        }
        if let Some(player) = self.player.as_mut() {
            player.toggle(at);
        } else {
            self.state.clear();
            self.player = Some(Player::start(entry.path.clone(), at.unwrap_or(0.)));
        }
        self.follow(cx);
        cx.notify();
        Ok(())
    }
    fn follow(&mut self, cx: &mut Context<Self>) {
        self.clock += 1;
        let generation = self.clock;
        cx.spawn(async move |this, cx| {
            loop {
                cx.background_executor()
                    .timer(Duration::from_millis(50))
                    .await;
                if !this
                    .update(cx, |s, cx| {
                        if generation != s.clock {
                            return false;
                        }
                        let Some(p) = s.player.as_mut() else {
                            return false;
                        };
                        match p.poll() {
                            Ok(true) => {}
                            result => {
                                s.player = None;
                                if let Err(e) = result {
                                    eprintln!("Playback failed: {e:#}");
                                    s.state = i18n::tr(&e.to_string()).to_owned();
                                }
                                cx.notify();
                                return false;
                            }
                        }
                        if p.paused && !p.preparing {
                            cx.notify();
                            return false;
                        }
                        let now = p.pos;
                        if s.org.pane == Pane::Project
                            && let Some(i) = s.playing_word(now)
                        {
                            s.page = i / PAGE
                        }
                        cx.notify();
                        true
                    })
                    .unwrap_or(false)
                {
                    break;
                }
            }
        })
        .detach();
    }
}
fn hide_workspace(cx: &App) {
    #[cfg(target_os = "macos")]
    {
        let _ = cx;
        editor::hide_workspace();
    }
    #[cfg(not(target_os = "macos"))]
    cx.hide()
}
fn main() -> Result<()> {
    let root = data_dir()?;
    std::fs::create_dir_all(root.join("captures"))?;
    let root = root.canonicalize()?;
    anyhow::ensure!(
        !root.join("captures").symlink_metadata()?.is_symlink(),
        "Use a local recordings directory"
    );
    let instance = std::fs::OpenOptions::new()
        .read(true)
        .write(true)
        .create(true)
        .truncate(false)
        .open(root.join("instance.lock"))?;
    instance
        .try_lock()
        .context("This Rust library is already open")?;
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        if std::env::var_os("BOBNEVIS_DATA").is_none() {
            std::fs::set_permissions(&root, std::fs::Permissions::from_mode(0o700))?;
        }
    }
    let db = Library::open(&root.join("library.sqlite"))?;
    let application = gpui_platform::application();
    #[cfg(target_os = "macos")]
    application.on_reopen(|cx| {
        editor::restore();
        cx.activate(true);
    });
    application.run(move |cx| {
        let fonts: &[&'static [u8]] = &[
            include_bytes!("../../../App/Resources/Fonts/IBMPlexSansArabic-ExtraLight.ttf"),
            include_bytes!("../../../App/Resources/Fonts/IBMPlexSansArabic-Light.ttf"),
            include_bytes!("../../../App/Resources/Fonts/IBMPlexSansArabic-Regular.ttf"),
            include_bytes!("../../../App/Resources/Fonts/IBMPlexSansArabic-Thin.ttf"),
            include_bytes!("../../../App/Resources/Fonts/Vazirmatn-Bold.ttf"),
            include_bytes!("../../../App/Resources/Fonts/Vazirmatn-Medium.ttf"),
            include_bytes!("../../../App/Resources/Fonts/Vazirmatn-Regular.ttf"),
        ];
        #[cfg(target_os = "macos")]
        for font in fonts {
            editor::load_font(font);
        }
        let _ = cx.text_system().add_fonts(
            fonts.iter().copied().map(std::borrow::Cow::Borrowed).collect()
        );
        #[cfg(target_os = "macos")]
        {
            editor::configure_font(&db);
            cx.set_reduce_motion(editor::reduce_motion());
        }
        i18n::set(db.preference("ui").ok().flatten().as_deref() == Some("en"));
        commands::install(cx);
        let bounds = Bounds::centered(None, size(px(1040.), px(710.)), cx);
        cx.on_window_closed(|cx, _| {
            if !cx
                .windows()
                .iter()
                .any(|w| w.downcast::<Desktop>().is_some())
            {
                cx.quit()
            }
        })
        .detach();
        cx.open_window(
            WindowOptions {
                #[cfg(target_os = "macos")]
                titlebar: Some(TitlebarOptions {
                    title: Some("باب‌نویس".into()),
                    appears_transparent: true,
                    traffic_light_position: Some(point(px(19.), px(19.))),
                }),
                window_bounds: Some(WindowBounds::Windowed(bounds)),
                window_min_size: Some(size(px(760.), px(460.))),
                ..Default::default()
            },
            move |window, cx| {
                #[cfg(target_os = "macos")]
                window.set_native_titlebar_visibility(true);
                window.set_window_title("باب‌نویس");
                let app = cx.new(|cx| Desktop::new(root, db, cx));
                #[cfg(target_os = "macos")]
                if std::env::var_os("BOBNEVIS_PREVIEW").is_none() {
                    app.update(cx, |s, cx| {
                        s.resident = editor::install_status(s.events.clone());
                        let mut last = (false, false, false);
                        cx.observe_self(move |s, _| {
                            let current = (
                                s.stop.is_some(),
                                s.mic.is_some(),
                                s.busy || s.voice.working(),
                            );
                            if last != current {
                                editor::status_state(current.0, current.1, current.2);
                                last = current;
                            }
                        })
                        .detach();
                    });
                }
                let focus = app.read(cx).org.focus.clone();
                window.focus(&focus, cx);
                app.update(cx, |s, cx| s.startup_guide(window, cx));
                let handle = app.downgrade();
                window.on_window_should_close(cx, move |_, cx| {
                    handle
                        .update(cx, |s, cx| {
                            if s.resident {
                                cx.defer(|cx| hide_workspace(cx));
                                false
                            } else if s.in_progress() {
                                s.state =
                                    crate::i18n::tr("پیش از بستن برنامه، کار جاری را تمام کنید.")
                                        .into();
                                cx.notify();
                                false
                            } else {
                                true
                            }
                        })
                        .unwrap_or(true)
                });
                app
            },
        )
        .detach_and_log_err(cx);
        if std::env::var_os("BOBNEVIS_PREVIEW").is_none() {
            cx.activate(true);
        }
    });
    Ok(())
}
