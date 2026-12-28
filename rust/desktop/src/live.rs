use super::*;
use std::fs::File;
use std::io::{BufReader, Read};
use std::sync::atomic::{AtomicBool, Ordering};
pub struct Live {
    pub started: std::time::Instant,
    pub text: String,
    pub level: f32,
    pub slower: bool,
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
        let state = Self {
            started,
            text: String::new(),
            level: 0.,
            slower: false,
            done: done.clone(),
        };
        let language = app.language.clone();
        let events = app.events.clone();
        let engine = app.engine.clone();
        // Keep the durability path independent. Stop preview if inference lags.
        std::thread::spawn(move || {
            let result = recognize(engine, |engine| {
                let mut primary = BufReader::new(File::open(&path)?);
                let mut mic = File::open(path.with_extension("mic"))
                    .ok()
                    .map(BufReader::new);
                let mut read = 0u64;
                let mut level = 0f32;
                let blocks = std::iter::from_fn(|| {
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
                            track.read_exact(&mut aux).ok()?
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
                engine.live(blocks, &language, |a, b| {
                    let _ = events.try_send(Event::Live(
                        started,
                        Some(format!("{} {}", timeline::tail(a), timeline::tail(b))),
                    ));
                })
            });
            if !done.load(Ordering::Acquire) {
                if let Err(e) = result {
                    eprintln!("Live preview: {e}")
                }
                let _ = events.try_send(Event::Live(started, None));
            }
        });
        state
    }
    pub fn render(&self) -> Div {
        div()
            .px_7()
            .py_3()
            .border_t_1()
            .border_color(rgb(palette().line))
            .flex()
            .flex_col()
            .gap_2()
            .child(
                div()
                    .flex()
                    .gap_1()
                    .items_center()
                    .children((0..22).map(|i| {
                        div().w(px(4.)).h(px(10.)).rounded_full().bg(rgb(
                            if (i as f32) < self.level * 22. {
                                palette().accent
                            } else {
                                palette().line
                            },
                        ))
                    })),
            )
            .when(self.slower, |d| {
                d.child(crate::i18n::tr("پس از پایان ضبط، متن کامل نوشته می‌شود."))
            })
            .children(
                timeline::preview_lines(&self.text, 52)
                    .into_iter()
                    .rev()
                    .take(3)
                    .collect::<Vec<_>>()
                    .into_iter()
                    .rev()
                    .map(|line| div().text_right().truncate().child(line)),
            )
    }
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
