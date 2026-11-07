import AVFoundation
import BobnevisCore
import BobnevisStorage
import Foundation
import SwiftData

/// Audio kept for project recordings (never for dictation), stored as compact AAC
/// in ~/Library/Application Support/Bobnevis/Audio.
enum AudioLibrary {
    static var folder: URL {
        let url = ModelStore.defaultBaseURL.deletingLastPathComponent().appendingPathComponent("Audio", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func url(for name: String) -> URL { folder.appendingPathComponent(name) }

    /// Saves 16 kHz mono samples as AAC .m4a and returns the file name.
    static func save(_ samples: [Float]) throws -> String {
        let name = "\(UUID().uuidString).m4a"
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: AudioDecoder.sampleRate,
            AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 48_000,
        ]
        let file = try AVAudioFile(forWriting: url(for: name), settings: settings,
                                   commonFormat: .pcmFormatFloat32, interleaved: false)
        let format = file.processingFormat
        let chunk = 16_000 * 10
        var offset = 0
        while offset < samples.count {
            let n = min(chunk, samples.count - offset)
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(n)) else { break }
            buffer.frameLength = AVAudioFrameCount(n)
            samples.withUnsafeBufferPointer { src in
                buffer.floatChannelData![0].update(from: src.baseAddress! + offset, count: n)
            }
            try file.write(from: buffer)
            offset += n
        }
        return name
    }

    static func exists(_ name: String?) -> Bool {
        guard let name else { return false }
        return FileManager.default.fileExists(atPath: url(for: name).path)
    }

    /// Total size and count of kept recordings.
    static func usage() -> (count: Int, bytes: Int64) {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        let bytes = files.reduce(Int64(0)) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
        return (files.count, bytes)
    }

    /// Recordings deleted outside the app (Finder, Terminal…) are simply forgotten:
    /// the text stays, the play button goes away, no errors.
    @MainActor
    static func forgetMissing(context: ModelContext) {
        let entries = (try? context.fetch(FetchDescriptor<Entry>())) ?? []
        var changed = false
        for entry in entries where entry.audioFileName != nil && !exists(entry.audioFileName) {
            entry.audioFileName = nil
            changed = true
        }
        if changed { try? context.save() }
    }

    /// Deletes every kept recording; transcripts stay.
    @MainActor
    static func deleteAll(context: ModelContext) {
        for entry in (try? context.fetch(FetchDescriptor<Entry>())) ?? [] where entry.audioFileName != nil {
            entry.audioFileName = nil
        }
        try? context.save()
        let files = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        for file in files { try? FileManager.default.removeItem(at: url(for: file)) }
    }

    static func delete(_ name: String?) {
        guard let name else { return }
        try? FileManager.default.removeItem(at: url(for: name))
    }

    /// Removes recordings no entry refers to any more (deleted sections or projects).
    @MainActor
    static func collectGarbage(context: ModelContext) {
        let entries = (try? context.fetch(FetchDescriptor<Entry>())) ?? []
        // An empty (or unreadable) library is never a reason to wipe the folder.
        guard !entries.isEmpty else { return }
        let used = Set(entries.compactMap(\.audioFileName))
        let files = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        for file in files where !used.contains(file) {
            try? FileManager.default.removeItem(at: url(for: file))
        }
    }
}
