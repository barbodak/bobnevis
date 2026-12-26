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
