use anyhow::{Context, Result, bail, ensure};
use bobnevis_core::audio::Mono;
use cpal::traits::{DeviceTrait, HostTrait, StreamTrait};
use rodio::{Decoder, OutputStream, Sink};
use std::sync::{Arc, Mutex};
use std::time::Duration;

#[derive(Default)]
struct Buffer {
    mono: Mono,
    samples: Vec<f32>,
    error: Option<String>,
    last_sound: usize,
    level: f32,
}
pub struct Microphone {
    stream: cpal::Stream,
    data: Arc<Mutex<Buffer>>,
    pub target: i32,
    pub shortcut: bool,
}
impl Microphone {
    pub fn start(target: i32, shortcut: bool) -> Result<Self> {
        let device = cpal::default_host()
            .default_input_device()
            .context("میکروفون پیدا نشد.")?;
        let config = device.default_input_config()?;
        let data = Arc::new(Mutex::new(Buffer::default()));
        let stream = match config.sample_format() {
            cpal::SampleFormat::F32 => stream::<f32>(&device, &config.into(), data.clone())?,
            cpal::SampleFormat::I16 => stream::<i16>(&device, &config.into(), data.clone())?,
            cpal::SampleFormat::U16 => stream::<u16>(&device, &config.into(), data.clone())?,
            other => bail!("Unsupported microphone format {other}"),
        };
        stream.play()?;
        Ok(Self {
            stream,
            data,
            target,
            shortcut,
        })
    }
    pub fn meter(&self) -> (f32, f32, bool) {
        let b = self.data.lock().unwrap();
        (
            b.level,
            (b.samples.len() - b.last_sound) as f32 / 16000.,
            b.error.is_some() || b.samples.len() >= 16000 * 300,
        )
    }
    pub fn finish(self) -> Result<Vec<f32>> {
        drop(self.stream);
        let mut b = self.data.lock().unwrap();
        if let Some(message) = b.error.take() {
            bail!(message)
        }
        ensure!(!b.samples.is_empty(), "دسترسی به میکروفون را بررسی کنید.");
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
            if b.samples.len() >= 16000 * 300 {
                return;
            }
            scratch.clear();
            scratch.extend(samples.iter().map(|x| (*x).to_sample::<f32>()));
            let Buffer { mono, samples, .. } = &mut *b;
            let start = samples.len();
            mono.push(&scratch, channels, rate, samples);
            let block = &samples[start..];
            let rms = (block.iter().map(|s| s * s).sum::<f32>() / block.len().max(1) as f32).sqrt();
            if rms > 0.012 {
                b.last_sound = b.samples.len();
            }
            b.level = (rms * 12.).min(1.).max(b.level * 0.8);
        },
        move |e| errors.lock().unwrap().error = Some(e.to_string()),
        None,
    )?)
}

pub type Playback = Decoder<std::io::BufReader<std::fs::File>>;
pub fn open(path: &std::path::Path) -> Result<Playback> {
    Ok(Decoder::new(std::io::BufReader::new(std::fs::File::open(
        path,
    )?))?)
}
pub struct Player {
    pub sink: Sink,
    _device: OutputStream,
}
impl Player {
    pub fn play(samples: Playback, start: f32) -> Result<Self> {
        let (device, handle) = OutputStream::try_default()?;
        let sink = Sink::try_new(&handle)?;
        sink.pause();
        sink.append(samples);
        if start > 0. {
            sink.try_seek(Duration::from_secs_f32(start))
                .map_err(|e| anyhow::anyhow!(e.to_string()))?;
        }
        sink.play();
        Ok(Self {
            sink,
            _device: device,
        })
    }
}

#[test]
fn streaming_decoder_seeks_without_audio_output() -> Result<()> {
    use rodio::Source;
    let path = std::path::Path::new(env!("CARGO_MANIFEST_DIR"))
        .join("../../Packages/BobnevisKit/Tests/BobnevisKitTests/Fixtures/hello.wav");
    let mut reader = open(&path)?;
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
