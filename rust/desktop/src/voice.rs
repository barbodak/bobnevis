use super::*;
use bobnevis_core::{DictationInput, SpeechLanguage};
use std::time::Instant;

#[derive(Clone, Copy, PartialEq, Eq)]
enum Stage {
    Idle,
    Listening,
    Working,
    Review,
    Error,
    Preview,
    Notice,
    Access,
}
pub struct Voice {
    pub trigger: String,
    pub output: String,
    pub silence: u64,
    pub sounds: bool,
    pub last: Option<String>,
    stage: Stage,
    down: Option<Instant>,
    token: u64,
    started: Instant,
    worker: Arc<Mutex<Option<Engine>>>,
    stream: Option<mpsc::Sender<DictationInput>>,
    pub language: SpeechLanguage,
    detected: SpeechLanguage,
    target: i32,
    target_sheet: Option<(i64, Option<i64>)>,
    #[cfg(windows)]
    browser: Option<crate::windows::browser::Pending>,
    app: String,
    preview: String,
    partial: String,
    message: String,
    cancelled: bool,
    escape: bool,
}
impl Voice {
    fn click_language(&self, language: SpeechLanguage) -> SpeechLanguage {
        if self.language == language {
            SpeechLanguage::Auto
        } else {
            language
        }
    }

    pub fn reset_key(&mut self) {
        self.down = None;
    }
    pub fn new(db: &Library) -> Self {
        let pref = |key, default: &str| {
            db.preference(key)
                .ok()
                .flatten()
                .unwrap_or_else(|| default.into())
        };
        Self {
            trigger: pref("trigger", "hybrid"),
            output: if pref(
                "output",
                if cfg!(target_os = "linux") {
                    "copy"
                } else {
                    "insert"
                },
            ) == "copy"
            {
                "copy".into()
            } else {
                "insert".into()
            },
            silence: pref("silence", "0").parse().unwrap_or(0),
            sounds: pref("sounds", "on") == "on",
            last: db
                .dictations(0)
                .ok()
                .and_then(|v| v.first().map(|d| d.2.clone())),
            stage: Stage::Idle,
            down: None,
            token: 0,
            started: Instant::now(),
            worker: Default::default(),
            stream: None,
            language: SpeechLanguage::from_code(&pref("dictation_language", "auto")),
            detected: SpeechLanguage::Auto,
            target: 0,
            target_sheet: None,
            #[cfg(windows)]
            browser: None,
            app: String::new(),
            preview: String::new(),
            partial: String::new(),
            message: String::new(),
            cancelled: false,
            escape: false,
        }
    }
    pub fn visible(&self) -> bool {
        self.stage != Stage::Idle
    }
    pub fn working(&self) -> bool {
        self.stage == Stage::Working
    }
    // Key timestamps include device startup. Only count a hybrid hold when
    // we also have a full second of audio from the microphone.
    fn transition(
        &mut self,
        pressed: bool,
        captured: Option<Duration>,
        idle: bool,
        now: Instant,
    ) -> bool {
        if pressed {
            if self.down.is_some() {
                return false;
            }
            let stop = captured.is_some()
                && now.saturating_duration_since(self.started) >= Duration::from_millis(300);
            let accepted = match self.trigger.as_str() {
                "hybrid" | "toggle" => idle || stop,
                "hold" => idle,
                _ => false,
            };
            if accepted {
                self.down = Some(now);
            }
            accepted
        } else {
            let (Some(down), Some(audio)) = (self.down.take(), captured) else {
                return false;
            };
            self.trigger == "hold"
                || (self.trigger == "hybrid"
                    && now.saturating_duration_since(down) >= Duration::from_secs(1)
                    && audio >= Duration::from_secs(1))
        }
    }
}
pub fn escape_key() -> HotKey {
    HotKey::new(None, Code::Escape)
}
impl Desktop {
    pub fn set_dictation_language(&mut self, language: SpeechLanguage) {
        if self.voice.language == language {
            return;
        }
        self.voice.language = language;
        self.voice.detected = SpeechLanguage::Auto;
        if let Some(tx) = &self.voice.stream {
            // Keep the command in order with the audio already captured.
            if let Some(mic) = &self.mic {
                let pending = mic.drain();
                if !pending.is_empty() {
                    let _ = tx.send(DictationInput::Audio(pending));
                }
            }
            let _ = tx.send(DictationInput::Select(language));
        }
    }

