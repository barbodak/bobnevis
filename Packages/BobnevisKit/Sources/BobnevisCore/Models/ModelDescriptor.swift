import Foundation

public enum EngineKind: String, Codable, Sendable {
    case whisperKit
}

/// A downloadable speech model. Built-ins come from `ModelCatalog`; users can add
/// custom ones (e.g. a CoreML-converted Persian fine-tune on Hugging Face).
public struct ModelDescriptor: Codable, Hashable, Sendable, Identifiable {
    public var id: String { "\(repo)/\(variant)" }
    public var displayName: String
    public var subtitle: String
    public var engine: EngineKind
    /// Hugging Face repo, e.g. "argmaxinc/whisperkit-coreml".
    public var repo: String
    /// Folder name inside the repo, e.g. "openai_whisper-large-v3-v20240930".
    public var variant: String
    public var approximateSizeMB: Int
    public var isRecommended: Bool
    public var isCustom: Bool

    public init(displayName: String, subtitle: String, engine: EngineKind = .whisperKit,
                repo: String, variant: String, approximateSizeMB: Int,
                isRecommended: Bool = false, isCustom: Bool = false) {
        self.displayName = displayName
        self.subtitle = subtitle
        self.engine = engine
        self.repo = repo
        self.variant = variant
        self.approximateSizeMB = approximateSizeMB
        self.isRecommended = isRecommended
        self.isCustom = isCustom
    }

    public var sizeDescription: String {
        approximateSizeMB >= 1000
            ? String(format: "%.1f GB", Double(approximateSizeMB) / 1000)
            : "\(approximateSizeMB) MB"
    }
}

public enum ModelCatalog {
    public static let whisperKitRepo = "argmaxinc/whisperkit-coreml"

    public static let builtIn: [ModelDescriptor] = [
        ModelDescriptor(
            displayName: "Whisper Large v3 Turbo",
            subtitle: "Best balance of accuracy and speed. Recommended.",
            repo: whisperKitRepo, variant: "openai_whisper-large-v3-v20240930",
            approximateSizeMB: 1600, isRecommended: true),
        ModelDescriptor(
            displayName: "Whisper Large v3 Turbo (compact)",
            subtitle: "Compressed turbo for Macs with 8 GB of memory.",
            repo: whisperKitRepo, variant: "openai_whisper-large-v3-v20240930_626MB",
            approximateSizeMB: 630),
        ModelDescriptor(
            displayName: "Whisper Large v3",
            subtitle: "The full original model. Slowest, sometimes more accurate.",
            repo: whisperKitRepo, variant: "openai_whisper-large-v3",
            approximateSizeMB: 3100),
        ModelDescriptor(
            displayName: "Whisper Small",
            subtitle: "Small and fast. Noticeably less accurate in Persian.",
            repo: whisperKitRepo, variant: "openai_whisper-small",
            approximateSizeMB: 480),
    ]

    public static var defaultModel: ModelDescriptor { builtIn[0] }
}
