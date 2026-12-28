// Display offsets use UTF-16 for native selection and do not alter ASR timings.
use crate::Transcript;
#[derive(Clone, Debug, Default)]
pub struct Document {
    pub body: String,
    pub spans: Vec<(u32, u32)>,
}
impl Document {
    pub fn from_transcript(t: &Transcript) -> Self {
        let mut d = Self::default();
        let mut cursor = 0;
        for (i, w) in t.words.iter().enumerate() {
            if i > 0 {
                let prev = &t.words[i - 1];
                let separator = if w.start - prev.end > 1.5 {
                    "\n\n"
                } else if w.join {
                    ""
                } else {
                    " "
                };
                d.body.push_str(separator);
                cursor += separator.len() as u32;
            }
            d.body.push_str(&w.text);
            let start = cursor;
            cursor += w.text.encode_utf16().count() as u32;
            d.spans.push((start, cursor));
        }
        d
    }
    pub fn replace(&mut self, text: String) {
        if self.body == text {
            return;
        }
        let mut prefix = 0;
        for (a, b) in self.body.chars().zip(text.chars()) {
            if a != b {
                break;
            }
            prefix += a.len_utf8();
        }
        let start = self.body[..prefix].encode_utf16().count() as u32;
        let old = &self.body[prefix..];
        let new = &text[prefix..];
        let suffix = old
            .chars()
            .rev()
            .zip(new.chars().rev())
            .take_while(|(a, b)| a == b)
            .map(|(a, _)| a.len_utf16())
            .sum::<usize>();
        let end = start + (old.encode_utf16().count() - suffix) as u32;
        let next = start + (new.encode_utf16().count() - suffix) as u32;
        for (a, b) in &mut self.spans {
            if *b <= start {
                continue;
            }
            if *a >= end {
                *a = *a - end + next;
                *b = *b - end + next;
            } else if *a <= start && *b >= end {
                *b = *b - end + next;
            } else {
                // A replacement across multiple words has no reliable timing.
                *a = 0;
                *b = 0;
            }
        }
        self.body = text;
    }
    pub fn word_at(&self, offset: u32) -> Option<usize> {
        self.spans
            .iter()
            .position(|&(a, b)| a <= offset && offset < b)
    }
}
#[test]
fn persian_edit_keeps_following_word() {
    let mut doc = Document {
        body: "در یک روز".into(),
        spans: vec![(0, 2), (3, 5), (6, 9)],
    };
    doc.replace("🌤 در یک روز".into());
    assert_eq!(doc.word_at(9), Some(2));
    doc.replace("🌤 در چند روز".into());
    assert_eq!(doc.word_at(6), Some(1));
    assert_eq!(doc.word_at(10), Some(2));
    doc.replace("روز".into());
    assert_eq!(doc.word_at(0), Some(2));
}
impl Document {
    /// Reuse stored UTF-16 offsets. For a replacement spanning several words,
    /// show the edited phrase between the nearest intact anchors.
    pub fn playback_span(&self, index: usize) -> Option<(u32, u32)> {
        let &(a, b) = self.spans.get(index)?;
        if b > a {
            return Some((a, b));
        }
        let start = index.saturating_sub(40);
        let end = (index + 41).min(self.spans.len());
        let intact = |&i: &usize| self.spans[i].1 > self.spans[i].0;
        let left = (start..index).rev().find(intact);
        let right = (index + 1..end).find(intact);
        // If a deletion leaves no phrase, keep the nearest available anchor.
        let (Some(left), Some(right)) = (left, right) else {
            return left.or(right).map(|i| self.spans[i]);
        };
        let a = self.spans[left].1;
        let b = self.spans[right].0;
        if b <= a {
            return Some(self.spans[left]);
        }
        // Never bisect a surrogate pair. Highlight the edited phrase as one unit.
        Some((a, b))
    }
}
#[test]
fn active_word_after_edit() {
    let mut d = Document {
        body: "one two three four".into(),
        spans: vec![(0, 3), (4, 7), (8, 13), (14, 18)],
    };
    assert_eq!(d.playback_span(1), Some((4, 7)));
    d.replace("one new 🌷 four".into());
    assert_eq!(d.playback_span(2), Some((3, 11)));
    assert_eq!(d.playback_span(3), Some((11, 15)));
    d.replace("onefour".into());
    assert_eq!(d.playback_span(2), Some((0, 3)));
    d.replace("four".into());
    assert_eq!(d.playback_span(0), Some((0, 4)));
    d.replace(String::new());
    assert_eq!(d.playback_span(0), None);
}
