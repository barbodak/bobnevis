use super::*;
// Shared layout dimensions for the window, editor and recording controls.
const SIDEBAR_WIDTH: f32 = 244.;
const SIDEBAR_ROW: f32 = 32.;
const PILL_ACTION: f32 = 34.;
const TOOLBAR_HEIGHT: f32 = 8. + PILL_ACTION + 10. + 20.;
const PAPER_BOTTOM: f32 = 64.;
const EMPTY_HEIGHT: f32 = 474.;
const MAX_PAPER_WIDTH: f32 = 872.;
fn sheet_margin(compact: bool) -> f32 {
    if compact { 20. } else { 32. }
}

fn idle_pip(cx: &App) -> AnyElement {
    let pip = icons::penguin(96.);
    if cx.reduce_motion() {
        return pip.into_any_element();
    }
    // Keep the layout fixed while Pip breathes. No idle frames on filled papers.
    div()
        .relative()
        .size(px(96.))
        .flex_none()
        .child(
            pip.absolute().bottom_0().with_animation(
                "pip-breathe",
                Animation::new(Duration::from_secs(6))
                    .repeat()
                    .with_max_fps(15.),
                |image, t| {
                    let phase = t * std::f32::consts::TAU;
                    let breath = (2. * phase).sin();
                    image.left(px(phase.sin() * 1.8)).h(px(96. + breath * 1.8))
                },
            ),
        )
        .with_spring(
            "pip-arrival",
            SpringAnimation::new(SpringConfig::new(225., 16.5, 1.))
                .to(1_f32)
                .from(0.),
            |pip, t| pip.top(px((t - 1.) * 24.)).opacity(t.clamp(0., 1.)),
        )
        .into_any_element()
}

fn title_drag() -> Div {
    div()
        .flex_none()
        .h(px(50.))
        .w_full()
        .on_mouse_down(MouseButton::Left, |e, w, _| {
            if e.click_count == 2 {
                w.titlebar_double_click()
            } else {
                w.start_window_move()
            }
        })
}
pub(super) fn time(seconds: f32) -> String {
    let s = seconds as u32;
    digits(format!("{}:{:02}", s / 60, s % 60))
}
pub(super) fn button(id: &'static str, text: impl Into<SharedString>) -> Stateful<Div> {
    div()
        .id(id)
        .px_3()
        .py_2()
        .rounded_md()
        .cursor_pointer()
        .text_sm()
        .font_weight(FontWeight::MEDIUM)
        .when(id != "import" && id != "record" && id != "apps", |d| {
            d.hover(|s| s.bg(rgb(palette().hover)))
        })
        .child(text.into())
}
pub use crate::icons::icon;
pub fn action(id: &'static str, label: &str, glyph: &str) -> Stateful<Div> {
    button(id, label.to_owned())
        .flex()
        .items_center()
        .gap_2()
        .child(icon(glyph).text_color(rgb(match id {
            "record" => 0xffffff,
            "import" => palette().paper,
            "copy" | "play" | "export" => palette().accent,
            _ => palette().ink,
        })))
}
pub fn digits(text: impl ToString) -> String {
    if i18n::english() {
        return text.to_string();
    }
    text.to_string()
        .chars()
        .map(|c| {
            if c.is_ascii_digit() {
                char::from_u32(0x6f0 + c as u32 - 48).unwrap()
            } else {
                c
            }
        })
        .collect()
}
// Every fixed sidebar action uses the same hit area and icon column. Keep
// shortcuts in their own LTR text run so the Persian label can't reorder them.
fn sidebar_row(
    id: &'static str,
    label: &'static str,
    glyph: &str,
    selected: bool,
) -> Stateful<Div> {
    let p = palette();
    let accent = selected;
    div()
        .id(id)
        .w_full()
        .h(px(SIDEBAR_ROW))
        .flex_none()
        .flex()
        .when(!i18n::english(), |d| d.flex_row_reverse())
        .items_center()
        .gap(px(9.))
        .px(px(10.))
        .rounded(px(7.))
        .cursor_pointer()
        .text_size(px(13.5))
        .line_height(px(20.))
        .font_weight(if accent {
            FontWeight::MEDIUM
        } else {
            FontWeight::NORMAL
        })
        .text_color(rgb(if accent { p.accent } else { p.ink }))
        .when(selected, |d| d.bg(rgb(p.selected)))
        .when(!selected, |d| d.hover(|s| s.bg(rgb(p.hover))))
        .active(|s| s.bg(rgb(p.selected)))
        .child(
            icon(glyph)
                .size(px(16.))
                .text_color(rgb(if accent { p.accent } else { p.muted })),
        )
        .child(div().truncate().child(label))
}
fn sheet_label(title: String, recording: bool) -> Div {
    div()
        .flex()
        .items_center()
        .gap_2()
        .when(i18n::english(), |d| d.flex_row_reverse())
        .when(recording, |d| {
            let red = rgb(palette().warning);
            d.child(
                div()
                    .flex_none()
                    .size(px(8.))
                    .rounded_full()
                    .bg(red)
                    .shadow(vec![
                        BoxShadow::new(px(0.), px(0.), red.opacity(0.65).into())
                            .blur_radius(px(7.))
                            .spread_radius(px(2.)),
                    ]),
            )
        })
        .child(
            div()
                .flex_1()
                .min_w_0()
                .text_size(px(13.5))
                .font_weight(FontWeight::MEDIUM)
                .line_height(px(20.))
                .truncate()
                .child(title),
        )
}
fn shortcut_hint(label: String) -> Div {
    div()
        .flex_1()
        .min_w_0()
        .truncate()
        .when(!i18n::english(), |d| d.text_left())
        .when(i18n::english(), |d| d.text_right())
        .text_color(rgb(palette().muted))
        .text_size(px(11.5))
        .font_weight(FontWeight::NORMAL)
        .child(label)
}
impl Desktop {
    fn nav(&self, cx: &mut Context<Self>) -> Div {
        div()
            .flex_none()
            .flex()
            .flex_col()
            .gap(px(2.))
            .child(
                sidebar_row("new", i18n::tr("برگه جدید"), "plus", false)
                    .child(shortcut_hint(
                        if cfg!(target_os = "macos") {
                            "⌘ N"
                        } else {
                            "Ctrl + N"
                        }
                        .into(),
                    ))
                    .on_click(cx.listener(|s, _, _, cx| {
                        s.new_sheet();
                        cx.notify()
                    })),
            )
            .children(
                [
                    (Pane::Tags, "tags-nav", "برچسب‌ها", "tag"),
                    (Pane::People, "people-nav", "افراد", "people"),
                    (Pane::Dictations, "history-nav", "تاریخچهٔ دیکته", "history"),
                ]
                .into_iter()
                .map(|(pane, id, label, glyph)| {
                    let selected = self.org.pane == pane;
                    sidebar_row(id, i18n::tr(label), glyph, selected).on_click(cx.listener(
                        move |s, _, _, cx| {
                            // A second click returns to the last sheet, including a blank draft.
                            s.panel(if selected && s.org.group.is_none() {
                                Pane::Project
                            } else {
                                pane
                            });
                            cx.notify()
                        },
                    ))
                }),
            )
    }
    fn notice(&self, cx: &mut Context<Self>) -> Div {
        div()
            .absolute()
            .bottom(px(76.))
            .left(px(16.))
            .right(px(16.))
            .flex()
            .justify_center()
            .child(
                div()
                    .flex()
                    .flex_col()
                    .max_w(px(460.))
                    .min_w_0()
                    .occlude()
                    .bg(rgb(palette().raised))
                    .rounded_xl()
                    .border_1()
                    .border_color(rgb(palette().line))
                    .shadow_lg()
                    .p_2()
                    .text_size(px(13.))
                    .gap_1()
                    .child(
                        div()
                            .flex()
                            .items_center()
                            .gap_2()
                            .when(!i18n::english(), |d| d.flex_row_reverse())
                            .child(icon("info").text_color(rgb(palette().accent)))
                            .child(
                                div()
                                    .min_w_0()
                                    .max_w(px(370.))
                                    .when(!i18n::english(), |d| d.text_right())
                                    .child(self.state.clone()),
                            )
                            .child(
                                div()
                                    .id("dismiss-message")
                                    .rounded_full()
                                    .cursor_pointer()
                                    .flex()
                                    .flex_none()
                                    .items_center()
                                    .justify_center()
                                    .size(px(24.))
                                    .hover(|d| d.bg(rgb(palette().hover)))
                                    .child(icon("close").size(px(13.)))
                                    .on_click(cx.listener(|s, _, _, cx| {
                                        s.state.clear();
                                        s.denied = None;
                                        cx.notify();
                                    })),
                            ),
                    )
                    .child(
                        div()
                            .flex()
                            .flex_wrap()
                            .justify_center()
                            .gap_1()
                            .text_color(rgb(palette().accent))
                            .when_some(self.denied.filter(|&kind| cfg!(target_os = "macos") || (cfg!(windows) && kind == 1)), |d, kind| {
                                d.child(
                                    button(
                                        "allow-source",
                                        if i18n::english() {
                                            "Allow access"
                                        } else {
                                            "دادن دسترسی"
                                        },
                                    )
                                    .on_click(
                                        move |_, _, _cx| {
                                            #[cfg(windows)]
                                            _cx.open_url("ms-settings:privacy-microphone");
                                            #[cfg(target_os = "macos")]
                                            editor::permission(kind);
                                            #[cfg(not(target_os = "macos"))]
                                            let _ = kind;
                                        },
                                    ),
                                )
                            })
                            .when(
                                !self.failed.is_empty() && self.retry.is_none() && !self.active(),
                                |d| {
                                    d.child(button("retry-batch", i18n::tr("تلاش دوباره")).on_click(
                                        cx.listener(|s, _, _, cx| {
                                            s.queue.extend(std::mem::take(&mut s.failed));
                                            s.next_file();
                                            cx.notify()
                                        }),
                                    ))
                                },
                            )
                            .when(self.missing_source && !self.active(), |d| {
                                d.child(
                                    button("use-mic", crate::i18n::tr("ضبط با میکروفون")).on_click(
                                        cx.listener(|s, _, _, cx| {
                                            s.mode = Mode::Microphone;
                                            s.record(cx);
                                            cx.notify();
                                        }),
                                    ),
                                )
                                .child(
                                    button("choose-other", crate::i18n::tr("انتخاب منبع"))
                                        .on_click(cx.listener(|s, ev: &ClickEvent, _, cx| {
                                            s.sources(Some(ev.position()), cx)
                                        })),
                                )
                            })
                            .when(self.retry.is_some() && !self.active(), |d| {
                                d.child(button("retry", crate::i18n::tr("تلاش دوباره")).on_click(
                                    cx.listener(|s, _, _, cx| {
                                        if let Some(path) = s.retry.clone() {
                                            s.start_file(path, s.retry_owned);
                                            cx.notify()
                                        }
                                    }),
                                ))
                            }),
                    ),
            )
    }

