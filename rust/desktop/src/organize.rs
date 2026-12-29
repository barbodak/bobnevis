use super::*;
use std::collections::BTreeMap;
use std::io::Write;
use view::{button, time};

#[derive(Default, PartialEq, Clone, Copy)]
pub enum Pane {
    #[default]
    Project,
    Tags,
    People,
    Dictations,
    Recovery,
}
pub struct Organize {
    pub pane: Pane,
    pub hidden: bool,
    #[cfg(target_os = "macos")]
    pub search: Option<NativeView>,
    pub palette_open: bool,
    pub cursor: usize,
    scroll: ScrollHandle,
    pub query: String,
    pub matches: std::collections::HashMap<i64, (i64, String)>,
    pub search_epoch: u64,
    pub searching: bool,
    pub group: Option<(bool, String)>,
    pub focus: FocusHandle,
    pub limit: Option<u64>,
    pub history_offset: usize,
    pub confirming: Option<i64>,
}
impl Organize {
    pub fn new(db: &Library, cx: &mut Context<Desktop>) -> Self {
        let limit = db
            .preference("limit")
            .ok()
            .flatten()
            .and_then(|v| v.parse().ok());
        Self {
            pane: Pane::Project,
            limit,
            hidden: false,
            #[cfg(target_os = "macos")]
            search: None,
            palette_open: false,
            cursor: 0,
            scroll: ScrollHandle::new(),
            query: String::new(),
            matches: Default::default(),
            search_epoch: 0,
            searching: false,
            group: None,
            focus: cx.focus_handle(),
            history_offset: 0,
            confirming: None,
        }
    }
    pub fn visible(&self, e: &Entry) -> bool {
        if e.sheet != e.id {
            return false;
        }
        match &self.group {
            None => true,
            Some((true, n)) => e.people.contains(n),
            Some((false, n)) => e.matches_tag(n),
        }
    }
}
impl Desktop {
    pub fn panel(&mut self, pane: Pane) {
        if self.navigation_locked() {
            return;
        }

        self.clear_search();
        self.player = None;
        self.state.clear();
        self.close_edit();
        self.org.pane = pane;
        self.org.history_offset = 0;
        self.org.confirming = None;
        self.org.group = None;
        if self.capture.is_none() {
            self.retry = None;
        }
    }
    pub fn refresh(&mut self) -> Result<()> {
        self.history = self.db.recent()?;
        if let Some(selected) = self.current.as_ref() {
            self.current = self.history.iter().find(|e| e.id == selected.id).cloned();
        }
        self.reload_people()
    }
    pub fn group(&mut self, name: String, person: bool) {
        if self.navigation_locked() {
            return;
        }
        self.close_edit();
        self.org.confirming = None;
        self.org.group = Some((person, name));
        self.org.pane = if person { Pane::People } else { Pane::Tags };
    }
    pub fn organization(&self, cx: &mut Context<Self>) -> AnyElement {
        let panel = div()
            .text_right()
            .id("panel")
            .size_full()
            .overflow_y_scroll()
            .p_7();
        let heading = |label: &str| {
            div()
                .font_weight(FontWeight::SEMIBOLD)
                .text_2xl()
                .mb_3()
                .child(label.to_owned())
        };
        let note = |label: &str| {
            div()
                .text_sm()
                .text_color(rgb(palette().muted))
                .mb_4()
                .child(label.to_owned())
        };
        match self.org.pane {
            Pane::Dictations => {
                let offset = self.org.history_offset;
                let rows = match self.db.dictations(offset) {
                    Ok(rows) => rows,
                    Err(e) => return panel.child(e.to_string()).into_any_element(),
                };
                let more = rows.len() > 30;
                panel
                    .child(heading(crate::i18n::tr("تاریخچهٔ دیکته")))
                    .when(rows.is_empty(), |d| {
                        d.child(note(crate::i18n::tr("هنوز دیکته‌ای ذخیره نشده است.")))
                    })
                    .children(rows.into_iter().take(30).map(|(id, when, text)| {
                        let confirm = self.org.confirming == Some(id);
                        div()
                            .border_b_1()
                            .border_color(rgb(palette().line))
                            .py_3()
                            .child(div().text_lg().child(text.clone()))
                            .child(
                                div()
                                    .flex()
                                    .items_center()
                                    .mt_2()
                                    .gap_3()
                                    .child(
                                        div()
                                            .id(("copy-voice", id as usize))
                                            .text_color(rgb(palette().accent))
                                            .cursor_pointer()
                                            .child(crate::i18n::tr("کپی"))
                                            .on_click(cx.listener(move |s, _, _, cx| {
                                                cx.write_to_clipboard(ClipboardItem::new_string(
                                                    text.clone(),
                                                ));
                                                s.state = crate::i18n::tr("کپی شد").into();
                                                cx.notify()
                                            })),
                                    )
                                    .child(
                                        div()
                                            .id(("remove-voice", id as usize))
                                            .text_sm()
                                            .cursor_pointer()
                                            .text_color(rgb(if confirm {
                                                palette().warning
                                            } else {
                                                palette().muted
                                            }))
                                            .child(if confirm {
                                                crate::i18n::tr("تأیید حذف")
                                            } else {
                                                crate::i18n::tr("حذف")
                                            })
                                            .on_click(cx.listener(move |s, _, _, cx| {
                                                if s.org.confirming == Some(id) {
                                                    match s.db.remove_dictation(id) {
                                                        Err(e) => s.state = e.to_string(),
                                                        Ok(()) => {
                                                            if s.db
                                                                .dictations(offset)
                                                                .is_ok_and(|v| v.is_empty())
                                                            {
                                                                s.org.history_offset =
                                                                    offset.saturating_sub(30);
                                                            }
                                                            s.state.clear()
                                                        }
                                                    }
                                                    s.org.confirming = None;
                                                } else {
                                                    s.org.confirming = Some(id)
                                                }
                                                cx.notify()
                                            })),
                                    )
                                    .when(confirm, |d| {
                                        d.child(
                                            button("cancel-remove", crate::i18n::tr("انصراف"))
                                                .on_click(cx.listener(|s, _, _, cx| {
                                                    s.org.confirming = None;
                                                    cx.notify()
                                                })),
                                        )
                                    })
                                    .child(
                                        div()
                                            .flex_1()
                                            .text_sm()
                                            .text_color(rgb(palette().muted))
                                            .child(view::digits(when)),
                                    ),
                            )
                    }))
                    .child(
                        div()
                            .flex()
                            .mt_3()
                            .gap_3()
                            .when(offset > 0, |d| {
                                d.child(button("newer", crate::i18n::tr("جدیدتر")).on_click(
                                    cx.listener(|s, _, _, cx| {
                                        s.org.history_offset =
                                            s.org.history_offset.saturating_sub(30);
                                        cx.notify()
                                    }),
                                ))
                            })
                            .when(more, |d| {
                                d.child(button("older", crate::i18n::tr("قدیمی‌تر")).on_click(
                                    cx.listener(|s, _, _, cx| {
                                        s.org.history_offset += 30;
                                        cx.notify()
                                    }),
                                ))
                            }),
                    )
                    .into_any_element()
            }
            Pane::Recovery => panel
                .child(heading(crate::i18n::tr("بازیابی ضبط‌ها")))
                .child(note(crate::i18n::tr(
                    "متن این ضبط‌ها ذخیره نشده است. می‌توانید دوباره تلاش کنید.",
                )))
                .children(self.pending.iter().enumerate().map(|(i, path)| {
                    let path = path.clone();
                    let name = path
                        .file_stem()
                        .unwrap_or_default()
                        .to_string_lossy()
                        .to_string();
                    div()
                        .id(("recover", i))
                        .flex()
                        .items_center()
                        .justify_between()
                        .py_2()
                        .border_b_1()
                        .border_color(rgb(palette().line))
                        .cursor_pointer()
                        .child(name)
                        .child(
                            div()
                                .text_color(rgb(palette().accent))
                                .child(crate::i18n::tr("تلاش دوباره")),
                        )
                        .on_click(cx.listener(move |s, _, _, cx| {
                            s.start_file(path.clone(), true);
                            cx.notify()
                        }))
                }))
                .into_any_element(),
            Pane::People | Pane::Tags => {
                let person = self.org.pane == Pane::People;
                if let Some((_, name)) = &self.org.group {
                    let entries = self
                        .history
                        .iter()
                        .filter(|e| self.org.visible(e))
                        .collect::<Vec<_>>();
                    let secs = entries.iter().map(|e| e.duration).sum::<f64>();
                    return panel
                        .child(
                            button(
                                "up",
                                if person {
                                    crate::i18n::tr("همهٔ افراد  →")
                                } else {
                                    crate::i18n::tr("همهٔ برچسب‌ها  →")
                                },
                            )
                            .text_color(rgb(palette().accent))
                            .on_click(cx.listener(|s, _, _, cx| {
                                s.close_edit();
                                s.org.group = None;
                                cx.notify()
                            })),
                        )
                        .when(person, |d| d.child(self.profile(name, cx)))
                        .when(!person, |d| d.child(heading(&format!("#{name}"))))
                        .child(note(&format!(
                            "{} برگه   ·   {} صدا",
                            entries.len(),
                            time(secs as f32)
                        )))
                        .children(entries.into_iter().map(|e| {
                            let e = e.clone();
                            div()
                                .id(("project", e.id as usize))
                                .py_3()
                                .border_b_1()
                                .border_color(rgb(palette().line))
                                .cursor_pointer()
                                .hover(|v| v.text_color(rgb(palette().accent)))
                                .child(e.title.clone())
                                .on_click(cx.listener(move |s, _, _, cx| {
                                    s.select(e.clone());
                                    cx.notify()
                                }))
                        }))
                        .into_any_element();
                }
                if person {
                    return panel
                        .child(heading(crate::i18n::tr("افراد")))
                        .when(self.tools.contacts.is_empty(), |d| {
                            d.child(note(crate::i18n::tr(
                                "روی نام گوینده در برگه بزنید و او را به مخاطبان اضافه کنید.",
                            )))
                        })
                        .child(self.contact_list(cx))
                        .into_any_element();
                }
                let mut names = BTreeMap::<String, usize>::new();
                for e in self.history.iter().filter(|e| e.sheet == e.id) {
                    let mut unique = std::collections::BTreeSet::new();
                    if person {
                        unique.extend(e.people.iter().cloned())
                    } else {
                        for tag in &e.tags {
                            unique.insert(tag.clone());
                            for (i, _) in tag.match_indices('/') {
                                unique.insert(tag[..i].to_owned());
                            }
                        }
                    }
                    for n in unique {
                        *names.entry(n).or_default() += 1;
                    }
                }
                panel
                    .child(heading(if person {
                        crate::i18n::tr("افراد")
                    } else {
                        crate::i18n::tr("برچسب‌ها")
                    }))
                    .child(note(crate::i18n::tr(
                        "برای افزودن برچسب، دکمهٔ کنار عنوان برگه را بزنید.",
                    )))
                    .children(names.into_iter().enumerate().map(|(i, (name, count))| {
                        let level = if person { 0 } else { name.matches('/').count() };
                        div()
                            .id(("group", i))
                            .flex_row_reverse()
                            .py_3()
                            .pr(px((level.min(6) * 16) as f32))
                            .flex()
                            .justify_between()
                            .border_b_1()
                            .border_color(rgb(palette().line))
                            .cursor_pointer()
                            .hover(|v| v.text_color(rgb(palette().accent)))
                            .child(if person {
                                name.clone()
                            } else {
                                format!("#{name}")
                            })
                            .child(view::digits(count))
                            .on_click(cx.listener(move |s, _, _, cx| {
                                s.group(name.clone(), person);
                                cx.notify()
                            }))
                    }))
                    .into_any_element()
            }
            _ => div().into_any_element(),
        }
    }

