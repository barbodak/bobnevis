pub mod audio;
mod captions;
pub mod document;
pub mod echo;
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

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum SpeechLanguage {
    #[default]
    Auto,
    English,
    Persian,
}

impl SpeechLanguage {
    pub fn from_code(code: &str) -> Self {
        match code {
            "en" => Self::English,
            "fa" => Self::Persian,
            _ => Self::Auto,
        }
    }

    pub fn code(self) -> &'static str {
        match self {
            Self::Auto => "auto",
            Self::English => "en",
            Self::Persian => "fa",
        }
    }
}

// One ordered stream keeps user choices at the correct point in the audio,
// even when the recognizer is still processing an earlier block.
pub enum DictationInput {
    Audio(Vec<f32>),
    Pause,
    Select(SpeechLanguage),
}

pub struct Engine {
    directory: PathBuf,
    detector: lid::Model,
    vad: Vec<u8>,
    recognizer: Option<(String, Models, usize)>,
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
    fn model(&mut self, lang: &str, threads: usize) -> Result<(&Models, &lid::Model)> {
        if self
            .recognizer
            .as_ref()
            .is_none_or(|(code, _, _)| code != lang)
        {
            let name = match lang {
                "fa" => "fa.tzf.gz",
                "en" => "en-fa.tzf.gz",
                _ => anyhow::bail!("Unsupported language"),
            };
            let asr = read(&self.directory, name)?;
            let model = Models::load(Files {
                asr: &asr,
                vad: &self.vad,
            })
            .map_err(|e| anyhow!(e))?;
            self.recognizer = Some((lang.to_owned(), model, 1));
        }
        let (_, model, active) = self.recognizer.as_mut().unwrap();
        if *active != threads {
            model.set_threads(threads);
            *active = threads;
        }
        Ok((model, &self.detector))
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
        self.run(|emit| audio::decode(path, emit), progress, language, false)
    }

