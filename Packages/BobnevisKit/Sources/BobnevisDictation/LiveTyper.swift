import AppKit
import ApplicationServices
import Carbon
import BobnevisCore
import Foundation

/// Types text into whatever app has keyboard focus, by posting synthetic key
/// events, and revises it with backspaces as the transcription changes.
///
/// Needs the Accessibility permission. Never types into password fields, and stops
/// as soon as the user switches to another app (the caller then falls back to
/// copying the text to the clipboard).
@MainActor
public final class LiveTyper {
    public enum State: Equatable {
        case idle
        case typing
        /// Focus moved to another app or a secure field; nothing more will be typed.
        case abandoned(String)
    }

    public private(set) var state: State = .idle
    /// What we believe is currently in the target field (since `begin`).
    public private(set) var typed = ""

    private var targetPID: pid_t?
    private var targetElement: AXUIElement?
    private var stripBidi = false
    /// Private state: our events don't inherit modifiers the user is physically holding
    /// (e.g. ⌥ during hold-to-talk would turn backspace into delete-word).
    private let source = CGEventSource(stateID: .privateState)

    /// Live passes may erase at most this many characters; bigger rewrites wait for `finish`.
    public var maxLiveErase = 24

    public init() {}

    // MARK: - Permission

    public static var isTrusted: Bool { AXIsProcessTrusted() }

    /// Shows the system "allow accessibility" prompt (once per app build).
    @discardableResult
    public static func requestTrust() -> Bool {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        return AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    public static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - Session

    /// Starts a session targeting the frontmost app. Returns false (with a reason in
    /// `state`) if typing there isn't possible.
    @discardableResult
    public func begin() -> Bool {
        typed = ""
        guard Self.isTrusted else {
            state = .abandoned("Bobnevis needs Accessibility permission to type into other apps.")
            return false
        }
        let front = NSWorkspace.shared.frontmostApplication
        targetPID = front?.processIdentifier
        targetElement = FocusInspector.focusedElement()
        stripBidi = FocusInspector.prefersPlainText(bundleID: front?.bundleIdentifier)
        if FocusInspector.focusedElementIsSecure() {
            state = .abandoned("This is a password field, so dictation is off here.")
            return false
        }
        state = .typing
        return true
    }

    /// Live update while the user is still talking. Only appends, or revises at most
    /// `maxLiveErase` characters; larger rewrites are deferred to `finish(with:)`.
    public func update(to target: String) {
        apply(target, final: false)
    }

    /// Final text: applies any correction, however large.
    public func finish(with target: String) {
        apply(target, final: true)
    }

    private func apply(_ target: String, final: Bool) {
        guard state == .typing else { return }
        guard focusUnchanged() else {
            state = .abandoned("Focus moved, so the rest was copied to the clipboard.")
            return
        }
        let desired = stripBidi ? PersianNormalizer.stripBidiControls(target) : target
        let edit = TypingEdit.between(typed: typed, target: desired)
        guard !edit.isEmpty else { return }
        if !final, edit.deleteCount > maxLiveErase { return }
        pressBackspace(times: edit.deleteCount)
        type(edit.insert)
        typed = desired
    }

    /// Same app and, when the app exposes it, the same focused text element.
    private func focusUnchanged() -> Bool {
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == targetPID else { return false }
        if let targetElement, let current = FocusInspector.focusedElement() {
            return CFEqual(targetElement, current)
        }
        return true
    }

    public func end() {
        state = .idle
        targetPID = nil
        targetElement = nil
    }

    // MARK: - Key events

    private func pressBackspace(times: Int) {
        guard times > 0 else { return }
        for i in 0 ..< times {
            postKey(code: 51, down: true)
            postKey(code: 51, down: false)
            if i % 8 == 7 { usleep(2000) }
        }
    }

    private func postKey(code: CGKeyCode, down: Bool) {
        let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down)
        event?.flags = []
        event?.post(tap: .cghidEventTap)
    }

    /// Posts text as unicode keyboard events, in small chunks (some apps drop long ones).
    private func type(_ text: String) {
        guard !text.isEmpty else { return }
        let units = Array(text.utf16)
        var index = 0
        while index < units.count {
            var end = min(index + 20, units.count)
            // Don't split a surrogate pair.
            if end < units.count, UTF16.isLeadSurrogate(units[end - 1]) { end -= 1 }
            var chunk = Array(units[index ..< end])
            for down in [true, false] {
                // Space (0x31), not "a" (0): apps that read the key code instead of the
                // unicode payload then insert a harmless space rather than a letter.
                guard let event = CGEvent(keyboardEventSource: source, virtualKey: 0x31, keyDown: down) else { continue }
                event.flags = []
                event.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: &chunk)
                event.post(tap: .cghidEventTap)
            }
            index = end
            usleep(4000) // let the target app keep up
        }
    }
}

/// Reads the focused UI element through the Accessibility API.
public enum FocusInspector {
    /// Apps that show bidi control characters literally instead of applying them.
    static let plainTextBundleIDs: Set<String> = [
        "com.apple.Terminal", "com.googlecode.iterm2", "dev.warp.Warp-Stable", "com.mitchellh.ghostty",
        "net.kovidgoyal.kitty", "io.alacritty", "com.github.wez.wezterm",
        "com.microsoft.VSCode", "com.todesktop.230313mzl4w4u92", "com.apple.dt.Xcode",
        "com.jetbrains.intellij", "com.sublimetext.4", "dev.zed.Zed",
    ]

    public static func prefersPlainText(bundleID: String?) -> Bool {
        guard let bundleID else { return false }
        return plainTextBundleIDs.contains(bundleID) || bundleID.hasPrefix("com.jetbrains.")
    }

    public static func focusedElement() -> AXUIElement? {
        let system = AXUIElementCreateSystemWide()
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let focused, CFGetTypeID(focused) == AXUIElementGetTypeID()
        else { return nil }
        return (focused as! AXUIElement)
    }

    public static func focusedElementIsSecure() -> Bool {
        if IsSecureEventInputEnabled() { return true }
        let system = AXUIElementCreateSystemWide()
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let focused, CFGetTypeID(focused) == AXUIElementGetTypeID()
        else { return false }
        let element = focused as! AXUIElement
        var subrole: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXSubroleAttribute as CFString, &subrole)
        return (subrole as? String) == (kAXSecureTextFieldSubrole as String)
    }

    /// Screen position of the text caret (bottom-left origin), if the app exposes it.
    public static func caretRect() -> CGRect? {
        let system = AXUIElementCreateSystemWide()
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let focused, CFGetTypeID(focused) == AXUIElementGetTypeID()
        else { return nil }
        let element = focused as! AXUIElement
        var rangeValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &rangeValue) == .success,
              let rangeValue
        else { return nil }
        var boundsValue: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(
            element, kAXBoundsForRangeParameterizedAttribute as CFString, rangeValue, &boundsValue) == .success,
              let boundsValue, CFGetTypeID(boundsValue) == AXValueGetTypeID()
        else { return nil }
        var rect = CGRect.zero
        guard AXValueGetValue(boundsValue as! AXValue, .cgRect, &rect), rect.width >= 0, rect.origin != .zero else { return nil }
        // AX uses top-left origin; convert to AppKit's bottom-left.
        if let screenHeight = NSScreen.screens.first?.frame.height {
            rect.origin.y = screenHeight - rect.origin.y - rect.height
        }
        return rect
    }
}
