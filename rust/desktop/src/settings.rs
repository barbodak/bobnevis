use super::*;
use view::{action, button, digits, icon};

#[derive(Clone, Copy, PartialEq, Eq)]
enum Tab {
    General,
    Dictation,
    #[cfg(target_os = "macos")]
    Permissions,
    About,
}

// Do not redraw this window for every audio packet, playback tick, or word.
#[derive(PartialEq)]
struct SettingsState {
    busy: bool,
    dictating: bool,
    last: bool,
    hotkey: bool,
    source: String,
    language: String,
    detected: bobnevis_core::SpeechLanguage,
    live_preview: bool,
    count: usize,
    unfinished: bool,
}
impl SettingsState {
    fn read(app: &Desktop) -> Self {
        Self {
            busy: app.active(),
            dictating: app.dictating(),
            last: app.voice.last.is_some(),
            hotkey: app.hotkeys.is_some(),
            source: app.source_name(),
            language: app.language.clone(),
            detected: app.live.as_ref().map(|l| l.detected).unwrap_or_default(),
            live_preview: app.live_preview,
            count: app.history.len(),
            unfinished: !app.pending.is_empty(),
        }
    }
}

// Scrolling rebuilds the settings view. Read persisted values on open and
// after edits, outside both rendering and the frequent Desktop observer.
struct SavedPreferences {
    spacing: String,
    digits: String,
    auto_srt: String,
    history: bool,
}
impl SavedPreferences {
    fn read(db: &Library) -> Self {
        Self {
            spacing: pref(db, "spacing", "on"),
            digits: pref(db, "digits", "on"),
            auto_srt: pref(db, "auto_srt", "off"),
            history: db.keep_dictations().unwrap_or(true),
        }
    }
}

#[derive(Default)]
struct RecordingSummary {
    bytes: u64,
    count: usize,
}
impl RecordingSummary {
    fn read(app: &Desktop) -> Self {
        if !cfg!(target_os = "macos") {
            return Self::default();
        }
        Self {
            bytes: app.db.usage().unwrap_or(0),
            count: app
                .history
                .iter()
                .filter(|e| available_recording(e))
                .count(),
        }
    }
}

fn available_recording(entry: &Entry) -> bool {
    entry.recording && !entry.archived && entry.path.is_file()
}

#[derive(PartialEq)]
enum Guide {
    Full,
    Permissions,
}

struct Settings {
    observed: SettingsState,
    saved: SavedPreferences,
    recordings: RecordingSummary,
    #[cfg(target_os = "macos")]
    login_enabled: bool,
    #[cfg(target_os = "macos")]
    permissions: [i32; 3],
    reduce_motion: bool,
    menu: Option<Entity<menus::Popup>>,
    owner: WeakEntity<Desktop>,
    focus: FocusHandle,
    tab: Tab,
    tour: Option<usize>,
    permissions_only: bool,
    clearing: bool,
    capturing: bool,
    message: String,
}

