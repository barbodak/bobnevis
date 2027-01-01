import Foundation

/// A snapshot of a live session: text that won't change any more (`confirmed`)
/// and the latest guess for the words still being spoken (`tentative`).
public struct LiveUpdate: Sendable, Equatable {
    public var confirmed: String
    public var tentative: String
    public var elapsed: TimeInterval
    public var level: Float

    public init(confirmed: String = "", tentative: String = "", elapsed: TimeInterval = 0, level: Float = 0) {
        self.confirmed = confirmed
        self.tentative = tentative
        self.elapsed = elapsed
        self.level = level
    }

    public static let empty = LiveUpdate()

    public var fullText: String {
        [confirmed, tentative].filter { !$0.isEmpty }.joined(separator: " ")
    }
}

public enum LiveStopReason: Sendable {
    case silence, timeLimit, microphoneLost
}

/// Streams the microphone through a `TranscriptionEngine`.
///
/// TinyASR receives each new sample once and emits its own partial and final words.
/// For engines without native streaming, every ~0.5 s the not-yet-confirmed tail of the audio is re-transcribed. All
/// segments except the most recent ones are then "confirmed": their text is final
/// and the audio window moves past them, so each pass stays short and fast.
/// Audio only lives in memory and is dropped when the session ends.
public final class LiveTranscriptionSession: @unchecked Sendable {
    public struct Configuration: Sendable {
        public var language: SpokenLanguage = .persian
        /// Stop after this much silence following speech. nil = never.
        public var silenceTimeout: TimeInterval? = nil
        public var maxDuration: TimeInterval = 10 * 60
        /// Segments kept unconfirmed at the end of each pass.
        public var tentativeSegments = 1
        /// RMS level (0…1, see MicrophoneCapture) treated as voice.
        public var voiceThreshold: Float = 0.06
        /// When stopping, re-transcribe the whole recording in accurate mode (if no longer
        /// than this many seconds) and use that as the final text. 0 disables.
        public var finalFullPassMaxSeconds: TimeInterval = 600
        /// Keep the recorded audio after stopping (project recordings); dictation doesn't.
        public var keepAudio = false

        public init(language: SpokenLanguage = .persian, silenceTimeout: TimeInterval? = nil,
                    maxDuration: TimeInterval = 600) {
            self.language = language
            self.silenceTimeout = silenceTimeout
            self.maxDuration = maxDuration
        }
    }

    public var onUpdate: (@Sendable (LiveUpdate) -> Void)?
    public var onAutoStop: (@Sendable (LiveStopReason) -> Void)?

    private let engine: TranscriptionEngine
    private let config: Configuration
    private let mic: AudioSource
    private let lock = NSLock()

    // Guarded by `lock`.
    private var samples: [Float] = []
    private var voiceSampleIndices: [Int] = []   // sample index of each chunk that had voice
    private var lastVoiceSample = -1
    private var level: Float = 0

    // Only touched by the processing loop.
    private var confirmedSegments: [TranscriptSegment] = []
    private var confirmedOffset = 0
    private var tentativeText = ""
    private var lastProcessedCount = 0
    private var nativeStream: TinyASRStream?
    private var detectedLanguage: String?
    /// Segments from the previous pass (absolute times), for agreement-based confirmation.
    private var previousPass: [TranscriptSegment] = []

    /// The recording (16 kHz mono), available after `stop()` when `keepAudio` is on.
    public private(set) var recordedAudio: [Float] = []

    private var loopTask: Task<Void, Never>?
    private var autoStopSent = false

    /// - Parameter source: where audio comes from; the microphone by default. Pass a
    ///   `SimulatedAudioSource` to replay a file in real time (tests and benchmarks).
    public init(engine: TranscriptionEngine, configuration: Configuration, source: AudioSource? = nil) {
        self.engine = engine
        self.config = configuration
        self.mic = source ?? MicrophoneCapture()
    }

    public func start() throws {
        mic.onSamples = { [weak self] chunk, level in self?.append(chunk, level: level) }
        try mic.start()
        loopTask = Task.detached(priority: .userInitiated) { [weak self] in
            await self?.runLoop()
        }
    }

    /// Stops recording, transcribes whatever is left, and returns the final transcript.
    public func stop() async -> Transcript {
        mic.stop()
        loopTask?.cancel()
        _ = await loopTask?.value
        loopTask = nil
        let (all, voiced) = lock.withLock { (samples, lastVoiceSample >= 0) }
        let duration = AudioDecoder.duration(ofSamples: all.count)
        var finalSegments: [TranscriptSegment]?
        if voiced, config.finalFullPassMaxSeconds > 0, duration <= config.finalFullPassMaxSeconds,
           let full = try? await engine.transcribeChunked(samples: all, language: config.language, progress: nil),
           !full.text.isEmpty {
            finalSegments = full.segments
            detectedLanguage = full.language
        }
        if let finalSegments {
            confirmedSegments = finalSegments
            tentativeText = ""
            emit(elapsed: duration, level: 0)
        } else {
            await process(final: true)
        }
        nativeStream = nil
        let text = confirmedSegments.map(\.text).joined(separator: " ")
        if config.keepAudio { recordedAudio = all }
        lock.withLock {
            samples.removeAll()
            voiceSampleIndices.removeAll()
        }
        return Transcript(text: text, segments: confirmedSegments,
                          language: detectedLanguage ?? config.language.whisperCode, duration: duration)
    }

