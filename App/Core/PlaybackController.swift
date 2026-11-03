import AVFoundation
import BobnevisCore
import BobnevisStorage
import Foundation
import Observation

/// Plays a section's original audio/video file and tracks which part of the text is
/// being spoken (for highlighting and click-to-seek). Experimental.
@MainActor
@Observable
final class PlaybackController {
    private(set) var entryID: UUID?
    private(set) var isPlaying = false
    private(set) var currentTime: TimeInterval = 0
    private(set) var errorMessage: String?

    @ObservationIgnored private var player: AVPlayer?
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var endObserver: NSObjectProtocol?
    @ObservationIgnored private var tempFile: URL?

    func canPlay(_ entry: Entry) -> Bool {
        guard !entry.segments.isEmpty else { return false }
        return entry.audioFileName != nil || ((entry.kind == .file || entry.kind == .video) && entry.sourceBookmark != nil)
    }

    func isActive(_ entry: Entry) -> Bool { entryID == entry.id }

    func toggle(_ entry: Entry) {
        if entryID == entry.id {
            isPlaying ? pause() : resume()
        } else {
            Task { await play(entry, from: 0) }
        }
    }

    func play(_ entry: Entry, from time: TimeInterval) async {
        stop()
        let url: URL
        if let name = entry.audioFileName, FileManager.default.fileExists(atPath: AudioLibrary.url(for: name).path) {
            url = AudioLibrary.url(for: name)
        } else {
            var stale = false
            guard let bookmark = entry.sourceBookmark,
                  let resolved = try? URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &stale) else {
                errorMessage = String(localized: "The original file can't be found any more.")
                return
            }
            url = resolved
        }
        var playable = url
        // AVPlayer can't play Ogg/Opus or mkv: decode to a temporary WAV just for playback.
        if !((try? await AVURLAsset(url: url).load(.isPlayable)) ?? false) {
            guard let samples = try? await AudioDecoder.decode(url: url), let wav = try? Self.writeTempWAV(samples) else {
                errorMessage = String(localized: "This file can't be played.")
                return
            }
            tempFile = wav
            playable = wav
        }
        let player = AVPlayer(url: playable)
        self.player = player
        entryID = entry.id
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 20), queue: .main) { [weak self] t in
            MainActor.assumeIsolated { self?.currentTime = t.seconds }
        }
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime, object: player.currentItem, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.isPlaying = false }
        }
        if time > 0 { await player.seek(to: CMTime(seconds: time, preferredTimescale: 600)) }
        player.play()
        isPlaying = true
    }

    func seek(to time: TimeInterval) {
        player?.seek(to: CMTime(seconds: time, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        currentTime = time
        if !isPlaying { resume() }
    }

    func pause() { player?.pause(); isPlaying = false }
    func resume() { player?.play(); isPlaying = true }

    func stop() {
        player?.pause()
        if let timeObserver { player?.removeTimeObserver(timeObserver) }
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        timeObserver = nil
        endObserver = nil
        player = nil
        entryID = nil
        isPlaying = false
        currentTime = 0
        if let tempFile { try? FileManager.default.removeItem(at: tempFile) }
        tempFile = nil
    }

    static func writeTempWAV(_ samples: [Float]) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("bobnevis-play-\(UUID().uuidString).wav")
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: AudioDecoder.sampleRate, channels: 1, interleaved: false)!
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count))!
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { buffer.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
        try file.write(from: buffer)
        return url
    }
}

/// Maps transcript segments to character ranges in the section text (so the spoken
/// part can be highlighted and a click can be turned into a time).
enum SegmentTextMap {
    struct Item { let range: NSRange; let start: TimeInterval; let end: TimeInterval }

    static func items(text: String, segments: [TranscriptSegment]) -> [Item] {
        let ns = text as NSString
        var cursor = 0
        var items: [Item] = []
        for seg in segments {
            let needle = seg.text.trimmingCharacters(in: .whitespaces)
            guard !needle.isEmpty, cursor < ns.length else { continue }
            let found = ns.range(of: needle, options: [], range: NSRange(location: cursor, length: ns.length - cursor))
            if found.location != NSNotFound {
                items.append(Item(range: found, start: seg.start, end: seg.end))
                cursor = found.location + found.length
            }
        }
        return items
    }

    static func range(at time: TimeInterval, in items: [Item]) -> NSRange? {
        items.first { time >= $0.start && time < $0.end }?.range
            ?? items.last { time >= $0.start }?.range
    }

    static func time(atCharacter location: Int, in items: [Item]) -> TimeInterval? {
        if let hit = items.first(where: { NSLocationInRange(location, $0.range) }) { return hit.start }
        return items.last(where: { $0.range.location <= location })?.start
    }
}
