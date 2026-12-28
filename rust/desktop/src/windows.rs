use super::Mode;
use anyhow::{Context, Result, bail, ensure};
use bobnevis_core::audio::Mono;
use cpal::traits::{DeviceTrait, HostTrait, StreamTrait};
use std::io::{BufWriter, Write};
use std::path::Path;
use std::sync::mpsc::{self, Receiver, SyncSender};
use std::time::{Duration, Instant};

pub fn popup(share: bool, current: Mode) -> i32 {
    use windows_sys::Win32::UI::{
        Input::KeyboardAndMouse::GetActiveWindow, WindowsAndMessaging::*,
    };
    let entries: &[(usize, &str)] = if share {
        &[
            (
                8,
                if crate::i18n::english() {
                    "Word highlights (ASS)"
                } else {
                    "زیرنویس واژه‌به‌واژه (ASS)"
                },
            ),
            (5, crate::i18n::tr("کپی متن")),
            (4, crate::i18n::tr("خروجی مارک‌داون")),
            (6, crate::i18n::tr("زیرنویس برگه (SRT)")),
        ]
    } else {
        &[
            (1, crate::i18n::tr("میکروفون")),
            (2, crate::i18n::tr("صدای سیستم (همهٔ برنامه‌ها)")),
            (3, crate::i18n::tr("میکروفون و صدای سیستم (همهٔ برنامه‌ها)")),
        ]
    };
    // TrackPopupMenu runs on the owner thread. The OS copies each string during AppendMenuW.
    unsafe {
        let owner = GetActiveWindow();
        let mut pt = std::mem::zeroed();
        if owner.is_null() || GetCursorPos(&mut pt) == 0 {
            return 0;
        }
        let menu = CreatePopupMenu();
        if menu.is_null() {
            return 0;
        }
        for &(id, label) in entries {
            let text: Vec<_> = label.encode_utf16().chain([0]).collect();
            let flags = MF_STRING
                | if id == current as usize {
                    MF_CHECKED
                } else {
                    0
                };
            AppendMenuW(menu, flags, id, text.as_ptr());
        }
        let result = TrackPopupMenu(
            menu,
            TPM_RETURNCMD | TPM_NONOTIFY | TPM_BOTTOMALIGN | TPM_LAYOUTRTL,
            pt.x,
            pt.y,
            0,
            owner,
            std::ptr::null(),
        );
        DestroyMenu(menu);
        result
    }
}

struct Block {
    track: usize,
    end: u64,
    audio: Vec<f32>,
}
type Sender = SyncSender<Block>;
fn stream<T: cpal::SizedSample + Copy>(
    device: &cpal::Device,
    config: &cpal::StreamConfig,
    track: usize,
    clock: Instant,
    tx: Sender,
    error: mpsc::Sender<String>,
) -> Result<cpal::Stream>
where
    f32: cpal::FromSample<T>,
{
    let (channels, rate) = (config.channels as usize, config.sample_rate.0);
    let mut mono = Mono::default();
    let mut scratch = Vec::new();
    let overflow = error.clone();
    let mut failed = false;
    Ok(device.build_input_stream(
        config,
        move |samples: &[T], _| {
            if failed {
                return;
            }
            let end = (clock.elapsed().as_micros() * 16 / 1000) as u64;
            scratch.clear();
            scratch.extend(samples.iter().map(|x| (*x).to_sample::<f32>()));
            let mut audio = Vec::with_capacity(samples.len() / channels);
            mono.push(&scratch, channels, rate, &mut audio);
            if tx.try_send(Block { track, end, audio }).is_err() {
                failed = true;
                let _ = overflow.send("Audio writer could not keep up".into());
            }
        },
        move |e| {
            let _ = error.send(e.to_string());
        },
        None,
    )?)
}

