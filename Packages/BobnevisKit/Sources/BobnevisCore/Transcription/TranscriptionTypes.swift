import Foundation

public enum SpokenLanguage: String, CaseIterable, Codable, Sendable, Identifiable {
    case auto
    case persian = "fa"
    case english = "en"

    public var id: String { rawValue }

    /// Whisper language code, or nil to auto-detect.
    public var whisperCode: String? { self == .auto ? nil : rawValue }

    public var displayName: String {
        switch self {
        case .auto: return "Auto"
        case .persian: return "فارسی"
        case .english: return "English"
        }
    }
}

public struct TranscriptSegment: Codable, Hashable, Sendable {
    public var start: TimeInterval
    public var end: TimeInterval
    public var text: String

    public init(start: TimeInterval, end: TimeInterval, text: String) {
        self.start = start
        self.end = end
        self.text = text
    }
}

public struct Transcript: Codable, Hashable, Sendable {
    public var text: String
    public var segments: [TranscriptSegment]
    public var language: String?
    public var duration: TimeInterval

    public init(text: String, segments: [TranscriptSegment], language: String?, duration: TimeInterval) {
        self.text = text
        self.segments = segments
        self.language = language
        self.duration = duration
    }

    public static let empty = Transcript(text: "", segments: [], language: nil, duration: 0)
}

/// Progress of a file transcription: fraction 0…1 and the text recognized so far.
public struct TranscriptionProgressUpdate: Sendable {
    public var fraction: Double
    public var partialText: String

    public init(fraction: Double, partialText: String) {
        self.fraction = fraction
        self.partialText = partialText
    }
}

public enum TranscriptionError: LocalizedError {
    case modelNotLoaded
    case modelNotDownloaded(String)
    case engineFailure(String)

    public var errorDescription: String? {
        switch self {
        case .modelNotLoaded: return "No speech model is loaded yet."
        case .modelNotDownloaded(let name): return "The model “\(name)” hasn't been downloaded."
        case .engineFailure(let message): return message
        }
    }
}

/// A speech-to-text backend. WhisperKit is the built-in one; others (whisper.cpp,
/// cloud APIs, a custom fine-tune runtime) can be added by conforming to this.
public protocol TranscriptionEngine: AnyObject, Sendable {
    /// Loads (and prewarms) a downloaded model. Calling again with another model swaps it.
    func load(model: ModelDescriptor, from folder: URL) async throws
    func unload() async
    var loadedModelID: String? { get async }

    /// Transcribes 16 kHz mono samples.
    func transcribe(
        samples: [Float],
        language: SpokenLanguage,
        progress: (@Sendable (TranscriptionProgressUpdate) -> Void)?
    ) async throws -> Transcript
}

public enum EngineFactory {
    public static func make(_ kind: EngineKind) -> TranscriptionEngine {
        switch kind {
        case .whisperKit: return WhisperKitEngine()
        case .mlx: return MLXBridgeEngine()
        }
    }
}
