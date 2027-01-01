use super::Mode;
use anyhow::{Context, Result, ensure};
use std::fs::File;
use std::io::{BufReader, Read};
use std::path::{Path, PathBuf};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Insertion {
    Failed,
    Inserted,
    PasteRequested,
}

impl From<bool> for Insertion {
    fn from(inserted: bool) -> Self {
        if inserted {
            Self::Inserted
        } else {
            Self::Failed
        }
    }
}

#[cfg(target_os = "macos")]
mod mac {
    use super::*;
    use std::ffi::{CStr, CString, c_char, c_void};
    unsafe extern "C" {
        fn bn_free(ptr: *mut c_char);

        fn bn_prepare_destination();
        fn bn_target() -> i32;
        fn bn_insert(pid: i32, text: *const c_char) -> i32;
        fn bn_start(
            mode: i32,
            app: *const c_char,
            path: *const c_char,
            error: *mut *mut c_char,
        ) -> *mut c_void;
        fn bn_stop(handle: *mut c_void) -> *mut c_char;
    }
    fn take(p: *mut c_char) -> String {
        if p.is_null() {
            return String::new();
        }
        // All strings returned by the adapter are allocated with strdup.
        unsafe {
            let value = CStr::from_ptr(p).to_string_lossy().into_owned();
            bn_free(p);
            value
        }
    }
    pub fn prepare_destination() {
        unsafe { bn_prepare_destination() }
    }
    pub fn target() -> i32 {
        unsafe { bn_target() }
    }
    pub fn insert(pid: i32, text: &str) -> Insertion {
        let Ok(text) = CString::new(text) else {
            return Insertion::Failed;
        };
        match unsafe { bn_insert(pid, text.as_ptr()) } {
            1 => Insertion::Inserted,
            2 => Insertion::PasteRequested,
            _ => Insertion::Failed,
        }
    }
    pub fn capture(
        mode: Mode,
        id: &str,
        path: &Path,
        started: impl FnOnce(),
        stop: std::sync::mpsc::Receiver<()>,
    ) -> Result<()> {
        let source = CString::new(id)?;
        let dest = CString::new(path.to_str().context("Unsupported recording path")?)?;
        let mut err = std::ptr::null_mut();
        let handle = unsafe { bn_start(mode as i32, source.as_ptr(), dest.as_ptr(), &mut err) };
        ensure!(!handle.is_null(), "{}", take(err));
        started();
        let _ = stop.recv();
        // Exactly one retained Swift recorder per successful start.
        let error = take(unsafe { bn_stop(handle) });
        ensure!(error.is_empty(), "{error}");
        Ok(())
    }
}
#[cfg(windows)]
pub use super::windows::target;
#[cfg(windows)]
pub fn insert(pid: i32, text: &str) -> Insertion {
    super::windows::insert(pid, text).into()
}
#[cfg(target_os = "macos")]
pub use mac::*;
#[cfg(not(any(windows, target_os = "macos")))]
pub fn target() -> i32 {
    0
}
#[cfg(not(any(windows, target_os = "macos")))]
pub fn insert(_: i32, _: &str) -> Insertion {
    Insertion::Failed
}
#[cfg(windows)]
pub use super::windows::capture;
#[cfg(target_os = "linux")]
pub fn capture(
    mode: Mode,
    _: &str,
    path: &Path,
    started: impl FnOnce(),
    stop: std::sync::mpsc::Receiver<()>,
) -> Result<()> {
    ensure!(
        mode == Mode::Microphone,
        "Only microphone recording is available on Linux"
    );
    super::sound::capture_microphone(path, started, stop)
}
#[cfg(not(any(windows, target_os = "macos", target_os = "linux")))]
pub fn capture(
    _: Mode,
    _: &str,
    _: &Path,
    _: impl FnOnce(),
    _: std::sync::mpsc::Receiver<()>,
) -> Result<()> {
    anyhow::bail!("System capture is currently available on macOS only")
}

