use super::*;

actions!(
    bobnevis,
    [
        NewPage,
        FindSheet,
        OpenAudio,
        ExportPage,
        Preferences,
        EditTags,
        ToggleRecording,
        TogglePlayback,
        Sources,
        Dismiss,
        Minimize,
        Zoom,
        Fullscreen,
        Close,
        Quit,
        Save,
        Undo,
        Redo,
        Cut,
        Copy,
        Paste,
        SelectAll
    ]
);

pub fn install(cx: &mut App) {
    macro_rules! key {
        ($suffix:literal) => {
            if cfg!(target_os = "macos") {
                concat!("cmd-", $suffix)
            } else {
                concat!("ctrl-", $suffix)
            }
        };
    }
    cx.bind_keys([
        #[cfg(target_os = "macos")]
        KeyBinding::new(key!("f"), FindSheet, None),
        KeyBinding::new(key!("n"), NewPage, None),
        KeyBinding::new(key!("o"), OpenAudio, None),
        KeyBinding::new(key!("e"), ExportPage, None),
        KeyBinding::new(key!("s"), Save, None),
        KeyBinding::new(key!(","), Preferences, None),
        KeyBinding::new(key!("i"), EditTags, None),
        #[cfg(any(windows, target_os = "macos"))]
        KeyBinding::new(key!("r"), ToggleRecording, None),
        #[cfg(any(windows, target_os = "macos"))]
        KeyBinding::new(key!("shift-r"), Sources, None),
        KeyBinding::new(key!("enter"), TogglePlayback, None),
        KeyBinding::new("escape", Dismiss, None),
        KeyBinding::new(key!("w"), Close, None),
        #[cfg(target_os = "macos")]
        KeyBinding::new("cmd-m", Minimize, None),
        KeyBinding::new(
            if cfg!(target_os = "macos") {
                "ctrl-cmd-f"
            } else {
                "f11"
            },
            Fullscreen,
            None,
        ),
        KeyBinding::new(key!("q"), Quit, None),
        KeyBinding::new(key!("z"), Undo, None),
        KeyBinding::new(key!("shift-z"), Redo, None),
        KeyBinding::new(key!("x"), Cut, None),
        KeyBinding::new(key!("c"), Copy, None),
        KeyBinding::new(key!("v"), Paste, None),
        KeyBinding::new(key!("a"), SelectAll, None),
    ]);
    cx.set_menus([
        Menu::new(crate::i18n::tr("باب‌نویس")).items([
            MenuItem::action(crate::i18n::tr("تنظیمات…"), Preferences),
            MenuItem::separator(),
            MenuItem::action(
                if cfg!(target_os = "macos") && std::env::var_os("BOBNEVIS_PREVIEW").is_none() {
                    crate::i18n::tr("پنهان کردن باب‌نویس")
                } else {
                    crate::i18n::tr("خروج از باب‌نویس")
                },
                Quit,
            ),
        ]),
        Menu::new(crate::i18n::tr("پرونده")).items([
            MenuItem::action(crate::i18n::tr("برگه جدید"), NewPage),
            MenuItem::action(crate::i18n::tr("افزودن فایل…"), OpenAudio),
            MenuItem::action(crate::i18n::tr("ذخیره"), Save),
            MenuItem::action(crate::i18n::tr("خروجی مارک‌داون…"), ExportPage),
            MenuItem::action(crate::i18n::tr("برچسب‌های برگه"), EditTags),
        ]),
        Menu::new(crate::i18n::tr("ویرایش")).items([
            MenuItem::os_action(crate::i18n::tr("واگرد"), Undo, OsAction::Undo),
            MenuItem::os_action(crate::i18n::tr("انجام دوباره"), Redo, OsAction::Redo),
            MenuItem::separator(),
            MenuItem::os_action(crate::i18n::tr("برش"), Cut, OsAction::Cut),
            MenuItem::os_action(crate::i18n::tr("کپی"), Copy, OsAction::Copy),
            MenuItem::os_action(crate::i18n::tr("چسباندن"), Paste, OsAction::Paste),
            MenuItem::os_action(
                crate::i18n::tr("انتخاب همه"),
                SelectAll,
                OsAction::SelectAll,
            ),
        ]),
        #[cfg(target_os = "macos")]
        Menu::new(crate::i18n::tr("صدا")).items([
            MenuItem::action(crate::i18n::tr("انتخاب منبع…"), Sources),
            MenuItem::action(crate::i18n::tr("شروع یا توقف ضبط"), ToggleRecording),
            MenuItem::action(crate::i18n::tr("پخش یا مکث"), TogglePlayback),
        ]),
        Menu::new(crate::i18n::tr("پنجره")).items([
            MenuItem::action(crate::i18n::tr("کوچک کردن"), Minimize),
            MenuItem::action(crate::i18n::tr("بزرگ‌نمایی"), Zoom),
            MenuItem::action(crate::i18n::tr("تمام صفحه"), Fullscreen),
            MenuItem::separator(),
            MenuItem::action(crate::i18n::tr("بستن پنجره"), Close),
        ]),
    ]);
}

