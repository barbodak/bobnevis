use super::*;
use bobnevis_core::people::Stats;
use i18n::{english, tr};

fn row() -> Div {
    div()
        .flex()
        .items_center()
        .when(!english(), |d| d.flex_row_reverse())
}

fn section(label: &'static str) -> Div {
    div()
        .text_size(px(15.))
        .font_weight(FontWeight::SEMIBOLD)
        .mb_2()
        .child(tr(label))
}

fn caption(text: impl Into<SharedString>) -> Div {
    div()
        .text_size(px(12.5))
        .text_color(rgb(palette().muted))
        .child(text.into())
}

fn voice_status(count: usize) -> String {
    match (english(), count) {
        (_, 0) => tr("صدا هنوز آموخته نشده است").into(),
        (true, 1) => "Voice learned from 1 recording".into(),
        (true, _) => format!("Voice learned from {count} recordings"),
        _ => format!("صدا از {} ضبط آموخته شده است", digits(count)),
    }
}

// As in the Swift profile, a few seconds of word timings are too short
// to extrapolate a speaking rate.
fn speaking_rate(s: &Stats) -> Option<usize> {
    (s.seconds > 30. && s.words > 0).then(|| (s.words as f64 * 60. / s.seconds).round() as usize)
}

fn metrics(stats: &Stats, sheets: usize) -> Div {
    let p = palette();
    let mut items = vec![("برگه‌ها", digits(sheets))];
    if stats.words > 0 {
        items.push(("تعداد واژه‌ها", digits(stats.words)));
    }
    if stats.seconds > 0. {
        items.push(("زمان گفتار", time(stats.seconds.round() as f32)));
    }
    if stats.total > 0. {
        let share = digits((100. * stats.seconds / stats.total).round());
        items.push((
            "سهم گفتار",
            format!("{}{}", share, if english() { "%" } else { "٪" }),
        ));
    }
    if let Some(rate) = speaking_rate(stats) {
        items.push(("واژه در دقیقه", digits(rate)));
    }
    row()
        .rounded_xl()
        .bg(rgb(p.bg))
        .py_4()
        .children(items.into_iter().enumerate().map(|(i, (key, value))| {
            div()
                .flex_1()
                .min_w_0()
                .text_center()
                .when(i > 0, |d| {
                    d.border_color(rgb(p.line))
                        .when(english(), |d| d.border_l_1())
                        .when(!english(), |d| d.border_r_1())
                })
                .child(
                    div()
                        .text_size(px(22.))
                        .line_height(px(30.))
                        .font_weight(FontWeight::SEMIBOLD)
                        .child(value),
                )
                .child(caption(tr(key)).mt_1())
        }))
}

fn identity(person: &Contact, last: &str, cx: &mut Context<Desktop>) -> Div {
    let id = person.id;
    let name = &person.name;
    let tag = person.tag.clone();
    let p = palette();
    row()
        .gap_4()
        .child(
            avatar(name, id)
                .size(px(60.))
                .text_size(px(28.))
                .font_weight(FontWeight::BOLD),
        )
        .child(
            div()
                .flex_1()
                .min_w_0()
                .child(
                    row()
                        .gap_3()
                        .child(
                            div()
                                .truncate()
                                .text_size(px(26.))
                                .font_weight(FontWeight::BOLD)
                                .child(name.clone()),
                        )
                        .child(
                            div()
                                .id("copy-id")
                                .flex_none()
                                .flex()
                                .gap_1p5()
                                .items_center()
                                .cursor_pointer()
                                .rounded_md()
                                .px_2()
                                .py_1()
                                .bg(rgb(p.bg))
                                .hover(|d| d.bg(rgb(p.hover)))
                                .child(caption(tag.clone()))
                                .child(icon("copy").size(px(13.)))
                                .on_click(cx.listener(move |s, _, _, cx| {
                                    cx.write_to_clipboard(ClipboardItem::new_string(tag.clone()));
                                    s.state = tr("شناسه کپی شد").into();
                                    cx.notify()
                                })),
                        ),
                )
                .child(
                    row()
                        .flex_wrap()
                        .gap_2()
                        .mt_1()
                        .child(
                            row()
                                .gap_1p5()
                                .child(
                                    icon("wave")
                                        .size(px(15.))
                                        .when(person.learned > 0, |d| d.text_color(rgb(p.accent))),
                                )
                                .child(caption(voice_status(person.learned))),
                        )
                        .when(!last.is_empty(), |d| {
                            d.child(caption("·")).child(caption(format!(
                                "{}  {}",
                                tr("آخرین حضور"),
                                digits(last)
                            )))
                        }),
                ),
        )
}

fn conversation(entry: &Entry, cx: &mut Context<Desktop>) -> Stateful<Div> {
    let id = entry.id;
    let p = palette();
    let source = entry.source();
    let label = if entry.recording_name.is_none()
        && (entry.recording || entry.path.as_os_str().is_empty())
    {
        tr(&source)
    } else {
        &source
    };
    row()
        .id(("talk", entry.id as usize))
        .gap_3()
        .py_3()
        .px_2()
        .border_t_1()
        .border_color(rgb(p.line))
        .cursor_pointer()
        .hover(|d| d.bg(rgb(p.hover)))
        .child(
            row()
                .flex_none()
                .size(px(36.))
                .rounded_lg()
                .justify_center()
                .bg(rgb(p.accent).opacity(0.12))
                .child(
                    icon(if entry.recording { "mic" } else { "clip" }).text_color(rgb(p.accent)),
                ),
        )
        .child(
            div()
                .min_w_0()
                .flex_1()
                .child(
                    div()
                        .truncate()
                        .font_weight(FontWeight::MEDIUM)
                        .child(entry.title.clone()),
                )
                .child(caption(format!("{}   ·   {}", label, digits(&entry.created))).truncate()),
        )
        .when(entry.duration > 0., |d| {
            d.child(caption(time(entry.duration.round() as f32)).flex_none())
        })
        .child(icon(if english() { "next" } else { "prev" }).size(px(15.)))
        .on_click(cx.listener(move |s, _, _, cx| {
            if let Some(entry) = s.history.iter().find(|e| e.id == id).cloned() {
                s.select(entry);
                s.tools.show = true;
                cx.notify()
            }
        }))
}