    pub fn shortcut(&mut self, pressed: bool, now: Instant, cx: &mut Context<Self>) {
        if self.voice.transition(
            pressed,
            self.mic.as_ref().map(Microphone::captured),
            self.mic.is_none() && !self.voice.working(),
            now,
        ) {
            self.dictate(true, cx)
        }
    }
    pub fn dismiss_preview(&mut self, cx: &mut Context<Self>) {
        if self.voice.stage == Stage::Preview {
            self.voice.stage = Stage::Idle;
            cx.notify()
        }
    }
    pub fn preview_voice(&mut self, cx: &mut Context<Self>) {
        if self.mic.is_none() && !self.voice.working() {
            self.voice.token += 1;
            self.voice.started = Instant::now();
            self.voice.stage = Stage::Preview;
            self.voice.detected = SpeechLanguage::Auto;
            open(cx);
            cx.notify();
        }
    }
    fn release_escape(&mut self) {
        if std::mem::take(&mut self.voice.escape)
            && let Some(h) = &self.hotkeys
        {
            let _ = h.unregister(escape_key());
        }
    }
    pub fn cancel_voice(&mut self, cx: &mut Context<Self>) {
        self.release_escape();
        if self.mic.is_some() {
            self.finish_voice(true, cx)
        } else if self.voice.working() {
            self.voice.cancelled = true;
        } else {
            self.voice.stage = Stage::Idle;
        }
        cx.notify();
    }
    fn voice_notice(&mut self, stage: Stage, message: String, cx: &mut Context<Self>) {
        self.release_escape();
        self.voice.stage = stage;
        let success = message == crate::i18n::tr("انجام شد");
        self.voice.message = message;
        open(cx);
        let token = self.voice.token;
        cx.spawn(async move |this, cx| {
            cx.background_executor()
                .timer(Duration::from_millis(if stage == Stage::Access {
                    8000
                } else if stage == Stage::Error {
                    3400
                } else {
                    if success { 900 } else { 2600 }
                }))
                .await;
            let _ = this.update(cx, |s, cx| {
                if s.voice.token == token && s.voice.stage == stage {
                    s.voice.stage = Stage::Idle;
                    cx.notify()
                }
            });
        })
        .detach();
        cx.notify()
    }
    fn finish_voice(&mut self, cancel: bool, cx: &mut Context<Self>) {
        let Some(mic) = self.mic.take() else { return };
        self.voice.cancelled = cancel;
        self.voice.stage = Stage::Working;
        self.voice.target = 0;
        self.voice.target_sheet = None;
        #[cfg(windows)]
        if cancel
            || self.voice.output != "insert"
            || !self.voice.browser.as_ref().is_some_and(|p| p.anchored())
        {
            self.voice.browser = None;
        }
        if !cancel {
            self.voice.app = platform::destination_name();
            if self.voice.output == "insert" {
                self.voice.target = platform::target();
                #[cfg(windows)]
                if self.voice.target != 0 {
                    self.voice.browser = None;
                }
                #[cfg(windows)]
                let local = crate::windows::app_focused();
                #[cfg(not(any(windows, target_os = "macos")))]
                let local = cx.active_window().is_some();
                #[cfg(not(target_os = "macos"))]
                if local
                    && !mic.shortcut
                    && self.voice.target == 0
                    && self.org.pane == Pane::Project
                {
                    self.voice.target = -1;
                }
                if self.voice.target == -1 && self.org.pane == Pane::Project {
                    self.voice.target_sheet =
                        Some((self.generation, self.current.as_ref().map(|e| e.id)));
                }
            }
        }
        let tail = mic.finish();
        if self.voice.sounds {
            platform::tone(false)
        }
        if let Some(sender) = self.voice.stream.take() {
            match tail {
                Ok(data) => {
                    if !data.is_empty() {
                        let _ = sender.send(DictationInput::Audio(data));
                    }
                }
                Err(e) => {
                    self.voice.cancelled = true;
                    self.voice.message = e.to_string();
                }
            }
        }
        cx.notify();
    }
    pub fn dictate(&mut self, shortcut: bool, cx: &mut Context<Self>) {
        if self.mic.is_some() {
            self.finish_voice(false, cx);
            return;
        }
        if self.voice.working() {
            return;
        }
        if std::env::var_os("BOBNEVIS_PREVIEW").is_some() {
            self.preview_voice(cx);
            return;
        }
        #[cfg(target_os = "macos")]
        if self.voice.output == "insert" {
            platform::prepare_destination();
        }
        self.player = None;
        self.voice.token += 1;
        self.voice.cancelled = false;
        self.voice.app.clear();
        self.voice.message.clear();
        self.voice.preview.clear();
        self.voice.partial.clear();
        let token = self.voice.token;
        #[cfg(windows)]
        {
            self.voice.browser = if shortcut && self.voice.output == "insert" {
                crate::windows::browser::Pending::capture()
            } else {
                None
            };
        }
        let mic = match Microphone::start(shortcut) {
            Ok(m) => m,
            Err(e) => {
                self.voice_notice(Stage::Error, e.to_string(), cx);
                return;
            }
        };
        if self.voice.sounds {
            platform::tone(true)
        }
        self.voice.escape = self
            .hotkeys
            .as_ref()
            .is_some_and(|h| h.register(escape_key()).is_ok());
        self.mic = Some(mic);
        let (sender, blocks) = mpsc::channel();
        self.voice.stream = Some(sender);
        self.voice.stage = Stage::Listening;
        self.voice.started = Instant::now();
        let engine = self.voice.worker.clone();
        let events = self.events.clone();
        self.voice.detected = SpeechLanguage::Auto;
        let language = self.voice.language;
        std::thread::spawn(move || {
            let result = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
                recognize(engine, |e| {
                    e.live_interactive(blocks, language, |detected, stable, partial| {
                        let text = timeline::tail_pair(stable, &[]);
                        let _ = events.try_send(Event::VoicePreview(
                            token,
                            detected,
                            text,
                            timeline::tail_pair(&[], partial),
                        ));
                    })
                })
            }))
            .unwrap_or_else(|_| Err(anyhow::anyhow!("دیکته کامل نشد.")));
            let _ = events.send_blocking(Event::Dictated(token, result));
        });
        cx.spawn(async move |this, cx| {
            let mut in_pause = true;
            loop {
                cx.background_executor()
                    .timer(Duration::from_millis(160))
                    .await;
                if !this
                    .update(cx, |s, cx| {
                        if s.voice.token != token {
                            return false;
                        }
                        let Some(mic) = s.mic.as_ref() else {
                            return false;
                        };
                        let (_, quiet, end) = mic.meter();
                        let block = mic.drain();
                        if !block.is_empty()
                            && let Some(tx) = s.voice.stream.as_ref()
                        {
                            let _ = tx.send(DictationInput::Audio(block));
                            // Send only one boundary per pause, even during long silences.
                            let paused = quiet >= 0.64;
                            if paused && !in_pause {
                                let _ = tx.send(DictationInput::Pause);
                            }
                            in_pause = paused;
                        }
                        if end
                            || s.voice.started.elapsed().as_secs() >= 300
                            || (s.voice.silence > 0 && quiet >= s.voice.silence as f32)
                        {
                            s.finish_voice(false, cx);
                            return false;
                        }
                        true
                    })
                    .unwrap_or(false)
                {
                    break;
                }
            }
        })
        .detach();
        open(cx);
        cx.notify()
    }
    pub fn voice_preview(
        &mut self,
        token: u64,
        detected: SpeechLanguage,
        text: String,
        partial: String,
    ) {
        if self.voice.token == token && self.voice.stage == Stage::Listening {
            if self.voice.language == SpeechLanguage::Auto {
                self.voice.detected = detected;
            }
            self.voice.preview = text;
            self.voice.partial = partial
        }
    }
    pub fn deliver(&mut self, token: u64, result: Result<String>, cx: &mut Context<Self>) {
        if self.voice.token != token {
            return;
        }
        self.mic.take();
        self.voice.stream.take();
        if self.voice.cancelled && !self.voice.message.is_empty() {
            self.voice_notice(Stage::Error, self.voice.message.clone(), cx);
            return;
        }
        let text = match result {
            Ok(s) if !s.trim().is_empty() => s,
            Ok(_) if self.voice.cancelled => {
                self.voice_notice(Stage::Notice, crate::i18n::tr("دیکته لغو شد").into(), cx);
                return;
            }
            Ok(_) => {
                self.voice_notice(
                    Stage::Error,
                    crate::i18n::tr("گفتاری شنیده نشد.").into(),
                    cx,
                );
                return;
            }
            Err(e) => {
                self.voice_notice(Stage::Error, e.to_string(), cx);
                return;
            }
        };
        let text = bobnevis_core::writing::Writing::from(&self.db).text(&text);
        let saved = self.db.save_voice(&text, &self.voice.app);
        if let Err(e) = &saved {
            self.state = format!("ذخیرهٔ دیکته انجام نشد. {e}");
        }
        if self.voice.cancelled {
            let message = if saved.is_ok() && self.db.keep_dictations().unwrap_or(false) {
                crate::i18n::tr("فقط در تاریخچه ذخیره شد").into()
            } else {
                crate::i18n::tr("دیکته لغو شد").into()
            };
            self.voice_notice(Stage::Notice, message, cx);
            return;
        }
        self.voice.last = Some(text.clone());
        if self.voice.output == "review" {
            self.review_voice(cx);
            return;
        }
        let pid = self.voice.target;
        use platform::Insertion;
        #[cfg(windows)]
        if self.voice.output == "insert"
            && let Some(target) = self.voice.browser.take()
        {
            // Copy once before the final field check. If another application
            // changes the clipboard, do not overwrite it or paste stale data.
            use crate::windows::browser::clipboard_sequence;
            if !Self::copy_voice(&text, cx) {
                self.review_voice(cx);
                return;
            }
            let seq = clipboard_sequence();
            if seq == 0 || cx.read_from_clipboard().and_then(|v| v.text()).as_deref() != Some(&text)
            {
                self.review_voice(cx);
                return;
            }
            cx.spawn(async move |this, cx| {
                let (target, checked) = cx
                    .background_executor()
                    .spawn(async move { (target.validate(), Instant::now()) })
                    .await;
                let _ = this.update(cx, |s, cx| {
                    if s.voice.token != token || !s.voice.working() {
                        return;
                    }
                    if s.voice.cancelled {
                        s.voice_notice(Stage::Notice, i18n::tr("دیکته لغو شد").into(), cx);
                    } else if seq != clipboard_sequence() {
                        s.review_voice(cx);
                    } else if s.voice.output == "insert"
                        && checked.elapsed() < Duration::from_millis(60)
                        && target.is_some_and(|t| t.paste(seq))
                    {
                        s.insertion_notice(Insertion::PasteRequested, text, cx);
                    } else if seq == clipboard_sequence() {
                        s.voice_notice(
                            Stage::Notice,
                            i18n::tr("کپی شد · برای درج، جای‌گذاری کنید").into(),
                            cx,
                        );
                    } else {
                        s.review_voice(cx);
                    }
                });
            })
            .detach();
            return;
        }
        let insertion = if self.voice.output != "insert" {
            Insertion::Failed
        } else if pid > 0 {
            platform::insert(pid, &text)
        } else if pid == -1
            && self.voice.target_sheet
                == Some((self.generation, self.current.as_ref().map(|e| e.id)))
            && (cfg!(target_os = "macos")
                || self.transcript.as_ref().is_none_or(|t| t.words.is_empty()))
            && self.org.pane == Pane::Project
            && !self.busy
            && self.tools.edit == Edit::Closed
        {
            #[cfg(target_os = "macos")]
            {
                self.editor
                    .as_ref()
                    .is_some_and(|editor| editor.insert(&text))
                    .into()
            }
            #[cfg(not(target_os = "macos"))]
            {
                let mut body = self.doc.body.clone();
                if !body.is_empty() {
                    body.push('\n')
                }
                body.push_str(&text);
                self.receive(Event::Edited(self.generation, body), cx)
                    .is_ok()
                    .into()
            }
        } else {
            Insertion::Failed
        };
        self.insertion_notice(insertion, text, cx);
    }

    fn review_voice(&mut self, cx: &mut Context<Self>) {
        self.release_escape();
        self.voice.stage = Stage::Review;
        cx.notify();
    }

    fn copy_voice(text: &str, cx: &mut gpui::App) -> bool {
        if text.contains('\0') {
            return false;
        }
        cx.write_to_clipboard(ClipboardItem::new_string(text.to_owned()));
        cx.read_from_clipboard()
            .and_then(|item| item.text())
            .as_deref()
            == Some(text)
    }

    fn insertion_notice(
        &mut self,
        insertion: platform::Insertion,
        text: String,
        cx: &mut Context<Self>,
    ) {
        use platform::Insertion;
        let message = match insertion {
            Insertion::Inserted => crate::i18n::tr("انجام شد"),
            Insertion::PasteRequested => {
                crate::i18n::tr("درخواست جای‌گذاری فرستاده شد · متن کپی شد")
            }
            Insertion::Failed => {
                #[cfg(target_os = "linux")]
                if std::env::var_os("WAYLAND_DISPLAY").is_some() && cx.active_window().is_none() {
                    self.review_voice(cx);
                    return;
                }
                if !Self::copy_voice(&text, cx) {
                    self.review_voice(cx);
                    return;
                }
                #[cfg(target_os = "macos")]
                if self.voice.output == "insert" && self.voice.target == 0 && !editor::accessible()
                {
                    self.voice_notice(
                        Stage::Access,
                        crate::i18n::tr("کپی شد · دسترسی درج متن لازم است").into(),
                        cx,
                    );
                    return;
                }
                if self.voice.output == "copy" {
                    crate::i18n::tr("کپی شد")
                } else {
                    crate::i18n::tr("کپی شد · برای درج، جای‌گذاری کنید")
                }
            }
        };
        self.voice_notice(Stage::Notice, message.into(), cx);
    }
}

