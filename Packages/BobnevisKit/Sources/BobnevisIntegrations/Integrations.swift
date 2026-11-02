import BobnevisCore
import Foundation

/// The stable surface that add-ons use to transcribe audio with whatever model
/// the user has selected in Bobnevis. The app provides the implementation.
///
/// See `Packages/BobnevisKit/Sources/BobnevisIntegrations/README.md` for how to
/// build a module, such as a local Telegram bot transcriber.
public protocol TranscriptionService: AnyObject, Sendable {
    /// Transcribes an audio file (any supported format, including Telegram's .ogg voice notes).
    func transcribe(fileAt url: URL, language: SpokenLanguage) async throws -> IntegrationTranscript

    /// Saves a transcript into a Bobnevis project (created if needed), so it shows up in the app.
    func save(_ transcript: IntegrationTranscript, sourceName: String, toProjectNamed project: String) async throws
}

public struct IntegrationTranscript: Sendable, Codable, Hashable {
    /// Normalized (cleaned-up Persian) text.
    public var text: String
    public var segments: [TranscriptSegment]
    public var duration: TimeInterval
    public var language: String?
    public var modelID: String?

    public init(text: String, segments: [TranscriptSegment], duration: TimeInterval, language: String?, modelID: String?) {
        self.text = text
        self.segments = segments
        self.duration = duration
        self.language = language
        self.modelID = modelID
    }
}

/// An add-on that runs inside the app, e.g. a Telegram bot that transcribes voice
/// notes sent to it. Modules are registered in `IntegrationRegistry` and appear
/// in Settings → Integrations, where the user can turn them on and off.
@MainActor
public protocol IntegrationModule: AnyObject {
    /// Stable identifier, e.g. "telegram-bot".
    static var identifier: String { get }
    var displayName: String { get }
    var summary: String { get }
    var isRunning: Bool { get }

    /// Starts the module. Keep a reference to `service` for transcription.
    func start(service: TranscriptionService) async throws
    func stop() async
}

/// Holds the available modules. Add yours in `IntegrationRegistry.available`.
@MainActor
public enum IntegrationRegistry {
    public static var available: [any IntegrationModule.Type] = [
        // TelegramBotModule.self,  // ← future module; see README.md
    ]
}