    pub fn section_action(&mut self, id: &'static str, cx: &mut Context<Self>) -> Result<()> {
        if self.busy || (self.stop.is_some() && matches!(id, "remove" | "retry" | "trash")) {
            return Ok(());
        }
        let Some(e) = self.current.clone() else {
            return Ok(());
        };
        self.close_edit();
        match id {
            "copy" => cx.write_to_clipboard(ClipboardItem::new_string(self.doc.body.clone())),
            "srt" => self.save_file("srt", true, cx),
            "sidecar" if !e.recording && !e.archived && is_video(&e.path) => {
                let contents = self.db.subtitles(e.sheet, Some(e.id))?;
                match std::fs::File::create_new(e.path.with_extension("srt")) {
                    Ok(mut file) => {
                        file.write_all(contents.as_bytes())?;
                        self.state = i18n::tr("فایل ذخیره شد.").into()
                    }
                    Err(err) if err.kind() == std::io::ErrorKind::AlreadyExists => {
                        self.save_file("srt", true, cx)
                    }
                    Err(err) => return Err(err.into()),
                }
            }
            "timed" | "named" => {
                cx.write_to_clipboard(ClipboardItem::new_string(self.timed_text(id == "named")))
            }
            "show" => cx.reveal_path(&e.path),
            "restore" => self.restore_transcript()?,
            "retry" => self.process_file(e.path.clone(), false, Some(e)),
            "pin" => {
                self.db.pin(e.id, !e.pinned)?;
                self.refresh()?;
            }
            "trash" => {
                self.player = None;
                self.db
                    .archive_recording(e.id, &self.root.join("captures"), platform::trash)?;
                self.refresh()?;
            }
            "remove" => {
                self.player = None;
                #[cfg(target_os = "macos")]
                if e.recording && !e.archived && e.path.exists() {
                    self.db.archive_recording(
                        e.id,
                        &self.root.join("captures"),
                        platform::trash,
                    )?;
                }
                let next = self.db.remove_section(&e)?;
                self.history = self.db.recent()?;
                if let Some(e) = self.history.iter().find(|e| Some(e.id) == next).cloned() {
                    self.select(e)
                } else {
                    self.new_sheet()
                }
            }
            _ => {}
        }
        Ok(())
    }
    pub fn export(&mut self, cx: &mut Context<Self>) {
        self.save_file("md", false, cx)
    }
    pub fn save_file(&mut self, ext: &'static str, section: bool, cx: &mut Context<Self>) {
        if self.busy {
            return;
        }
        let Some(e) = &self.current else {
            return;
        };
        let external = section && !e.recording && !e.path.as_os_str().is_empty();
        let directory = if external {
            e.path.parent().map(PathBuf::from)
        } else {
            None
        }
        .or_else(std::env::home_dir)
        .unwrap_or_default();
        let name = if external {
            e.path
                .file_stem()
                .and_then(|n| n.to_str())
                .unwrap_or(&e.title)
        } else {
            &e.title
        }
        .replace(['/', ':', '\\'], "-")
        .chars()
        .take(64)
        .collect::<String>();
        let contents = if ext == "ass" {
            self.db.active_subtitles(e.sheet)
        } else if ext == "srt" {
            self.db.subtitles(e.sheet, section.then_some(e.id))
        } else {
            self.db.sheet_markdown(e.sheet)
        };
        let text = match contents {
            Ok(md) => md,
            Err(err) => {
                self.state = err.to_string();
                return;
            }
        };
        let prompt = cx.prompt_for_new_path(&directory, Some(&format!("{name}.{ext}")));
        cx.spawn(async move |this, cx| {
            let Ok(Ok(Some(path))) = prompt.await else {
                return;
            };
            let result = (|| -> Result<()> {
                anyhow::ensure!(
                    path.extension()
                        .is_some_and(|value| value.eq_ignore_ascii_case(ext)),
                    "پسوند فایل باید ‎.{ext} باشد"
                );
                let mut file = std::fs::File::create_new(&path)
                    .context(crate::i18n::tr("نام تازه‌ای برای فایل انتخاب کنید"))?;
                file.write_all(text.as_bytes())?;
                Ok(())
            })();
            let _ = this.update(cx, |s, cx| {
                s.state = match result {
                    Ok(()) => crate::i18n::tr("فایل ذخیره شد.").into(),
                    Err(e) => format!("{e:#}"),
                };
                cx.notify()
            });
        })
        .detach()
    }
}

