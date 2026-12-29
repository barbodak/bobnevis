use crate::{Transcript, Word, library::Library};
pub struct Writing {
    digits: bool,
    spacing: bool,
}
impl Writing {
    pub fn from(db: &Library) -> Self {
        let on = |key| db.preference(key).ok().flatten().as_deref() != Some("off");
        Self {
            digits: on("digits"),
            spacing: on("spacing"),
        }
    }
    fn clean(&self, s: &str) -> String {
        s.chars()
            .map(|c| match c {
                'ك' => 'ک',
                'ي' | 'ى' => 'ی',
                '0'..='9' if self.digits => char::from_u32(0x6f0 + c as u32 - 48).unwrap(),
                '٠'..='٩' if self.digits => char::from_u32(0x6f0 + c as u32 - 0x660).unwrap(),
                _ => c,
            })
            .collect()
    }
    fn link(&self, a: &str, b: &str) -> bool {
        self.spacing
            && a.ends_with([
                'ا', 'آ', 'ب', 'پ', 'ت', 'ث', 'ج', 'چ', 'ح', 'خ', 'د', 'ذ', 'ر', 'ز', 'ژ', 'س',
                'ش', 'ص', 'ض', 'ط', 'ظ', 'ع', 'غ', 'ف', 'ق', 'ک', 'گ', 'ل', 'م', 'ن', 'و', 'ه',
                'ی',
            ])
            && b.starts_with(|c: char| c.is_alphabetic() && ('\u{600}'..='\u{6ff}').contains(&c))
            && (matches!(a, "می" | "نمی")
                || matches!(
                    b.trim_end_matches(['.', '،', '؟', '!']),
                    "ها" | "های" | "هایی" | "تر" | "ترین"
                ))
    }
    pub fn transcript(&self, t: &mut Transcript, slots: &[i64]) {
        if t.language != "fa" {
            return;
        }
        let mut prev = String::new();
        for (i, w) in t.words.iter_mut().enumerate() {
            let cleaned = self.clean(&w.text);
            let link =
                i > 0 && slots.get(i) == slots.get(i - 1) && !w.join && self.link(&prev, &cleaned);
            prev = cleaned.clone();
            w.text = if link {
                w.join = true;
                format!("\u{200c}{cleaned}")
            } else {
                cleaned
            };
        }
    }
    pub fn text(&self, s: &str) -> String {
        if !s.chars().any(|c| ('\u{600}'..='\u{6ff}').contains(&c)) {
            return s.into();
        }
        let cleaned = self.clean(s);
        let mut prev = "";
        let mut out = String::new();
        for word in cleaned.split(' ') {
            if !out.is_empty() {
                out.push(if self.link(prev, word) {
                    '\u{200c}'
                } else {
                    ' '
                })
            }
            out.push_str(word);
            prev = word;
        }
        out
    }
}
fn token(text: &str) -> String {
    text.chars()
        .filter(|c| c.is_alphanumeric())
        .map(|c| match c {
            'ك' => 'ک',
            'ي' | 'ى' => 'ی',
            _ => c.to_ascii_lowercase(),
        })
        .collect()
}
// A room reflection may be too distorted to subtract in the waveform.
// Require a multi-word match at almost the same time. Preserve interjections,
// later repetitions and any independent continuation on the microphone.
fn remove_bleed(system: &[Word], mic: &mut Vec<Word>) {
    if system.is_empty() || mic.is_empty() {
        return;
    }
    let reference: Vec<_> = system.iter().map(|w| token(&w.text)).collect();
    let local: Vec<_> = mic.iter().map(|w| token(&w.text)).collect();
    let mut matched = vec![false; mic.len()];
    let mut i = 0;
    let mut first = 0;
    while i < mic.len() {
        while first < system.len() && system[first].start < mic[i].start - 0.32 {
            first += 1;
        }
        let mut best = 0;
        for j in first..system.len() {
            let delay = mic[i].start - system[j].start;
            if delay < -0.2 {
                break;
            }
            let mut n = 0;
            while i + n < mic.len()
                && j + n < system.len()
                && !local[i + n].is_empty()
                && local[i + n] == reference[j + n]
                && (mic[i + n].start - system[j + n].start - delay).abs() < 0.27
                && (n == 0 || mic[i + n].start - mic[i + n - 1].end < 0.7)
            {
                n += 1;
            }
            best = best.max(n);
        }
        if best >= 3 || (best == 2 && local[i].chars().count() + local[i + 1].chars().count() >= 7)
        {
            matched[i..i + best].fill(true);
            i += best;
        } else {
            i += 1
        }
    }
    let mut flags = matched.into_iter();
    mic.retain(|_| !flags.next().unwrap());
}
// Require actual, distinct word activity on both channels. A turn's outer
// bounds include breathing pauses, punctuation and timestamp jitter.
fn concurrent(left: &[Word], right: &[Word]) -> bool {
    let (mut i, mut j, mut duration) = (0, 0, 0.);
    while i < left.len() && j < right.len() {
        let a = &left[i];
        let b = &right[j];
        let overlap = a.end.min(b.end) - a.start.max(b.start);
        if overlap > 0. && token(&a.text) != token(&b.text) {
            duration += overlap;
            if duration >= 0.18 {
                return true;
            }
        }
        if a.end <= b.end { i += 1 } else { j += 1 }
    }
    false
}
/// Finish a whole phrase before switching tracks, even during overlap.
pub fn combine(a: Transcript, mut b: Transcript) -> (Transcript, Vec<i64>) {
    remove_bleed(&a.words, &mut b.words);
    let duration = a.duration.max(b.duration);
    let language = if a.language == "fa" || b.language == "fa" {
        "fa"
    } else {
        "en"
    }
    .to_owned();
    let mut turns: Vec<(i64, Vec<Word>, bool)> = vec![];
    for (slot, t) in [(1, a), (2, b)] {
        for w in t.words {
            if turns.last().is_none_or(|(s, v, _)| {
                *s != slot
                    || v.last().is_some_and(|p| {
                        w.start - p.end > 0.65
                            || p.text.ends_with(['.', '!', '؟', '?'])
                            || w.start - v[0].start > 9.
                    })
            }) {
                turns.push((slot, vec![], false))
            }
            turns.last_mut().unwrap().1.push(w);
        }
    }
    turns.sort_by(|x, y| x.1[0].start.total_cmp(&y.1[0].start));
    let mut last = [None::<usize>; 2];
    for i in 0..turns.len() {
        let side = (turns[i].0 - 1) as usize;
        if let Some(j) = last[1 - side]
            && turns[j].1.last().unwrap().end > turns[i].1[0].start
            && concurrent(&turns[j].1, &turns[i].1)
        {
            turns[i].2 = true;
            turns[j].2 = true
        }
        last[side] = Some(i);
    }
    let mut words = vec![];
    let mut slots = vec![];
    for (s, mut v, overlap) in turns {
        v[0].join = false;
        slots.extend(std::iter::repeat_n(
            if overlap { s + 2 } else { s },
            v.len(),
        ));
        words.append(&mut v);
    }
    (
        Transcript {
            language,
            words,
            duration,
        },
        slots,
    )
}
#[test]
fn writing() {
    let opts = Writing {
        digits: true,
        spacing: true,
    };
    assert_eq!(opts.text("مي روم كتاب ها 12"), "می‌روم کتاب‌ها ۱۲");
    assert_eq!(opts.text("test 12"), "test 12");
}

