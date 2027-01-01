use anyhow::{Context, Result, bail, ensure};
use bobnevis_core::audio::Mono;
use cpal::traits::{DeviceTrait, HostTrait, StreamTrait};
use rodio::{Decoder, OutputStreamBuilder, Sink};
use std::sync::{Arc, Mutex};
use std::time::Duration;

#[derive(Default)]
struct Buffer {
    mono: Mono,
    samples: Vec<f32>,
    error: Option<String>,
    total: usize,
    last_sound: usize,
    level: f32,
    recording: bool,
}
pub struct Microphone {
    stream: cpal::Stream,
    data: Arc<Mutex<Buffer>>,

    #[cfg(not(target_os = "macos"))]
    pub shortcut: bool,
}
impl Microphone {
    pub fn start(shortcut: bool) -> Result<Self> {
        Self::open(shortcut, false)
    }
    fn open(shortcut: bool, recording: bool) -> Result<Self> {
        #[cfg(target_os = "macos")]
        let _ = shortcut;
        let device = cpal::default_host()
            .default_input_device()
            .context(crate::i18n::tr("میکروفون پیدا نشد."))?;
        let config = device.default_input_config()?;
        let data = Arc::new(Mutex::new(Buffer {
            recording,
            ..Buffer::default()
        }));
        let stream = match config.sample_format() {
            cpal::SampleFormat::F32 => stream::<f32>(&device, &config.into(), data.clone())?,
            cpal::SampleFormat::I16 => stream::<i16>(&device, &config.into(), data.clone())?,
            cpal::SampleFormat::I32 => stream::<i32>(&device, &config.into(), data.clone())?,
            cpal::SampleFormat::U16 => stream::<u16>(&device, &config.into(), data.clone())?,
            other => bail!("Unsupported microphone format {other}"),
        };
        stream.play()?;
        Ok(Self {
            stream,
            data,

            #[cfg(not(target_os = "macos"))]
            shortcut,
        })
    }
    pub fn meter(&self) -> (f32, f32, bool) {
        let b = self.data.lock().unwrap();
        (
            b.level,
            (b.total - b.last_sound) as f32 / 16000.,
            b.error.is_some() || b.total >= 16000 * 300,
        )
    }
    pub fn captured(&self) -> Duration {
        Duration::from_secs_f64(self.data.lock().unwrap().total as f64 / 16000.)
    }
    pub fn drain(&self) -> Vec<f32> {
        std::mem::take(&mut self.data.lock().unwrap().samples)
    }
    pub fn finish(self) -> Result<Vec<f32>> {
        drop(self.stream);
        let mut b = self.data.lock().unwrap();
        if let Some(message) = b.error.take() {
            bail!(message)
        }
        ensure!(b.total > 0, "دسترسی به میکروفون را بررسی کنید.");
        Ok(std::mem::take(&mut b.samples))
    }
}
fn stream<T: cpal::SizedSample + Copy>(
    device: &cpal::Device,
    config: &cpal::StreamConfig,
    data: Arc<Mutex<Buffer>>,
) -> Result<cpal::Stream>
where
    f32: cpal::FromSample<T>,
{
    let errors = data.clone();
    let channels = config.channels as usize;
    let rate = config.sample_rate.0;
    let mut scratch = Vec::new();
    Ok(device.build_input_stream(
        config,
        move |samples: &[T], _| {
            let mut b = data.lock().unwrap();
            if b.error.is_some() || (!b.recording && b.total >= 16000 * 300) {
                return;
            }
            if b.recording && b.samples.len() >= 16000 * 15 {
                b.error = Some("Recording could not be written to disk in time".into());
                return;
            }
            scratch.clear();
            scratch.extend(samples.iter().map(|x| (*x).to_sample::<f32>()));
            let Buffer { mono, samples, .. } = &mut *b;
            let start = samples.len();
            mono.push(&scratch, channels, rate, samples);
            let block = &samples[start..];
            let rms = (block.iter().map(|s| s * s).sum::<f32>() / block.len().max(1) as f32).sqrt();
            b.total += block.len();
            if rms > 0.012 {
                b.last_sound = b.total;
            }
            b.level = (rms * 12.).min(1.).max(b.level * 0.8);
        },
        move |e| errors.lock().unwrap().error = Some(e.to_string()),
        None,
    )?)
}

// Drain the same 16 kHz mono stream as dictation. File I/O stays on
// the recording thread, and the live decoder can read each new block.
#[cfg(target_os = "linux")]
pub fn capture_microphone(
    path: &Path,
    started: impl FnOnce(),
    stop: mpsc::Receiver<()>,
) -> Result<()> {
    use std::io::Write;
    let mut file = std::fs::OpenOptions::new().append(true).open(path)?;
    let mic = Microphone::open(false, true)?;
    started();
    let mut bytes = Vec::new();
    let mut write = |samples: Vec<f32>| {
        bytes.clear();
        bytes.extend(samples.into_iter().flat_map(f32::to_le_bytes));
        file.write_all(&bytes)
    };
    while let Err(mpsc::RecvTimeoutError::Timeout) = stop.recv_timeout(Duration::from_millis(80)) {
        let samples = {
            let mut buffer = mic.data.lock().unwrap();
            if let Some(message) = buffer.error.take() {
                bail!(message)
            }
            std::mem::take(&mut buffer.samples)
        };
        write(samples)?;
    }
    write(mic.finish()?)?;
    Ok(())
}

