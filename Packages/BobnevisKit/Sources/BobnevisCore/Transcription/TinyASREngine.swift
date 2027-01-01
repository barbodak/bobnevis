import CTinyASR
import Foundation
import zlib

/// CPU-only TinyASR. Use the dedicated Persian recognizer for fa and the
/// English/Persian pack for en. Each decoder takes exactly one language.
public actor TinyASREngine: TranscriptionEngine {
    private var models: TinyModels?
    public private(set) var loadedModelID: String?

    public init() {}

    public func load(model: ModelDescriptor, from folder: URL) throws {
        if loadedModelID == model.id { return }
        guard TinyASRPack.isComplete(in: folder) else {
            throw TranscriptionError.modelNotDownloaded(model.displayName)
        }
        let loaded = try TinyModels(folder: folder)
        try Task.checkCancellation()
        models = loaded
        loadedModelID = model.id
    }

    public func unload() {
        models = nil
        loadedModelID = nil
    }

    public func transcribeChunked(samples: [Float], language: SpokenLanguage,
                                  progress: (@Sendable (TranscriptionProgressUpdate) -> Void)?) async throws -> Transcript {
        try transcribe(samples: samples, language: language, mode: .accurate, progress: progress)
    }

    public func transcribe(samples: [Float], language: SpokenLanguage, mode: TranscriptionMode,
                           progress: (@Sendable (TranscriptionProgressUpdate) -> Void)?) throws -> Transcript {
        guard let models else { throw TranscriptionError.modelNotLoaded }
        try Task.checkCancellation()
        guard !samples.isEmpty else { return .empty }
        let detected = try language == .auto ? models.detect(samples) : nil
        let code = language.whisperCode ?? detected ?? "fa"
        var result = try decodeFile(samples, models: models, code: code, mode: mode, progress: progress)
        // Beam search can prefer an entirely blank hypothesis even on voiced
        // recordings. Retry once with greedy decoding on the original timeline.
        if result.text.isEmpty, mode == .accurate {
            let heardSpeech = try language == .auto ? detected != nil : models.detect(samples) != nil
            if heardSpeech {
                result = try decodeFile(samples, models: models, code: code, mode: .fast, progress: nil)
            }
        }
        progress?(.init(fraction: 1, partialText: result.text))
        return result
    }

    private func decodeFile(_ samples: [Float], models: TinyModels, code: String, mode: TranscriptionMode,
                            progress: (@Sendable (TranscriptionProgressUpdate) -> Void)?) throws -> Transcript {
        let duration = AudioDecoder.duration(ofSamples: samples.count)
        var error = [CChar](repeating: 0, count: 512)
        guard let file = tinyasr_file_new(models.recognizer(code), code, mode == .fast ? 1 : 4, &error, 512) else {
            throw TranscriptionError.engineFailure(String(cString: error))
        }
        defer { tinyasr_file_free(file) }

        var segments = [TranscriptSegment]()
        var text = ""
        let decoder = JSONDecoder()
        func drain() throws {
            while let json = tinyasr_file_next(file) {
                try Task.checkCancellation()
                let words = try decoder.decode([TranscriptWord].self, from: Data(bytes: json, count: strlen(json)))
                for segment in Self.segments(words) {
                    segments.append(segment)
                    if !text.isEmpty { text += " " }
                    text += segment.text
                }
            }
        }

        // TinyASR maintains its own sliding window and pause boundaries. Drain
        // after every push so word times stay relative to the original recording.
        try samples.withUnsafeBufferPointer { audio in
            let step = 5 * Int(AudioDecoder.sampleRate)
            for start in stride(from: 0, to: audio.count, by: step) {
                try Task.checkCancellation()
                let count = min(step, audio.count - start)
                tinyasr_file_push(file, audio.baseAddress! + start, count)
                try drain()
                let fraction = Double(tinyasr_file_position(file)) / duration
                progress?(.init(fraction: min(0.99, max(0, fraction)), partialText: text))
            }
        }
        tinyasr_file_finish(file)
        try drain()
        return Transcript(text: text, segments: segments, language: code, duration: duration)
    }

    func makeStream(language: SpokenLanguage, initialAudio: [Float]) throws -> TinyASRStream {
        guard let models else { throw TranscriptionError.modelNotLoaded }
        let code = try language.whisperCode ?? models.detect(initialAudio) ?? "fa"
        return try TinyASRStream(models: models, code: code)
    }

    /// Keep segments short enough for speaker assignment and playback navigation.
    static func segments(_ words: [TranscriptWord]) -> [TranscriptSegment] {
        var result = [TranscriptSegment]()
        var current = [TranscriptWord]()
        func flush() {
            guard let first = current.first, let last = current.last else { return }
            result.append(TranscriptSegment(start: first.start, end: last.end,
                                            text: current.map(\.text).joined(separator: " "), words: current))
            current = []
        }
        for word in words where !word.text.isEmpty {
            if let last = current.last, let first = current.first,
               word.start - last.end >= 0.6 || word.end - first.start > 8 ||
               last.text.last.map({ ".!?؟".contains($0) }) == true {
                flush()
            }
            current.append(word)
        }
        flush()
        return result
    }
}

