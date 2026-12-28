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
            let a = (self.offset + start_ms).max(self.previous_end);
            let b = self.offset + end_ms.max(start_ms + 850).min(until).min(start_ms + 7000);
            let body = lines.join("\n");
            if b > a && !body.trim().is_empty() {
                self.next += 1;
                self.previous_end = b;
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