pub fn recover(dir: &Path, path: &Path) -> Result<()> {
    ensure!(
        path.parent() == Some(dir)
            && path.extension().is_some_and(|ext| ext == "wav")
            && path
                .file_stem()
                .and_then(|v| v.to_str())
                .and_then(|v| v.strip_prefix("Recording-"))
                .is_some_and(|v| v.parse::<u128>().is_ok()),
        "Invalid recording path"
    );
    if !path.try_exists()? {
        let raw = path.with_extension("pcm");
        ensure!(raw.symlink_metadata()?.is_file(), "Missing recording data");
        finish(&raw, true)?;
    }
    ensure!(path.symlink_metadata()?.is_file(), "Recording unavailable");
    Ok(())
}

fn finish(raw: &Path, keep: bool) -> Result<PathBuf> {
    let file = File::open(raw)?;
    let mic_path = raw.with_extension("mic");
    let mut second = if mic_path.try_exists()? {
        ensure!(
            mic_path.symlink_metadata()?.is_file(),
            "Invalid second track"
        );
        Some(BufReader::new(File::open(&mic_path)?))
    } else {
        None
    };
    let mut left = file.metadata()?.len() / 4 * 4;
    let mut mic_left = match &second {
        Some(m) => m.get_ref().metadata()?.len() / 4 * 4,
        None => 0,
    };
    let len = left.max(mic_left);
    let mix = left > 0 && mic_left > 0;
    ensure!(
        len >= 4,
        "صدایی دریافت نشد. پخش صدا در برنامهٔ انتخابی را بررسی کنید."
    );
    // RIFF chunk length is u32. Never wrap it and delete the source PCM.
    ensure!(
        len / 2 <= u64::from(u32::MAX) - 36,
        "Recording exceeds WAV capacity. Original audio kept."
    );
    let mut reader = BufReader::new(file);
    let path = raw.with_extension("wav");
    let partial = raw.with_extension("part");
    let spec = hound::WavSpec {
        channels: 1,
        sample_rate: 16000,
        bits_per_sample: 16,
        sample_format: hound::SampleFormat::Int,
    };
    ensure!(!path.exists(), "Recording already exists");
    let mut writer = hound::WavWriter::create(&partial, spec)?;
    let mut echo = bobnevis_core::echo::EchoGuard::default();
    let mut block = [0u8; bobnevis_core::echo::FRAME_BYTES];
    let mut other = [0u8; bobnevis_core::echo::FRAME_BYTES];
    while left > 0 || mic_left > 0 {
        let n = left.min(block.len() as u64) as usize;
        let m = mic_left.min(other.len() as u64) as usize;
        let size = n.max(m);
        block[n..size].fill(0);
        other[m..size].fill(0);
        reader.read_exact(&mut block[..n])?;
        if let Some(track) = &mut second {
            track.read_exact(&mut other[..m])?
        }
        if mix && m > 0 {
            echo.clean(&block[..size], &mut other[..size]);
        }
        for (x, y) in block[..size]
            .chunks_exact(4)
            .zip(other[..size].chunks_exact(4))
        {
            let v = f32::from_le_bytes(x.try_into().unwrap())
                + f32::from_le_bytes(y.try_into().unwrap());
            let gain = if mix { 0.5 } else { 1. };
            writer.write_sample(((v * gain).clamp(-1., 1.) * 32767.) as i16)?;
        }
        left -= n as u64;
        mic_left -= m as u64;
    }
    writer.finalize()?;
    std::fs::rename(partial, &path)?;
    if keep && second.is_some() {
        return Ok(path);
    }
    if second.is_some() {
        std::fs::remove_file(mic_path)?;
    }
    std::fs::remove_file(raw)?;
    Ok(path)
}