impl Desktop {
    pub fn clear_search(&mut self) {
        self.org.palette_open = false;
        self.org.query.clear();
        self.org.matches.clear();
        self.org.searching = false;
        self.org.search_epoch += 1;
        #[cfg(target_os = "macos")]
        {
            self.org.search = None;
        }
    }
    pub fn toggle_search(&mut self, w: &mut Window, cx: &mut Context<Self>) {
        if self.org.palette_open {
            self.clear_search();
            w.focus(&self.org.focus, cx);
        } else {
            self.close_edit();
            self.org.palette_open = true;
            self.org.cursor = 0;
            self.org.scroll = ScrollHandle::new();
            #[cfg(target_os = "macos")]
            match editor::search(self, w, cx) {
                Ok(view) => {
                    w.focus(&view.focus_handle(cx), cx);
                    self.org.search = Some(view);
                }
                Err(e) => {
                    self.clear_search();
                    self.state = e.to_string();
                }
            }
            #[cfg(not(target_os = "macos"))]
            w.focus(&self.org.focus, cx);
        }
        cx.notify()
    }
    pub fn search(&mut self, value: String, cx: &mut Context<Self>) {
        if !self.org.palette_open {
            return;
        }
        self.org.cursor = 0;
        self.org.scroll.scroll_to_item(0);
        self.org.search_epoch += 1;
        let epoch = self.org.search_epoch;
        self.org.query = value;
        self.org.matches.clear();
        self.org.searching = !self.org.query.trim().is_empty();
        if !self.org.searching {
            return;
        }
        let query = self.org.query.trim().to_owned();
        let db = self.root.join("library.sqlite");
        cx.spawn(async move |this, cx| {
            cx.background_executor()
                .timer(Duration::from_millis(170))
                .await;
            if !this
                .update(cx, |s, _| s.org.search_epoch == epoch)
                .unwrap_or(false)
            {
                return;
            }
            let result = cx
                .background_executor()
                .spawn(async move { Library::search(&db, &query) })
                .await;
            let _ = this.update(cx, |s, cx| {
                if s.org.search_epoch != epoch {
                    return;
                }
                s.org.searching = false;
                match result {
                    Ok(hits) => s.org.matches = hits,
                    Err(e) => s.state = e.to_string(),
                }
                cx.notify()
            });
        })
        .detach()
    }
}

