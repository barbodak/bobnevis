// SpeakerKit and Bina share one idle queue. Changing sheets must not cancel
// another sheet's analysis or let its result change the sheet on screen.
use super::*;
use bobnevis_core::title::Suggestions;
use std::collections::{HashMap, VecDeque};
use std::time::{Duration, Instant};

#[derive(Clone, Copy, PartialEq, Debug)]
enum Job {
    Text(i64),
    #[cfg(target_os = "macos")]
    Speakers(i64),
}

#[derive(Default)]
pub struct Background {
    queue: VecDeque<Job>,
    running: Option<Job>,
    changed: Option<Instant>,
    pub suggestions: HashMap<i64, Suggestions>,
    // Only an explicit menu choice can replace an existing title.
    pub requested_titles: HashMap<i64, String>,
    pub title_flash: Option<(i64, Instant)>,
}

impl Background {
    fn prioritize(&mut self, job: Job) {
        self.queue.retain(|v| *v != job);
        self.queue.push_front(job);
    }

    pub fn request(&mut self, sheet: i64) {
        let job = Job::Text(sheet);
        if !self.suggestions.contains_key(&sheet) && self.running != Some(job) {
            self.prioritize(job);
        }
    }

    pub fn edited(&mut self, sheet: i64) {
        self.changed = Some(Instant::now());
        self.suggestions.remove(&sheet);
        // Keep the new request even when this sheet is already running. A
        // pending copy also tells the worker to discard its stale result.
        self.prioritize(Job::Text(sheet));
    }

    fn next(&mut self, busy: bool) -> Option<Job> {
        if busy
            || self.running.is_some()
            || self
                .changed
                .is_some_and(|at| at.elapsed() < Duration::from_millis(1400))
        {
            return None;
        }
        self.running = self.queue.pop_front();
        self.running
    }

    fn finished(&mut self, job: Job) -> bool {
        self.running = None;
        !self.queue.contains(&job)
    }

    #[cfg(target_os = "macos")]
    pub fn detecting(&self, id: i64) -> bool {
        self.running == Some(Job::Speakers(id))
    }
}

impl Desktop {
    #[cfg(target_os = "macos")]
    pub fn queue_speakers(&mut self, sheet: i64) {
        for entry in self.history.iter().filter(|e| e.sheet == sheet) {
            if !entry.archived
                && !entry.path.as_os_str().is_empty()
                && !self.background.detecting(entry.id)
                && matches!(self.db.section_features(entry.id), Ok((true, false, _)))
            {
                self.background.prioritize(Job::Speakers(entry.id));
            }
        }
    }

    pub fn start_background(&mut self, cx: &mut Context<Self>) {
        for sheet in self.db.pending_audio_titles().unwrap_or_default() {
            self.background.request(sheet);
        }
        if let Some(e) = &self.current {
            self.background.request(e.sheet);
        }
        #[cfg(target_os = "macos")]
        if std::env::var_os("BOBNEVIS_PREVIEW").is_none() {
            for id in self.db.missing_speakers().unwrap_or_default() {
                self.background.queue.push_back(Job::Speakers(id));
            }
        }
        cx.spawn(async move |this, cx| {
            loop {
                cx.background_executor()
                    .timer(Duration::from_millis(750))
                    .await;
                if this.update(cx, |s, cx| s.run_if_idle(cx)).is_err() {
                    break;
                }
            }
        })
        .detach();
    }

    fn run_if_idle(&mut self, cx: &mut Context<Self>) {
        let busy = self.in_progress()
            || !self.queue.is_empty()
            || !self.resume.is_empty()
            || self.capture.is_some()
            || self
                .player
                .as_ref()
                .is_some_and(|p| !p.paused || p.preparing);
        let Some(job) = self.background.next(busy) else {
            return;
        };
        let root = self.root.clone();
        let tx = self.events.clone();
        match job {
            Job::Text(sheet) => {
                if !self.history.iter().any(|e| e.id == sheet) {
                    self.background.finished(job);
                    return;
                }
                std::thread::spawn(move || {
                    let result = Library::sheet_suggestions(&root.join("library.sqlite"), sheet);
                    let _ = tx.send_blocking(Event::Suggestions(sheet, result));
                });
            }
            #[cfg(target_os = "macos")]
            Job::Speakers(id) => {
                let Some(entry) = self.history.iter().find(|e| e.id == id && !e.archived) else {
                    self.background.finished(job);
                    return;
                };
                if !matches!(self.db.section_features(id), Ok((true, false, _))) {
                    self.background.finished(job);
                    return;
                }
                let path = entry.path.clone();
                std::thread::spawn(move || {
                    let result = (|| {
                        anyhow::ensure!(path.is_file(), "Audio unavailable");
                        let detection = people::detect(&path, &root.join("speakers"))?;
                        let mut db = Library::open(&root.join("library.sqlite"))?;
                        db.save_missing_detection(id, &path, detection)
                    })();
                    let _ = tx.send_blocking(Event::Detected(id, result));
                });
                cx.notify();
            }
        }
    }