#[cfg(target_os = "macos")]
pub fn reserve(view: &NativeView) {
    view.reserve_action::<NewPage>();
    view.reserve_action::<FindSheet>();
    view.reserve_action::<Dismiss>();
    view.reserve_action::<OpenAudio>();
    view.reserve_action::<ExportPage>();
    view.reserve_action::<Save>();
    view.reserve_action::<Preferences>();
    view.reserve_action::<EditTags>();
    view.reserve_action::<Sources>();
    view.reserve_action::<ToggleRecording>();
    view.reserve_action::<TogglePlayback>();
    view.reserve_action::<Close>();
    view.reserve_action::<Quit>();
    view.reserve_action::<Minimize>();
    view.reserve_action::<Fullscreen>();
}

impl Desktop {
    pub fn popup(&mut self, share: bool, cx: &mut Context<Self>) {
        if self.active() {
            return;
        }
        #[cfg(target_os = "macos")]
        editor::popup(self, share);
        #[cfg(windows)]
        {
            let code = windows::popup(share, self.mode);
            if code != 0 {
                if let Err(e) = self.receive(
                    Event::Menu(code, String::new(), crate::i18n::tr("صدای سیستم").into()),
                    cx,
                ) {
                    self.state = e.to_string();
                }
            }
        }
        #[cfg(not(any(windows, target_os = "macos")))]
        if share {
            self.export(cx)
        }
        cx.notify();
    }
    fn close_safely(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        if self.resident {
            hide_workspace(cx)
        } else if self.in_progress() {
            self.state = crate::i18n::tr("پیش از بستن برنامه، کار جاری را تمام کنید.").into();
            cx.notify()
        } else {
            window.remove_window()
        }
    }
    pub fn commands(&self, cx: &mut Context<Self>) -> Div {
        div()
            .on_action(cx.listener(|_s, _: &FindSheet, _w, _cx| {
                #[cfg(target_os = "macos")]
                _s.toggle_search(_w, _cx);
            }))
            .on_action(cx.listener(|s, _: &NewPage, w, cx| {
                s.new_sheet();
                w.focus(&s.org.focus, cx);
                cx.notify()
            }))
            .on_action(cx.listener(|s, _: &OpenAudio, _, cx| s.choose(cx)))
            .on_action(cx.listener(|s, _: &ExportPage, _, cx| s.export(cx)))
            .on_action(cx.listener(|s, _: &Preferences, w, cx| s.settings(w, cx)))
            .on_action(cx.listener(|s, _: &EditTags, w, cx| {
                s.tag_editor(w, cx);
                cx.notify()
            }))
            .on_action(cx.listener(|s, _: &Sources, _, cx| s.popup(false, cx)))
            .on_action(cx.listener(|s, _: &ToggleRecording, _, cx| {
                s.record(cx);
                cx.notify()
            }))
            .on_action(cx.listener(|s, _: &TogglePlayback, _, cx| {
                if s.org.pane == Pane::Project
                    && s.current
                        .as_ref()
                        .is_some_and(|e| !e.archived && !e.path.as_os_str().is_empty())
                {
                    if let Err(e) = s.play(None, cx) {
                        s.state = e.to_string()
                    }
                    cx.notify()
                }
            }))
            .on_action(cx.listener(|s, _: &Save, _, cx| {
                if s.active() {
                    return;
                }
                let result = if s.tools.edit != Edit::Closed {
                    s.submit_edit()
                } else if let Some(entry) = &s.current {
                    s.db.write_document(entry.id, &s.doc).map(|_| ())
                } else {
                    return;
                };
                s.state = match result {
                    Ok(()) => crate::i18n::tr("ذخیره شد").into(),
                    Err(e) => e.to_string(),
                };
                cx.notify()
            }))
            .on_action(cx.listener(|s, _: &Dismiss, w, cx| {
                if s.tools.edit != Edit::Closed || s.tools.actions {
                    s.close_edit();
                    cx.notify()
                } else if !s.org.query.is_empty() {
                    s.clear_search();
                    cx.notify()
                } else if s.voice.visible() {
                    s.cancel_voice(cx);
                } else if !s.active() {
                    s.org.pane = Pane::Project;
                    s.org.group = None;

                    s.state.clear();
                    w.focus(&s.org.focus, cx);
                    cx.notify()
                }
            }))
            .on_action(cx.listener(|_, _: &Minimize, w, _| w.minimize_window()))
            .on_action(cx.listener(|_, _: &Zoom, w, _| w.zoom_window()))
            .on_action(cx.listener(|_, _: &Fullscreen, w, _| w.toggle_fullscreen()))
            .on_action(cx.listener(|s, _: &Close, w, cx| s.close_safely(w, cx)))
            .on_action(cx.listener(|s, _: &Quit, w, cx| s.close_safely(w, cx)))
    }
}
