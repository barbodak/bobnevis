use super::*;
use bobnevis_core::library::Recovery;
use i18n::tr;
use view::{digits, icon, time};

fn control(
    key: &'static str,
    id: i64,
    glyph: &str,
    label: &'static str,
    accent: bool,
) -> Stateful<Div> {
    let color = rgb(if accent {
        palette().accent
    } else {
        palette().ink
    });
    div()
        .id((key, id as usize))
        .flex()
        .items_center()
        .gap_1p5()
        .when(!i18n::english(), |d| d.flex_row_reverse())
        .px_2()
        .py_1p5()
        .rounded_md()
        .cursor_pointer()
        .hover(|s| s.bg(rgb(palette().hover)))
        .text_sm()
        .text_color(color)
        .child(icon(glyph).size(px(15.)).text_color(color))
        .child(tr(label))
}
impl Desktop {
    pub fn recovery_row(&self, row: &Recovery, cx: &mut Context<Self>) -> Div {
        let id = row.id;
        let path = row.path.clone();
        let en = i18n::english();
        let p = palette();
        let player = self
            .player
            .as_ref()
            .filter(|_| self.org.recovery_player == Some(id));
        let playing = player.is_some_and(|p| !p.paused);
        let date = digits(&row.created);
        let title = if row.title.trim().is_empty() {
            format!("{} · {}", if en { "Recording" } else { "ضبط" }, date)
        } else {
            row.title.clone()
        };
        let destination = self
            .history
            .iter()
            .find(|e| Some(e.id) == row.sheet)
            .map(|e| e.title.as_str())
            .unwrap_or_else(|| tr("برگه جدید"));
        let mut detail = vec![];
        if !row.title.trim().is_empty() {
            detail.push(date);
        }
        if let Some(duration) = row.duration {
            detail.push(if let Some(player) = player {
                format!("{} / {}", time(player.pos), time(duration as f32))
            } else {
                time(duration as f32)
            });
        }
        detail.push(
            if row.failed {
                tr("نیاز به تلاش دوباره")
            } else {
                tr("رونویسی ناتمام")
            }
            .to_owned(),
        );
        let queued = self.resume.contains(&path);
        let ui = div()
            .flex()
            .items_center()
            .flex_wrap()
            .gap_1()
            .when(!en, |d| d.flex_row_reverse())
            .when(row.duration.is_some(), |d| {
                d.child(
                    control(
                        "listen-recovery",
                        id,
                        if playing { "pause" } else { "play" },
                        if playing { "مکث" } else { "پخش" },
                        true,
                    )
                    .on_click(cx.listener(move |s, _, _, cx| s.listen_recovery(id, cx))),
                )
            })
            .child(
                control("edit-recovery", id, "edit", "ویرایش", false)
                    .on_click(cx.listener(move |s, _, w, cx| s.edit(Edit::Recovery(id), w, cx))),
            )
            .when(row.duration.is_some(), |d| {
                let file = path.clone();
                d.child(
                    control("file-recovery", id, "folder", "نمایش فایل", false)
                        .on_click(move |_, _, cx| cx.reveal_path(&file)),
                )
            })
            .child(div().flex_1())
            .when(queued, |d| {
                d.child(div().text_sm().text_color(rgb(p.muted)).child(tr("در صف")))
            })
            .when(!queued, |d| {
                d.child(
                    control("retry-recovery", id, "recover", "تلاش دوباره", true).on_click(
                        cx.listener(move |s, _, _, cx| {
                            if !s.pending.iter().any(|r| r.path == path) {
                                return;
                            }
                            if s.active() {
                                if !s.resume.contains(&path) {
                                    s.resume.push_back(path.clone());
                                }
                            } else {
                                s.start_file(path.clone(), true);
                            }
                            cx.notify()
                        }),
                    ),
                )
            });
        div()
            .py_3()
            .border_b_1()
            .border_color(rgb(p.line))
            .when(en, |d| d.text_left())
            .child(
                div()
                    .text_base()
                    .font_weight(FontWeight::MEDIUM)
                    .truncate()
                    .child(title),
            )
            .child(
                div()
                    .text_sm()
                    .text_color(rgb(p.muted))
                    .mt_1()
                    .truncate()
                    .child(format!(
                        "{}  ·  {}  ·  {}",
                        detail.join("  ·  "),
                        tr("مقصد"),
                        destination
                    )),
            )
            .when_some(player.zip(row.duration), |d, (player, len)| {
                d.child(
                    div()
                        .mt_2()
                        .w_full()
                        .h(px(3.))
                        .rounded_full()
                        .bg(rgb(p.line))
                        .child(div().rounded_full().h_full().bg(rgb(p.accent)).w(relative(
                            (player.pos / (len as f32).max(0.01)).clamp(0., 1.),
                        ))),
                )
            })
            .child(ui.mt_2())
    }

    fn listen_recovery(&mut self, id: i64, cx: &mut Context<Self>) {
        let Some(row) = self.pending.iter().find(|r| r.id == id) else {
            return;
        };
        if self.org.recovery_player == Some(id)
            && let Some(p) = self.player.as_mut()
        {
            p.toggle(None);
        } else {
            self.state.clear();
            self.org.recovery_player = Some(id);
            self.player = Some(Player::start(row.path.clone(), 0.));
        }
        self.follow(cx);
        cx.notify();
    }

    pub fn recovery_destinations(&self, cx: &Context<Self>) -> Div {
        let destinations = std::iter::once((None, tr("برگه جدید").to_owned())).chain(
            self.history
                .iter()
                .filter(|e| e.id == e.sheet)
                .map(|e| (Some(e.id), e.title.clone())),
        );
        div()
            .pt_2()
            .child(
                div()
                    .px_2()
                    .text_xs()
                    .text_color(rgb(palette().muted))
                    .child(tr("پس از رونویسی ذخیره شود در")),
            )
            .child(
                div()
                    .id("recovery-sheets")
                    .max_h(px(154.))
                    .overflow_y_scroll()
                    .children(destinations.map(|(sheet, title)| {
                        let selected = self.tools.recovery_sheet == sheet;
                        div()
                            .id(("recovery-destination", sheet.unwrap_or_default() as usize))
                            .cursor_pointer()
                            .flex()
                            .items_center()
                            .rounded_md()
                            .gap_2()
                            .px_2()
                            .py_1()
                            .when(!i18n::english(), |d| d.flex_row_reverse())
                            .when(selected, |d| d.bg(rgb(palette().selected)))
                            .when(!selected, |d| d.hover(|s| s.bg(rgb(palette().hover))))
                            .child(
                                icon(if selected {
                                    "check"
                                } else if sheet.is_none() {
                                    "plus"
                                } else {
                                    "folder"
                                })
                                .text_color(rgb(if selected {
                                    palette().accent
                                } else {
                                    palette().muted
                                })),
                            )
                            .child(div().truncate().child(title))
                            .on_click(cx.listener(move |s, _, _, cx| {
                                s.tools.recovery_sheet = sheet;
                                cx.notify()
                            }))
                    })),
            )
    }
}
