import AppKit
import BobnevisDictation
import KeyboardShortcuts
import SwiftUI

/// Settings row that shows a shortcut as key caps, with a "Change" button that opens a
/// Raycast-style overlay: press the keys you want and they appear live.
struct ShortcutRow: View {
    @Environment(AppModel.self) private var app
    let title: LocalizedStringKey
    let name: KeyboardShortcuts.Name
    var defaultShortcut: KeyboardShortcuts.Shortcut?
    /// Allow a lone right ⌥ / right ⌘ / fn as the trigger (dictation only).
    var allowsSingleModifier = false
    @AppStorage(Prefs.Key.modifierTrigger) private var modifierTrigger = "none"
    @State private var recording = false
    @State private var refresh = 0

    var body: some View {
        HStack {
            Text(title)
            Spacer()
            HStack(spacing: 4) {
                if let shortcut = KeyboardShortcuts.getShortcut(for: name) {
                    ShortcutCaps(parts: ShortcutCaps.parts(of: shortcut), size: .small)
                } else {
                    Text("Not set").foregroundStyle(.secondary)
                }
                if allowsSingleModifier, let key = ModifierHotkey.Key(rawValue: modifierTrigger) {
                    Text("or").foregroundStyle(.secondary).font(.caption)
                    KeyCap(label: String(localized: String.LocalizationValue(key.displayName)))
                }
            }
            .id(refresh)
            Button("Change…") { recording = true }
        }
        .sheet(isPresented: $recording, onDismiss: { refresh += 1 }) {
            ShortcutRecorderOverlay(name: name, defaultShortcut: defaultShortcut,
                                    allowsSingleModifier: allowsSingleModifier) { recording = false }
        }
    }
}

/// Key caps for a shortcut, e.g. ⌥ F5.
struct ShortcutCaps: View {
    enum Size { case small, large }
    let parts: [String]
    var size: Size = .small

    static func parts(of shortcut: KeyboardShortcuts.Shortcut) -> [String] {
        let text = shortcut.description
        let symbols: Set<Character> = ["⌃", "⌥", "⇧", "⌘", "🌐"]
        var parts = text.filter { symbols.contains($0) }.map(String.init)
        let key = String(text.filter { !symbols.contains($0) })
        if !key.isEmpty { parts.append(key) }
        return parts
    }

    var body: some View {
        HStack(spacing: size == .large ? 10 : 4) {
            ForEach(Array(parts.enumerated()), id: \.offset) { _, part in
                if size == .large {
                    BigKeyCap(label: part).transition(.scale(scale: 0.4).combined(with: .opacity))
                } else {
                    KeyCap(label: part)
                }
            }
        }
        .environment(\.layoutDirection, .leftToRight)
    }
}

/// A chunky clay key for the recorder overlay.
struct BigKeyCap: View {
    let label: String
    var body: some View {
        Text(label)
            .font(.system(size: 26, weight: .semibold, design: .rounded))
            .foregroundStyle(Theme.ink)
            .frame(minWidth: 58, minHeight: 58)
            .padding(.horizontal, 6)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Theme.cardRaised)
                    .shadow(color: Theme.Palette.navy.opacity(0.22), radius: 0, y: 4)
                    .shadow(color: Theme.Palette.navy.opacity(0.10), radius: 10, y: 6)
            )
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.line, lineWidth: 0.5))
    }
}

/// "Press your shortcut" overlay. Shows held modifiers live, saves on the first real key
/// (or on releasing a lone right ⌥ / right ⌘ / fn when allowed). Esc cancels.
struct ShortcutRecorderOverlay: View {
    @Environment(AppModel.self) private var app
    let name: KeyboardShortcuts.Name
    var defaultShortcut: KeyboardShortcuts.Shortcut?
    var allowsSingleModifier = false
    var onClose: () -> Void

    @State private var held: [String] = []
    @State private var captured: [String]?
    @State private var message: String?
    @State private var monitor: Any?
    /// A lone modifier key that went down with nothing else pressed yet.
    @State private var loneModifier: ModifierHotkey.Key?

