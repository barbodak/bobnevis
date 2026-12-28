use super::*;
use view::{action, button, digits, icon};

#[derive(Clone, Copy, PartialEq, Eq)]
enum Tab {
    General,
    Dictation,
    About,
}

struct Settings {
    owner: WeakEntity<Desktop>,
    focus: FocusHandle,
    tab: Tab,
    tour: Option<usize>,
    capturing: bool,
    message: String,
}

impl Desktop {
    pub fn settings(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        self.open_preferences(window, false, cx)
    }
    pub fn guide(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        self.open_preferences(window, true, cx)
    }
    fn open_preferences(&mut self, window: &mut Window, tour: bool, cx: &mut Context<Self>) {
        let owner = cx.weak_entity();
        let bounds = Bounds::centered(
            window.display(cx).map(|d| d.id()),
            size(px(660.), px(584.)),
            cx,
        );
        cx.defer(move |cx| {
            if let Some(handle) = cx.windows().iter().find_map(|w| w.downcast::<Settings>()) {
                let _ = handle.update(cx, |_, w, _| w.activate_window());
                return;
            }
            let Some(app) = owner.upgrade() else { return };
            let opts = WindowOptions {
                window_bounds: Some(WindowBounds::Windowed(bounds)),
                window_min_size: Some(size(px(520.), px(400.))),
                #[cfg(target_os = "macos")]
                titlebar: Some(TitlebarOptions {
                    title: Some("تنظیمات".into()),
                    appears_transparent: true,
                    traffic_light_position: None,
                }),
                ..Default::default()
            };
            let watcher = app.clone();
            let result = cx.open_window(opts, move |w, cx| {
                w.set_window_title("تنظیمات");
                #[cfg(target_os = "macos")]
                w.set_native_titlebar_visibility(true);
                cx.new(|cx| {
                    let focus = cx.focus_handle();
                    w.focus(&focus, cx);
                    cx.on_release(|s: &mut Settings, cx| {
                        if s.capturing {
                            let _ = s.owner.update(cx, |app, cx| {
                                let _ = app.bind(None);
                                cx.notify()
                            });
                        }
                    })
                    .detach();
                    cx.observe_window_activation(w, |s: &mut Settings, w, cx| {
                        if s.capturing && !w.is_window_active() {
                            s.finish_binding(None, cx)
                        }
                    })
                    .detach();
                    cx.observe(&watcher, |_, _, cx| cx.notify()).detach();
                    Settings {
                        owner,
                        focus,
                        tab: Tab::General,
                        tour: tour.then_some(0),
                        capturing: false,
                        message: String::new(),
                    }
                })
            });
            cx.spawn(async move |cx| {
                if let Err(e) = result.await {
                    app.update(cx, |s, cx| {
                        s.state = e.to_string();
                        cx.notify()
                    });
                }
            })
            .detach();
        })
    }
}
fn hint(text: impl Into<SharedString>) -> Div {
    div()
        .text_sm()
        .text_color(rgb(palette().muted))
        .child(text.into())
}
fn group() -> Div {
    div()
        .flex()
        .flex_col()
        .gap_3()
        .px_4()
        .py_3()
        .rounded_lg()
        .bg(rgb(palette().paper))
        .border_1()
        .border_color(rgb(palette().line))
}
fn heading(text: &'static str) -> Div {
    div()
        .font_weight(FontWeight::BOLD)
        .text_color(rgb(palette().ink))
        .child(text)
}
impl Settings {
    fn finish_binding(&mut self, key: Option<HotKey>, cx: &mut Context<Self>) {
        self.capturing = false;
        let result = self
            .owner
            .update(cx, |app, cx| {
                let outcome = app.bind(key);
                cx.notify();
                outcome
            })
            .and_then(|v| v);
        self.message = result.err().map(|e| e.to_string()).unwrap_or_default();
        cx.notify();
    }
    fn apply(&mut self, key: &str, value: &str, cx: &mut Context<Self>) {
        if self.capturing {
            self.finish_binding(None, cx);
        }
        let res = self
            .owner
            .update(cx, |s, cx| -> Result<()> {
                anyhow::ensure!(!s.in_progress(), "بعد از پایان کار جاری دوباره تلاش کنید.");
                if key == "trigger"
                    && value != "off"
                    && s.hotkeys.is_none()
                    && std::env::var_os("BOBNEVIS_PREVIEW").is_none()
                {
                    s.hotkeys = Some(shortcuts(s.events.clone(), s.binding)?);
                }
                s.db.remember(key, value)?;
                match key {
                    "appearance" => s.appearance = Appearance::from_pref(Some(value.into())),
                    "limit" => s.org.limit = Some(value.parse()?),
                    "trigger" => {
                        if value == "off" {
                            s.hotkeys.take();
                        }
                        s.voice.trigger = value.into();
                        s.voice.reset_key();
                    }
                    "duration" => s.limit_secs = value.parse()?,
                    "language" => s.language = value.into(),
                    "sounds" => s.voice.sounds = value == "on",
                    "history" => {}
                    "output" => s.voice.output = value.into(),
                    "silence" => s.voice.silence = value.parse()?,
                    _ => unreachable!(),
                }
                cx.notify();
                Ok(())
            })
            .and_then(|v| v);
        self.message = res.err().map(|e| e.to_string()).unwrap_or_default();
        cx.notify();
    }
    fn choices(
        &self,
        key: &'static str,
        label: &'static str,
        selected: &str,
        items: &[(&'static str, &'static str)],
        cx: &Context<Self>,
    ) -> Div {
        div()
            .flex()
            .items_center()
            .justify_between()
            .gap_2()
            .child(
                div()
                    .flex()
                    .flex_row_reverse()
                    .p_1()
                    .gap_1()
                    .bg(rgb(palette().bg))
                    .rounded_lg()
                    .children(
                        items
                            .iter()
                            .copied()
                            .enumerate()
                            .map(|(i, (value, title))| {
                                div()
                                    .id((key, i))
                                    .text_sm()
                                    .cursor_pointer()
                                    .px_3()
                                    .py_1()
                                    .rounded_md()
                                    .when(selected == value, |d| {
                                        d.bg(rgb(palette().selected))
                                            .text_color(rgb(palette().accent))
                                            .font_weight(FontWeight::BOLD)
                                    })
                                    .hover(|d| d.bg(rgb(palette().hover)))
                                    .child(title)
                                    .on_click(
                                        cx.listener(move |s, _, _, cx| s.apply(key, value, cx)),
                                    )
                            }),
                    ),
            )
            .child(label)
    }
    fn general(&self, app: &Desktop, cx: &Context<Self>) -> Div {
        let size = app.db.usage().unwrap_or(0) as f64 / 1e9;
        let gb = digits(format!("{size:.2}"));
        let keys = [
            ("برگه جدید", "⌘ N"),
            ("افزودن فایل", "⌘ O"),
            ("ذخیره", "⌘ S"),
            ("خروجی مارک‌داون", "⌘ E"),
            ("برچسب‌های برگه", "⌘ I"),
            ("تنظیمات", "⌘ ,"),
            #[cfg(any(windows, target_os = "macos"))]
            ("انتخاب منبع", "⇧ ⌘ R"),
            #[cfg(any(windows, target_os = "macos"))]
            ("شروع و توقف ضبط", "⌘ R"),
            ("پخش و مکث", "⌘ ↩"),
            ("بازگشت", "Esc"),
        ];
        div().flex().flex_col().gap_3()
        .child(group().child(self.choices("appearance","ظاهر برنامه",app.appearance.key(),
            &[("system","سیستم"),("light","روشن"),("dark","تیره")],cx))
            .when(cfg!(any(windows,target_os="macos")),|d|d.child(div().flex().items_center().justify_between()
                .child(action("change-source",&app.source_name(),app.mode.icon()).bg(rgb(palette().bg))
                    .on_click(cx.listener(|s,_,_,cx|{let _=s.owner.update(cx,|app,cx|app.popup(false,cx));})))
                .child("منبع ضبط"))))
        .when(cfg!(target_os="macos"),|d|d.child(group().child(self.choices("limit","فضای ضبط‌ها",&app.org.limit.unwrap_or(0).to_string(),
            &[("0","نامحدود"),("1000000000","۱ گیگ"),("5000000000","۵ گیگ"),("10000000000","۱۰ گیگ")],cx))
            .child(hint(format!("مصرف فعلی {gb} گیگابایت است. ضبط‌های قدیمیِ مازاد به سطل زباله می‌روند.\nفایل‌های ورودی، ضبط‌های سنجاق‌شده، ناتمام و آخرین ضبط حفظ می‌شوند.")))))
        .child(group().child(self.choices("language","زبان گفتار",&app.language,&[("auto","خودکار"),("fa","فارسی"),("en","انگلیسی")],cx)))
        .when(cfg!(any(windows,target_os="macos")),|d| d.child(group().child(self.choices("duration","توقف خودکار ضبط",&app.limit_secs.to_string(),&[("3600","۱ ساعت"),("7200","۲ ساعت"),("14400","۴ ساعت"),("0","نامحدود")],cx))))
        .child(group().child(div().flex().justify_between().items_center()
            .child(action("tour","دیدن راهنما","info").bg(rgb(palette().selected)).on_click(cx.listener(|s,_,_,cx|{s.tour=Some(0);cx.notify()})))
            .child("آشنایی با باب‌نویس")))
        .child(heading("میان‌برهای صفحه‌کلید"))
        .child(group().children(keys.chunks(2).map(|pair|div().flex().gap_6().children(pair.iter().map(|&(label,key)|{
            div().flex_1().flex().text_sm().items_center().justify_between()
            .child(div().text_color(rgb(palette().accent)).child(if cfg!(target_os="macos"){key.to_string()}else{key.replace("⌘","Ctrl")}))
            .child(label)
        })))))
    }
    fn dictation(&self, app: &Desktop, cx: &Context<Self>) -> Div {
        let preview = std::env::var_os("BOBNEVIS_PREVIEW").is_some();
        let shortcut = if self.capturing {
            "لغو".to_owned()
        } else {
            binding::label(app.binding)
        };
        let status = if preview {
            "در پیش‌نمایش، میکروفون و میان‌بر سراسری خاموش‌اند."
        } else if app.voice.trigger == "off" {
            "برای دیکته از دکمهٔ پایین برگه استفاده کنید."
        } else if app.hotkeys.is_none() {
            "میان‌بر در دسترس نیست. از دکمهٔ دیکته استفاده کنید."
        } else if app.voice.trigger == "hybrid" {
            "یک ضربه برای شروع و یکی برای پایان. برای گفتار کوتاه نگه دارید و رها کنید."
        } else if app.voice.trigger == "hold" {
            "برای صحبت کلیدها را نگه دارید و برای پایان رها کنید."
        } else {
            "یک بار برای شروع و بار دیگر برای پایان فشار دهید."
        };
        let destination = match app.voice.output.as_str() {
            "copy" => "پس از پایان، متن جایگزین محتوای کلیپ‌بورد می‌شود.",
            "review" => "متن را در نوار دیکته ببینید و در صورت نیاز کپی کنید.",
            _ if cfg!(target_os = "macos") => {
                "متن یک‌جا در کادر انتخاب‌شده هنگام پایان دیکته نوشته می‌شود. اگر نشد، کپی می‌شود."
            }
            _ => "دکمهٔ دیکته متن را به برگه اضافه می‌کند. در برنامه‌های دیگر از کپی استفاده کنید.",
        };
        let panel=div().flex().flex_col().gap_3()
          .child(group().child(self.choices("trigger","شیوهٔ دیکته",&app.voice.trigger,
            &[("hybrid","ضربه و نگه‌داشتن"),("hold","فقط نگه‌داشتن"),("toggle","یک فشار"),("off","بدون میان‌بر")],cx))
            .child(div().flex().items_center().justify_between()
                .child(button("binding",shortcut).bg(rgb(palette().selected)).text_color(rgb(palette().accent))
                .on_click(cx.listener(|s,_,_,cx|{
                    if s.capturing{s.finish_binding(None,cx);return}
                    if s.owner.update(cx,|app,cx|{
                        if app.in_progress(){return false}
                        app.hotkeys.take();
                        app.voice.reset_key();
                        cx.notify();
                        true
                    }).unwrap_or(false){
                        s.capturing=true;
                        s.message="میان‌بر جدید را فشار دهید. برای لغو Esc را بزنید.".into();
                    }else{s.message="پس از پایان ضبط دوباره تلاش کنید.".into()}
                    cx.notify()
                })))
                .child(div().flex_1().min_w_0().pl_2().child(hint(status))))
                .when(app.binding!=binding::default_key() && !app.in_progress(),|d|d.child(
                  button("reset-binding","بازگشت به میان‌بر پیش‌فرض").on_click(cx.listener(|s,_,_,cx|s.finish_binding(Some(binding::default_key()),cx))))))
          .child(group().child(self.choices("output","پس از دیکته",&app.voice.output,
            &[("insert","درج متن"),("review","بازبینی"),("copy","کپی خودکار")],cx))
            .child(hint(destination))
            .child(self.choices("silence","توقف بعد از سکوت",&app.voice.silence.to_string(),
            &[("0","هرگز"),("2","۲ ثانیه"),("3","۳ ثانیه"),("5","۵ ثانیه")],cx))
            .child(self.choices("sounds","صدای شروع و پایان",if app.voice.sounds{"on"}else{"off"},&[("on","روشن"),("off","خاموش")],cx))
            .child(self.choices("history","نگهداری تاریخچهٔ دیکته",if app.db.keep_dictations().unwrap_or(true) {"on"} else {"off"},
                &[("on","روشن"),("off","خاموش")],cx))
            .child(hint("فقط متن دیکته روی این دستگاه ذخیره می‌شود. خاموش کردن، تاریخچهٔ قبلی را پاک نمی‌کند."))
            .child(hint("صدا روی دستگاه پردازش می‌شود و ذخیره نمی‌شود. هر دیکته تا پنج دقیقه ادامه دارد.")));
        #[cfg(target_os="macos")]
        let panel=panel.child(hint(if editor::accessible() {"دسترسی لازم برای درج در برنامه‌های دیگر فعال است."}else{"برای درج در برنامه‌های دیگر، دسترسی Accessibility لازم است. در غیر این صورت متن کپی می‌شود."}));
        #[cfg(target_os="macos")]
        let panel=panel.when(!preview && !editor::accessible(),|d| d.child(div().flex().justify_end().child(
            button("accessibility","باز کردن تنظیمات دسترسی").text_color(rgb(palette().accent)).on_click(|_,_,cx|{
                cx.open_url("x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility");
            })
        )));
        panel.child(
            div()
                .flex()
                .gap_3()
                .justify_end()
                .when(app.voice.last.is_some(), |d| {
                    d.child(button("last", "کپی آخرین دیکته").on_click(cx.listener(
                        |s, _, _, cx| {
                            if let Some(owner) = s.owner.upgrade()
                                && let Some(text) = owner.read(cx).voice.last.clone()
                            {
                                cx.write_to_clipboard(ClipboardItem::new_string(text));
                                s.message = "کپی شد".into();
                                cx.notify();
                            }
                        },
                    )))
                })
                .child(
                    action("preview", "پیش‌نمایش نوار دیکته", "mic")
                        .bg(rgb(palette().selected))
                        .on_click(cx.listener(|s, _, _, cx| {
                            let _ = s.owner.update(cx, |app, cx| app.preview_voice(cx));
                        })),
                ),
        )
    }
    fn about(&self) -> Div {
        div()
            .flex()
            .flex_col()
            .items_center()
            .gap_3()
            .pt_8()
            .child(icon("wave").size(px(52.)).text_color(rgb(palette().accent)))
            .child(
                div()
                    .text_3xl()
                    .font_weight(FontWeight::BOLD)
                    .child("باب‌نویس"),
            )
            .child(hint(format!(
                "Bobnevis  ·  {}  ·  {}",
                env!("CARGO_PKG_VERSION"),
                std::env::consts::OS
            )))
            .child(
                div()
                    .mt_4()
                    .text_center()
                    .child("تبدیل گفتار فارسی و انگلیسی به متن روی دستگاه شما"),
            )
            .child(hint("Rust   ·   GPUI   ·   TinyASR   ·   Vazirmatn"))
            .child(hint("GPL-3.0-or-later"))
    }
}
impl Render for Settings {
    fn render(&mut self, w: &mut Window, cx: &mut Context<Self>) -> impl IntoElement {
        let Some(owner) = self.owner.upgrade() else {
            w.remove_window();
            return div();
        };
        let app = owner.read(cx);
        app.appearance.apply(w.appearance());
        let p = palette();
        if let Some(step) = self.tour {
            return self.tour_page(step, app, cx);
        }
        let content = match self.tab {
            Tab::General => self.general(app, cx),
            Tab::Dictation => self.dictation(app, cx),
            Tab::About => self.about(),
        };
        div()
            .flex()
            .flex_col()
            .track_focus(&self.focus)
            .capture_key_down(cx.listener(|s, event: &KeyDownEvent, w, cx| {
                if !s.capturing {
                    return;
                }
                cx.stop_propagation();
                w.prevent_default();
                if event.keystroke.key == "escape" {
                    s.finish_binding(None, cx)
                } else if let Some(key) = binding::parse(&event.keystroke) {
                    s.finish_binding(Some(key), cx)
                } else {
                    s.message =
                        "از ترکیب یک حرف یا عدد با کلید کنترل، آلت یا فرمان استفاده کنید.".into();
                    cx.notify()
                }
            }))
            .size_full()
            .text_right()
            .font_family("Vazirmatn")
            .bg(rgb(p.bg))
            .text_color(rgb(p.ink))
            .on_action(cx.listener(|_, _: &commands::Close, w, _| w.remove_window()))
            .on_action(cx.listener(|_, _: &commands::Dismiss, w, _| w.remove_window()))
            .on_action(cx.listener(|_, _: &commands::Preferences, w, _| w.activate_window()))
            .on_action(cx.listener(|s, _: &commands::Quit, _, cx| {
                if let Some(owner) = s.owner.upgrade() {
                    if owner.read(cx).resident {
                        hide_workspace(cx)
                    } else if !owner.read(cx).in_progress() {
                        cx.quit()
                    }
                }
            }))
            .on_action(cx.listener(|_, _: &commands::NewPage, _, cx| {
                if let Some(main) = cx.windows().iter().find_map(|w| w.downcast::<Desktop>()) {
                    let _ = main.update(cx, |app, w, cx| {
                        app.new_sheet();
                        w.activate_window();
                        cx.notify();
                    });
                }
            }))
            .child(
                div()
                    .flex_none()
                    .bg(rgb(p.sidebar))
                    .border_b_1()
                    .border_color(rgb(p.line))
                    .when(cfg!(target_os = "macos"), |d| {
                        d.child(
                            div()
                                .h(px(32.))
                                .w_full()
                                .on_mouse_down(MouseButton::Left, |_, w, _| w.start_window_move()),
                        )
                    })
                    .child(
                        div()
                            .flex()
                            .flex_row_reverse()
                            .justify_center()
                            .gap_3()
                            .py_2()
                            .children(
                                [
                                    (Tab::General, "عمومی", "settings"),
                                    (Tab::Dictation, "دیکته", "mic"),
                                    (Tab::About, "درباره", "info"),
                                ]
                                .into_iter()
                                .map(|(tab, label, glyph)| {
                                    action(glyph, label, glyph)
                                        .rounded_lg()
                                        .when(self.tab == tab, |d| {
                                            d.bg(rgb(p.selected)).text_color(rgb(p.accent))
                                        })
                                        .on_click(cx.listener(move |s, _, _, cx| {
                                            if s.capturing {
                                                s.finish_binding(None, cx)
                                            }
                                            s.tab = tab;
                                            s.message.clear();
                                            cx.notify()
                                        }))
                                }),
                            ),
                    ),
            )
            .when(!self.message.is_empty(), |d| {
                d.child(
                    div()
                        .px_5()
                        .pt_2()
                        .text_color(rgb(p.accent))
                        .child(self.message.clone()),
                )
            })
            .child(
                div()
                    .id(("prefs", self.tab as usize))
                    .flex_1()
                    .min_h_0()
                    .overflow_y_scroll()
                    .p_5()
                    .child(content),
            )
    }
}