    /// Keep a finished recording as a playable section even if it has no speech.
    /// Decoding, model and empty-stream errors must still reach recovery.
    pub fn recording_language(
        &mut self,
        path: &Path,
        language: &str,
        progress: impl FnMut(f64, &[Word]),
    ) -> Result<Transcript> {
        self.run(|emit| audio::decode(path, emit), progress, language, true)
    }
    pub fn raw_track(
        &mut self,
        path: &Path,
        language: &str,
        progress: impl FnMut(f64, &[Word]),
    ) -> Result<Transcript> {
        self.track(path, None, language, progress)
    }
    pub fn microphone_track(
        &mut self,
        path: &Path,
        system: &Path,
        language: &str,
        progress: impl FnMut(f64, &[Word]),
    ) -> Result<Transcript> {
        self.track(path, Some(system), language, progress)
    }
    fn track(
        &mut self,
        path: &Path,
        system: Option<&Path>,
        language: &str,
        progress: impl FnMut(f64, &[Word]),
    ) -> Result<Transcript> {
        // A loopback device may supply no buffers at all during silence.
        if File::open(path)?.metadata()?.len() == 0 {
            return Ok(finished_transcript(language, vec![], 0));
        }
        self.run(
            |emit| {
                let mut reference = system.map(File::open).transpose()?;
                let mut reference_left = reference
                    .as_ref()
                    .map(|f| f.metadata())
                    .transpose()?
                    .map_or(0, |m| m.len() / 4);
                let mut echo = echo::EchoGuard::default();
                let mut ref_block = Vec::new();
                let mut file = File::open(path)?;
                let mut left = file.metadata()?.len() / 4;
                let mut bytes = vec![0; echo::FRAME_BYTES * 32];
                let mut count = 0;
                while left > 0 {
                    let n = left.min((bytes.len() / 4) as u64) as usize;
                    file.read_exact(&mut bytes[..n * 4])?;
                    if let Some(track) = &mut reference {
                        let count = reference_left.min(n as u64);
                        reference_left -= count;
                        ref_block.resize(n * 4, 0);
                        ref_block[count as usize * 4..].fill(0);
                        track.read_exact(&mut ref_block[..count as usize * 4])?;
                        echo.clean(&ref_block, &mut bytes[..n * 4]);
                    }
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
            true,
        )
    }
    /// Accept 16 kHz microphone blocks. The caller ends the session by closing
    /// the iterator. Partial hypotheses belong to the HUD only.
    pub fn live(
        &mut self,
        blocks: impl IntoIterator<Item = Vec<f32>>,
        language: &str,
        preview: impl FnMut(&[Word], &[Word]),
    ) -> Result<String> {
        let mut preview = preview;
        self.live_interactive(
            blocks.into_iter().map(DictationInput::Audio),
            SpeechLanguage::from_code(language),
            |_, stable, partial| preview(stable, partial),
        )
    }

    /// Recheck the language between phrases and during continuous speech.
    /// Manual choices are ordered with the audio and disable both checks.
    pub fn live_interactive(
        &mut self,
        input: impl IntoIterator<Item = DictationInput>,
        mut mode: SpeechLanguage,
        mut preview: impl FnMut(SpeechLanguage, &[Word], &[Word]),
    ) -> Result<String> {
        let mut input = input.into_iter().peekable();
        let mut words = Vec::new();
        let mut replay = None;
        while replay.is_some() || input.peek().is_some() {
            self.stream_part(
                &mut input,
                &mut mode,
                false,
                &mut words,
                &mut preview,
                &mut replay,
            )?;
        }
        Ok(Transcript {
            language: mode.code().into(),
            words,
            duration: 0.,
        }
        .text())
    }

    /// Recording owns the full audio. Only the most recent words are needed here.
    pub fn preview(
        &mut self,
        blocks: impl IntoIterator<Item = Vec<f32>>,
        language: &str,
        mut preview: impl FnMut(&[Word], &[Word]),
    ) -> Result<()> {
        self.preview_interactive(
            blocks.into_iter().map(DictationInput::Audio),
            SpeechLanguage::from_code(language),
            |_, stable, partial| preview(stable, partial),
        )
    }

    /// Keep a single-threaded preview decoder separate from the saved audio.
    pub fn preview_interactive(
        &mut self,
        input: impl IntoIterator<Item = DictationInput>,
        mut mode: SpeechLanguage,
        mut preview: impl FnMut(SpeechLanguage, &[Word], &[Word]),
    ) -> Result<()> {
        let mut input = input.into_iter().peekable();
        let mut replay = None;
        while replay.is_some() || input.peek().is_some() {
            self.stream_part(
                &mut input,
                &mut mode,
                true,
                &mut Vec::new(),
                &mut preview,
                &mut replay,
            )?;
        }
        Ok(())
    }

    fn stream_part(
        &mut self,
        input: &mut impl Iterator<Item = DictationInput>,
        mode: &mut SpeechLanguage,
        low_cpu: bool,
        final_words: &mut Vec<Word>,
        preview: &mut impl FnMut(SpeechLanguage, &[Word], &[Word]),
        replay: &mut Option<(SpeechLanguage, Vec<f32>)>,
    ) -> Result<()> {
        use DictationInput::{Audio, Pause, Select};
        use SpeechLanguage::Auto;
        use tinyasr::{Event, Session};
        let mut lead = Vec::new();
        let mut next_probe = 24000;
        let mut ended = false;
        let mut paused = false;
        let (lang, indicated) = if let Some((language, samples)) = replay.take() {
            lead = samples;
            (language, language)
        } else {
            loop {
                match input.next() {
                    Some(Select(language)) => *mode = language,
                    Some(Audio(chunk)) => lead.extend(chunk),
                    Some(Pause) if *mode != Auto => continue,
                    Some(Pause) => {
                        paused = true;
                        ended = true;
                    }
                    None => ended = true,
                }
                if lead.is_empty() {
                    if ended {
                        return Ok(());
                    }
                    continue;
                }
                if *mode != Auto {
                    break (*mode, *mode);
                }
                if !ended && lead.len() < next_probe {
                    continue;
                }
                let recent = &lead[lead.len().saturating_sub(80000)..];
                if let Some((code, confidence)) = self.detector.detect(recent, &["fa", "en"]) {
                    let best = SpeechLanguage::from_code(&code);
                    // TinyLID always picks one candidate, even for unsupported speech.
                    // Give a weak result more context before starting the decoder.
                    if confidence >= 0.1 {
                        break (best, best);
                    }
                    if ended || recent.len() >= 40000 {
                        break (best, Auto);
                    }
                } else if ended {
                    if !lead.iter().any(|sample| sample.abs() > 0.0001) {
                        return Ok(());
                    }
                    // Preserve short utterances missed by VAD without indicating a match.
                    break (SpeechLanguage::Persian, Auto);
                }
                if lead.len() > 80000 {
                    lead.drain(..lead.len() - 80000);
                }
                next_probe = lead.len() + 16000;
            }
        };
        preview(indicated, final_words, &[]);
        let (model, detector) = self.model(lang.code(), if low_cpu { 1 } else { 3 })?;
        let options = tinyasr::Options {
            low_cpu,
            ..Default::default()
        };
        let mut session = Session::new(model, lang.code(), options).map_err(|e| anyhow!(e))?;
        let committed_before = final_words.len();
        let mut partial = Vec::new();
        let mut last_indicated = indicated;
        let mut accept = |batch: Vec<Event>, indicated| {
            if batch.is_empty() && last_indicated == indicated {
                return;
            }
            last_indicated = indicated;
            for event in batch {
                match event {
                    Event::Commit(words) => {
                        final_words.extend(words);
                        partial.clear();
                    }
                    Event::Replace(words) => {
                        final_words.truncate(committed_before);
                        final_words.extend(words);
                        partial.clear();
                    }
                    Event::Partial { mut open, tail } => {
                        open.extend(tail);
                        partial = open;
                    }
                    Event::Eou { .. } => {}
                }
            }
            if low_cpu && final_words.len() > 512 {
                final_words.drain(..final_words.len() - 512);
            }
            preview(indicated, final_words, &partial);
        };
        let mut push = |block: &[f32], indicated| {
            for chunk in block.chunks(4000) {
                accept(session.push(chunk), indicated);
            }
        };
        push(&lead, indicated);
        let mut indicated = indicated;
        let mut fed = lead.len();
        const WINDOW: usize = 38400; // 2.4 s at 16 kHz
        const STEP: usize = 12800; // 800 ms
        let mut check_at = fed + STEP;
        if !ended {
            for item in input {
                match item {
                    Audio(block) if *mode != Auto => push(&block, indicated),
                    Audio(block) => {
                        lead.extend_from_slice(&block);
                        fed += block.len();
                        if fed < check_at || lead.len() < WINDOW {
                            push(&block, indicated);
                            continue;
                        }
                        lead.drain(..lead.len() - WINDOW);
                        check_at = fed + STEP;
                        // Require a stronger match to change decoders than to
                        // identify a new phrase. Uncertain speech has no badge.
                        indicated = Auto;
                        if let Some((code, confidence)) = detector.detect(&lead, &["fa", "en"]) {
                            let language = SpeechLanguage::from_code(&code);
                            if language != lang && confidence >= 0.25 {
                                if block.len() > WINDOW {
                                    push(&block[..block.len() - WINDOW], lang);
                                }
                                *replay = Some((language, lead));
                                break;
                            }
                            if language == lang && confidence >= 0.1 {
                                indicated = lang;
                            }
                        }
                        push(&block, indicated);
                    }
                    Pause if *mode == Auto => {
                        paused = true;
                        break;
                    }
                    Pause => (),
                    Select(language) => {
                        *mode = language;
                        if language != lang {
                            break;
                        }
                    }
                }
            }
        }
        if !low_cpu {
            accept(session.finish(), indicated);
            if let Some((_, samples)) = replay.as_ref() {
                // Words are timed from this decoder's start. Re-decode the switch
                // window in the new language without keeping two copies of it.
                let boundary = (fed - samples.len()) as f32 / 16000.;
                let keep = final_words[committed_before..]
                    .partition_point(|word| (word.start + word.end) * 0.5 < boundary);
                final_words.truncate(committed_before + keep);
            }
        }
        if paused {
            preview(Auto, final_words, &[]);
        }
        Ok(())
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
            false,
        )
    }
    // A replayable source keeps memory bounded for long classes. Each attempt
    // starts at sample zero. Never persist the (possibly truncated) UI preview.
    fn run(
        &mut self,
        source: impl Fn(&mut dyn FnMut(&[f32]) -> bool) -> Result<usize>,
        mut progress: impl FnMut(f64, &[Word]),
        language_hint: &str,
        keep_unvoiced: bool,
    ) -> Result<Transcript> {
        let mut detected = None;
        let mut peak = 0f32;
        let mut tail = Vec::new();
        let samples = source(&mut |chunk| {
            for v in chunk {
                peak = peak.max(v.abs());
            }
            detected = self.detector.detect(chunk, &["fa", "en"]);
            if detected.is_none() && !tail.is_empty() {
                // A short word can straddle two independent detector windows.
                tail.extend_from_slice(&chunk[..chunk.len().min(8000)]);
                detected = self.detector.detect(&tail, &["fa", "en"]);
            }
            tail.clear();
            tail.extend_from_slice(&chunk[chunk.len().saturating_sub(8000)..]);
            detected.is_none()
        })?;
        if keep_unvoiced && samples > 0 && peak <= 0.0001 {
            return Ok(Transcript {
                language: language_hint.into(),
                words: vec![],
                duration: samples as f64 / 16000.,
            });
        }
        ensure!(
            peak > 0.0001,
            "The recording is silent. Check the selected audio source."
        );
        let voiced = detected.is_some();
        let automatic = !matches!(language_hint, "fa" | "en");
        let first = if automatic {
            detected.as_ref().map_or("fa", |v| v.0.as_str())
        } else {
            language_hint
        };
        // TinyLID can miss a short phrase entirely or choose the wrong model.
        // Try the other model only on an empty result in automatic mode.
        let other = automatic.then_some(if first == "fa" { "en" } else { "fa" });
        let mut length = 0;
        for language in std::iter::once(first).chain(other) {
            for beam in [tinyasr::DEFAULT_BEAM, 1] {
                let (models, _) = self.model(language, if beam == 1 { 1 } else { 3 })?;
                let mut decoder =
                    Transcription::new(models, language, beam).map_err(|e| anyhow!(e))?;
                let mut words = vec![];
                let mut processed = 0;
                let count = source(&mut |chunk| {
                    decoder.push(chunk);
                    words.extend(decoder.by_ref().flatten());
                    processed += chunk.len();
                    progress(processed as f64 / 16000., &words);
                    true
                })?;
                length = count;
                decoder.finish();
                words.extend(decoder.flatten());
                if !words.is_empty() {
                    return Ok(finished_transcript(language, words, count));
                }
                if !voiced {
                    break;
                }
            }
            // A streaming session can buffer an entire pause. Bound this
            // extra pass to the maximum length of a dictation.
            if voiced && length <= 300 * 16000 {
                // Use the same single-threaded streaming decoder as the live
                // preview, this time flushing it and retaining only final words.
                let (models, _) = self.model(language, 1)?;
                let mut session = tinyasr::Session::new(
                    models,
                    language,
                    tinyasr::Options {
                        low_cpu: true,
                        ..Default::default()
                    },
                )
                .map_err(|e| anyhow!(e))?;
                let mut words = Vec::new();
                let mut accept = |events: Vec<tinyasr::Event>| {
                    for event in events {
                        match event {
                            tinyasr::Event::Commit(batch) => words.extend(batch),
                            tinyasr::Event::Replace(batch) => words = batch,
                            _ => {}
                        }
                    }
                };
                let count = source(&mut |chunk| {
                    for block in chunk.chunks(2560) {
                        accept(session.push(block));
                    }
                    true
                })?;
                accept(session.finish());
                if !words.is_empty() {
                    return Ok(finished_transcript(language, words, count));
                }
            }
        }
        if (4000..=16000).contains(&length) {
            // A subsecond clip can end just before a final decoder frame.
            // Only replay empty results. The 80 ms tail never reaches disk,
            // the reported duration, or a successful normal transcription.
            let mut short = Vec::with_capacity(length + 1280);
            source(&mut |chunk| {
                short.extend_from_slice(chunk);
                short.len() <= length
            })?;
            ensure!(short.len() == length, "Audio changed during transcription");
            short.resize(length + 1280, 0.);
            for language in std::iter::once(first).chain(other) {
                let (models, _) = self.model(language, 1)?;
                let mut decoder =
                    Transcription::new(models, language, 1).map_err(|e| anyhow!(e))?;
                decoder.push(&short);
                let mut words = decoder.by_ref().flatten().collect::<Vec<_>>();
                decoder.finish();
                words.extend(decoder.flatten());
                words.retain(|w| w.start < length as f32 / 16000.);
                if !words.is_empty() {
                    return Ok(finished_transcript(language, words, length));
                }
            }
        }
        if keep_unvoiced && samples > 0 && !voiced {
            return Ok(finished_transcript(language_hint, vec![], samples));
        }
        anyhow::bail!("Audio detected, but TinyASR could not transcribe it.")
    }
}
fn finished_transcript(language: &str, mut words: Vec<Word>, samples: usize) -> Transcript {
    let duration = samples as f64 / 16000.;
    for w in &mut words {
        w.start = w.start.clamp(0., duration as f32);
        w.end = w.end.clamp(w.start, duration as f32);
    }
    Transcript {
        language: language.into(),
        words,
        duration,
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
        let mut previewed = false;
        engine
            .preview(
                blocks.iter().cloned().chain([vec![0.; 32000]]),
                "en",
                |stable, partial| {
                    previewed |= !stable.is_empty() || !partial.is_empty();
                },
            )
            .unwrap();
        assert!(previewed);
        assert_eq!(engine.recognizer.as_ref().unwrap().2, 1);
        let mut saw_preview = false;
        let text = engine
            .live(blocks, "auto", |stable, partial| {
                saw_preview |= !stable.is_empty() || !partial.is_empty()
            })
            .unwrap();
        assert!(
            engine.recognizer.as_ref().unwrap().2 == 3
                && saw_preview
                && text.to_lowercase().contains("hello"),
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
    #[ignore = "requires staged speech models and the local fixture"]
    fn automatic_detection_clears_on_pause_and_manual_selection_takes_priority() {
        use DictationInput::{Audio, Pause, Select};
        use SpeechLanguage::{Auto, English, Persian};
        let path = Path::new("../Packages/BobnevisKit/Tests/BobnevisKitTests/Fixtures/hello.wav");
        let mut engine = Engine::load(models_dir()).unwrap();
        let mut audio = Vec::new();
        audio::decode(path, |chunk| {
            audio.extend_from_slice(chunk);
            true
        })
        .unwrap();
        let english = engine.live([audio.clone()], "en", |_, _| {}).unwrap();
        let persian = engine.live([audio.clone()], "fa", |_, _| {}).unwrap();
        let mut labels = vec![];
        engine
            .preview_interactive(
                [
                    Audio(audio.clone()),
                    Select(Persian),
                    Audio(audio.clone()),
                    Select(Auto),
                    Audio(audio.clone()),
                ],
                Auto,
                |lang, _, _| {
                    if labels.last() != Some(&lang) {
                        labels.push(lang);
                    }
                },
            )
            .unwrap();
        assert_eq!(labels, [English, Persian, English]);
        let mut changes = vec![];
        let text = engine
            .live_interactive(
                [
                    Audio(audio.clone()),
                    Pause,
                    Select(Persian),
                    Audio(audio.clone()),
                    Pause,
                    Select(Auto),
                    Audio(audio),
                    Pause,
                ],
                Auto,
                |lang, _, _| {
                    if changes.last() != Some(&lang) {
                        changes.push(lang);
                    }
                },
            )
            .unwrap();
        assert_eq!(changes, [English, Auto, Persian, English, Auto]);
        assert_eq!(text, format!("{english} {persian} {english}"));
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
        let silent = e
            .run(
                |emit| {
                    emit(&[0.; 16000]);
                    Ok(16000)
                },
                |_, _| {},
                "en",
                true,
            )
            .unwrap();
        assert!(silent.words.is_empty());
        assert_eq!(silent.duration, 1.);
        assert!(e.run(|_| Ok(0), |_, _| {}, "en", true).is_err());
        assert!(
            e.dictation(&[0.; 32000])
                .unwrap_err()
                .to_string()
                .contains("silent")
        );
    }
}
