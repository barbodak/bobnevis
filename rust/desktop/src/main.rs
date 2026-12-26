#![cfg_attr(target_os = "windows", windows_subsystem = "windows")]
mod commands;
#[cfg(target_os = "macos")]
mod editor;
mod icons;
#[cfg(windows)]
mod windows;
use bobnevis_core::document::Document;
mod organize;
mod people;
mod timeline;
use people::Edit;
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
    Detected(i64, Result<bobnevis_core::people::Detection>),
    Menu(i32, String, String),
    Edited(i64, String),
    #[cfg(target_os = "macos")]
    Title(i64, String),
    #[cfg(target_os = "macos")]
    FocusBody(i64),
    #[cfg(target_os = "macos")]
    Dropped(i64, PathBuf),
    Seek(i64, u32),
    Shortcut(bool),
    Recording,
    Saved(Result<PathBuf>),
    Loaded(Result<(Entry, Transcript)>),
    Dictated(u64, i32, Result<String>),
    Audio(Result<sound::Playback>, f32),
    Progress(f64, String, Option<f64>),
}
struct Desktop {
    appearance: Appearance,
    doc: Document,
    generation: i64,
    #[cfg(target_os = "macos")]
    editor: Option<editor::Editor>,
    org: Organize,
    tools: people::Tools,
    progress: Option<timeline::Progress>,
    queue: std::collections::VecDeque<PathBuf>,
    retry_owned: bool,
    root: PathBuf,
    db: Library,
    history: Vec<Entry>,
    current: Option<Entry>,
    transcript: Option<Transcript>,
    page: usize,
    state: String,
    busy: bool,
    mode: Mode,
    draft_title: String,
    #[cfg(target_os = "macos")]
    date_hint: String,
    focus_title: bool,
    focus_editor: bool,
    source: Option<(String, String)>,
    pending: Vec<PathBuf>,
    dropped: Option<Vec<PathBuf>>,