impl Settings {
    fn end_tour(&mut self, w: &mut Window, cx: &mut Context<Self>) {
        let _ = self.owner.update(cx, |app, cx| {
            if let Err(e) = app.db.remember("tour", "done") {
                app.state = e.to_string()
            }
            cx.notify()
        });
        self.tour = None;
        w.remove_window();
    }
    fn turn(&mut self, next: bool, w: &mut Window, cx: &mut Context<Self>) {
        if let Some(step) = self.tour {
            if next && step + 1 == STEPS.len() {
                self.end_tour(w, cx);
                return;
            }
            self.tour = Some(if next {
                step + 1
            } else {
                step.saturating_sub(1)
            });
            cx.notify()
        }
    }
    fn tour_page(&self, step: usize, app: &Desktop, cx: &Context<Self>) -> Div {
        let p = palette();
        let (glyph, title, explanation, example) = STEPS[step];
        let shortcut = if app.hotkeys.is_some() {
            binding::label(app.binding)
        } else {
            "دکمهٔ دیکته".to_owned()
        };
        let example = match step {
            0 if !cfg!(target_os = "macos") => "Ctrl N".to_owned(),
            1 => shortcut,
            2 if !cfg!(target_os = "macos") => "Ctrl O".to_owned(),
            3 if !cfg!(target_os = "macos") => "Ctrl E".to_owned(),
            _ => example.to_owned(),
        };
        let details = match step {
            1 if app.voice.trigger != "hybrid"
                || app.voice.output != "insert"
                || !cfg!(target_os = "macos") =>
            {
                "در تنظیمات دیکته می‌توانید میان‌بر و روش دریافت متن را تغییر دهید. تاریخچهٔ دیکته‌ها در نوار کناری است."
            }
            2 if !cfg!(any(windows, target_os = "macos")) => {
                "با افزودن فایل یا کشیدن آن روی برگه، تبدیل صدا به متن شروع می‌شود."
            }
            3 if !cfg!(target_os = "macos") => {
                "با دکمهٔ پخش کنار هر بخش به صدای آن گوش دهید و از برگه خروجی بگیرید."
            }
            4 if !cfg!(target_os = "macos") => {
                "تبدیل گفتار فارسی و انگلیسی روی همین دستگاه انجام می‌شود. فایل‌هایی که وارد می‌کنید در محل اصلی خود باقی می‌مانند."
            }
            _ => explanation,
        };
        div()
            .track_focus(&self.focus)
            .size_full()
            .flex()
            .flex_col()
            .p_8()
            .gap_4()
            .font_family("Vazirmatn")
            .bg(rgb(p.bg))
            .text_color(rgb(p.ink))
            .on_action(cx.listener(|s, _: &commands::Quit, w, cx| s.end_tour(w, cx)))
            .on_action(cx.listener(|s, _: &commands::Dismiss, w, cx| s.end_tour(w, cx)))
            .on_action(cx.listener(|s, _: &commands::Close, w, cx| s.end_tour(w, cx)))
            .on_key_down(cx.listener(|s, event: &KeyDownEvent, w, cx| {
                match event.keystroke.key.as_str() {
                    "left" | "enter" => s.turn(true, w, cx),
                    "right" => s.turn(false, w, cx),
                    _ => {}
                }
            }))
            .child(
                div()
                    .flex()
                    .items_center()
                    .justify_between()
                    .mt_2()
                    .child(
                        button("skip", "رد کردن")
                            .text_color(rgb(p.muted))
                            .on_click(cx.listener(|s, _, w, cx| s.end_tour(w, cx))),
                    )
                    .child(
                        div()
                            .flex()
                            .items_center()
                            .gap_2()
                            .child("باب‌نویس")
                            .child(icon("wave").text_color(rgb(p.accent))),
                    ),
            )
            .child(
                div()
                    .flex()
                    .flex_row_reverse()
                    .gap_1()
                    .children((0..STEPS.len()).map(|i| {
                        div()
                            .flex_1()
                            .h(px(3.))
                            .rounded_full()
                            .bg(rgb(if i <= step { p.accent } else { p.line }))
                    })),
            )
            .child(
                div()
                    .flex_1()
                    .min_h_0()
                    .flex()
                    .flex_col()
                    .justify_center()
                    .items_center()
                    .gap_4()
                    .child(
                        div()
                            .flex()
                            .items_center()
                            .gap_3()
                            .px_5()
                            .py_3()
                            .rounded_full()
                            .bg(rgb(p.raised))
                            .child(icon(glyph).size(px(26.)).text_color(rgb(p.accent)))
                            .child(div().text_xl().child(example)),
                    )
                    .child(
                        div()
                            .text_center()
                            .text_2xl()
                            .font_weight(FontWeight::BOLD)
                            .child(title),
                    )
                    .child(
                        div()
                            .text_center()
                            .max_w(px(455.))
                            .line_height(px(29.))
                            .text_color(rgb(p.muted))
                            // Shape each sentence on its own line. GPUI wraps
                            // shaped RTL paragraphs in reverse reading order.
                            .flex()
                            .flex_col()
                            .items_center()
                            .children(
                                details
                                    .split_inclusive('.')
                                    .map(|line| div().child(line.trim())),
                            ),
                    )
                    .when(step == 4 && cfg!(target_os = "macos"), |d| {
                        d.child(self.choices(
                            "limit",
                            "فضای ضبط‌ها",
                            &app.org.limit.unwrap_or(0).to_string(),
                            &[
                                ("0", "نامحدود"),
                                ("1000000000", "۱ گیگ"),
                                ("5000000000", "۵ گیگ"),
                                ("10000000000", "۱۰ گیگ"),
                            ],
                            cx,
                        ))
                    })
                    .when(step == 1, |d| {
                        d.child(
                            button("preview-tour", "پیش‌نمایش بدون ضبط")
                                .text_color(rgb(p.accent))
                                .on_click(cx.listener(|s, _, _, cx| {
                                    let _ = s.owner.update(cx, |a, cx| a.preview_voice(cx));
                                })),
                        )
                    }),
            )
            .child(
                div()
                    .flex()
                    .items_center()
                    .justify_between()
                    .child(
                        button(
                            "next",
                            if step + 1 == STEPS.len() {
                                "شروع نوشتن"
                            } else {
                                "بعدی"
                            },
                        )
                        .rounded_full()
                        .px_6()
                        .bg(rgb(p.accent))
                        .hover(|d| d.bg(rgb(p.active)))
                        .text_color(rgb(p.on_accent))
                        .on_click(cx.listener(|s, _, w, cx| s.turn(true, w, cx))),
                    )
                    .when(step > 0, |d| {
                        d.child(
                            button("back", "قبلی")
                                .on_click(cx.listener(|s, _, w, cx| s.turn(false, w, cx))),
                        )
                    }),
            )
    }
}

