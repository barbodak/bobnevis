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

    /// Saves a transcript into the app's feed for this integration (shown under its chat).
    /// The audio itself is never stored.
    func save(_ transcript: IntegrationTranscript, from source: IntegrationSource) async throws
}

/// Where an integration transcript came from (e.g. a Telegram chat and sender).
public struct IntegrationSource: Sendable, Hashable {
    /// The bot/integration name shown as the feed title, e.g. "@bobnevis_bot".
    public var botName: String?
    /// Stable id of the chat (group or private chat).
    public var chatKey: String
    /// Group title; nil for a private chat with the bot.
    public var chatTitle: String?
    /// Whose voice it is (for a forwarded note: its original author).
    public var senderName: String
    /// Set when someone else forwarded the note.
    public var forwardedBy: String?
    /// "voice", "video", a file name…
    public var mediaLabel: String

    public init(botName: String?, chatKey: String, chatTitle: String?, senderName: String, forwardedBy: String? = nil, mediaLabel: String) {
        self.botName = botName
        self.chatKey = chatKey
        self.chatTitle = chatTitle
        self.senderName = senderName
        self.forwardedBy = forwardedBy
        self.mediaLabel = mediaLabel
    }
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