impl Desktop {
    pub fn settings(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        self.open_preferences(window, None, cx)
    }
    pub fn startup_guide(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        if self.in_progress() || !self.pending.is_empty() {
            return;
        }
        if self.history.is_empty() && self.db.preference("tour").ok().flatten().is_none() {
            self.open_preferences(window, Some(Guide::Full), cx);
            return;
        }
        // Replacing an ad hoc signed bundle can invalidate earlier grants.
        // Offer just the permissions page once, never replay the entire tour.
        #[cfg(target_os = "macos")]
        if self
            .db
            .preference("permission_setup")
            .ok()
            .flatten()
            .as_deref()
            != Some(env!("CARGO_PKG_VERSION"))
        {
            if editor::permissions() != [1; 3] {
                self.open_preferences(window, Some(Guide::Permissions), cx);
            } else {
                let _ = self
                    .db
                    .remember("permission_setup", env!("CARGO_PKG_VERSION"));
            }
        }
    }
    fn open_preferences(
        &mut self,
        window: &mut Window,
        guide: Option<Guide>,
        cx: &mut Context<Self>,
    ) {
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
                    title: Some(crate::i18n::tr("تنظیمات").into()),
                    appears_transparent: true,
                    traffic_light_position: Some(point(px(16.), px(13.))),
                }),
                ..Default::default()
            };
            let watcher = app.clone();
            let result = cx.open_window(opts, move |w, cx| {
                w.set_window_title(crate::i18n::tr("تنظیمات"));
                #[cfg(target_os = "macos")]
                w.set_native_titlebar_visibility(true);
                cx.new(|cx| {
                    let focus = cx.focus_handle();
                    w.focus(&focus, cx);
                    cx.on_release(|s: &mut Settings, cx| {
                        let _ = s.owner.update(cx, |app, cx| app.dismiss_preview(cx));
                        if s.capturing {
                            let _ = s.owner.update(cx, |app, cx| {
                                let _ = app.bind(None);
                                cx.notify()
                            });
                        }
                    })
                    .detach();
                    cx.observe_window_activation(w, |s: &mut Settings, w, cx| {
                        #[cfg(target_os = "macos")]
                        if w.is_window_active() {
                            s.login_enabled = editor::login(-1) == 1;
                            if let Some(owner) = s.owner.upgrade() {
                                s.recordings = RecordingSummary::read(owner.read(cx));
                            }
                            s.permissions = editor::permissions();
                            s.reduce_motion = editor::reduce_motion();
                            cx.notify();
                        }
                        if s.capturing && !w.is_window_active() {
                            s.finish_binding(None, cx)
                        }
                    })
                    .detach();
                    cx.observe(&watcher, |s: &mut Settings, owner, cx| {
                        let next = SettingsState::read(owner.read(cx));
                        if next != s.observed {
                            if next.count != s.observed.count || (s.observed.busy && !next.busy) {
                                s.recordings = RecordingSummary::read(owner.read(cx));
                            }
                            s.observed = next;
                            cx.notify();
                        }
                    })
                    .detach();
                    let app = watcher.read(cx);
                    Settings {
                        observed: SettingsState::read(app),
                        saved: SavedPreferences::read(&app.db),
                        recordings: RecordingSummary::read(app),
                        #[cfg(target_os = "macos")]
                        login_enabled: editor::login(-1) == 1,
                        #[cfg(target_os = "macos")]
                        permissions: editor::permissions(),
                        #[cfg(target_os = "macos")]
                        reduce_motion: editor::reduce_motion(),
                        #[cfg(not(target_os = "macos"))]
                        reduce_motion: false,
                        menu: None,
                        owner,
                        focus,
                        tab: Tab::General,
                        tour: guide.as_ref().map(|_| 0),
                        permissions_only: guide == Some(Guide::Permissions),
                        clearing: false,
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
                anyhow::ensure!(
                    !(s.dictating() && matches!(key, "output" | "trigger" | "silence" | "history")),
                    crate::i18n::tr("بعد از پایان کار جاری دوباره تلاش کنید.")
                );
                if key == "trigger"
                    && value != "off"
                    && s.hotkeys.is_none()
                    && std::env::var_os("BOBNEVIS_PREVIEW").is_none()
                {
                    s.hotkeys = Some(shortcuts(s.events.clone(), s.binding)?);
                }
                #[cfg(target_os = "macos")]
                if key == "login" {
                    let status = editor::login(if value == "on" { 1 } else { 0 });
                    anyhow::ensure!(status >= 0, crate::i18n::tr("تغییر ورود خودکار انجام نشد."));
                    self.login_enabled = status == 1;
                }
                if key == "live_preview" {
                    s.set_live_preview(value == "on")?;
                    cx.notify();
                    return Ok(());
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
                    "language" => {
                        s.set_recording_language(bobnevis_core::SpeechLanguage::from_code(value))
                    }
                    "sounds" => s.voice.sounds = value == "on",
                    "history" => self.saved.history = value == "on",
                    "output" => s.voice.output = value.into(),
                    "silence" => s.voice.silence = value.parse()?,
                    "weight" | "size" | "ui" => {
                        s.typeface = TranscriptStyle::read(&s.db);
                        #[cfg(target_os = "macos")]
                        {
                            s.editor = None;
                            editor::configure_font(&s.db);
                        }
                        if key == "ui" {
                            i18n::set(value == "en");
                        }
                    }
                    "auto_srt" => self.saved.auto_srt = value.into(),
                    "digits" => self.saved.digits = value.into(),
                    "spacing" => self.saved.spacing = value.into(),
                    "login" => {}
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
                                    .when(selected != value, |d| {
                                        d.hover(|d| d.bg(rgb(palette().hover)))
                                    })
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
        let size = self.recordings.bytes as f64 / 1e9;
        let gb = digits(format!("{size:.2}"));
        let TranscriptStyle { weight, size } = app.typeface;
        let controls = &[
            ("on", crate::i18n::tr("روشن")),
            ("off", crate::i18n::tr("خاموش")),
        ];
        let count = self.recordings.count;
        #[cfg(not(target_os = "macos"))]
        let login = "off";
        #[cfg(target_os = "macos")]
        let login = if self.login_enabled { "on" } else { "off" };
        let bounds = std::rc::Rc::new(std::cell::Cell::new(Bounds::<Pixels>::default()));
        let target = bounds.clone();
        let keys = [
            (crate::i18n::tr("برگه جدید"), "⌘ N"),
            (i18n::tr("جست‌وجو در برگه‌ها"), "⌘ F"),
            (crate::i18n::tr("افزودن فایل"), "⌘ O"),
            (crate::i18n::tr("ذخیره"), "⌘ S"),
            (crate::i18n::tr("خروجی مارک‌داون"), "⌘ E"),
            (crate::i18n::tr("برچسب‌های برگه"), "⌘ I"),
            (crate::i18n::tr("تنظیمات"), "⌘ ,"),
            #[cfg(any(windows, target_os = "macos"))]
            (crate::i18n::tr("انتخاب منبع"), "⇧ ⌘ R"),
            #[cfg(any(windows, target_os = "macos"))]
            (crate::i18n::tr("شروع و توقف ضبط"), "⌘ R"),
            (crate::i18n::tr("پخش و مکث"), "⌘ ↩"),
            (crate::i18n::tr("بازگشت"), "Esc"),
        ];
        div().flex().flex_col().gap_3()
        .child(group().child(self.choices("ui",crate::i18n::tr("زبان برنامه"),if i18n::english(){"en"}else{"fa"},&[("fa",crate::i18n::tr("فارسی")),("en","English")],cx))
            .when(cfg!(target_os="macos"),|d|d.child(self.choices("login",crate::i18n::tr("اجرا هنگام ورود"),login,controls,cx)))
            .child(self.choices("appearance",crate::i18n::tr("ظاهر برنامه"),app.appearance.key(),
            &[("system",crate::i18n::tr("سیستم")),("light",if i18n::english(){"Light"}else{"روشن"}),("dark",crate::i18n::tr("تیره"))],cx))
            .when(cfg!(any(windows,target_os="macos")),|d|d.child(div().flex().items_center().justify_between()
                .child(action("change-source",&app.source_name(),app.mode.icon()).bg(rgb(palette().bg))
                    .on_click(cx.listener(|s,ev:&ClickEvent,_,cx|{
                       let _=s.owner.update(cx,|app,cx|if !app.in_progress(){s.menu=Some(menus::Popup::sources(app,cx.weak_entity(),Some(ev.position()),cx))});
                       cx.notify()
                    })))
                .child(crate::i18n::tr("منبع ضبط")))))
        .when(cfg!(target_os="macos"),|d|d.child(group().child(self.choices("limit",crate::i18n::tr("فضای ضبط‌ها"),&app.org.limit.unwrap_or(0).to_string(),
            &[("0",crate::i18n::tr("نامحدود")),("1000000000",crate::i18n::tr("۱ گیگ")),("5000000000",crate::i18n::tr("۵ گیگ")),("10000000000",crate::i18n::tr("۱۰ گیگ"))],cx))
            .child(hint(if i18n::english(){format!("Using {gb} GB. Older recordings over the limit move to Trash. Imported files, pinned audio, unfinished recordings and the latest recording are kept.")}else{format!("مصرف فعلی {gb} گیگابایت است. ضبط‌های قدیمیِ مازاد به سطل زباله می‌روند.\nفایل‌های ورودی، ضبط‌های سنجاق‌شده، ناتمام و آخرین ضبط حفظ می‌شوند.")}))))
        .child(group().child(div().flex().justify_between().items_center()
            .child(voice::language_switch(
                bobnevis_core::SpeechLanguage::from_code(&app.language),
                app.live.as_ref().map(|l| l.detected).unwrap_or_default(),
                |choice| {
                    let language = if app.language == choice.code() { "auto" } else { choice.code() };
                    cx.listener(move |s,_,_,cx|s.apply("language", language, cx))
                }))
            .child(i18n::tr("زبان ضبط‌ها و فایل‌ها")))
            .child(hint(if i18n::english() {
                "Speech is detected automatically. Select a language to lock it. Select it again to unlock."
            } else {
                "زبان گفتار خودکار تشخیص داده می‌شود. برای ثابت نگه داشتن زبان، آن را انتخاب کنید. با انتخاب دوباره، قفل باز می‌شود."
            })))
        .child(group()
            .child(self.choices("live_preview",i18n::tr("متن زنده هنگام ضبط"),if app.live_preview {"on"} else {"off"},controls,cx))
            .child(hint(i18n::tr("برای کاهش مصرف باتری خاموش کنید. پس از توقف ضبط، متن کامل نوشته می‌شود."))))
        .when(cfg!(any(windows,target_os="macos",target_os="linux")),|d| d.child(group().child(self.choices("duration",crate::i18n::tr("توقف خودکار ضبط"),&app.limit_secs.to_string(),&[("3600",crate::i18n::tr("۱ ساعت")),("7200",crate::i18n::tr("۲ ساعت")),("14400",crate::i18n::tr("۴ ساعت")),("0",crate::i18n::tr("نامحدود"))],cx))))
        .child(group().child(div().flex().justify_between().items_center()
            .child(action("tour",crate::i18n::tr("دیدن راهنما"),"info").bg(rgb(palette().selected)).on_click(cx.listener(|s,_,_,cx|{s.tour=Some(0);cx.notify()})))
            .child(crate::i18n::tr("آشنایی با باب‌نویس"))))
        .child(group().child(self.choices("spacing",crate::i18n::tr("نیم‌فاصله"),&self.saved.spacing,controls,cx))
            .child(self.choices("digits",crate::i18n::tr("عددهای فارسی"),&self.saved.digits,controls,cx))
            .child(self.choices("auto_srt",crate::i18n::tr("ذخیرهٔ خودکار زیرنویس کنار ویدیو"),&self.saved.auto_srt,controls,cx)))
        .child(group().child(self.choices("weight",crate::i18n::tr("ضخامت"),weight,&[("Thin",crate::i18n::tr("نازک")),("ExtraLight",crate::i18n::tr("خیلی سبک")),("Light",crate::i18n::tr("سبک")),("Regular",crate::i18n::tr("معمولی"))],cx))
            .child(div().flex().gap_3().items_center()
                .child(button("smaller","−").on_click(cx.listener(move|s,_,_,cx|s.apply("size",&(size-1.).max(13.).to_string(),cx))))
                .child(digits(size))
                .child(button("larger","+").on_click(cx.listener(move|s,_,_,cx|s.apply("size",&(size+1.).min(26.).to_string(),cx))))
                .child(div().flex_1().h(px(24.)).id("font-size").relative().child(canvas(move |b,_,_|bounds.set(b),|_,_,_,_|{}).absolute().inset_0()).flex().items_center().cursor_pointer()
                    .child(div().h(px(4.)).w_full().rounded_full().bg(rgb(palette().selected)).child(div().h_full().rounded_full().bg(rgb(palette().accent)).w(relative(((size-13.)/13.) as f32))))
                    .on_click(cx.listener(move|s,event:&ClickEvent,_,cx|{
                        let b=target.get();if b.size.width<=px(0.){return}
                        let n=((event.position().x-b.origin.x)/b.size.width).clamp(0.,1.);
                        s.apply("size",&(13.+13.*n).round().to_string(),cx);
                    }))).child(crate::i18n::tr("اندازه")))
            .child(div().p_3().text_center().font_family(PLEX).font_weight(app.typeface.weight()).text_size(px(size)).child("امروز یاد گرفتم   ·   A new idea  ۱۲۳")))
        .when(cfg!(target_os="macos"),|d|d.child(group()
            .child(div().flex().items_center().justify_between()
                .child(button("open-audio",crate::i18n::tr("پوشهٔ ضبط‌ها")).on_click(cx.listener(|s,_,_,cx|{
                    if let Some(owner)=s.owner.upgrade(){cx.open_with_system(&owner.read(cx).root.join("captures"));}
                })))
                .child(div().text_sm().child(format!("{} {}",digits(count),if i18n::english(){"recordings"}else{"ضبط"}))))
            .when(!app.pending.is_empty(),|d|d.child(
                button("unfinished-recordings",if i18n::english(){"Unfinished recordings"}else{"ضبط‌های ناتمام"})
                    .on_click(cx.listener(|s,_,w,cx| {
                        if s.owner.update(cx, |app,cx| {
                            app.panel(Pane::Recovery);
                            cx.notify();
                        }).is_ok() { w.remove_window(); }
                    }))))
            .child(button("clear-audio",if self.clearing{crate::i18n::tr("تأیید انتقال همهٔ ضبط‌ها به سطل زباله")}else{crate::i18n::tr("پاک کردن صدای ضبط‌ها")}).text_color(rgb(if count==0{palette().muted}else{palette().warning}))
                .when(count>0,|d|d.on_click(cx.listener(|s,_,_,cx|{
                    if !s.clearing{s.clearing=true;cx.notify();return}
                    s.clearing=false;
                    let result=s.owner.update(cx,|app,cx|->Result<()>{
                        anyhow::ensure!(!app.in_progress(),crate::i18n::tr("ابتدا کار جاری را تمام کنید"));
                        app.player=None;
                        let mut failed=0;
                        for e in app.history.iter().filter(|e|available_recording(e)){
                            if app.db.archive_recording(e.id,&app.root.join("captures"),platform::trash).is_err(){failed+=1}
                        }
                        app.refresh()?;
                        s.recordings=RecordingSummary::read(app);
                        #[cfg(target_os="macos")]{app.editor=None;}
                        cx.notify();anyhow::ensure!(failed==0,"{failed} فایل جابه‌جا نشد");Ok(())
                    }).and_then(|v|v);
                    s.message=result.err().map(|e|e.to_string()).unwrap_or_default();cx.notify()
                }))))
            .when(self.clearing,|d|d.child(hint(format!("{} ضبط، شامل سنجاق‌شده‌ها. متن‌ها و فایل‌های ورودی حفظ می‌شوند.",digits(count))))
                .child(button("cancel-clear",crate::i18n::tr("لغو")).on_click(cx.listener(|s,_,_,cx|{s.clearing=false;cx.notify()}))))))
        .child(heading(crate::i18n::tr("میان‌برهای صفحه‌کلید")))
        .child(group().children(keys.chunks(2).map(|pair|div().flex().gap_6().children(pair.iter().map(|&(label,key)|{
            div().flex_1().flex().text_sm().items_center().justify_between()
            .child(div().text_color(rgb(palette().accent)).child(if cfg!(target_os="macos"){key.to_string()}else{key.replace("⌘","Ctrl")}))
            .child(label)
        })))))
    }
    fn dictation(&self, app: &Desktop, cx: &Context<Self>) -> Div {
        let preview = std::env::var_os("BOBNEVIS_PREVIEW").is_some();
        let shortcut = if self.capturing {
            crate::i18n::tr("لغو").to_owned()
        } else {
            binding::label(app.binding)
        };
        let status = if preview {
            crate::i18n::tr("در پیش‌نمایش، میکروفون و میان‌بر سراسری خاموش‌اند.")
        } else if app.voice.trigger == "off" {
            crate::i18n::tr("برای دیکته از دکمهٔ نوار کناری استفاده کنید.")
        } else if app.hotkeys.is_none() {
            crate::i18n::tr("میان‌بر در دسترس نیست. از دکمهٔ دیکته استفاده کنید.")
        } else if app.voice.trigger == "hybrid" {
            crate::i18n::tr(
                "یک ضربه برای شروع و یکی برای پایان. برای پایان با رها کردن میان‌بر، دست‌کم یک ثانیه ضبط کنید.",
            )
        } else if app.voice.trigger == "hold" {
            crate::i18n::tr("برای صحبت کلیدها را نگه دارید و برای پایان رها کنید.")
        } else {
            crate::i18n::tr("یک بار برای شروع و بار دیگر برای پایان فشار دهید.")
        };
        let destination = match app.voice.output.as_str() {
            "copy" => crate::i18n::tr("پس از پایان، متن جایگزین محتوای کلیپ‌بورد می‌شود."),
            "review" => crate::i18n::tr("متن را در نوار دیکته ببینید و در صورت نیاز کپی کنید."),
            _ if cfg!(any(target_os = "macos", windows)) => crate::i18n::tr(
                "متن یک‌جا در کادر انتخاب‌شده هنگام پایان دیکته نوشته می‌شود. اگر نشد، کپی می‌شود.",
            ),
            _ => crate::i18n::tr(
                "دکمهٔ دیکته متن را به برگه اضافه می‌کند. در برنامه‌های دیگر از کپی استفاده کنید.",
            ),
        };
        let panel=div().flex().flex_col().gap_3()
          .child(group().child(self.choices("trigger",crate::i18n::tr("شیوهٔ دیکته"),&app.voice.trigger,
            &[("hybrid",crate::i18n::tr("ضربه و نگه‌داشتن")),("hold",crate::i18n::tr("فقط نگه‌داشتن")),("toggle",crate::i18n::tr("یک فشار")),("off",crate::i18n::tr("بدون میان‌بر"))],cx))
            .child(div().flex().items_center().justify_between()
                .child(button("binding",shortcut).bg(rgb(palette().selected)).text_color(rgb(palette().accent))
                .on_click(cx.listener(|s,_,_,cx|{
                    if s.capturing{s.finish_binding(None,cx);return}
                    if s.owner.update(cx,|app,cx|{
                        if app.dictating(){return false}
                        app.hotkeys.take();
                        app.voice.reset_key();
                        cx.notify();
                        true
                    }).unwrap_or(false){
                        s.capturing=true;
                        s.message=crate::i18n::tr("میان‌بر جدید را فشار دهید. برای لغو Esc را بزنید.").into();
                    }else{s.message=crate::i18n::tr("پس از پایان ضبط دوباره تلاش کنید.").into()}
                    cx.notify()
                })))
                .child(div().flex_1().min_w_0().pl_2().child(hint(status))))
                .when(app.binding!=binding::default_key() && !app.dictating(),|d|d.child(
                  button("reset-binding",crate::i18n::tr("بازگشت به میان‌بر پیش‌فرض")).on_click(cx.listener(|s,_,_,cx|s.finish_binding(Some(binding::default_key()),cx))))))
          .child(group().child(self.choices("output",crate::i18n::tr("پس از دیکته"),&app.voice.output,
            &[("insert",crate::i18n::tr("درج متن")),("copy",crate::i18n::tr("کپی خودکار"))],cx))
            .child(hint(destination))
            .child(self.choices("silence",crate::i18n::tr("توقف بعد از سکوت"),&app.voice.silence.to_string(),
            &[("0",crate::i18n::tr("هرگز")),("2",crate::i18n::tr("۲ ثانیه")),("3",crate::i18n::tr("۳ ثانیه")),("5",crate::i18n::tr("۵ ثانیه"))],cx))
            .child(self.choices("sounds",crate::i18n::tr("صدای شروع و پایان"),if app.voice.sounds{"on"}else{"off"},&[("on",crate::i18n::tr("روشن")),("off",crate::i18n::tr("خاموش"))],cx))
            .child(self.choices("history",crate::i18n::tr("نگهداری تاریخچهٔ دیکته"),if self.saved.history {"on"} else {"off"},
                &[("on",crate::i18n::tr("روشن")),("off",crate::i18n::tr("خاموش"))],cx))
            .child(hint(crate::i18n::tr("فقط متن دیکته روی این دستگاه ذخیره می‌شود. خاموش کردن، تاریخچهٔ قبلی را پاک نمی‌کند.")))
            .child(hint(crate::i18n::tr("صدا روی دستگاه پردازش می‌شود و ذخیره نمی‌شود. هر دیکته تا پنج دقیقه ادامه دارد."))));
        #[cfg(target_os="macos")]
        let panel=panel.child(hint(if self.permissions[1]==1 {crate::i18n::tr("دسترسی لازم برای درج در برنامه‌های دیگر فعال است.")}else{crate::i18n::tr("برای درج در برنامه‌های دیگر، دسترسی Accessibility لازم است. در غیر این صورت متن کپی می‌شود.")}));
        #[cfg(target_os="macos")]
        let panel=panel.when(!preview && self.permissions[1]!=1,|d| d.child(div().flex().justify_end().child(
            button("accessibility",crate::i18n::tr("باز کردن تنظیمات دسترسی")).text_color(rgb(palette().accent)).on_click(|_,_,cx|{
                cx.open_url("x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility");
            })
        )));
        panel.child(
            div()
                .flex()
                .gap_3()
                .justify_end()
                .when(app.voice.last.is_some(), |d| {
                    d.child(button("last", crate::i18n::tr("کپی آخرین دیکته")).on_click(
                        cx.listener(|s, _, _, cx| {
                            if let Some(owner) = s.owner.upgrade()
                                && let Some(text) = owner.read(cx).voice.last.clone()
                            {
                                cx.write_to_clipboard(ClipboardItem::new_string(text));
                                s.message = crate::i18n::tr("کپی شد").into();
                                cx.notify();
                            }
                        }),
                    ))
                })
                .child(
                    action("preview", crate::i18n::tr("پیش‌نمایش نوار دیکته"), "mic")
                        .bg(rgb(palette().selected))
                        .on_click(cx.listener(|s, _, _, cx| {
                            let _ = s.owner.update(cx, |app, cx| app.preview_voice(cx));
                        })),
                ),
        )
    }
    #[cfg(target_os = "macos")]
    fn permissions_tab(&self, cx: &Context<Self>) -> Div {
        div()
            .flex()
            .flex_col()
            .gap_3()
            .child(
                div()
                    .flex()
                    .items_center()
                    .justify_between()
                    .when(i18n::english(), |d| d.flex_row_reverse())
                    .child(
                        action("refresh-permissions", i18n::tr("بررسی دوباره"), "recover")
                            .bg(rgb(palette().raised))
                            .on_click(cx.listener(|s, _, _, cx| {
                                s.permissions = editor::permissions();
                                cx.notify();
                            })),
                    )
                    .child(heading(i18n::tr("وضعیت مجوزهای همین نسخهٔ باب‌نویس"))),
            )
            .child(self.permission_rows(&[1, 2, 3], false, cx))
            .child(hint(i18n::tr(
                "پس از تغییر مجوز، اگر مک درخواست کرد، برنامه را دوباره باز کنید.",
            )))
    }
    #[cfg(target_os = "macos")]
    fn permission_rows(&self, kinds: &[i32], compact: bool, cx: &Context<Self>) -> Div {
        let p = palette();
        let en = i18n::english();
        group()
            .gap_0()
            .py_0()
            .w_full()
            .when(compact, |d| d.max_w(px(500.)))
            .children(kinds.iter().enumerate().map(|(index, &kind)| {
                let state = self.permissions[kind as usize - 1];
                let (glyph, title, description) = match kind {
                    1 => ("mic", "میکروفون", "ضبط صدا و دیکته"),
                    2 => (
                        "edit",
                        "دسترسی‌پذیری",
                        "نوشتن دیکته در کادر فعال برنامه‌های دیگر",
                    ),
                    3 if state == 0 && !compact => (
                        "speaker",
                        "ضبط صدای سیستم",
                        "ضبط صفحه و صدای سیستم را فعال کنید. اگر از قبل فعال است، مورد قبلی را حذف کنید و این نسخه را از فایندر اضافه کنید.",
                    ),
                    _ => (
                        "speaker",
                        "ضبط صدای سیستم",
                        "ضبط صدای یک برنامه یا همهٔ برنامه‌ها",
                    ),
                };
                let allowed = state == 1;
                let label = match state {
                    1 => "مجاز",
                    2 => "درخواست نشده",
                    3 => "محدود",
                    _ => "غیرفعال",
                };
                let tint = if allowed {
                    if p.bg == 0xf4f6fb { 0x197954 } else { 0x71d9ae }
                } else {
                    p.muted
                };
                let row = div()
                    .flex()
                    .items_center()
                    .gap_3()
                    .when(!en, |d| d.flex_row_reverse())
                    .when(index > 0, |d| d.border_t_1().border_color(rgb(p.line)))
                    .py(px(if compact { 6. } else { 14. }))
                    .child(icon(glyph).text_color(rgb(p.muted)))
                    .child(
                        div()
                            .flex_1()
                            .min_w_0()
                            .text_sm()
                            .when(!en, |d| d.text_right())
                            .when(en, |d| d.text_left())
                            .child(div().font_weight(FontWeight::MEDIUM).child(i18n::tr(title)))
                            .child(
                                div()
                                    .text_xs()
                                    .text_color(rgb(p.muted))
                                    .child(i18n::tr(description)),
                            ),
                    )
                    .child(
                        div()
                            .flex()
                            .items_center()
                            .gap_1()
                            .text_xs()
                            .text_color(rgb(tint))
                            .when(allowed, |d| {
                                d.child(icon("check").size(px(14.)).text_color(rgb(tint)))
                            })
                            .child(i18n::tr(label)),
                    );
                row.child(
                    button(
                        glyph,
                        i18n::tr(if allowed {
                            "مدیریت"
                        } else {
                            "فعال‌سازی"
                        }),
                    )
                    .py_1()
                    .px_2()
                    .min_w(px(70.))
                    .text_center()
                    .text_size(px(12.))
                    .bg(rgb(p.raised))
                    .text_color(rgb(if allowed { p.muted } else { p.accent }))
                    .on_click(cx.listener(move |_, _, _, cx| {
                        editor::permission(kind);
                        // The microphone sheet can close without reactivating the
                        // window. Also refresh on activation after System Settings.
                        cx.spawn(async move |this, cx| {
                            for _ in 0..30 {
                                cx.background_executor().timer(Duration::from_secs(1)).await;
                                if !this.update(cx, |s, cx| {
                                    let current = editor::permissions();
                                    let changed = s.permissions != current;
                                    if changed {
                                        s.permissions = current;
                                        cx.notify();
                                    }
                                    current[kind as usize - 1] == state
                                }).unwrap_or(false) {
                                    break;
                                }
                            }
                        }).detach();
                    })),
                )
            }))
    }
    fn about(&self, cx: &Context<Self>) -> Div {
        div()
            .flex()
            .flex_col()
            .items_center()
            .gap_3()
            .pt_8()
            .child(icons::penguin(118.))
            .child(
                div()
                    .text_3xl()
                    .font_weight(FontWeight::BOLD)
                    .child(crate::i18n::tr("باب‌نویس")),
            )
            .child(hint(format!(
                "Bobnevis  ·  {}  ·  {}",
                env!("CARGO_PKG_VERSION"),
                std::env::consts::OS
            )))
            .child(div().mt_4().text_center().child(crate::i18n::tr(
                "تبدیل گفتار فارسی و انگلیسی به متن روی دستگاه شما",
            )))
            .child(hint("Rust   ·   GPUI   ·   TinyASR   ·   IBM Plex"))
            .child(hint("GPL-3.0-or-later"))
            .child(
                div()
                    .flex()
                    .flex_wrap()
                    .justify_center()
                    .gap_2()
                    .child(
                        button("releases", crate::i18n::tr("نسخه‌ها در گیت‌هاب")).on_click(
                            |_, _, cx| {
                                cx.open_url("https://github.com/barbodak/bobnevis/releases");
                            },
                        ),
                    )
                    .child(
                        button("library-folder", crate::i18n::tr("پوشهٔ داده‌ها")).on_click(
                            cx.listener(|s, _, _, cx| {
                                if let Some(owner) = s.owner.upgrade() {
                                    cx.open_with_system(&owner.read(cx).root);
                                }
                            }),
                        ),
                    ),
            )
            .child(hint(crate::i18n::tr(
                "پیش از به‌روزرسانی یا کپی پوشهٔ داده‌ها، باب‌نویس را کامل ببندید.",
            )))
            .when(cfg!(target_os = "macos"), |d| {
                d.child(
                    button(
                        "copy-cli",
                        crate::i18n::tr("کپی فرمان برای ابزارهای هوش مصنوعی"),
                    )
                    .on_click(cx.listener(|s, _, _, cx| {
                        if let Ok(path) = std::env::current_exe() {
                            let exe = path.with_file_name("bobnevis-cli");
                            cx.write_to_clipboard(ClipboardItem::new_string(format!(
                                "'{}' --json ",
                                exe.display().to_string().replace("'", "'\\''")
                            )));
                            s.message =
                                crate::i18n::tr("مسیر فایل را به پایان فرمان اضافه کنید.").into();
                            cx.notify()
                        }
                    })),
                )
            })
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
            #[cfg(target_os = "macos")]
            Tab::Permissions => self.permissions_tab(cx),
            Tab::About => self.about(cx),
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
                    s.message = crate::i18n::tr(
                        "از ترکیب یک حرف یا عدد با کلید کنترل، آلت یا فرمان استفاده کنید.",
                    )
                    .into();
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
                                    (Tab::General, crate::i18n::tr("عمومی"), "settings"),
                                    (Tab::Dictation, crate::i18n::tr("دیکته"), "mic"),
                                    #[cfg(target_os = "macos")]
                                    (Tab::Permissions, i18n::tr("مجوزها"), "shield"),
                                    (Tab::About, crate::i18n::tr("درباره"), "info"),
                                ]
                                .into_iter()
                                .map(|(tab, label, glyph)| {
                                    action(glyph, label, glyph)
                                        .rounded_lg()
                                        .when(self.tab == tab, |d| {
                                            d.bg(rgb(p.selected))
                                                .text_color(rgb(p.accent))
                                                .hover(|d| d.bg(rgb(p.selected)))
                                        })
                                        .on_click(cx.listener(move |s, _, _, cx| {
                                            if s.capturing {
                                                s.finish_binding(None, cx)
                                            }
                                            #[cfg(target_os = "macos")]
                                            if tab == Tab::Permissions {
                                                s.permissions = editor::permissions();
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
            .children(self.menu.clone())
    }
}

impl Settings {
    fn end_tour(&mut self, w: &mut Window, cx: &mut Context<Self>) {
        let _ = self.owner.update(cx, |app, cx| {
            app.dismiss_preview(cx);
            #[cfg(target_os = "macos")]
            if let Err(e) = app
                .db
                .remember("permission_setup", env!("CARGO_PKG_VERSION"))
            {
                app.state = e.to_string()
            }
            if let Err(e) = app.db.remember("tour", "done") {
                app.state = e.to_string()
            }
            cx.notify()
        });
        self.tour = None;
        w.remove_window();
    }
    fn turn(&mut self, next: bool, w: &mut Window, cx: &mut Context<Self>) {
        if self.capturing {
            self.finish_binding(None, cx)
        }
        let _ = self.owner.update(cx, |app, cx| app.dismiss_preview(cx));
        if let Some(step) = self.tour {
            if next && (self.permissions_only || step + 1 == STEPS.len()) {
                self.end_tour(w, cx);
                return;
            }
            self.message.clear();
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
        let (title, explanation, example) =
            (i18n::tr(title), i18n::tr(explanation), i18n::tr(example));
        let shortcut = if app.hotkeys.is_some() {
            binding::label(app.binding)
        } else {
            crate::i18n::tr("دکمهٔ دیکته").to_owned()
        };
        let example = match glyph {
            "edit" if !cfg!(target_os = "macos") => "Ctrl N".to_owned(),
            "mic" => shortcut,
            "clip" if !cfg!(target_os = "macos") => "Ctrl O".to_owned(),
            "play" if !cfg!(target_os = "macos") => "Ctrl E".to_owned(),
            _ => example.to_owned(),
        };
        #[cfg(target_os = "macos")]
        let pending_access = glyph == "shield" && self.permissions != [1; 3];
        #[cfg(not(target_os = "macos"))]
        let pending_access = false;
        let details = match glyph {
            "mic"
                if app.voice.trigger != "hybrid"
                    || app.voice.output != "insert"
                    || !cfg!(target_os = "macos") =>
            {
                crate::i18n::tr(
                    "در تنظیمات دیکته می‌توانید میان‌بر و روش دریافت متن را تغییر دهید. تاریخچهٔ دیکته‌ها در نوار کناری است.",
                )
            }
            "clip" if !cfg!(any(windows, target_os = "macos")) => {
                crate::i18n::tr("با افزودن فایل یا کشیدن آن روی برگه، تبدیل صدا به متن شروع می‌شود.")
            }
            "play" if !cfg!(target_os = "macos") => crate::i18n::tr(
                "با دکمهٔ پخش کنار هر بخش به صدای آن گوش دهید و از برگه خروجی بگیرید.",
            ),
            "disk" if !cfg!(target_os = "macos") => crate::i18n::tr(
                "تبدیل گفتار فارسی و انگلیسی روی همین دستگاه انجام می‌شود. فایل‌هایی که وارد می‌کنید در محل اصلی خود باقی می‌مانند.",
            ),
            _ => explanation,
        };
        div()
            .track_focus(&self.focus)
            .size_full()
            .flex()
            .flex_col()
            .px_7()
            .pb_5()
            .pt(px(32.))
            .gap_2()
            .font_family("Vazirmatn")
            .bg(rgb(p.bg))
            .text_color(rgb(p.ink))
            .on_action(cx.listener(|s, _: &commands::Quit, w, cx| s.end_tour(w, cx)))
            .on_action(cx.listener(|s, _: &commands::Dismiss, w, cx| s.end_tour(w, cx)))
            .on_action(cx.listener(|s, _: &commands::Close, w, cx| s.end_tour(w, cx)))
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
                    s.message = crate::i18n::tr(
                        "از ترکیب یک حرف یا عدد با کلید کنترل، آلت یا فرمان استفاده کنید.",
                    )
                    .into();
                    cx.notify()
                }
            }))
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
                    .flex_none()
                    .child(
                        button("skip", crate::i18n::tr("رد کردن"))
                            .text_color(rgb(p.muted))
                            .on_click(cx.listener(|s, _, w, cx| s.end_tour(w, cx))),
                    )
                    .child(
                        div()
                            .flex()
                            .items_center()
                            .gap_2()
                            .child(crate::i18n::tr("باب‌نویس"))
                            .child(icons::penguin(42.)),
                    ),
            )
            .child(
                div()
                    .flex()
                    .flex_row_reverse()
                    .flex_none()
                    .gap_1()
                    .children(
                        (0..if self.permissions_only {
                            1
                        } else {
                            STEPS.len()
                        })
                            .map(|i| {
                                div()
                                    .flex_1()
                                    .h(px(3.))
                                    .rounded_full()
                                    .bg(rgb(if i <= step { p.accent } else { p.line }))
                            }),
                    ),
            )
            .child(
                div()
                    .id(("tour-body", step))
                    .flex_1()
                    .min_h_0()
                    .overflow_y_scroll()
                    .child({
                        let body =
                            div()
                                .min_h_full()
                                .flex()
                                .flex_col()
                                .justify_center()
                                .items_center()
                                .gap(px(11.))
                                .py_4()
                                .child(
                                    div()
                                        .flex()
                                        .items_center()
                                        .gap_3()
                                        .px_4()
                                        .py_2()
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
                                        .line_height(px(24.))
                                        .text_size(px(14.))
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
                                .when(glyph == "disk" && cfg!(target_os = "macos"), |d| {
                                    d.child(self.choices(
                                        "limit",
                                        crate::i18n::tr("فضای ضبط‌ها"),
                                        &app.org.limit.unwrap_or(0).to_string(),
                                        &[
                                            ("0", crate::i18n::tr("نامحدود")),
                                            ("1000000000", crate::i18n::tr("۱ گیگ")),
                                            ("5000000000", crate::i18n::tr("۵ گیگ")),
                                            ("10000000000", crate::i18n::tr("۱۰ گیگ")),
                                        ],
                                        cx,
                                    ))
                                })
                                .when(glyph == "shield", |d| {
                                    #[cfg(target_os = "macos")]
                                    let d = d.child(self.permission_rows(&[1, 2, 3], true, cx));
                                    d
                                })
                                .when(glyph == "mic", |d| {
                                    d.child(
                                        div()
                                            .flex()
                                            .items_center()
                                            .gap_2()
                                            .child(
                                                button(
                                                    "tour-bind",
                                                    if self.capturing {
                                                        crate::i18n::tr("میان‌بر جدید را فشار دهید…")
                                                    } else {
                                                        crate::i18n::tr("تغییر میان‌بر")
                                                    },
                                                )
                                                .bg(rgb(p.selected))
                                                .on_click(cx.listener(|s, _, _, cx| {
                                                    if s.capturing {
                                                        s.finish_binding(None, cx);
                                                        return;
                                                    }
                                                    if s.owner
                                                        .update(cx, |app, cx| {
                                                            if app.dictating() {
                                                                return false;
                                                            }
                                                            app.hotkeys.take();
                                                            app.voice.reset_key();
                                                            cx.notify();
                                                            true
                                                        })
                                                        .unwrap_or(false)
                                                    {
                                                        s.capturing = true;
                                                        s.message = crate::i18n::tr(
                                        "میان‌بر جدید را فشار دهید. برای لغو Esc را بزنید.",
                                    )
                                    .into();
                                                    } else {
                                                        s.message = crate::i18n::tr(
                                                            "پس از پایان ضبط دوباره تلاش کنید.",
                                                        )
                                                        .into()
                                                    }
                                                    cx.notify()
                                                })),
                                            )
                                            .child(
                                                button(
                                                    "preview-tour",
                                                    crate::i18n::tr("پیش‌نمایش بدون ضبط"),
                                                )
                                                .text_color(rgb(p.accent))
                                                .on_click(cx.listener(|s, _, _, cx| {
                                                    let _ = s
                                                        .owner
                                                        .update(cx, |a, cx| a.preview_voice(cx));
                                                })),
                                            ),
                                    )
                                })
                                .when(!self.message.is_empty(), |d| {
                                    d.child(hint(self.message.clone()))
                                });
                        if self.reduce_motion || glyph == "shield" {
                            body.into_any_element()
                        } else {
                            body.with_animation(
                                ("tour-in", step),
                                Animation::new(Duration::from_millis(185))
                                    .with_easing(|t| 1. - (1. - t).powi(3)),
                                |d, t| d.relative().top(px(7. * (1. - t))),
                            )
                            .into_any_element()
                        }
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
                            if pending_access {
                                i18n::tr("ادامه با مجوزهای فعلی")
                            } else if self.permissions_only || step + 1 == STEPS.len() {
                                crate::i18n::tr("شروع نوشتن")
                            } else {
                                crate::i18n::tr("بعدی")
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
                            button("back", crate::i18n::tr("قبلی"))
                                .on_click(cx.listener(|s, _, w, cx| s.turn(false, w, cx))),
                        )
                    }),
            )
    }
}

const STEPS: &[(&str, &str, &str, &str)] = &[
    #[cfg(target_os = "macos")]
    (
        "shield",
        "مجوزهای باب‌نویس را فعال کنید",
        "برای دیکته، میکروفون و دسترسی‌پذیری را فعال کنید. برای ضبط جلسه، ضبط صفحه و صدای سیستم را هم فعال کنید. بعداً هم از تنظیمات می‌توانید این کار را انجام دهید.",
        "مجوزها",
    ),
    (
        "edit",
        "از یک برگه شروع کنید",
        "عنوان بنویسید یا تاریخ امروز را نگه دارید. با کلید ورود، نوشتن را شروع کنید. برگهٔ خالی در فهرست نمی‌ماند.",
        "⌘ N",
    ),
    (
        "mic",
        "هر جا می‌نویسید، دیکته کنید",
        "یک بار میان‌بر را بزنید و صحبت کنید. با ضربهٔ بعدی، متن در کادر فعال نوشته می‌شود. برای پایان با رها کردن میان‌بر، دست‌کم یک ثانیه ضبط کنید. اگر امکان درج نباشد، متن کپی می‌شود.",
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

fn pref(db: &Library, key: &str, default: &str) -> String {
    db.preference(key)
        .ok()
        .flatten()
        .unwrap_or_else(|| default.into())
}
pub const PLEX: &str = "IBM Plex Sans Arabic";

#[derive(Clone, Copy, PartialEq)]
pub struct TranscriptStyle {
    pub weight: &'static str,
    pub size: f32,
}

impl TranscriptStyle {
    pub fn read(db: &Library) -> Self {
        Self {
            weight: match pref(db, "weight", "Light").as_str() {
                "Thin" => "Thin",
                "ExtraLight" => "ExtraLight",
                "Regular" => "Regular",
                _ => "Light",
            },
            size: pref(db, "size", "17")
                .parse::<f32>()
                .ok()
                .filter(|v| v.is_finite())
                .unwrap_or(17.)
                .clamp(13., 26.),
        }
    }

    pub fn weight(self) -> FontWeight {
        match self.weight {
            "Thin" => FontWeight::THIN,
            "ExtraLight" => FontWeight::EXTRA_LIGHT,
            "Light" => FontWeight::LIGHT,
            _ => FontWeight::NORMAL,
        }
    }

    pub fn leading(self) -> f32 {
        (self.size * 1.68).ceil()
    }
}