const STEPS: [(&str, &str, &str, &str); 5] = [
    (
        "edit",
        "از یک برگه شروع کنید",
        "عنوان بنویسید یا تاریخ امروز را نگه دارید. با کلید ورود، نوشتن را شروع کنید. برگهٔ خالی در فهرست نمی‌ماند.",
        "⌘ N",
    ),
    (
        "mic",
        "هر جا می‌نویسید، دیکته کنید",
        "یک بار میان‌بر را بزنید و صحبت کنید. با ضربهٔ بعدی، متن در کادر فعال نوشته می‌شود. برای جمله‌های کوتاه، میان‌بر را نگه دارید و رها کنید. اگر امکان درج نباشد، متن کپی می‌شود.",
        "",
    ),
    (
        "clip",
        "صدای کلاس را به برگه اضافه کنید",
        "فایل صوتی یا ویدیو را روی برگه بکشید. کنار دکمهٔ ضبط، میکروفون یا صدای سیستم را برگزینید. برای ضبط یک برنامه، از فهرست صدای سیستم انتخابش کنید.",
        "⌘ O",
    ),
    (
        "play",
        "با کلمه‌ها به صدا برگردید",
        "هنگام پخش، روی یک کلمه بزنید تا همان بخش را بشنوید. متن را ویرایش کنید و از پایین برگه، متن یا زیرنویس بگیرید.",
        "⌘ E",
    ),
    (
        "disk",
        "ضبط‌ها در اختیار شماست",
        "برای درج در برنامه‌های دیگر، تنظیمات دیکته را ببینید. با تعیین سقف، ضبط‌های قدیمیِ مازاد به سطل زباله می‌روند. متن و فایل‌های ورودی دست‌نخورده می‌مانند.",
        "تنظیمات",
    ),
];