    var body: some View {
        VStack(spacing: Theme.Spacing.l) {
            Text(captured == nil ? "Press your shortcut" : "Saved")
                .font(Theme.Fonts.display(20))
                .foregroundStyle(Theme.ink)
                .contentTransition(.opacity)

            ZStack {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(Theme.background)
                    .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(captured == nil ? Theme.accent.opacity(0.5) : Color.green.opacity(0.6),
                                      style: StrokeStyle(lineWidth: 1.5, dash: captured == nil ? [6, 5] : [])))
                let shown = captured ?? held
                if shown.isEmpty {
                    Text("e.g. ⌥ F5")
                        .font(Theme.Fonts.ui(14))
                        .foregroundStyle(Theme.inkTertiary)
                } else {
                    HStack(spacing: 12) {
                        ShortcutCaps(parts: shown, size: .large)
                        if captured != nil {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 26))
                                .foregroundStyle(.green)
                                .transition(.scale.combined(with: .opacity))
                        }
                    }
                }
            }
            .frame(height: 110)
            .animation(Motion.jelly, value: captured ?? held)

            Text(message ?? hint)
                .font(Theme.Fonts.ui(12))
                .foregroundStyle(message == nil ? Theme.inkTertiary : Theme.recording)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                if let defaultShortcut {
                    Button("Reset to default") { save(defaultShortcut) }
                }
                Spacer()
                Button("Cancel") { close() }
            }
            .font(Theme.Fonts.ui(12))
        }
        .padding(Theme.Spacing.xl)
        .frame(width: 440)
        .background(Theme.card)
        .onAppear(perform: begin)
        .onDisappear(perform: end)
    }

    private var hint: String {
        allowsSingleModifier
            ? String(localized: "Hold modifiers (⌃ ⌥ ⇧ ⌘) and press a key, or tap right ⌥, right ⌘ or fn alone. Esc cancels.")
            : String(localized: "Hold modifiers (⌃ ⌥ ⇧ ⌘) and press a key. Esc cancels.")
    }

    // MARK: Recording

    private func begin() {
        app.dictation.suspendHotkeys()
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { event in
            handle(event) ? nil : event
        }
    }

    private func end() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        app.dictation.resumeHotkeys()
    }

    private func close() {
        end()
        onClose()
    }

    /// Returns true when the event was consumed.
    private func handle(_ event: NSEvent) -> Bool {
        guard captured == nil else { return true }
        switch event.type {
        case .flagsChanged:
            let flags = event.modifierFlags.intersection([.control, .option, .shift, .command, .function])
            held = Self.symbols(for: flags)
            let lone = ModifierHotkey.Key.allCases.first { Int64(event.keyCode) == $0.publicKeyCode }
            if let lone, flags.isEmpty == false, held.count == 1 {
                loneModifier = lone // went down alone
            } else if flags.isEmpty, let key = loneModifier {
                loneModifier = nil
                // Released with nothing else pressed: a single-key trigger.
                if allowsSingleModifier { saveSingle(key) }
            } else if held.count > 1 {
                loneModifier = nil
            }
            return true
        case .keyDown:
            loneModifier = nil
            let flags = event.modifierFlags.intersection([.control, .option, .shift, .command])
            if event.keyCode == 53, flags.isEmpty { close(); return true } // Esc
            guard let shortcut = KeyboardShortcuts.Shortcut(event: event) else { return true }
            let isFunctionKey = (122 ... 135).contains(Int(event.keyCode)) || [96, 97, 98, 99, 100, 101, 103, 105, 106, 107, 109, 111, 113, 118, 120].contains(Int(event.keyCode))
            guard !flags.isEmpty || isFunctionKey else {
                message = String(localized: "Add a modifier like ⌥ or ⌘, so normal typing isn't caught.")
                return true
            }
            save(shortcut)
            return true
        default:
            return false
        }
    }

    private func save(_ shortcut: KeyboardShortcuts.Shortcut) {
        KeyboardShortcuts.setShortcut(shortcut, for: name)
        if allowsSingleModifier { // a key combo replaces a single-key trigger
            UserDefaults.standard.set("none", forKey: Prefs.Key.modifierTrigger)
        }
        finish(ShortcutCaps.parts(of: shortcut))
    }

    private func saveSingle(_ key: ModifierHotkey.Key) {
        UserDefaults.standard.set(key.rawValue, forKey: Prefs.Key.modifierTrigger)
        finish([String(localized: String.LocalizationValue(key.displayName))])
    }

    private func finish(_ parts: [String]) {
        withAnimation(Motion.jelly) { captured = parts }
        message = nil
        Task {
            try? await Task.sleep(for: .seconds(0.8))
            close()
        }
    }

    static func symbols(for flags: NSEvent.ModifierFlags) -> [String] {
        var parts: [String] = []
        if flags.contains(.function) { parts.append("fn") }
        if flags.contains(.control) { parts.append("⌃") }
        if flags.contains(.option) { parts.append("⌥") }
        if flags.contains(.shift) { parts.append("⇧") }
        if flags.contains(.command) { parts.append("⌘") }
        return parts
    }
}
