import Foundation
import SpeakerKit

/// A stretch of audio attributed to one speaker.
public struct SpeakerTurn: Codable, Hashable, Sendable {
    public var start: TimeInterval
    public var end: TimeInterval
    public var speaker: Int

    public init(start: TimeInterval, end: TimeInterval, speaker: Int) {
        self.start = start
        self.end = end
        self.speaker = speaker
    }
}

/// On-device speaker detection ("who spoke when") with SpeakerKit (pyannote, CoreML).
/// The small model set (~33 MB) downloads on first use into Bobnevis' models folder.
public actor SpeakerDetector {
    private var kit: SpeakerKit?

    public init() {}

    private func ready() async throws -> SpeakerKit {
        if let kit { return kit }
        let base = await MainActor.run { ModelStore.defaultBaseURL.appendingPathComponent("speakers") }
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        var lastError: Error?
        for attempt in 1 ... 5 { // flaky networks: retry the first-time download
            do {
                let config = PyannoteConfig(downloadBase: base.path, download: true, load: true, verbose: false)
                let kit = try await SpeakerKit(config)
                self.kit = kit
                return kit
            } catch {
                lastError = error
                try await Task.sleep(for: .seconds(Double(attempt) * 2))
            }
        }
        throw lastError ?? TranscriptionError.engineFailure("Speaker detection couldn't start.")
    }

    /// Who spoke when, for 16 kHz mono audio. Speaker numbers start at 0, in order of first appearance.
    public func detect(samples: [Float]) async throws -> [SpeakerTurn] {
        let kit = try await ready()
        let result = try await kit.diarize(audioArray: samples)
        var turns = result.segments.compactMap { seg -> SpeakerTurn? in
            guard let id = seg.speaker.speakerId else { return nil }
            return SpeakerTurn(start: TimeInterval(seg.startTime), end: TimeInterval(seg.endTime), speaker: id)
        }.sorted { $0.start < $1.start }
        // Renumber so the first person to speak is speaker 0, the next is 1, …
        var order: [Int: Int] = [:]
        for t in turns where order[t.speaker] == nil { order[t.speaker] = order.count }
        turns = turns.map { SpeakerTurn(start: $0.start, end: $0.end, speaker: order[$0.speaker] ?? $0.speaker) }
        return turns
    }

    public func unload() async {
        await kit?.unloadModels()
        kit = nil
    }

    /// Gives each transcript segment the speaker who talks most during it.
    public static func assign(_ turns: [SpeakerTurn], to segments: [TranscriptSegment]) -> [TranscriptSegment] {
        segments.map { seg in
            var overlap: [Int: TimeInterval] = [:]
            for t in turns where t.end > seg.start && t.start < seg.end {
                overlap[t.speaker, default: 0] += min(t.end, seg.end) - max(t.start, seg.start)
            }
            var copy = seg
            copy.speaker = overlap.max { $0.value < $1.value }?.key
                ?? turns.min { abs($0.start - seg.start) < abs($1.start - seg.start) }?.speaker
            return copy
        }
    }
}
