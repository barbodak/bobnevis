use super::*;
use bobnevis_core::Word;
use std::time::Instant;
use view::{digits, icon, time};

pub fn tail(words: &[Word]) -> String {
    let mut text = String::new();
    let mut remaining = 500;
    for (i, w) in words.iter().enumerate().rev() {
        let len = w.text.chars().count() + usize::from(!w.join && i > 0);
        if len > remaining {
            break;
        }
        text.extend(w.text.chars().rev());
        if !w.join && i > 0 {
            text.push(' ');
        }
        remaining -= len;
    }
    text.chars().rev().collect()
}
pub struct Progress {
    total: Option<f64>,
    seconds: f64,
    source: String,
    text: String,
    updated: Instant,
    from: f32,
    to: f32,
}
impl Progress {
    pub fn new(path: &std::path::Path, owned: bool) -> Self {
        Self {
            total: None,
            seconds: 0.,
            source: if owned {
                crate::i18n::tr("ضبط زنده").into()
            } else {
                path.file_name()
                    .unwrap_or_default()
                    .to_string_lossy()
                    .into_owned()
            },
            text: String::new(),
            updated: Instant::now(),
            from: 0.,
            to: 0.02,
        }
    }
    fn shown(&self) -> f32 {
        let t = (self.updated.elapsed().as_secs_f32() / 0.65).min(1.);
        self.from + (self.to - self.from) * t * t * (3. - 2. * t)
    }
    pub fn update(&mut self, seconds: f64, tail: String, total: Option<f64>) {
        self.total = total;
        self.seconds = seconds;
        self.text = tail;
        self.from = self.shown();
        self.updated = Instant::now();
        if let Some(duration) = self.total {
            self.to = (seconds / duration).clamp(0., 0.995) as f32;
        }
    }
    pub fn status(&self) -> String {
        if self.total.is_some() {
            format!("{}٪", digits((self.to * 100.) as u32))
        } else {
            time(self.seconds as f32)
        }
    }
    pub fn render(&self, width: Pixels) -> AnyElement {
        let lines = if self.text.is_empty() { 5 } else { 2 };
        let shown = self.shown();
        let pct = self.status();
        let accent = rgb(palette().accent);
        div()
            .id("live-preview")
            .size_full()
            .overflow_y_scroll()
            .p_7()
            .flex()
            .flex_col()
            .gap_3()
            .child(div().text_right().truncate().child(self.source.clone()))
            .child(
                div()
                    .flex()
                    .justify_between()
                    .text_color(rgb(palette().muted))
                    .child(pct)
                    .child(crate::i18n::tr("در حال تبدیل به متن…")),
            )
            .when(!self.text.is_empty(), |d| {
                d.child(
                    div()
                        .flex_none()
                        .text_right()
                        .text_size(px(17.))
                        .line_height(px(31.))
                        .text_color(rgb(palette().muted))
                        .flex()
                        .flex_col()
                        .items_end()
                        .children(
                            preview_lines(&self.text, (f32::from(width) / 10.5) as usize)
                                .into_iter()
                                .map(|line| div().child(line)),
                        ),
                )
            })
            .child(
                div()
                    .flex()
                    .flex_col()
                    .flex_none()
                    .items_end()
                    .gap_3()
                    .mt_2()
                    .children(
                        [1., 0.94, 0.98, 0.9, 0.62]
                            .into_iter()
                            .take(lines)
                            .enumerate()
                            .map(|(i, width)| {
                                let fill = (shown * lines as f32 - i as f32).clamp(0., 1.);
                                let wave = (self.updated.elapsed().as_secs_f32() * 2.2).sin();
                                div()
                                    .relative()
                                    .flex()
                                    .flex_row_reverse()
                                    .overflow_hidden()
                                    .w(relative(width))
                                    .h(px(9.))
                                    .rounded_full()
                                    .bg(rgb(palette().line).opacity(0.55))
                                    .child(div().h_full().rounded_full().w(relative(fill)).bg(
                                        linear_gradient(
                                            90.,
                                            linear_color_stop(accent.opacity(0.35), 0.),
                                            linear_color_stop(accent.opacity(0.18), 1.),
                                        ),
                                    ))
                                    .when(fill > 0. && fill < 1., |d| {
                                        d.child(
                                            div()
                                                .absolute()
                                                .h_full()
                                                .w(px(70.))
                                                .right(relative(fill))
                                                .mr(px(-35. + wave * 16.))
                                                .flex()
                                                .child(div().flex_1().h_full().bg(linear_gradient(
                                                    90.,
                                                    linear_color_stop(accent.opacity(0.), 0.),
                                                    linear_color_stop(accent.opacity(0.65), 1.),
                                                )))
                                                .child(div().flex_1().h_full().bg(
                                                    linear_gradient(
                                                        90.,
                                                        linear_color_stop(accent.opacity(0.65), 0.),
                                                        linear_color_stop(accent.opacity(0.), 1.),
                                                    ),
                                                )),
                                        )
                                    })
                            }),
                    ),
            )
            .into_any_element()
    }
}
impl Desktop {
    pub fn sections(&self, active: &Entry, before: bool, cx: &mut Context<Self>) -> AnyElement {
        let rows = self
            .history
            .iter()
            .rev()
            .filter(|e| {
                e.sheet == active.sheet
                    && if before {
                        e.id < active.id
                    } else {
                        e.id > active.id
                    }
            })
            .collect::<Vec<_>>();
        if rows.is_empty() {
            return div().into_any_element();
        }
        div()
            .id(if before { "earlier" } else { "later" })
            .flex_none()
            .max_h(px(94.))
            .overflow_y_scroll()
            .children(rows.into_iter().map(|entry| {
                let e = entry.clone();
                let play = e.clone();
                let section_id = e.id;
                div()
                    .id(("section", e.id as usize))
                    .on_mouse_down(
                        MouseButton::Right,
                        cx.listener(move |s, ev: &MouseDownEvent, _, cx| {
                            s.section_menu(section_id, ev.position, cx)
                        }),
                    )
                    .flex()
                    .items_center()
                    .gap_3()
                    .py_2()
                    .px_2()
                    .rounded_md()
                    .cursor_pointer()
                    .hover(|d| d.bg(rgb(palette().hover)))
                    .text_sm()
                    .text_color(rgb(palette().muted))
                    .when(!e.archived && !e.path.as_os_str().is_empty(), |d| {
                        d.child(
                            div()
                                .id(("start", e.id as usize))
                                .p_1()
                                .child(icon("play").text_color(rgb(palette().accent)))
                                .on_click(cx.listener(move |s, _, _, cx| {
                                    cx.stop_propagation();
                                    if s.stop.is_none() {
                                        s.select(play.clone());
                                        if let Err(err) = s.play(None, cx) {
                                            s.state = err.to_string()
                                        }
                                        cx.notify()
                                    }
                                })),
                        )
                    })
                    .child(time(e.duration as f32))
                    .child(digits(&e.created))
                    .child(div().flex_1().text_right().truncate().child(e.source()))
                    .child(icon(if e.recording {
                        "mic"
                    } else if e.path.as_os_str().is_empty() {
                        "edit"
                    } else {
                        "clip"
                    }))
                    .on_click(cx.listener(move |s, _, _, cx| {
                        s.select(e.clone());
                        cx.notify()
                    }))
            }))
            .into_any_element()
    }
    pub fn transport(&self, e: &Entry, pos: f32, playing: bool, cx: &mut Context<Self>) -> Div {
        let length = e.duration as f32;
        let fraction = (pos / length.max(0.01)).clamp(0., 1.);
        let bounds = std::rc::Rc::new(std::cell::Cell::new(Bounds::<Pixels>::default()));
        let target = bounds.clone();
        let accent = rgb(palette().accent);
        div()
            .flex()
            .gap_2()
            .items_center()
            .text_sm()
            .text_color(rgb(palette().muted))
            .child(
                div()
                    .id("section-more")
                    .cursor_pointer()
                    .p_1()
                    .rounded_md()
                    .hover(|d| d.bg(rgb(palette().hover)))
                    .text_color(accent)
                    .child("•••")
                    .on_click(cx.listener(|s, ev: &ClickEvent, _, cx| {
                        if let Some(e) = &s.current {
                            s.section_menu(e.id, ev.position(), cx)
                        }
                    })),
            )
            .when(!e.archived, |d| {
                d.child(
                    div()
                        .id("play")
                        .p_1()
                        .cursor_pointer()
                        .rounded_full()
                        .hover(|v| v.bg(rgb(palette().selected)))
                        .child(icon(if playing { "pause" } else { "play" }).text_color(accent))
                        .on_click(cx.listener(|s, _, _, cx| {
                            if let Err(err) = s.play(None, cx) {
                                s.state = err.to_string()
                            }
                            cx.notify()
                        })),
                )
                .child(if self.player.as_ref().is_some_and(|p| p.preparing) {
                    crate::i18n::tr("آماده‌سازی…").to_owned()
                } else {
                    time(pos)
                })
                .child(
                    div()
                        .id("scrub")
                        .flex_1()
                        .relative()
                        .cursor_pointer()
                        .py_2()
                        .child(
                            canvas(move |b, _, _| bounds.set(b), |_, _, _, _| {})
                                .absolute()
                                .inset_0(),
                        )
                        .child(
                            div()
                                .h(px(4.))
                                .rounded_full()
                                .bg(rgb(palette().line))
                                .child(
                                    div()
                                        .h_full()
                                        .rounded_full()
                                        .bg(accent)
                                        .w(relative(fraction)),
                                ),
                        )
                        .on_click(cx.listener(move |s, event: &ClickEvent, _, cx| {
                            let b = target.get();
                            if b.size.width <= px(0.) {
                                return;
                            }
                            let ratio =
                                ((event.position().x - b.origin.x) / b.size.width).clamp(0., 1.);
                            if let Err(e) =
                                s.play(Some((ratio * length).min((length - 0.01).max(0.))), cx)
                            {
                                s.state = e.to_string()
                            }
                            cx.notify()
                        })),
                )
            })
            .when(e.archived, |d| {
                d.child(crate::i18n::tr("صدا بایگانی شده است"))
            })
            .child(time(length))
            .child(div().max_w(px(155.)).truncate().child(e.source()))
            .child(icon(if e.recording { "mic" } else { "clip" }).text_color(accent))
    }
}
#[cfg(test)]
mod tests {
    use super::{Word, tail};
    #[test]
    fn preview_has_bounded_tail() {
        assert_eq!(
            super::preview_lines("این یک متن فارسی است", 7),
            ["این یک", "متن", "فارسی", "است"]
        );
        let words = (0..20000)
            .map(|i| Word {
                text: format!("واژه{i}"),
                start: 0.,
                end: 0.,
                join: false,
            })
            .collect::<Vec<_>>();
        let result = tail(&words);
        assert!(result.chars().count() <= 500 && result.ends_with("واژه19999"));
    }
}
impl Desktop {
    pub fn sheet_timed(&self, sheet: i64) -> Result<String> {
        let mut out = Vec::new();
        let mut offset = 0.;
        for e in self.history.iter().rev().filter(|e| e.sheet == sheet) {
            let t = self.db.load(e)?;
            if t.words.is_empty() {
                out.push(self.db.document(e.id, &t)?.body)
            } else {
                out.push(self.format_timed(
                    &t,
                    &self.db.word_slots(e.id)?,
                    &self.db.speakers(e.id, &self.tools.contacts)?,
                    offset,
                ));
            }
            offset += e.duration as f32;
        }
        Ok(out.join("\n\n"))
    }
    pub fn timed_text(&self, names: bool) -> String {
        let Some(t) = &self.transcript else {
            return String::new();
        };
        self.format_timed(
            t,
            if names { &self.tools.slots } else { &[] },
            &self.tools.speakers,
            0.,
        )
    }
    fn format_timed(
        &self,
        t: &Transcript,
        slots: &[i64],
        speakers: &[bobnevis_core::people::Speaker],
        offset: f32,
    ) -> String {
        let mut result = String::new();
        let mut last_time = -100.;
        let mut previous = None;
        for (i, w) in t.words.iter().enumerate() {
            let slot = slots.get(i).copied();
            if i == 0
                || slot != previous
                || w.start - last_time >= 15.
                || w.start - t.words[i - 1].end > 1.5
            {
                if i > 0 {
                    result.push('\n')
                }
                let seconds = (offset + w.start) as u32;
                result.push_str(&format!(
                    "[{:02}:{:02}:{:02}] ",
                    seconds / 3600,
                    seconds / 60 % 60,
                    seconds % 60
                ));
                if let Some(slot) = slot {
                    let speaker = speakers.iter().find(|s| s.slot == slot);
                    let contact = speaker
                        .and_then(|s| s.person)
                        .and_then(|id| self.tools.contacts.iter().find(|p| p.id == id));
                    let name = speaker
                        .map(|s| s.name.clone())
                        .filter(|n| !n.is_empty())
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
                        });
                    result.push_str(&name);
                    if let Some(p) = contact {
                        result.push(' ');
                        result.push_str(&p.tag);
                    }
                    result.push_str(" — ");
                }
                last_time = w.start;
                previous = slot;
            } else if !w.join {
                result.push(' ')
            }
            result.push_str(&w.text);
        }
        result
    }
    pub fn restore_transcript(&mut self) -> Result<()> {
        if self.active() {
            return Ok(());
        }
        let Some(e) = self.current.clone() else {
            return Ok(());
        };
        if e.path.as_os_str().is_empty() {
            return Ok(());
        }
        let transcript = self.db.load(&e)?;
        self.db
            .write_document(e.id, &Document::from_transcript(&transcript))?;
        self.show(e, transcript);
        self.state = crate::i18n::tr("متن اصلی بازگردانی شد").into();
        Ok(())
    }
}

pub fn tail_pair(stable: &[Word], partial: &[Word]) -> String {
    let mut out = String::new();
    let mut chars = 0;
    for w in stable.iter().chain(partial).rev() {
        chars += w.text.chars().count() + usize::from(!w.join);
        if chars > 56 {
            break;
        }
        out.extend(w.text.chars().rev());
        if !w.join {
            out.push(' ');
        }
    }
    out.trim_end().chars().rev().collect()
}

// Wrap in reading order before the platform shapes each RTL line. Work only on
// the bounded preview, never the whole recording.
pub fn preview_lines(text: &str, budget: usize) -> Vec<String> {
    let mut lines = Vec::new();
    let mut line = String::new();
    let mut width = 0;
    for word in text.split_whitespace() {
        let len = word.chars().count();
        if width > 0 && width + 1 + len > budget {
            lines.push(std::mem::take(&mut line));
            width = 0;
        }
        if width > 0 {
            line.push(' ');
            width += 1
        }
        line.push_str(word);
        width += len;
    }
    if !line.is_empty() {
        lines.push(line)
    }
    lines
}