#[derive(Default)]
struct Beak {
    extension: f32,
}
impl Beak {
    fn pose(&self) -> u8 {
        (self.extension * pip::LAST_POSE as f32).round() as u8
    }
    fn update(&mut self, level: f32) {
        let target = pip::extension(level);
        let response = if target > self.extension { 0.64 } else { 0.41 };
        self.extension += response * (target - self.extension);
    }
}

// Three short syllables and a rest. Settings preview never opens the mic.
fn demo_level(seconds: f32) -> f32 {
    let time = seconds % 1.94;
    [0.35, 0.74, 1.11]
        .into_iter()
        .zip([0.6, 0.94, 0.47])
        .map(|(beat, strength)| (1. - ((time - beat) / 0.17).abs()).max(0.) * strength)
        .sum()
}

struct Panel {
    beak: Beak,
    second: u64,
    owner: WeakEntity<Desktop>,
    focus: FocusHandle,
}
fn open(cx: &mut Context<Desktop>) {
    let owner = cx.weak_entity();
    cx.defer(move |cx| {
        let Some(app) = owner.upgrade() else { return };
        if !app.read(cx).voice.visible()
            || cx.windows().iter().any(|w| w.downcast::<Panel>().is_some())
        {
            return;
        }
        let size = size(px(470.), px(78.));
        let mut bounds = Bounds::centered(None, size, cx);
        if let Some(display) = cx.primary_display() {
            bounds.origin.y = display.visible_bounds().bottom() - size.height - px(26.);
        }
        let options = WindowOptions {
            kind: WindowKind::PopUp,
            focus: false,
            titlebar: None,
            is_resizable: false,
            window_background: WindowBackgroundAppearance::Transparent,
            window_bounds: Some(WindowBounds::Windowed(bounds)),
            ..Default::default()
        };
        let watcher = app.clone();
        let result = cx.open_window(options, move |window, cx| {
            window.set_window_title(crate::i18n::tr("دیکته"));
            #[cfg(target_os = "macos")]
            editor::borderless_panel(window);
            #[cfg(windows)]
            crate::windows::nonactivating_panel(window);
            let weak = owner.clone();
            window.on_window_should_close(cx, move |_, cx| {
                let _ = weak.update(cx, |s, cx| s.cancel_voice(cx));
                true
            });
            cx.new(|cx| {
                let focus = cx.focus_handle();
                window.focus(&focus, cx);
                cx.observe_in(&watcher, window, |_, app, w, cx| {
                    if !app.read(cx).voice.visible() {
                        w.remove_window()
                    } else {
                        cx.notify()
                    }
                })
                .detach();
                cx.spawn(async move |this, cx| {
                    loop {
                        cx.background_executor()
                            .timer(Duration::from_millis(33))
                            .await;
                        if this
                            .update(cx, |panel: &mut Panel, cx| panel.tick(cx))
                            .is_err()
                        {
                            break;
                        }
                    }
                })
                .detach();
                Panel {
                    owner,
                    focus,
                    beak: Beak::default(),
                    second: if watcher.read(cx).voice.stage == Stage::Preview {
                        8
                    } else {
                        0
                    },
                }
            })
        });
        cx.spawn(async move |cx| {
            if let Err(e) = result.await {
                app.update(cx, |s, cx| {
                    s.cancel_voice(cx);
                    s.state = e.to_string();
                });
            }
        })
        .detach();
    });
}
impl Panel {
    fn tick(&mut self, cx: &mut Context<Self>) {
        let Some(owner) = self.owner.upgrade() else {
            return;
        };
        let app = owner.read(cx);
        let elapsed = app.voice.started.elapsed();
        let level = match app.voice.stage {
            Stage::Preview => demo_level(elapsed.as_secs_f32()),
            Stage::Listening => app.mic.as_ref().map_or(0., |mic| mic.meter().0),
            _ => return,
        };
        let old = self.beak.pose();
        if !cx.reduce_motion() {
            self.beak.update(level);
        }
        let second = if app.voice.stage == Stage::Preview {
            8
        } else {
            elapsed.as_secs()
        };
        if old != self.beak.pose() || self.second != second {
            self.second = second;
            cx.notify();
        }
    }

