import BobnevisCore
import BobnevisStorage
import Foundation
import Observation
import SwiftData

/// Transcribes dropped files one at a time and writes results into their entries.
/// Progress and partial text are kept in memory only (they're transient).
@MainActor
@Observable
final class TranscriptionQueue {
    struct Live: Equatable {
        var fraction: Double
        var partialText: String
        var phase: Phase
    }

    enum Phase: Equatable { case waiting, decoding, transcribing }

    private(set) var live: [UUID: Live] = [:]
    @ObservationIgnored private weak var app: AppModel?
    @ObservationIgnored private var pending: [(entryID: UUID, url: URL)] = []
    @ObservationIgnored private var worker: Task<Void, Never>?

    init(app: AppModel) {
        self.app = app
    }

    var isBusy: Bool { !live.isEmpty }

    /// Adds files to a project and starts transcribing them in order.
    func add(_ urls: [URL], to project: Project) {
        guard let app else { return }
        let accepted = urls.filter { AudioDecoder.supportedExtensions.contains($0.pathExtension.lowercased()) }
        for url in accepted {
            let entry = Entry(kind: AudioDecoder.isVideo(url) ? .video : .file, sourceName: url.lastPathComponent, status: .queued)
            entry.sourceBookmark = try? url.bookmarkData()
            entry.project = project
            app.context.insert(entry)
            live[entry.id] = Live(fraction: 0, partialText: "", phase: .waiting)
            pending.append((entry.id, url))
        }
        app.touch(project)
        startWorkerIfNeeded()
    }

    /// Transcribes a recording made in "transcribe when it ends" mode (its audio is in the library).
    func addRecording(_ entry: Entry) {
        guard let name = entry.audioFileName else { return }
        entry.status = .queued
        live[entry.id] = Live(fraction: 0, partialText: "", phase: .waiting)
        pending.append((entry.id, AudioLibrary.url(for: name)))
        startWorkerIfNeeded()
    }

    /// Recordings still waiting when the app last quit pick up where they left off.
    func resumeInterruptedRecordings() {
        guard let app else { return }
        let entries = (try? app.context.fetch(FetchDescriptor<Entry>())) ?? []
        for entry in entries where entry.kind == .live && (entry.status == .queued || entry.status == .transcribing)
            && AudioLibrary.exists(entry.audioFileName) {
            addRecording(entry)
        }
    }

    /// Runs a finished or failed file entry again (e.g. after switching models).
    func retranscribe(_ entry: Entry) {
        if entry.kind == .live, AudioLibrary.exists(entry.audioFileName) {
            entry.errorMessage = nil
            addRecording(entry)
            return
        }
        guard entry.kind == .file || entry.kind == .video, let bookmark = entry.sourceBookmark else { return }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &stale) else {
            entry.status = .failed
            entry.errorMessage = String(localized: "The original file can't be found any more.")
            return
        }
        entry.status = .queued
        entry.errorMessage = nil
        live[entry.id] = Live(fraction: 0, partialText: "", phase: .waiting)
        pending.append((entry.id, url))
        startWorkerIfNeeded()
    }

    func canRetranscribe(_ entry: Entry) -> Bool {
        (entry.kind == .file || entry.kind == .video || entry.kind == .live) && live[entry.id] == nil && PlaybackController.audioURL(for: entry) != nil
    }

    func cancel(_ entry: Entry) {
        pending.removeAll { $0.entryID == entry.id }
        if live[entry.id]?.phase == .waiting {
            live[entry.id] = nil
            entry.status = .failed
            entry.errorMessage = String(localized: "Cancelled")
        }
    }

    private func startWorkerIfNeeded() {
        guard worker == nil else { return }
        worker = Task { [weak self] in
            while let self, !self.pending.isEmpty {
                let job = self.pending.removeFirst()
                await self.run(job.entryID, url: job.url)
            }
            self?.worker = nil
        }
    }

    private func run(_ entryID: UUID, url: URL) async {
        guard let app, let entry = fetchEntry(entryID) else {
            live[entryID] = nil
            return
        }
        entry.status = .transcribing
        live[entryID] = Live(fraction: 0, partialText: "", phase: .decoding)
        do {
            let engine = try await app.readyEngine()
            let model = app.models.selectedModel
            let samples = try await AudioDecoder.decode(url: url)
            live[entryID]?.phase = .transcribing
            let normalizer = Prefs.normalizer(isolateLatin: false)
            let transcript = try await engine.transcribeChunked(samples: samples, language: Prefs.language) { update in
                Task { @MainActor [weak self] in
                    guard self?.live[entryID] != nil else { return }
                    self?.live[entryID]?.fraction = update.fraction
                    // Only the latest words are shown while it works.
                    self?.live[entryID]?.partialText = normalizer.normalize(String(update.partialText.suffix(800)))
                }
            }
            var normalized = transcript
            normalized.segments = transcript.segments.map(normalizer.normalize)
            entry.apply(normalized, text: normalizer.normalize(transcript.text), modelID: model.id)
            if transcript.text.isEmpty && model.engine == .tinyASR {
                entry.errorMessage = String(localized: "TinyASR couldn’t transcribe this audio. Try again with Whisper.")
            } else if transcript.text.isEmpty {
                entry.errorMessage = entry.kind == .live ? String(localized: "No speech was found in this recording.")
                    : String(localized: "No speech was found in this file.")
            } else if entry.kind == .video, UserDefaults.standard.bool(forKey: Prefs.Key.autoSaveSubtitles) {
                SubtitleExport.write(entry, nextTo: url)
            }
        } catch {
            entry.status = .failed
            entry.errorMessage = error.localizedDescription
        }
        live[entryID] = nil
        if let project = entry.project {
            app.touch(project)
            if entry.status == .done { app.speakers.enqueue(entry) }
        }
        try? app.context.save()
    }

    private func fetchEntry(_ id: UUID) -> Entry? {
        guard let app else { return nil }
        let descriptor = FetchDescriptor<Entry>(predicate: #Predicate { $0.id == id })
        return try? app.context.fetch(descriptor).first
    }
}

import SwiftData
