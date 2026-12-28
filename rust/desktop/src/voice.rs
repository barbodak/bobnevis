use super::*;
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
    stream: Option<mpsc::Sender<Vec<f32>>>,
    target: i32,
    app: String,
    preview: String,
    partial: String,
    message: String,
    cancelled: bool,
    escape: bool,
}
impl Voice {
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
            output: if pref("output", "insert") == "copy" {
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
            target: 0,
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
    // Timestamp at key dispatch. Device startup and a busy UI must not turn a tap into a hold.
    fn transition(&mut self, pressed: bool, listening: bool, idle: bool, now: Instant) -> bool {
        if pressed {
            if self.down.is_some() {
                return false;
            }
            self.down = Some(now);
            match self.trigger.as_str() {
                "hybrid" | "toggle" => idle || listening,
                "hold" => idle,
                _ => false,
            }
        } else {
            let Some(down) = self.down.take() else {
                return false;
            };
            listening
                && (self.trigger == "hold"
                    || (self.trigger == "hybrid"
                        && now.saturating_duration_since(down) > Duration::from_millis(600)))
        }
    }
}
pub fn escape_key() -> HotKey {
    HotKey::new(None, Code::Escape)
}
impl Desktop {
    pub fn shortcut(&mut self, pressed: bool, now: Instant, cx: &mut Context<Self>) {
        if self.voice.transition(
            pressed,
            self.mic.is_some(),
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
            self.voice.stage = Stage::Preview;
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
        if !cancel {
            self.voice.app = platform::destination_name();
            if self.voice.output == "insert" {
                self.voice.target = platform::target();
                #[cfg(not(target_os = "macos"))]
                if !mic.shortcut && self.voice.target == 0 {
                    self.voice.target = -1;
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
                        let _ = sender.send(data);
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
        if self.voice.output == "insert"
            && !editor::accessible()
            && self.db.preference("asked_ax").ok().flatten().is_none()
        {
            editor::permission(2);
            let _ = self.db.remember("asked_ax", "yes");
        }
        self.player = None;
        self.voice.token += 1;
        self.voice.cancelled = false;
        self.voice.app.clear();
        self.voice.message.clear();
        self.voice.preview.clear();
        self.voice.partial.clear();
        let token = self.voice.token;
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
        let language = self.language.clone();
        std::thread::spawn(move || {
            let result = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
                recognize(engine, |e| {
                    e.live(blocks, &language, |stable, partial| {
                        let text = timeline::tail_pair(stable, &[]);
                        let _ = events.try_send(Event::VoicePreview(
                            token,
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
                            let _ = tx.send(block);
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
    pub fn voice_preview(&mut self, token: u64, text: String, partial: String) {
        if self.voice.token == token && self.voice.stage == Stage::Listening {
            self.voice.preview = text;
            self.voice.partial = partial
        }
    }
    pub fn deliver(&mut self, token: u64, result: Result<String>, cx: &mut Context<Self>) {
        if self.voice.token != token {
            return;
        }
        self.release_escape();
        self.mic.take();
        self.voice.stream.take();
        let text = match result {
            Ok(s) if !s.trim().is_empty() => s,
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
            let message = if !self.voice.message.is_empty() {
                self.voice.message.clone()
            } else if saved.is_ok() && self.db.keep_dictations().unwrap_or(false) {
                crate::i18n::tr("فقط در تاریخچه ذخیره شد").into()
            } else {
                crate::i18n::tr("دیکته لغو شد").into()
            };
            self.voice_notice(Stage::Notice, message, cx);
            return;
        }
        self.voice.last = Some(text.clone());
        if self.voice.output == "review" {
            self.voice.stage = Stage::Review;
            cx.notify();
            return;
        }
        let pid = self.voice.target;
        let inserted = if self.voice.output != "insert" {
            false
        } else if pid > 0 {
            platform::insert(pid, &text)
        } else if pid == -1
            && self.org.pane == Pane::Project
            && !self.busy
            && self.tools.edit == Edit::Closed
        {
            #[cfg(target_os = "macos")]
            {
                self.editor
                    .as_ref()
                    .is_some_and(|editor| editor.insert(&text))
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
            }
        } else {
            false
        };
        let message = if inserted {
            crate::i18n::tr("انجام شد")
        } else {
            cx.write_to_clipboard(ClipboardItem::new_string(text));
            #[cfg(target_os = "macos")]
            if self.voice.output == "insert" && pid == 0 && !editor::accessible() {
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
        };
        self.voice_notice(Stage::Notice, message.into(), cx);
    }
}

struct Panel {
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
        let size = size(px(408.), px(85.));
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
                // One timer per panel. Redraw only the small meter during capture.
                cx.spawn(async move |this, cx| {
                    loop {
                        cx.background_executor()
                            .timer(Duration::from_millis(85))
                            .await;
                        if this
                            .update(cx, |s: &mut Panel, cx| {
                                if s.owner
                                    .upgrade()
                                    .is_some_and(|app| app.read(cx).mic.is_some())
                                {
                                    cx.notify();
                                }
                            })
                            .is_err()
                        {
                            break;
                        }
                    }
                })
                .detach();
                Panel { owner, focus }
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
        let stage = app.voice.stage;
        let listening = stage == Stage::Listening;
        let label = match stage {
            Stage::Listening => view::time(app.voice.started.elapsed().as_secs_f32()),
            Stage::Working => crate::i18n::tr("در حال نوشتن…").into(),
            Stage::Review => app.voice.last.clone().unwrap_or_default(),
            Stage::Notice | Stage::Error | Stage::Access => app.voice.message.clone(),
            Stage::Preview => crate::i18n::tr("پیش‌نمایش دیکته").into(),
            Stage::Idle => String::new(),
        };
        let level = app.mic.as_ref().map(|m| m.meter().0).unwrap_or(0.);
        let p = palette();
        div()
            .track_focus(&self.focus)
            .size_full()
            .p_1()
            .font_family("Vazirmatn")
            .on_action(cx.listener(|s, _: &commands::Dismiss, _, cx| s.close(cx)))
            .on_action(cx.listener(|s, _: &commands::Close, _, cx| s.close(cx)))
            .child(
                div()
                    .size_full()
                    .rounded_xl()
                    .bg(rgb(p.raised))
                    .text_color(rgb(p.ink))
                    .border_1()
                    .border_color(rgb(p.line))
                    .flex()
                    .items_center()
                    .gap_2()
                    .px_2()
                    .child(
                        view::button("cancel", "×")
                            .rounded_full()
                            .on_click(cx.listener(|s, _, _, cx| s.close(cx))),
                    )
                    .child(
                        div()
                            .flex_1()
                            .min_w_0()
                            .text_sm()
                            .text_center()
                            .flex()
                            .flex_col()
                            .justify_center()
                            .child(div().truncate().child(label))
                            .when(
                                listening
                                    && (!app.voice.preview.is_empty()
                                        || !app.voice.partial.is_empty()),
                                |d| {
                                    d.child(
                                        div()
                                            .text_color(rgb(p.muted))
                                            .text_right()
                                            .line_height(px(19.))
                                            .max_h(px(39.))
                                            .overflow_hidden()
                                            .flex()
                                            .flex_col()
                                            .items_end()
                                            .when(!app.voice.preview.is_empty(), |d| {
                                                d.child(
                                                    div().text_color(rgb(p.ink)).truncate().child(
                                                        timeline::preview_lines(
                                                            &app.voice.preview,
                                                            23,
                                                        )
                                                        .pop()
                                                        .unwrap_or_default(),
                                                    ),
                                                )
                                            })
                                            .when(!app.voice.partial.is_empty(), |d| {
                                                d.child(
                                                    div().truncate().child(
                                                        timeline::preview_lines(
                                                            &app.voice.partial,
                                                            23,
                                                        )
                                                        .pop()
                                                        .unwrap_or_default(),
                                                    ),
                                                )
                                            }),
                                    )
                                },
                            ),
                    )
                    .when(listening || stage == Stage::Preview, |d| {
                        d.child(div().flex().gap_1().items_center().children(
                            [0.3, 0.65, 1., 0.55, 0.8, 0.4].into_iter().map(|weight| {
                                let amplitude = if listening { level } else { 0.65 };
                                div()
                                    .w(px(3.))
                                    .h(px(4. + weight * 25. * amplitude))
                                    .rounded_full()
                                    .bg(rgb(p.accent))
                            }),
                        ))
                    })
                    .when(listening, |d| {
                        d.child(
                            view::button("finish", crate::i18n::tr("پایان"))
                                .rounded_full()
                                .bg(rgb(p.accent))
                                .text_color(rgb(p.on_accent))
                                .on_click(cx.listener(|s, _, _, cx| {
                                    let _ = s.owner.update(cx, |app, cx| app.dictate(false, cx));
                                })),
                        )
                    })
                    .when(stage == Stage::Review, |d| {
                        d.child(
                            view::button("copy", crate::i18n::tr("کپی"))
                                .rounded_full()
                                .text_color(rgb(p.accent))
                                .on_click(cx.listener(|s, _, _, cx| {
                                    let _ = s.owner.update(cx, |app, cx| {
                                        if let Some(text) = &app.voice.last {
                                            cx.write_to_clipboard(ClipboardItem::new_string(
                                                text.clone(),
                                            ));
                                        }
                                        app.cancel_voice(cx);
                                    });
                                })),
                        )
                    })
                    .when(stage == Stage::Access, |d| {
                        d.child(
                            view::button("allow-insertion", crate::i18n::tr("دسترسی"))
                                .rounded_full()
                                .bg(rgb(p.accent))
                                .text_color(rgb(p.on_accent))
                                .on_click(cx.listener(|s, _, _, cx| {
                                    s.close(cx);
                                    #[cfg(target_os = "macos")]
                                    editor::permission(2);
                                })),
                        )
                    })
                    .when(
                        !listening && stage != Stage::Review && stage != Stage::Access,
                        |d| d.child(view::icon("mic").text_color(rgb(p.accent))).pr_2(),
                    ),
            )
    }
}
#[cfg(test)]
mod tests {
    use super::{Duration, Instant, Library, Voice};
    #[test]
    fn tap_hold_and_repeat_edges() {
        let db = Library::open(std::path::Path::new(":memory:")).unwrap();
        let mut v = Voice::new(&db);
        let now = Instant::now();
        let at = |ms| now + Duration::from_millis(ms);
        assert!(v.transition(true, false, true, at(0)));
        assert!(!v.transition(true, true, false, at(50)));
        assert!(!v.transition(false, true, false, at(90)));
        assert!(v.transition(true, true, false, at(800)));
        assert!(!v.transition(false, false, false, at(830)));
        for ms in [599, 600, 601, 1500] {
            assert!(v.transition(true, false, true, now));
            assert_eq!(v.transition(false, true, false, at(ms)), ms > 600);
        }
        v.trigger = "toggle".into();
        assert!(v.transition(true, false, true, now));
        assert!(!v.transition(false, true, false, at(1800)));
        v.trigger = "hold".into();
        assert!(v.transition(true, false, true, now));
        assert!(v.transition(false, true, false, at(20)));
        v.trigger = "off".into();
        assert!(!v.transition(true, false, true, now));
    }
}