    fn languages(&self, voice: &Voice, cx: &Context<Self>) -> Div {
        use SpeechLanguage::Auto;
        let detected = if voice.stage == Stage::Listening {
            voice.detected
        } else {
            Auto
        };
        language_switch(voice.language, detected, |language| {
            cx.listener(move |panel, _, _, cx| {
                let _ = panel.owner.update(cx, |app, cx| {
                    let language = app.voice.click_language(language);
                    if let Err(e) = app.db.remember("dictation_language", language.code()) {
                        app.state = e.to_string();
                    }
                    app.set_dictation_language(language);
                    cx.notify();
                });
            })
        })
    }

    fn finish(&mut self, cx: &mut Context<Self>) {
        let _ = self.owner.update(cx, |app, cx| match app.voice.stage {
            Stage::Listening => app.finish_voice(false, cx),
            Stage::Working => (), // A second click must never cancel delivery.
            _ => app.cancel_voice(cx),
        });
    }

    fn close(&mut self, cx: &mut Context<Self>) {
        let _ = self.owner.update(cx, |s, cx| s.cancel_voice(cx));
    }
}
impl Render for Panel {
    fn render(&mut self, w: &mut Window, cx: &mut Context<Self>) -> impl IntoElement {
        let Some(owner) = self.owner.upgrade() else {
            w.remove_window();
            return div();
        };
        let app = owner.read(cx);
        app.appearance.apply(w.appearance());
        let v = &app.voice;
        let stage = v.stage;
        let live = matches!(stage, Stage::Listening | Stage::Preview);
        let rtl = !i18n::english();
        let p = palette();
        let status = match stage {
            Stage::Listening => i18n::tr("در حال شنیدن"),
            Stage::Working => i18n::tr("در حال نوشتن…"),
            Stage::Preview => i18n::tr("پیش‌نمایش دیکته"),
            Stage::Error => i18n::tr("دیکته"),
            _ => i18n::tr("باب‌نویس"),
        };
        let header = div()
            .flex()
            .items_center()
            .h(px(20.))
            .gap(px(8.))
            .when(rtl, |d| d.flex_row_reverse())
            .text_size(px(12.))
            .line_height(px(19.))
            .font_weight(FontWeight::MEDIUM)
            .text_color(rgb(if stage == Stage::Error {
                p.warning
            } else {
                p.ink
            }))
            .child(status)
            .when(live, |d| {
                d.child(
                    div()
                        .text_color(rgb(p.muted))
                        .child(view::time(self.second as f32)),
                )
            });
        let (fixed, pending) = match stage {
            Stage::Preview => (i18n::tr("این یک نمونهٔ"), i18n::tr("دیکته است.")),
            Stage::Listening | Stage::Working => (v.preview.as_str(), v.partial.as_str()),
            Stage::Review => (v.last.as_deref().unwrap_or_default(), ""),
            _ => (v.message.as_str(), ""),
        };
        let lines = if fixed.is_empty() && pending.is_empty() && live {
            vec![(i18n::tr("شروع به صحبت کنید…").to_owned(), 0)]
        } else {
            preview_rows(fixed, pending)
        };
        let text = div()
            .flex()
            .flex_col()
            .flex_1()
            .min_w_0()
            .gap(px(2.))
            .child(header)
            .children(lines.into_iter().map(|(line, stable)| {
                let rtl_line = live::is_rtl(&line);
                let len = line.len();
                let styled = StyledText::new(line).with_highlights((stable < len).then_some((
                    stable..len,
                    HighlightStyle {
                        color: Some(rgb(p.muted).into()),
                        ..Default::default()
                    },
                )));
                div()
                    .font_family(settings::PLEX)
                    .font_weight(FontWeight::NORMAL)
                    .text_size(px(13.))
                    .line_height(px(19.))
                    .truncate()
                    .when(rtl_line, |d| d.text_right())
                    .child(styled)
            }));
        let finish = div()
            .id("voice-finish")
            .flex()
            .items_center()
            .justify_center()
            .h(px(31.))
            .px(px(13.))
            .rounded_full()
            .bg(rgb(p.accent))
            .text_color(rgb(p.on_accent))
            .text_size(px(13.))
            .font_weight(FontWeight::SEMIBOLD)
            .shadow(vec![
                BoxShadow::new(px(0.), px(2.), rgb(p.accent).opacity(0.25).into())
                    .blur_radius(px(7.)),
            ])
            .child(i18n::tr("پایان"))
            .when(stage == Stage::Working, |d| d.opacity(0.55))
            .when(stage != Stage::Working, |d| {
                d.hover(|v| v.bg(rgb(p.active)))
                    .active(|v| v.opacity(0.8))
                    .cursor_pointer()
                    .on_click(cx.listener(|s, _, _, cx| s.finish(cx)))
            });
        let actions = div()
            .flex()
            .flex_col()
            .items_center()
            .gap(px(2.))
            .flex_none()
            .child(finish)
            .when(matches!(stage, Stage::Access | Stage::Review), |d| {
                d.child(
                    div()
                        .id("voice-extra")
                        .text_size(px(12.))
                        .text_color(rgb(p.ink))
                        .rounded_full()
                        .px(px(6.))
                        .hover(|d| d.bg(rgb(p.hover)))
                        .cursor_pointer()
                        .child(if stage == Stage::Access {
                            i18n::tr("دسترسی")
                        } else {
                            i18n::tr("کپی")
                        })
                        .on_click(cx.listener(|s, _, _, cx| {
                            let _ = s.owner.update(cx, |app, cx| {
                                match app.voice.stage {
                                    Stage::Access => {
                                        #[cfg(target_os = "macos")]
                                        editor::permission(2);
                                    }
                                    Stage::Review => {
                                        if let Some(text) = &app.voice.last
                                            && !Desktop::copy_voice(text, cx)
                                        {
                                            return;
                                        }
                                    }
                                    _ => return,
                                }
                                app.cancel_voice(cx);
                            });
                        })),
                )
            });
        div()
            .track_focus(&self.focus)
            .size_full()
            .font_family("Vazirmatn")
            .on_action(cx.listener(|s, _: &commands::Dismiss, _, cx| s.close(cx)))
            .on_action(cx.listener(|s, _: &commands::Close, _, cx| s.close(cx)))
            .child(
                div()
                    .size_full()
                    .rounded(px(19.))
                    .bg(rgb(p.raised))
                    .text_color(rgb(p.ink))
                    .flex()
                    .items_center()
                    .when(rtl, |d| d.flex_row_reverse())
                    .gap(px(9.))
                    .px(px(11.))
                    .child(pip::portrait(if live { self.beak.pose() } else { 0 }, cx))
                    .child(text)
                    .child(div().h(px(30.)).w(px(1.)).bg(rgb(p.line)))
                    .child(self.languages(v, cx))
                    .child(actions),
            )
    }
}