pub fn capture(
    mode: Mode,
    id: &str,
    path: &Path,
    started: impl FnOnce(),
    stop: Receiver<()>,
) -> Result<()> {
    ensure!(
        mode == Mode::Microphone || id.is_empty(),
        "Choose all apps before recording system audio on Windows"
    );
    let host = cpal::default_host();
    let (tx, rx) = mpsc::sync_channel(256);
    let (err, errors) = mpsc::channel();
    let clock = Instant::now();
    let mut streams = Vec::new();
    let mut files = Vec::new();
    for track in 0..if mode == Mode::Both { 2 } else { 1 } {
        let mic = mode == Mode::Microphone || track == 1;
        // CPAL's WASAPI backend uses AUDCLNT_STREAMFLAGS_LOOPBACK on render endpoints.
        let device = if mic {
            host.default_input_device()
        } else {
            host.default_output_device()
        }
        .context("No default audio device")?;
        let config = if mic {
            device.default_input_config()?
        } else {
            device.default_output_config()?
        };
        let format = config.sample_format();
        let config = config.into();
        let stream = match format {
            cpal::SampleFormat::F32 => {
                stream::<f32>(&device, &config, track, clock, tx.clone(), err.clone())?
            }
            cpal::SampleFormat::I16 => {
                stream::<i16>(&device, &config, track, clock, tx.clone(), err.clone())?
            }
            cpal::SampleFormat::I32 => {
                stream::<i32>(&device, &config, track, clock, tx.clone(), err.clone())?
            }
            other => bail!("Unsupported audio format {other}"),
        };
        let file = std::fs::OpenOptions::new()
            .write(true)
            .open(path.with_extension(if track == 0 { "pcm" } else { "mic" }))?;
        files.push((BufWriter::new(file), 0u64));
        streams.push(stream);
    }
    drop(tx);
    for stream in &streams {
        stream.play()?;
    }
    started();
    let mut write = |block: Block| -> Result<()> {
        let (file, cursor) = &mut files[block.track];
        // WASAPI can stop sending loopback buffers while the output device is silent.
        let gap = block.end.saturating_sub(block.audio.len() as u64 + *cursor);
        if gap > 1600 {
            for _ in 0..gap {
                file.write_all(&[0; 4])?;
            }
            *cursor += gap;
        }
        *cursor += block.audio.len() as u64;
        for v in block.audio {
            file.write_all(&v.to_le_bytes())?;
        }
        Ok(())
    };
    while matches!(stop.try_recv(), Err(mpsc::TryRecvError::Empty)) {
        if let Ok(e) = errors.try_recv() {
            bail!(e)
        }
        match rx.recv_timeout(Duration::from_millis(40)) {
            Ok(b) => write(b)?,
            Err(mpsc::RecvTimeoutError::Disconnected) => bail!("Audio device disconnected"),
            Err(mpsc::RecvTimeoutError::Timeout) => {}
        }
    }
    drop(streams);
    for block in rx.try_iter() {
        write(block)?;
    }
    for (mut file, _) in files {
        file.flush()?;
    }
    if let Ok(e) = errors.try_recv() {
        bail!(e)
    }
    Ok(())
}

// Use the focused Win32 edit control directly. Don't type into the foreground
// app generally, and don't replay an uncertain write after a timeout.
#[derive(Clone, Copy, PartialEq)]
struct Destination {
    pid: u32,
    hwnd: usize,
    caret: usize,
}
thread_local! {static DEST:std::cell::Cell<Option<Destination>>=const{std::cell::Cell::new(None)};}
fn focused() -> Option<Destination> {
    use windows_sys::Win32::UI::WindowsAndMessaging::*;
    unsafe {
        let mut info: GUITHREADINFO = std::mem::zeroed();
        info.cbSize = std::mem::size_of::<GUITHREADINFO>() as u32;
        if GetGUIThreadInfo(0, &mut info) == 0 || info.hwndFocus.is_null() {
            return None;
        }
        let hwnd = info.hwndFocus;
        let mut pid = 0;
        GetWindowThreadProcessId(hwnd, &mut pid);
        if pid == 0 || pid == std::process::id() {
            return None;
        }
        let mut buf = [0u16; 64];
        let n = GetClassNameW(hwnd, buf.as_mut_ptr(), 64).max(0) as usize;
        let kind = String::from_utf16_lossy(&buf[..n]).to_ascii_lowercase();
        if !matches!(
            kind.as_str(),
            "edit" | "richedit20w" | "richedit50w" | "richeditd2dpt"
        ) {
            return None;
        }
        if GetWindowLongW(hwnd, GWL_STYLE) & (ES_PASSWORD | ES_READONLY | WS_DISABLED as i32) != 0 {
            return None;
        }
        let mut selection = 0;
        // EM_GETSEL returns -1 if either endpoint cannot be represented.
        if SendMessageTimeoutW(hwnd, 0x00b0, 0, 0, SMTO_ABORTIFHUNG, 120, &mut selection) == 0
            || selection >= u32::MAX as usize
            || (selection & 65535) != (selection >> 16)
        {
            return None;
        }
        Some(Destination {
            pid,
            hwnd: hwnd as usize,
            caret: selection,
        })
    }
}
pub fn target() -> i32 {
    let dest = focused();
    DEST.with(|v| v.set(dest));
    dest.map_or(0, |v| v.pid as i32)
}
pub fn insert(pid: i32, text: &str) -> bool {
    use windows_sys::Win32::UI::WindowsAndMessaging::*;
    let Some(dest) = DEST.with(|v| v.take()) else {
        return false;
    };
    if pid <= 0 || pid as u32 != dest.pid || text.contains('\0') {
        return false;
    }
    let wide: Vec<_> = text.encode_utf16().chain([0]).collect();
    if focused() != Some(dest) {
        return false;
    }
    let mut result = 0;
    // EM_REPLACESEL, with undo.
    unsafe {
        SendMessageTimeoutW(
            dest.hwnd as _,
            0x00c2,
            1,
            wide.as_ptr() as isize,
            SMTO_ABORTIFHUNG,
            180,
            &mut result,
        ) != 0
    }
}
