use super::*;
use bobnevis_core::{DictationInput, SpeechLanguage};
use std::fs::File;
use std::io::{BufReader, Read, Seek, SeekFrom};
use std::sync::atomic::{AtomicBool, Ordering};

impl Desktop {
    pub fn set_live_preview(&mut self, enabled: bool) -> Result<()> {
        self.db
            .remember("live_preview", if enabled { "on" } else { "off" })?;
        self.live_preview = enabled;
        if let Some(live) = &mut self.live {
            live.set_enabled(enabled);
        }
        Ok(())
    }
}

pub struct Live {
    pub started: std::time::Instant,
    preview: PreviewText,
    pub level: f32,
    pub unavailable: bool,
    pub detected: SpeechLanguage,
    select: mpsc::Sender<SpeechLanguage>,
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
        Self::stream(
            path,
            app.live_preview,
            SpeechLanguage::from_code(app.capture.as_ref().map_or(&app.language, |c| &c.language)),
            app.events.clone(),
            app.engine.clone(),
        )
    }

    fn stream(
        path: PathBuf,
        enabled: bool,
        mut language: SpeechLanguage,
        events: async_channel::Sender<Event>,
        engine: Arc<Mutex<Option<Engine>>>,
    ) -> Self {
        let started = std::time::Instant::now();
        let done = Arc::new(AtomicBool::new(false));
        let enabled = Arc::new(AtomicBool::new(enabled));
        let (select, changes) = mpsc::channel();
        let state = Self {
            select,
            detected: SpeechLanguage::Auto,
            enabled: enabled.clone(),
            started,
            preview: PreviewText::default(),
            level: 0.,
            unavailable: false,
            done: done.clone(),
        };
        // Preview reads the growing PCM files. It never writes to the recording.
        std::thread::spawn(move || {
            let result = (|| -> Result<()> {
                let mut primary = BufReader::new(File::open(&path)?);
                let mut mic = File::open(path.with_extension("mic"))
                    .ok()
                    .map(BufReader::new);
                let mut echo = bobnevis_core::echo::EchoGuard::default();
                let mut read = 0u64;
                let mut last_level = 0.;
                let mut blocks = std::iter::from_fn(|| {
                    loop {
                        if done.load(Ordering::Acquire) {
                            return None;
                        }
                        let primary_end = primary.get_ref().metadata().ok()?.len();
                        let mic_end = match &mic {
                            Some(track) => track.get_ref().metadata().ok()?.len(),
                            None => primary_end,
                        };
                        // WASAPI can stop delivering loopback buffers during
                        // silence. Allow 320 ms of skew, then preview whichever
                        // track is available. The saved files remain untouched.
                        let end = primary_end
                            .min(mic_end)
                            .max(primary_end.max(mic_end).saturating_sub(2 * BLOCK));
                        // A slow decode or waking from sleep must not permanently
                        // stop the live feed. Catch up on both tracks at the same sample.
                        const BLOCK: u64 = 10_240; // 160 ms of mono f32 at 16 kHz
                        if end.saturating_sub(read) > 64_000 * 8 {
                            read = (end / BLOCK - 12) * BLOCK;
                            primary.seek(SeekFrom::Start(read)).ok()?;
                            if let Some(track) = &mut mic {
                                track.seek(SeekFrom::Start(read)).ok()?;
                                echo = Default::default();
                            }
                        }
                        if end < read + BLOCK {
                            std::thread::sleep(Duration::from_millis(65));
                            continue;
                        }
                        let mut buf = [0; BLOCK as usize];
                        let mut aux = [0; BLOCK as usize];
                        let next = |track: &mut BufReader<File>, len: u64, buf: &mut [u8]| {
                            let available = len.saturating_sub(read).min(BLOCK) as usize / 4 * 4;
                            track.read_exact(&mut buf[..available]).ok()?;
                            if available < buf.len() {
                                track.seek(SeekFrom::Start(read + BLOCK)).ok()?;
                            }
                            Some(())
                        };
                        next(&mut primary, primary_end, &mut buf)?;
                        if let Some(track) = &mut mic {
                            next(track, mic_end, &mut aux)?;
                            if enabled.load(Ordering::Acquire) {
                                echo.clean(&buf, &mut aux);
                            }
                        }
                        read += BLOCK;
                        let audio: Vec<f32> = buf
                            .chunks_exact(4)
                            .zip(aux.chunks_exact(4))
                            .map(|(x, y)| {
                                (f32::from_le_bytes(x.try_into().unwrap())
                                    + f32::from_le_bytes(y.try_into().unwrap()))
                                .clamp(-1., 1.)
                            })
                            .collect();
                        let rms =
                            (audio.iter().map(|x| x * x).sum::<f32>() / audio.len() as f32).sqrt();
                        let level = (rms * 12.).min(1.);
                        if (pip::extension(level) - pip::extension(last_level)).abs() > 0.025
                            || (pip::extension(level) == 0. && pip::extension(last_level) > 0.)
                        {
                            last_level = level;
                            let _ = events.try_send(Event::Level(started, level));
                        }
                        return Some(audio);
                    }
                });
                // Keep metering even if live text is disabled. Release the model
                // between sessions and never transcribe a backlog on re-enable.
                while let Some(first) = blocks.next() {
                    if !enabled.load(Ordering::Acquire) {
                        continue;
                    }
                    let mut source = std::iter::once(first).chain(blocks.by_ref());
                    let mode = language;
                    let segment = std::iter::from_fn(|| {
                        if !enabled.load(Ordering::Acquire) {
                            return None;
                        }
                        if let Ok(next) = changes.try_recv() {
                            language = next;
                            return Some(DictationInput::Select(next));
                        }
                        source.next().map(DictationInput::Audio)
                    });
                    recognize(engine.clone(), |engine| {
                        engine.preview_interactive(segment, mode, |detected, a, b| {
                            if enabled.load(Ordering::Acquire) && !done.load(Ordering::Acquire) {
                                let _ = events.try_send(Event::Live(
                                    started,
                                    detected,
                                    Some((timeline::tail(a), timeline::tail(b))),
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
                let _ = events.try_send(Event::Live(started, SpeechLanguage::Auto, None));
            }
        });
        state
    }
    pub fn select(&mut self, language: SpeechLanguage) {
        self.detected = SpeechLanguage::Auto;
        let _ = self.select.send(language);
    }
    pub fn set_enabled(&mut self, enabled: bool) {
        self.enabled.store(enabled, Ordering::Release);
        if !enabled {
            self.detected = SpeechLanguage::Auto;
            self.preview.update(String::new(), String::new());
        }
    }
    pub fn enabled(&self) -> bool {
        self.enabled.load(Ordering::Acquire)
    }
    pub fn update_text(&mut self, text: String, tentative: String) {
        // A language switch first reports the label, before any new words.
        if !text.is_empty() || !tentative.is_empty() {
            self.preview.update(text, tentative);
        }
    }
    pub fn render(
        &self,
        width: Pixels,
        style: settings::TranscriptStyle,
        window: &Window,
        cx: &mut Context<Desktop>,
    ) -> Div {
        let listening = self.enabled() && !self.unavailable;
        let gap = 12.;
        let text_width = (width - px(pip::WIDTH + gap)).max(px(1.));
        preview_area()
            .items_center()
            .gap(px(gap))
            .when(!i18n::english(), |d| d.flex_row_reverse())
            .child(pip::recording(self.level, cx))
            .child(
                div()
                    .flex_1()
                    .min_w_0()
                    .h_full()
                    .flex()
                    .flex_col()
                    .pt(px(12.))
                    .gap(px(10.))
                    .child(status_line(
                        i18n::tr(if listening {
                            "در حال شنیدن"
                        } else {
                            "ضبط زنده"
                        })
                        .into(),
                        view::time(self.started.elapsed().as_secs_f32()),
                        palette().warning,
                    ))
                    .child(if self.unavailable {
                        hint(i18n::tr(
                            "پیش‌نمایش در دسترس نیست. پس از پایان ضبط، متن کامل نوشته می‌شود.",
                        ))
                    } else if !listening {
                        hint(i18n::tr("متن زنده خاموش است.")).child(
                            div()
                                .mt_1()
                                .flex()
                                .when(!i18n::english(), |d| d.flex_row_reverse())
                                .child(
                                    view::button("enable-live-text", i18n::tr("نمایش متن زنده"))
                                        .rounded_full()
                                        .bg(rgb(palette().raised))
                                        .py_1()
                                        .text_color(rgb(palette().accent))
                                        .on_click(cx.listener(|app, _, _, cx| {
                                            if let Err(e) = app.set_live_preview(true) {
                                                app.state = e.to_string();
                                            }
                                            cx.notify();
                                        })),
                                ),
                        )
                    } else {
                        self.preview.render(
                            text_width,
                            style,
                            window,
                            i18n::tr("صحبت کنید تا متن اینجا نمایش داده شود."),
                        )
                    }),
            )
    }
}

// One stable section for recording, saving and decoding. Text updates never
// change the document's scroll range or create a nested scroller.
pub const PREVIEW_HEIGHT: f32 = 132.;
fn preview_area() -> Div {
    div()
        .w_full()
        .h(px(PREVIEW_HEIGHT))
        .flex_none()
        .overflow_hidden()
        .flex()
        .border_t_1()
        .border_color(rgb(palette().line))
}

fn status_line(title: String, status: String, tint: u32) -> Div {
    div()
        .flex()
        .items_center()
        .gap_2()
        .text_sm()
        .line_height(px(22.))
        .when(!i18n::english(), |d| d.flex_row_reverse().text_right())
        .child(div().size(px(8.)).flex_none().rounded_full().bg(rgb(tint)))
        .child(div().flex_1().min_w_0().truncate().child(title))
        .child(
            div()
                .flex_none()
                .text_color(rgb(palette().muted))
                .child(status),
        )
}

pub fn preview_header(title: String, status: String, fraction: f32, tint: u32) -> Div {
    preview_area()
        .flex_col()
        .gap(px(8.))
        .pt(px(10.))
        .child(status_line(title, status, tint))
        .child(
            div()
                .w_full()
                .h(px(3.))
                .flex_none()
                .rounded_full()
                .bg(rgb(palette().line))
                .child(
                    div()
                        .h_full()
                        .rounded_full()
                        .bg(rgb(tint))
                        .w(relative(fraction.clamp(0., 1.))),
                ),
        )
}

#[derive(Default)]
pub struct PreviewText {
    text: String,
    stable: usize,
    layout: std::cell::RefCell<Option<PreviewLayout>>,
}
struct PreviewLayout {
    width: Pixels,
    style: settings::TranscriptStyle,
    rows: Vec<(SharedString, usize)>,
}

fn hint(text: &'static str) -> Div {
    div()
        .text_sm()
        .text_color(rgb(palette().muted))
        .when(!i18n::english(), |d| d.text_right())
        .child(text)
}

impl PreviewText {
    pub fn update(&mut self, mut fixed: String, tentative: String) {
        let stable = fixed.len();
        if !fixed.is_empty() && !tentative.is_empty() {
            fixed.push(' ');
        }
        fixed.push_str(&tentative);
        if self.text != fixed || self.stable != stable {
            self.text = fixed;
            self.stable = stable;
            self.layout.get_mut().take();
        }
    }

    pub fn render(
        &self,
        width: Pixels,
        style: settings::TranscriptStyle,
        window: &Window,
        placeholder: &'static str,
    ) -> Div {
        if self.text.is_empty() {
            return hint(placeholder);
        }
        let mut layout = self.layout.borrow_mut();
        if layout
            .as_ref()
            .is_none_or(|l| l.width != width || l.style != style)
        {
            let font = TextStyle {
                font_family: settings::PLEX.into(),
                font_weight: style.weight(),
                ..Default::default()
            };
            let count = ((PREVIEW_HEIGHT - 45.) / style.leading()).floor().max(1.) as usize;
            let lines = last_lines(&self.text, count, |candidate| {
                let run = font.to_run(candidate.len());
                window
                    .text_system()
                    .shape_line(candidate.to_owned().into(), px(style.size), &[run], None)
                    .width
                    <= width - px(2.)
            });
            let rows = lines
                .into_iter()
                .map(|range| {
                    let stable = self.stable.saturating_sub(range.start).min(range.len());
                    (SharedString::from(self.text[range].to_owned()), stable)
                })
                .collect();
            *layout = Some(PreviewLayout { width, style, rows });
        }
        let rows = &layout.as_ref().unwrap().rows;
        div()
            .flex()
            .flex_col()
            .font_family(settings::PLEX)
            .font_weight(style.weight())
            .text_size(px(style.size))
            .line_height(px(style.leading()))
            .children(rows.iter().map(|(line, stable)| {
                let len = line.len();
                let styled = StyledText::new(line.clone()).with_highlights(
                    (*stable < len).then_some((
                        *stable..len,
                        HighlightStyle {
                            color: Some(
                                rgb(palette().paper)
                                    .blend(rgb(palette().ink).opacity(0.55))
                                    .into(),
                            ),
                            ..Default::default()
                        },
                    )),
                );
                let rtl = is_rtl(line);
                div()
                    .w_full()
                    .whitespace_nowrap()
                    .overflow_hidden()
                    .when(rtl, |d| d.text_right())
                    .when(!rtl, |d| d.text_left())
                    .child(styled)
            }))
    }
}

pub fn is_rtl(text: &str) -> bool {
    text.chars()
        .find(|c| c.is_alphabetic())
        .map(|c| matches!(c, '\u{0600}'..='\u{08ff}'))
        .unwrap_or(!i18n::english())
}

// Wrap forward, so appending a word only changes the last line. Ranges refer
// to the original bytes so the tentative boundary survives wrapping and bidi.
fn last_lines(
    text: &str,
    count: usize,
    mut fits: impl FnMut(&str) -> bool,
) -> Vec<std::ops::Range<usize>> {
    let ends: Vec<_> = text.char_indices().map(|(i, c)| i + c.len_utf8()).collect();
    let mut lines = std::collections::VecDeque::with_capacity(count);
    let mut start = 0;
    while start < text.len() {
        let rest = text[start..].trim_start();
        if rest.is_empty() {
            break;
        }
        start = text.len() - rest.len();
        let candidates = &ends[ends.partition_point(|&end| end <= start)..];
        let mut probe = 32.min(candidates.len());
        while probe < candidates.len() && fits(&text[start..candidates[probe - 1]]) {
            probe = (probe * 2).min(candidates.len());
        }
        let limit = candidates[..probe].partition_point(|&end| fits(&text[start..end]));
        let mut end = candidates[limit.max(1) - 1] - start;
        if end < rest.len()
            && !rest[end..].starts_with(char::is_whitespace)
            && let Some(space) = rest[..end].rfind(char::is_whitespace)
        {
            end = space;
        }
        if lines.len() == count {
            lines.pop_front();
        }
        lines.push_back(start..start + rest[..end].trim_end().len());
        start += end;
    }
    lines.into()
}
#[cfg(test)]
mod tests {
    use super::{Capture, last_lines};
    use crate::{Arc, Engine, Mutex, Result, recognize};
    #[test]
    #[ignore = "uses the staged speech models"]
    fn speech_worker_can_retry_after_a_panic() {
        let worker: Arc<Mutex<Option<Engine>>> = Arc::default();
        let result: Result<()> = recognize(worker.clone(), |_| panic!("simulated decoder failure"));
        assert!(result.is_err());
        assert!(worker.lock().unwrap().is_none());
        recognize(worker, |_| Ok(())).unwrap();
    }

    #[test]
    fn idle_loopback_does_not_block_the_microphone() -> anyhow::Result<()> {
        use super::{Duration, Event, Live, SpeechLanguage};
        let dir = tempfile::tempdir()?;
        let path = dir.path().join("live.pcm");
        std::fs::write(&path, [])?;
        std::fs::write(
            path.with_extension("mic"),
            0.2_f32.to_le_bytes().repeat(16000),
        )?;
        let (events, rx) = async_channel::unbounded();
        let _live = Live::stream(
            path,
            false,
            SpeechLanguage::English,
            events,
            Default::default(),
        );
        let start = std::time::Instant::now();
        while start.elapsed() < Duration::from_secs(3) {
            if let Ok(Event::Level(_, level)) = rx.try_recv()
                && level > 0.
            {
                return Ok(());
            }
            std::thread::sleep(Duration::from_millis(10));
        }
        anyhow::bail!("microphone preview stalled during loopback silence")
    }

    #[test]
    #[ignore = "requires staged speech models and the local fixture"]
    fn preview_recovers_from_lag_and_streams_before_stop() -> anyhow::Result<()> {
        use super::{Duration, Event, Live, SpeechLanguage};
        use std::{io::Write, path::Path, time::Instant};

        let dir = tempfile::tempdir()?;
        let path = dir.path().join("live.pcm");
        let mut writer = std::fs::File::create(&path)?;
        // Simulate falling behind by more than eight seconds, with preview off.
        writer.write_all(&vec![0; 9 * 64_000])?;
        writer.write_all(&0.2_f32.to_le_bytes().repeat(2560))?;
        let (events, rx) = async_channel::unbounded();
        let mut live = Live::stream(
            path,
            false,
            SpeechLanguage::English,
            events,
            Default::default(),
        );
        let mut speech = Vec::new();
        super::audio::decode(
            Path::new("../../Packages/BobnevisKit/Tests/BobnevisKitTests/Fixtures/hello.wav"),
            |samples| {
                speech.extend(samples.iter().flat_map(|x| x.to_le_bytes()));
                true
            },
        )?;
        // Wait for metering to catch up before enabling text on the same stream.
        let start = Instant::now();
        loop {
            match rx.try_recv() {
                Ok(Event::Level(_, level)) if level > 0. => break,
                Ok(Event::Live(..)) => anyhow::bail!("unexpected preview while disabled"),
                _ => std::thread::sleep(Duration::from_millis(10)),
            }
            anyhow::ensure!(
                start.elapsed() < Duration::from_secs(3),
                "level meter stalled"
            );
        }
        live.set_enabled(true);
        writer.write_all(&speech)?;
        writer.write_all(&[0; 64_000])?;
        let start = Instant::now();
        while start.elapsed() < Duration::from_secs(8) {
            match rx.try_recv() {
                Ok(Event::Live(_, _, None)) => anyhow::bail!("preview stopped early"),
                Ok(Event::Live(id, lang, Some((stable, partial)))) => {
                    assert_eq!(id, live.started);
                    assert_eq!(lang, SpeechLanguage::English);
                    live.update_text(stable, partial);
                    if live.preview.text.to_lowercase().contains("hello") {
                        live.set_enabled(false);
                        assert!(live.preview.text.is_empty());
                        return Ok(());
                    }
                }
                Ok(_) => {}
                Err(_) => std::thread::sleep(Duration::from_millis(10)),
            }
        }
        anyhow::bail!("no live speech before Stop")
    }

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
        let wrap = |text: &'static str, width| {
            last_lines(text, 3, |s| s.chars().count() <= width)
                .into_iter()
                .map(|r| &text[r])
                .collect::<Vec<_>>()
        };
        assert_eq!(wrap(text, 100), [text]);
        assert_eq!(wrap(text, 6), ["سه", "چهار", "پنج شش"]);
        assert_eq!(
            wrap("One two three four five", 10),
            ["One two", "three four", "five"]
        );
        assert_eq!(wrap("abcdefgh", 3), ["abc", "def", "gh"]);
        assert!(super::is_rtl("۱۲۳ سلام"));
        assert!(!super::is_rtl("12. Hello"));
        let mut preview = super::PreviewText::default();
        preview.update("سلام".into(), "world".into());
        assert_eq!(&preview.text[preview.stable..], " world");
        preview.update("سلام world".into(), String::new());
        assert_eq!(preview.stable, preview.text.len());
    }
}