// Shape the rolling transcript as one phrase, then dim only tentative bytes.
// Keep each logical line separate so bidi shaping cannot reverse their order.
fn preview_rows(fixed: &str, pending: &str) -> Vec<(String, usize)> {
    let mut rows = Vec::new();
    let mut line = String::new();
    let mut stable = 0;
    let mut width = 0;
    for (part, committed) in [(fixed, true), (pending, false)] {
        for word in part.split_whitespace() {
            let count = word.chars().count();
            if width > 0 && width + 1 + count > 24 {
                rows.push((std::mem::take(&mut line), stable));
                stable = 0;
                width = 0;
            }
            if width > 0 {
                line.push(' ');
                width += 1;
            }
            line.push_str(word);
            width += count;
            if committed {
                stable = line.len();
            }
        }
    }
    if !line.is_empty() {
        rows.push((line, stable));
    }
    rows.drain(..rows.len().saturating_sub(2));
    rows
}
#[cfg(test)]
mod tests {
    use super::{Duration, Instant, Library, Voice};
    #[test]
    fn detected_language_does_not_lock_and_a_second_click_unlocks() {
        use super::SpeechLanguage::{Auto, English, Persian};
        let db = Library::open(std::path::Path::new(":memory:")).unwrap();
        db.remember("language", "fa").unwrap();
        let mut v = Voice::new(&db);
        assert_eq!(v.language, Auto);
        v.detected = English;
        let lock = v.click_language(English);
        assert_eq!(lock, English);
        db.remember("dictation_language", lock.code()).unwrap();
        let v = Voice::new(&db);
        assert_eq!(v.language, English);
        assert_eq!(v.click_language(Persian), Persian);
        assert_eq!(v.click_language(English), Auto);
    }