pub fn record(
    dir: &Path,
    mode: Mode,
    id: &str,
    sheet: Option<i64>,
    title: &str,
    started: impl FnOnce(&Path),
    stop: std::sync::mpsc::Receiver<()>,
) -> Result<PathBuf> {
    let raw = dir.join(format!(
        "Recording-{}.pcm",
        std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)?
            .as_millis()
    ));
    let wav = raw.with_extension("wav");
    ensure!(!wav.try_exists()?, "Recording already exists");
    let db = bobnevis_core::library::Library::open(
        &dir.parent()
            .context("Missing library")?
            .join("library.sqlite"),
    )?;
    File::create_new(&raw)?;
    let mic = raw.with_extension("mic");
    ensure!(!mic.try_exists()?, "Recording already exists");
    if mode == Mode::Both {
        File::create_new(&mic)?;
    }
    db.register_capture(&wav, sheet, title)?;
    let result = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
        capture(mode, id, &raw, || started(&raw), stop)
    }))
    .unwrap_or_else(|_| {
        Err(anyhow::anyhow!(
            "The recording device stopped unexpectedly."
        ))
    });
    if raw.metadata()?.len() == 0 && (mode != Mode::Both || mic.metadata()?.len() == 0) {
        db.forget_pending(&wav)?;
        std::fs::remove_file(&raw)?;
        if mode == Mode::Both {
            std::fs::remove_file(&mic)?;
        }
        result?;
        anyhow::bail!("صدایی دریافت نشد. منبع صدا را بررسی کنید.")
    }
    let saved = result.and_then(|_| finish(&raw, true));
    if saved.is_err() {
        db.failed_capture(&wav)?;
    }
    saved
}

pub fn trash(path: &Path) -> Result<()> {
    #[cfg(target_os = "macos")]
    {
        use std::ffi::{CString, c_char};
        unsafe extern "C" {
            fn bn_trash(path: *const c_char) -> bool;
        }
        let path = CString::new(path.to_str().context("Unsupported path")?)?;
        ensure!(
            unsafe { bn_trash(path.as_ptr()) },
            "Could not move the recording to Trash"
        );
        Ok(())
    }
    #[cfg(not(target_os = "macos"))]
    {
        let _ = path;
        anyhow::bail!("Trash is unavailable. Audio was retained.")
    }
}

#[test]
fn recover_only_registered_location() -> Result<()> {
    let dir = std::env::temp_dir().join(format!("bobnevis-recover-{}", std::process::id()));
    std::fs::create_dir(&dir)?;
    let raw = dir.join("Recording-123.pcm");
    let wav = raw.with_extension("wav");
    let mut samples = [0.25f32, -0.5, 0.0, 0.75]
        .into_iter()
        .flat_map(f32::to_le_bytes)
        .collect::<Vec<_>>();
    samples.push(0);
    std::fs::write(&raw, samples)?;
    assert!(recover(&dir.join("other"), &wav).is_err());
    assert!(raw.exists());
    recover(&dir, &wav)?;
    assert!(!raw.exists());
    recover(&dir, &wav)?;
    let reader = hound::WavReader::open(&wav)?;
    assert_eq!(reader.duration(), 4);
    assert_eq!(reader.spec().sample_rate, 16000);
    drop(reader);
    std::fs::remove_file(wav)?;
    std::fs::remove_dir(dir)?;
    Ok(())
}

#[test]
fn two_routes_mix_once_and_preserve_tail() -> Result<()> {
    let dir = std::env::temp_dir().join(format!("bobnevis-mix-{}", std::process::id()));
    std::fs::create_dir(&dir)?;
    let raw = dir.join("Recording-123.pcm");
    std::fs::write(&raw, 0.5f32.to_le_bytes().repeat(4097))?;
    std::fs::write(
        raw.with_extension("mic"),
        (-0.25f32).to_le_bytes().repeat(4096),
    )?;
    let wav = finish(&raw, false)?;
    let values = hound::WavReader::open(&wav)?
        .into_samples::<i16>()
        .collect::<Result<Vec<_>, _>>()?;
    assert_eq!(values.len(), 4097);
    assert_eq!(values[0], 4095);
    assert_eq!(values[4096], 8191);
    assert!(!raw.exists() && !raw.with_extension("mic").exists());
    std::fs::remove_file(wav)?;
    std::fs::remove_dir(dir)?;
    Ok(())
}

