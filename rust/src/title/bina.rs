//! CPU inference for SamModelLab/bina-embed-fa-12m, pinned in prepare.sh.
//! The table stays quantized. Only the rows used by a passage are scaled.
use anyhow::{Result, ensure};
use half::f16;
use regex::Regex;
use serde::Deserialize;
use std::{collections::HashMap, fs, path::Path, sync::LazyLock};
use unicode_normalization::UnicodeNormalization;

const DIM: usize = 256;
const VOCAB: usize = 48_000;
type Vector = [f32; DIM];

pub(super) static MODEL: LazyLock<Option<Bina>> =
    LazyLock::new(|| match Bina::load(&crate::models_dir()) {
        Ok(model) => Some(model),
        Err(error) => {
            eprintln!("Using statistical title and tag suggestions. Bina unavailable: {error}");
            None
        }
    });

#[derive(Deserialize)]
struct Tokenizer {
    model: WordPiece,
}
#[derive(Deserialize)]
struct WordPiece {
    vocab: HashMap<String, usize>,
    continuing_subword_prefix: String,
    max_input_chars_per_word: usize,
}

pub(super) struct Bina {
    tokenizer: WordPiece,
    scales: Vec<f32>,
    weights: Vec<u8>,
}

// Same letter folding as the pinned tokenizer, also used to match candidates.
pub(super) fn normalize(text: &str) -> String {
    text.nfc()
        .filter_map(|ch| {
            Some(match ch {
                '\u{610}'..='\u{61a}'
                | '\u{64b}'..='\u{65f}'
                | '\u{670}'
                | '\u{6d6}'..='\u{6ed}'
                | '\u{640}'
                | '\u{200b}'
                | '\u{200d}'..='\u{200f}'
                | '\u{feff}' => return None,
                'ي' | 'ى' => 'ی',
                'ك' => 'ک',
                'أ' | 'إ' | 'ٱ' => 'ا',
                'ؤ' => 'و',
                'ۀ' | 'ة' => 'ه',
                '۰'..='۹' => (b'0' + (ch as u32 - '۰' as u32) as u8) as char,
                '٠'..='٩' => (b'0' + (ch as u32 - '٠' as u32) as u8) as char,
                '٫' => '.',
                '٬' | '،' => ',',
                '؛' => ';',
                '؟' => '?',
                '«' | '»' => '"',
                '\u{200c}' | '\u{a0}' => ' ',
                c => c,
            })
        })
        .flat_map(char::to_lowercase)
        .collect()
}

impl Bina {
    fn load(dir: &Path) -> Result<Self> {
        let data = fs::read(dir.join("bina-int8.safetensors"))?;
        let (scales, offset) = Self::layout(&data)?;
        let tokenizer =
            serde_json::from_slice::<Tokenizer>(&fs::read(dir.join("bina-tokenizer.json"))?)?.model;
        ensure!(
            tokenizer.vocab.len() == VOCAB
                && tokenizer.vocab.values().all(|&id| id < VOCAB)
                && tokenizer.continuing_subword_prefix == "##"
                && tokenizer.max_input_chars_per_word == 100,
            "Unexpected Bina vocabulary"
        );
        let mut weights = data;
        weights.drain(..offset);
        Ok(Self {
            tokenizer,
            scales,
            weights,
        })
    }

    // Accept only this checkpoint's fixed safetensors schema.
    fn layout(data: &[u8]) -> Result<(Vec<f32>, usize)> {
        ensure!(data.len() >= 8, "Missing Bina header");
        let len = u64::from_le_bytes(data[..8].try_into()?) as usize;
        ensure!(
            len <= 4096 && data.len() == 8 + len + VOCAB * (2 + DIM),
            "Invalid Bina length"
        );
        let header: serde_json::Value = serde_json::from_slice(&data[8..8 + len])?;
        ensure!(
            header["scales"]
                == serde_json::json!({"dtype":"F16","shape":[VOCAB],"data_offsets":[0,2*VOCAB]})
                && header["embeddings_int8"]
                    == serde_json::json!({"dtype":"I8","shape":[VOCAB,DIM],"data_offsets":[2*VOCAB,(2+DIM)*VOCAB]}),
            "Unexpected Bina tensor layout"
        );
        let offset = 8 + len + 2 * VOCAB;
        let mut scales: Vec<_> = data[8 + len..offset]
            .as_chunks::<2>()
            .0
            .iter()
            .map(|&pair| f16::from_le_bytes(pair).to_f32())
            .collect();
        scales[..2].fill(0.0);
        ensure!(scales.iter().all(|s| s.is_finite()), "Invalid Bina scale");
        Ok((scales, offset))
    }