impl Desktop {
    pub fn profile(&self, name: &str, cx: &mut Context<Self>) -> Div {
        let Some(person) = self.tools.contacts.iter().find(|p| p.name == name) else {
            return div();
        };
        let id = person.id;
        let p = palette();

        let stats = self
            .tools
            .profile_stats
            .get_or_init(|| self.db.stats(id).unwrap_or_default());
        let index = self
            .history
            .iter()
            .map(|e| (e.id, e))
            .collect::<std::collections::HashMap<_, _>>();
        let talks = stats
            .talks
            .iter()
            .filter_map(|clip| index.get(clip).copied())
            .collect::<Vec<_>>();
        let sheets = talks
            .iter()
            .map(|e| e.sheet)
            .collect::<std::collections::HashSet<_>>()
            .len();
        let mut profile = div()
            .flex()
            .flex_col()
            .gap_6()
            .child(
                row()
                    .justify_between()
                    .child(
                        row()
                            .id("up")
                            .gap_1()
                            .cursor_pointer()
                            .text_sm()
                            .text_color(rgb(p.accent))
                            .hover(|d| d.text_color(rgb(p.active)))
                            .child(
                                icon(if english() { "prev" } else { "next" })
                                    .size(px(15.))
                                    .text_color(rgb(p.accent)),
                            )
                            .child(tr("همهٔ افراد"))
                            .on_click(cx.listener(|s, _, _, cx| {
                                s.close_edit();
                                s.org.group = None;
                                cx.notify()
                            })),
                    )
                    .child(
                        row()
                            .id("contact-options")
                            .size(px(32.))
                            .justify_center()
                            .rounded_full()
                            .bg(rgb(p.raised))
                            .cursor_pointer()
                            .hover(|d| d.bg(rgb(p.hover)))
                            .child(icon("more").size(px(19.)).text_color(rgb(p.ink)))
                            .on_click(cx.listener(move |s, ev: &ClickEvent, _, cx| {
                                s.contact_menu(id, ev.position(), cx)
                            })),
                    ),
            )
            .child(identity(person, &stats.last, cx));
        if talks.is_empty() {
            return profile.child(
                caption(tr("هنوز گفت‌وگویی برای این فرد ثبت نشده است."))
                    .text_center()
                    .py_8(),
            );
        }
        profile = profile.child(metrics(stats, sheets));
        let words = stats.frequent.iter().filter(|(_, count)| *count > 1);
        let repeated = words.clone().next().is_some();
        if repeated || !stats.together.is_empty() {
            let column = || div().flex_1().min_w(px(180.));
            profile = profile.child(
                row()
                    .items_start()
                    .flex_wrap()
                    .gap_5()
                    .when(!stats.together.is_empty(), |d| {
                        d.child(column().child(section("همراه با")).child(
                            row().flex_wrap().gap_2().children(
                                stats.together.iter().enumerate().map(|(i, (other, n))| {
                                    let other = other.clone();
                                    let contact =
                                        self.tools.contacts.iter().find(|p| p.name == other);
                                    chip(("co", i))
                                        .max_w_full()
                                        .bg(rgb(p.raised))
                                        .h(px(36.))
                                        .when(!english(), |d| d.flex_row_reverse())
                                        .when_some(contact, |d, c| d.child(avatar(&other, c.id)))
                                        .child(div().min_w_0().truncate().child(other.clone()))
                                        .child(caption(digits(n)).text_color(rgb(p.accent)))
                                        .child(
                                            icon(if english() { "next" } else { "prev" })
                                                .size(px(13.)),
                                        )
                                        .on_click(cx.listener(move |s, _, _, cx| {
                                            s.group(other.clone(), true);
                                            cx.notify()
                                        }))
                                }),
                            ),
                        ))
                    })
                    .when(repeated, |d| {
                        d.child(column().child(section("واژه‌های پرتکرار")).child(
                            row().flex_wrap().gap_2().children(words.map(|(word, n)| {
                                row()
                                    .gap_2()
                                    .px_3()
                                    .h(px(34.))
                                    .rounded_lg()
                                    .bg(rgb(p.raised))
                                    .child(div().truncate().text_sm().child(word.clone()))
                                    .child(caption(digits(n)).text_color(rgb(p.accent)))
                            })),
                        ))
                    }),
            );
        }
        profile.child(
            div()
                .child(
                    row()
                        .gap_2()
                        .child(section("گفت‌وگوها"))
                        .child(caption(digits(talks.len())).mb_2()),
                )
                .children(talks.into_iter().map(|entry| conversation(entry, cx))),
        )
    }
}

#[cfg(test)]
mod tests {
    use super::{Stats, speaking_rate};
    #[test]
    fn short_clips_do_not_imply_a_speaking_rate() {
        let mut stats = Stats {
            words: 21,
            seconds: 2.08,
            ..Default::default()
        };
        assert_eq!(speaking_rate(&stats), None);
        stats.seconds = 30.;
        assert_eq!(speaking_rate(&stats), None);
        stats.seconds = 60.;
        assert_eq!(speaking_rate(&stats), Some(21));
    }
}