#[test]
fn overlap_and_recovery() -> anyhow::Result<()> {
    let mut db = Library::open(std::path::Path::new(":memory:"))?;
    let root = db.create_note("Lecture")?;
    let path = std::env::temp_dir().join(format!("Recording-{}.wav", std::process::id()));
    let file = std::fs::File::create_new(&path)?;
    db.register_capture(&path, Some(root.id), "Lecture")?;
    let (parent, _, pid, failed) = db.capture_info(&path)?.unwrap();
    assert_eq!(parent, Some(root.id));
    assert!(!failed);
    assert!(!db.delete_sheet(root.id).is_ok());
    assert!(db.claim_capture(&path, pid)?);
    let talk = |start: f32, text: &str| Transcript {
        duration: 4.,
        language: "en".into(),
        words: text
            .split_whitespace()
            .enumerate()
            .map(|(i, s)| Word {
                text: s.into(),
                join: false,
                start: start + i as f32,
                end: start + i as f32 + 0.9,
            })
            .collect(),
    };
    let (echo, ids) = combine(
        talk(0., "مکانیزم در حقیقت چه کار کنه؟"),
        talk(0.12, "مکانیزم در حقیقت چه کار کنه"),
    );
    assert_eq!(echo.text(), "مکانیزم در حقیقت چه کار کنه؟");
    assert_eq!(ids, vec![1; 6]);
    let (repeat, _) = combine(talk(0., "another example"), talk(0.5, "another example"));
    assert_eq!(repeat.words.len(), 4);
    let (mixed, _) = combine(
        talk(0., "a sample sentence."),
        talk(0.1, "A sample sentence then my reply"),
    );
    assert_eq!(mixed.text(), "a sample sentence. then my reply");
    assert_eq!(combine(talk(0., "one"), talk(0.84, "two")).1, [1, 2]);
    assert_eq!(
        combine(talk(0., "hello again"), talk(2., "hello again")).1,
        [1, 1, 2, 2]
    );
    let (t, slots) = combine(talk(0., "one two"), talk(0.6, "three four"));
    assert_eq!(t.text(), "one two three four");
    assert_eq!(slots, [3, 3, 4, 4]);
    let e = db.store_tracks(&path, &t, true, parent, &slots)?;
    assert_eq!(db.speaker_count(root.id)?, 2);
    assert_eq!(db.word_slots(e.id)?, slots);
    assert!(db.pending()?.is_empty());
    assert!(db.capture_info(&path)?.is_none());
    let styled = db.active_subtitles(root.id)?;
    assert_eq!(styled.matches("Dialogue: ").count(), 4);
    assert!(styled.contains(r"{\1c&H26BCFF&}three{\r}"));
    db.delete_sheet(root.id)?;
    assert!(db.recent()?.is_empty());
    drop(file);
    std::fs::remove_file(path)?;
    Ok(())
}
