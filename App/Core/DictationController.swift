import AppKit
import BobnevisCore
import BobnevisDictation
import BobnevisStorage
import Foundation
import KeyboardShortcuts
import Observation

extension KeyboardShortcuts.Name {
    /// Global dictation: tap to start/stop, or hold to talk.
    static let toggleDictation = Self("toggleDictation", default: Self.defaultToggle)
    static let defaultToggle = KeyboardShortcuts.Shortcut(.f5, modifiers: [.option])
    /// Esc while dictating cancels (only registered during a session).
    static let cancelDictation = Self("cancelDictation", default: .init(.escape))
    /// Pastes the last dictation again (safety net when typing went to the wrong place).
    static let pasteLastDictation = Self("pasteLastDictation", default: .init(.v, modifiers: [.control, .command]))
}

/// Global dictation: the hotkey starts listening, words are typed live into the
/// focused text field of any app, and a small HUD shows what's happening.
@MainActor
@Observable
final class DictationController {
    enum Phase: Equatable {
        case idle
        case preparing
        case listening
        case finishing
        case done(String)      // short message shown briefly in the HUD
        case failed(String)
    }

    private(set) var phase: Phase = .idle
    private(set) var update = LiveUpdate(confirmed: "", tentative: "", elapsed: 0, level: 0)
    private(set) var targetAppName: String?

    @ObservationIgnored private weak var app: AppModel?
    @ObservationIgnored private let typer = LiveTyper()
    @ObservationIgnored private var session: LiveTranscriptionSession?
    @ObservationIgnored private var keyDownAt: Date?
    @ObservationIgnored private var startedAt = Date()
    @ObservationIgnored private var hud: DictationHUDController?
    @ObservationIgnored private var dismissTask: Task<Void, Never>?
    @ObservationIgnored private(set) var lastText = ""
    @ObservationIgnored private var modifierHotkey: ModifierHotkey?

    init(app: AppModel) {
        self.app = app
    }

    var isActive: Bool {
        switch phase {
        case .preparing, .listening, .finishing: return true
        default: return false
        }
    }

    /// Hooks up the global hotkey. Call once at launch.
    func install() {
        hud = DictationHUDController(controller: self)
        KeyboardShortcuts.onKeyDown(for: .toggleDictation) { [weak self] in self?.keyDown() }
        KeyboardShortcuts.onKeyUp(for: .toggleDictation) { [weak self] in self?.keyUp() }
        KeyboardShortcuts.onKeyDown(for: .cancelDictation) { [weak self] in
            guard let self, self.isActive else { return }
            self.cancel()
            self.show(.done(String(localized: "Cancelled")))
        }
        KeyboardShortcuts.disable(.cancelDictation)
        KeyboardShortcuts.onKeyDown(for: .pasteLastDictation) { [weak self] in self?.pasteLast() }
        Self.migrateDefaultShortcut()
        configureModifierTrigger()
    }

    /// One time: move people still on the old defaults (⌥Space + right ⌥) to ⌥F5.
    private static func migrateDefaultShortcut() {
        let key = "migratedToOptionF5"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        if KeyboardShortcuts.getShortcut(for: .toggleDictation) == .init(.space, modifiers: [.option]) {
            KeyboardShortcuts.setShortcut(KeyboardShortcuts.Name.defaultToggle, for: .toggleDictation)
        }
        if UserDefaults.standard.string(forKey: Prefs.Key.modifierTrigger) == "rightOption" {
            UserDefaults.standard.set("none", forKey: Prefs.Key.modifierTrigger)
        }
    }

    /// (Re)creates the single-modifier trigger from preferences. Needs Accessibility;
    /// called again when settings change or permission is granted.
    func configureModifierTrigger() {
        modifierHotkey?.stop()
        modifierHotkey = nil
        guard let raw = UserDefaults.standard.string(forKey: Prefs.Key.modifierTrigger),
              let key = ModifierHotkey.Key(rawValue: raw), LiveTyper.isTrusted else { return }
        let hotkey = ModifierHotkey(key: key)
        hotkey.onToggle = { [weak self] in self?.toggle() }
        hotkey.onHoldStart = { [weak self] in
            guard let self, !self.isActive else { return }
            Task { await self.start() }
        }
        hotkey.onHoldEnd = { [weak self] in
            guard let self, self.isActive else { return }
            Task { await self.stop() }
        }
        hotkey.onCancel = { [weak self] in
            guard let self, self.isActive else { return }
            self.cancel()
        }
        if hotkey.start() { modifierHotkey = hotkey }
    }

    /// While a new shortcut is being recorded, the current ones must not fire.
    func suspendHotkeys() {
        KeyboardShortcuts.disable(.toggleDictation, .pasteLastDictation)
        modifierHotkey?.stop()
        modifierHotkey = nil
    }

    func resumeHotkeys() {
        KeyboardShortcuts.enable(.toggleDictation, .pasteLastDictation)
        configureModifierTrigger()
    }

    // MARK: - Hotkey

    private func keyDown() {
        if isActive {
            Task { await stop() }
        } else {
            keyDownAt = Date()
            Task { await start() }
        }
    }

    private func keyUp() {
        // Hold-to-talk: a long press ends when the key is released.
        guard Prefs.holdToTalk, let downAt = keyDownAt else { return }
        keyDownAt = nil
        if Date().timeIntervalSince(downAt) > 0.6, isActive {
            Task { await stop() }
        }
    }

    // MARK: - Session

    func toggle() {
        if isActive { Task { await stop() } } else { Task { await start() } }
    }

