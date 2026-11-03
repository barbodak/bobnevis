import AVFoundation
import Foundation

public enum AudioDecoderError: LocalizedError {
    case noAudioTrack
    case unsupportedFormat(String)
    case readFailed(String)

    public var errorDescription: String? {
        switch self {
        case .noAudioTrack: return "This file has no audio track."
        case .unsupportedFormat(let s): return "Unsupported audio format: \(s)"
        case .readFailed(let s): return "Couldn't read the audio: \(s)"
        }
    }
}

/// Decodes any supported audio/video file into 16 kHz mono Float32 samples,
/// the input format Whisper models expect.
public enum AudioDecoder {
    public static let sampleRate: Double = 16_000

    /// File extensions the app accepts (drag & drop / open panel).
    public static let supportedExtensions: Set<String> = [
        "wav", "wave", "aif", "aiff", "aifc", "caf", "m4a", "mp4", "m4v", "mov",
        "mp3", "aac", "flac", "ogg", "oga", "opus", "3gp", "amr", "webm",
        "mkv", "avi", "wmv", "flv", "mpg", "mpeg", "ts", "wma",
    ]

    public static let videoExtensions: Set<String> = [
        "mp4", "m4v", "mov", "mkv", "webm", "avi", "wmv", "flv", "mpg", "mpeg", "ts", "3gp",
    ]

    public static func isVideo(_ url: URL) -> Bool { videoExtensions.contains(url.pathExtension.lowercased()) }

    public static func decode(url: URL) async throws -> [Float] {
        let ext = url.pathExtension.lowercased()
        if ["ogg", "oga", "opus"].contains(ext) || OggOpusDecoder.looksLikeOgg(url: url) {
            return try await Task.detached(priority: .userInitiated) {
                let (samples, rate) = try OggOpusDecoder.decode(url: url)
                return try resample(samples, from: rate)
            }.value
        }
        do {
            return try await decodeWithAVFoundation(url: url)
        } catch {
            // mkv, webm, avi, … : fall back to ffmpeg if the user has it.
            guard FFmpeg.path != nil else {
                throw AudioDecoderError.unsupportedFormat(
                    "\(url.pathExtension). Install ffmpeg (brew install ffmpeg) to open this kind of file.")
            }
            return try await Task.detached(priority: .userInitiated) { try FFmpeg.decode(url: url) }.value
        }
    }

    public static func duration(ofSamples count: Int) -> TimeInterval {
        TimeInterval(count) / sampleRate
    }

    // MARK: - AVFoundation

    static func decodeWithAVFoundation(url: URL) async throws -> [Float] {
        let asset = AVURLAsset(url: url)
        let tracks: [AVAssetTrack]
        do {
            tracks = try await asset.loadTracks(withMediaType: .audio)
        } catch {
            throw AudioDecoderError.unsupportedFormat(url.pathExtension)
        }
        guard let track = tracks.first else { throw AudioDecoderError.noAudioTrack }

        return try await Task.detached(priority: .userInitiated) {
            let reader = try AVAssetReader(asset: asset)
            let settings: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: sampleRate,
                AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 32,
                AVLinearPCMIsFloatKey: true,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false,
            ]
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
            output.alwaysCopiesSampleData = false
            guard reader.canAdd(output) else { throw AudioDecoderError.unsupportedFormat(url.pathExtension) }
            reader.add(output)
            guard reader.startReading() else {
                throw AudioDecoderError.readFailed(reader.error?.localizedDescription ?? "unknown error")
            }

            var samples: [Float] = []
            while let buffer = output.copyNextSampleBuffer() {
                guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
                let length = CMBlockBufferGetDataLength(block)
                var chunk = [Float](repeating: 0, count: length / MemoryLayout<Float>.size)
                chunk.withUnsafeMutableBytes { raw in
                    _ = CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: raw.baseAddress!)
                }
                samples.append(contentsOf: chunk)
            }
            if reader.status == .failed {
                throw AudioDecoderError.readFailed(reader.error?.localizedDescription ?? "unknown error")
            }
            return samples
        }.value
    }

    // MARK: - Resampling

    /// Converts mono Float32 samples at `rate` to 16 kHz.
    public static func resample(_ samples: [Float], from rate: Double) throws -> [Float] {
        if rate == sampleRate || samples.isEmpty { return samples }
        guard
            let inFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false),
            let outFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false),
            let converter = AVAudioConverter(from: inFormat, to: outFormat),
            let inBuffer = AVAudioPCMBuffer(pcmFormat: inFormat, frameCapacity: AVAudioFrameCount(samples.count))
        else { throw AudioDecoderError.readFailed("resampler setup failed") }

        inBuffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { src in
            inBuffer.floatChannelData![0].update(from: src.baseAddress!, count: samples.count)
        }
        let capacity = AVAudioFrameCount(Double(samples.count) * sampleRate / rate) + 1024
        guard let outBuffer = AVAudioPCMBuffer(pcmFormat: outFormat, frameCapacity: capacity) else {
            throw AudioDecoderError.readFailed("resampler buffer failed")
        }
        var consumed = false
        var error: NSError?
        let status = converter.convert(to: outBuffer, error: &error) { _, inputStatus in
            if consumed {
                inputStatus.pointee = .endOfStream
                return nil
            }
            consumed = true
            inputStatus.pointee = .haveData
            return inBuffer
        }
        if status == .error { throw AudioDecoderError.readFailed(error?.localizedDescription ?? "resample failed") }
        return Array(UnsafeBufferPointer(start: outBuffer.floatChannelData![0], count: Int(outBuffer.frameLength)))
    }
}

/// Optional ffmpeg integration for containers AVFoundation can't read.
public enum FFmpeg {
    public static let path: String? = {
        let candidates = ["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg", "/usr/bin/ffmpeg"]
            + (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map { "\($0)/ffmpeg" }
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }()

    /// Extracts the first audio track as 16 kHz mono float samples (via a temp file, deleted after).
    static func decode(url: URL) throws -> [Float] {
        guard let path else { throw AudioDecoderError.unsupportedFormat(url.pathExtension) }
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("bobnevis-\(UUID().uuidString).f32")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = ["-nostdin", "-loglevel", "error", "-y", "-i", url.path, "-vn", "-ac", "1", "-ar", "16000",
                       "-f", "f32le", tmp.path]
        let err = Pipe()
        p.standardError = err
        p.standardOutput = FileHandle.nullDevice
        try p.run()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else {
            let message = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            throw AudioDecoderError.readFailed(message.isEmpty ? "ffmpeg failed" : message)
        }
        let data = try Data(contentsOf: tmp)
        return data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
    }
}