    engine: Arc<Mutex<Option<Engine>>>,
    events: async_channel::Sender<Event>,
    mic: Option<Microphone>,
    stop: Option<mpsc::Sender<()>>,
    player: Option<Player>,
    clock: u64,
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
fn shortcuts(events: async_channel::Sender<Event>) -> Result<GlobalHotKeyManager> {
    #[cfg(target_os = "linux")]
    anyhow::ensure!(
        std::env::var_os("WAYLAND_DISPLAY").is_none(),
        "Use the in-app button on Wayland"
    );
    let manager = GlobalHotKeyManager::new()?;
    let key = HotKey::new(Some(Modifiers::ALT | Modifiers::SHIFT), Code::KeyD);
    manager.register(key)?;
    GlobalHotKeyEvent::set_event_handler(Some(move |e: GlobalHotKeyEvent| {
        if e.id == key.id() {
            let _ = events.try_send(Event::Shortcut(e.state == HotKeyState::Pressed));
        }
    }));
    Ok(manager)
}
fn recognize<T>(
    engine: Arc<Mutex<Option<Engine>>>,
    action: impl FnOnce(&mut Engine) -> Result<T>,
) -> Result<T> {
    let mut slot = engine
        .lock()
        .map_err(|_| anyhow::anyhow!("Speech worker unavailable"))?;
    if slot.is_none() {
        *slot = Some(Engine::load(models_dir())?);
    }
    action(slot.as_mut().unwrap())
}
impl Desktop {
    fn new(root: PathBuf, db: Library, cx: &mut Context<Self>) -> Self {
        let (events, rx) = async_channel::unbounded();
        cx.spawn(async move |this, cx| {
            while let Ok(event) = rx.recv().await {
                if this
                    .update(cx, |app, cx| {
                        if let Err(e) = app.receive(event, cx) {
                            app.state = format!("{e:#}");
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
        let hotkeys = if std::env::var_os("BOBNEVIS_PREVIEW").is_some()
            || db.preference("trigger").ok().flatten().as_deref() == Some("off")
        {
            None
        } else {
            shortcuts(events.clone()).ok()
        };
        let history = db.recent().unwrap_or_default();
        let source = db.preference("source").ok().flatten().and_then(|v| {
            let (id, name) = v.split_once('\t')?;
            Some((id.to_owned(), name.to_owned()))
        });
        let mode = db
            .preference("capture_mode")
            .ok()
            .flatten()
            .and_then(|v| v.parse().ok())
            .map(Mode::from_number)
            .unwrap_or(if source.is_some() {
                Mode::System
            } else {
                Mode::Unset
            });
        let pending = db.pending().unwrap_or_default();
        let history_empty = history.is_empty();
        let mut app = Self {
            tools: people::Tools::default(),
            progress: None,
            queue: Default::default(),
            appearance: Appearance::from_pref(db.preference("appearance").ok().flatten()),
            doc: Document::default(),
            generation: 0,
            #[cfg(target_os = "macos")]
            editor: None,
            org: Organize::new(&db, cx),
            voice: voice::Voice::new(&db),
            retry_owned: false,
            root,
            db,
            history,
            current: None,
            transcript: None,
            page: 0,
            state: String::new(),
            busy: false,
            mode,
            draft_title: String::new(),
            #[cfg(target_os = "macos")]
            date_hint: editor::today(),
            focus_title: history_empty,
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
            hotkeys,

            retry: None,
        };
        #[cfg(target_os = "macos")]
        if history_empty {
            app.draft_title = app.date_hint.clone();
        }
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
            app.import(path);
        }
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
            Event::Menu(code, key, name) => match code {
                1..=3 if !self.active() => {
                    let mode = Mode::from_number(code);
                    if mode != Mode::Microphone {
                        self.db.remember("source", &format!("{key}\t{name}"))?;
                        self.source = Some((key, name));
                    }
                    self.db.remember("capture_mode", &code.to_string())?;
                    self.mode = mode;
                    self.state.clear();
                }
                4 => self.export(cx),
                5 => {
                    cx.write_to_clipboard(ClipboardItem::new_string(self.doc.body.clone()));
                    self.state = "متن کپی شد".into();
                }
                _ => {}
            },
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
                    if entry.title != title {
                        self.db.rename(entry.sheet, &title)?;
                        entry.title = title.clone();
                        for item in self
                            .history
                            .iter_mut()
                            .filter(|item| item.sheet == entry.sheet)
                        {
                            item.title = title.clone();
                        }
                    }
                } else {
                    self.draft_title = title;
                }
            }
            Event::Edited(generation, text) => {
                if generation != self.generation {
                    return Ok(());
                }
                self.doc.replace(text);
                if let Some(e) = &mut self.current {
                    if let Some(title) = self.db.write_document(e.id, &self.doc)? {
                        #[cfg(target_os = "macos")]
                        if let Some(editor) = &self.editor {
                            editor.set_title(&title)?;
                        }
                        e.title = title.clone();
                        if let Some(item) = self.history.iter_mut().find(|item| item.id == e.id) {
                            item.title = title
                        }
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
                    self.draft_title.clear();
                    self.transcript = Some(self.db.load(&entry)?);
                    self.current = Some(entry);
                    self.history = self.db.recent()?;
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
                    {
                        if let Some(w) = self.transcript.as_ref().and_then(|t| t.words.get(i)) {
                            self.play(Some(w.start), cx)?;
                        }
                    }
                }
            }
            Event::Shortcut(pressed) => self.shortcut(pressed, cx),
            #[cfg(target_os = "macos")]
            Event::Detected(id, result) => {
                self.busy = false;
                self.state.clear();
                self.db.save_detection(id, result?)?;
                self.reload_people()?;
            }
            Event::Recording => {
                self.busy = false;
                self.state = format!("در حال ضبط از {}", self.source_name());
            }
            Event::Saved(result) => {
                self.stop = None;
                self.busy = false;
                self.pending = self.db.pending()?;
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
                let (mut entry, t) = match result {
                    Ok(v) => v,
                    Err(e) => {
                        self.queue.clear();
                        return Err(e);
                    }
                };
                self.commit_draft_tags(&mut entry)?;
                self.retry = None;
                self.state.clear();
                self.pending = self.db.pending()?;
                self.history = self.db.recent()?;
                self.org.pane = Pane::Project;
                self.org.group = None;
                self.show(entry, t);
                self.next_file();
            }
            Event::Dictated(token, pid, result) => self.deliver(token, pid, result, cx),
            Event::Audio(result, start) => {
                self.busy = false;
                self.state.clear();
                self.player = Some(Player::play(result?, start)?);
                self.follow(cx);
            }
        }
        Ok(())
    }
    fn active(&self) -> bool {
        self.busy || self.mic.is_some() || self.stop.is_some()
    }
    fn reset_editor(&mut self) {
        self.close_edit();
        self.tools.show = false;
        self.tools.draft_tags.clear();
        self.tools.slots.clear();
        self.tools.speakers.clear();
        self.generation += 1;
        self.focus_editor = false;
        self.focus_title = false;
        #[cfg(target_os = "macos")]
        {
            self.editor = None;
            self.date_hint = editor::today();
        }
    }
    fn source_name(&self) -> String {
        let name = self
            .source
            .as_ref()
            .map(|s| s.1.as_str())
            .unwrap_or("صدای سیستم");
        match self.mode {
            Mode::Unset => "انتخاب منبع".into(),
            Mode::Microphone => "میکروفون".into(),
            Mode::System => name.into(),
            Mode::Both => format!("میکروفون و {name}"),
        }
    }
    fn new_sheet(&mut self) {
        if self.active() {
            return;
        }
        self.panel(Pane::Project);
        self.reset_editor();
        self.draft_title.clear();
        #[cfg(target_os = "macos")]
        {
            self.draft_title = self.date_hint.clone();
        }
        self.focus_title = true;
        self.current = None;
        self.transcript = None;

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
        self.current = Some(e);
        if let Err(e) = self.reload_people() {
            self.state = e.to_string()
        }
        self.transcript = Some(t);
    }
    fn select(&mut self, e: Entry) {
        if self.active() {
            return;
        }
        self.state.clear();
        self.retry = None;

        self.org.pane = Pane::Project;
        match self.db.load(&e) {
            Ok(t) => self.show(e, t),
            Err(e) => self.state = e.to_string(),
        }
    }
    fn choose(&mut self, cx: &mut Context<Self>) {
        if self.active() {
            return;
        }
        let result = cx.prompt_for_paths(PathPromptOptions {
            files: true,
            directories: false,
            multiple: true,
            prompt: Some("افزودن فایل".into()),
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
        if self.active() && self.progress.is_none() {
            self.state = "پس از پایان کار جاری، فایل را دوباره رها کنید.".into();
        } else if paths.is_empty() || paths.iter().any(|p| !p.is_file()) {
            self.state = "فایل صوتی یا ویدیویی را رها کنید.".into();
        } else {
            self.queue.extend(paths.iter().cloned());
            self.next_file();
        }
    }
    fn next_file(&mut self) {
        if !self.active()
            && let Some(path) = self.queue.pop_front()
        {
            self.import(path)
        }
    }
    fn import(&mut self, path: PathBuf) {
        self.start_file(path, false)
    }
    fn start_file(&mut self, path: PathBuf, owned: bool) {
        self.process_file(path, owned, None);
    }
    fn process_file(&mut self, path: PathBuf, owned: bool, replace: Option<Entry>) {
        if self.active() {
            return;
        }
        self.player = None;

        self.org.pane = Pane::Project;
        self.busy = true;
        self.state = format!(
            "در حال تبدیل صدا به متن…   {}",
            path.file_name().unwrap_or_default().to_string_lossy()
        );
        self.close_edit();
        let parent = self.current.as_ref().map(|e| e.sheet);
        self.progress = Some(timeline::Progress::new(&path, owned));
        self.retry = replace.is_none().then(|| path.clone());
        self.retry_owned = owned;
        let draft_title = self.draft_title.clone();
        let (tx, engine, db) = (
            self.events.clone(),
            self.engine.clone(),
            self.root.join("library.sqlite"),
        );
        std::thread::spawn(move || {
            let result = (|| {
                if owned {
                    platform::recover(&db.parent().unwrap().join("captures"), &path)?;
                }
                let path = path.canonicalize()?;
                let total = audio::duration(&path);
                let mut last = None;
                let t = recognize(engine, |e| {
                    e.file_progress(&path, |seconds, words| {
                        if last.is_some_and(|time: std::time::Instant| {
                            time.elapsed() < Duration::from_millis(100)
                        }) {
                            return;
                        }
                        last = Some(std::time::Instant::now());
                        let _ = tx.try_send(Event::Progress(seconds, timeline::tail(words), total));
                    })
                })?;
                let mut library = Library::open(&db)?;
                if let Some(original) = replace {
                    return Ok((library.replace_transcript(&original, &t)?, t));
                }
                let mut entry = if owned {
                    let entry = library.store(&path, &t, true, parent)?;
                    if let Err(e) =
                        library.enforce_cap(&db.parent().unwrap().join("captures"), platform::trash)
                    {
                        eprintln!("Audio retained: {e}")
                    }
                    entry
                } else {
                    library.store(&path, &t, false, parent)?
                };
                if parent.is_none() && !draft_title.is_empty() {
                    library.rename(entry.id, &draft_title)?;
                    entry.title = draft_title;
                }
                Ok((entry, t))
            })();
            let _ = tx.send_blocking(Event::Loaded(result));
        });
    }
    fn record(&mut self, cx: &mut Context<Self>) {
        if self.busy || self.mic.is_some() {
            return;
        }
        let mode = self.mode;
        if mode == Mode::Unset || (mode != Mode::Microphone && self.source.is_none()) {
            self.popup(false, cx);
            return;
        }
        if std::env::var_os("BOBNEVIS_PREVIEW").is_some() {
            self.state = "ضبط در نسخهٔ آزمایشی غیرفعال است.".into();
            return;
        }
        let id = self
            .source
            .as_ref()
            .map(|s| s.0.clone())
            .unwrap_or_default();
        self.org.pane = Pane::Project;
        self.busy = true;
        if let Some(stop) = self.stop.take() {
            self.state = "در حال ذخیرهٔ صدا…".into();
            let _ = stop.send(());
        } else {
            self.player = None;
            self.retry = None;
            let (stop, rx) = mpsc::channel();
            self.stop = Some(stop);
            self.state = "در حال شروع ضبط…".into();
            let (tx, root) = (self.events.clone(), self.root.join("captures"));
            std::thread::spawn(move || {
                let result = platform::record(
                    &root,
                    mode,
                    &id,
                    || {
                        let _ = tx.send_blocking(Event::Recording);
                    },
                    rx,
                );
                let _ = tx.send_blocking(Event::Saved(result));
            });
        }
    }
    fn play(&mut self, at: Option<f32>, cx: &mut Context<Self>) -> Result<()> {
        if self.active() {
            return Ok(());
        }
        if std::env::var_os("BOBNEVIS_PREVIEW").is_some() {
            self.state = "صدا در نسخهٔ آزمایشی غیرفعال است.".into();
            return Ok(());
        }
        let Some(entry) = &self.current else {
            return Ok(());
        };
        if let Some(p) = &self.player
            && !p.sink.empty()
        {
            if let Some(t) = at {
                p.sink
                    .try_seek(Duration::from_secs_f32(t))
                    .map_err(|e| anyhow::anyhow!(e.to_string()))?;
            } else if !p.sink.is_paused() {
                p.sink.pause();
                return Ok(());
            }
            p.sink.play();
            self.follow(cx);
        } else {
            self.player = None;
            self.busy = true;
            self.state = "در حال آماده‌سازی پخش…".into();
            let (path, tx) = (entry.path.clone(), self.events.clone());
            std::thread::spawn(move || {
                let r = sound::open(&path);
                let _ = tx.send_blocking(Event::Audio(r, at.unwrap_or(0.)));
            });
        }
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
                        let Some(p) = &s.player else { return false };
                        if p.sink.empty() {
                            s.player = None;
                            cx.notify();
                            return false;
                        }
                        if p.sink.is_paused() {
                            return false;
                        }
                        let now = p.sink.get_pos().as_secs_f32();
                        if let Some(i) = s.transcript.as_ref().and_then(|t| t.active_word(now)) {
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
    gpui_platform::application().run(move |cx| {
        let _ = cx.text_system().add_fonts(vec![
            std::borrow::Cow::Borrowed(include_bytes!(
                "../../../App/Resources/Fonts/Vazirmatn-Regular.ttf"
            )),
            std::borrow::Cow::Borrowed(include_bytes!(
                "../../../App/Resources/Fonts/Vazirmatn-Medium.ttf"
            )),
            std::borrow::Cow::Borrowed(include_bytes!(
                "../../../App/Resources/Fonts/Vazirmatn-Bold.ttf"
            )),
        ]);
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
                    traffic_light_position: None,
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
                let focus = app.read(cx).org.focus.clone();
                window.focus(&focus, cx);
                let handle = app.downgrade();
                window.on_window_should_close(cx, move |_, cx| {
                    handle
                        .update(cx, |s, cx| {
                            if s.active() {
                                s.state = "پیش از بستن برنامه، کار جاری را تمام کنید.".into();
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
