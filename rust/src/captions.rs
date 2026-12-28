//! Word-timed subtitles. Preserve edited text, recording offsets and speaker changes.
use crate::{Transcript, document::Document, library::Library};
use anyhow::{Result, ensure};
use std::fmt::Write as _;

fn clock(ms: u64) -> String {
    format!(
        "{:02}:{:02}:{:02},{:03}",
        ms / 3_600_000,
        ms / 60000 % 60,
        ms / 1000 % 60,
        ms % 1000
    )
}
fn ms(seconds: f64) -> u64 {
    (seconds * 1000.).round() as u64
}

#[derive(Default)]
struct Captions {
    body: String,
    next: u64,
    offset: u64,
    previous_end: u64,
}
impl Captions {
    fn append(&mut self, t: &Transcript, doc: &Document, slots: &[i64]) {
        let duration = ms(t.duration);
        let units: Vec<_> = doc.body.encode_utf16().collect();
        let mut start = 0;
        let mut lines = [String::new(), String::new()];
        let mut line = 0;
        let mut cursor = 0;
        for (i, w) in t.words.iter().enumerate() {
            // The interval before the next intact word also owns edits made
            // between anchors. An edit spanning words is rendered only once.
            let boundary = if i + 1 == t.words.len() {
                units.len()
            } else {
                match doc.spans.get(i + 1) {
                    Some(&(a, b)) if b > a => a as usize,
                    _ => continue,
                }
            };
            let Some(slice) = units.get(cursor..boundary) else {
                continue;
            };
            let text = String::from_utf16_lossy(slice);
            let text = text.split_whitespace().collect::<Vec<_>>().join(" ");
            let joined = w.join && !lines[line].is_empty();
            if !lines[line].is_empty() && !joined {
                lines[line].push(' ')
            }
            lines[line].push_str(&text);
            cursor = boundary;
            let next = t.words.get(i + 1);
            let start_ms = ms(t.words[start].start as f64);
            let end_ms = ms(w.end as f64);
            let will_wrap =
                next.is_some_and(|n| lines[line].chars().count() + 1 + n.text.chars().count() > 42);
            let stop = next.is_none_or(|n| {
                slots.get(i) != slots.get(i + 1)
                    || n.start - w.end >= 0.65
                    || n.end - t.words[start].start > 6.5
                    || (end_ms.saturating_sub(start_ms) > 1050
                        && w.text.ends_with(['.', '!', '?', '؟', '؛']))
                    || (line == 1 && will_wrap)
            });
            if !stop {
                if will_wrap {
                    line = 1
                }
                continue;
            }
            let until = next
                .map(|n| ms(n.start as f64))
                .unwrap_or(duration)
                .min(duration);
            let overlapping = slots.get(start).is_some_and(|s| matches!(s, 3 | 4))
                && (until < end_ms || self.offset + start_ms < self.previous_end);
            let a = if overlapping {
                self.offset + start_ms
            } else {
                (self.offset + start_ms).max(self.previous_end)
            };
            let limit = if overlapping { duration } else { until };
            let b = self.offset + end_ms.max(start_ms + 850).min(limit).min(start_ms + 7000);
            let body = lines.join("\n");
            if b > a && !body.trim().is_empty() {
                self.next += 1;
                self.previous_end = self.previous_end.max(b);
                writeln!(
                    self.body,
                    "{}\n{} --> {}\n{}\n",
                    self.next,
                    clock(a),
                    clock(b),
                    body.trim()
                )
                .unwrap();
            }
            lines = Default::default();
            line = 0;
            start = i + 1;
        }
        self.offset += duration;
    }
}
impl Library {
    pub fn subtitles(&self, sheet: i64, section: Option<i64>) -> Result<String> {
        let mut out = Captions::default();
        for entry in self
            .recent()?
            .iter()
            .rev()
            .filter(|e| e.sheet == sheet && section.is_none_or(|id| e.id == id))
        {
            let t = self.load(entry)?;
            let doc = self.document(entry.id, &t)?;
            out.append(&t, &doc, &self.word_slots(entry.id)?);
        }
        ensure!(out.next > 0, "این برگه هنوز واژهٔ زمان‌دار ندارد.");
        Ok(out.body)
    }
}
#[test]
fn subtitles_keep_edits_and_shift_next_clip() {
    use crate::Word;
    let t = Transcript {
        language: "fa".into(),
        duration: 4.,
        words: ["سلام", "دنیا", "امروز"]
            .into_iter()
            .enumerate()
            .map(|(i, text)| Word {
                text: text.into(),
                start: i as f32,
                end: i as f32 + 0.6,
                join: false,
            })
            .collect(),
    };
    let mut doc = Document::from_transcript(&t);
    doc.replace("سلام دوستان امروز".into());
    let mut result = Captions::default();
    for _ in 0..2 {
        result.append(&t, &doc, &[0, 0, 1]);
    }
    assert_eq!(result.next, 4);
    assert_eq!(result.body.matches("سلام دوستان").count(), 2);
    assert!(result.body.contains("3\n00:00:04,000 --> 00:00:05,600"));
    assert!(result.body.contains("4\n00:00:06,000"));
    assert_eq!(clock(3_661_123), "01:01:01,123");
}

