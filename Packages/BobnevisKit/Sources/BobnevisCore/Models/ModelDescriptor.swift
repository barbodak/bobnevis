import Foundation

public enum EngineKind: String, Codable, Sendable {
    /// On-device CoreML via WhisperKit (default, needs nothing installed).
    case whisperKit
    /// MLX Whisper weights run through Python `mlx_whisper` (advanced).
    case mlx
    case tinyASR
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
    /// 1–5, Persian accuracy (from our FLEURS benchmarks where measured).
    public var accuracy: Int = 3
    /// 1–5, speed on Apple Silicon.
    public var speed: Int = 3
    /// Minimum memory for a comfortable experience, in GB.
    public var minMemoryGB: Int = 8

    public init(displayName: String, subtitle: String, engine: EngineKind = .whisperKit,
                repo: String, variant: String, approximateSizeMB: Int,
                isRecommended: Bool = false, isCustom: Bool = false,
                accuracy: Int = 3, speed: Int = 3, minMemoryGB: Int = 8) {
        self.accuracy = accuracy
        self.speed = speed
        self.minMemoryGB = minMemoryGB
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

    public static let tinyASR = ModelDescriptor(
        displayName: "Telegram TinyASR",
        subtitle: "On-device Persian and English with word timestamps. Auto picks one language per recording.",
        engine: .tinyASR, repo: "TelegramMessenger/TinyASR", variant: "tinyasr",
        approximateSizeMB: 72, minMemoryGB: 4)

    public static let builtIn: [ModelDescriptor] = [
        ModelDescriptor(
            displayName: "Whisper Large v3 Turbo",
            subtitle: "Best balance of accuracy and speed. Recommended.",
            repo: whisperKitRepo, variant: "openai_whisper-large-v3-v20240930",
            approximateSizeMB: 1600, isRecommended: true, accuracy: 3, speed: 3, minMemoryGB: 8),
        tinyASR,
        ModelDescriptor(
            displayName: "Whisper Large v3 Turbo (compact)",
            subtitle: "Compressed turbo for Macs with 8 GB of memory.",
            repo: whisperKitRepo, variant: "openai_whisper-large-v3-v20240930_626MB",
            approximateSizeMB: 630, accuracy: 3, speed: 3, minMemoryGB: 8),
        ModelDescriptor(
            displayName: "Whisper Large v3",
            subtitle: "The full original model. Slowest, sometimes more accurate.",
            repo: whisperKitRepo, variant: "openai_whisper-large-v3",
            approximateSizeMB: 3100, accuracy: 3, speed: 1, minMemoryGB: 16),
        ModelDescriptor(
            displayName: "Whisper Small",
            subtitle: "Small and fast. Noticeably less accurate in Persian.",
            repo: whisperKitRepo, variant: "openai_whisper-small",
            approximateSizeMB: 480, accuracy: 1, speed: 5, minMemoryGB: 8),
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
                let info = mlxInfo(for: name)
                found.append((ModelDescriptor(
                    displayName: prettyMLXName(name),
                    subtitle: info.subtitle,
                    engine: .mlx, repo: repo, variant: "mlx",
                    approximateSizeMB: size / 1_000_000,
                    accuracy: info.accuracy, speed: info.speed, minMemoryGB: info.memory), folder))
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
                approximateSizeMB: fileSizeMB(folder.appendingPathComponent("weights.safetensors")),
                isRecommended: info?["recommended"] == "true",
                accuracy: Int(info?["accuracy"] ?? "") ?? 3, speed: Int(info?["speed"] ?? "") ?? 4,
                minMemoryGB: Int(info?["memoryGB"] ?? "") ?? 8), folder)
        }
    }

    /// Size in MB, following symlinks (the HF cache links snapshot files to blobs).
    static func fileSizeMB(_ url: URL) -> Int {
        let resolved = (try? FileManager.default.destinationOfSymbolicLink(atPath: url.path))
            .map { URL(fileURLWithPath: $0, relativeTo: url.deletingLastPathComponent()) } ?? url
        let bytes = (try? resolved.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        return bytes / 1_000_000
    }

    /// Descriptions for well-known MLX Whisper models (MLX runs on the GPU; on M-series Pro/Max
    /// chips it measured ~2.5× faster than the CoreML build of the same model).
    static func mlxInfo(for name: String) -> (subtitle: String, accuracy: Int, speed: Int, memory: Int) {
        let n = name.lowercased()
        if n.contains("turbo") {
            return ("Large v3 Turbo on Apple's MLX (GPU). Same accuracy as Turbo, about 2.5× faster on Pro/Max chips. Needs Python with mlx-whisper.", 3, 5, 8)
        }
        if n.contains("large") {
            return ("Full Large v3 on MLX (GPU). Very slightly more accurate than Turbo, about 2.5× slower. Needs Python with mlx-whisper.", 3, 3, 16)
        }
        if n.contains("medium") {
            return ("Medium on MLX (GPU). Smaller and fast, less accurate in Persian. Needs Python with mlx-whisper.", 2, 4, 8)
        }
        if n.contains("small") || n.contains("base") || n.contains("tiny") {
            return ("A small MLX model: very fast, much less accurate in Persian.", 1, 5, 8)
        }
        return ("MLX Whisper model already on this Mac. Needs Python with mlx-whisper.", 3, 3, 8)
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


/// What this Mac can comfortably run, for model recommendations.
public struct MacProfile: Sendable {
    public let chip: String
    public let memoryGB: Int

    public static let current: MacProfile = {
        var size = 0
        sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0)
        var buffer = [CChar](repeating: 0, count: max(size, 1))
        sysctlbyname("machdep.cpu.brand_string", &buffer, &size, nil, 0)
        let chip = String(cString: buffer)
        let gb = Int((Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824).rounded())
        return MacProfile(chip: chip.isEmpty ? "Mac" : chip, memoryGB: gb)
    }()

    /// Pro/Max/Ultra chips have big GPUs, where MLX shines.
    public var hasBigGPU: Bool { ["Pro", "Max", "Ultra"].contains { chip.contains($0) } }

    public func canRun(_ model: ModelDescriptor) -> Bool { memoryGB >= model.minMemoryGB }

    /// The best model for this Mac among `candidates` (installed or downloadable):
    /// most accurate that fits in memory, then fastest.
    public func best(of candidates: [ModelDescriptor]) -> ModelDescriptor? {
        candidates.filter(canRun).max { a, b in
            (a.accuracy, a.speed) < (b.accuracy, b.speed)
        }
    }
}