use rodio::Source;
use std::io::{BufReader, BufWriter, Seek};
use std::path::{Path, PathBuf};
use std::sync::{
    atomic::{AtomicBool, Ordering},
    mpsc,
};

type Playback = Decoder<BufReader<std::fs::File>>;

// Rodio chooses the container's default track. A movie can have video first.
// Use exactly the same track as transcription for multi-track containers.
// A private anonymous file keeps memory bounded and vanishes on close.
fn open(path: &Path, cancelled: &AtomicBool) -> Result<Playback> {
    let ext = path
        .extension()
        .unwrap_or_default()
        .to_string_lossy()
        .to_ascii_lowercase();
    // Give the demuxer the file length. A generic Read + Seek wrapper
    // leaves it unknown, so ISO BMFF files (including M4A) cannot open.
    if !matches!(
        ext.as_str(),
        "mp4" | "mov" | "m4v" | "mkv" | "webm" | "avi" | "3gp"
    ) && let Ok(reader) = Decoder::try_from(std::fs::File::open(path)?)
    {
        return Ok(reader);
    }
    let mut wav = tempfile::tempfile()?;
    let mut writer = hound::WavWriter::new(
        BufWriter::new(&mut wav),
        hound::WavSpec {
            channels: 1,
            sample_rate: 16000,
            bits_per_sample: 16,
            sample_format: hound::SampleFormat::Int,
        },
    )?;
    let mut failure = None;
    bobnevis_core::audio::decode(path, |chunk| {
        if cancelled.load(Ordering::Acquire) {
            return false;
        }
        for sample in chunk {
            if let Err(e) = writer.write_sample((sample.clamp(-1., 1.) * 32767.) as i16) {
                failure = Some(e);
                return false;
            }
        }
        true
    })?;
    if let Some(e) = failure {
        return Err(e.into());
    }
    ensure!(!cancelled.load(Ordering::Acquire), "Playback cancelled");
    writer.finalize()?;
    wav.rewind()?;
    Ok(Decoder::try_from(wav)?)
}

enum Command {
    Play,
    Pause,
    Seek(f32),
}
pub struct Player {
    commands: mpsc::Sender<Command>,
    cancelled: Arc<AtomicBool>,
    updates: mpsc::Receiver<Result<f32>>,
    pub pos: f32,
    pub paused: bool,
    pub preparing: bool,
}
impl Drop for Player {
    fn drop(&mut self) {
        self.cancelled.store(true, Ordering::Release);
    }
}
impl Player {
    pub fn start(path: PathBuf, start: f32) -> Self {
        let (commands, rx) = mpsc::channel();
        let (tx, updates) = mpsc::channel();
        let cancelled = Arc::new(AtomicBool::new(false));
        let flag = cancelled.clone();
        std::thread::spawn(move || {
            // The UI never waits for a decoder, audio device, seek or device teardown.
            let r = std::panic::catch_unwind(|| run(path, start, rx, &tx, &flag))
                .unwrap_or_else(|_| Err(anyhow::anyhow!("پخش این فایل ممکن نیست.")));
            if let Err(e) = r {
                let _ = tx.send(Err(e));
            }
        });
        Self {
            commands,
            updates,
            cancelled,
            pos: start,
            paused: false,
            preparing: true,
        }
    }
    pub fn toggle(&mut self, at: Option<f32>) {
        let command = if let Some(at) = at {
            self.paused = false;
            self.pos = at;
            Command::Seek(at)
        } else {
            self.paused = !self.paused;
            if self.paused {
                Command::Pause
            } else {
                Command::Play
            }
        };
        let _ = self.commands.send(command);
    }
    pub fn poll(&mut self) -> Result<bool> {
        loop {
            match self.updates.try_recv() {
                Ok(v) => {
                    self.pos = v?;
                    self.preparing = false;
                }
                Err(mpsc::TryRecvError::Disconnected) => return Ok(false),
                Err(mpsc::TryRecvError::Empty) => return Ok(true),
            }
        }
    }
}
fn run(
    path: PathBuf,
    start: f32,
    rx: mpsc::Receiver<Command>,
    tx: &mpsc::Sender<Result<f32>>,
    cancelled: &AtomicBool,
) -> Result<()> {
    let mut samples = open(&path, cancelled).map_err(|error| {
        use std::io::ErrorKind;
        let message = match error.downcast_ref::<std::io::Error>().map(|e| e.kind()) {
            Some(ErrorKind::NotFound) => "فایل صوتی در مسیر قبلی پیدا نشد.",
            Some(ErrorKind::PermissionDenied) => "دسترسی به فایل صوتی ممکن نیست.",
            _ => "پخش این فایل ممکن نیست.",
        };
        error.context(message)
    })?;
    if start > 0. {
        samples
            .try_seek(Duration::from_secs_f32(start))
            .map_err(|e| anyhow::anyhow!(e.to_string()))?;
    }
    if cancelled.load(Ordering::Acquire) {
        return Ok(());
    }
    let mut device =
        OutputStreamBuilder::open_default_stream().context("خروجی صدا در دسترس نیست.")?;
    device.log_on_drop(false);
    let sink = Sink::connect_new(device.mixer());
    let mut offset = start;
    sink.pause();
    sink.append(samples);
    // Drain queued pauses before starting output (the user may have moved on).
    let mut playing = true;
    loop {
        if cancelled.load(Ordering::Acquire) || sink.empty() {
            break;
        }
        while let Ok(command) = rx.try_recv() {
            match command {
                Command::Pause => playing = false,
                Command::Play => playing = true,
                Command::Seek(at) => {
                    sink.try_seek(Duration::from_secs_f32(at))
                        .map_err(|e| anyhow::anyhow!(e.to_string()))?;
                    offset = 0.;
                    playing = true;
                }
            }
        }
        if cancelled.load(Ordering::Acquire) {
            break;
        }
        if playing {
            sink.play()
        } else {
            sink.pause()
        }
        if tx.send(Ok(offset + sink.get_pos().as_secs_f32())).is_err() {
            break;
        }
        if playing {
            std::thread::sleep(Duration::from_millis(32))
        } else {
            // Avoid periodic wakeups while paused.
            match rx.recv() {
                Ok(Command::Seek(at)) => {
                    sink.try_seek(Duration::from_secs_f32(at))
                        .map_err(|e| anyhow::anyhow!(e.to_string()))?;
                    offset = 0.;
                    playing = true;
                }
                Ok(Command::Play) => playing = true,
                Ok(Command::Pause) => {}
                Err(_) => break,
            }
        }
    }
    Ok(())
}