    fn toolbar(&self, compact: bool, cx: &mut Context<Self>) -> Div {
        let rec = self.stop.is_some();
        let tint = if rec {
            palette().warning
        } else {
            palette().accent
        };

        let mut label = if rec {
            let elapsed = self.recording_since.map_or(0, |t| t.elapsed().as_secs());
            let left = self
                .capture
                .as_ref()
                .and_then(|c| (c.limit > 0).then(|| c.limit.saturating_sub(elapsed)));
            let timer = match left {
                Some(sec) if sec <= 60 => {
                    format!("{} ↓ {}", time(elapsed as f32), time(sec as f32))
                }
                _ => time(elapsed as f32),
            };
            let name = self.source_name();
            let mut short = name
                .chars()
                .take(if compact { 16 } else { 24 })
                .collect::<String>();
            if short.len() < name.len() {
                short.push('…');
            }
            if compact {
                format!("{}  ·  {}", i18n::tr("توقف ضبط"), timer)
            } else {
                format!("{}  ·  {}  ·  {}", i18n::tr("توقف ضبط"), timer, short)
            }
        } else if self.active_target().is_some() {
            if let Some(progress) = &self.progress {
                format!(
                    "{} · {}",
                    if i18n::english() {
                        "Transcribing"
                    } else {
                        "رونویسی"
                    },
                    progress.status()
                )
            } else {
                i18n::tr("در حال ذخیرهٔ صدا…").to_string()
            }
        } else {
            crate::i18n::tr("ضبط").to_owned()
        };
        if self.active_target().is_none()
            && !compact
            && matches!(self.mode, Mode::System | Mode::Both)
        {
            if let Some((id, name)) = &self.source
                && !id.is_empty()
            {
                label.push_str(" · ");
                label.extend(name.chars().take(12));
                if name.chars().count() > 12 {
                    label.push('…')
                }
            }
        }
        let can_share = self.current.is_some() && self.org.pane == Pane::Project;
        div()
            .flex()
            .flex_none()
            .items_center()
            .px(px(sheet_margin(compact)))
            .pt(px(8.))
            .pb(px(20.))
            .gap_3()
            .child(
                div()
                    .flex()
                    .flex_none()
                    .items_center()
                    .gap(px(6.))
                    .bg(rgb(palette().raised))
                    .border_1()
                    .border_color(rgb(palette().line))
                    .rounded_full()
                    .p_1()
                    .occlude()
                    .shadow_md()
                    .child(voice::language_switch(
                        bobnevis_core::SpeechLanguage::from_code(&self.language),
                        self.live.as_ref().map(|l| l.detected).unwrap_or_default(),
                        |choice| {
                            cx.listener(move |s, _, _, cx| {
                                let lang = if s.language == choice.code() {
                                    bobnevis_core::SpeechLanguage::Auto
                                } else {
                                    choice
                                };
                                if let Err(error) = s.db.remember("language", lang.code()) {
                                    s.state = error.to_string();
                                } else {
                                    s.set_recording_language(lang);
                                }
                                cx.notify();
                            })
                        },
                    ))
                    .child(div().w(px(1.)).h(px(18.)).bg(rgb(palette().line)))
                    .when(
                        cfg!(any(windows, target_os = "macos", target_os = "linux")),
                        |d| {
                            d.child(
                                div()
                                    .flex()
                                    .items_center()
                                    .rounded_full()
                                    .h(px(PILL_ACTION))
                                    .bg(rgb(tint))
                                    .shadow(vec![
                                        BoxShadow::new(
                                            px(0.),
                                            px(2.),
                                            rgb(tint).opacity(0.38).into(),
                                        )
                                        .blur_radius(px(10.)),
                                        BoxShadow::new(px(0.), px(0.), rgba(0xffffff40).into())
                                            .spread_radius(px(1.))
                                            .inset(),
                                    ])
                                    .text_color(rgb(0xffffff))
                                    .when(
                                        !cfg!(target_os = "linux")
                                            && self.active_target().is_none(),
                                        |d| {
                                            d.child(
                                                div()
                                                    .id("apps")
                                                    .flex()
                                                    .items_center()
                                                    .justify_center()
                                                    .w(px(28.))
                                                    .h(px(32.))
                                                    .rounded_full()
                                                    .cursor_pointer()
                                                    .hover(|v| v.bg(rgb(palette().active)))
                                                    .active(|v| v.bg(rgba(0x00000026)))
                                                    .child(
                                                        icon("down")
                                                            .size(px(15.))
                                                            .text_color(rgb(0xffffff)),
                                                    )
                                                    .on_click(cx.listener(
                                                        |s, ev: &ClickEvent, w, cx| {
                                                            s.sources(
                                                                Some(toolbar_anchor(ev, w)),
                                                                cx,
                                                            )
                                                        },
                                                    )),
                                            )
                                            .child(div().w(px(1.)).h(px(16.)).bg(rgba(0xffffff59)))
                                        },
                                    )
                                    .child(
                                        action(
                                            "record",
                                            &label,
                                            if rec {
                                                "stop"
                                            } else if self.progress.is_some() {
                                                "wave"
                                            } else {
                                                self.mode.icon()
                                            },
                                        )
                                        .rounded_full()
                                        .h(px(32.))
                                        .py_0()
                                        .gap(px(6.))
                                        .text_size(px(13.))
                                        .font_weight(FontWeight::SEMIBOLD)
                                        .hover(move |v| {
                                            v.bg(rgb(if rec { 0xa62626 } else { palette().active }))
                                        })
                                        .active(|v| v.bg(rgba(0x00000026)))
                                        .on_click(
                                            cx.listener(|s, _, _, cx| {
                                                if s.progress.is_some() {
                                                    s.go_to_work()
                                                } else {
                                                    s.record(cx);
                                                }
                                                cx.notify()
                                            }),
                                        ),
                                    ),
                            )
                        },
                    )
                    .map(|d| {
                        d.child(
                            action(
                                "import",
                                if self.active() {
                                    if i18n::english() {
                                        "Queue file"
                                    } else {
                                        "افزودن به صف"
                                    }
                                } else {
                                    crate::i18n::tr("افزودن فایل")
                                },
                                "clip",
                            )
                            .h(px(PILL_ACTION))
                            .py_0()
                            .gap(px(6.))
                            .text_size(px(13.))
                            .font_weight(FontWeight::SEMIBOLD)
                            .bg(rgb(palette().ink))
                            .text_color(rgb(palette().paper))
                            .rounded_full()
                            .hover(|v| v.bg(rgb(palette().inverted)))
                            .active(|v| v.opacity(0.82))
                            .on_click(cx.listener(|s, _, _, cx| s.choose(cx))),
                        )
                    }),
            )
            .child(div().flex_1().min_w_0())
            .when(self.org.pane == Pane::Project, |d| {
                d.child(
                    div()
                        .id("share-pill")
                        .occlude()
                        .h(px(PILL_ACTION + 6.))
                        .flex_none()
                        .flex()
                        .gap_2()
                        .items_center()
                        .py_2()
                        .px_3()
                        .rounded_full()
                        .bg(rgb(palette().raised))
                        .border_1()
                        .border_color(rgb(palette().line))
                        .shadow_md()
                        .text_size(px(13.))
                        .font_weight(FontWeight::MEDIUM)
                        .text_color(rgb(if can_share {
                            palette().accent
                        } else {
                            palette().muted
                        }))
                        .when(!compact, |d| d.child(crate::i18n::tr("خروجی")))
                        .child(icon("share").text_color(rgb(if can_share {
                            palette().accent
                        } else {
                            palette().muted
                        })))
                        .when(can_share, |d| {
                            d.cursor_pointer()
                                .hover(|v| v.bg(rgb(palette().hover)))
                                .active(|v| v.bg(rgb(palette().selected)))
                                .on_click(cx.listener(|s, ev: &ClickEvent, w, cx| {
                                    s.share_menu(toolbar_anchor(ev, w), cx)
                                }))
                        }),
                )
            })
    }
    // Keep the title editable throughout the reveal and never move the surrounding rows.
    pub fn title_feedback(&self, sheet: i64) -> Option<Div> {
        let (id, start) = self.background.title_flash?;
        if sheet != id {
            return None;
        }
        let t = (start.elapsed().as_secs_f32() / 0.8).min(1.);
        let travel = 1. - (1. - t).powi(3);
        let accent = rgb(palette().accent);
        let sparkle = icon("spark").size(px(14.)).text_color(accent);
        Some(
            div()
                .absolute()
                .left_0()
                .right_0()
                .bottom(px(-2.))
                .h(px(2.))
                .opacity((t * std::f32::consts::PI).sin().max(0.))
                .child(
                    div()
                        .absolute()
                        .rounded_full()
                        .h_full()
                        .bg(accent.opacity(0.65))
                        .w(relative(travel))
                        .when(i18n::english(), |d| d.left_0())
                        .when(!i18n::english(), |d| d.right_0()),
                )
                .child(
                    div()
                        .absolute()
                        .top(px(-6.))
                        .when(i18n::english(), |d| d.left(relative(travel * 0.92)))
                        .when(!i18n::english(), |d| d.right(relative(travel * 0.92)))
                        .child(sparkle),
                ),
        )
    }
    pub fn sheet_title(&self, cx: &mut Context<Self>) -> AnyElement {
        #[cfg(not(target_os = "macos"))]
        let _ = cx;
        #[cfg(target_os = "macos")]
        if let Some(editor) = &self.editor {
            return div()
                .w_full()
                .h(px(48.))
                .flex_none()
                .on_mouse_down_out(cx.listener(|s, _, w, cx| {
                    if let Some(editor) = &s.editor
                        && editor.title.view.focus_handle(cx).is_focused(w)
                    {
                        w.focus(&s.org.focus, cx);
                    }
                }))
                .child(editor.title.view.clone())
                .child(div().absolute().inset_0().on_mouse_down(
                    MouseButton::Right,
                    cx.listener(|s, ev: &MouseDownEvent, w, cx| {
                        if let Some(e) = &s.current {
                            s.sheet_menu(e.sheet, ev.position, cx);
                            w.prevent_default();
                            cx.stop_propagation()
                        }
                    }),
                ))
                .into_any_element();
        }
        div()
            .id("edit-title")
            .on_mouse_down(
                MouseButton::Right,
                cx.listener(|s, ev: &MouseDownEvent, _, cx| {
                    if let Some(e) = &s.current {
                        s.sheet_menu(e.sheet, ev.position, cx)
                    }
                }),
            )
            .cursor_pointer()
            .on_click(cx.listener(|s, _, w, cx| s.edit(Edit::Title, w, cx)))
            .when(!i18n::english(), |d| d.text_right())
            .text_2xl()
            .font_weight(FontWeight::BOLD)
            .child(
                self.current
                    .as_ref()
                    .map(|e| e.title.clone())
                    .unwrap_or_else(|| {
                        if self.draft_title.is_empty() {
                            crate::i18n::tr("برگه جدید").to_owned()
                        } else {
                            self.draft_title.clone()
                        }
                    }),
            )
            .into_any_element()
    }
    fn content(
        &self,
        width: Pixels,
        gutter: f32,
        window: &Window,
        cx: &mut Context<Self>,
    ) -> AnyElement {
        let visible = self.viewing_work();
        let waiting = self
            .queue
            .iter()
            .enumerate()
            .filter(|(_, job)| self.on_target(&job.target))
            .collect::<Vec<_>>();
        let preview = visible.then(|| {
            if let Some(live) = &self.live {
                live.render(width, self.typeface, window, cx)
            } else if let Some(progress) = &self.progress {
                progress.render(width, self.typeface, window)
            } else {
                let message = if self.stop.is_some() {
                    i18n::tr("در حال شروع ضبط…")
                } else {
                    i18n::tr("در حال ذخیرهٔ صدا…")
                };
                live::preview_header(message.into(), String::new(), 0., palette().muted)
            }
        });
        let paper = self.paper(gutter, preview, !waiting.is_empty(), cx);
        if self.org.pane == Pane::Project && !waiting.is_empty() {
            return div()
                .flex()
                .flex_col()
                .size_full()
                .child(div().flex_1().min_h_0().child(paper))
                .child(
                    div()
                        .id("waiting-files")
                        .max_h(px(94.))
                        .overflow_y_scroll()
                        .px_7()
                        .py_2()
                        .text_sm()
                        .text_color(rgb(palette().muted))
                        .children(waiting.into_iter().map(|(n, job)| {
                            div().text_right().truncate().child(format!(
                                "{} · {}  ·  {}",
                                i18n::tr("در صف"),
                                digits(n + 1),
                                job.path.file_name().unwrap_or_default().to_string_lossy()
                            ))
                        })),
                )
                .into_any_element();
        }
        paper
    }
    fn paper_height(&self, available: f32) -> f32 {
        let queued = self.queue.iter().any(|job| self.on_target(&job.target));
        let extra = if queued { 94. } else { 0. } + if self.player.is_some() { 64. } else { 0. };
        if self.current.is_none() {
            let draft = if self.viewing_work() {
                316.
            } else {
                EMPTY_HEIGHT
            };
            return (draft + extra).min(available);
        }
        #[cfg(target_os = "macos")]
        if let Some(editor) = &self.editor {
            let measured = editor.body.paper_height();
            if measured > 0. {
                return (measured.max(self.paper_top() + 180.) + extra + 2.).min(available);
            }
        }
        available
    }
    fn paper_position(&self) -> (f32, bool) {
        if self.org.pane != Pane::Project || self.current.is_none() {
            return (0., true);
        }
        #[cfg(target_os = "macos")]
        if let Some(editor) = &self.editor {
            return editor.body.paper_offset();
        }
        let y = -self.paper_scroll.offset().y;
        (
            f32::from(y),
            y + px(0.5) >= self.paper_scroll.max_offset().y,
        )
    }
    fn jump_to_end(&self) {
        #[cfg(target_os = "macos")]
        if let Some(editor) = &self.editor {
            editor.body.jump_to_end();
            return;
        }
        self.paper_scroll.scroll_to_bottom();
    }
    fn jump_button(&self, compact: bool, cx: &mut Context<Self>) -> Stateful<Div> {
        let p = palette();
        div()
            .id("jump-to-end")
            .flex()
            .flex_none()
            .items_center()
            .justify_center()
            .cursor_pointer()
            .h(px(38.))
            .min_w(px(38.))
            .gap_1()
            .hover(|d| d.bg(rgb(p.hover)))
            .when(!compact, |d| {
                d.px_3().child(i18n::tr("رفتن به انتهای برگه"))
            })
            .child(icon("jump").text_color(rgb(p.accent)))
            .occlude()
            .rounded_full()
            .shadow_md()
            .border_1()
            .border_color(rgb(p.line))
            .bg(rgb(p.raised))
            .text_color(rgb(p.ink))
            .text_size(px(13.))
            .when(!i18n::english(), |d| d.flex_row_reverse())
            .on_click(cx.listener(|s, _, _, cx| {
                s.jump_to_end();
                cx.notify();
            }))
    }
    fn paper_top(&self) -> f32 {
        if self.org.pane != Pane::Project || self.current.is_none() {
            return 0.;
        }
        if cfg!(target_os = "macos") { 50. } else { 20. }
    }
    #[cfg(target_os = "macos")]
    fn native_paper(
        &self,
        editor: &editor::Editor,
        margin: f32,
        preview: Option<Div>,
        cx: &mut Context<Self>,
    ) -> AnyElement {
        let top = self.paper_top();
        let travel = editor.body.paper_offset().0;
        let preview_height = if preview.is_some() {
            live::PREVIEW_HEIGHT
        } else {
            0.
        };
        let bottom = PAPER_BOTTOM;
        let owner = cx.weak_entity();
        let heading = div()
            .absolute()
            .left(px(29.))
            .right(px(29. + margin))
            .top(px(top + 21. - travel))
            .bg(rgb(palette().paper))
            .occlude()
            .child(self.title_row(cx))
            // Fade the native title and its actions together. A sheet with
            // only a few points of overflow can stop anywhere in this band,
            // so the fade must finish even after the wheel stops moving.
            .when(travel < top + 69., |d| {
                let hide = travel >= 24.;
                let mask = div()
                    .absolute()
                    .left_0()
                    .right_0()
                    .top_0()
                    .h(px(48.))
                    .when(hide, |d| d.occlude());
                let paper = rgb(palette().paper);
                if travel >= 30. || editor::reduce_motion() {
                    return d.when(hide, |d| d.child(mask.bg(paper)));
                }
                d.child(mask.with_spring(
                    ("sheet-heading-fade", self.generation as usize),
                    SpringAnimation::new(SpringConfig::new(3600., 120., 1.)).to(if hide {
                        1_f32
                    } else {
                        0.
                    }),
                    move |mask, opacity| mask.bg(paper.opacity(opacity)),
                ))
            })
            .child(
                canvas(
                    move |bounds, _, cx| {
                        if let Some(app) = owner.upgrade()
                            && let Some(editor) = &app.read(cx).editor
                        {
                            editor.body.paper_inset(
                                &editor.title,
                                top + 33. + f32::from(bounds.size.height).ceil(),
                                bottom,
                                margin + 9.,
                                top,
                                preview_height,
                            )
                        }
                    },
                    |_, _, _, _| {},
                )
                .absolute()
                .inset_0(),
            );
        // Clip the blank leading area of the native surface without resizing
        // the document or invalidating the layout of any transcript rows.
        let clip = (top + 1. - travel).max(0.);
        div()
            .relative()
            .flex_1()
            .min_h_0()
            // AppKit owns the scroller in the workspace gutter. The text
            // column and heading stay centered on the paper.
            .mr(px(-margin))
            .overflow_hidden()
            .child(
                div()
                    .absolute()
                    .left(px(9.))
                    .right_0()
                    .top(px(clip))
                    .bottom(px(1.))
                    .overflow_hidden()
                    .child(
                        div()
                            .absolute()
                            .top(px(-clip))
                            .bottom_0()
                            .left_0()
                            .right_0()
                            .child(editor.body.view.clone()),
                    ),
            )
            .when_some(preview, |d, preview| {
                let bottom = editor.body.preview_bottom();
                d.when(bottom > -live::PREVIEW_HEIGHT, |d| {
                    d.child(
                        preview
                            .absolute()
                            .left(px(29.))
                            .right(px(29. + margin))
                            .w_auto()
                            .bottom(px(bottom + 1.))
                            .bg(rgb(palette().paper))
                            .occlude(),
                    )
                })
            })
            .child(heading)
            .when(top > 0., |d| {
                d.child(title_drag().absolute().top_0().occlude())
            })
            .on_scroll(cx.listener(|s, event: &ScrollEvent, _, _| {
                if let Some(editor) = &s.editor {
                    editor
                        .body
                        .paper_wheel(event.delta.pixel_delta(px(32.)).y.into())
                }
            }))
            .into_any_element()
    }
    fn paper(
        &self,
        _gutter: f32,
        mut preview: Option<Div>,
        queued: bool,
        cx: &mut Context<Self>,
    ) -> AnyElement {
        let (Some(t), Some(e)) = (&self.transcript, &self.current) else {
            let empty = preview.is_none() && !queued && self.doc.body.is_empty();
            let body = div()
                .min_h_0()
                .when(empty, |d| d.h(px(56.)))
                .when(!empty, |d| d.flex_1());
            #[cfg(target_os = "macos")]
            let body = body.when_some(self.editor.as_ref(), |d, editor| {
                d.child(editor.body.view.clone())
            });
            return div()
                .flex()
                .flex_col()
                .size_full()
                .px_7()
                .py_5()
                .gap_2()
                .child(self.title_row(cx))
                .when(empty, |d| {
                    let headline = if self.history.is_empty() {
                        if i18n::english() {
                            "Welcome to Bobnevis"
                        } else {
                            "به باب‌نویس خوش آمدید"
                        }
                    } else {
                        i18n::tr("فایل صوتی را اینجا رها کنید")
                    };
                    d.child(div().flex_1()).child(
                        div()
                            .flex()
                            .flex_col()
                            .items_center()
                            .gap_2()
                            .child(idle_pip(cx))
                            .child(
                                div()
                                    .text_lg()
                                    .font_weight(FontWeight::BOLD)
                                    .child(headline),
                            ),
                    )
                })
                .child(body)
                .when(empty, |d| {
                    d.child(
                        div().flex().justify_center().child(
                            button("choose-files", i18n::tr("انتخاب فایل…"))
                                .rounded_full()
                                .bg(rgb(palette().raised))
                                .on_click(cx.listener(|s, _, _, cx| s.choose(cx))),
                        ),
                    )
                    .child(div().flex_1())
                })
                .children(preview)
                .into_any_element();
        };
        let playing = self.player.as_ref().is_some_and(|p| !p.paused);
        let pos = self.player.as_ref().map(|p| p.pos).unwrap_or_default();
        let active = self.player.as_ref().and_then(|_| self.playing_word(pos));
        let pages = t.words.len().div_ceil(PAGE);
        #[cfg(target_os = "macos")]
        let native = self.editor.as_ref().map(|editor| {
            editor.body.active(e.id, playing);
            editor.body.highlight(
                active.and_then(|i| self.doc.playback_span(i)),
                self.player.is_some(),
            );
            self.native_paper(editor, _gutter, preview.take(), cx)
        });
        #[cfg(not(target_os = "macos"))]
        let native: Option<AnyElement> = None;
        let audio = !e.path.as_os_str().is_empty();
        if let Some(page) = native {
            return div()
                .flex()
                .flex_col()
                .size_full()
                .child(page)
                .when(audio && self.player.is_some(), |d| {
                    d.child(
                        div()
                            .flex_none()
                            .px_7()
                            .py_2()
                            .child(self.transport(e, pos, playing, cx)),
                    )
                })
                .into_any_element();
        }
        let area =
            {
                let first = self.page.min(pages.saturating_sub(1)) * PAGE;
                // GPUI shapes paragraphs before line wrapping. For RTL this can place
                // the end of a lecture first. Wrap complete timed tokens in logical order.
                let words =
                    div()
                        .flex()
                        .flex_wrap()
                        .gap_x(px(5.))
                        .when(t.language == "fa", |v| v.flex_row_reverse())
                        .children(t.words.iter().enumerate().skip(first).take(PAGE).map(
                            |(i, w)| {
                                let start = w.start;
                                let label = self.tools.slots.get(i).copied().filter(|slot| {
                                    self.tools.show
                                        && (i == first || self.tools.slots.get(i - 1) != Some(slot))
                                });
                                div()
                                    .flex()
                                    .when(t.language == "fa", |d| d.flex_row_reverse())
                                    .gap_1()
                                    .items_center()
                                    .when_some(label, |d, slot| {
                                        d.child(self.speaker_button(slot, i + 10000, cx))
                                    })
                                    .child(
                                        div()
                                            .id(("word", i))
                                            .flex_none()
                                            .cursor_pointer()
                                            .when(active == Some(i), |d| {
                                                d.bg(rgb(palette().selected))
                                                    .text_color(rgb(palette().accent))
                                            })
                                            .hover(|d| d.text_color(rgb(palette().accent)))
                                            .child(w.text.clone())
                                            .on_click(cx.listener(move |s, _, _, cx| {
                                                if !s.current.as_ref().is_some_and(|e| e.archived) {
                                                    if let Err(e) = s.play(Some(start), cx) {
                                                        s.state = e.to_string()
                                                    }
                                                    cx.notify()
                                                }
                                            })),
                                    )
                            },
                        ));
                div()
                    .id(("paragraph", first))
                    .on_mouse_down(
                        MouseButton::Right,
                        cx.listener(|s, ev: &MouseDownEvent, _, cx| {
                            if let Some(e) = &s.current {
                                s.section_menu(e.id, ev.position, cx)
                            }
                        }),
                    )
                    .flex_none()
                    .font_family(settings::PLEX)
                    .font_weight(self.typeface.weight())
                    .text_size(px(self.typeface.size))
                    .line_height(px(self.typeface.leading()))
                    .when(t.language == "fa", |v| v.text_right())
                    .when(!self.doc.body.is_empty() && t.words.is_empty(), |d| {
                        d.child(self.doc.body.clone())
                    })
                    .when(
                        audio && self.doc.body.is_empty() && t.words.is_empty(),
                        |d| {
                            d.child(
                                div()
                                    .text_sm()
                                    .text_color(rgb(palette().muted))
                                    .child(i18n::tr("گفتاری شنیده نشد.")),
                            )
                        },
                    )
                    .child(words)
                    .into_any_element()
            };
        div()
            .id(("paper", e.id as usize))
            .overflow_y_scroll()
            .track_scroll(&self.paper_scroll)
            .flex()
            .flex_col()
            .size_full()
            .px_7()
            .pt(px(self.paper_top() + 20.))
            .pb(px(PAPER_BOTTOM))
            .gap_3()
            .child(self.title_row(cx))
            .child(self.sections(e, true, cx))
            .when(audio, |d| {
                d.child(self.transport(e, pos, playing, cx).flex_none())
            })
            .child(area)
            .child(self.sections(e, false, cx))
            .when(pages > 1, |d| {
                d.child(
                    div()
                        .flex()
                        .gap_2()
                        .items_center()
                        .child(button("prev", "→").on_click(cx.listener(|s, _, _, cx| {
                            s.page = s.page.saturating_sub(1);
                            cx.notify()
                        })))
                        .child(digits(format!("{} / {}", self.page + 1, pages)))
                        .child(
                            button("next", "←").on_click(cx.listener(move |s, _, _, cx| {
                                s.page = (s.page + 1).min(pages - 1);
                                cx.notify()
                            })),
                        ),
                )
            })
            .children(preview)
            .into_any_element()
    }
}
impl Render for Desktop {
    fn render(&mut self, window: &mut Window, cx: &mut Context<Self>) -> impl IntoElement {
        self.appearance.apply(window.appearance());
        if let Some((_, start)) = self.background.title_flash {
            if cx.reduce_motion() || start.elapsed() >= Duration::from_millis(800) {
                self.background.title_flash = None;
            } else {
                window.request_animation_frame();
            }
        }
        if std::mem::take(&mut self.focus_picker) {
            self.tools.picker_at = Some(window.mouse_position());
            window.focus(&self.org.focus, cx)
        }
        #[cfg(target_os = "macos")]
        if self.tools.edit != Edit::Closed && self.tools.field.is_none() {
            if let Ok(field) = editor::field(self, window, cx) {
                window.focus(&field.focus_handle(cx), cx);
                self.tools.field = Some(field);
            }
        }
        #[cfg(target_os = "macos")]
        if self.editor.is_none() && self.org.pane == Pane::Project {
            match editor::Editor::new(self, window, cx) {
                Ok(editor) => {
                    if let Some(y) = self.scroll_y.take() {
                        editor.body.restore_position(y)
                    }
                    self.editor = Some(editor)
                }
                Err(err) => self.state = err.to_string(),
            }
        }
        #[cfg(target_os = "macos")]
        if let Some(editor) = &mut self.editor {
            editor.search_backdrop(self.org.palette_open);
            editor.refresh_theme(cx)
        }
        #[cfg(target_os = "macos")]
        if !self.org.palette_open
            && self.focus_editor
            && self.org.pane == Pane::Project
            && let Some(editor) = &self.editor
        {
            self.focus_editor = false;
            window.focus(&editor.body.view.focus_handle(cx), cx);
        }
        if self.viewing_work()
            && self
                .progress
                .as_ref()
                .is_some_and(timeline::Progress::animating)
            && !self.progress_animating
        {
            self.progress_animating = true;
            cx.spawn(async move |this, cx| {
                loop {
                    cx.background_executor()
                        .timer(Duration::from_millis(50))
                        .await;
                    if !this
                        .update(cx, |s, cx| {
                            if !s.viewing_work()
                                || !s
                                    .progress
                                    .as_ref()
                                    .is_some_and(timeline::Progress::animating)
                            {
                                s.progress_animating = false;
                                cx.notify();
                                return false;
                            }
                            cx.notify();
                            true
                        })
                        .unwrap_or(false)
                    {
                        break;
                    }
                }
            })
            .detach();
        }
        let current = self.current.as_ref().map(|e| e.sheet);
        let recording = self
            .capture
            .as_ref()
            .filter(|_| self.stop.is_some())
            .and_then(|c| c.target.sheet);
        let working = self.active_target().and_then(|t| t.sheet);
        let status = |active: bool, waiting: Option<usize>| {
            let mut line = String::new();
            if active && let Some(p) = &self.progress {
                line = format!(
                    "{} · {}",
                    if i18n::english() {
                        "Transcribing"
                    } else {
                        "رونویسی"
                    },
                    p.status()
                );
            }
            if let Some(index) = waiting {
                if !line.is_empty() {
                    line.push_str("   ·   ")
                }
                line.push_str(&format!("{} {}", i18n::tr("در صف"), digits(index + 1)));
            }
            div().when(!line.is_empty(), |d| {
                d.text_color(rgb(palette().accent))
                    .text_size(px(11.5))
                    .line_height(px(17.))
                    .child(line)
            })
        };
        let mut queue_positions = std::collections::HashMap::new();
        for (index, job) in self.queue.iter().enumerate() {
            if let Some(id) = job.target.sheet {
                queue_positions.entry(id).or_insert(index);
            }
        }
        let mut recent = self
            .history
            .iter()
            .filter(|e| {
                self.org.visible(e) || Some(e.id) == working || queue_positions.contains_key(&e.id)
            })
            .collect::<Vec<_>>();
        recent.sort_by_key(|e| std::cmp::Reverse((e.modified, e.id)));
        let mut previous = "";
        let mut items = Vec::new();
        let mut drafts = std::collections::HashSet::new();
        for c in self
            .active_target()
            .into_iter()
            .chain(self.queue.iter().map(|j| &j.target))
        {
            let id = c.generation;
            if c.sheet.is_some() || !drafts.insert(id) {
                continue;
            }
            let active = self.active_target().is_some_and(|t| t.owns(None, id));
            let selected = self.org.pane == Pane::Project && self.on_target(c);
            let waiting = self.queue.iter().position(|j| j.target.owns(None, id));
            let name = if c.title.trim().is_empty() {
                i18n::tr("برگه جدید").to_owned()
            } else {
                c.title.clone()
            };
            let file = self
                .file
                .iter()
                .chain(&self.queue)
                .find(|j| j.target.owns(None, id))
                .and_then(|j| j.path.file_name())
                .map(|n| n.to_string_lossy().to_string());
            items.push(
                div()
                    .id(("working-draft", id as usize))
                    .rounded_md()
                    .mb_1()
                    .px(px(10.))
                    .py_2()
                    .cursor_pointer()
                    .when(selected, |d| d.bg(rgb(palette().selected)))
                    .when(!selected, |d| d.hover(|h| h.bg(rgb(palette().hover))))
                    .child(sheet_label(name, active && self.stop.is_some()))
                    .child(status(active, waiting))
                    .when_some(file, |d, label| {
                        d.child(
                            div()
                                .truncate()
                                .text_xs()
                                .text_color(rgb(palette().muted))
                                .child(label),
                        )
                    })
                    .on_click(cx.listener(move |s, _, _, cx| {
                        s.open_draft(id);
                        cx.notify();
                    }))
                    .into_any_element(),
            );
        }
        for entry in recent {
            let period = match entry.age {
                ..=0 => crate::i18n::tr("امروز"),
                1 => crate::i18n::tr("دیروز"),
                2..=7 => crate::i18n::tr("هفت روز گذشته"),
                8..=30 => crate::i18n::tr("ماه گذشته"),
                _ => crate::i18n::tr("قدیمی‌تر"),
            };
            if previous != period {
                previous = period;
                items.push(
                    div()
                        .text_xs()
                        .text_color(rgb(palette().muted))
                        .px_2()
                        .pt_2()
                        .pb_1()
                        .text_size(px(11.5))
                        .line_height(px(17.))
                        .child(period)
                        .into_any_element(),
                );
            }
            let e = entry.clone();
            let preview = entry.excerpt.clone();
            let selected = self.org.pane == Pane::Project && current == Some(entry.id);
            let menu_sheet = entry.sheet;
            items.push(
                div()
                    .id(("item", entry.id as usize))
                    .rounded_md()
                    .mb_1()
                    .px(px(10.))
                    .py(px(6.))
                    .cursor_pointer()
                    .when(selected, |d| {
                        d.bg(rgb(palette().selected))
                            .text_color(rgb(palette().accent))
                    })
                    .when(!selected, |d| d.hover(|h| h.bg(rgb(palette().hover))))
                    .active(|s| s.bg(rgb(palette().selected)))
                    .on_mouse_down(
                        MouseButton::Right,
                        cx.listener(move |s, ev: &MouseDownEvent, _, cx| {
                            s.sheet_menu(menu_sheet, ev.position, cx);
                            cx.stop_propagation();
                        }),
                    )
                    .child(
                        sheet_label(entry.title.clone(), Some(entry.id) == recording)
                            .relative()
                            .when(
                                self.background.requested_titles.contains_key(&entry.id),
                                |d| {
                                    d.child(
                                        icon("spark")
                                            .size(px(14.))
                                            .text_color(rgb(palette().accent)),
                                    )
                                },
                            )
                            .children(self.title_feedback(entry.id)),
                    )
                    .child(status(
                        working == Some(entry.id),
                        queue_positions.get(&entry.id).copied(),
                    ))
                    .when(!preview.is_empty(), |d| {
                        d.child(
                            div()
                                .text_size(px(12.))
                                .line_height(px(18.))
                                .mt(px(1.))
                                .text_color(rgb(palette().muted))
                                .truncate()
                                .child(preview),
                        )
                    })
                    .on_click(cx.listener(move |s, _, _, cx| {
                        s.switch_sheet(e.clone());
                        cx.notify()
                    }))
                    .into_any_element(),
            );
        }
        let top = self.paper_top();
        let moving = self.current.is_some() && self.org.pane == Pane::Project;
        let project = self.org.pane == Pane::Project;

        let compact = window.viewport_size().width < px(940.);
        let sidebar_space = if self.org.hidden { 0. } else { SIDEBAR_WIDTH };
        let margin = sheet_margin(compact)
            .max((f32::from(window.viewport_size().width) - sidebar_space - MAX_PAPER_WIDTH) / 2.);
        let gutter = if cfg!(target_os = "macos") && moving {
            margin
        } else {
            0.
        };
        let paper_width = window.viewport_size().width - px(sidebar_space + margin * 2. + 58.);
        let available = (f32::from(window.viewport_size().height) - TOOLBAR_HEIGHT).max(1.);
        // Resolve the initial target before starting a spring. The native
        // text view otherwise reports zero until the *next* frame.
        #[cfg(target_os = "macos")]
        if moving
            && let Some(editor) = &self.editor
            && editor.body.paper_height() == 0.
        {
            let heading = self
                .title_row(cx)
                .font_family("Vazirmatn")
                .into_any_element()
                .layout_as_root(
                    size(
                        AvailableSpace::Definite(paper_width),
                        AvailableSpace::MinContent,
                    ),
                    window,
                    cx,
                );
            let preview = if self.viewing_work() {
                live::PREVIEW_HEIGHT
            } else {
                0.
            };
            editor.body.paper_inset(
                &editor.title,
                top + 33. + f32::from(heading.height).ceil(),
                PAPER_BOTTOM,
                gutter + 9.,
                top,
                preview,
            );
            editor
                .body
                .size_for_first_layout(f32::from(paper_width) + 40. + gutter + 9., available - 1.);
        }
        let (travel, at_end) = self.paper_position();
        let inset = if moving { top - travel } else { 0. };
        #[cfg(target_os = "macos")]
        let native_header = editor::sidebar(
            self,
            SIDEBAR_WIDTH,
            if top > 0. && !self.org.palette_open {
                (travel / 50.).clamp(0., 1.)
            } else {
                0.
            },
        );
        #[cfg(not(target_os = "macos"))]
        let native_header = false;
        let controls = div().flex().items_center().child(
            div()
                .id("sidebar")
                .flex()
                .items_center()
                .justify_center()
                .size(px(30.))
                .rounded_md()
                .cursor_pointer()
                .hover(|v| v.bg(rgb(palette().hover)))
                .child(icon("sidebar").size(px(16.)))
                .on_click(cx.listener(|s, _, _, cx| {
                    s.org.hidden = !s.org.hidden;
                    if s.org.hidden {
                        s.clear_search();
                    }
                    cx.notify()
                })),
        );
        let controls = controls.child(
            div()
                .id("search")
                .flex()
                .items_center()
                .justify_center()
                .size(px(30.))
                .rounded_md()
                .cursor_pointer()
                .hover(|v| v.bg(rgb(palette().hover)))
                .child(icon("search").size(px(16.)))
                .on_click(cx.listener(|s, _, w, cx| s.toggle_search(w, cx))),
        );
        let paper_surface = || {
            div()
                .absolute()
                .top(px(inset.max(-20.)))
                .bottom_0()
                .rounded(px(20.))
                .bg(rgb(palette().paper))
                .border_1()
                .border_color(rgb(palette().line))
        };
        let height = if project {
            self.paper_height(available)
        } else {
            0.
        };
        self.commands(cx)
            .relative()
            .size_full()
            .flex()
            .when(!i18n::english(), |d| d.flex_row_reverse())
            .font_family("Vazirmatn")
            .bg(rgb(palette().bg))
            .text_color(rgb(palette().ink))
            .track_focus(&self.org.focus)
            .on_key_down(cx.listener(Self::key))
            .on_drag_move::<ExternalPaths>(cx.listener(
                |s, e: &DragMoveEvent<ExternalPaths>, _, _| {
                    let paths = e
                        .dragged_item()
                        .downcast_ref::<ExternalPaths>()
                        .unwrap()
                        .paths();
                    if s.dropped.as_deref() != Some(paths) {
                        s.dropped = Some(paths.to_vec());
                    }
                },
            ))
            // Native text views block the parent's hover hitbox. Listen during
            // capture so a drop also works before the overlay has painted.
            .child({
                let owner = cx.weak_entity();
                canvas(
                    |_, _, _| (),
                    move |_, _, w, _| {
                        w.on_mouse_event(move |event: &MouseUpEvent, phase, w, cx| {
                            if phase == DispatchPhase::Capture
                                && event.button == MouseButton::Left
                                && cx.has_active_drag()
                            {
                                let _ = owner.update(cx, |s, cx| {
                                    if let Some(paths) = s.dropped.take() {
                                        cx.stop_active_drag(w);
                                        cx.stop_propagation();
                                        s.drop_files(&paths);
                                        cx.notify();
                                    }
                                });
                            }
                        })
                    },
                )
                .absolute()
                .size_0()
            })
            .when(!self.org.hidden, |d| {
                d.child(
                    div()
                        .w(px(SIDEBAR_WIDTH))
                        .bg(rgb(palette().sidebar))
                        .border_color(rgb(palette().line))
                        .when(i18n::english(), |d| d.border_r_1())
                        .when(!i18n::english(), |d| d.border_l_1().text_right())
                        .flex_none()
                        .h_full()
                        .flex()
                        .flex_col()
                        .px(px(10.))
                        .pb(px(10.))
                        .child(div().flex_none().h(px(52.)))
                        .child(self.nav(cx))
                        .child(
                            div()
                                .flex_none()
                                .h(px(1.))
                                .mx_2()
                                .my_2()
                                .bg(rgb(palette().line)),
                        )
                        .when_some(self.org.group.as_ref(), |d, (person, name)| {
                            d.child(
                                div()
                                    .id("clear-group")
                                    .cursor_pointer()
                                    .flex()
                                    .flex_none()
                                    .when(!i18n::english(), |v| v.flex_row_reverse())
                                    .items_center()
                                    .gap_2()
                                    .h(px(28.))
                                    .px_2()
                                    .rounded_md()
                                    .text_size(px(12.))
                                    .text_color(rgb(palette().accent))
                                    .bg(rgb(palette().selected))
                                    .hover(|v| v.opacity(0.85))
                                    .child(
                                        icon(if *person { "people" } else { "tag" }).size(px(14.)),
                                    )
                                    .child(div().flex_1().min_w_0().truncate().child(name.clone()))
                                    .child("×")
                                    .on_click(cx.listener(|s, _, _, cx| {
                                        if s.org.pane == Pane::Project {
                                            s.org.group = None;
                                        } else {
                                            s.panel(Pane::Project);
                                        }
                                        cx.notify()
                                    })),
                            )
                        })
                        .child(
                            div()
                                .id("recent")
                                .overflow_y_scroll()
                                .flex_1()
                                .min_h_0()
                                .children(items),
                        )
                        .child(
                            div()
                                .flex_none()
                                .h(px(1.))
                                .mx_2()
                                .my_2()
                                .bg(rgb(palette().line)),
                        )
                        .child(
                            sidebar_row(
                                "dictate",
                                if self.mic.is_some() {
                                    i18n::tr("پایان دیکته")
                                } else {
                                    i18n::tr("دیکته")
                                },
                                "mic",
                                self.mic.is_some(),
                            )
                            .when(self.hotkeys.is_some(), |d| {
                                d.child(shortcut_hint(binding::label(self.binding)))
                            })
                            .on_click(cx.listener(|s, _, _, cx| s.dictate(false, cx))),
                        )
                        .child(
                            sidebar_row("settings", i18n::tr("تنظیمات"), "settings", false)
                                .mt(px(2.))
                                .child(shortcut_hint(
                                    if cfg!(target_os = "macos") {
                                        "⌘ ,"
                                    } else {
                                        "Ctrl + ,"
                                    }
                                    .into(),
                                ))
                                .on_click(cx.listener(|s, _, w, cx| s.settings(w, cx))),
                        ),
                )
            })
            .child(
                div()
                    .flex_1()
                    .min_w_0()
                    .flex()
                    .flex_col()
                    .h_full()
                    .when(cfg!(target_os = "macos") && top == 0., |d| {
                        d.child(title_drag())
                    })
                    .child(
                        div().flex_1().min_h_0().flex().flex_col().child(
                            div()
                                .flex_1()
                                .min_h_0()
                                .ml(px(margin))
                                .mr(px(margin - gutter))
                                .when(
                                    !native_header && (self.org.hidden || i18n::english()),
                                    |d| d.mt(px(48.)),
                                )
                                .when(
                                    !cfg!(target_os = "macos")
                                        && !moving
                                        && !self.org.hidden
                                        && !i18n::english(),
                                    |d| d.mt_5(),
                                )
                                .when(project && !moving && native_header, |d| d.mt_5())
                                .flex()
                                .flex_col()
                                .when(!project, |d| d.child(self.organization(cx)))
                                .when(project, |d| {
                                    d.child(
                                        div()
                                            .flex_1()
                                            .min_h_0()
                                            .relative()
                                            .overflow_hidden()
                                            .child(
                                                paper_surface()
                                                    .left_0()
                                                    .right(px(gutter))
                                                    .shadow_sm(),
                                            )
                                            .child(
                                                div()
                                                    .absolute()
                                                    .top_0()
                                                    .left_0()
                                                    .right(px(gutter))
                                                    .bottom_0()
                                                    .child(self.content(
                                                        paper_width,
                                                        gutter,
                                                        window,
                                                        cx,
                                                    )),
                                            )
                                            .when(cfg!(target_os = "macos"), |d| {
                                                d.child(
                                                    div()
                                                        .absolute()
                                                        .left_0()
                                                        .w(px(20.))
                                                        .top_0()
                                                        .bottom_0()
                                                        .bg(rgb(palette().bg))
                                                        .overflow_hidden()
                                                        .child(paper_surface().left_0().w(px(42.))),
                                                )
                                            })
                                            // Finish the paper edge over the native scroll surface.
                                            .when(gutter > 0., |d| {
                                                d.child(
                                                    div()
                                                        .absolute()
                                                        .right(px(gutter))
                                                        .w(px(20.))
                                                        .top_0()
                                                        .bottom_0()
                                                        .overflow_hidden()
                                                        .bg(rgb(palette().bg))
                                                        .child(
                                                            paper_surface().right_0().w(px(42.)),
                                                        ),
                                                )
                                            })
                                            .when(!cfg!(target_os = "macos") && travel > 0., |d| {
                                                d.child(
                                                    div()
                                                        .absolute()
                                                        .left_0()
                                                        .right_0()
                                                        .top_0()
                                                        .h(px(20.))
                                                        .bg(rgb(palette().bg))
                                                        .opacity((travel / 20.).min(1.) * 0.85),
                                                )
                                            })
                                            .with_spring(
                                                ("paper-height", self.generation as usize),
                                                SpringAnimation::new(SpringConfig::new(
                                                    360., 38., 1.,
                                                ))
                                                .to(height)
                                                .with_epsilon(0.5),
                                                |paper, h| paper.max_h(px(h.max(1.))),
                                            ),
                                    )
                                }),
                        ),
                    )
                    .child(self.toolbar(compact, cx))
                    .relative()
                    .when(
                        project
                            && self.viewing_work()
                            && !at_end
                            && (self.state.is_empty() || self.progress.is_some()),
                        |d| {
                            d.child(
                                self.jump_button(compact, cx)
                                    .absolute()
                                    .left(px(sheet_margin(compact)))
                                    .bottom(px(76.)),
                            )
                        },
                    )
                    .when(!self.state.is_empty() && self.progress.is_none(), |d| {
                        d.child(self.notice(cx))
                    }),
            )
            .when(!native_header, |d| {
                d.child(
                    controls
                        .absolute()
                        .top(px(11.))
                        .occlude()
                        .when(i18n::english(), |d| {
                            d.left(px(if cfg!(target_os = "macos") { 92. } else { 10. }))
                        })
                        .when(!i18n::english(), |d| {
                            d.right(px(if cfg!(target_os = "macos") { 10. } else { 144. }))
                        }),
                )
            })
            .when(self.tools.edit != Edit::Closed, |d| {
                let viewport = window.viewport_size();
                let width = px(match self.tools.edit {
                    Edit::Speaker(_) | Edit::Recovery(_) => 370.,
                    Edit::Tags => 328.,
                    _ => 316.,
                });
                let at = self
                    .tools
                    .picker_at
                    .unwrap_or(point(viewport.width / 2., viewport.height / 2.));
                // Use the popup's measured height, including wrapped tags and search results.
                let anchor = Bounds::new(
                    point(at.x - width / 2., at.y - px(12.)),
                    size(width, px(24.)),
                );
                d.child(
                    anchored()
                        .attach(anchor, Anchor::BottomLeft)
                        .snap_to_window_with_margin(px(18.))
                        .child(
                            div()
                                .w(width)
                                .border_1()
                                .border_color(rgb(palette().line))
                                .rounded(px(16.))
                                .shadow_lg()
                                .occlude()
                                .child(self.picker(cx)),
                        ),
                )
            })
            .when(self.org.palette_open, |d| {
                d.child(self.search_palette(window, cx))
            })
            .children(self.menu.clone())
            .when(cx.has_active_drag(), |d| {
                d.child(
                    div().absolute().inset_0().occlude().p_3().child(
                        div()
                            .size_full()
                            .flex()
                            .items_center()
                            .justify_center()
                            .bg(rgb(palette().paper).opacity(0.94))
                            .rounded_xl()
                            .border_2()
                            .border_color(rgb(palette().accent))
                            .gap_3()
                            .text_lg()
                            .child(if self.active() {
                                if i18n::english() {
                                    "Drop to queue files"
                                } else {
                                    "برای افزودن به صف، فایل را رها کنید"
                                }
                            } else {
                                crate::i18n::tr("برای تبدیل به متن، فایل را رها کنید")
                            })
                            .child(icon("clip").size(px(25.)).text_color(rgb(palette().accent))),
                    ),
                )
            })
    }
}

fn toolbar_anchor(event: &ClickEvent, window: &Window) -> Point<Pixels> {
    point(event.position().x, window.viewport_size().height - px(65.))
}
