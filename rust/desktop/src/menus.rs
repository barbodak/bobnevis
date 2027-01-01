// Window-local popups. Paint last so they occlude the native editor as well as GPUI.
use super::*;
use commands::Dismiss;
use i18n::tr;
use icons::icon;

#[derive(Clone)]
enum Action {
    Section(i64, &'static str),
    Sheet(i64, i32),
    RemoveTag(imports::Target, String),
    Contact(i64, bool),
    Speaker(Option<i64>),
    Command(i32, String, String),
    Apps(Mode),
    Cancel,
}

struct Row {
    label: String,
    glyph: &'static str,
    action: Action,
    divider: bool,
    checked: bool,
    danger: bool,
    confirm: Option<String>,
}
impl Row {
    fn new(label: &str, glyph: &'static str, action: Action) -> Self {
        Self {
            label: label.into(),
            glyph,
            action,
            divider: false,
            checked: false,
            danger: false,
            confirm: None,
        }
    }
    fn group(mut self) -> Self {
        self.divider = true;
        self
    }
    fn check(mut self, checked: bool) -> Self {
        self.checked = checked;
        self
    }
    fn confirm(mut self, warning: &str, danger: bool) -> Self {
        self.confirm = Some(warning.into());
        self.danger = danger;
        self
    }
}
fn local(fa: &'static str, en: &'static str) -> &'static str {
    if i18n::english() { en } else { fa }
}

const APP_WIDTH: f32 = 204.;
// Reserve room for the second column before hover, so the first menu stays still.
fn columns(at: f32, width: f32, menu: f32, apps: bool, rtl: bool) -> (f32, bool) {
    let origin = if rtl { at - menu + 15. } else { at - 15. };
    let x = origin.clamp(EDGE, (width - menu - EDGE).max(EDGE));
    if !apps {
        return (x, false);
    }
    let left = x - EDGE;
    let right = width - EDGE - x - menu;
    if left >= APP_WIDTH && (rtl || right < APP_WIDTH) || right < APP_WIDTH && left > right {
        (x.max(EDGE + APP_WIDTH), true)
    } else {
        (x.min(width - EDGE - menu - APP_WIDTH), false)
    }
}
const ROW: f32 = 28.;
const EDGE: f32 = 14.;
const PAD: f32 = 6.;
const DIVIDER: f32 = 9.;
struct List {
    rows: Vec<Row>,
    cursor: Option<usize>,
    scroll: ScrollHandle,
    width: f32,
}
impl List {
    fn new(width: f32, rows: Vec<Row>) -> Self {
        Self {
            rows,
            cursor: None,
            scroll: ScrollHandle::new(),
            width,
        }
    }
    fn height(&self) -> f32 {
        PAD * 2.
            + ROW * self.rows.len() as f32
            + DIVIDER * self.rows.iter().filter(|r| r.divider).count() as f32
    }
    fn navigate(&mut self, down: bool) {
        let n = self.rows.len();
        let idx = match (self.cursor, down) {
            (Some(i), true) => (i + 1) % n,
            (Some(i), false) => (i + n - 1) % n,
            (None, true) => 0,
            (None, false) => n - 1,
        };
        self.cursor = Some(idx);
        self.scroll.scroll_to_item(idx);
    }
}

