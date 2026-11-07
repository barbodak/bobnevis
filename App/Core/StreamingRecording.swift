import AVFoundation
import BobnevisCore
import Foundation

/// Writes a recording straight to disk as it comes in, so long sessions (hours) use
/// almost no memory and no transcription runs until the recording ends.
///
/// The file is 16 kHz mono PCM in a CAF container: if the app quits or crashes mid-way,
/// what was recorded so far is still readable and gets recovered on the next launch.
/// When the recording ends it's compressed to AAC (.m4a) for the audio library.
final class StreamingRecording: @unchecked Sendable {
    let url: URL
    private var file: AVAudioFile?
    private let queue = DispatchQueue(label: "dev.bobnevis.recording")
    private let lock = NSLock()
    private var samplesWritten = 0

    /// Recordings in progress live outside the audio library (which is cleaned of unknown files).
    static var folder: URL {
        let url = ModelStore.defaultBaseURL.deletingLastPathComponent().appendingPathComponent("Recording", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    init() throws {
        url = Self.folder.appendingPathComponent("\(UUID().uuidString).caf")
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: AudioDecoder.sampleRate,
            AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
        ]
        file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
    }

    var duration: TimeInterval {
        lock.withLock { AudioDecoder.duration(ofSamples: samplesWritten) }
    }

    func append(_ samples: [Float]) {
        guard !samples.isEmpty else { return }
        lock.withLock { samplesWritten += samples.count }
        queue.async { [self] in
            guard let file, let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat,
                                                          frameCapacity: AVAudioFrameCount(samples.count)) else { return }
            buffer.frameLength = AVAudioFrameCount(samples.count)
            samples.withUnsafeBufferPointer { buffer.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
            try? file.write(from: buffer)
        }
    }

    /// Flushes and closes the file.
    func finish() async {
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            queue.async { [self] in
                file = nil // closing finalizes the header
                done.resume()
            }
        }
    }

    /// Compresses a finished (or recovered) recording into the audio library, a few seconds
    /// at a time, and deletes the raw file. Returns the library file name.
    static func compress(_ source: URL) throws -> String {
        let input = try AVAudioFile(forReading: source, commonFormat: .pcmFormatFloat32, interleaved: false)
        let name = "\(UUID().uuidString).m4a"
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: input.processingFormat.sampleRate,
            AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 48_000,
        ]
        do {
            let output = try AVAudioFile(forWriting: AudioLibrary.url(for: name), settings: settings,
                                         commonFormat: .pcmFormatFloat32, interleaved: false)
            let chunk: AVAudioFrameCount = 16_000 * 20
            guard let buffer = AVAudioPCMBuffer(pcmFormat: input.processingFormat, frameCapacity: chunk) else {
                throw CocoaError(.fileReadUnknown)
            }
            while input.framePosition < input.length {
                try input.read(into: buffer, frameCount: chunk)
                if buffer.frameLength == 0 { break }
                try output.write(from: buffer)
            }
        } catch {
            try? FileManager.default.removeItem(at: AudioLibrary.url(for: name))
            throw error
        }
        try? FileManager.default.removeItem(at: source)
        return name
    }
}
