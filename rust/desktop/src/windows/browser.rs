// Chromium uses one HWND for many fields. Check the focused UI Automation
// element and its caret twice, keeping all COM objects on a single MTA thread.
use ::windows::Win32::{System::Com::*, UI::Accessibility::*};
use std::sync::mpsc;
use std::time::{Duration, Instant};
use windows_sys::Win32::{
    System::DataExchange::GetClipboardSequenceNumber,
    UI::{Input::KeyboardAndMouse::*, WindowsAndMessaging::*},
};

#[derive(Clone, Copy, PartialEq)]
pub struct Browser {
    foreground: usize,
    focus: usize,
    pid: u32,
}

fn browser() -> Option<Browser> {
    unsafe {
        let foreground = GetForegroundWindow();
        let mut info = GUITHREADINFO {
            cbSize: size_of::<GUITHREADINFO>() as u32,
            ..Default::default()
        };
        if foreground.is_null()
            || GetGUIThreadInfo(0, &mut info) == 0
            || info.hwndActive != foreground
            || info.hwndFocus.is_null()
        {
            return None;
        }
        let mut pid = 0;
        GetWindowThreadProcessId(info.hwndFocus, &mut pid);
        if pid == 0 || pid == std::process::id() {
            return None;
        }
        let mut buf = [0; 64];
        let n = GetClassNameW(info.hwndFocus, buf.as_mut_ptr(), buf.len() as i32);
        if n <= 0
            || !matches!(
                String::from_utf16_lossy(&buf[..n as usize]).as_str(),
                "Chrome_RenderWidgetHostHWND" | "Chrome_WidgetWin_1" | "Chrome_WidgetWin_0"
            )
        {
            return None;
        }
        Some(Browser {
            foreground: foreground as _,
            focus: info.hwndFocus as _,
            pid,
        })
    }
}

fn field(uia: &IUIAutomation) -> Option<(IUIAutomationElement, IUIAutomationTextRange)> {
    unsafe {
        let element = uia.GetFocusedElement().ok()?;
        let kind = element.CurrentControlType().ok()?;
        if (kind != UIA_EditControlTypeId && kind != UIA_DocumentControlTypeId)
            || !element.CurrentHasKeyboardFocus().ok()?.as_bool()
            || !element.CurrentIsEnabled().ok()?.as_bool()
            || element.CurrentIsPassword().ok()?.as_bool()
        {
            return None;
        }
        let text: IUIAutomationTextPattern = element.GetCurrentPatternAs(UIA_TextPatternId).ok()?;
        let selections = text.GetSelection().ok()?;
        if selections.Length().ok()? != 1 {
            return None;
        }
        let caret = selections.GetElement(0).ok()?;
        if caret
            .CompareEndpoints(
                TextPatternRangeEndpoint_Start,
                &caret,
                TextPatternRangeEndpoint_End,
            )
            .ok()?
            != 0
        {
            return None;
        }
        let readonly = if let Ok(value) =
            element.GetCurrentPatternAs::<IUIAutomationValuePattern>(UIA_ValuePatternId)
        {
            value.CurrentIsReadOnly().ok()?.as_bool()
        } else {
            bool::try_from(&caret.GetAttributeValue(UIA_IsReadOnlyAttributeId).ok()?).ok()?
        };
        (!readonly).then_some((element, caret))
    }
}

fn released() -> bool {
    [VK_CONTROL, VK_MENU, VK_SHIFT, VK_LWIN, VK_RWIN, VK_V]
        .into_iter()
        .all(|vk| unsafe { GetAsyncKeyState(vk as i32) >= 0 })
}

struct Apartment;
impl Drop for Apartment {
    fn drop(&mut self) {
        unsafe { CoUninitialize() }
    }
}

fn verify(target: Browser, ready: mpsc::Receiver<()>) -> Option<Browser> {
    unsafe {
        CoInitializeEx(None, COINIT_MULTITHREADED).ok().ok()?;
        let _apartment = Apartment;
        let uia: IUIAutomation =
            CoCreateInstance(&CUIAutomation8, None, CLSCTX_INPROC_SERVER).ok()?;
        let (original, at) = field(&uia)?;
        if browser()? != target {
            return None;
        }
        ready.recv_timeout(Duration::from_secs(30)).ok()?;
        // Never send Alt+Shift+Ctrl+V when the stop shortcut is still held.
        let deadline = Instant::now() + Duration::from_millis(650);
        while !released() {
            if Instant::now() >= deadline {
                return None;
            }
            std::thread::sleep(Duration::from_millis(15));
        }
        let (current, now) = field(&uia)?;
        (uia.CompareElements(&original, &current).ok()?.as_bool()
            && at.Compare(&now).ok()?.as_bool()
            && browser()? == target)
            .then_some(target)
    }
}