    pub fn rename_sheet(&mut self, sheet: i64, title: &str) -> Result<()> {
        self.db.rename(sheet, title)?;
        self.background.requested_titles.remove(&sheet);
        self.display_title(sheet, title, false)
    }

    pub fn generate_title(&mut self, sheet: i64) -> Result<()> {
        let Some(entry) = self.history.iter().find(|e| e.id == sheet) else {
            return Ok(());
        };
        if let Some(cached) = self.background.suggestions.get(&sheet) {
            return self.apply_generated_title(sheet, cached.title.clone().as_deref());
        }
        self.background
            .requested_titles
            .insert(sheet, entry.title.clone());
        self.background.request(sheet);
        Ok(())
    }

    fn apply_generated_title(&mut self, sheet: i64, title: Option<&str>) -> Result<()> {
        let Some(title) = title else {
            self.state = if i18n::english() {
                "There isn't enough text to generate a title."
            } else {
                "برای ساخت عنوان، متن بیشتری لازم است."
            }
            .into();
            return Ok(());
        };
        self.db.rename(sheet, title)?;
        self.display_title(sheet, title, true)?;
        self.background.title_flash = Some((sheet, Instant::now()));
        Ok(())
    }

    fn display_title(&mut self, sheet: i64, title: &str, animate: bool) -> Result<()> {
        #[cfg(not(target_os = "macos"))]
        let _ = animate;
        for e in self.history.iter_mut().filter(|e| e.sheet == sheet) {
            e.title = title.into();
        }
        if let Some(e) = self.current.as_mut().filter(|e| e.sheet == sheet) {
            e.title = title.into();
            #[cfg(target_os = "macos")]
            if let Some(editor) = &self.editor {
                editor.set_title(title, animate)?;
            }
        }
        Ok(())
    }

    pub fn suggestions_ready(&mut self, sheet: i64, result: Result<Suggestions>) -> Result<()> {
        if !self.background.finished(Job::Text(sheet)) {
            return Ok(());
        }
        let requested = self.background.requested_titles.remove(&sheet);
        let Some(entry) = self.history.iter().find(|e| e.id == sheet) else {
            return Ok(());
        };
        let explicit = requested.as_ref() == Some(&entry.title);
        let suggestions = match result {
            Ok(values) => values,
            Err(_) if explicit => return self.apply_generated_title(sheet, None),
            Err(_) => return Ok(()),
        };
        let title = suggestions.title.as_deref();
        if explicit {
            self.apply_generated_title(sheet, title)?;
        } else if self.db.finish_audio_title(sheet, title)?
            && let Some(title) = title
        {
            self.display_title(sheet, title, false)?;
        }
        self.background.suggestions.insert(sheet, suggestions);
        Ok(())
    }

    #[cfg(target_os = "macos")]
    pub fn speakers_ready(&mut self, id: i64, result: Result<()>) -> Result<()> {
        self.background.finished(Job::Speakers(id));
        let Some(active) = &self.current else {
            return Ok(());
        };
        let Some(entry) = self
            .history
            .iter()
            .find(|e| e.id == id && e.sheet == active.sheet)
        else {
            return Ok(());
        };
        if let Err(error) = result {
            if self.tools.show {
                return Err(error);
            }
            return Ok(());
        }
        let entry = entry.clone();
        let current = active.id == id;
        self.reload_people()?;
        if let Some(editor) = &mut self.editor {
            if current {
                editor.detected(id, &self.tools.slots, &self.doc);
            } else {
                let t = self.db.load(&entry)?;
                editor.detected(id, &self.db.word_slots(id)?, &self.db.document(id, &t)?);
            }
            if self.tools.show {
                self.refresh_badges(Some(id))?;
            }
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::{Background, Job};
    #[test]
    fn idle_queue_serializes_and_discards_outdated_work() {
        let mut b = Background::default();
        b.request(4);
        b.request(4);
        assert!(b.next(true).is_none());
        assert_eq!(b.next(false), Some(Job::Text(4)));
        b.request(5);
        assert!(b.next(false).is_none());
        b.edited(4);
        assert!(!b.finished(Job::Text(4)));
        assert!(b.next(false).is_none());
        b.changed = None;
        assert_eq!(b.next(false), Some(Job::Text(4)));
        assert!(b.finished(Job::Text(4)));
        assert_eq!(b.next(false), Some(Job::Text(5)));
        assert!(b.finished(Job::Text(5)));
        assert!(b.next(false).is_none());
    }
}