    func start() async {
        guard let app, !isActive else { return }
        if app.recorder.isBusy {
            show(.failed(String(localized: "A recording is already running in Bobnevis.")))
            return
        }
        dismissTask?.cancel()
        KeyboardShortcuts.enable(.cancelDictation)
        Sound.start()
        targetAppName = NSWorkspace.shared.frontmostApplication?.localizedName
        update = LiveUpdate(confirmed: "", tentative: "", elapsed: 0, level: 0)
        phase = .preparing
        hud?.show()

        guard await MicrophoneCapture.requestPermission() else {
            show(.failed(String(localized: "Microphone access is off. Turn it on in System Settings.")))
            return
        }
        if !LiveTyper.isTrusted { LiveTyper.requestTrust() }

        do {
            let engine = try await app.readyEngine()
            // Typing may be impossible (no Accessibility permission, password field). We still
            // transcribe; the result goes to the clipboard.
            typer.begin()
            let session = LiveTranscriptionSession(
                engine: engine,
                configuration: .init(language: Prefs.language,
                                     silenceTimeout: Prefs.silenceTimeout,
                                     maxDuration: 5 * 60))
            session.onUpdate = { [weak self] update in
                Task { @MainActor in self?.handle(update) }
            }
            session.onAutoStop = { [weak self] _ in
                Task { @MainActor in await self?.stop() }
            }
            try session.start()
            self.session = session
            startedAt = Date()
            phase = .listening
        } catch {
            typer.end()
            show(.failed(error.localizedDescription))
        }
    }

    func stop() async {
        guard phase == .listening || phase == .preparing, let session else {
            if phase == .preparing { phase = .idle; hud?.hide() }
            return
        }
        phase = .finishing
        KeyboardShortcuts.disable(.cancelDictation)
        Sound.stop()
        let transcript = await session.stop()
        self.session = nil

        let text = normalized(transcript.text)
        var message: String
        if text.isEmpty {
            message = String(localized: "Didn't catch anything")
        } else if typer.state == .typing {
            typer.finish(with: text)
            message = String(localized: "Done")
        } else {
            copyToClipboard(PersianNormalizer.stripBidiControls(text))
            if !LiveTyper.isTrusted {
                message = String(localized: "Copied to clipboard. Allow Accessibility so Bobnevis can type for you.")
            } else if case .abandoned(let reason) = typer.state {
                switch reason {
                case .noPermission: message = String(localized: "Copied to clipboard. Allow Accessibility so Bobnevis can type for you.")
                case .secureField: message = String(localized: "Password field: the text was copied instead of typed.")
                case .focusMoved: message = String(localized: "Focus moved, so the rest was copied to the clipboard.")
                }
            } else {
                message = String(localized: "Copied to clipboard")
            }
        }
        typer.end()
        if !text.isEmpty { lastText = PersianNormalizer.stripBidiControls(text) }
        save(transcript, text: text)
        show(.done(message))
    }

    func cancel() {
        KeyboardShortcuts.disable(.cancelDictation)
        session?.cancel()
        session = nil
        typer.end()
        phase = .idle
        hud?.hide()
    }

    // MARK: - Helpers

    private func handle(_ raw: LiveUpdate) {
        guard phase == .listening else { return }
        var u = raw
        u.confirmed = normalized(raw.confirmed)
        u.tentative = normalized(raw.tentative)
        update = u
        // Type only what's stable: confirmed text plus the tentative words except the last
        // one (it changes most). The HUD shows everything, including the last word.
        var target = u.confirmed
        if Prefs.typeTentative {
            let words = raw.tentative.split(separator: " ")
            if words.count > 1 {
                target = normalized(raw.confirmed + " " + words.dropLast().joined(separator: " "))
            }
        }
        typer.update(to: target)
    }

    private func normalized(_ text: String) -> String {
        Prefs.normalizer(isolateLatin: true).normalize(text)
    }

    private func save(_ transcript: Transcript, text: String) {
        guard let app, Prefs.saveDictations, !text.isEmpty else { return }
        let project = app.dictationsProject()
        let entry = Entry(kind: .dictation, sourceName: targetAppName)
        entry.createdAt = startedAt
        entry.apply(transcript, text: PersianNormalizer.stripBidiControls(text), modelID: app.models.selectedModel.id)
        entry.project = project
        app.context.insert(entry)
        app.touch(project)
    }

    private func show(_ newPhase: Phase) {
        phase = newPhase
        hud?.show()
        dismissTask?.cancel()
        dismissTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(newPhase == .done(String(localized: "Done")) ? 0.9 : 2.6))
            guard !Task.isCancelled, let self, !self.isActive else { return }
            self.phase = .idle
            self.hud?.hide()
        }
    }

    #if DEBUG
    /// Shows the HUD in a given state with sample text (for UI review snapshots).
    func debugShowHUD(phase: Phase, confirmed: String, tentative: String) {
        if hud == nil { hud = DictationHUDController(controller: self) }
        self.phase = phase
        update = LiveUpdate(confirmed: confirmed, tentative: tentative, elapsed: 7, level: 0.35)
        hud?.show()
    }
    #endif

    /// Copies the last dictation and pastes it into the focused app.
    func pasteLast() {
        guard !lastText.isEmpty, !isActive else { return }
        copyToClipboard(lastText)
        let src = CGEventSource(stateID: .privateState)
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: src, virtualKey: 9, keyDown: down) // V
            e?.flags = .maskCommand
            e?.post(tap: .cghidEventTap)
        }
    }

    private func copyToClipboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

/// Subtle start/stop feedback sounds (can be turned off in Settings).
enum Sound {
    static func start() { play("Tink") }
    static func stop() { play("Pop") }
    private static func play(_ name: String) {
        guard UserDefaults.standard.bool(forKey: Prefs.Key.playSounds) else { return }
        NSSound(named: NSSound.Name(name))?.play()
    }
}