pub fn tone(start: bool) {
    #[cfg(target_os = "macos")]
    unsafe {
        unsafe extern "C" {
            fn bn_tone(start: bool);
        }
        bn_tone(start);
    }
    #[cfg(not(target_os = "macos"))]
    let _ = start;
}
pub fn destination_name() -> String {
    #[cfg(target_os = "macos")]
    unsafe {
        use std::ffi::{CStr, c_char};
        unsafe extern "C" {
            fn bn_app_name() -> *mut c_char;
            fn bn_free(s: *mut c_char);
        }
        let ptr = bn_app_name();
        if !ptr.is_null() {
            let name = CStr::from_ptr(ptr).to_string_lossy().into_owned();
            bn_free(ptr);
            return name;
        }
    }
    String::new()
}

#[test]
#[ignore = "uses the staged TinyASR English fixture"]
fn combined_capture_preserves_both_tracks_for_recognition() -> Result<()> {
    let dir = tempfile::tempdir()?;
    let raw = dir.path().join("Recording-42.pcm");
    let mic = raw.with_extension("mic");
    let mut samples = Vec::new();
    bobnevis_core::audio::decode(
        Path::new("../../Packages/BobnevisKit/Tests/BobnevisKitTests/Fixtures/hello.wav"),
        |batch| {
            samples.extend(batch.iter().flat_map(|x| x.to_le_bytes()));
            true
        },
    )?;
    std::fs::write(&raw, &samples)?;
    let mut second = vec![0; 32000];
    second.extend(samples);
    std::fs::write(&mic, second)?;
    let mix = finish(&raw, true)?;
    let mut engine = bobnevis_core::Engine::load(bobnevis_core::models_dir())?;
    let a = engine.raw_track(&raw, "en", |_, _| {})?;
    let b = engine.raw_track(&mic, "en", |_, _| {})?;
    assert!(a.text().to_lowercase().contains("hello") && b.text().to_lowercase().contains("hello"));
    let (t, slots) = bobnevis_core::writing::combine(a, b);
    assert!(slots.contains(&3) && slots.contains(&4));
    assert_eq!(t.words.len(), slots.len());
    assert!((hound::WavReader::open(mix)?.duration() as f64 / 16000. - t.duration).abs() < 0.01);
    std::fs::write(&raw, [])?;
    assert!(engine.raw_track(&raw, "auto", |_, _| {})?.words.is_empty());
    assert!(
        !engine
            .microphone_track(&mic, &raw, "en", |_, _| {})?
            .words
            .is_empty()
    );
    std::fs::remove_file(&mic)?;
    assert!(
        engine
            .microphone_track(&mic, &raw, "en", |_, _| {})
            .is_err()
    );
    Ok(())
}

#[test]
#[ignore = "uses the staged TinyASR English fixture"]
fn delayed_speaker_copy_does_not_create_a_second_voice() -> Result<()> {
    let dir = tempfile::tempdir()?;
    let raw = dir.path().join("Recording-99.pcm");
    let mic = raw.with_extension("mic");
    let mut samples = Vec::new();
    bobnevis_core::audio::decode(
        Path::new("../../Packages/BobnevisKit/Tests/BobnevisKitTests/Fixtures/hello.wav"),
        |batch| {
            samples.extend_from_slice(batch);
            true
        },
    )?;
    std::fs::write(
        &raw,
        samples
            .iter()
            .flat_map(|x| x.to_le_bytes())
            .collect::<Vec<_>>(),
    )?;
    let mut bleed = vec![0; 4 * 973];
    bleed.extend(samples.iter().flat_map(|x| (x * 0.25).to_le_bytes()));
    std::fs::write(&mic, &bleed)?;
    let playback = finish(&raw, true)?;
    let mut engine = bobnevis_core::Engine::load(bobnevis_core::models_dir())?;
    let a = engine.raw_track(&raw, "en", |_, _| {})?;
    assert!(a.text().to_lowercase().contains("hello"));
    let b = engine.microphone_track(&mic, &raw, "en", |_, _| {});
    match b {
        Ok(t) => assert!(t.words.is_empty(), "{}", t.text()),
        Err(e) => assert!(
            e.to_string().contains("silent")
                || e.to_string().contains("No speech")
                || e.to_string().contains("could not transcribe"),
            "{e}"
        ),
    }
    assert_eq!(std::fs::read(mic)?, bleed);
    let mix = hound::WavReader::open(playback)?
        .into_samples::<i16>()
        .collect::<Result<Vec<_>, _>>()?;
    let error = samples
        .iter()
        .zip(mix)
        .map(|(x, y)| (x * 0.5 - y as f32 / 32767.).powi(2))
        .sum::<f32>();
    assert!(error < 0.01, "playback residual {error}");
    Ok(())
}

