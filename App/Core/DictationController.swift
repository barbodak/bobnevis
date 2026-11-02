import AppKit
import BobnevisCore
import BobnevisDictation
import BobnevisStorage
import Foundation
import KeyboardShortcuts
import Observation

extension KeyboardShortcuts.Name {
    /// Global dictation: tap to start/stop, or hold to talk.
    static let toggleDictation = Self("toggleDictation", default: .init(.space, modifiers: [.option]))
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
                message = reason
            } else {
                message = String(localized: "Copied to clipboard")
            }
        }
        typer.end()
        save(transcript, text: text)
        show(.done(message))
    }

    func cancel() {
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

    private func copyToClipboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