pub struct Popup {
    owner: WeakEntity<Desktop>,
    at: Option<Point<Pixels>>,
    main: List,
    child: Option<List>,
    apps: Vec<(String, String)>,
    selected: (Mode, String),
    focus: FocusHandle,
    previous: Option<FocusHandle>,
    opens_left: bool,
    opened: bool,
    closed: bool,
    warning: Option<String>,
}
impl Popup {
    fn new(
        owner: WeakEntity<Desktop>,
        at: Option<Point<Pixels>>,
        main: List,
        cx: &mut App,
    ) -> Entity<Self> {
        cx.new(|cx| Self {
            owner,
            at,
            main,
            child: None,
            apps: vec![],
            selected: (Mode::Unset, String::new()),
            focus: cx.focus_handle(),
            previous: None,
            opens_left: false,
            opened: false,
            closed: false,
            warning: None,
        })
    }
    pub fn sources(
        app: &Desktop,
        owner: WeakEntity<Desktop>,
        at: Option<Point<Pixels>>,
        cx: &mut App,
    ) -> Entity<Self> {
        let mut rows = vec![];
        for (mode, label) in [
            (Mode::Microphone, tr("میکروفون")),
            (Mode::System, tr("صدای سیستم")),
            (
                Mode::Both,
                local("میکروفون و صدای سیستم", "Microphone + system audio"),
            ),
        ] {
            let action = if cfg!(target_os = "macos") && mode != Mode::Microphone {
                Action::Apps(mode)
            } else {
                Action::Command(mode as i32, String::new(), tr("صدای سیستم").into())
            };
            rows.push(Row::new(label, mode.icon(), action).check(app.mode == mode))
        }
        let menu = Self::new(owner, at, List::new(246., rows), cx);
        #[cfg(target_os = "macos")]
        menu.update(cx, |menu, _| {
            menu.apps = editor::audio_apps();
            menu.selected = (
                app.mode,
                app.source.as_ref().map(|s| s.0.clone()).unwrap_or_default(),
            );
        });
        menu
    }
    fn expand(&mut self, mode: Mode) {
        let app = |id: &str, name: &str| {
            Row::new(
                name,
                "",
                Action::Command(mode as i32, id.into(), name.into()),
            )
            .check(self.selected.0 == mode && self.selected.1 == id)
        };
        let mut rows = vec![app("", local("همهٔ برنامه‌ها", "All applications"))];
        for (id, name) in &self.apps {
            let row = app(id, name);
            rows.push(if rows.len() == 1 { row.group() } else { row })
        }
        self.child = Some(List::new(APP_WIDTH, rows));
    }
    fn hide(&mut self, w: &mut Window, cx: &mut Context<Self>) {
        if self.closed {
            return;
        }
        self.closed = true;
        if self.focus.is_focused(w)
            && let Some(prev) = &self.previous
        {
            w.focus(prev, cx)
        }
        cx.notify();
    }
    fn choose(&mut self, child: bool, index: usize, w: &mut Window, cx: &mut Context<Self>) {
        if self.closed {
            return;
        }
        let list = if child {
            self.child.as_ref()
        } else {
            Some(&self.main)
        };
        let Some(row) = list.and_then(|l| l.rows.get(index)) else {
            return;
        };
        let action = row.action.clone();
        if let Some(text) = &row.confirm {
            self.warning = Some(text.clone());
            let mut yes = Row::new(&row.label, row.glyph, action);
            yes.danger = row.danger;
            self.child = None;
            self.main = List::new(
                278.,
                vec![
                    Row::new(local("لغو", "Cancel"), "close", Action::Cancel),
                    yes,
                ],
            );
            self.main.cursor = Some(0);
            cx.notify();
        } else if let Action::Apps(mode) = action {
            self.main.cursor = Some(index);
            self.expand(mode);
            self.child.as_mut().unwrap().navigate(true);
            cx.notify();
        } else {
            self.hide(w, cx);
            let _ = self.owner.update(cx, |s, cx| {
                if let Err(e) = s.run_menu_action(action, w, cx) {
                    s.state = e.to_string()
                }
                cx.notify()
            });
        }
    }
    fn key(&mut self, e: &KeyDownEvent, w: &mut Window, cx: &mut Context<Self>) {
        let key = e.keystroke.key.as_str();
        let forward = if self.opens_left { "left" } else { "right" };
        let child = self.child.is_some();
        let list = self.child.as_mut().unwrap_or(&mut self.main);
        match key {
            "up" | "down" => list.navigate(key == "down"),
            "enter" | "space" => {
                if let Some(i) = list.cursor {
                    self.choose(child, i, w, cx)
                }
            }
            "left" | "right" if key == forward => {
                if let Some(i) = list.cursor
                    && matches!(list.rows[i].action, Action::Apps(_))
                {
                    self.choose(child, i, w, cx)
                }
            }
            "left" | "right" => self.child = None,
            "escape" | "tab" => self.hide(w, cx),
            _ => return,
        }
        w.prevent_default();
        cx.stop_propagation();
        cx.notify()
    }
    fn list(
        &self,
        list: &List,
        child: bool,
        x: f32,
        y: f32,
        h: f32,
        cx: &mut Context<Self>,
    ) -> impl IntoElement {
        let p = palette();
        let rtl = !i18n::english();
        let warning = (!child).then_some(self.warning.as_ref()).flatten();
        div()
            .absolute()
            .left(px(x))
            .top(px(y))
            .w(px(list.width))
            .h(px(h))
            .flex()
            .flex_col()
            .p(px(PAD - 1.))
            .bg(rgb(p.raised))
            .rounded(px(14.))
            .border_1()
            .border_color(rgb(p.line))
            .shadow_lg()
            .occlude()
            .when_some(warning, |d, msg| {
                d.child(
                    div()
                        .px_2()
                        .h(px(66.))
                        .flex_none()
                        .text_color(rgb(p.muted))
                        .text_size(px(12.5))
                        .line_height(px(20.))
                        .when(rtl, |d| d.text_right())
                        .child(msg.clone()),
                )
            })
            .child(
                div()
                    .id(("menu-list", child as usize))
                    .flex_1()
                    .min_h_0()
                    .overflow_y_scroll()
                    .track_scroll(&list.scroll)
                    .children(list.rows.iter().enumerate().map(|(i, row)| {
                        let selected = list.cursor == Some(i);
                        let color = if row.danger {
                            p.warning
                        } else if row.checked {
                            p.accent
                        } else {
                            p.ink
                        };
                        let glyph = if row.checked { "check" } else { row.glyph };
                        div()
                            .when(row.divider, |d| {
                                d.child(
                                    div()
                                        .h(px(DIVIDER))
                                        .flex()
                                        .items_center()
                                        .px_1()
                                        .child(div().w_full().h(px(1.)).bg(rgb(p.line))),
                                )
                            })
                            .child(
                                div()
                                    .id((if child { "submenu-row" } else { "menu-row" }, i))
                                    .h(px(ROW))
                                    .px(px(8.))
                                    .flex()
                                    .items_center()
                                    .gap_2()
                                    .rounded(px(8.))
                                    .cursor_pointer()
                                    .when(rtl, |d| d.flex_row_reverse())
                                    .text_size(px(13.5))
                                    .font_weight(FontWeight::NORMAL)
                                    .text_color(rgb(color))
                                    .when(row.checked, |d| d.bg(rgb(p.selected)))
                                    .when(selected && !row.checked, |d| d.bg(rgb(p.hover)))
                                    .when(!glyph.is_empty(), |d| {
                                        d.child(icon(glyph).size(px(15.)).text_color(rgb(
                                            if row.danger || row.checked {
                                                color
                                            } else {
                                                p.muted
                                            },
                                        )))
                                    })
                                    .child(
                                        div()
                                            .flex_1()
                                            .min_w_0()
                                            .truncate()
                                            .when(rtl, |d| d.text_right())
                                            .child(row.label.clone()),
                                    )
                                    .when(matches!(row.action, Action::Apps(_)), |d| {
                                        d.child(
                                            icon(if self.opens_left { "prev" } else { "next" })
                                                .size(px(13.)),
                                        )
                                    })
                                    .on_mouse_move(cx.listener(move |s, _, _, cx| {
                                        let list = if child {
                                            s.child.as_mut()
                                        } else {
                                            Some(&mut s.main)
                                        };
                                        if let Some(l) = list
                                            && l.cursor != Some(i)
                                        {
                                            l.cursor = Some(i);
                                            if !child {
                                                if let Action::Apps(mode) = l.rows[i].action {
                                                    s.expand(mode)
                                                } else {
                                                    s.child = None
                                                }
                                            }
                                            cx.notify()
                                        }
                                    }))
                                    .on_click(
                                        cx.listener(move |s, _, w, cx| s.choose(child, i, w, cx)),
                                    ),
                            )
                    })),
            )
    }
}
impl Render for Popup {
    fn render(&mut self, w: &mut Window, cx: &mut Context<Self>) -> impl IntoElement {
        if self.closed {
            return div().absolute().size_0().into_any_element();
        }
        if !self.opened {
            self.opened = true;
            self.previous = w.focused(cx);
            w.focus(&self.focus, cx);
            cx.on_blur(&self.focus, w, |s, _, cx| {
                s.closed = true;
                cx.notify()
            })
            .detach();
            cx.observe_window_activation(w, |s, w, cx| {
                if !w.is_window_active() {
                    s.hide(w, cx)
                }
            })
            .detach();
        }
        let size = w.viewport_size();
        let (width, height) = (f32::from(size.width), f32::from(size.height));
        let at = self.at.unwrap_or(point(px(155.), size.height - px(65.)));
        let h = (self.main.height() + if self.warning.is_some() { 66. } else { 0. })
            .min(height - 2. * EDGE);
        let (x, opens_left) = columns(
            f32::from(at.x),
            width,
            self.main.width,
            self.main
                .rows
                .iter()
                .any(|r| matches!(r.action, Action::Apps(_))),
            !i18n::english(),
        );
        self.opens_left = opens_left;
        let bottom = f32::from(at.y);
        let y = if bottom + h + EDGE < height {
            bottom + 3.
        } else {
            bottom - h - 5.
        }
        .max(EDGE);
        div()
            .absolute()
            .inset_0()
            .track_focus(&self.focus)
            .on_action(cx.listener(|s, _: &Dismiss, w, cx| {
                cx.stop_propagation();
                if s.child.take().is_some() {
                    cx.notify()
                } else {
                    s.hide(w, cx)
                }
            }))
            .on_key_down(cx.listener(Self::key))
            .child(
                div()
                    .absolute()
                    .inset_0()
                    .occlude()
                    .on_mouse_down(MouseButton::Left, cx.listener(|s, _, w, cx| s.hide(w, cx)))
                    .on_mouse_down(MouseButton::Right, cx.listener(|s, _, w, cx| s.hide(w, cx))),
            )
            .child(self.list(&self.main, false, x, y, h, cx))
            .when_some(self.child.as_ref(), |d, child| {
                let ch = child.height().min(height - 2. * EDGE);
                let cy = if y + h + ch > height && y + h >= ch + EDGE {
                    y + h - ch
                } else {
                    y.min(height - EDGE - ch)
                };
                let left = x - child.width;
                let right = x + self.main.width;
                let ax = if self.opens_left { left } else { right };
                d.child(self.list(child, true, ax, cy, ch, cx))
            })
            .into_any_element()
    }
}
impl Desktop {
    fn open_list(&mut self, at: Point<Pixels>, width: f32, rows: Vec<Row>, cx: &mut Context<Self>) {
        if self.dictating() {
            return;
        }
        self.close_edit();
        self.menu = Some(Popup::new(
            cx.weak_entity(),
            Some(at),
            List::new(width, rows),
            cx,
        ));
        cx.notify();
    }
    pub fn sources(&mut self, at: Option<Point<Pixels>>, cx: &mut Context<Self>) {
        if self.in_progress() {
            return;
        }
        self.close_edit();
        self.menu = Some(Popup::sources(self, cx.weak_entity(), at, cx));
        cx.notify();
    }
    pub fn share_menu(&mut self, at: Point<Pixels>, cx: &mut Context<Self>) {
        let command = |n| Action::Command(n, String::new(), String::new());
        self.open_list(
            at,
            245.,
            vec![
                Row::new(
                    local("ذخیرهٔ مارک‌داون…", "Save Markdown…"),
                    "export",
                    command(4),
                ),
                Row::new(
                    local("زیرنویس برگه (SRT)…", "Sheet subtitles (SRT)…"),
                    "captions",
                    command(6),
                ),
                Row::new(
                    local("زیرنویس واژه‌به‌واژه (ASS)…", "Word highlights (ASS)…"),
                    "captions",
                    command(8),
                ),
                Row::new(local("کپی همهٔ متن", "Copy all text"), "copy", command(5)).group(),
                Row::new(tr("کپی با زمان و گوینده"), "history", command(9)),
            ],
            cx,
        )
    }
    pub fn tag_menu(&mut self, tag: String, at: Point<Pixels>, cx: &mut Context<Self>) {
        let mut row = Row::new(
            local("حذف از برگه", "Remove from sheet"),
            "trash",
            Action::RemoveTag(self.target(), tag),
        );
        row.danger = true;
        self.open_list(at, if i18n::english() { 180. } else { 142. }, vec![row], cx);
    }
    pub fn sheet_menu(&mut self, id: i64, at: Point<Pixels>, cx: &mut Context<Self>) {
        let mut rows = vec![
            Row::new(tr("تغییر نام"), "edit", Action::Sheet(id, 20)),
            Row::new(
                local("ساخت عنوان هوشمند", "Generate AI title"),
                "spark",
                Action::Sheet(id, 21),
            ),
            Row::new(
                local("حذف برگه", "Delete sheet"),
                "trash",
                Action::Sheet(id, 22),
            )
            .group()
            .confirm(
                if cfg!(target_os = "macos") {
                    local(
                        "همهٔ بخش‌ها حذف و ضبط‌ها به سطل زباله منتقل می‌شوند. فایل‌های ورودی باقی می‌مانند.",
                        "Delete all sections? Recordings move to Trash. Imported files are kept.",
                    )
                } else {
                    local(
                        "همهٔ بخش‌ها حذف شوند؟ ضبط‌ها و فایل‌های ورودی روی دستگاه باقی می‌مانند.",
                        "Delete all sections? Recordings and imported files stay on disk.",
                    )
                },
                true,
            ),
        ];
        if self.active() {
            rows.pop();
        }
        self.open_list(at, 195., rows, cx)
    }
    pub fn speaker_menu(&mut self, at: Point<Pixels>, cx: &mut Context<Self>) {
        let mut rows = self
            .tools
            .speakers
            .iter()
            .map(|s| {
                Row::new(
                    &self.speaker_label(s.slot),
                    "people",
                    Action::Speaker(Some(s.slot)),
                )
            })
            .collect::<Vec<_>>();
        let add = Row::new(
            local("افزودن فرد", "Add person"),
            "plus",
            Action::Speaker(None),
        );
        rows.push(if rows.is_empty() { add } else { add.group() });
        self.open_list(at, 212., rows, cx);
    }
    pub fn contact_menu(&mut self, id: i64, at: Point<Pixels>, cx: &mut Context<Self>) {
        self.open_list(
            at,
            185.,
            vec![
                Row::new(tr("تغییر نام"), "edit", Action::Contact(id, false)),
                Row::new(tr("حذف مخاطب"), "trash", Action::Contact(id, true))
                    .group()
                    .confirm(
                        tr("فقط مخاطب حذف می‌شود. برگه‌ها و صداها باقی می‌مانند."),
                        true,
                    ),
            ],
            cx,
        )
    }
    pub fn section_menu(&mut self, id: i64, at: Point<Pixels>, cx: &mut Context<Self>) {
        if self.dictating() {
            return;
        }
        let Some(e) = self.history.iter().find(|e| e.id == id) else {
            return;
        };
        let item = |code, label, glyph| Row::new(label, glyph, Action::Section(id, code));
        let mut rows = vec![item("copy", tr("کپی متن"), "copy")];
        if !e.path.as_os_str().is_empty() {
            let (timed, speakers, edited) = match self.db.section_features(id) {
                Ok(features) => features,
                Err(err) => {
                    self.state = err.to_string();
                    cx.notify();
                    return;
                }
            };
            if timed {
                rows.push(item(
                    "timed",
                    local("کپی با زمان‌بندی", "Copy with timestamps"),
                    "history",
                ));
                if speakers {
                    rows.push(item("named", tr("کپی با زمان و گوینده"), "people"))
                }
                rows.push(item("srt", tr("زیرنویس این بخش…"), "captions"));
                if !e.recording && !e.archived && is_video(&e.path) {
                    rows.push(item(
                        "sidecar",
                        local("ذخیرهٔ زیرنویس کنار ویدیو", "Save subtitles beside video"),
                        "export",
                    ));
                }
                if edited {
                    rows.push(
                        item("restore", tr("بازگردانی متن اصلی"), "recover")
                            .group()
                            .confirm(
                                local(
                                    "ویرایش‌های این بخش از بین می‌روند.",
                                    "Discard edits to this section?",
                                ),
                                false,
                            ),
                    )
                }
            }
            if !e.archived {
                rows.push(item("retry", tr("رونویسی دوباره"), "wave").confirm(
                    local(
                        "رونویسی این بخش جایگزین می‌شود.",
                        "Replace this section’s transcript?",
                    ),
                    false,
                ));
                rows.push(item("show", tr("نمایش فایل"), "folder").group());
                if e.recording {
                    rows.push(item(
                        "pin",
                        tr(if e.pinned {
                            "برداشتن سنجاق"
                        } else {
                            "سنجاق صدا"
                        }),
                        "pin",
                    ));
                    if cfg!(target_os = "macos") {
                        rows.push(item("trash", tr("حذف صدا و حفظ متن"), "trash").confirm(
                            local(
                                "صدا به سطل زباله می‌رود. متن باقی می‌ماند.",
                                "Move the recording to Trash and keep the text?",
                            ),
                            true,
                        ));
                    }
                }
            }
        }
        let warning = if e.recording && !e.archived && cfg!(target_os = "macos") {
            tr("حذف بخش و انتقال صدا به سطل زباله")
        } else {
            local(
                "این بخش از برگه حذف می‌شود.",
                "Remove this section from the sheet?",
            )
        };
        rows.push(
            item("remove", tr("حذف بخش"), "trash")
                .group()
                .confirm(warning, true),
        );
        if self.active() {
            rows.retain(|row| {
                !matches!(
                    row.action,
                    Action::Section(_, "trash" | "remove" | "retry" | "restore")
                )
            });
        }
        self.open_list(at, if i18n::english() { 258. } else { 213. }, rows, cx)
    }
    fn run_menu_action(
        &mut self,
        action: Action,
        w: &mut Window,
        cx: &mut Context<Self>,
    ) -> Result<()> {
        if self.dictating() {
            return Ok(());
        }
        match action {
            Action::Command(n, k, v) => self.receive(Event::Menu(n, k, v), cx)?,
            Action::Sheet(id, 20) => self.edit(Edit::Sheet(id), w, cx),
            Action::Sheet(id, 21) => self.generate_title(id)?,
            Action::RemoveTag(target, tag) => {
                if self.on_target(&target) {
                    self.remove_tag(&tag)?;
                }
            }
            Action::Sheet(id, n) => {
                self.receive(Event::Menu(n, id.to_string(), String::new()), cx)?
            }
            Action::Speaker(Some(slot)) => self.edit(Edit::Speaker(slot), w, cx),
            Action::Speaker(None) => self.add_speaker(w, cx),
            Action::Contact(id, true) => {
                self.db.delete_contact(id)?;
                self.refresh()?;
                #[cfg(target_os = "macos")]
                self.refresh_badges(None)?;
                self.panel(Pane::People)
            }
            Action::Contact(id, false) => self.edit(Edit::Rename(id), w, cx),
            Action::Section(id, code) => {
                let Some(e) = self
                    .history
                    .iter()
                    .find(|e| {
                        e.id == id && self.current.as_ref().is_some_and(|c| c.sheet == e.sheet)
                    })
                    .cloned()
                else {
                    return Ok(());
                };
                if self.current.as_ref().is_none_or(|c| c.id != id) {
                    let t = self.db.load(&e)?;
                    self.doc = self.db.document(id, &t)?;
                    self.player = None;
                    self.page = 0;
                    self.current = Some(e);
                    self.set_transcript(t);
                    self.reload_people()?;
                }
                self.section_action(code, cx)?
            }
            _ => {}
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::{APP_WIDTH, Action, DIVIDER, EDGE, List, PAD, ROW, Row, columns};
    #[test]
    fn menu_opens_toward_the_reading_direction_and_respects_edges() {
        assert_eq!(columns(520., 1040., 180., false, true).0, 355.);
        assert_eq!(columns(520., 1040., 180., false, false).0, 505.);
        assert_eq!(columns(0., 760., 180., false, true).0, EDGE);
        assert_eq!(
            columns(760., 760., 180., false, false).0,
            760. - EDGE - 180.
        );
    }
    #[test]
    fn popup_layout_keeps_both_columns_in_the_window() {
        for screen in [520., 660., 760., 1040.] {
            for rtl in [true, false] {
                for at in [0., 100., screen / 2., screen - 1.] {
                    let (x, left) = columns(at, screen, 246., true, rtl);
                    let child = if left { x - APP_WIDTH } else { x + 246. };
                    assert!(x >= EDGE && x + 246. <= screen - EDGE);
                    assert!(child >= EDGE && child + APP_WIDTH <= screen - EDGE);
                }
            }
        }
    }
    #[test]
    fn menu_keys_wrap_and_skip_separators() {
        let a = || Row::new("One", "", Action::Cancel);
        let mut list = List::new(192., vec![a(), a().group(), a()]);
        list.navigate(false);
        assert_eq!(list.cursor, Some(2));
        list.navigate(true);
        assert_eq!(list.cursor, Some(0));
        list.navigate(true);
        assert_eq!(list.cursor, Some(1));
        assert_eq!(list.height(), 3. * ROW + DIVIDER + 2. * PAD);
    }
}
