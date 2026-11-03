import BobnevisCore
import BobnevisStorage
import Foundation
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
        !entry.segments.isEmpty && (entry.audioFileName != nil || entry.sourceBookmark != nil)
    }

    /// Detects speakers in every section of the project that doesn't have them yet.
    func detectMissing(in project: Project) {
        for entry in project.sortedEntries where !entry.hasSpeakers && canDetect(entry) {
            enqueue(entry)
        }
    }

    func enqueue(_ entry: Entry) {
        guard !detecting.contains(entry.id), canDetect(entry) else { return }
        detecting.insert(entry.id)
        queue.append(entry.id)
        guard worker == nil else { return }
        worker = Task { [weak self] in
            while let self, !self.queue.isEmpty {
                let id = self.queue.removeFirst()
                await self.run(id)
                self.detecting.remove(id)
            }
            self?.worker = nil
        }
    }

    private func run(_ id: UUID) async {
        guard let app, let entry = app.entry(with: id), let url = audioURL(for: entry) else { return }
        do {
            let samples = try await AudioDecoder.decode(url: url)
            let turns = try await detector.detect(samples: samples)
            entry.speakerTurns = turns
            entry.segments = SpeakerDetector.assign(turns, to: entry.segments)
            try? app.context.save()
        } catch {
            lastError = error.localizedDescription
        }
    }

    private func audioURL(for entry: Entry) -> URL? {
        if let name = entry.audioFileName { return AudioLibrary.url(for: name) }
        var stale = false
        return entry.sourceBookmark.flatMap { try? URL(resolvingBookmarkData: $0, bookmarkDataIsStale: &stale) }
    }

    static func defaultName(_ speaker: Int) -> String {
        let n = String(speaker + 1)
        return String(localized: "Speaker \(Prefs.isFarsiUI ? n.persianDigits : n)")
    }
}
