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
    message: String,
}

impl Desktop {
    pub fn settings(&mut self, window: &mut Window, cx: &mut Context<Self>) {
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
                    cx.observe(&watcher, |_, _, cx| cx.notify()).detach();
                    Settings {
                        owner,
                        focus,
                        tab: Tab::General,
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
    fn apply(&mut self, key: &str, value: &str, cx: &mut Context<Self>) {
        let res = self
            .owner
            .update(cx, |s, cx| -> Result<()> {
                anyhow::ensure!(!s.active(), "بعد از پایان کار جاری دوباره تلاش کنید.");
                if key == "trigger"
                    && value != "off"
                    && s.hotkeys.is_none()
                    && std::env::var_os("BOBNEVIS_PREVIEW").is_none()
                {
                    s.hotkeys = Some(shortcuts(s.events.clone())?);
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
        .child(heading("میان‌برهای صفحه‌کلید"))
        .child(group().children(keys.chunks(2).map(|pair|div().flex().gap_6().children(pair.iter().map(|&(label,key)|{
            div().flex_1().flex().text_sm().items_center().justify_between()
            .child(div().text_color(rgb(palette().accent)).child(if cfg!(target_os="macos"){key.to_string()}else{key.replace("⌘","Ctrl")}))
            .child(label)
        })))))
    }
    fn dictation(&self, app: &Desktop, cx: &Context<Self>) -> Div {
        let preview = std::env::var_os("BOBNEVIS_PREVIEW").is_some();
        let shortcut = if cfg!(target_os = "macos") {
            "⌥ ⇧ D"
        } else {
            "Alt + Shift + D"
        };
        let status = if preview {
            "در پیش‌نمایش، میکروفون و میان‌بر سراسری خاموش‌اند."
        } else if app.voice.trigger == "off" {
            "برای دیکته از دکمهٔ پایین برگه استفاده کنید."
        } else if app.hotkeys.is_none() {
            "میان‌بر در دسترس نیست. از دکمهٔ دیکته استفاده کنید."
        } else if app.voice.trigger == "hold" {
            "برای صحبت کلیدها را نگه دارید و برای پایان رها کنید."
        } else {
            "یک بار برای شروع و بار دیگر برای پایان فشار دهید."
        };
        let destination = match app.voice.output.as_str() {
            "copy" => "پس از پایان، متن جایگزین محتوای کلیپ‌بورد می‌شود.",
            "review" => "متن را در نوار دیکته ببینید و در صورت نیاز کپی کنید.",
            _ if cfg!(target_os = "macos") => {
                "دکمهٔ دیکته متن را در برگه می‌نویسد. میان‌بر فقط در صورت حفظ تمرکز در همان کادر می‌نویسد."
            }
            _ => "دکمهٔ دیکته متن را به برگه اضافه می‌کند. در برنامه‌های دیگر از کپی استفاده کنید.",
        };
        let panel=div().flex().flex_col().gap_3()
          .child(group().child(self.choices("trigger","شیوهٔ دیکته",&app.voice.trigger,
            &[("hold","نگه داشتن"),("toggle","یک فشار"),("off","بدون میان‌بر")],cx))
            .child(div().flex().items_center().justify_between().child(div().text_color(rgb(palette().accent)).child(shortcut)).child(hint(status))))
          .child(group().child(self.choices("output","پس از دیکته",&app.voice.output,
            &[("insert","درج متن"),("review","بازبینی"),("copy","کپی خودکار")],cx))
            .child(hint(destination))
            .child(self.choices("silence","توقف بعد از سکوت",&app.voice.silence.to_string(),
            &[("0","هرگز"),("2","۲ ثانیه"),("3","۳ ثانیه"),("5","۵ ثانیه")],cx))
            .child(self.choices("history","نگهداری تاریخچهٔ دیکته",if app.db.keep_dictations().unwrap_or(true) {"on"} else {"off"},
                &[("on","روشن"),("off","خاموش")],cx))
            .child(hint("فقط متن دیکته روی این دستگاه ذخیره می‌شود. خاموش کردن، تاریخچهٔ قبلی را پاک نمی‌کند."))
            .child(hint("صدا روی دستگاه پردازش می‌شود و ذخیره نمی‌شود. هر دیکته تا پنج دقیقه ادامه دارد.")));
        #[cfg(target_os="macos")]
        let panel=panel.child(hint(if editor::accessible() {"دسترسی لازم برای درج در برنامه‌های دیگر فعال است."}else{"برای درج در برنامه‌های دیگر، دسترسی Accessibility لازم است. در غیر این صورت متن برای کپی می‌ماند."}));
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
        let content = match self.tab {
            Tab::General => self.general(app, cx),
            Tab::Dictation => self.dictation(app, cx),
            Tab::About => self.about(),
        };
        div()
            .flex()
            .flex_col()
            .track_focus(&self.focus)
            .size_full()
            .text_right()
            .font_family("Vazirmatn")
            .bg(rgb(p.bg))
            .text_color(rgb(p.ink))
            .on_action(cx.listener(|_, _: &commands::Close, w, _| w.remove_window()))
            .on_action(cx.listener(|_, _: &commands::Dismiss, w, _| w.remove_window()))
            .on_action(cx.listener(|_, _: &commands::Preferences, w, _| w.activate_window()))
            .on_action(cx.listener(|s, _: &commands::Quit, _, cx| {
                if let Some(owner) = s.owner.upgrade()
                    && !owner.read(cx).active()
                {
                    cx.quit()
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
