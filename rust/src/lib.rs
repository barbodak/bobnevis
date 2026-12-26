pub mod audio;
pub mod document;
pub mod library;
pub mod people;
pub mod title;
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
        self.run(|emit| audio::decode(path, emit), progress)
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
        )
    }
    // A replayable source keeps memory bounded for long classes. The detection
    // pass stops at the first voiced chunk. Both decodes start at sample zero.
    fn run(
        &mut self,
        source: impl Fn(&mut dyn FnMut(&[f32]) -> bool) -> Result<usize>,
        mut progress: impl FnMut(f64, &[Word]),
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
        let language = detected.map(|v| v.0).unwrap_or_else(|| "fa".into());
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
