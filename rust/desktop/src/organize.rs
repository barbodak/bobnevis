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
    Details,
    Storage,
    Recovery,
}
pub struct Organize {
    pub pane: Pane,
    pub group: Option<(bool, String)>,
    pub fields: [String; 3],
    pub field: usize,
    pub focus: FocusHandle,
    pub replace: bool,
    pub limit: Option<u64>,
    pub usage: u64,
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
            pane: if limit.is_none() && cfg!(target_os = "macos") {
                Pane::Storage
            } else {
                Pane::Project
            },
            limit,
            group: None,
            focus: cx.focus_handle(),
            field: 0,
            fields: Default::default(),
            replace: false,
            history_offset: 0,
            confirming: None,
            usage: db.usage().unwrap_or(0),
        }
    }
    pub fn visible(&self, e: &Entry) -> bool {
        match &self.group {
            None => true,
            Some((true, n)) => e.people.contains(n),
            Some((false, n)) => e.matches_tag(n),
        }
    }
}
impl Desktop {
    pub fn save_limit(&mut self) -> Result<()> {
        self.db
            .remember("limit", &self.org.limit.unwrap_or(0).to_string())?;
        self.org.pane = Pane::Project;
        Ok(())
    }
    pub fn panel(&mut self, pane: Pane) {
        if self.active() {
            return;
        }

        self.player = None;
        self.state.clear();
        self.org.pane = pane;
        self.org.history_offset = 0;
        self.org.confirming = None;
        self.org.group = None;
        self.retry = None;
        if pane == Pane::Storage {
            self.org.limit = self
                .db
                .preference("limit")
                .ok()
                .flatten()
                .and_then(|v| v.parse().ok());
            self.org.usage = self.db.usage().unwrap_or(0)
        }
    }
    fn refresh(&mut self) -> Result<()> {
        self.history = self.db.recent()?;
        if let Some(selected) = self.current.as_ref() {
            self.current = self.history.iter().find(|e| e.id == selected.id).cloned();
        }
        Ok(())
    }
    pub fn edit_details(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        if self.active() {
            return;
        }
        if let Some(e) = &self.current {
            self.org.fields = [
                e.title.clone(),
                e.tags
                    .iter()
                    .map(|t| format!("#{t}"))
                    .collect::<Vec<_>>()
                    .join(" "),
                e.people.join(", "),
            ];
            self.org.field = 0;
            self.org.replace = true;
            self.org.pane = Pane::Details;
            window.focus(&self.org.focus, cx);
        }
    }
    pub fn save_details(&mut self) -> Result<()> {
        let id = self.current.as_ref().context("یک برگه را انتخاب کنید")?.id;
        let [title, tags, people] = &self.org.fields;
        self.db.edit(id, title, tags, people)?;
        #[cfg(target_os = "macos")]
        if let Some(editor) = &self.editor {
            editor.set_title(title.trim())?;
        }
        self.refresh()?;
        self.org.pane = Pane::Project;
        self.org.group = None;
        self.state.clear();
        Ok(())
    }
    pub fn key(&mut self, event: &KeyDownEvent, _: &mut Window, cx: &mut Context<Self>) {
        if self.org.pane != Pane::Details {
            return;
        }
        let k = &event.keystroke;
        let cmd = k.modifiers.platform || k.modifiers.control;
        let idx = self.org.field;
        match k.key.as_str() {
            "escape" => self.org.pane = Pane::Project,
            "enter" => {
                if let Err(err) = self.save_details() {
                    self.state = err.to_string()
                }
            }
            "tab" => {
                self.org.field = (idx + if k.modifiers.shift { 2 } else { 1 }) % 3;
                self.org.replace = true;
            }
            "a" if cmd => self.org.replace = true,
            "backspace" | "delete" => {
                if self.org.replace {
                    self.org.fields[idx].clear()
                } else {
                    self.org.fields[idx].pop();
                }
                self.org.replace = false;
            }
            _ => {
                let text = if k.key == "v" && cmd {
                    cx.read_from_clipboard().and_then(|v| v.text())
                } else if cmd {
                    None
                } else {
                    k.key_char.clone()
                };
                if let Some(text) = text {
                    if self.org.replace {
                        self.org.fields[idx].clear();
                        self.org.replace = false;
                    }
                    self.org.fields[idx].extend(text.chars().filter(|c| !c.is_control()).take(500));
                }
            }
        }
        cx.stop_propagation();
        cx.notify();
    }
    pub fn nav(&self, cx: &mut Context<Self>) -> Div {
        div()
            .flex()
            .flex_col()
            .gap_1()
            .mb_2()
            .child(
                view::action("new", "برگه جدید", "plus")
                    .justify_end()
                    .bg(rgb(palette().selected))
                    .text_color(rgb(palette().accent))
                    .on_click(cx.listener(|s, _, _, cx| {
                        s.new_sheet();
                        cx.notify()
                    })),
            )
            .children(
                [
                    (Pane::Project, "همهٔ برگه‌ها"),
                    (Pane::Tags, "برچسب‌ها"),
                    (Pane::People, "افراد"),
                    (Pane::Dictations, "تاریخچهٔ دیکته"),
                ]
                .into_iter()
                .enumerate()
                .map(|(i, (pane, label))| {
                    div()
                        .id(("nav", i))
                        .px_2()
                        .py_1()
                        .rounded_md()
                        .text_sm()
                        .cursor_pointer()
                        .hover(|v| v.bg(rgb(palette().hover)))
                        .when(self.org.pane == pane && self.org.group.is_none(), |v| {
                            v.text_color(rgb(palette().accent))
                        })
                        .flex()
                        .flex_row_reverse()
                        .items_center()
                        .gap_2()
                        .child(view::icon(["folder", "tag", "people", "mic"][i]))
                        .child(label)
                        .on_click(cx.listener(move |s, _, _, cx| {
                            s.panel(pane);
                            cx.notify()
                        }))
                }),
            )
    }
    fn group(&mut self, name: String, person: bool) {
        if self.active() {
            return;
        }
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
                    .child(heading("تاریخچهٔ دیکته"))
                    .when(rows.is_empty(), |d| {
                        d.child(note("هنوز دیکته‌ای ذخیره نشده است."))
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
                                            .child("کپی")
                                            .on_click(cx.listener(move |s, _, _, cx| {
                                                cx.write_to_clipboard(ClipboardItem::new_string(
                                                    text.clone(),
                                                ));
                                                s.state = "کپی شد".into();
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
                                                "تأیید حذف"
                                            } else {
                                                "حذف"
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
                                        d.child(button("cancel-remove", "انصراف").on_click(
                                            cx.listener(|s, _, _, cx| {
                                                s.org.confirming = None;
                                                cx.notify()
                                            }),
                                        ))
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
                                d.child(button("newer", "جدیدتر").on_click(cx.listener(
                                    |s, _, _, cx| {
                                        s.org.history_offset =
                                            s.org.history_offset.saturating_sub(30);
                                        cx.notify()
                                    },
                                )))
                            })
                            .when(more, |d| {
                                d.child(button("older", "قدیمی‌تر").on_click(cx.listener(
                                    |s, _, _, cx| {
                                        s.org.history_offset += 30;
                                        cx.notify()
                                    },
                                )))
                            }),
                    )
                    .into_any_element()
            }
            Pane::Recovery => panel
                .child(heading("بازیابی ضبط‌ها"))
                .child(note(
                    "متن این ضبط‌ها ذخیره نشده است. می‌توانید دوباره تلاش کنید.",
                ))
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
                        .child(div().text_color(rgb(palette().accent)).child("تلاش دوباره"))
                        .on_click(cx.listener(move |s, _, _, cx| {
                            s.start_file(path.clone(), true);
                            cx.notify()
                        }))
                }))
                .into_any_element(),
            Pane::Storage => {
                let used = self.org.usage as f64 / 1e9;
                panel
                    .child(heading("فضای ضبط‌ها"))
                    .child(note(
                        "این تنظیم فقط برای صداهایی است که با این برنامه ضبط می‌کنید.",
                    ))
                    .child(
                        div()
                            .mb_4()
                            .child(format!("فضای مصرف‌شده: {used:.2} گیگابایت")),
                    )
                    .children(
                        [
                            (0, "نگهداری همهٔ ضبط‌ها"),
                            (1, "۱ گیگابایت  ·  حدود ۹ ساعت"),
                            (5, "۵ گیگابایت  ·  حدود ۴۳ ساعت  ·  پیشنهادی"),
                            (10, "۱۰ گیگابایت  ·  حدود ۸۷ ساعت"),
                        ]
                        .into_iter()
                        .map(|(gb, label)| {
                            let bytes = gb * 1_000_000_000u64;
                            let selected = self.org.limit.unwrap_or(0) == bytes;
                            div()
                                .id(("storage", gb as usize))
                                .border_1()
                                .border_color(rgb(if selected {
                                    palette().accent
                                } else {
                                    palette().line
                                }))
                                .rounded_md()
                                .mb_2()
                                .p_3()
                                .cursor_pointer()
                                .hover(|v| v.bg(rgb(palette().hover)))
                                .child(format!("{}  {label}", if selected { "●" } else { "○" }))
                                .on_click(cx.listener(move |s, _, _, cx| {
                                    s.org.limit = Some(bytes);
                                    cx.notify()
                                }))
                        }),
                    )
                    .child(note(
                        "آخرین ضبط، فایل‌های ورودی و ضبط‌های سنجاق‌شده یا ناتمام حفظ می‌شوند.",
                    ))
                    .child(note(
                        "پس از ذخیرهٔ متن، صداهای قدیمیِ مازاد به سطل زباله می‌روند.",
                    ))
                    .child(
                        button("apply-limit", "ذخیره")
                            .bg(rgb(palette().ink))
                            .hover(|s| s.bg(rgb(palette().inverted)))
                            .text_color(rgb(palette().paper))
                            .on_click(cx.listener(|s, _, _, cx| {
                                match s.save_limit() {
                                    Ok(()) => {
                                        s.org.pane = Pane::Project;
                                        s.state = "تنظیمات ذخیره شد.".into()
                                    }
                                    Err(e) => s.state = e.to_string(),
                                }
                                cx.notify()
                            })),
                    )
                    .into_any_element()
            }
            Pane::Details => panel
                .child(heading("مشخصات برگه"))
                .children(
                    [
                        "عنوان",
                        "برچسب‌ها   ·   #دانشگاه/آب   #امتحان",
                        "افراد   ·   نام‌ها را با ویرگول جدا کنید",
                    ]
                    .into_iter()
                    .enumerate()
                    .map(|(i, label)| {
                        let selected = i == self.org.field;
                        div()
                            .mb_4()
                            .child(
                                div()
                                    .mb_1()
                                    .text_sm()
                                    .text_color(rgb(palette().muted))
                                    .child(label),
                            )
                            .child(
                                div()
                                    .id(("field", i))
                                    .cursor_text()
                                    .p_3()
                                    .border_1()
                                    .rounded_md()
                                    .border_color(rgb(if selected {
                                        palette().accent
                                    } else {
                                        palette().line
                                    }))
                                    .min_h(px(46.))
                                    .when(selected && self.org.replace, |v| {
                                        v.bg(rgb(palette().selected))
                                    })
                                    .child(format!(
                                        "{}{}",
                                        self.org.fields[i],
                                        if selected { "│" } else { "" }
                                    ))
                                    .on_click(cx.listener(move |s, _, w, cx| {
                                        s.org.field = i;
                                        s.org.replace = false;
                                        w.focus(&s.org.focus, cx);
                                        cx.notify()
                                    })),
                            )
                    }),
                )
                .child(
                    div()
                        .flex()
                        .gap_3()
                        .child(
                            button("save", "ذخیرهٔ تغییرات")
                                .text_color(rgb(palette().accent))
                                .bg(rgb(palette().selected))
                                .on_click(cx.listener(|s, _, _, cx| {
                                    if let Err(e) = s.save_details() {
                                        s.state = e.to_string()
                                    }
                                    cx.notify()
                                })),
                        )
                        .child(
                            button("cancel", "انصراف").on_click(cx.listener(|s, _, _, cx| {
                                s.org.pane = Pane::Project;
                                cx.notify()
                            })),
                        ),
                )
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
                                    "همهٔ افراد  →"
                                } else {
                                    "همهٔ برچسب‌ها  →"
                                },
                            )
                            .text_color(rgb(palette().accent))
                            .on_click(cx.listener(|s, _, _, cx| {
                                s.org.group = None;
                                cx.notify()
                            })),
                        )
                        .child(heading(&if person {
                            name.clone()
                        } else {
                            format!("#{name}")
                        }))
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
                let mut names = BTreeMap::<String, usize>::new();
                for e in &self.history {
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
                panel.child(heading(if person{"افراد"}else{"برچسب‌ها"}))
                    .child(note(if person{"نام افراد را در مشخصات برگه بنویسید تا برگه‌های هر نفر را اینجا ببینید."}else{"در مشخصات برگه برچسب اضافه کنید. هر برچسب، زیربرچسب‌هایش را هم در بر می‌گیرد."}))
                    .children(names.into_iter().enumerate().map(|(i,(name,count))|{
                        let level=if person{0}else{name.matches('/').count()};
                        div().id(("group",i)).flex_row_reverse().py_3().pr(px((level.min(6)*16) as f32)).flex().justify_between().border_b_1().border_color(rgb(palette().line)).cursor_pointer().hover(|v|v.text_color(rgb(palette().accent)))
                            .child(if person{name.clone()}else{format!("#{name}")}).child(view::digits(count))
                            .on_click(cx.listener(move |s,_,_,cx|{s.group(name.clone(),person);cx.notify()}))
                    })).into_any_element()
            }
            _ => div().into_any_element(),
        }
    }

    pub fn project_actions(&self, e: &Entry, cx: &mut Context<Self>) -> Div {
        let tags = e
            .tags
            .iter()
            .map(|t| format!("#{t}"))
            .chain(e.people.iter().cloned())
            .collect::<Vec<_>>()
            .join("   ");
        div()
            .flex()
            .flex_col()
            .gap_1()
            .when(!tags.is_empty(), |d| {
                d.child(
                    div()
                        .text_sm()
                        .text_right()
                        .text_color(rgb(palette().accent))
                        .truncate()
                        .child(tags),
                )
            })
            .child(
                div()
                    .flex()
                    .items_center()
                    .gap_1()
                    .flex_row_reverse()
                    .child(
                        view::action("details", "مشخصات", "edit").on_click(cx.listener(
                            |s, _, w, cx| {
                                s.edit_details(w, cx);
                                cx.notify()
                            },
                        )),
                    )
                    .when(e.recording && !e.archived, |v| {
                        v.child(
                            button(
                                "pin",
                                if e.pinned {
                                    "برداشتن سنجاق"
                                } else {
                                    "سنجاق صدا"
                                },
                            )
                            .on_click(cx.listener(|s, _, _, cx| {
                                if let Some(e) = &s.current {
                                    if let Err(err) =
                                        s.db.pin(e.id, !e.pinned).and_then(|_| s.refresh())
                                    {
                                        s.state = err.to_string()
                                    }
                                }
                                cx.notify()
                            })),
                        )
                    })
                    .child(div().flex_1()),
            )
    }
    pub fn export(&self, cx: &mut Context<Self>) {
        let Some(e) = &self.current else {
            return;
        };
        let name = e
            .title
            .replace(['/', ':', '\\'], "-")
            .chars()
            .take(64)
            .collect::<String>();
        let text = e.markdown(&self.doc.body);
        let prompt = cx.prompt_for_new_path(
            &std::env::home_dir().unwrap_or_default(),
            Some(&format!("{name}.md")),
        );
        cx.spawn(async move |this, cx| {
            let Ok(Ok(Some(path))) = prompt.await else {
                return;
            };
            let result = (|| -> Result<()> {
                anyhow::ensure!(
                    path.extension().is_some_and(|ext| ext == "md"),
                    "پسوند فایل باید ‎.md باشد"
                );
                let mut file =
                    std::fs::File::create_new(&path).context("نام تازه‌ای برای فایل انتخاب کنید")?;
                file.write_all(text.as_bytes())?;
                Ok(())
            })();
            let _ = this.update(cx, |s, cx| {
                s.state = match result {
                    Ok(()) => "فایل مارک‌داون ذخیره شد.".into(),
                    Err(e) => format!("{e:#}"),
                };
                cx.notify()
            });
        })
        .detach()
    }
}
