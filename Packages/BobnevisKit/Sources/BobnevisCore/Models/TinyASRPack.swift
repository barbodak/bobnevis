import CryptoKit
import Foundation

/// Pin compatible weights with the native runtime. The upstream models folder also
/// contains dozens of other language packs, so never download the entire folder.
enum TinyASRPack {
    static let revision = "7a22af6ecb5b28aab96afb92be6b528b079a4d7d"
    struct Asset {
        let name: String
        let size: Int64
        let sha256: String

        func valid(_ url: URL) throws -> Bool {
            guard ResumableDownloader.fileSize(url) == size else { return false }
            let bytes = try Data(contentsOf: url, options: .mappedIfSafe)
            return SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined() == sha256
        }
    }

    static let files = [
        Asset(name: "fa.tzf.gz", size: 35_815_690, sha256: "88dce8f9af55e337f325834222808017fe5764a35e5a8ac52375b4779808e71f"),
        Asset(name: "en-fa.tzf.gz", size: 30_111_631, sha256: "026ec5da9f9eede7619f2c18e1fe2766a389dd6368f998572d2edc7cb9e36411"),
        Asset(name: "silero_vad.onnx.gz", size: 1_936_861, sha256: "4f4fd094f7d05a852d037c5c190c91fd2c0b87047f4f788da63ad7322e7fbc13"),
        Asset(name: "tinylid.bin.gz", size: 3_877_996, sha256: "40237963d6012b31ac8a62a3efe887f0a1a1a07ed6dd99bf0b3e48b739029876")
    ]

    static func isComplete(in folder: URL) -> Bool {
        files.allSatisfy { ResumableDownloader.fileSize(folder.appendingPathComponent($0.name)) == $0.size }
    }
}

extension ResumableDownloader {
    func downloadTinyASR(to folder: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let total = Double(TinyASRPack.files.reduce(0) { $0 + $1.size })
        var completed: Int64 = 0
        for file in TinyASRPack.files {
            try Task.checkCancellation()
            let url = folder.appendingPathComponent(file.name)
            let base = completed
            if try !file.valid(url) {
                try await withRetries(3) {
                    try await self.fetch(repo: ModelCatalog.tinyASR.repo, revision: TinyASRPack.revision,
                                         path: "models/\(file.name)", to: url, expectedSize: file.size) { bytes in
                        progress(min(1, Double(base + bytes) / total))
                    }
                    guard try file.valid(url) else {
                        try FileManager.default.removeItem(at: url)
                        throw TranscriptionError.engineFailure("TinyASR download failed verification for \(file.name).")
                    }
                }
            }
            completed += file.size
            progress(Double(completed) / total)
        }
    }
}