    /// Discards everything without a final pass.
    public func cancel() {
        mic.stop()
        loopTask?.cancel()
        loopTask = nil
        lock.withLock { samples.removeAll() }
    }

    // MARK: - Capture

    private func append(_ chunk: [Float], level: Float) {
        lock.withLock {
            let start = samples.count
            samples.append(contentsOf: chunk)
            self.level = level
            if level >= config.voiceThreshold {
                voiceSampleIndices.append(start)
                lastVoiceSample = samples.count
            }
        }
    }

    // MARK: - Processing loop

    private func runLoop() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(450))
            if Task.isCancelled { break }
            checkAutoStop()
            await process(final: false)
        }
    }

    private func checkAutoStop() {
        guard !autoStopSent else { return }
        let (count, lastVoice) = lock.withLock { (samples.count, lastVoiceSample) }
        let elapsed = AudioDecoder.duration(ofSamples: count)
        var reason: LiveStopReason?
        if elapsed >= config.maxDuration {
            reason = .timeLimit
        } else if let timeout = config.silenceTimeout, lastVoice >= 0,
                  AudioDecoder.duration(ofSamples: count - lastVoice) >= timeout {
            reason = .silence
        }
        if let reason {
            autoStopSent = true
            onAutoStop?(reason)
        }
    }

    private func processNative(_ engine: TinyASREngine, final: Bool) async {
        let (chunk, total, level) = lock.withLock { () -> ([Float], Int, Float) in
            let count = samples.count
            // Wait for some voiced audio before Auto commits to a language.
            if config.language == .auto, !final, lastProcessedCount == 0,
               lastVoiceSample < 0 || count - (voiceSampleIndices.first ?? count) < 32_000 {
                return ([], count, self.level)
            }
            return (Array(samples[min(lastProcessedCount, count)..<count]), count, self.level)
        }
        let elapsed = AudioDecoder.duration(ofSamples: total)
        defer { emit(elapsed: elapsed, level: level) }
        guard !chunk.isEmpty || final else { return }
        if nativeStream == nil {
            nativeStream = try? await engine.makeStream(language: config.language, initialAudio: chunk)
            detectedLanguage = nativeStream?.code
        }
        guard let stream = nativeStream, let update = try? await stream.push(chunk, final: final) else { return }
        lastProcessedCount = total
        confirmedSegments += update.confirmed
        tentativeText = update.tentative
    }

    private func process(final: Bool) async {
        if let native = engine as? TinyASREngine {
            await processNative(native, final: final)
            return
        }
        let (window, total, hasVoice, level) = lock.withLock { () -> ([Float], Int, Bool, Float) in
            let total = samples.count
            let start = min(confirmedOffset, total)
            let voiced = lastVoiceSample > start  // any voiced audio after the confirmed point
            return (Array(samples[start ..< total]), total, voiced, self.level)
        }
        let elapsed = AudioDecoder.duration(ofSamples: total)

        // Nothing new worth decoding (or only silence: Whisper hallucinates on silence).
        let newAudio = total - lastProcessedCount
        guard final || newAudio >= Int(AudioDecoder.sampleRate * 0.4) else {
            emit(elapsed: elapsed, level: level)
            return
        }
        lastProcessedCount = total
        guard hasVoice, window.count >= Int(AudioDecoder.sampleRate * 1.0) else {
            if final { tentativeText = "" }
            emit(elapsed: elapsed, level: level)
            return
        }

        guard let result = try? await engine.transcribe(samples: window, language: config.language,
                                                      mode: final ? .accurate : .fast, progress: nil) else {
            emit(elapsed: elapsed, level: level)
            return
        }
        let offsetSeconds = AudioDecoder.duration(ofSamples: confirmedOffset)
        let segments = result.segments.map { $0.shifted(by: offsetSeconds) }

        // A segment is confirmed when two consecutive passes agree on it (same text), except
        // the newest `keep` segments. Long windows confirm everything but the last segment,
        // to stay inside Whisper's 30 s context.
        let windowSeconds = AudioDecoder.duration(ofSamples: window.count)
        let keep = final ? 0 : config.tentativeSegments
        var confirmCount = 0
        if final {
            confirmCount = segments.count
        } else {
            let candidates = max(0, segments.count - keep)
            while confirmCount < candidates,
                  confirmCount < previousPass.count,
                  Self.sameText(previousPass[confirmCount].text, segments[confirmCount].text) {
                confirmCount += 1
            }
            if windowSeconds > 20 { confirmCount = max(confirmCount, segments.count - 1) }
        }
        if confirmCount > 0 {
            let toConfirm = segments.prefix(confirmCount)
            confirmedSegments.append(contentsOf: toConfirm)
            if let lastEnd = toConfirm.last?.end {
                confirmedOffset = max(confirmedOffset, Int(lastEnd * AudioDecoder.sampleRate))
            }
        }
        let rest = Array(segments.dropFirst(confirmCount))
        previousPass = rest
        tentativeText = final ? "" : rest.map(\.text).joined(separator: " ")
        emit(elapsed: elapsed, level: level)
    }

    static func sameText(_ a: String, _ b: String) -> Bool {
        let strip: (String) -> String = { $0.filter { !$0.isWhitespace && !$0.isPunctuation } }
        return strip(a) == strip(b)
    }

    private func emit(elapsed: TimeInterval, level: Float) {
        onUpdate?(LiveUpdate(
            confirmed: confirmedSegments.map(\.text).joined(separator: " "),
            tentative: tentativeText,
            elapsed: elapsed,
            level: level))
    }
}