impl Desktop {
    fn results(&self) -> Vec<&Entry> {
        let mut rows: Vec<_> = self
            .history
            .iter()
            .filter(|e| {
                e.id == e.sheet
                    && (self.org.query.trim().is_empty() || self.org.matches.contains_key(&e.id))
            })
            .collect();
        rows.sort_by_key(|e| std::cmp::Reverse((e.modified, e.id)));
        rows
    }
    fn open_hit(&mut self, sheet: i64) {
        if self.navigation_locked() {
            return;
        }
        let section = self.org.matches.get(&sheet).map_or(sheet, |hit| hit.0);
        self.clear_search();
        self.org.group = None;
        if let Some(e) = self.history.iter().find(|e| e.id == section).cloned() {
            self.select(e);
        }
    }
    pub fn search_key(&mut self, key: isize, cx: &mut Context<Self>) {
        let rows = self.results();
        match key {
            -16 => self.clear_search(),
            -15 => {
                if let Some(row) = rows.get(self.org.cursor) {
                    self.open_hit(row.id)
                }
            }
            -17 | -18 => {
                let max = rows.len().saturating_sub(1);
                self.org.cursor = if key == -17 {
                    self.org.cursor.saturating_sub(1)
                } else {
                    (self.org.cursor + 1).min(max)
                };
                self.org.scroll.scroll_to_item(self.org.cursor);
            }
            _ => return,
        }
        cx.notify()
    }
    #[cfg(not(target_os = "macos"))]
    pub fn search_input(&mut self, event: &KeyDownEvent, cx: &mut Context<Self>) {
        let k = &event.keystroke;
        let mut q = self.org.query.clone();
        match k.key.as_str() {
            "escape" => return self.search_key(-16, cx),
            "up" => return self.search_key(-17, cx),
            "down" => return self.search_key(-18, cx),
            "enter" => return self.search_key(-15, cx),
            "backspace" => {
                q.pop();
            }
            "v" if k.modifiers.control => {
                if let Some(text) = cx.read_from_clipboard().and_then(|v| v.text()) {
                    q.push_str(&text)
                }
            }
            "space" => q.push(' '),
            _ if k.modifiers.control || k.modifiers.platform => return,
            _ => {
                if let Some(text) = &k.key_char {
                    q.push_str(text)
                } else {
                    return;
                }
            }
        }
        self.search(
            q.chars().filter(|c| !c.is_control()).take(200).collect(),
            cx,
        );
        cx.notify()
    }
    pub fn search_palette(&self, w: &Window, cx: &Context<Self>) -> Div {
        let p = palette();
        let rows = self.results();
        let en = i18n::english();
        let input = div().flex_1().min_w_0().h(px(30.));
        #[cfg(target_os = "macos")]
        let input = input.children(self.org.search.clone());
        #[cfg(not(target_os = "macos"))]
        let input = input
            .line_height(px(30.))
            .truncate()
            .when(!en, |d| d.text_right())
            .when(self.org.query.is_empty(), |d| {
                d.text_color(rgb(p.muted))
                    .child(i18n::tr("جست‌وجو در برگه‌ها"))
            })
            .when(!self.org.query.is_empty(), |d| {
                d.child(self.org.query.clone())
            });
        div()
            .absolute()
            .inset_0()
            .flex()
            .flex_col()
            .items_center()
            .pt(px(68.))
            .child(
                div()
                    .absolute()
                    .inset_0()
                    .bg(rgba(0x050918b8))
                    .occlude()
                    .on_mouse_down(
                        MouseButton::Left,
                        cx.listener(|s, _, w, cx| s.toggle_search(w, cx)),
                    ),
            )
            .child(
                div()
                    .w(px(530.))
                    .flex()
                    .flex_col()
                    .rounded_xl()
                    .occlude()
                    .bg(rgb(p.paper))
                    .border_1()
                    .border_color(rgb(p.line))
                    .shadow_lg()
                    .child(
                        div()
                            .flex()
                            .items_center()
                            .gap_2()
                            .px_3()
                            .py_2()
                            .border_b_1()
                            .border_color(rgb(p.line))
                            .when(!en, |d| d.flex_row_reverse())
                            .child(view::icon("search"))
                            .child(input)
                            .child(
                                button("close-search", "Esc")
                                    .px_2()
                                    .py_0p5()
                                    .text_xs()
                                    .text_color(rgb(p.muted))
                                    .bg(rgb(p.raised))
                                    .on_click(cx.listener(|s, _, w, cx| s.toggle_search(w, cx))),
                            ),
                    )
                    .child(
                        div()
                            .id("search-results")
                            .track_scroll(&self.org.scroll)
                            .overflow_y_scroll()
                            .max_h((w.viewport_size().height - px(178.)).min(px(328.)))
                            .p_1p5()
                            .when(rows.is_empty(), |d| {
                                d.child(
                                    div()
                                        .py_6()
                                        .text_center()
                                        .text_sm()
                                        .text_color(rgb(p.muted))
                                        .child(if self.org.searching {
                                            i18n::tr("در حال جست‌وجو…")
                                        } else {
                                            i18n::tr("برگه‌ای پیدا نشد.")
                                        }),
                                )
                            })
                            .children(rows.into_iter().enumerate().map(|(i, e)| {
                                let id = e.id;
                                let excerpt = self
                                    .org
                                    .matches
                                    .get(&id)
                                    .map(|h| &h.1)
                                    .filter(|s| !s.is_empty())
                                    .unwrap_or(&e.excerpt);
                                div()
                                    .id(("result", id as usize))
                                    .px_3()
                                    .h(px(52.))
                                    .rounded_md()
                                    .flex()
                                    .items_center()
                                    .gap_3()
                                    .cursor_pointer()
                                    .when(!en, |d| d.flex_row_reverse())
                                    .when(self.org.cursor == i, |d| {
                                        d.bg(rgb(p.selected)).text_color(rgb(p.accent))
                                    })
                                    .hover(|d| d.bg(rgb(p.hover)))
                                    .child(view::icon("edit").size(px(15.)))
                                    .child(
                                        div()
                                            .flex_1()
                                            .min_w_0()
                                            .when(!en, |d| d.text_right())
                                            .child(
                                                div()
                                                    .text_sm()
                                                    .font_weight(FontWeight::MEDIUM)
                                                    .truncate()
                                                    .child(e.title.clone()),
                                            )
                                            .when(!excerpt.is_empty(), |d| {
                                                d.child(
                                                    div()
                                                        .text_xs()
                                                        .truncate()
                                                        .text_color(rgb(p.muted))
                                                        .child(excerpt.clone()),
                                                )
                                            }),
                                    )
                                    .when(self.org.cursor == i, |d| d.child("↵"))
                                    .on_click(cx.listener(move |s, _, w, cx| {
                                        s.open_hit(id);
                                        w.focus(&s.org.focus, cx);
                                        cx.notify()
                                    }))
                            })),
                    )
                    .child(
                        div()
                            .border_t_1()
                            .border_color(rgb(p.line))
                            .px_4()
                            .py_2()
                            .text_xs()
                            .text_color(rgb(p.muted))
                            .when(!en, |d| d.text_right())
                            .child(if en {
                                "↑ ↓   Navigate       ↵   Open sheet"
                            } else {
                                "↑ ↓   جابه‌جایی        ↵   باز کردن برگه"
                            }),
                    ),
            )
    }
}
