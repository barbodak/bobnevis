import AppKit
import AVFoundation
import BobnevisCore
import BobnevisStorage
import Foundation
import Observation

/// Records inside a project, in one of two ways:
/// - Record now, transcribe after (default): audio streams straight to disk and nothing is
///   transcribed until you stop, so hours-long recordings stay cool and light on memory.
///   The finished recording then goes through the same queue as dropped files.
/// - Live transcript (opt-in): the transcript streams into a temporary card while you talk.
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
    /// False while recording in "transcribe when it ends" mode.
    private(set) var isLiveTranscribing = false

    @ObservationIgnored private weak var app: AppModel?
    @ObservationIgnored private var session: LiveTranscriptionSession?
    @ObservationIgnored private var startedAt = Date()
    @ObservationIgnored private var recording: StreamingRecording?
    @ObservationIgnored private var recordingSource: AudioSource?

    /// Marker for a recording in progress, so it can be recovered after a crash or force quit.
    private static let inProgressKey = "recordingInProgress"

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
        // System audio can be limited to one app (chosen in the record menu).
        var appBundleID: String?
        if source == nil, kind != .microphone,
           let chosen = UserDefaults.standard.string(forKey: Prefs.Key.recordingAppBundleID), !chosen.isEmpty {
            guard NSWorkspace.shared.runningApplications.contains(where: { $0.bundleIdentifier == chosen }) else {
                let name = UserDefaults.standard.string(forKey: Prefs.Key.recordingAppName) ?? chosen
                errorMessage = String(localized: "\(name) isn't open. Pick another app or record the whole system.")
                state = .idle
                return
            }
            appBundleID = chosen
        }
        let audioSource = source ?? kind.makeSource(appBundleID: appBundleID)
        let onCaptureError: @Sendable (Error) -> Void = { [weak self] error in
            Task { @MainActor in self?.errorMessage = error.localizedDescription }
        }
        (audioSource as? SystemAudioCapture)?.onError = onCaptureError
        if !UserDefaults.standard.bool(forKey: Prefs.Key.liveTranscription) {
            startRecordingOnly(in: project, source: audioSource)
            return
        }
        isLiveTranscribing = true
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

    // MARK: Record now, transcribe after

    private func startRecordingOnly(in project: Project, source: AudioSource) {
        isLiveTranscribing = false
        do {
            let recording = try StreamingRecording()
            source.onSamples = { [weak self] chunk, level in
                recording.append(chunk)
                let elapsed = recording.duration
                Task { @MainActor in self?.update = LiveUpdate(confirmed: "", tentative: "", elapsed: elapsed, level: level) }
            }
            update = LiveUpdate(confirmed: "", tentative: "", elapsed: 0, level: 0)
            try source.start()
            self.recording = recording
            recordingSource = source
            startedAt = Date()
            UserDefaults.standard.set(["file": recording.url.lastPathComponent, "project": project.id.uuidString,
                                       "started": startedAt.timeIntervalSince1970], forKey: Self.inProgressKey)
            state = .recording(projectID: project.id)
        } catch {
            errorMessage = error.localizedDescription
            state = .idle
        }
    }

    private func stopRecordingOnly(projectID: UUID) async {
        guard let app, let recording else { state = .idle; return }
        state = .finishing(projectID: projectID)
        recordingSource?.stop()
        recordingSource?.onSamples = nil
        recordingSource = nil
        self.recording = nil
        await recording.finish()
        let duration = recording.duration
        let url = recording.url
        let name = await Task.detached(priority: .userInitiated) { try? StreamingRecording.compress(url) }.value
        UserDefaults.standard.removeObject(forKey: Self.inProgressKey)
        if let name, duration >= 0.5, let project = app.project(with: projectID) {
            Self.addRecording(name, duration: duration, startedAt: startedAt, to: project, app: app)
        } else if let name {
            try? FileManager.default.removeItem(at: AudioLibrary.url(for: name))
        }
        state = .idle
    }

    private static func addRecording(_ name: String, duration: TimeInterval, startedAt: Date, to project: Project, app: AppModel) {
        let entry = Entry(kind: .live, status: .queued)
        entry.createdAt = startedAt
        entry.duration = duration
        entry.audioFileName = name
        entry.project = project
        app.context.insert(entry)
        app.touch(project)
        try? app.context.save()
        app.queue.addRecording(entry)
    }

    /// A recording that was still going when the app quit or crashed: keep what was
    /// recorded and transcribe it. Call once at launch.
    static func recoverInterrupted(app: AppModel) {
        let defaults = UserDefaults.standard
        defer { defaults.removeObject(forKey: inProgressKey) }
        guard let info = defaults.dictionary(forKey: inProgressKey), let file = info["file"] as? String else { return }
        let url = StreamingRecording.folder.appendingPathComponent(file)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        let started = Date(timeIntervalSince1970: info["started"] as? Double ?? Date().timeIntervalSince1970)
        let project = (info["project"] as? String).flatMap(UUID.init(uuidString:)).flatMap { app.project(with: $0) }
        guard let project, let name = try? StreamingRecording.compress(url) else { return }
        let duration = (try? AVAudioFile(forReading: AudioLibrary.url(for: name))).map { Double($0.length) / $0.fileFormat.sampleRate } ?? 0
        addRecording(name, duration: duration, startedAt: started, to: project, app: app)
    }

    // MARK: Live transcript

    func stop() async {
        if case .recording(let projectID) = state, recording != nil {
            await stopRecordingOnly(projectID: projectID)
            return
        }
        guard let app, case .recording(let projectID) = state, let session else { return }
        state = .finishing(projectID: projectID)
        let transcript = await session.stop()
        self.session = nil
        if let project = app.project(with: projectID), !transcript.text.isEmpty {
            let normalizer = Prefs.normalizer(isolateLatin: false)
            let entry = Entry(kind: .live)
            entry.createdAt = startedAt
            var t = transcript
            t.segments = t.segments.map(normalizer.normalize)
            entry.apply(t, text: normalizer.normalize(transcript.text), modelID: app.models.selectedModel.id)
            if !session.recordedAudio.isEmpty {
                entry.audioFileName = try? AudioLibrary.save(session.recordedAudio)
            }
            entry.project = project
            app.context.insert(entry)
            app.touch(project)
            app.speakers.enqueue(entry)
        }
        state = .idle
    }
}
