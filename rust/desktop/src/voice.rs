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
}
pub struct Voice {
    pub trigger: String,
    pub output: String,
    pub silence: u64,
    pub last: Option<String>,
    stage: Stage,
    down: bool,
    token: u64,
    started: Instant,
}
impl Voice {
    pub fn reset_key(&mut self) {
        self.down = false;
    }
    pub fn new(db: &Library) -> Self {
        let pref = |key, default: &str| {
            db.preference(key)
                .ok()
                .flatten()
                .unwrap_or_else(|| default.into())
        };
        Self {
            trigger: pref("trigger", "hold"),
            output: pref("output", "insert"),
            silence: pref("silence", "0").parse().unwrap_or(0),
            last: None,
            stage: Stage::Idle,
            down: false,
            token: 0,
            started: Instant::now(),
        }
    }
    pub fn visible(&self) -> bool {
        self.stage != Stage::Idle
    }
    fn transition(&mut self, pressed: bool, shortcut_listening: bool, idle: bool) -> bool {
        if self.down == pressed {
            return false;
        }
        self.down = pressed;
        match self.trigger.as_str() {
            "hold" => {
                if pressed {
                    idle
                } else {
                    shortcut_listening
                }
            }
            "toggle" => pressed && (idle || shortcut_listening),
            _ => false,
        }
    }
}
impl Desktop {
    pub fn shortcut(&mut self, pressed: bool, cx: &mut Context<Self>) {
        if self.voice.transition(
            pressed,
            self.mic.as_ref().is_some_and(|m| m.shortcut),
            !self.active(),
        ) {
            self.dictate(true, cx)
        }
    }
    pub fn preview_voice(&mut self, cx: &mut Context<Self>) {
        if !self.active() {
            self.voice.stage = Stage::Preview;
            open(cx);
            cx.notify();
        }
    }
    pub fn cancel_voice(&mut self, cx: &mut Context<Self>) {
        if !self.voice.visible() {
            return;
        }
        self.mic.take();
        if self.voice.stage == Stage::Working {
            self.busy = false;
        }
        self.voice.token += 1;
        self.voice.stage = Stage::Idle;
        cx.notify();
    }
    pub fn dictate(&mut self, shortcut: bool, cx: &mut Context<Self>) {
        if self.busy || self.stop.is_some() || self.tools.edit != Edit::Closed {
            return;
        }
        if std::env::var_os("BOBNEVIS_PREVIEW").is_some() {
            self.preview_voice(cx);
            return;
        }
        if let Some(mic) = self.mic.take() {
            let pid = mic.target;
            let data = match mic.finish() {
                Ok(samples) => samples,
                Err(err) => {
                    self.voice_error(err, cx);
                    return;
                }
            };
            self.busy = true;
            self.voice.stage = Stage::Working;
            let (events, engine, token) =
                (self.events.clone(), self.engine.clone(), self.voice.token);
            std::thread::spawn(move || {
                let r = recognize(engine, |e| Ok(e.dictation(&data)?.text()));
                let _ = events.send_blocking(Event::Dictated(token, pid, r));
            });
        } else {
            self.player = None;
            self.voice.token += 1;
            let pid = if shortcut && self.voice.output == "insert" {
                platform::target()
            } else if shortcut {
                0
            } else {
                -1
            };
            match Microphone::start(pid, shortcut) {
                Ok(mic) => self.mic = Some(mic),
                Err(err) => {
                    self.voice_error(err, cx);
                    return;
                }
            }
            self.voice.stage = Stage::Listening;
            self.voice.started = Instant::now();
            let token = self.voice.token;
            // Silence and the five-minute ceiling also work when the HUD is hidden.
            cx.spawn(async move |this, cx| {
                loop {
                    cx.background_executor()
                        .timer(Duration::from_millis(150))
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
                            let elapsed = s.voice.started.elapsed().as_secs();
                            if end
                                || elapsed >= 300
                                || (s.voice.silence > 0 && quiet >= s.voice.silence as f32)
                            {
                                s.dictate(mic.shortcut, cx);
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
        }
        cx.notify()
    }
    fn voice_error(&mut self, err: anyhow::Error, cx: &mut Context<Self>) {
        self.state = err.to_string();
        self.voice.stage = Stage::Error;
        open(cx);
        cx.notify();
    }
    pub fn deliver(
        &mut self,
        token: u64,
        pid: i32,
        result: Result<String>,
        cx: &mut Context<Self>,
    ) {
        if token != self.voice.token || self.voice.stage != Stage::Working {
            return;
        }
        self.busy = false;
        let text = match result {
            Ok(text) if !text.trim().is_empty() => text,
            Ok(_) => {
                self.voice_error(anyhow::anyhow!("گفتاری شنیده نشد."), cx);
                return;
            }
            Err(err) => {
                self.voice_error(err, cx);
                return;
            }
        };
        let sent = match self.voice.output.as_str() {
            "copy" => {
                cx.write_to_clipboard(ClipboardItem::new_string(text.clone()));
                true
            }
            "insert" if pid > 0 => platform::insert(pid, &text),
            "insert" if pid == -1 && self.org.pane == Pane::Project => {
                #[cfg(target_os = "macos")]
                {
                    self.editor.as_ref().is_some_and(|e| e.insert(&text))
                }
                #[cfg(not(target_os = "macos"))]
                {
                    let mut body = self.doc.body.clone();
                    if !body.is_empty() {
                        body.push('\n');
                    }
                    body.push_str(&text);
                    self.receive(Event::Edited(self.generation, body), cx)
                        .is_ok()
                }
            }
            _ => false,
        };
        if let Err(e) = self.db.save_dictation(&text) {
            self.state = format!("ذخیرهٔ دیکته انجام نشد. {e}");
        }
        self.voice.last = Some(text);
        self.voice.stage = if sent { Stage::Idle } else { Stage::Review };
        cx.notify();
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
        let size = size(px(323.), px(56.));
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
            window.set_window_title("دیکته");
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
            Stage::Working => "در حال نوشتن…".into(),
            Stage::Review => app.voice.last.clone().unwrap_or_default(),
            Stage::Error => app.state.clone(),
            Stage::Preview => "پیش‌نمایش دیکته".into(),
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
                    .rounded_full()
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
                            .truncate()
                            .child(label),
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
                            view::button("finish", "پایان")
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
                            view::button("copy", "کپی")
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
                    .when(!listening && stage != Stage::Review, |d| {
                        d.child(view::icon("mic").text_color(rgb(p.accent))).pr_2()
                    }),
            )
    }
}
#[cfg(test)]
mod tests {
    use super::{Library, Voice};
    #[test]
    fn shortcut_edges_ignore_repeats_and_manual_sessions() {
        let db = Library::open(std::path::Path::new(":memory:")).unwrap();
        let mut v = Voice::new(&db);
        assert!(v.transition(true, false, true));
        assert!(!v.transition(true, true, false));
        assert!(v.transition(false, true, false));
        assert!(!v.transition(true, false, false));
        assert!(!v.transition(false, false, false));
        v.trigger = "toggle".into();
        assert!(v.transition(true, false, true));
        assert!(!v.transition(false, true, false));
        assert!(v.transition(true, true, false));
        assert!(!v.transition(false, false, true));
        v.trigger = "off".into();
        assert!(!v.transition(true, false, true));
    }
}
