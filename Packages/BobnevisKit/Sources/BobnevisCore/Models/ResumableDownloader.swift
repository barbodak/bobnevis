import Foundation

/// Downloads a model folder from Hugging Face file by file, resuming partial files
/// with HTTP Range requests. Built for flaky connections: a dropped connection only
/// costs a retry, never a restart of a multi-gigabyte download.
public final class ResumableDownloader: @unchecked Sendable {
    public struct RemoteFile: Decodable, Sendable {
        public let type: String
        public let path: String
        public let size: Int64?
    }

    public enum DownloadError: LocalizedError {
        case listingFailed(String)
        case http(Int, String)
        public var errorDescription: String? {
            switch self {
            case .listingFailed(let m): return "Couldn't list the model files: \(m)"
            case .http(let code, let path): return "Download failed (HTTP \(code)) for \(path)"
            }
        }
    }

    let endpoint: URL
    let session: URLSession

    public init(endpoint: URL = URL(string: "https://huggingface.co")!) {
        self.endpoint = endpoint
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 60        // per stall, not per file
        config.timeoutIntervalForResource = 60 * 60 * 6
        config.waitsForConnectivity = true
        session = URLSession(configuration: config)
    }

    /// Lists all files under `folder` in `repo` (recursively).
    public func listFiles(repo: String, folder: String) async throws -> [RemoteFile] {
        let url = endpoint.appendingPathComponent("api/models/\(repo)/tree/main/\(folder)")
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "recursive", value: "true")]
        let (data, response) = try await session.data(from: components.url!)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw DownloadError.listingFailed("HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0)")
        }
        return try JSONDecoder().decode([RemoteFile].self, from: data).filter { $0.type == "file" }
    }

    /// Downloads every file of `folder` into `destination/folder/...`.
    /// `progress` reports overall bytes fraction.
    public func download(repo: String, folder: String, to destination: URL,
                         retries: Int = 12,
                         progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        let files = try await withRetries(retries) { try await self.listFiles(repo: repo, folder: folder) }
        let total = max(1, files.reduce(Int64(0)) { $0 + ($1.size ?? 0) })
        let counter = ByteCounter()

        for file in files {
            try Task.checkCancellation()
            let local = destination.appendingPathComponent(file.path)
            try FileManager.default.createDirectory(at: local.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let size = file.size, Self.fileSize(local) == size {
                counter.add(size)
                progress(Double(counter.value) / Double(total))
                continue
            }
            let base = counter.value
            try await withRetries(retries) {
                try await self.fetch(repo: repo, path: file.path, to: local, expectedSize: file.size) { done in
                    progress(Double(base + done) / Double(total))
                }
            }
            counter.add(file.size ?? Self.fileSize(local))
        }
        return destination.appendingPathComponent(folder)
    }

    // MARK: - Internals

    func withRetries<T>(_ retries: Int, _ body: () async throws -> T) async throws -> T {
        var attempt = 0
        while true {
            do {
                return try await body()
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                attempt += 1
                if attempt > retries || Task.isCancelled { throw error }
                try await Task.sleep(for: .seconds(min(30, Double(attempt) * 2)))
            }
        }
    }

    /// Streams one file to `<local>.part`, resuming from its current size, then moves it into place.
    func fetch(repo: String, revision: String = "main", path: String, to local: URL, expectedSize: Int64?,
                       progress: @escaping @Sendable (Int64) -> Void) async throws {
        let part = local.appendingPathExtension("part")
        if !FileManager.default.fileExists(atPath: part.path) {
            FileManager.default.createFile(atPath: part.path, contents: nil)
        }
        var offset = Self.fileSize(part)
        if let expectedSize, offset > expectedSize { // corrupt leftover
            try Data().write(to: part)
            offset = 0
        }
        let encodedPath = path.split(separator: "/").map {
            String($0).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String($0)
        }.joined(separator: "/")
        var request = URLRequest(url: URL(string: "\(endpoint.absoluteString)/\(repo)/resolve/\(revision)/\(encodedPath)")!)
        if offset > 0 { request.setValue("bytes=\(offset)-", forHTTPHeaderField: "Range") }

        let (bytes, response) = try await session.bytes(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 416 { // already complete
            try finish(part: part, local: local)
            return
        }
        guard status == 200 || status == 206 else { throw DownloadError.http(status, path) }
        let handle = try FileHandle(forWritingTo: part)
        defer { try? handle.close() }
        if status == 200 { // server ignored Range: start over
            try handle.truncate(atOffset: 0)
            offset = 0
        } else {
            try handle.seekToEnd()
        }

        var buffer = Data()
        buffer.reserveCapacity(1 << 20)
        var written = offset
        var lastReport = Date.distantPast
        for try await byte in bytes {
            buffer.append(byte)
            if buffer.count >= 1 << 20 {
                try handle.write(contentsOf: buffer)
                written += Int64(buffer.count)
                buffer.removeAll(keepingCapacity: true)
                if Date().timeIntervalSince(lastReport) > 0.25 {
                    progress(written)
                    lastReport = Date()
                }
                try Task.checkCancellation()
            }
        }
        if !buffer.isEmpty {
            try handle.write(contentsOf: buffer)
            written += Int64(buffer.count)
        }
        progress(written)
        if let expectedSize, written < expectedSize {
            throw URLError(.networkConnectionLost)
        }
        try handle.close()
        try finish(part: part, local: local)
    }

    private func finish(part: URL, local: URL) throws {
        if FileManager.default.fileExists(atPath: local.path) {
            try FileManager.default.removeItem(at: local)
        }
        try FileManager.default.moveItem(at: part, to: local)
    }

    static func fileSize(_ url: URL) -> Int64 {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value ?? 0
    }
}

private final class ByteCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var _value: Int64 = 0
    var value: Int64 { lock.withLock { _value } }
    func add(_ n: Int64) { lock.withLock { _value += n } }
}
