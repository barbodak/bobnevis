import BobnevisCore
import BobnevisStorage
import Foundation
import Observation

/// Records from the microphone inside a project. The transcript streams into a
/// temporary card and is saved as an entry when recording stops. Audio is never written to disk.
@MainActor
@Observable
final class LiveRecorder {
    enum State: Equatable {
        case idle
        case starting
        case recording(projectID: UUID)
        case finishing(projectID: UUID)
    }

    private(set) var state: State = .idle
    private(set) var update = LiveUpdate(confirmed: "", tentative: "", elapsed: 0, level: 0)
    private(set) var errorMessage: String?

    @ObservationIgnored private weak var app: AppModel?
    @ObservationIgnored private var session: LiveTranscriptionSession?
    @ObservationIgnored private var startedAt = Date()

    init(app: AppModel) {
        self.app = app
    }

    func isRecording(in project: Project) -> Bool {
        switch state {
        case .recording(let id), .finishing(let id): return id == project.id
        default: return false
        }
    }

    var isBusy: Bool { state != .idle }

    func toggle(in project: Project) {
        if case .recording(let id) = state, id == project.id {
            Task { await stop() }
        } else if state == .idle {
            Task { await start(in: project) }
        }
    }

    func start(in project: Project, source: AudioSource? = nil) async {
        guard let app, state == .idle else { return }
        if app.dictation.isActive { return } // one microphone user at a time
        errorMessage = nil
        state = .starting
        let kind = AudioSourceKind(rawValue: UserDefaults.standard.string(forKey: Prefs.Key.recordingSource) ?? "") ?? .microphone
        if source == nil {
            if kind != .system, !(await MicrophoneCapture.requestPermission()) {
                errorMessage = String(localized: "Microphone access is off. Turn it on in System Settings → Privacy & Security → Microphone.")
                state = .idle
                return
            }
            if kind != .microphone, !SystemAudioCapture.hasPermission {
                SystemAudioCapture.requestPermission()
                if !SystemAudioCapture.hasPermission {
                    errorMessage = String(localized: "To record system audio, allow Bobnevis in System Settings → Privacy & Security → Screen & System Audio Recording, then reopen the app.")
                    SystemAudioCapture.openPermissionSettings()
                    state = .idle
                    return
                }
            }
        }
        let audioSource = source ?? kind.makeSource()
        if let system = audioSource as? SystemAudioCapture {
            system.onError = { [weak self] error in
                Task { @MainActor in self?.errorMessage = error.localizedDescription }
            }
        }
        do {
            let engine = try await app.readyEngine()
            let session = LiveTranscriptionSession(
                engine: engine,
                configuration: {
                    var c = LiveTranscriptionSession.Configuration(language: Prefs.language, silenceTimeout: nil, maxDuration: 3 * 60 * 60)
                    c.keepAudio = true // projects keep their recordings (dictation doesn't)
                    return c
                }(),
                source: audioSource)
            let normalizer = Prefs.normalizer(isolateLatin: false)
            session.onUpdate = { [weak self] update in
                Task { @MainActor in
                    var u = update
                    u.confirmed = normalizer.normalize(u.confirmed)
                    u.tentative = normalizer.normalize(u.tentative)
                    self?.update = u
                    if let self, let app = self.app, case .recording(let id) = self.state, let project = app.project(with: id) {
                        app.titler.update(project, liveText: u.confirmed)
                    }
                }
            }
            session.onAutoStop = { [weak self] _ in Task { @MainActor in await self?.stop() } }
            update = LiveUpdate(confirmed: "", tentative: "", elapsed: 0, level: 0)
            try session.start()
            self.session = session
            startedAt = Date()
            state = .recording(projectID: project.id)
        } catch {
            errorMessage = error.localizedDescription
            state = .idle
        }
    }

    func stop() async {
        guard let app, case .recording(let projectID) = state, let session else { return }
        state = .finishing(projectID: projectID)
        let transcript = await session.stop()
        self.session = nil
        if let project = app.project(with: projectID), !transcript.text.isEmpty {
            let normalizer = Prefs.normalizer(isolateLatin: false)
            let entry = Entry(kind: .live)
            entry.createdAt = startedAt
            var t = transcript
            t.segments = t.segments.map { TranscriptSegment(start: $0.start, end: $0.end, text: normalizer.normalize($0.text)) }
            entry.apply(t, text: normalizer.normalize(transcript.text), modelID: app.models.selectedModel.id)
            if !session.recordedAudio.isEmpty {
                entry.audioFileName = try? AudioLibrary.save(session.recordedAudio)
            }
            entry.project = project
            app.context.insert(entry)
            app.touch(project)
            if project.showSpeakers { app.speakers.enqueue(entry) }
        }
        state = .idle
    }
}