    // Greedy longest-match WordPiece. An unknown suffix invalidates the whole word.
    fn pieces(&self, word: &str, ids: &mut Vec<usize>) {
        if word.chars().count() > self.tokenizer.max_input_chars_per_word {
            ids.push(1);
            return;
        }
        let start = ids.len();
        let mut rest = word;
        let mut key = String::new();
        while !rest.is_empty() {
            key.clear();
            if rest.len() != word.len() {
                key.push_str("##");
            }
            let prefix = key.len();
            key.push_str(rest);
            loop {
                if let Some(&id) = self.tokenizer.vocab.get(&key) {
                    ids.push(id);
                    rest = &rest[key.len() - prefix..];
                    break;
                }
                key.pop();
                if key.len() == prefix {
                    ids.truncate(start);
                    ids.push(1);
                    return;
                }
            }
        }
    }

    fn encode(&self, text: &str) -> Vector {
        static EMPTY: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"\(\s*\)").unwrap());
        static TOKENS: LazyLock<Regex> =
            LazyLock::new(|| Regex::new(r"[^\s[:punct:]\p{P}]+|[[:punct:]\p{P}]").unwrap());
        let normalized = normalize(text);
        let text = EMPTY.replace_all(&normalized, " ");
        let mut ids = Vec::new();
        for token in TOKENS.find_iter(&text) {
            self.pieces(token.as_str(), &mut ids);
            if ids.len() >= 512 {
                break;
            }
        }
        let mut vector = [0.0; DIM];
        for id in ids.into_iter().take(512) {
            let scale = self.scales[id];
            let row = &self.weights[id * DIM..(id + 1) * DIM];
            for (v, &byte) in vector.iter_mut().zip(row) {
                *v += byte as i8 as f32 * scale;
            }
        }
        // Averaging and then normalizing is equivalent to normalizing the sum.
        let norm = vector.iter().map(|x| x * x).sum::<f32>().sqrt();
        if norm > 0.0 {
            for x in &mut vector {
                *x /= norm;
            }
        }
        vector
    }

    pub(super) fn relevance<'a>(
        &self,
        text: &str,
        phrases: impl Iterator<Item = &'a str>,
    ) -> Vec<f64> {
        let words: Vec<_> = text.split_whitespace().collect();
        let passages: Vec<_> = (0..words.len().saturating_sub(16).max(1))
            .step_by(72)
            .map(|i| self.encode(&words[i..(i + 88).min(words.len())].join(" ")))
            .collect();
        phrases
            .map(|phrase| {
                let query = self.encode(phrase);
                let mut sum = 0.0;
                let mut best = -1.0_f64;
                for passage in &passages {
                    let score = passage.iter().zip(&query).map(|(a, b)| a * b).sum::<f32>() as f64;
                    sum += score;
                    best = best.max(score);
                }
                0.72 * sum / passages.len() as f64 + 0.28 * best
            })
            .collect()
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn truncated_assets_fail_cleanly() {
        assert!(Bina::layout(&[]).is_err());
        assert!(Bina::layout(&[255; 64]).is_err());
    }
    #[test]
    #[ignore = "requires staged Bina assets"]
    fn model_card_and_normalization() {
        let model = Bina::load(&crate::models_dir()).unwrap();
        let scores = model.relevance(
            "capital of Iran",
            ["تهران پایتخت ایران است.", "امروز هوا آفتابی است."].into_iter(),
        );
        assert!(
            (scores[0] - 0.6647055).abs() < 0.0001 && (scores[1] - 0.10089283).abs() < 0.0001,
            "{scores:?}"
        );
        assert_eq!(model.encode("كِتاب‌ها ۱۲"), model.encode("کتاب ها 12"));
    }
}
