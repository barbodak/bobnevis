//! Extractive titles and tags. Phrase statistics provide a shortlist and the
//! complete fallback when the optional embedding table is unavailable.
use super::bina::{self, Bina};
use regex::Regex;
use std::{
    collections::{HashMap, HashSet},
    sync::LazyLock,
};

static WORDS: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"[\p{L}\p{N}_\u200c]+").unwrap());
static STOP: LazyLock<HashSet<&str>> =
    LazyLock::new(|| include_str!("stopwords.txt").split_whitespace().collect());

#[derive(Debug, Default, PartialEq)]
pub struct Suggestions {
    pub title: Option<String>,
    pub tags: Vec<String>,
}

#[derive(Default)]
pub struct Frequencies {
    documents: usize,
    counts: HashMap<String, usize>,
}

fn key(word: &str) -> String {
    bina::normalize(word).replace(' ', "")
}

fn eligible(word: &str) -> bool {
    (3..=56).contains(&word.chars().count())
        && !STOP.contains(word)
        && word.chars().all(char::is_alphabetic)
        && ![
            "میکن",
            "میخو",
            "میتون",
            "میدون",
            "نمیتون",
            "نمیدون",
            "نمیشه",
            "میگفت",
        ]
        .iter()
        .any(|prefix| word.starts_with(prefix))
}

struct Occurrences {
    first: usize,
    count: usize,
    last_block: usize,
    blocks: usize,
}

struct Candidate<'a> {
    terms: &'a [String],
    label: String,
    score: f64,
    first: usize,
}

fn standardize(mut values: Vec<f64>) -> Vec<f64> {
    let n = values.len() as f64;
    let mean = values.iter().sum::<f64>() / n;
    let deviation = (values.iter().map(|x| (x - mean).powi(2)).sum::<f64>() / n).sqrt();
    for x in &mut values {
        *x = (*x - mean) / (deviation + 1e-6);
    }
    values
}

impl Frequencies {
    pub fn observe(&mut self, text: &str) {
        self.documents += 1;
        let unique: HashSet<_> = WORDS.find_iter(text).map(|w| key(w.as_str())).collect();
        for word in unique {
            *self.counts.entry(word).or_default() += 1;
        }
    }

    pub fn suggest(&self, text: &str) -> Suggestions {
        self.rank(text, bina::MODEL.as_ref())
    }

    fn rank(&self, text: &str, model: Option<&Bina>) -> Suggestions {
        let words: Vec<_> = WORDS.find_iter(text).collect();
        let keys: Vec<_> = words.iter().map(|w| key(w.as_str())).collect();
        let mut counts = HashMap::new();
        for term in &keys {
            *counts.entry(term).or_insert(0usize) += 1;
        }
        let weights: HashMap<_, _> = counts
            .into_iter()
            .filter(|(k, _)| eligible(k))
            .map(|(k, count)| {
                let df = self.counts.get(k).copied().unwrap_or_default();
                let rarity = ((self.documents + 7) as f64 / (df + 2) as f64).ln();
                (k, rarity.powf(0.65) * (count as f64).ln_1p().powf(0.8))
            })
            .collect();

        // Never join across punctuation, a new paragraph or a rejected word.
        let mut spans = HashMap::new();
        for i in 0..keys.len() {
            for j in i..(i + 4).min(keys.len()) {
                if !weights.contains_key(&keys[j]) || keys[i..j].contains(&keys[j]) {
                    break;
                }
                if j > i {
                    let gap = &text[words[j - 1].end()..words[j].start()];
                    if !gap.trim().is_empty() || gap.contains(['\n', '\r']) {
                        break;
                    }
                }
                let span = spans.entry(&keys[i..=j]).or_insert(Occurrences {
                    first: i,
                    count: 0,
                    last_block: i / 88,
                    blocks: 1,
                });
                span.count += 1;
                if i / 88 != span.last_block {
                    span.blocks += 1;
                    span.last_block = i / 88;
                }
            }
        }
        let mut groups = [Vec::new(), Vec::new()];
        for (terms, span) in spans {
            let first = span.first;
            let score = terms.iter().map(|k| weights[k]).sum::<f64>()
                / (terms.len() as f64).powf(0.75)
                * (1.0
                    + 0.18 * (span.count as f64).ln()
                    + 0.33 * (span.blocks as f64).ln()
                    + 0.16 * (-(first as f64) / 40.0).exp());
            let label = words[first..first + terms.len()]
                .iter()
                .map(|w| w.as_str())
                .collect::<Vec<_>>()
                .join(" ");
            if label.chars().count() <= 56 {
                groups[usize::from(terms.len() > 1)].push(Candidate {
                    terms,
                    label,
                    score,
                    first,
                });
            }
        }
        let mut choices = Vec::with_capacity(80);
        for (mut group, limit) in groups.into_iter().zip([24, 56]) {
            // Stable ties reproduce the original candidate traversal.
            group.sort_unstable_by(|a, b| {
                b.score
                    .total_cmp(&a.score)
                    .then(a.first.cmp(&b.first))
                    .then(a.terms.len().cmp(&b.terms.len()))
            });
            choices.extend(group.into_iter().take(limit));
        }
        if choices.is_empty() {
            return Suggestions::default();
        }
        let mut scores = standardize(choices.iter().map(|c| c.score.ln()).collect());
        if let Some(model) = model {
            let similarity = model.relevance(text, choices.iter().map(|c| c.label.as_str()));
            for (score, relevance) in scores.iter_mut().zip(standardize(similarity)) {
                *score = 0.6 * *score + relevance;
            }
        }
        let mut order: Vec<_> = (0..choices.len()).collect();
        order.sort_by(|&a, &b| scores[b].total_cmp(&scores[a]));
        let title = order
            .iter()
            .map(|&i| &choices[i])
            .find(|c| c.terms.len() >= 2)
            .map(|c| c.label.clone());
        let mut tags = Vec::new();
        let mut used = HashSet::new();
        for i in order {
            let c = &choices[i];
            if c.terms.len() <= 2 && !c.terms.iter().any(|k| used.contains(k)) {
                tags.push(c.label.replace(' ', "-"));
                used.extend(c.terms.iter());
                if tags.len() == 3 {
                    break;
                }
            }
        }
        Suggestions { title, tags }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn fallback_preserves_spelling_and_boundaries() {
        let f = Frequencies::default();
        for text in [
            "",
            "سلام خب",
            "the and we",
            "Tokyo. Osaka",
            "Tokyo\nOsaka",
            "Tokyo Tokyo",
        ] {
            assert_eq!(f.rank(text, None).title, None);
        }
        let result = f.rank("كتاب فارسی. کتاب فارسی؟", None);
        assert_eq!(result.title.as_deref(), Some("كتاب فارسی"));
        assert_eq!(result.tags, ["كتاب-فارسی"]);
        let result = f.rank("Kernel latency. Apple. Java. Kernel latency.", None);
        assert_eq!(result.title.as_deref(), Some("Kernel latency"));
        assert_eq!(result.tags, ["Kernel-latency", "Apple", "Java"]);
    }
}