pub struct Pending {
    ready: mpsc::Sender<()>,
    result: mpsc::Receiver<Browser>,
}
impl Pending {
    pub fn capture() -> Option<Self> {
        let target = browser()?;
        let (ready, wait) = mpsc::channel();
        let (send, result) = mpsc::channel();
        std::thread::Builder::new()
            .name("dictation-focus".into())
            .spawn(move || {
                if let Some(target) = verify(target, wait) {
                    let _ = send.send(target);
                }
            })
            .ok()?;
        Some(Self { ready, result })
    }
    // A slow or unresponsive provider can only cause a clipboard fallback.
    // The worker has no access to the transcript and never generates input.
    pub fn validate(self) -> Option<Browser> {
        self.ready.send(()).ok()?;
        self.result.recv_timeout(Duration::from_millis(1200)).ok()
    }
}

impl Browser {
    pub fn paste(self, text: &str, cx: &mut gpui::App) -> bool {
        if text.contains('\0') || browser() != Some(self) || !released() {
            return false;
        }
        cx.write_to_clipboard(gpui::ClipboardItem::new_string(text.to_owned()));
        let seq = unsafe { GetClipboardSequenceNumber() };
        if seq == 0 || cx.read_from_clipboard().and_then(|v| v.text()).as_deref() != Some(text) {
            return false;
        }
        self.paste_keys(seq)
    }

    fn paste_keys(self, seq: u32) -> bool {
        let key = |vk, flags| INPUT {
            r#type: INPUT_KEYBOARD,
            Anonymous: INPUT_0 {
                ki: KEYBDINPUT {
                    wVk: vk,
                    dwFlags: flags,
                    ..Default::default()
                },
            },
        };
        let keys = [
            key(VK_CONTROL, 0),
            key(VK_V, 0),
            key(VK_V, KEYEVENTF_KEYUP),
            key(VK_CONTROL, KEYEVENTF_KEYUP),
        ];
        unsafe {
            if browser() != Some(self) || !released() || GetClipboardSequenceNumber() != seq {
                return false;
            }
            let size = size_of::<INPUT>() as i32;
            let sent = SendInput(keys.len() as u32, keys.as_ptr(), size);
            // Release any keys we left down after a partial send. Never retry a paste.
            if (1..4).contains(&sent) {
                let up = if sent == 2 { &keys[2..] } else { &keys[3..] };
                SendInput(up.len() as u32, up.as_ptr(), size);
            }
            sent == 4
        }
    }
}

// The Windows job supplies its own isolated Edge profile, single text area,
// title nonce and clipboard. Never send input to a developer's real browser.
#[test]
#[ignore = "only run in the disposable Windows runner with windows/test-edge.ps1"]
fn edge_field() {
    assert_eq!(std::env::var("GITHUB_ACTIONS").as_deref(), Ok("true"));
    let nonce = std::env::var("BOBNEVIS_TEST_EDGE").unwrap();
    assert!(nonce.len() >= 32);
    let title = |target: Browser| {
        let mut buf = [0; 512];
        let n =
            unsafe { GetWindowTextW(target.foreground as _, buf.as_mut_ptr(), buf.len() as i32) };
        String::from_utf16_lossy(&buf[..n.max(0) as usize])
    };
    let deadline = Instant::now() + Duration::from_secs(20);
    let target = loop {
        if let Some(b) = browser()
            && title(b).contains(&nonce)
        {
            break b;
        }
        assert!(
            Instant::now() < deadline,
            "Edge fixture did not receive focus"
        );
        std::thread::sleep(Duration::from_millis(100));
    };
    let validated = loop {
        if let Some(b) = Pending::capture().and_then(Pending::validate) {
            break b;
        }
        assert!(Instant::now() < deadline, "No editable Edge caret");
        std::thread::sleep(Duration::from_millis(150));
    };
    assert!(validated == target && title(target).contains(&nonce));
    assert!(validated.paste_keys(unsafe { GetClipboardSequenceNumber() }));
    while !title(target).contains("received-") {
        assert!(Instant::now() < deadline, "Paste did not reach Edge");
        std::thread::sleep(Duration::from_millis(100));
    }
    // The test page focuses a password field after accepting the paste.
    assert!(Pending::capture().and_then(Pending::validate).is_none());
}