#[test]
fn unavailable_player_recovers_without_device() {
    let mut player = Player::start(PathBuf::from("nonexistent-test-file.wav"), 0.);
    for _ in 0..100 {
        if player.poll().is_err() {
            return;
        }
        std::thread::sleep(Duration::from_millis(10))
    }
    panic!("media open failure was not delivered")
}
#[test]
#[ignore = "set BOBNEVIS_TEST_MOVIE to a video-first MP4"]
fn video_first_track_uses_transcription_audio() -> Result<()> {
    let path = PathBuf::from(std::env::var("BOBNEVIS_TEST_MOVIE")?);
    let mut reader = open(&path, &AtomicBool::new(false))?;
    assert_eq!(reader.channels(), 1);
    assert_eq!(reader.sample_rate(), 16000);
    assert!(reader.by_ref().take(64000).any(|s| s != 0.));
    reader.try_seek(Duration::from_millis(250)).unwrap();
    assert!(reader.next().is_some());
    assert!(open(&path, &AtomicBool::new(true)).is_err());
    Ok(())
}
#[test]
fn streaming_decoder_seeks_without_audio_output() -> Result<()> {
    use rodio::Source;
    let path = std::path::Path::new(env!("CARGO_MANIFEST_DIR"))
        .join("../../Packages/BobnevisKit/Tests/BobnevisKitTests/Fixtures/hello.wav");
    let mut reader = open(&path, &AtomicBool::new(false))?;
    assert!(reader.next().is_some());
    reader
        .try_seek(Duration::from_secs(1))
        .map_err(|e| anyhow::anyhow!(e.to_string()))?;
    assert!(reader.next().is_some());
    reader
        .try_seek(Duration::ZERO)
        .map_err(|e| anyhow::anyhow!(e.to_string()))?;
    assert!(reader.next().is_some());
    Ok(())
}

#[test]
fn m4a_streams_and_seeks_at_native_rate() -> Result<()> {
    let path = Path::new(env!("CARGO_MANIFEST_DIR"))
        .join("../../Packages/BobnevisKit/Tests/BobnevisKitTests/Fixtures/hello.m4a");
    let mut reader = open(&path, &AtomicBool::new(false))?;
    // The mono WAV fallback is 16 kHz. M4A should open directly instead.
    assert_eq!(reader.sample_rate(), 22050);
    for millis in [0, 1700, 350, 0] {
        reader
            .try_seek(Duration::from_millis(millis))
            .map_err(|e| anyhow::anyhow!(e.to_string()))?;
        assert!(reader.by_ref().take(11025).any(|s| s.abs() > 0.001));
    }
    Ok(())
}
