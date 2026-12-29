// The combined recorder writes two independent mono f32 streams at 16 kHz.
// Only subtract a component predicted by the system stream, and only after
// verifying the match at full resolution. Never modify either input file.
pub const FRAME_BYTES: usize = 2560 * 4;
const MAX_DELAY: usize = 4800; // 300 ms, including capture latency
#[derive(Default)]
pub struct EchoGuard {
    reference: Vec<f32>,
}
fn samples(bytes: &[u8]) -> impl Iterator<Item = f32> + '_ {
    bytes
        .chunks_exact(4)
        .map(|p| f32::from_le_bytes(p.try_into().unwrap()))
}
impl EchoGuard {
    pub fn clean(&mut self, system: &[u8], mic: &mut [u8]) {
        debug_assert_eq!(system.len(), mic.len());
        for (reference, voice) in system.chunks(FRAME_BYTES).zip(mic.chunks_mut(FRAME_BYTES)) {
            if self.reference.is_empty() {
                self.reference.resize(MAX_DELAY, 0.);
            }
            self.reference.extend(samples(reference));
            self.subtract(voice);
            let frames = reference.len() / 4;
            self.reference.copy_within(frames.., 0);
            self.reference.truncate(MAX_DELAY);
        }
    }
    fn subtract(&self, voice: &mut [u8]) {
        let mic: Vec<_> = samples(voice).collect();
        if mic.len() < 480 {
            return;
        }
        let energy = mic.iter().map(|x| x * x).sum::<f32>();
        if energy < 1e-8 * mic.len() as f32 {
            return;
        }
        let mean = mic.iter().sum::<f32>() / (mic.len() as f32);
        if mean * mean * mic.len() as f32 > energy * 0.9 {
            return;
        }
        // Estimate delay on a sparse grid. This costs a few million multiply-
        // adds per second and retains only a fraction of a second of audio.
        let mut best = 0.;
        let mut offset = 0;
        for start in 0..=MAX_DELAY {
            let x = &self.reference[start..start + mic.len()];
            let mut cross = 0.;
            let mut power = 0.;
            for i in (0..mic.len()).step_by(17) {
                cross += x[i] * mic[i];
                power += x[i] * x[i];
            }
            let score = cross * cross / (power + 1e-8);
            if score > best {
                best = score;
                offset = start;
            }
        }
        let x = &self.reference[offset..offset + mic.len()];
        let cross = x.iter().zip(&mic).map(|(x, y)| x * y).sum::<f32>();
        let power = x.iter().map(|x| x * x).sum::<f32>();
        if power < 1e-8 || cross * cross < 0.55 * power * energy {
            return;
        }
        let gain = cross / power;
        for ((bytes, local), reference) in voice.chunks_exact_mut(4).zip(mic).zip(x) {
            bytes.copy_from_slice(&(local - gain * reference).to_le_bytes());
        }
    }
}
#[cfg(test)]
mod tests {
    use super::{EchoGuard, samples};
    fn noise(mut seed: u32) -> Vec<f32> {
        (0..16000)
            .map(|_| {
                seed = seed.wrapping_mul(1664525).wrapping_add(1013904223);
                (seed as i32 as f32) / (i32::MAX as f32) * 0.4
            })
            .collect()
    }
    fn bytes(audio: &[f32]) -> Vec<u8> {
        audio.iter().flat_map(|x| x.to_le_bytes()).collect()
    }
    #[test]
    fn delayed_echo_and_local_speech() {
        let src = noise(12);
        let local = noise(97);
        let mut mic = bytes(&local);
        EchoGuard::default().clean(&bytes(&src), &mut mic);
        assert_eq!(mic, bytes(&local));
        for near in [0., 0.08] {
            let signal: Vec<_> = (0..src.len())
                .map(|i| {
                    if i < 1127 {
                        0.
                    } else {
                        src[i - 1127] * 0.34 + near * local[i]
                    }
                })
                .collect();
            let mut out = bytes(&signal);
            EchoGuard::default().clean(&bytes(&src), &mut out);
            let error = samples(&out)
                .enumerate()
                .map(|(i, x)| (x - if i < 1127 { 0. } else { near * local[i] }).powi(2))
                .sum::<f32>();
            assert!(error < 0.03, "error {error}");
        }
    }
}
