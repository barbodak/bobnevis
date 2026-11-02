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
/// Every ~0.5 s the not-yet-confirmed tail of the audio is re-transcribed. All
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
        await process(final: true)
        let duration = AudioDecoder.duration(ofSamples: lock.withLock { samples.count })
        let text = confirmedSegments.map(\.text).joined(separator: " ")
        lock.withLock {
            samples.removeAll()
            voiceSampleIndices.removeAll()
        }
        return Transcript(text: text, segments: confirmedSegments,
                          language: config.language.whisperCode, duration: duration)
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

    private func process(final: Bool) async {
        let (window, total, hasVoice, level) = lock.withLock { () -> ([Float], Int, Bool, Float) in
            let total = samples.count
            let start = min(confirmedOffset, total)
            let voiced = voiceSampleIndices.contains { $0 >= start }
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
        guard hasVoice, window.count >= Int(AudioDecoder.sampleRate * 0.5) else {
            if final { tentativeText = "" }
            emit(elapsed: elapsed, level: level)
            return
        }

        guard let result = try? await engine.transcribe(samples: window, language: config.language, progress: nil) else {
            emit(elapsed: elapsed, level: level)
            return
        }
        let offsetSeconds = AudioDecoder.duration(ofSamples: confirmedOffset)
        let segments = result.segments.map {
            TranscriptSegment(start: $0.start + offsetSeconds, end: $0.end + offsetSeconds, text: $0.text)
        }

        // Keep the window under Whisper's 30 s context: confirm more aggressively when long.
        let windowSeconds = AudioDecoder.duration(ofSamples: window.count)
        let keep = final ? 0 : (windowSeconds > 20 ? 0 : config.tentativeSegments)
        if segments.count > keep {
            let toConfirm = segments.prefix(segments.count - keep)
            confirmedSegments.append(contentsOf: toConfirm)
            if let lastEnd = toConfirm.last?.end {
                confirmedOffset = max(confirmedOffset, Int(lastEnd * AudioDecoder.sampleRate))
            }
            tentativeText = segments.suffix(keep).map(\.text).joined(separator: " ")
        } else {
            tentativeText = segments.map(\.text).joined(separator: " ")
        }
        if final { tentativeText = "" }
        emit(elapsed: elapsed, level: level)
    }

    private func emit(elapsed: TimeInterval, level: Float) {
        onUpdate?(LiveUpdate(
            confirmed: confirmedSegments.map(\.text).joined(separator: " "),
            tentative: tentativeText,
            elapsed: elapsed,
            level: level))
    }
}
