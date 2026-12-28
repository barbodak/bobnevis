use std::collections::HashMap;

pub(crate) fn filler(w: &str) -> bool {
    matches!(
        w,
        "a" | "an"
            | "as"
            | "at"
            | "we"
            | "or"
            | "to"
            | "this"
            | "the"
            | "and"
            | "you"
            | "my"
            | "for"
            | "on"
            | "of"
            | "is"
            | "was"
            | "i"
            | "are"
            | "in"
            | "that"
            | "so"
            | "it"
            | "um"
            | "hello"
            | "hi"
            | "everyone"
            | "today"
            | "like"
            | "okay"
            | "well"
            | "سلام"
            | "خب"
            | "خوب"
            | "یعنی"
            | "که"
            | "به"
            | "از"
            | "یه"
            | "یک"
            | "توی"
            | "و"
            | "است"
            | "این"
            | "اون"
            | "با"
            | "ما"
            | "برای"
            | "را"
            | "رو"
            | "در"
            | "من"
            | "دوستان"
            | "حالا"
            | "بعد"
            | "مثلا"
            | "مثلاً"
            | "امروز"
            | "خیلی"
            | "بله"
    )
}

/// Only repeated phrases in different sentences qualify. Use the first surface
/// spelling even if the matching key folds Arabic and Persian letter variants.
pub fn suggest(text: &str, fallback: &str) -> String {
    let mut phrases = HashMap::new();
    for (n, line) in text
        .split(['.', '!', '?', '؟', '\n', '؛', ',', '،', ';', ':'])
        .enumerate()
    {
        let words: Vec<_> = line
            .split_whitespace()
            .map(|w| w.trim_matches(|c: char| !c.is_alphanumeric()))
            .filter(|w| !w.is_empty())
            .collect();
        let keys: Vec<_> = words
            .iter()
            .map(|w| w.to_lowercase().replace('ي', "ی").replace('ك', "ک"))
            .collect();
        for start in 0..keys.len() {
            if filler(&keys[start]) {
                continue;
            }
            for end in start + 2..=(start + 6).min(keys.len()) {
                if filler(&keys[end - 1]) {
                    continue;
                }
                let key = keys[start..end].join(" ");
                if key.chars().count() > 56 || !key.chars().any(char::is_alphabetic) {
                    continue;
                }
                let entry = phrases.entry(key).or_insert_with(|| {
                    (
                        0usize,
                        usize::MAX,
                        n,
                        words[start..end].join(" "),
                        end - start,
                    )
                });
                if entry.1 != n {
                    entry.0 += 1;
                    entry.1 = n;
                }
            }
        }
    }
    phrases
        .into_values()
        .filter(|v| v.0 > 1)
        .max_by_key(|v| {
            (
                v.0 * (v.4.min(4) + 3),
                std::cmp::Reverse(v.2),
                std::cmp::Reverse(v.4),
                v.3.clone(),
            )
        })
        .map(|v| v.3)
        .unwrap_or_else(|| fallback.to_owned())
}

#[test]
fn titles() {
    assert_eq!(
        suggest(
            "Hello everyone. Urban water systems work. Look at urban water systems.",
            "x"
        ),
        "Urban water systems"
    );
    assert_eq!(suggest("كتاب فارسی. کتاب فارسی؟", "x"), "كتاب فارسی");
    assert_eq!(suggest("Hello hello hello", "my file"), "my file");
}
