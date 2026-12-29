use super::*;
use bobnevis_core::people::{Contact, Speaker, tags};
use view::{action, button, digits, icon, time};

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
    #[cfg(target_os = "macos")]
    pub pending: std::collections::VecDeque<(i64, PathBuf)>,
    #[cfg(target_os = "macos")]
    pub detecting: Option<i64>,
    pub query: String,
    pub replace: bool,
    pub draft_tags: Vec<String>,
    pub contacts: Vec<Contact>,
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
impl Desktop {
    pub fn reload_people(&mut self) -> Result<()> {
        self.tools.contacts = self.db.contacts()?;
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
        if self.busy {
            return;
        }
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
            self.focus_title = false;
            w.focus(&self.org.focus, cx);
        }
        self.state.clear();
        cx.notify()
    }
    pub fn tag_editor(&mut self, w: &mut Window, cx: &mut Context<Self>) {
        if self.org.pane == Pane::Project {
            self.edit(Edit::Tags, w, cx);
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
            if self.viewing_capture()
                && let Some(c) = &mut self.capture
            {
                c.tags = selected.clone();
                self.save_capture_target()?;
            }
            self.tools.draft_tags = selected;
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
        self.refresh_badges(Some(id))?;
        self.close_edit();
        self.state.clear();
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
            Edit::Sheet(id) => {
                self.db.rename(id, &name)?;
                self.refresh()?;
                #[cfg(target_os = "macos")]
                if self.current.as_ref().is_some_and(|e| e.sheet == id)
                    && let Some(editor) = &self.editor
                {
                    editor.set_title(&name)?;
                }
            }
            Edit::Rename(id) => {
                self.db.rename_contact(id, &name)?;
                #[cfg(target_os = "macos")]
                self.refresh_badges(None)?;
                self.org.group = Some((true, name));
                self.refresh()?;
            }
            Edit::Title => {
                if let Some(e) = &self.current {
                    self.db.rename(e.sheet, &name)?;
                    self.refresh()?;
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
            .unwrap_or_else(|| format!("گویندهٔ {}", digits(slot + 1)))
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
    pub fn title_row(&self, cx: &mut Context<Self>) -> Div {
        let n = self.tools.count;
        let mut speakers = if self.current.as_ref().is_some_and(|e| {
            self.history
                .iter()
                .any(|v| e.sheet == v.sheet && !v.path.as_os_str().is_empty())
        }) {
            crate::i18n::tr("گویندگان").to_string()
        } else {
            crate::i18n::tr("افراد").to_string()
        };
        if n > 0 {
            speakers.push_str(&format!(" · {}", digits(n)))
        }
        #[cfg(target_os = "macos")]
        if self.tools.show && self.tools.detecting.is_some() {
            speakers = crate::i18n::tr("شناسایی…").into()
        }

        let count = self.selected_tags().len();
        let label = if count == 0 {
            crate::i18n::tr("برچسب").to_string()
        } else {
            format!("{} · {}", i18n::tr("برچسب"), digits(count))
        };
        div()
            .flex()
            .flex_col()
            .flex_none()
            .gap_1()
            .child(
                div()
                    .flex()
                    .items_center()
                    .gap_1()
                    .child(
                        action("tags", &label, "tag")
                            .rounded_full()
                            .bg(rgb(if self.tools.edit == Edit::Tags {
                                palette().selected
                            } else {
                                palette().bg
                            }))
                            .on_click(cx.listener(|s, _, w, cx| s.tag_editor(w, cx))),
                    )
                    .when(self.current.is_some(), |d| {
                        d.child(
                            div()
                                .flex()
                                .gap_1()
                                .items_center()
                                .h(px(34.))
                                .rounded_full()
                                .bg(rgb(if self.tools.show {
                                    palette().accent
                                } else {
                                    palette().bg
                                }))
                                .on_mouse_down(
                                    MouseButton::Right,
                                    cx.listener(|s, e: &MouseDownEvent, _, cx| {
                                        s.speaker_menu(e.position, cx)
                                    }),
                                )
                                .child(
                                    div()
                                        .id("speaker-menu")
                                        .size(px(26.))
                                        .rounded_full()
                                        .cursor_pointer()
                                        .flex()
                                        .items_center()
                                        .justify_center()
                                        .hover(|d| d.bg(rgba(0xffffff22)))
                                        .child(icon("down").size(px(14.)).text_color(rgb(
                                            if self.tools.show {
                                                0xffffff
                                            } else {
                                                palette().muted
                                            },
                                        )))
                                        .on_click(cx.listener(|s, e: &ClickEvent, _, cx| {
                                            s.speaker_menu(e.position(), cx)
                                        })),
                                )
                                .child(
                                    div()
                                        .id("speakers")
                                        .h_full()
                                        .w(px(100.))
                                        .flex()
                                        .items_center()
                                        .justify_end()
                                        .pr_2()
                                        .gap_1()
                                        .cursor_pointer()
                                        .text_size(px(13.))
                                        .font_weight(FontWeight::MEDIUM)
                                        .text_color(rgb(if self.tools.show {
                                            0xffffff
                                        } else {
                                            palette().ink
                                        }))
                                        .child(speakers)
                                        .child(icon("people").text_color(rgb(if self.tools.show {
                                            0xffffff
                                        } else {
                                            palette().ink
                                        })))
                                        .on_click(cx.listener(|s, _, w, cx| s.speakers(w, cx))),
                                ),
                        )
                    })
                    .child(div().flex_1().min_w_0().child(self.sheet_title(cx))),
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
                        .text_right()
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
            .when(count > 0, |d| {
                let row = div()
                    .flex()
                    .flex_row_reverse()
                    .flex_wrap()
                    .gap_1()
                    .children(self.selected_tags().iter().enumerate().map(|(i, name)| {
                        let tag = name.clone();
                        chip(("tag-link", i))
                            .text_color(rgb(palette().accent))
                            .child(format!("#{name}"))
                            .on_click(cx.listener(move |s, _, _, cx| {
                                s.group(tag.clone(), false);
                                cx.notify()
                            }))
                    }));
                d.child(row)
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
        if self.busy {
            return;
        }
        self.close_edit();
        self.tools.show = !self.tools.show;
        #[cfg(target_os = "macos")]
        {
            if let Err(err) = self.refresh_badges(None) {
                self.state = err.to_string()
            }
            if !self.tools.show {
                self.tools.pending.clear();
            }
        }
        if self.tools.show {
            #[cfg(target_os = "macos")]
            if let Some(active) = self.current.clone() {
                self.queue_speakers();
                if self.tools.detecting.is_some()
                    || self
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
                .h(px(30.))
                .child(v.clone())
                .into_any_element()
        });
        #[cfg(not(target_os = "macos"))]
        let field: Option<AnyElement> = None;
        let row = div()
            .flex()
            .items_center()
            .gap_2()
            .child(
                button("close-editor", "×").on_click(cx.listener(|s, _, _, cx| {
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
                    .text_right()
                    .truncate()
                    .rounded_md()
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
            .p_2()
            .rounded_lg()
            .bg(rgb(palette().bg))
            .text_sm()
            .text_right()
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
            let known = self
                .history
                .iter()
                .flat_map(|e| e.tags.iter())
                .chain(selected)
                .collect::<std::collections::BTreeSet<_>>();
            let q = raw.trim_start_matches('#').to_lowercase();
            let mut matching = known
                .into_iter()
                .filter(|t| t.contains(&q))
                .collect::<Vec<_>>();
            matching.sort_by_key(|t| !selected.contains(t));
            if !matching.is_empty() {
                box_ = box_.child(
                    div()
                        .id("tag-list")
                        .max_h(px(92.))
                        .overflow_y_scroll()
                        .flex()
                        .flex_wrap()
                        .flex_row_reverse()
                        .gap_1()
                        .mt_1()
                        .children(matching.into_iter().enumerate().map(|(i, t)| {
                            let on = selected.contains(t);
                            let tag = t.clone();
                            chip(("tag-choice", i))
                                .when(on, |d| {
                                    d.bg(rgb(palette().selected))
                                        .text_color(rgb(palette().accent))
                                })
                                .child(format!("#{tag}  {}", if on { "×" } else { "+" }))
                                .on_click(cx.listener(move |s, _, _, cx| {
                                    if let Err(e) = s.toggle_tags(&tag, on) {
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
                                            s.db.reject(e.id, slot, id)
                                                .and_then(|_| s.reload_people())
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
                            .flex_row_reverse()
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
    pub fn profile(&self, name: &str, cx: &mut Context<Self>) -> Div {
        let Some(p) = self.tools.contacts.iter().find(|p| p.name == name) else {
            return div();
        };
        let id = p.id;
        let stats = self.db.stats(id).unwrap_or_default();
        let permanent = p.tag.clone();
        let talks = self
            .history
            .iter()
            .filter(|e| stats.talks.contains(&e.id))
            .collect::<Vec<_>>();
        div()
            .flex()
            .flex_col()
            .gap_2()
            .child(
                div()
                    .flex()
                    .flex_row_reverse()
                    .items_center()
                    .gap_2()
                    .child(avatar(name, id))
                    .child(div().text_xl().child(name.to_string()))
                    .child(
                        div()
                            .text_sm()
                            .text_color(rgb(palette().muted))
                            .id("copy-id")
                            .cursor_pointer()
                            .child(p.tag.clone())
                            .child("  ⧉")
                            .on_click(cx.listener(move |s, _, _, cx| {
                                cx.write_to_clipboard(ClipboardItem::new_string(permanent.clone()));
                                s.state = crate::i18n::tr("شناسه کپی شد").into();
                                cx.notify()
                            })),
                    )
                    .child(div().flex_1())
                    .child(
                        div()
                            .id("contact-options")
                            .cursor_pointer()
                            .p_1p5()
                            .rounded_md()
                            .hover(|d| d.bg(rgb(palette().hover)))
                            .child(icon("more").text_color(rgb(palette().accent)))
                            .on_click(cx.listener(move |s, ev: &ClickEvent, _, cx| {
                                s.contact_menu(id, ev.position(), cx)
                            })),
                    ),
            )
            .child(
                div()
                    .text_sm()
                    .text_color(rgb(palette().muted))
                    .child(if p.learned > 0 {
                        format!("صدا از {} ضبط آموخته شده است", digits(p.learned))
                    } else {
                        crate::i18n::tr("صدا هنوز آموخته نشده است").into()
                    }),
            )
            .when(!talks.is_empty(), |d| {
                d.child(format!(
                    "{} بخش  ·  {}٪ سهم گفتار  ·  آخرین حضور {}",
                    digits(talks.len()),
                    digits((100. * stats.seconds / stats.total.max(0.01)).round()),
                    digits(stats.last.clone())
                ))
                .children(talks.iter().map(|e| {
                    let entry = (*e).clone();
                    div()
                        .id(("talk", entry.id as usize))
                        .cursor_pointer()
                        .text_sm()
                        .text_color(rgb(palette().accent))
                        .child(format!(
                            "{}   ·   {}   ·   {}",
                            entry.title,
                            digits(&entry.created),
                            entry.source()
                        ))
                        .on_click(cx.listener(move |s, _, _, cx| {
                            s.select(entry.clone());
                            s.tools.show = true;
                            cx.notify()
                        }))
                }))
            })
            .when(stats.words > 0, |d| {
                d.child(format!(
                    "{} واژه  ·  {} زمان گفتار  ·  {} واژه در دقیقه",
                    digits(stats.words),
                    time(stats.seconds as f32),
                    digits((stats.words as f64 * 60. / stats.seconds.max(1.)).round())
                ))
            })
            .when(!stats.frequent.is_empty(), |d| {
                d.child(format!(
                    "واژه‌های پرتکرار     {}",
                    stats
                        .frequent
                        .into_iter()
                        .map(|(w, count)| format!("{w} ({})", digits(count)))
                        .collect::<Vec<_>>()
                        .join("   ·   ")
                ))
            })
            .when(!stats.together.is_empty(), |d| {
                d.child(
                    div()
                        .flex()
                        .flex_row_reverse()
                        .items_center()
                        .child(crate::i18n::tr("همراه با"))
                        .children(
                            stats
                                .together
                                .into_iter()
                                .enumerate()
                                .map(|(i, (other, n))| {
                                    chip(("co", i))
                                        .child(format!("{other} ({})", digits(n)))
                                        .on_click(cx.listener(move |s, _, _, cx| {
                                            s.group(other.clone(), true);
                                            cx.notify()
                                        }))
                                }),
                        ),
                )
            })
    }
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
                .flex_row_reverse()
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
    #[cfg(target_os = "macos")]
    pub fn queue_speakers(&mut self) {
        if let Some(active) = self.current.clone() {
            self.tools.pending = self
                .history
                .iter()
                .rev()
                .filter(|e| {
                    e.sheet == active.sheet
                        && !e.archived
                        && e.path.is_file()
                        && Some(e.id) != self.tools.detecting
                        && self
                            .db
                            .section_features(e.id)
                            .is_ok_and(|(_, has_speakers, _)| !has_speakers)
                })
                .map(|e| (e.id, e.path.clone()))
                .collect();
            self.pump_people();
        }
    }
    #[cfg(target_os = "macos")]
    pub fn pump_people(&mut self) {
        if self.in_progress()
            || self.tools.detecting.is_some()
            || std::env::var_os("BOBNEVIS_PREVIEW").is_some()
        {
            return;
        }
        let Some((clip, path)) = self.tools.pending.pop_front() else {
            return;
        };
        self.tools.detecting = Some(clip);
        // The Speakers pill shows detection progress without moving the editor.
        let tx = self.events.clone();
        let root = self.root.join("speakers");
        std::thread::spawn(move || {
            let result = detect(&path, &root);
            let _ = tx.send_blocking(Event::Detected(clip, result));
        });
    }
}
#[cfg(target_os = "macos")]
fn detect(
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
