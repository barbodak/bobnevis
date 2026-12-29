use super::*;
use std::fs::File;
use std::io::{BufReader, Read};
use std::sync::atomic::{AtomicBool, Ordering};
pub struct Live {
    pub started: std::time::Instant,
    text: String,
    layout: std::cell::RefCell<Option<(Pixels, Vec<SharedString>)>>,
    pub level: f32,
    pub slower: bool,
    enabled: Arc<AtomicBool>,
    done: Arc<AtomicBool>,
}
impl Drop for Live {
    fn drop(&mut self) {
        self.done.store(true, Ordering::Release)
    }
}
impl Live {
    pub fn start(app: &Desktop, path: PathBuf) -> Self {
        let started = std::time::Instant::now();
        let done = Arc::new(AtomicBool::new(false));
        let enabled = Arc::new(AtomicBool::new(
            app.db.preference("live_preview").ok().flatten().as_deref() != Some("off"),
        ));
        let state = Self {
            enabled: enabled.clone(),
            started,
            text: String::new(),
            layout: Default::default(),
            level: 0.,
            slower: false,
            done: done.clone(),
        };
        let language = app
            .capture
            .as_ref()
            .map_or(&app.language, |c| &c.language)
            .clone();
        let events = app.events.clone();
        let engine = app.engine.clone();
        // Keep the durability path independent. Stop preview if inference lags.
        std::thread::spawn(move || {
            let result = (|| -> Result<()> {
                let mut primary = BufReader::new(File::open(&path)?);
                let mut mic = File::open(path.with_extension("mic"))
                    .ok()
                    .map(BufReader::new);
                let mut echo = bobnevis_core::echo::EchoGuard::default();
                let mut read = 0u64;
                let mut level = 0f32;
                let mut blocks = std::iter::from_fn(|| {
                    loop {
                        if done.load(Ordering::Acquire) {
                            return None;
                        }
                        let rest = primary
                            .get_ref()
                            .metadata()
                            .ok()?
                            .len()
                            .saturating_sub(read);
                        if rest > 64000 * 8 {
                            return None;
                        }
                        if rest < 10240
                            || mic.as_ref().is_some_and(|f| {
                                f.get_ref()
                                    .metadata()
                                    .map_or(true, |m| m.len() < read + 10240)
                            })
                        {
                            std::thread::sleep(Duration::from_millis(65));
                            continue;
                        }
                        let mut buf = [0; 10240];
                        let mut aux = [0; 10240];
                        primary.read_exact(&mut buf).ok()?;
                        if let Some(track) = &mut mic {
                            track.read_exact(&mut aux).ok()?;
                            if enabled.load(Ordering::Acquire) {
                                echo.clean(&buf, &mut aux);
                            }
                        }
                        read += 10240;
                        let audio: Vec<f32> = buf
                            .chunks_exact(4)
                            .zip(aux.chunks_exact(4))
                            .map(|(x, y)| {
                                (f32::from_le_bytes(x.try_into().unwrap())
                                    + f32::from_le_bytes(y.try_into().unwrap()))
                                .clamp(-1., 1.)
                            })
                            .collect();
                        let peak = audio.iter().fold(0f32, |v, s| v.max(s.abs()));
                        level = (level * 0.68).max(peak.sqrt());
                        let _ = events.try_send(Event::Level(started, level));
                        return Some(audio);
                    }
                });
                // Keep metering even if live text is disabled. Release the model
                // between sessions and never transcribe a backlog on re-enable.
                while let Some(first) = blocks.next() {
                    if !enabled.load(Ordering::Acquire) {
                        continue;
                    }
                    let segment = std::iter::once(first).chain(
                        blocks
                            .by_ref()
                            .take_while(|_| enabled.load(Ordering::Acquire)),
                    );
                    recognize(engine.clone(), |engine| {
                        engine.preview(segment, &language, |a, b| {
                            if enabled.load(Ordering::Acquire) && !done.load(Ordering::Acquire) {
                                let _ = events.try_send(Event::Live(
                                    started,
                                    Some(format!("{} {}", timeline::tail(a), timeline::tail(b))),
                                ));
                            }
                        })
                    })?;
                }
                Ok(())
            })();
            if !done.load(Ordering::Acquire) {
                if let Err(e) = result {
                    eprintln!("Live preview: {e}")
                }
                let _ = events.try_send(Event::Live(started, None));
            }
        });
        state
    }
    pub fn set_enabled(&mut self, enabled: bool) {
        self.enabled.store(enabled, Ordering::Release);
        if !enabled {
            self.update_text(String::new());
        }
    }
    pub fn enabled(&self) -> bool {
        self.enabled.load(Ordering::Acquire)
    }
    pub fn update_text(&mut self, text: String) {
        if self.text != text {
            self.text = text;
            self.layout.get_mut().take();
        }
    }
    pub fn render(&self, width: Pixels, window: &Window) -> Div {
        let p = palette();
        let mut layout = self.layout.borrow_mut();
        if layout.as_ref().is_none_or(|(w, _)| *w != width) {
            let style = TextStyle {
                font_family: "Vazirmatn".into(),
                ..Default::default()
            };
            let text = self.text.split_whitespace().collect::<Vec<_>>().join(" ");
            // Measure the shaped text. Farsi joins and Latin glyphs have very
            // different advances, so a fixed character count wastes half a line.
            let lines = last_lines(&text, |candidate| {
                let run = style.to_run(candidate.len());
                window
                    .text_system()
                    .shape_line(candidate.to_owned().into(), px(15.), &[run], None)
                    .width
                    <= width
            });
            *layout = Some((
                width,
                lines
                    .into_iter()
                    .map(|s| SharedString::from(s.to_owned()))
                    .collect(),
            ));
        }
        let lines = &layout.as_ref().unwrap().1;
        div()
            .flex_none()
            .w_full()
            .child(
                div().w_full().h(px(3.)).bg(rgb(p.line)).child(
                    div()
                        .h_full()
                        .rounded_full()
                        .bg(rgb(p.accent))
                        .w(relative(self.level.clamp(0., 1.))),
                ),
            )
            .when(self.enabled(), |d| {
                d.child(
                    div()
                        .px_7()
                        .py_2()
                        .flex()
                        .flex_col()
                        .text_size(px(15.))
                        .line_height(px(24.))
                        .when(!i18n::english(), |d| d.text_right())
                        .when(self.slower, |d| {
                            d.child(i18n::tr("پس از پایان ضبط، متن کامل نوشته می‌شود."))
                        })
                        .children(
                            lines
                                .iter()
                                .map(|line| div().truncate().child(line.clone())),
                        ),
                )
            })
    }
}
// Pack from the end so the newest words are always visible, even on resize.
fn last_lines(mut text: &str, mut fits: impl FnMut(&str) -> bool) -> Vec<&str> {
    let mut lines = Vec::new();
    while !text.is_empty() && lines.len() < 3 {
        let starts: Vec<_> = text.char_indices().map(|(i, _)| i).collect();
        let first = starts
            .partition_point(|&i| !fits(&text[i..]))
            .min(starts.len() - 1);
        let mut i = starts[first];
        if i > 0 && !text[..i].ends_with(' ') {
            if let Some(next) = text[i..].find(' ') {
                i += next + 1;
            }
        }
        lines.push(&text[i..]);
        text = text[..i].trim_end();
    }
    lines.reverse();
    lines
}
pub fn owner_alive(pid: u32) -> bool {
    #[cfg(unix)]
    {
        unsafe extern "C" {
            fn kill(pid: i32, sig: i32) -> i32;
        }
        pid > 0 && unsafe { kill(pid as i32, 0) } == 0
    }
    #[cfg(windows)]
    {
        // The per-library instance lock is already held.
        pid == std::process::id()
    }
    #[cfg(not(any(windows, unix)))]
    {
        let _ = pid;
        true
    }
}

#[cfg(test)]
mod tests {
    use super::{Capture, last_lines};

    #[test]
    fn only_the_recording_target_follows_capture() {
        let mut capture = Capture {
            path: None,
            target: crate::Target {
                sheet: None,
                generation: 4,
                title: String::new(),
                tags: vec![],
            },
            language: "auto".into(),
            limit: 0,
        };
        assert!(capture.target.owns(None, 4));
        assert!(!capture.target.owns(None, 5));
        assert!(!capture.target.owns(Some(8), 4));
        capture.target.sheet = Some(8);
        assert!(capture.target.owns(Some(8), 9));
        assert!(!capture.target.owns(Some(7), 4));
        assert!(!capture.target.owns(None, 4));
    }

    #[test]
    fn preview_uses_available_width_and_keeps_newest_words() {
        let text = "یک دو سه چهار پنج شش";
        assert_eq!(last_lines(text, |_| true), vec![text]);
        assert_eq!(
            last_lines(text, |s| s.chars().count() <= 6),
            vec!["دو سه", "چهار", "پنج شش"]
        );
    }
}
