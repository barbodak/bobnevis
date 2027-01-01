use super::{Code, Desktop, HotKey, Keystroke, Modifiers, Result, shortcuts};

pub fn default_key() -> HotKey {
    HotKey::new(Some(Modifiers::ALT | Modifiers::SHIFT), Code::KeyD)
}
pub fn label(key: HotKey) -> String {
    let mac = cfg!(target_os = "macos");
    let mut parts = Vec::new();
    for (flag, symbol, name) in [
        (Modifiers::CONTROL, "⌃", "Ctrl"),
        (Modifiers::ALT, "⌥", "Alt"),
        (Modifiers::SHIFT, "⇧", "Shift"),
        (Modifiers::SUPER, "⌘", "Super"),
    ] {
        if key.mods.contains(flag) {
            parts.push(if mac { symbol } else { name });
        }
    }
    let code = key.key.to_string();
    parts.push(
        code.strip_prefix("Key")
            .or_else(|| code.strip_prefix("Digit"))
            .unwrap_or(&code),
    );
    parts.join(if mac { " " } else { " + " })
}
pub fn parse(k: &Keystroke) -> Option<HotKey> {
    let m = k.modifiers;
    if !(m.platform || m.alt || m.control) || m.function {
        return None;
    }
    let mut mods = Modifiers::empty();
    mods.set(Modifiers::SUPER, m.platform);
    mods.set(Modifiers::CONTROL, m.control);
    mods.set(Modifiers::SHIFT, m.shift);
    mods.set(Modifiers::ALT, m.alt);
    let key = k.key.parse::<HotKey>().ok()?.key;
    if matches!(
        key,
        Code::Escape | Code::Tab | Code::Enter | Code::Backspace | Code::Delete
    ) {
        return None;
    }
    Some(HotKey::new(Some(mods), key)).filter(allowed)
}
pub fn allowed(key: &HotKey) -> bool {
    // The global shortcut must not intercept the paste it sends.
    !(cfg!(windows) && key.mods == Modifiers::CONTROL && key.key == Code::KeyV)
}
impl Desktop {
    pub fn unbind(&mut self) {
        if let Some(manager) = self.hotkeys.take() {
            let _ = manager.unregister(self.binding);
        }
    }
    pub fn bind(&mut self, choice: Option<HotKey>) -> Result<()> {
        self.unbind();
        self.voice.reset_key();
        let enabled = self.voice.trigger != "off" && std::env::var_os("BOBNEVIS_PREVIEW").is_none();
        let register = |key| {
            if enabled {
                shortcuts(self.events.clone(), key).map(Some)
            } else {
                Ok(None)
            }
        };
        let Some(key) = choice else {
            self.hotkeys = register(self.binding)?;
            return Ok(());
        };
        let result = register(key).and_then(|manager| {
            self.db.remember("binding", &key.to_string())?;
            Ok(manager)
        });
        match result {
            Ok(manager) => {
                self.binding = key;
                self.hotkeys = manager;
                Ok(())
            }
            Err(_) => {
                self.hotkeys = register(self.binding).ok().flatten();
                anyhow::bail!("این میان‌بر در دسترس نیست. ترکیب دیگری را امتحان کنید.")
            }
        }
    }
}
#[test]
fn shortcuts_round_trip() {
    for s in ["alt-shift-d", "alt-space", "ctrl-alt-m", "alt-f5"] {
        let binding = parse(&Keystroke::parse(s).unwrap()).unwrap();
        assert_eq!(binding.to_string().parse::<HotKey>().unwrap(), binding);
    }
    assert_eq!(
        parse(&Keystroke::parse("alt-shift-d").unwrap()),
        Some(default_key())
    );
    #[cfg(windows)]
    assert!(parse(&Keystroke::parse("ctrl-v").unwrap()).is_none());
    for s in ["x", "shift-d", "ctrl-escape"] {
        assert!(parse(&Keystroke::parse(s).unwrap()).is_none())
    }
}