// TinyASR models can be shared by independent sessions. Configure threads once
// during initialization. Only the engine actor calls the language detector.
private final class TinyModels: @unchecked Sendable {
    private let persian: OpaquePointer
    private let english: OpaquePointer
    private let lid: OpaquePointer

    init(folder: URL) throws {
        let vad = try Self.read(folder, "silero_vad.onnx.gz")
        let data = try Self.read(folder, "tinylid.bin.gz")
        guard let lid = data.withUnsafeBufferPointer({ tinylid_load($0.baseAddress, $0.count) }) else {
            throw TranscriptionError.engineFailure("Invalid TinyASR language detector.")
        }
        self.lid = lid
        do {
            guard vad.withUnsafeBufferPointer({ tinylid_set_vad(lid, $0.baseAddress, $0.count) }) == 0 else {
                throw TranscriptionError.engineFailure("Invalid TinyASR voice detector.")
            }
            tinylid_set_threads(lid, 4)
            persian = try Self.load(folder, "fa.tzf.gz", vad)
            do {
                english = try Self.load(folder, "en-fa.tzf.gz", vad)
            } catch {
                tinyasr_free(persian)
                throw error
            }
        } catch {
            tinylid_free(lid)
            throw error
        }
    }

    deinit {
        tinyasr_free(persian)
        tinyasr_free(english)
        tinylid_free(lid)
    }

    func recognizer(_ code: String) -> OpaquePointer { code == "en" ? english : persian }

    func detect(_ samples: [Float]) throws -> String? {
        var code = [CChar](repeating: 0, count: 32)
        return try samples.withUnsafeBufferPointer { audio in
            // Some recordings start with a long silence. Keep looking until VAD hears speech.
            let step = 60 * Int(AudioDecoder.sampleRate)
            for start in stride(from: 0, to: audio.count, by: step) {
                try Task.checkCancellation()
                let found = tinylid_detect(lid, audio.baseAddress! + start, min(step, audio.count - start),
                                            "fa,en", &code, 32, nil)
                if found == 1 { return String(cString: code) }
            }
            return nil
        }
    }

    private static func load(_ folder: URL, _ name: String, _ vad: [UInt8]) throws -> OpaquePointer {
        let data = try read(folder, name)
        var error = [CChar](repeating: 0, count: 512)
        let handle = data.withUnsafeBufferPointer { weights in
            vad.withUnsafeBufferPointer { voice in
                tinyasr_load(weights.baseAddress, weights.count, voice.baseAddress, voice.count, &error, 512)
            }
        }
        guard let handle else { throw TranscriptionError.engineFailure(String(cString: error)) }
        tinyasr_set_threads(handle, 4)
        return handle
    }

    private static func read(_ folder: URL, _ name: String) throws -> [UInt8] {
        let url = folder.appendingPathComponent(name)
        let invalid = TranscriptionError.engineFailure("Couldn't read \(name). Download TinyASR again.")
        guard let stream = gzopen(url.path, "rb") else { throw invalid }
        defer { gzclose(stream) }
        var result = [UInt8]()
        var buffer = [UInt8](repeating: 0, count: 1 << 20)
        while true {
            try Task.checkCancellation()
            let n = buffer.withUnsafeMutableBytes { gzread(stream, $0.baseAddress, UInt32($0.count)) }
            guard n >= 0, result.count + Int(n) <= 64 * 1024 * 1024 else { throw invalid }
            if n == 0 { return result }
            result.append(contentsOf: buffer.prefix(Int(n)))
        }
    }
}

/// One native decoder per microphone session. Keep its models alive even when
/// the user switches the selected engine before this recording ends.
actor TinyASRStream {
    private let models: TinyModels
    private let session: OpaquePointer
    let code: String
    private var tentative = ""

    fileprivate init(models: TinyModels, code: String) throws {
        self.models = models
        self.code = code
        var error = [CChar](repeating: 0, count: 512)
        guard let session = tinyasr_session_new(models.recognizer(code), code, nil, 4, 0, &error, 512) else {
            throw TranscriptionError.engineFailure(String(cString: error))
        }
        self.session = session
    }

    deinit { tinyasr_session_free(session) }

    private struct Event: Decodable {
        let type: String
        let words, open, tail: [TranscriptWord]?
    }

    func push(_ audio: [Float], final: Bool) throws -> (confirmed: [TranscriptSegment], tentative: String) {
        var confirmed = [TranscriptSegment]()
        func consume(_ json: UnsafePointer<CChar>?) throws {
            guard let json else { throw TranscriptionError.engineFailure("TinyASR streaming failed.") }
            let events = try JSONDecoder().decode([Event].self, from: Data(bytes: json, count: strlen(json)))
            for event in events {
                switch event.type {
                case "commit":
                    confirmed += TinyASREngine.segments(event.words ?? [])
                    tentative = ""
                case "partial":
                    tentative = ((event.open ?? []) + (event.tail ?? [])).map(\.text).joined(separator: " ")
                default: break // end-of-utterance notification
                }
            }
        }
        if !audio.isEmpty {
            try consume(audio.withUnsafeBufferPointer { tinyasr_session_push(session, $0.baseAddress, $0.count) })
        }
        if final { try consume(tinyasr_session_finish(session)) }
        return (confirmed, final ? "" : tentative)
    }
}
