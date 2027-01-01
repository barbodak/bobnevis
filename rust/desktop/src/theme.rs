use gpui::WindowAppearance;
use std::cell::Cell;
#[derive(Clone, Copy, PartialEq, Eq)]
pub enum Appearance {
    System,
    Light,
    Dark,
}
impl Appearance {
    pub fn from_pref(s: Option<String>) -> Self {
        match s.as_deref() {
            Some("dark") => Self::Dark,
            Some("light") => Self::Light,
            _ => Self::System,
        }
    }
    pub fn key(self) -> &'static str {
        match self {
            Self::Dark => "dark",
            Self::Light => "light",
            Self::System => "system",
        }
    }
    pub fn apply(self, system: WindowAppearance) {
        let dark = self == Self::Dark
            || (self == Self::System
                && matches!(
                    system,
                    WindowAppearance::Dark | WindowAppearance::VibrantDark
                ));
        DARK.set(dark);
    }
}
// The app uses a single GPUI UI thread. Hover callbacks read the same palette as
// the document render. No shared mutable UI state on audio worker threads.
thread_local! {static DARK:Cell<bool>=const{Cell::new(false)};}
pub struct Palette {
    pub bg: u32,
    pub sidebar: u32,
    pub paper: u32,
    pub raised: u32,
    pub ink: u32,
    pub muted: u32,
    pub line: u32,
    pub accent: u32,
    pub selected: u32,
    pub hover: u32,
    pub active: u32,
    pub inverted: u32,
    pub on_accent: u32,
    pub warning: u32,
}
// Swift's snow, cream and navy, with a deeper orange for small controls.
const LIGHT: Palette = Palette {
    bg: 0xf7f5f1,
    sidebar: 0xefebe5,
    paper: 0xfffdf9,
    raised: 0xffffff,
    ink: 0x1c2340,
    muted: 0x646577,
    line: 0xded8d0,
    accent: 0xb54912,
    selected: 0xf4dcd4,
    hover: 0xe7e4df,
    active: 0x953807,
    inverted: 0x33394d,
    on_accent: 0xffffff,
    warning: 0xbf343a,
};
const NIGHT: Palette = Palette {
    bg: 0x141a2e,
    sidebar: 0x0f1426,
    paper: 0x1d2542,
    raised: 0x232c4d,
    ink: 0xf3eee7,
    muted: 0xb0afbb,
    line: 0x2c3558,
    accent: 0xf0732f,
    selected: 0x3c3040,
    hover: 0x29324d,
    active: 0xff924f,
    inverted: 0xf8cfb4,
    on_accent: 0x141a2e,
    warning: 0xe5484d,
};
pub fn dark() -> bool {
    DARK.get()
}
pub fn palette() -> &'static Palette {
    if dark() { &NIGHT } else { &LIGHT }
}
