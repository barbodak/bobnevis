use anyhow::{Context, Result, ensure};
use std::{fs::File, io::ErrorKind, path::Path};
use symphonia::core::{
    audio::SampleBuffer,
    codecs::{CODEC_TYPE_NULL, DecoderOptions},
    errors::Error,
    formats::FormatOptions,
    io::MediaSourceStream,
    meta::MetadataOptions,
    probe::Hint,
};
use tinyasr::SAMPLE_RATE;

/// Fractional box filter. Keep phase between packets, including at 44.1 kHz.
#[derive(Default)]
pub struct Mono {
    phase: u32,
    sum: f64,
}
impl Mono {
    pub fn push(&mut self, frames: &[f32], channels: usize, rate: u32, dst: &mut Vec<f32>) {
        assert!(rate > 0 && channels > 0);
        for frame in frames.chunks_exact(channels) {
            let value = (frame.iter().sum::<f32>() / channels as f32).clamp(-1., 1.);
            let mut left = SAMPLE_RATE;
            while left > 0 {
                let consume = left.min(rate - self.phase);
                self.sum += f64::from(value) * f64::from(consume);
                left -= consume;
                self.phase += consume;
                if self.phase == rate {
                    dst.push((self.sum / f64::from(rate)) as f32);
                    self.phase = 0;
                    self.sum = 0.;
                }
            }
        }
    }
}

/// Read fixed-size blocks. The callback may stop early, e.g. after language detection.
fn probe(path: &Path) -> Result<Box<dyn symphonia::core::formats::FormatReader>> {
    let file = File::open(path).with_context(|| format!("Open {}", path.display()))?;
    let mut hint = Hint::new();
    if let Some(ext) = path.extension().and_then(|v| v.to_str()) {
        hint.with_extension(ext);
    }
    let stream = symphonia::default::get_probe()
        .format(
            &hint,
            MediaSourceStream::new(Box::new(file), Default::default()),
            &FormatOptions {
                enable_gapless: true,
                ..Default::default()
            },
            &MetadataOptions::default(),
        )
        .context("Unsupported media format")?
        .format;
    Ok(stream)
}
pub fn duration(path: &Path) -> Option<f64> {
    let stream = probe(path).ok()?;
    stream.tracks().iter().find_map(|track| {
        let p = &track.codec_params;
        let frames = p.n_frames?;
        let seconds = if let Some(tb) = p.time_base {
            let time = tb.calc_time(frames);
            time.seconds as f64 + time.frac
        } else {
            frames as f64 / p.sample_rate? as f64
        };
        (seconds > 0. && seconds.is_finite()).then_some(seconds)
    })
}
pub fn decode(path: &Path, mut emit: impl FnMut(&[f32]) -> bool) -> Result<usize> {
    let mut stream = probe(path)?;
    let (id, mut decoder) = stream
        .tracks()
        .iter()
        .filter(|t| t.codec_params.codec != CODEC_TYPE_NULL)
        .find_map(|t| {
            symphonia::default::get_codecs()
                .make(&t.codec_params, &DecoderOptions::default())
                .ok()
                .map(|d| (t.id, d))
        })
        .context("No supported audio track")?;
    let mut mono = Mono::default();
    let mut out = Vec::with_capacity(88000);
    let mut count = 0;
    let mut format = None;
    loop {
        let packet = match stream.next_packet() {
            Ok(p) => p,
            Err(Error::IoError(e)) if e.kind() == ErrorKind::UnexpectedEof => break,
            Err(e) => return Err(e.into()),
        };
        if packet.track_id() != id {
            continue;
        }
        let data = decoder.decode(&packet)?;
        let spec = *data.spec();
        let channels = spec.channels.count();
        ensure!(
            channels > 0 && (1000..=768000).contains(&spec.rate),
            "Invalid sample format"
        );
        ensure!(
            *format.get_or_insert(spec) == spec,
            "Audio format changed during decode"
        );
        let mut buf = SampleBuffer::<f32>::new(data.capacity() as u64, spec);
        buf.copy_interleaved_ref(data);
        mono.push(buf.samples(), channels, spec.rate, &mut out);
        if out.len() >= 80000 {
            count += out.len();
            if !emit(&out) {
                return Ok(count);
            }
            out.clear();
        }
    }
    count += out.len();
    ensure!(count > 0, "The audio track is empty");
    if !out.is_empty() {
        emit(&out);
    }
    Ok(count)
}

#[test]
fn continuous_rate_conversion() {
    for rate in [8000, 16000, 44100, 48000] {
        let mut m = Mono::default();
        let mut out = vec![];
        for block in [0.25, 0.75].repeat(rate as usize).chunks(458) {
            m.push(block, 2, rate, &mut out)
        }
        assert_eq!(out.len(), 16000);
        assert!(out.iter().all(|v| *v == 0.5));
    }
}
