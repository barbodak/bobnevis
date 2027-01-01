mod bina;
mod rank;
pub use rank::{Frequencies, Suggestions};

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

/// Suggest a standalone title without other library items as context.
pub fn suggest(text: &str, fallback: &str) -> String {
    Frequencies::default()
        .suggest(text)
        .title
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
