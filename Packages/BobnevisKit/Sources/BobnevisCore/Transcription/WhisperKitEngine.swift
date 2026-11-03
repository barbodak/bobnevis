import Foundation
import WhisperKit

/// On-device Whisper via WhisperKit (CoreML / Apple Neural Engine).
public actor WhisperKitEngine: TranscriptionEngine {
    private var pipe: WhisperKit?
    private var currentModelID: String?

    public init() {}

    public var loadedModelID: String? { currentModelID }

    public func load(model: ModelDescriptor, from folder: URL) async throws {
        if currentModelID == model.id, pipe != nil { return }
        await unload()
        let config = WhisperKitConfig(
            modelFolder: folder.path,
            computeOptions: Self.computeOptions(),
            verbose: false,
            logLevel: .error,
            prewarm: true,
            load: true,
            download: false
        )
        do {
            pipe = try await WhisperKit(config)
            currentModelID = model.id
        } catch {
            throw TranscriptionError.engineFailure("Couldn't load \(model.displayName): \(error.localizedDescription)")
        }
    }

    public func unload() async {
        await pipe?.unloadModels()
        pipe = nil
        currentModelID = nil
    }

    public func transcribe(
        samples: [Float],
        language: SpokenLanguage,
        mode: TranscriptionMode,
        progress: (@Sendable (TranscriptionProgressUpdate) -> Void)?
    ) async throws -> Transcript {
        guard let pipe else { throw TranscriptionError.modelNotLoaded }
        let duration = AudioDecoder.duration(ofSamples: samples.count)
        guard samples.count > Int(AudioDecoder.sampleRate * 0.3) else {
            return Transcript(text: "", segments: [], language: language.whisperCode, duration: duration)
        }

        var options = Self.decodingOptions(language: language)
        if mode == .fast {
            options.temperatureFallbackCount = 0
            options.sampleLength = 160 // live windows are short; cap runaway decodes
        }
        // Prompt only on accurate passes: on short live windows it can be echoed back.
        if mode == .accurate, let prompt = DecodingPrompt.text(for: language), let tokenizer = pipe.tokenizer {
            options.promptTokens = tokenizer.encode(text: " " + prompt)
                .filter { $0 < tokenizer.specialTokens.specialTokenBegin }
        }
        // Long files: split on silences and decode chunks in parallel.
        options.chunkingStrategy = duration > 30 ? .vad : ChunkingStrategy.none
        let env = ProcessInfo.processInfo.environment
        if env["BOBNEVIS_WK_CHUNK"] == "none" { options.chunkingStrategy = ChunkingStrategy.none }
        if env["BOBNEVIS_WK_NOSPEECH"] == "off" { options.noSpeechThreshold = nil; options.logProbThreshold = nil }

        let collector = SegmentCollector()
        let results = try await pipe.transcribe(
            audioArray: samples,
            decodeOptions: options,
            callback: nil,
            segmentCallback: { segments in
                guard let progress else { return }
                let snapshot = collector.add(segments)
                let end = snapshot.maxEnd
                progress(TranscriptionProgressUpdate(
                    fraction: duration > 0 ? min(1, Double(end) / duration) : 0,
                    partialText: snapshot.text))
            })
        return Self.makeTranscript(results, duration: duration, fallbackLanguage: language.whisperCode)
    }

    // MARK: - Helpers

    /// Compute units per model part. Override for benchmarking with
    /// BOBNEVIS_WK_COMPUTE = "ane" (default), "gpu", or "encoderGPU" (encoder GPU, decoder ANE).
    static func computeOptions() -> ModelComputeOptions {
        switch ProcessInfo.processInfo.environment["BOBNEVIS_WK_COMPUTE"] {
        case "gpu":
            return ModelComputeOptions(melCompute: .cpuAndGPU, audioEncoderCompute: .cpuAndGPU, textDecoderCompute: .cpuAndGPU)
        case "encoderGPU":
            return ModelComputeOptions(melCompute: .cpuAndGPU, audioEncoderCompute: .cpuAndGPU, textDecoderCompute: .cpuAndNeuralEngine)
        case "decoderGPU":
            return ModelComputeOptions(melCompute: .cpuAndGPU, audioEncoderCompute: .cpuAndNeuralEngine, textDecoderCompute: .cpuAndGPU)
        case "ane":
            return ModelComputeOptions()
        default:
            // Measured on M4 Pro (FLEURS fa, 30 clips): encoder on GPU + decoder on ANE is
            // ~8% faster than all-ANE (10.8x vs 10.0x realtime), all-GPU is slowest (7.3x).
            return ModelComputeOptions(melCompute: .cpuAndGPU, audioEncoderCompute: .cpuAndGPU, textDecoderCompute: .cpuAndNeuralEngine)
        }
    }

    static func decodingOptions(language: SpokenLanguage) -> DecodingOptions {
        DecodingOptions(
            verbose: false,
            task: .transcribe,
            language: language.whisperCode,
            temperature: 0,
            temperatureIncrementOnFallback: 0.2,
            temperatureFallbackCount: 5,
            usePrefillPrompt: language != .auto,
            detectLanguage: language == .auto,
            skipSpecialTokens: true,
            withoutTimestamps: false,
            wordTimestamps: false,
            compressionRatioThreshold: 2.4,  // repetition guard (hallucination loops)
            logProbThreshold: -1.0,
            noSpeechThreshold: 0.6
        )
    }

    static func makeTranscript(_ results: [TranscriptionResult], duration: TimeInterval, fallbackLanguage: String?) -> Transcript {
        let segments = results.flatMap(\.segments)
            .map { TranscriptSegment(start: TimeInterval($0.start), end: TimeInterval($0.end), text: clean($0.text)) }
            .filter { !$0.text.isEmpty }
            .sorted { $0.start < $1.start }
        let cleanSegments = HallucinationFilter.clean(segments)
        let text = cleanSegments.map(\.text).joined(separator: " ")
        return Transcript(text: text, segments: cleanSegments,
                          language: results.first?.language ?? fallbackLanguage,
                          duration: duration)
    }

    static func clean(_ text: String) -> String {
        text.replacingOccurrences(of: "<\\|[^|]*\\|>", with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Thread-safe accumulator for segments reported while decoding.
final class SegmentCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var segments: [Int: TranscriptionSegment] = [:]
    private var order: [Int] = []
    private var counter = 0

    struct Snapshot {
        let text: String
        let maxEnd: Float
    }

    func add(_ new: [TranscriptionSegment]) -> Snapshot {
        lock.lock()
        defer { lock.unlock() }
        for seg in new {
            counter += 1
            segments[counter] = seg
            order.append(counter)
        }
        let all = order.compactMap { segments[$0] }.sorted { $0.start < $1.start }
        return Snapshot(
            text: all.map { WhisperKitEngine.clean($0.text) }.joined(separator: " "),
            maxEnd: all.map(\.end).max() ?? 0)
    }
}