#[test]
#[ignore = "uses the staged TinyASR English fixture"]
fn saved_microphone_audio_survives_finish_retry_and_import() -> Result<()> {
    use bobnevis_core::{Engine, audio, library::Library, models_dir};
    let temp = tempfile::tempdir()?;
    let root = temp.path().canonicalize()?;
    let dir = root.join("captures");
    std::fs::create_dir(&dir)?;
    let mut db = Library::open(&root.join("test.sqlite"))?;
    let mut engine = Engine::load(models_dir())?;
    let mut samples = Vec::new();
    audio::decode(
        Path::new("../../Packages/BobnevisKit/Tests/BobnevisKitTests/Fixtures/hello.wav"),
        |batch| {
            samples.extend_from_slice(batch);
            true
        },
    )?;
    // The short clip previously returned no words in automatic mode, even
    // though the English model recognized the exact same saved samples.
    for len in [samples.len(), 4800, 5050, 5100] {
        let wav = dir.join(format!("Recording-{len}.wav"));
        db.register_capture(&wav, None, "")?;
        let raw = wav.with_extension("pcm");
        std::fs::write(
            &raw,
            samples[..len]
                .iter()
                .flat_map(|x| x.to_le_bytes())
                .collect::<Vec<_>>(),
        )?;
        let mut saw_preview = false;
        engine.preview(
            samples[..len].chunks(2560).map(|x| x.to_vec()),
            "auto",
            |s, p| saw_preview |= !s.is_empty() || !p.is_empty(),
        )?;
        if len == samples.len() {
            assert!(saw_preview);
        }
        assert_eq!(finish(&raw, true)?, wav);
        assert!(!raw.exists());
        let t = engine.recording_language(&wav, "auto", |_, _| {})?;
        assert_eq!(t.language, "en", "clip length {len}");
        assert!(t.text().to_lowercase().contains("hello"), "{}", t.text());
        assert!((t.duration - len as f64 / 16000.).abs() < 0.001);
        assert!(
            t.words
                .iter()
                .all(|w| w.start >= 0. && w.end >= w.start && w.end <= t.duration as f32)
        );
        db.failed_capture(&wav)?;
        drop(db);
        db = Library::open(&root.join("test.sqlite"))?;
        let rows = db.recoveries()?;
        assert_eq!(rows.len(), 1);
        assert!(rows[0].failed && rows[0].path == wav);
        assert!(db.claim_capture(&wav, std::process::id())?);
        recover(&dir, &wav)?;
        let saved = wav.canonicalize()?;
        let retry = engine.recording_language(&saved, "auto", |_, _| {})?;
        assert_eq!(retry.text(), t.text());
        let entry = db.store_deferred(&saved, &retry, true, None, &[])?;
        assert!(db.pending()?.is_empty());
        assert_eq!(db.load(&entry)?.words, retry.words);
        assert_eq!(
            engine.file_language(&saved, "auto", |_, _| {})?.text(),
            t.text()
        );
    }
    Ok(())
}
