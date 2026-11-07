import BobnevisCore
import BobnevisStorage
import Foundation
import SwiftData
import Observation

/// Runs speaker detection for project sections that have audio (kept recordings or the
/// original files) and stores who spoke when.
@MainActor
@Observable
final class SpeakerService {
    private(set) var detecting: Set<UUID> = []
    private(set) var lastError: String?
    @ObservationIgnored private let detector = SpeakerDetector()
    @ObservationIgnored private weak var app: AppModel?
    @ObservationIgnored private var queue: [UUID] = []
    @ObservationIgnored private var worker: Task<Void, Never>?

    init(app: AppModel) { self.app = app }

    func canDetect(_ entry: Entry) -> Bool {
        !entry.segments.isEmpty && entry.kind != .telegram && (entry.audioFileName != nil || entry.sourceBookmark != nil)
    }

    /// Detects speakers in every section of the project that doesn't have them yet.
    func detectMissing(in project: Project) {
        for entry in project.sortedEntries where !entry.hasSpeakers && canDetect(entry) {
            enqueue(entry)
        }
    }

    /// Background pass over the whole library: every section with audio that was never
    /// checked gets detected, one at a time, only while nothing else is running.
    func autoDetect() {
        guard let app else { return }
        let entries = (try? app.context.fetch(FetchDescriptor<Entry>())) ?? []
        for entry in entries where entry.status == .done && canDetect(entry) {
            // Never checked, or detected before voices were kept (needed to recognize people).
            let needsVoices = entry.speakerEmbeddingsData == nil && !(entry.speakerTurns ?? []).isEmpty
            if entry.speakersData == nil || needsVoices { enqueue(entry) }
        }
    }

    /// True while transcription, a live recording or dictation is running: speaker
    /// detection waits so only one heavy job uses memory at a time.
    private var appIsBusy: Bool {
        guard let app else { return false }
        return app.queue.isBusy || app.recorder.isBusy || app.dictation.isActive
    }

    func enqueue(_ entry: Entry) {
        guard !detecting.contains(entry.id), canDetect(entry) else { return }
        detecting.insert(entry.id)
        queue.append(entry.id)
        guard worker == nil else { return }
        worker = Task { [weak self] in
            while let self, !self.queue.isEmpty {
                while self.appIsBusy { try? await Task.sleep(for: .seconds(2)) }
                let id = self.queue.removeFirst()
                await self.run(id)
                self.detecting.remove(id)
            }
            // Free the models' memory once the line is empty.
            await self?.detector.unload()
            self?.worker = nil
        }
    }

    private func run(_ id: UUID) async {
        guard let app, let entry = app.entry(with: id) else { return }
        guard let url = audioURL(for: entry), FileManager.default.fileExists(atPath: url.path) else {
            entry.speakerTurns = [] // no audio any more: mark as checked
            try? app.context.save()
            return
        }
        do {
            let samples = try await AudioDecoder.decode(url: url)
            let (turns, voices) = try await detector.detectWithVoices(samples: samples)
            entry.speakerTurns = turns
            entry.speakerEmbeddings = voices
            entry.segments = SpeakerDetector.assign(turns, to: entry.segments)
            app.people.suggest(in: entry) // "sounds like Sara?"
            try? app.context.save()
        } catch {
            lastError = error.localizedDescription
            if !(error is CancellationError), (error as? URLError) == nil {
                entry.speakerTurns = [] // don't retry forever on audio that can't be read
                try? app.context.save()
            }
        }
    }

    private func audioURL(for entry: Entry) -> URL? { PlaybackController.audioURL(for: entry) }

    static func defaultName(_ speaker: Int) -> String {
        let n = String(speaker + 1)
        return String(localized: "Speaker \(Prefs.isFarsiUI ? n.persianDigits : n)")
    }
}
