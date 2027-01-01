use super::*;
mod profile;
use bobnevis_core::people::{Contact, Speaker, tags};
use view::{button, digits, icon, time};

#[derive(Default, Copy, Clone, PartialEq)]
pub enum Edit {
    #[default]
    Closed,
    Tags,
    Speaker(i64),
    Rename(i64),
    Recovery(i64),
    Sheet(i64),
    Title,
}
#[derive(Default)]
pub struct Tools {
    pub edit: Edit,
    pub recovery_sheet: Option<i64>,
    pub picker_at: Option<Point<Pixels>>,
    #[cfg(target_os = "macos")]
    pub field: Option<NativeView>,
    #[cfg(target_os = "macos")]
    pub serial: i64,
    pub query: String,
    pub replace: bool,
    pub draft_tags: Vec<String>,
    pub contacts: Vec<Contact>,
    pub profile_stats: std::cell::OnceCell<bobnevis_core::people::Stats>,
    pub speakers: Vec<Speaker>,
    pub slots: Vec<i64>,
    pub count: usize,
    pub show: bool,
}
fn avatar(name: &str, id: i64) -> Div {
    let colors = [0x4267cb, 0xa54d88, 0x208679, 0xbb5a2a, 0x7955ca, 0x2d7197];
    div()
        .flex_none()
        .size(px(25.))
        .rounded_full()
        .bg(rgb(colors[id.unsigned_abs() as usize % colors.len()]))
        .text_color(rgb(0xffffff))
        .flex()
        .items_center()
        .justify_center()
        .text_sm()
        .child(name.chars().take(1).collect::<String>().to_uppercase())
}
fn chip(id: (&'static str, usize)) -> Stateful<Div> {
    div()
        .id(id)
        .rounded_lg()
        .px_2()
        .py_1()
        .flex()
        .flex_none()
        .gap_2()
        .items_center()
        .cursor_pointer()
        .text_sm()
        .hover(|d| d.bg(rgb(palette().hover)))
}
fn tag_chip(id: (&'static str, usize)) -> Stateful<Div> {
    div()
        .id(id)
        .flex()
        .items_center()
        .justify_center()
        .gap_1()
        .max_w_full()
        .h(px(28.))
        .px(px(11.))
        .rounded_full()
        .border_1()
        .border_color(rgb(palette().line))
        .bg(rgb(palette().raised))
        .text_size(px(12.))
        .font_weight(FontWeight::MEDIUM)
        .cursor_pointer()
}
fn header_pill(
    id: &'static str,
    text: &'static str,
    glyph: &'static str,
    count: usize,
    active: bool,
    busy: bool,
) -> Stateful<Div> {
    let p = palette();
    let ink = if active { p.on_accent } else { p.muted };
    div()
        .id(id)
        .flex()
        .flex_none()
        .items_center()
        .justify_center()
        .when(!i18n::english(), |d| d.flex_row_reverse())
        .gap(px(6.))
        .px(px(11.))
        .h(px(30.))
        .rounded_full()
        .border_1()
        .border_color(rgb(if active { p.accent } else { p.line }))
        .bg(rgb(if active { p.accent } else { p.raised }))
        .text_size(px(12.))
        .font_weight(FontWeight::SEMIBOLD)
        .text_color(rgb(ink))
        .whitespace_nowrap()
        .cursor_pointer()
        .hover(move |d| {
            if active {
                d.opacity(0.9)
            } else {
                d.bg(rgb(p.hover))
            }
        })
        .child(icon(glyph).size(px(15.)).text_color(rgb(ink)))
        .child(text)
        .when(busy || count > 0, |d| {
            d.child(
                div()
                    .flex()
                    .flex_none()
                    .items_center()
                    .justify_center()
                    .min_w(px(19.))
                    .h(px(19.))
                    .px(px(5.))
                    .rounded_full()
                    .bg(if active {
                        rgba(0xffffff44)
                    } else {
                        rgb(p.line)
                    })
                    .text_size(px(11.))
                    .child(if busy { "…".into() } else { digits(count) }),
            )
        })
}

impl Desktop {
    pub fn reload_people(&mut self) -> Result<()> {
        self.tools.contacts = self.db.contacts()?;
        self.load_sheet_speakers()
    }
    pub fn load_sheet_speakers(&mut self) -> Result<()> {
        self.tools.profile_stats.take();
        self.tools.speakers.clear();
        self.tools.slots.clear();
        self.tools.count = 0;
        if let Some(e) = &self.current {
            self.tools.speakers = self.db.speakers(e.id, &self.tools.contacts)?;
            self.tools.slots = self.db.word_slots(e.id)?;
            self.tools.count = self.db.speaker_count(e.sheet)?;
        }
        Ok(())
    }
    pub fn close_edit(&mut self) {
        #[cfg(target_os = "macos")]
        {
            self.tools.field = None;
            self.tools.serial += 1;
        }
        self.menu = None;
        self.tools.edit = Edit::Closed;
        self.tools.picker_at = None;
        self.tools.query.clear();
        self.tools.replace = false;
    }
    pub fn edit(&mut self, mode: Edit, w: &mut Window, cx: &mut Context<Self>) {
        let old = self.tools.edit;
        self.close_edit();
        if mode != old {
            self.tools.edit = mode;
            self.tools.picker_at = Some(w.mouse_position());
            match mode {
                Edit::Recovery(id) => {
                    let Some(row) = self.pending.iter().find(|r| r.id == id) else {
                        self.close_edit();
                        return;
                    };
                    self.tools.query = row.title.clone();
                    self.tools.recovery_sheet = row.sheet;
                }
                Edit::Title => {
                    self.tools.query = self
                        .current
                        .as_ref()
                        .map(|e| e.title.clone())
                        .unwrap_or_else(|| self.draft_title.clone())
                }
                Edit::Sheet(id) => {
                    self.tools.query = self
                        .history
                        .iter()
                        .find(|e| e.id == id)
                        .map(|e| e.title.clone())
                        .unwrap_or_default()
                }
                Edit::Rename(id) => {
                    self.tools.query = self
                        .tools
                        .contacts
                        .iter()
                        .find(|p| p.id == id)
                        .map(|p| p.name.clone())
                        .unwrap_or_default()
                }
                _ => {}
            }
            self.tools.replace = !self.tools.query.is_empty();
            w.focus(&self.org.focus, cx);
        }
        self.state.clear();
        cx.notify()
    }
    pub fn tag_editor(&mut self, w: &mut Window, cx: &mut Context<Self>) {
        if self.org.pane == Pane::Project {
            self.edit(Edit::Tags, w, cx);
            if self.tools.edit == Edit::Tags
                && let Some(e) = &self.current
            {
                self.background.request(e.sheet);
            }
        }
    }
    fn selected_tags(&self) -> &[String] {
        self.current
            .as_ref()
            .map(|e| e.tags.as_slice())
            .unwrap_or(&self.tools.draft_tags)
    }
    pub fn commit_draft_tags(&mut self, entry: &mut Entry) -> Result<()> {
        if !self.tools.draft_tags.is_empty() {
            self.db
                .set_tags(entry.id, &self.tools.draft_tags.join(" "))?;
            entry.tags = std::mem::take(&mut self.tools.draft_tags);
        }
        Ok(())
    }
    pub fn remove_tag(&mut self, tag: &str) -> Result<()> {
        if self.selected_tags().iter().any(|t| t == tag) {
            self.toggle_tags(tag, true)?;
            if let Some(e) = &self.current {
                self.db.decline_tag(e.sheet, tag)?;
                if let Some(s) = self.background.suggestions.get_mut(&e.sheet) {
                    s.tags.retain(|t| t != tag);
                }
            }
        }
        Ok(())
    }
    fn toggle_tags(&mut self, raw: &str, remove: bool) -> Result<()> {
        let mut selected = self.selected_tags().to_vec();
        let edits = tags(raw)?;
        anyhow::ensure!(!edits.is_empty(), crate::i18n::tr("نام برچسب را بنویسید."));
        for t in edits {
            if remove {
                selected.retain(|v| *v != t);
            } else if !selected.contains(&t) {
                selected.push(t);
            }
        }
        if let Some(e) = &self.current {
            self.db.set_tags(e.sheet, &selected.join(" "))?;
            self.refresh()?;
        } else {
            self.tools.draft_tags = selected;
            self.sync_draft()?;
        }
        self.tools.query.clear();
        #[cfg(target_os = "macos")]
        {
            self.tools.field = None;
            self.tools.serial += 1;
        }
        self.state.clear();
        Ok(())
    }
    fn assign_speaker(&mut self, slot: i64, name: &str, local: bool) -> Result<()> {
        let id = self
            .current
            .as_ref()
            .context(crate::i18n::tr("یک برگه را انتخاب کنید"))?
            .id;
        self.db.assign(id, slot, name, local)?;
        self.refresh()?;
        #[cfg(target_os = "macos")]
        self.refresh_badges(None)?;
        self.close_edit();
        self.state.clear();
        Ok(())
    }
    pub fn respond_to_speaker(
        &mut self,
        clip: i64,
        slot: i64,
        id: i64,
        accept: bool,
    ) -> Result<()> {
        // Never apply an old suggestion to a changed speaker or a different clip.
        if !self
            .db
            .speakers(clip, &self.tools.contacts)?
            .iter()
            .any(|s| s.slot == slot && s.suggestion == Some(id))
        {
            return Ok(());
        }
        if accept {
            let contact = self
                .tools
                .contacts
                .iter()
                .find(|p| p.id == id)
                .context("Contact unavailable")?;
            self.db.assign(clip, slot, &contact.name, false)?;
            self.refresh()?;
        } else {
            self.db.reject(clip, slot, id)?;
            self.reload_people()?;
        }
        #[cfg(target_os = "macos")]
        self.refresh_badges(None)?;
        Ok(())
    }

    pub fn submit_edit(&mut self) -> Result<()> {
        let name = self.tools.query.trim().to_owned();
        if name.is_empty() && !matches!(self.tools.edit, Edit::Recovery(_)) {
            self.close_edit();
            return Ok(());
        }
        match self.tools.edit {
            Edit::Recovery(id) => {
                if let Some(row) = self.pending.iter().find(|r| r.id == id) {
                    self.db
                        .edit_recovery(&row.path, self.tools.recovery_sheet, &name)?;
                    self.pending = self.db.recoveries()?;
                }
            }
            Edit::Tags => return self.toggle_tags(&name, false),
            Edit::Speaker(slot) => return self.assign_speaker(slot, &name, false),
            Edit::Sheet(id) => self.rename_sheet(id, &name)?,
            Edit::Rename(id) => {
                self.db.rename_contact(id, &name)?;
                #[cfg(target_os = "macos")]
                self.refresh_badges(None)?;
                self.org.group = Some((true, name));
                self.refresh()?;
            }
            Edit::Title => {
                if let Some(e) = &self.current {
                    self.rename_sheet(e.sheet, &name)?;
                } else {
                    self.draft_name(name)?;
                }
            }
            Edit::Closed => {}
        }
        self.close_edit();
        self.state.clear();
        Ok(())
    }
    pub fn key(&mut self, event: &KeyDownEvent, _: &mut Window, cx: &mut Context<Self>) {
        #[cfg(not(target_os = "macos"))]
        if self.org.palette_open {
            self.search_input(event, cx);
            return;
        }
        if self.tools.edit == Edit::Closed {
            return;
        }
        #[cfg(target_os = "macos")]
        if self.tools.field.is_some() {
            return;
        }
        let k = &event.keystroke;
        let cmd = k.modifiers.platform || k.modifiers.control;
        match k.key.as_str() {
            "escape" => self.close_edit(),
            "enter" => {
                if let Err(err) = self.submit_edit() {
                    self.state = err.to_string()
                }
            }
            "a" if cmd => self.tools.replace = true,
            "backspace" | "delete" => {
                if self.tools.replace {
                    self.tools.query.clear();
                } else {
                    self.tools.query.pop();
                }
                self.tools.replace = false;
            }
            _ => {
                let value = if cmd && k.key == "v" {
                    cx.read_from_clipboard().and_then(|v| v.text())
                } else if cmd {
                    return;
                } else {
                    k.key_char
                        .clone()
                        .or_else(|| (k.key == "space").then(|| " ".into()))
                };
                if let Some(text) = value {
                    if self.tools.replace {
                        self.tools.query.clear();
                        self.tools.replace = false;
                    }
                    self.tools.query.extend(
                        text.chars()
                            .filter(|c| !c.is_control())
                            .take(200usize.saturating_sub(self.tools.query.chars().count())),
                    );
                }
            }
        }
        cx.stop_propagation();
        cx.notify()
    }
    pub fn speaker_label(&self, slot: i64) -> String {
        self.tools
            .speakers
            .iter()
            .find(|s| s.slot == slot)
            .filter(|s| !s.name.is_empty())
            .map(|s| s.name.clone())
            .unwrap_or_else(|| {
                format!(
                    "{} {}",
                    if i18n::english() {
                        "Speaker"
                    } else {
                        "گویندهٔ"
                    },
                    digits(slot + 1)
                )
            })
    }
    pub fn speaker_button(&self, slot: i64, index: usize, cx: &mut Context<Self>) -> Stateful<Div> {
        let name = self.speaker_label(slot);
        let id = self
            .tools
            .speakers
            .iter()
            .find(|s| s.slot == slot)
            .and_then(|s| s.person)
            .unwrap_or(slot);
        chip(("speaker-label", index))
            .bg(rgb(palette().selected))
            .child(name.clone())
            .child(avatar(&name, id))
            .on_click(cx.listener(move |s, _, w, cx| s.edit(Edit::Speaker(slot), w, cx)))
    }
    fn proposed_tag(&self, cx: &mut Context<Self>) -> Option<Div> {
        let sheet = self.current.as_ref()?.sheet;
        let tag = self
            .background
            .suggestions
            .get(&sheet)?
            .tags
            .iter()
            .find(|t| !self.selected_tags().contains(t))?
            .clone();
        let p = palette();
        let mut row = div()
            .flex()
            .items_center()
            .gap_1()
            .rounded_full()
            .when(!i18n::english(), |d| d.flex_row_reverse())
            .border_1()
            .border_dashed()
            .border_color(rgb(p.line))
            .p(px(3.))
            .max_w_full()
            .text_size(px(12.))
            .text_color(rgb(p.muted))
            .child(icon("spark").mx_1().size(px(13.)).text_color(rgb(p.accent)))
            .child(
                div()
                    .min_w_0()
                    .max_w(px(188.))
                    .truncate()
                    .child(format!("#{tag}")),
            );
        for (id, glyph, accept) in [
            ("accept-tag", "check", true),
            ("decline-tag", "close", false),
        ] {
            let tag = tag.clone();
            row = row.child(
                div()
                    .id(id)
                    .flex_none()
                    .flex()
                    .items_center()
                    .justify_center()
                    .size(px(20.))
                    .cursor_pointer()
                    .rounded_full()
                    .bg(rgb(if accept { p.selected } else { p.raised }))
                    .hover(|d| d.bg(rgb(p.hover)))
                    .child(icon(glyph).size(px(12.)).text_color(rgb(if accept {
                        p.accent
                    } else {
                        p.muted
                    })))
                    .on_click(cx.listener(move |s, _, _, cx| {
                        if s.current.as_ref().map(|e| e.sheet) != Some(sheet) {
                            return;
                        }
                        let result = if accept {
                            s.toggle_tags(&tag, false)
                        } else {
                            s.db.decline_tag(sheet, &tag)
                        };
                        match result {
                            Ok(()) => {
                                if let Some(values) = s.background.suggestions.get_mut(&sheet) {
                                    values.tags.retain(|v| v != &tag);
                                }
                            }
                            Err(e) => s.state = e.to_string(),
                        }
                        cx.notify()
                    })),
            );
        }
        Some(row)
    }

    pub fn title_row(&self, cx: &mut Context<Self>) -> Div {
        let count = self.selected_tags().len();
        let suggestion = self.proposed_tag(cx);
        let mut actions = div().flex().flex_none().items_center().gap(px(7.)).child(
            header_pill(
                "tags",
                i18n::tr("برچسب"),
                "tag",
                count,
                self.tools.edit == Edit::Tags,
                false,
            )
            .on_click(cx.listener(|s, _, w, cx| s.tag_editor(w, cx))),
        );
        if let Some(e) = &self.current {
            let mut sections = self.history.iter().filter(|v| e.sheet == v.sheet);
            #[cfg(target_os = "macos")]
            let busy = sections.clone().any(|e| self.background.detecting(e.id));
            #[cfg(not(target_os = "macos"))]
            let busy = false;
            let audio = sections.any(|v| !v.path.as_os_str().is_empty());
            let text = if audio {
                i18n::tr("گویندگان")
            } else {
                i18n::tr("افراد")
            };
            let pill = header_pill(
                "speakers",
                text,
                if audio { "voices" } else { "people" },
                self.tools.count,
                self.tools.show,
                busy,
            )
            .on_click(cx.listener(|s, _, w, cx| s.speakers(w, cx)))
            .on_mouse_down(
                MouseButton::Right,
                cx.listener(|s, ev: &MouseDownEvent, _, cx| s.speaker_menu(ev.position, cx)),
            )
            .child(
                div()
                    .id("speaker-menu")
                    .flex()
                    .flex_none()
                    .items_center()
                    .justify_center()
                    .w(px(14.))
                    .h(px(24.))
                    .cursor_pointer()
                    .child(
                        icon("down")
                            .size(px(11.))
                            .text_color(rgb(if self.tools.show {
                                palette().on_accent
                            } else {
                                palette().muted
                            })),
                    )
                    .on_click(cx.listener(|s, ev: &ClickEvent, _, cx| {
                        cx.stop_propagation();
                        s.speaker_menu(ev.position(), cx)
                    })),
            );
            actions = actions.child(pill);
        }
        div()
            .flex()
            .flex_col()
            .flex_none()
            .gap_1()
            .child(
                div()
                    .flex()
                    .items_center()
                    .gap_2()
                    .when(i18n::english(), |d| d.flex_row_reverse())
                    .child(actions)
                    .child(
                        div()
                            .flex_1()
                            .min_w_0()
                            .relative()
                            .child(self.sheet_title(cx))
                            .children(
                                self.current
                                    .as_ref()
                                    .and_then(|e| self.title_feedback(e.sheet)),
                            ),
                    ),
            )
            .when_some(self.current.as_ref(), |d, e| {
                let mut total = 0.;
                let mut count = 0;
                for item in self.history.iter().filter(|v| v.sheet == e.sheet) {
                    count += 1;
                    total += item.duration
                }
                d.child(
                    div()
                        .when(!i18n::english(), |d| d.text_right())
                        .text_xs()
                        .text_color(rgb(palette().muted))
                        .child(format!(
                            "{} {}   ·   {} {}",
                            digits(count),
                            if i18n::english() {
                                "sections"
                            } else {
                                "بخش"
                            },
                            time(total as f32),
                            if i18n::english() { "audio" } else { "صدا" }
                        )),
                )
            })
            .when(count > 0 || suggestion.is_some(), |d| {
                let row = div()
                    .flex()
                    .when(!i18n::english(), |d| d.flex_row_reverse())
                    .flex_wrap()
                    .items_center()
                    .px_2()
                    .gap(px(6.))
                    .children(self.selected_tags().iter().enumerate().map(|(i, name)| {
                        let tag = name.clone();
                        let remove = tag.clone();
                        tag_chip(("tag-link", i))
                            .text_color(rgb(palette().accent))
                            .hover(|d| d.border_color(rgb(palette().accent)))
                            .child(div().min_w_0().truncate().child(format!("#{name}")))
                            .on_mouse_down(
                                MouseButton::Right,
                                cx.listener(move |s, ev: &MouseDownEvent, w, cx| {
                                    w.prevent_default();
                                    cx.stop_propagation();
                                    s.tag_menu(remove.clone(), ev.position, cx);
                                }),
                            )
                            .on_click(cx.listener(move |s, _, _, cx| {
                                s.group(tag.clone(), false);
                                cx.notify()
                            }))
                    }));
                d.child(row.children(suggestion))
            })
    }
    pub fn add_speaker(&mut self, w: &mut Window, cx: &mut Context<Self>) {
        let slot = self
            .tools
            .speakers
            .iter()
            .map(|s| s.slot)
            .min()
            .unwrap_or(0)
            .min(0)
            - 1;
        self.edit(Edit::Speaker(slot), w, cx)
    }
    fn speakers(&mut self, w: &mut Window, cx: &mut Context<Self>) {
        self.close_edit();
        self.tools.show = !self.tools.show;
        #[cfg(target_os = "macos")]
        {
            if let Err(err) = self.refresh_badges(None) {
                self.state = err.to_string()
            }
        }
        if self.tools.show {
            #[cfg(target_os = "macos")]
            if let Some(active) = self.current.clone() {
                if std::env::var_os("BOBNEVIS_PREVIEW").is_none() {
                    self.queue_speakers(active.sheet);
                }
                if self
                    .history
                    .iter()
                    .any(|e| e.sheet == active.sheet && !e.path.as_os_str().is_empty())
                {
                    cx.notify();
                    return;
                }
            }
            if self.tools.speakers.is_empty() {
                self.add_speaker(w, cx)
            }
        }
        cx.notify()
    }
    pub fn picker(&self, cx: &mut Context<Self>) -> Stateful<Div> {
        let mode = self.tools.edit;
        let raw = self.tools.query.trim().to_owned();
        let hint = match mode {
            Edit::Tags => crate::i18n::tr("جست‌وجو یا افزودن برچسب…"),
            Edit::Speaker(_) => crate::i18n::tr("نام یا جست‌وجوی مخاطب…"),
            _ => crate::i18n::tr("نام…"),
        };
        #[cfg(target_os = "macos")]
        let field = self.tools.field.as_ref().map(|v| {
            div()
                .flex_1()
                .min_w_0()
                .h(px(34.))
                .px_2()
                .py(px(2.))
                .bg(rgb(palette().paper))
                .rounded(px(12.))
                .child(v.clone())
                .into_any_element()
        });
        #[cfg(not(target_os = "macos"))]
        let field: Option<AnyElement> = None;
        let row = div()
            .flex()
            .when(i18n::english(), |d| d.flex_row_reverse())
            .items_center()
            .gap_1()
            .child(
                button("close-editor", "×")
                    .rounded_full()
                    .size(px(30.))
                    .p_0()
                    .flex()
                    .items_center()
                    .justify_center()
                    .on_click(cx.listener(|s, _, _, cx| {
                        s.close_edit();
                        cx.notify()
                    })),
            )
            .when(!raw.is_empty() || matches!(mode, Edit::Recovery(_)), |r| {
                r.child(
                    button(
                        "submit-editor",
                        if mode == Edit::Tags {
                            crate::i18n::tr("افزودن")
                        } else {
                            crate::i18n::tr("ذخیره")
                        },
                    )
                    .text_color(rgb(palette().accent))
                    .on_click(cx.listener(|s, _, _, cx| {
                        if let Err(e) = s.submit_edit() {
                            s.state = e.to_string()
                        }
                        cx.notify()
                    })),
                )
            })
            .child(field.unwrap_or_else(|| {
                div()
                    .flex_1()
                    .min_w_0()
                    .when(!i18n::english(), |d| d.text_right())
                    .truncate()
                    .rounded(px(12.))
                    .py_1()
                    .px_2()
                    .bg(rgb(if self.tools.replace {
                        palette().selected
                    } else {
                        palette().paper
                    }))
                    .text_color(rgb(if self.tools.query.is_empty() {
                        palette().muted
                    } else {
                        palette().ink
                    }))
                    .child(if self.tools.query.is_empty() {
                        hint.into()
                    } else {
                        self.tools.query.clone()
                    })
                    .child(
                        div()
                            .w(px(2.))
                            .h(px(16.))
                            .bg(rgb(palette().accent))
                            .absolute()
                            .right_0()
                            .top_2(),
                    )
                    .into_any_element()
            }));
        let mut box_ = div()
            .id("edit-box")
            .p_3()
            .rounded(px(15.))
            .bg(rgb(palette().raised))
            .text_sm()
            .when(!i18n::english(), |d| d.text_right())
            .child(row)
            .on_mouse_down_out(cx.listener(|s, _, _, cx| {
                s.close_edit();
                cx.notify()
            }));
        if matches!(mode, Edit::Recovery(_)) {
            box_ = box_.child(self.recovery_destinations(cx));
        }
        if mode == Edit::Tags {
            let selected = self.selected_tags();
            let proposed = self
                .current
                .as_ref()
                .and_then(|e| self.background.suggestions.get(&e.sheet))
                .map(|s| s.tags.as_slice())
                .unwrap_or_default();
            let known = self
                .history
                .iter()
                .flat_map(|e| e.tags.iter())
                .chain(selected)
                .chain(proposed)
                .collect::<std::collections::BTreeSet<_>>();
            let q = raw.trim_start_matches('#').to_lowercase();
            let mut matching = known
                .into_iter()
                .filter(|t| t.contains(&q))
                .collect::<Vec<_>>();
            matching.sort_by_key(|t| {
                (
                    !selected.contains(t),
                    proposed.iter().position(|v| v == *t).unwrap_or(usize::MAX),
                )
            });
            if !matching.is_empty() {
                box_ = box_.child(
                    div()
                        .id("tag-list")
                        .max_h(px(92.))
                        .overflow_y_scroll()
                        .flex()
                        .flex_wrap()
                        .when(!i18n::english(), |d| d.flex_row_reverse())
                        .px_1()
                        .gap(px(6.))
                        .mt_2()
                        .children(matching.into_iter().enumerate().map(|(i, t)| {
                            let on = selected.contains(t);
                            let suggested = !on && proposed.contains(t);
                            let generation = self.generation;
                            let tag = t.clone();
                            tag_chip(("tag-choice", i))
                                .when(!on, |d| {
                                    d.hover(|d| {
                                        d.bg(rgb(palette().hover))
                                            .border_color(rgb(palette().muted))
                                    })
                                })
                                .when(suggested, |d| {
                                    d.text_color(rgb(palette().accent))
                                        .child(icon("spark").size(px(13.)))
                                })
                                .when(on, |d| {
                                    d.bg(rgb(palette().selected))
                                        .border_color(rgb(palette().accent).opacity(0.45))
                                        .text_color(rgb(palette().accent))
                                })
                                .child(div().min_w_0().truncate().child(format!("#{tag}")))
                                .child(icon(if on { "close" } else { "plus" }).size(px(12.)))
                                .on_click(cx.listener(move |s, _, _, cx| {
                                    if s.generation != generation {
                                        return;
                                    }
                                    let result = if on {
                                        s.remove_tag(&tag)
                                    } else {
                                        s.toggle_tags(&tag, false)
                                    };
                                    if let Err(e) = result {
                                        s.state = e.to_string()
                                    }
                                    cx.notify()
                                }))
                        })),
                );
            }
        }
        if let Edit::Speaker(slot) = mode {
            let current = self.tools.speakers.iter().find(|s| s.slot == slot);
            let linked = current.and_then(|s| s.person);
            let suggested = current.and_then(|s| s.suggestion);
            let q = raw.to_lowercase();
            if let Some(id) = suggested
                && let Some(p) = self.tools.contacts.iter().find(|p| p.id == id)
            {
                let name = p.name.clone();
                box_ = box_.child(
                    div()
                        .flex()
                        .flex_row_reverse()
                        .items_center()
                        .gap_2()
                        .child(format!("صدای {name} است؟"))
                        .child(
                            button("accept", crate::i18n::tr("بله")).on_click(cx.listener(
                                move |s, _, _, cx| {
                                    if let Err(e) = s.assign_speaker(slot, &name, false) {
                                        s.state = e.to_string()
                                    }
                                    cx.notify()
                                },
                            )),
                        )
                        .child(
                            button("reject", crate::i18n::tr("خیر")).on_click(cx.listener(
                                move |s, _, _, cx| {
                                    if let Some(e) = &s.current
                                        && let Err(err) =
                                            s.respond_to_speaker(e.id, slot, id, false)
                                    {
                                        s.state = err.to_string()
                                    }
                                    cx.notify()
                                },
                            )),
                        ),
                );
            }
            let choices = self.tools.contacts.iter().filter(|p| {
                p.name.to_lowercase().contains(&q) || p.tag.to_lowercase().contains(&q)
            });
            box_ = box_.child(
                div()
                    .id("contacts")
                    .max_h(px(112.))
                    .overflow_y_scroll()
                    .children(choices.map(|p| {
                        let name = p.name.clone();
                        chip(("link", p.id as usize))
                            .when(!i18n::english(), |d| d.flex_row_reverse())
                            .when(linked == Some(p.id), |d| {
                                d.bg(rgb(palette().selected))
                                    .text_color(rgb(palette().accent))
                                    .hover(|d| d.bg(rgb(palette().selected)))
                            })
                            .child(avatar(&name, p.id))
                            .child(name.clone())
                            .child(
                                div()
                                    .text_xs()
                                    .text_color(rgb(palette().muted))
                                    .child(p.tag.clone()),
                            )
                            .when(linked == Some(p.id), |d| d.child("✓"))
                            .on_click(cx.listener(move |s, _, _, cx| {
                                if let Err(e) = s.assign_speaker(slot, &name, false) {
                                    s.state = e.to_string()
                                }
                                cx.notify()
                            }))
                    })),
            );
            if !raw.is_empty()
                && !self
                    .tools
                    .contacts
                    .iter()
                    .any(|p| p.name.to_lowercase() == q)
            {
                box_ = box_.child(
                    div()
                        .flex()
                        .flex_row_reverse()
                        .child(
                            button("new-contact", format!("افزودن «{raw}» به مخاطبان"))
                                .text_color(rgb(palette().accent))
                                .on_click(cx.listener(|s, _, _, cx| {
                                    if let Err(e) = s.submit_edit() {
                                        s.state = e.to_string()
                                    }
                                    cx.notify()
                                })),
                        )
                        .child(
                            button("local-name", crate::i18n::tr("فقط در این برگه")).on_click(
                                cx.listener(move |s, _, _, cx| {
                                    if let Err(e) = s.assign_speaker(slot, &raw, true) {
                                        s.state = e.to_string()
                                    }
                                    cx.notify()
                                }),
                            ),
                        ),
                );
            }
            if let Some(current) = current
                && !current.name.is_empty()
            {
                let name = current.name.clone();
                box_ = box_.child(
                    div()
                        .flex()
                        .flex_row_reverse()
                        .when(linked.is_some(), |d| {
                            d.child(
                                button("open-profile", crate::i18n::tr("نمایهٔ مخاطب")).on_click(
                                    cx.listener(move |s, _, _, cx| {
                                        s.close_edit();
                                        s.group(name.clone(), true);
                                        cx.notify()
                                    }),
                                ),
                            )
                        })
                        .child(
                            button("unlink", crate::i18n::tr("برداشتن نام"))
                                .text_color(rgb(palette().warning))
                                .on_click(cx.listener(move |s, _, _, cx| {
                                    if let Err(e) = s.assign_speaker(slot, "", false) {
                                        s.state = e.to_string()
                                    }
                                    cx.notify()
                                })),
                        ),
                );
            }
        }
        box_
    }
}
impl Desktop {
    pub fn contact_list(&self, cx: &mut Context<Self>) -> Div {
        div().children(self.tools.contacts.iter().map(|p| {
            let name = p.name.clone();
            let count = self
                .history
                .iter()
                .filter(|e| e.sheet == e.id && e.people.contains(&name))
                .count();
            let id = p.id;
            chip(("contact", p.id as usize))
                .on_mouse_down(
                    MouseButton::Right,
                    cx.listener(move |s, ev: &MouseDownEvent, _, cx| {
                        s.contact_menu(id, ev.position, cx)
                    }),
                )
                .when(!i18n::english(), |d| d.flex_row_reverse())
                .py_2()
                .child(avatar(&name, p.id))
                .child(name.clone())
                .child(div().text_color(rgb(palette().muted)).child(p.tag.clone()))
                .when(p.learned > 0, |d| d.child(icon("wave")))
                .child(div().flex_1())
                .child(digits(count))
                .on_click(cx.listener(move |s, _, _, cx| {
                    s.group(name.clone(), true);
                    cx.notify()
                }))
        }))
    }
}
#[cfg(target_os = "macos")]
pub(super) fn detect(
    path: &std::path::Path,
    base: &std::path::Path,
) -> Result<bobnevis_core::people::Detection> {
    use std::{
        io::Write,
        process::{Command, Stdio},
    };
    let mut child = Command::new(std::env::current_exe()?.with_file_name("Voices"))
        .arg(base)
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .spawn()?;
    let mut input = child.stdin.take().unwrap();
    let mut failure = None;
    let decoded = audio::decode(path, |block| {
        let bytes = block
            .iter()
            .flat_map(|x| x.to_le_bytes())
            .collect::<Vec<_>>();
        failure = input.write_all(&bytes).err();
        failure.is_none()
    });
    drop(input);
    let output = child.wait_with_output()?;
    decoded?;
    if let Some(e) = failure {
        return Err(e.into());
    }
    anyhow::ensure!(
        output.status.success(),
        crate::i18n::tr("شناسایی گویندگان انجام نشد. دریافت مدل را بررسی کنید.")
    );
    let mut d = bobnevis_core::people::Detection::default();
    for line in std::str::from_utf8(&output.stdout)?.lines() {
        let mut fields = line.split_whitespace();
        match (fields.next(), fields.next()) {
            (Some("turn"), Some(n)) => d.turns.push((
                n.parse()?,
                fields.next().context("missing start")?.parse()?,
                fields.next().context("missing end")?.parse()?,
            )),
            (Some("voice"), Some(n)) => {
                d.voices.insert(
                    n.parse()?,
                    fields.map(str::parse).collect::<Result<Vec<_>, _>>()?,
                );
            }
            _ => {}
        }
    }
    Ok(d)
}