    #[test]
    fn beak_tracks_speech_and_settles_without_room_noise() {
        let mut beak = super::Beak::default();
        for _ in 0..15 {
            beak.update(0.05);
        }
        assert_eq!(beak.pose(), 0);
        beak.update(0.33);
        let quiet = beak.pose();
        assert!(quiet > 0);
        for _ in 0..5 {
            beak.update(1.);
        }
        assert_eq!(beak.pose(), super::pip::LAST_POSE);
        beak.update(0.);
        assert!(beak.pose() > quiet && beak.pose() < super::pip::LAST_POSE);
        for _ in 0..7 {
            beak.update(0.);
        }
        assert_eq!(beak.pose(), 0);
    }
    #[test]
    fn single_preview_keeps_the_stable_boundary_and_latest_words() {
        let rows = super::preview_rows("سلام دنیا", "این یک تست");
        assert_eq!(rows, vec![("سلام دنیا این یک تست".into(), "سلام دنیا".len())]);
        let rows = super::preview_rows(
            "one two three four five six seven eight nine ten eleven twelve",
            "🐧 thirteen",
        );
        assert_eq!(rows.len(), 2);
        let (last, boundary) = rows.last().unwrap();
        assert_eq!(last[*boundary..].trim(), "🐧 thirteen");
    }
    #[test]
    fn tap_hold_and_repeat_edges() {
        let db = Library::open(std::path::Path::new(":memory:")).unwrap();
        let mut v = Voice::new(&db);
        let now = Instant::now();
        let at = |ms| now + Duration::from_millis(ms);
        let audio = |ms| Some(Duration::from_millis(ms));
        v.started = now;
        assert!(v.transition(true, None, true, at(0)));
        assert!(!v.transition(true, audio(50), false, at(50)));
        assert!(!v.transition(false, audio(90), false, at(90)));
        // A second down/up from a bouncing shortcut must not finish the tap.
        assert!(!v.transition(true, audio(100), false, at(100)));
        assert!(!v.transition(false, audio(120), false, at(120)));
        assert!(v.transition(true, audio(800), false, at(800)));
        assert!(!v.transition(false, None, false, at(830)));
        for (held, samples, stop) in [
            (601, 601, false),
            (999, 999, false),
            (1500, 100, false),
            (1000, 1000, true),
            (2000, 1900, true),
        ] {
            assert!(v.transition(true, None, true, now));
            assert_eq!(v.transition(false, audio(samples), false, at(held)), stop);
        }
        v.trigger = "toggle".into();
        assert!(v.transition(true, None, true, now));
        assert!(!v.transition(false, audio(1800), false, at(1800)));
        assert!(v.transition(true, audio(1900), false, at(1900)));
        assert!(!v.transition(false, None, false, at(2000)));
        v.trigger = "hold".into();
        assert!(v.transition(true, None, true, now));
        assert!(v.transition(false, audio(20), false, at(20)));
        v.trigger = "off".into();
        assert!(!v.transition(true, None, true, now));
    }
}

