pub mod audio;
mod captions;
pub mod document;
pub mod library;
pub mod people;
pub mod title;
pub mod writing;
use anyhow::{Context, Result, anyhow, ensure};
use flate2::read::GzDecoder;
use std::{
    fs::File,
    io::Read,
    path::{Path, PathBuf},
};
pub use tinyasr::Word;
use tinyasr::{Files, Models, Transcription, lid};

pub struct Engine {
    directory: PathBuf,
    detector: lid::Model,
    vad: Vec<u8>,
    recognizer: Option<(String, Models)>,
}
#[derive(Debug)]
pub struct Transcript {
    pub language: String,
    pub words: Vec<Word>,
    pub duration: f64,
}
impl Transcript {
    pub fn text(&self) -> String {
        let mut text = String::new();
        for word in &self.words {
            if !word.join && !text.is_empty() {
                text.push(' ')
            }
            text.push_str(&word.text);
        }
        text
    }
    /// Keep a visual anchor through silence, independent of subtitle timings.
    pub fn marker_word(&self, seconds: f32) -> Option<usize> {
        if self.words.is_empty() || !seconds.is_finite() || seconds < 0. {
            return None;
        }
        let started = self.words.partition_point(|w| w.start <= seconds);
        Some(started.saturating_sub(1))
    }

