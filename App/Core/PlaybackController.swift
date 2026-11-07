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

    /// Only when the audio is really there (files deleted in Finder just hide the button).
    func canPlay(_ entry: Entry) -> Bool {
        guard !entry.segments.isEmpty else { return false }
        return Self.audioURL(for: entry) != nil
    }

    /// The kept recording, or the original dropped file, if it still exists.
    static func audioURL(for entry: Entry) -> URL? {
        if let name = entry.audioFileName, AudioLibrary.exists(name) { return AudioLibrary.url(for: name) }
        guard entry.kind == .file || entry.kind == .video, let bookmark = entry.sourceBookmark else { return nil }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: bookmark, options: .withoutUI, bookmarkDataIsStale: &stale),
              FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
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
        // Gone (deleted outside the app)? Just don't play; no error.
        guard let url = Self.audioURL(for: entry) else { return }
        var playable = url
        // AVPlayer can't play Ogg/Opus or mkv: decode to a temporary WAV just for playback.
        if !((try? await AVURLAsset(url: url).load(.isPlayable)) ?? false) {
            guard let samples = try? await AudioDecoder.decode(url: url), let wav = try? Self.writeTempWAV(samples) else {
                return // unreadable: quietly skip
            }
            tempFile = wav
            playable = wav
        }
        let player = AVPlayer(url: playable)
        self.player = player
        entryID = entry.id
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30), queue: .main) { [weak self] t in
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
    struct Item { let range: NSRange; let start: TimeInterval; let end: TimeInterval; var words: [TranscriptWord] = []; var index = 0 }

    static func items(text: String, segments: [TranscriptSegment]) -> [Item] {
        let ns = text as NSString
        var cursor = 0
        var items: [Item] = []
        for (index, seg) in segments.enumerated() {
            let needle = seg.text.trimmingCharacters(in: .whitespaces)
            guard !needle.isEmpty, cursor < ns.length else { continue }
            let found = ns.range(of: needle, options: [], range: NSRange(location: cursor, length: ns.length - cursor))
            if found.location != NSNotFound {
                items.append(Item(range: found, start: seg.start, end: seg.end, words: seg.words ?? [], index: index))
                cursor = found.location + found.length
            }
        }
        return items
    }

    static func range(at time: TimeInterval, in items: [Item]) -> NSRange? {
        items.first { time >= $0.start && time < $0.end }?.range
            ?? items.last { time >= $0.start }?.range
    }

    /// The segment being spoken and the part of it already spoken (a linear fill that
    /// follows the audio; word timestamps make it follow the actual words).
    static func progress(at time: TimeInterval, in items: [Item]) -> (range: NSRange, spoken: NSRange)? {
        guard let item = items.first(where: { time >= $0.start && time < $0.end })
            ?? items.last(where: { time >= $0.start }) else { return nil }
        let length = item.range.length
        var fraction = item.end > item.start ? (time - item.start) / (item.end - item.start) : 1
        let words = item.words.filter { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }
        if !words.isEmpty {
            // Character share of each word; interpolate inside the word being spoken.
            let total = Double(words.reduce(0) { $0 + $1.text.count })
            var done = 0.0
            for w in words {
                let share = Double(w.text.count) / max(total, 1)
                if time >= w.end { done += share; continue }
                if time > w.start, w.end > w.start { done += share * (time - w.start) / (w.end - w.start) }
                break
            }
            fraction = done
        }
        fraction = min(max(fraction, 0), 1)
        let spoken = NSRange(location: item.range.location, length: Int((Double(length) * fraction).rounded()))
        return (item.range, spoken)
    }

    static func time(atCharacter location: Int, in items: [Item]) -> TimeInterval? {
        if let hit = items.first(where: { NSLocationInRange(location, $0.range) }) { return hit.start }
        return items.last(where: { $0.range.location <= location })?.start
    }
}