fn ass_clock(ms: u64) -> String {
    let cs = (ms + 5) / 10;
    format!(
        "{}:{:02}:{:02}.{:02}",
        cs / 360000,
        cs / 6000 % 60,
        cs / 100 % 60,
        cs % 100
    )
}
impl Library {
    /// Short-form captions use a separate event for each highlighted word.
    /// Each label comes from the current edited span and can never supply ASS commands.
    pub fn active_subtitles(&self, sheet: i64) -> Result<String> {
        let mut out = String::from(
            "[Script Info]\nScriptType: v4.00+\nPlayResX: 1080\nPlayResY: 1920\nWrapStyle: 0\n\n[V4+ Styles]\nFormat: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding\nStyle: Word,Vazirmatn,68,&H00FFFFFF,&H0026BCFF,&H00161212,&H80000000,-1,0,0,0,100,100,0,0,1,4,1,2,70,70,290,1\n\n[Events]\nFormat: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text\n",
        );
        let mut offset = 0;
        for e in self.recent()?.iter().rev().filter(|e| e.sheet == sheet) {
            let t = self.load(e)?;
            let doc = self.document(e.id, &t)?;
            let units: Vec<_> = doc.body.encode_utf16().collect();
            let slots = self.word_slots(e.id)?;
            let mut start = 0;
            while start < t.words.len() {
                let mut end = start + 1;
                while end < t.words.len()
                    && end - start < 5
                    && slots.get(end) == slots.get(start)
                    && t.words[end].start - t.words[end - 1].end < 0.6
                    && !t.words[end - 1].text.ends_with(['.', '؟', '?', '!'])
                {
                    end += 1
                }
                let labels = (start..end)
                    .map(|i| {
                        let (a, b) = doc.spans[i];
                        String::from_utf16_lossy(
                            units.get(a as usize..b as usize).unwrap_or_default(),
                        )
                        .replace(['{', '}', '\\', '\n', '\r'], " ")
                    })
                    .collect::<Vec<_>>();
                for (i, w) in t.words[start..end].iter().enumerate() {
                    if labels[i].trim().is_empty() {
                        continue;
                    }
                    let mut line = String::new();
                    for (n, label) in labels.iter().enumerate() {
                        if n > 0 && !t.words[start + n].join {
                            line.push(' ')
                        }
                        if i == n {
                            line.push_str(r"{\1c&H26BCFF&}")
                        }
                        line.push_str(label);
                        if i == n {
                            line.push_str(r"{\r}")
                        }
                    }
                    let a = offset + ms(w.start as f64);
                    let b = (offset + ms(w.end as f64)).max(a + 10);
                    writeln!(
                        out,
                        "Dialogue: 0,{},{},Word,,0,0,0,,{}",
                        ass_clock(a),
                        ass_clock(b),
                        line
                    )?;
                }
                start = end;
            }
            offset += ms(t.duration);
        }
        ensure!(out.contains("Dialogue: "), "No timed words available");
        Ok(out)
    }
}