    /// Mixed tracks can be displayed in a different order from their timestamps.
    /// Prefer a still-speaking track during overlap, then hold the latest start.
    pub fn ordered_marker_word(&self, seconds: f32, order: &[usize]) -> Option<usize> {
        if order.is_empty() {
            return self.marker_word(seconds);
        }
        if !seconds.is_finite() || seconds < 0. {
            return None;
        }
        let started = order.partition_point(|&i| self.words[i].start <= seconds);
        order[..started]
            .iter()
            .rev()
            .take(16)
            .find(|&&i| self.words[i].end > seconds)
            .copied()
            .or_else(|| order.get(started.saturating_sub(1)).copied())
    }
    pub fn active_word(&self, seconds: f32) -> Option<usize> {
        let index = self
            .words
            .partition_point(|w| w.start <= seconds)
            .checked_sub(1)?;
        (seconds < self.words[index].end).then_some(index)
    }
}
pub fn models_dir() -> PathBuf {
    if let Some(dir) = std::env::var_os("BOBNEVIS_MODELS") {
        return dir.into();
    }
    if let Ok(exe) = std::env::current_exe() {
        let folder = exe.parent().unwrap();
        for path in [folder.join("../Resources/models"), folder.join("models")] {
            if path.is_dir() {
                return path;
            }
        }
    }
    Path::new(env!("CARGO_MANIFEST_DIR")).join("models")
}
fn read(dir: &Path, name: &str) -> Result<Vec<u8>> {
    let file = File::open(dir.join(name))
        .with_context(|| format!("Missing {name}. Run prepare.sh before building."))?;
    let mut bytes = Vec::new();
    GzDecoder::new(file)
        .take(64 * 1024 * 1024 + 1)
        .read_to_end(&mut bytes)?;
    ensure!(
        bytes.len() <= 64 * 1024 * 1024,
        "Unexpected model size for {name}"
    );
    Ok(bytes)
}
impl Engine {
    pub fn load(directory: PathBuf) -> Result<Self> {
        let vad = read(&directory, "silero_vad.onnx.gz")?;
        let mut detector =
            lid::Model::from_bytes(&read(&directory, "tinylid.bin.gz")?).map_err(|e| anyhow!(e))?;
        detector.set_vad(&vad).map_err(|e| anyhow!(e))?;
        detector.set_threads(3);
        Ok(Self {
            directory,
            detector,
            vad,
            recognizer: None,
        })
    }
    fn model(&mut self, lang: &str) -> Result<&Models> {
        if self
            .recognizer
            .as_ref()
            .is_none_or(|(code, _)| code != lang)
        {
            let name = match lang {
                "fa" => "fa.tzf.gz",
                "en" => "en-fa.tzf.gz",
                _ => anyhow::bail!("Unsupported language"),
            };
            let asr = read(&self.directory, name)?;
            let mut model = Models::load(Files {
                asr: &asr,
                vad: &self.vad,
            })
            .map_err(|e| anyhow!(e))?;
            model.set_threads(3);
            self.recognizer = Some((lang.to_owned(), model));
        }
        Ok(&self.recognizer.as_ref().unwrap().1)
    }
    pub fn file(&mut self, path: &Path) -> Result<Transcript> {
        self.file_progress(path, |_, _| {})
    }
    pub fn file_progress(
        &mut self,
        path: &Path,
        progress: impl FnMut(f64, &[Word]),
    ) -> Result<Transcript> {
        self.file_language(path, "auto", progress)
    }
    pub fn file_language(
        &mut self,
        path: &Path,
        language: &str,
        progress: impl FnMut(f64, &[Word]),
    ) -> Result<Transcript> {
        self.run(|emit| audio::decode(path, emit), progress, language)
    }
    pub fn raw_track(
        &mut self,
        path: &Path,
        language: &str,
        progress: impl FnMut(f64, &[Word]),
    ) -> Result<Transcript> {
        self.run(
            |emit| {
                let mut file = File::open(path)?;
                let mut left = file.metadata()?.len() / 4;
                let mut bytes = vec![0; 320000];
                let mut count = 0;
                while left > 0 {
                    let n = left.min(80000) as usize;
                    file.read_exact(&mut bytes[..n * 4])?;
                    let block: Vec<_> = bytes[..n * 4]
                        .chunks_exact(4)
                        .map(|p| f32::from_le_bytes(p.try_into().unwrap()))
                        .collect();
                    count += n;
                    left -= n as u64;
                    if !emit(&block) {
                        break;
                    }
                }
                Ok(count)
            },
            progress,
            language,
        )
    }
    /// Accept 16 kHz microphone blocks. The caller ends the session by closing
    /// the iterator. Partial hypotheses belong to the HUD only.
    pub fn live(
        &mut self,
        blocks: impl IntoIterator<Item = Vec<f32>>,
        language: &str,
        mut preview: impl FnMut(&[Word], &[Word]),
    ) -> Result<String> {
        use tinyasr::{Event, Session};
        let mut blocks = blocks.into_iter();
        let mut lead = Vec::new();
        let mut next_probe = 24000;
        let lang = if matches!(language, "fa" | "en") {
            language.to_owned()
        } else {
            loop {
                let more = if let Some(chunk) = blocks.next() {
                    lead.extend(chunk);
                    true
                } else {
                    false
                };
                if more && lead.len() < next_probe {
                    continue;
                }
                if lead.is_empty() {
                    return Ok(String::new());
                }
                let recent = &lead[lead.len().saturating_sub(80000)..];
                if let Some((code, _)) = self.detector.detect(recent, &["fa", "en"]) {
                    break code;
                }
                if !more {
                    break "fa".to_owned();
                }
                if lead.len() > 80000 {
                    lead.drain(..lead.len() - 80000);
                }
                next_probe = lead.len() + 16000;
            }
        };
        let model = self.model(&lang)?;
        let mut session = Session::new(model, &lang, Default::default()).map_err(|e| anyhow!(e))?;
        let mut final_words = Vec::new();
        let mut partial = Vec::new();
        let mut accept = |batch: Vec<Event>| {
            if batch.is_empty() {
                return;
            }
            for event in batch {
                match event {
                    Event::Commit(words) => {
                        final_words.extend(words);
                        partial.clear();
                    }
                    Event::Replace(words) => {
                        final_words = words;
                        partial.clear();
                    }
                    Event::Partial { mut open, tail } => {
                        open.extend(tail);
                        partial = open;
                    }
                    Event::Eou { .. } => {}
                }
            }
            preview(&final_words, &partial);
        };
        for block in std::iter::once(lead).chain(blocks) {
            for chunk in block.chunks(4000) {
                accept(session.push(chunk))
            }
        }
        accept(session.finish());
        Ok(Transcript {
            language: lang,
            words: final_words,
            duration: 0.,
        }
        .text())
    }
    pub fn dictation(&mut self, audio: &[f32]) -> Result<Transcript> {
        self.run(
            |emit| {
                for chunk in audio.chunks(80000) {
                    if !emit(chunk) {
                        break;
                    }
                }
                Ok(audio.len())
            },
            |_, _| {},
            "auto",
        )
    }
    // A replayable source keeps memory bounded for long classes. The detection
    // pass stops at the first voiced chunk. Both decodes start at sample zero.
    fn run(
        &mut self,
        source: impl Fn(&mut dyn FnMut(&[f32]) -> bool) -> Result<usize>,
        mut progress: impl FnMut(f64, &[Word]),
        language_hint: &str,
    ) -> Result<Transcript> {
        let mut detected = None;
        let mut peak = 0f32;
        source(&mut |chunk| {
            for v in chunk {
                peak = peak.max(v.abs());
            }
            detected = self.detector.detect(chunk, &["fa", "en"]);
            detected.is_none()
        })?;
        ensure!(
            peak > 0.0001,
            "The recording is silent. Check the selected audio source."
        );
        let voiced = detected.is_some();
        let language = if matches!(language_hint, "fa" | "en") {
            language_hint.to_owned()
        } else {
            detected.map(|v| v.0).unwrap_or_else(|| "fa".into())
        };
        let models = self.model(&language)?;
        for beam in [tinyasr::DEFAULT_BEAM, 1] {
            let mut decoder =
                Transcription::new(models, &language, beam).map_err(|e| anyhow!(e))?;
            let mut words = vec![];
            let mut processed = 0;
            let count = source(&mut |chunk| {
                decoder.push(chunk);
                words.extend(decoder.by_ref().flatten());
                processed += chunk.len();
                progress(processed as f64 / 16000., &words);
                true
            })?;
            decoder.finish();
            words.extend(decoder.flatten());
            let duration = count as f64 / 16000.;
            if !words.is_empty() {
                for w in &mut words {
                    w.start = w.start.clamp(0., duration as f32);
                    w.end = w.end.clamp(w.start, duration as f32);
                }
                return Ok(Transcript {
                    language,
                    words,
                    duration,
                });
            }
            if !voiced {
                break;
            }
        }
        anyhow::bail!("Audio detected, but TinyASR could not transcribe it.")
    }
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    #[ignore = "requires staged speech models and the local fixture"]
    fn dictated_words_are_finalized_once() {
        let path = Path::new("../Packages/BobnevisKit/Tests/BobnevisKitTests/Fixtures/hello.wav");
        let mut engine = Engine::load(models_dir()).unwrap();
        let mut blocks = Vec::new();
        audio::decode(path, |samples| {
            blocks.extend(samples.chunks(2400).map(|p| p.to_vec()));
            true
        })
        .unwrap();
        let mut saw_preview = false;
        let text = engine
            .live(blocks, "auto", |stable, partial| {
                saw_preview |= !stable.is_empty() || !partial.is_empty()
            })
            .unwrap();
        assert!(
            saw_preview && text.to_lowercase().contains("hello"),
            "{text}"
        );
        assert!(
            engine
                .live([vec![0.; 32000]], "fa", |_, _| {})
                .unwrap()
                .is_empty()
        );
    }
    #[test]
    fn timing() {
        let t = Transcript {
            language: "en".into(),
            duration: 3.,
            words: vec![
                Word {
                    start: 0.,
                    end: 1.,
                    text: "One".into(),
                    join: false,
                },
                Word {
                    start: 2.,
                    end: 3.,
                    text: "two".into(),
                    join: false,
                },
            ],
        };
        assert_eq!(t.text(), "One two");
        assert_eq!(t.active_word(1.5), None);
        assert_eq!(t.active_word(2.), Some(1));
        let mut t = t;
        t.duration = 20.;
        t.words[0].start = 0.5;
        t.words[1].start = 12.;
        t.words[1].end = 13.;
        assert_eq!(t.marker_word(-0.2), None);
        assert_eq!(t.active_word(8.), None);
        for (time, word) in [(0., 0), (1., 0), (11.99, 0), (12., 1), (20., 1), (8., 0)] {
            assert_eq!(t.ordered_marker_word(time, &[]), Some(word));
        }
        t.words.swap(0, 1);
        for (time, word) in [(0., 1), (8., 1), (12., 0), (20., 0), (1., 1)] {
            assert_eq!(t.ordered_marker_word(time, &[1, 0]), Some(word));
        }
        t.words[1].end = 15.;
        assert_eq!(t.ordered_marker_word(14., &[1, 0]), Some(1));
        t.words.clear();
        assert_eq!(t.marker_word(0.), None);
    }
    #[test]
    #[ignore = "requires staged speech models and the local fixture"]
    fn native() {
        let mut e = Engine::load(models_dir()).unwrap();
        let t = e
            .file(Path::new(
                "../Packages/BobnevisKit/Tests/BobnevisKitTests/Fixtures/hello.wav",
            ))
            .unwrap();
        assert_eq!(t.language, "en");
        assert!(t.text().to_lowercase().contains("hello"));
        assert!(t.words.windows(2).all(|p| p[0].start <= p[1].start));
        assert!(
            e.dictation(&[0.; 32000])
                .unwrap_err()
                .to_string()
                .contains("silent")
        );
    }
}
