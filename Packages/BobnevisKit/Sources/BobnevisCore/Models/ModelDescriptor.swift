import Foundation

public enum EngineKind: String, Codable, Sendable {
    /// On-device CoreML via WhisperKit (default, needs nothing installed).
    case whisperKit
    /// MLX Whisper weights run through Python `mlx_whisper` (advanced).
    case mlx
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

    /// MLX Whisper models already in the Hugging Face cache (downloaded by mlx_whisper or
    /// huggingface-cli). They're used in place, never copied.
    public static func localMLXModels() -> [(ModelDescriptor, URL)] {
        var found: [(ModelDescriptor, URL)] = bobnevisMLXModels()
        let hub = hubCacheURL
        guard let repos = try? FileManager.default.contentsOfDirectory(atPath: hub.path) else { return found }
        for dir in repos.sorted() where dir.hasPrefix("models--") && dir.lowercased().contains("whisper") {
            let snapshots = hub.appendingPathComponent(dir).appendingPathComponent("snapshots")
            guard let revs = try? FileManager.default.contentsOfDirectory(atPath: snapshots.path) else { continue }
            for rev in revs {
                let folder = snapshots.appendingPathComponent(rev)
                let fm = FileManager.default
                let hasWeights = fm.fileExists(atPath: folder.appendingPathComponent("weights.safetensors").path)
                    || fm.fileExists(atPath: folder.appendingPathComponent("weights.npz").path)
                guard hasWeights, fm.fileExists(atPath: folder.appendingPathComponent("config.json").path) else { continue }
                let repo = dir.dropFirst("models--".count).replacingOccurrences(of: "--", with: "/")
                let name = repo.split(separator: "/").last.map(String.init) ?? repo
                let size = fileSizeMB(folder.appendingPathComponent("weights.safetensors")) * 1_000_000
                found.append((ModelDescriptor(
                    displayName: prettyMLXName(name),
                    subtitle: "MLX · \(repo) (already on this Mac)",
                    engine: .mlx, repo: repo, variant: "mlx",
                    approximateSizeMB: size / 1_000_000), folder))
                break
            }
        }
        return found
    }

    /// Folder for MLX models converted by Bobnevis (e.g. Persian fine-tunes):
    /// ~/Library/Application Support/Bobnevis/Models/mlx/<name>/{config.json, weights.safetensors}
    public static var bobnevisMLXFolder: URL {
        ModelStore.defaultBaseURL.appendingPathComponent("mlx", isDirectory: true)
    }

    static func bobnevisMLXModels() -> [(ModelDescriptor, URL)] {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: bobnevisMLXFolder.path) else { return [] }
        return names.sorted().compactMap { name in
            let folder = bobnevisMLXFolder.appendingPathComponent(name)
            guard fm.fileExists(atPath: folder.appendingPathComponent("weights.safetensors").path),
                  fm.fileExists(atPath: folder.appendingPathComponent("config.json").path) else { return nil }
            let info = (try? JSONSerialization.jsonObject(with: Data(contentsOf: folder.appendingPathComponent("bobnevis.json")))) as? [String: String]
            return (ModelDescriptor(
                displayName: info?["displayName"] ?? name,
                subtitle: info?["subtitle"] ?? "MLX",
                engine: .mlx, repo: "local/\(name)", variant: "mlx",
                approximateSizeMB: fileSizeMB(folder.appendingPathComponent("weights.safetensors")), isRecommended: info?["recommended"] == "true"), folder)
        }
    }

    /// Size in MB, following symlinks (the HF cache links snapshot files to blobs).
    static func fileSizeMB(_ url: URL) -> Int {
        let resolved = (try? FileManager.default.destinationOfSymbolicLink(atPath: url.path))
            .map { URL(fileURLWithPath: $0, relativeTo: url.deletingLastPathComponent()) } ?? url
        let bytes = (try? resolved.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        return bytes / 1_000_000
    }

    static var hubCacheURL: URL {
        if let env = ProcessInfo.processInfo.environment["HF_HUB_CACHE"] { return URL(fileURLWithPath: env) }
        if let home = ProcessInfo.processInfo.environment["HF_HOME"] { return URL(fileURLWithPath: home).appendingPathComponent("hub") }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".cache/huggingface/hub")
    }

    static func prettyMLXName(_ name: String) -> String {
        let base = name.replacingOccurrences(of: "-mlx", with: "").replacingOccurrences(of: "whisper-", with: "")
        let words = base.split(separator: "-").map { $0.prefix(1).uppercased() + $0.dropFirst() }
        return "Whisper " + words.joined(separator: " ") + " (MLX)"
    }
}