pub fn language_switch<F>(
    mode: SpeechLanguage,
    detected: SpeechLanguage,
    listener: impl Fn(SpeechLanguage) -> F,
) -> Div
where
    F: Fn(&ClickEvent, &mut Window, &mut App) + 'static,
{
    use SpeechLanguage::{Auto, English, Persian};
    let p = palette();
    let choices = [(English, "EN"), (Persian, "فا")];
    div()
        .flex()
        .flex_none()
        .items_center()
        .p(px(3.))
        .gap(px(2.))
        .rounded_full()
        .bg(rgb(p.bg))
        .children(choices.into_iter().map(|(language, label)| {
            let selected = mode == language;
            let hearing = mode == Auto && detected == language;
            div()
                .id(language.code())
                .flex()
                .items_center()
                .justify_center()
                .w(px(35.))
                .h(px(26.))
                .text_size(px(12.))
                .font_weight(FontWeight::SEMIBOLD)
                .rounded_full()
                .cursor_pointer()
                .text_color(rgb(p.muted))
                .when(selected, |d| {
                    d.bg(rgb(p.accent)).text_color(rgb(p.on_accent))
                })
                .when(hearing, |d| {
                    d.border_1()
                        .border_color(rgb(p.accent))
                        .text_color(rgb(p.accent))
                })
                .when(!selected, |d| d.hover(|d| d.bg(rgb(p.hover))))
                .child(label)
                .on_click(listener(language))
        }))
}
