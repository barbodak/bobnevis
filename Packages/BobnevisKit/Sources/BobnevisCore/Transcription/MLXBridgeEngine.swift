import Foundation

/// Runs MLX Whisper models (e.g. the ones `mlx_whisper` already downloaded into
/// ~/.cache/huggingface) through a long-lived Python helper process. The model stays
/// loaded between requests, so live dictation passes are fast.
///
/// Requires Python 3 with the `mlx_whisper` package. This is an advanced/optional
/// backend; the default engine (WhisperKit) needs nothing installed.
public actor MLXBridgeEngine: TranscriptionEngine {
    private var process: Process?
    private var stdinPipe: Pipe?
    private var reader: LineReader?
    private var currentModelID: String?
    private var progressHandler: (@Sendable (Double) -> Void)?
    private let stderrState = StderrProgress()

    public init() {}

    public var loadedModelID: String? { currentModelID }

    // MARK: - Python discovery

    /// Finds a python3 that can `import mlx_whisper`. Cached after the first call.
    public static func findPython() -> String? {
        if let cached = cachedPython { return cached.isEmpty ? nil : cached }
        let candidates = [
            ProcessInfo.processInfo.environment["BOBNEVIS_PYTHON"],
            "/Library/Frameworks/Python.framework/Versions/Current/bin/python3",
            "/opt/homebrew/bin/python3",
            "/usr/local/bin/python3",
            NSHomeDirectory() + "/.pyenv/shims/python3",
            NSHomeDirectory() + "/miniforge3/bin/python3",
            NSHomeDirectory() + "/miniconda3/bin/python3",
            NSHomeDirectory() + "/anaconda3/bin/python3",
            "/usr/bin/python3",
        ].compactMap { $0 }
        for path in candidates where FileManager.default.isExecutableFile(atPath: path) {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: path)
            p.arguments = ["-c", "import mlx_whisper"]
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            do {
                try p.run()
                p.waitUntilExit()
                if p.terminationStatus == 0 {
                    cachedPython = path
                    return path
                }
            } catch { continue }
        }
        cachedPython = ""
        return nil
    }

    nonisolated(unsafe) private static var cachedPython: String?

    /// Helper processes started by any instance, so they can be stopped synchronously at quit.
    nonisolated(unsafe) private static var running: [Process] = []
    private static let runningLock = NSLock()

    /// Stops every helper right away (call from applicationWillTerminate).
    public nonisolated static func terminateAllHelpers() {
        runningLock.withLock {
            for p in running where p.isRunning { p.terminate() }
            running.removeAll()
        }
    }

    static var helperScriptURL: URL? {
        Bundle.module.url(forResource: "mlx_helper", withExtension: "py")
    }

    // MARK: - TranscriptionEngine

    public func load(model: ModelDescriptor, from folder: URL) async throws {
        if currentModelID == model.id, process?.isRunning == true { return }
        await unload()
        guard let python = Self.findPython() else {
            throw TranscriptionError.engineFailure("MLX models need Python 3 with the mlx_whisper package (pip install mlx-whisper).")
        }
        guard let script = Self.helperScriptURL else {
            throw TranscriptionError.engineFailure("The MLX helper script is missing from the app.")
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: python)
        p.arguments = ["-u", script.path]
        var env = ProcessInfo.processInfo.environment
        env["HF_HUB_OFFLINE"] = "1"
        env["TQDM_MININTERVAL"] = "0.3"
        p.environment = env
        let input = Pipe(), output = Pipe(), errors = Pipe()
        p.standardInput = input
        p.standardOutput = output
        p.standardError = errors
        let state = stderrState
        errors.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            // EOF keeps a pipe readable. Stop watching it when the helper exits.
            if data.isEmpty { handle.readabilityHandler = nil; return }
            guard let text = String(data: data, encoding: .utf8) else { return }
            state.consume(text)
        }
        try p.run()
        Self.runningLock.withLock { Self.running.append(p) }
        process = p
        stdinPipe = input
        reader = LineReader(handle: output.fileHandleForReading)

        let reply = try await request(["cmd": "load", "model": folder.path])
        guard reply["ok"] as? Bool == true else {
            await unload()
            throw TranscriptionError.engineFailure("Couldn't load \(model.displayName): \(reply["error"] as? String ?? "unknown error")")
        }
        currentModelID = model.id
    }

    public func unload() async {
        if let process, process.isRunning {
            try? stdinPipe?.fileHandleForWriting.close()
            process.terminate()
        }
        process = nil
        stdinPipe = nil
        reader = nil
        currentModelID = nil
    }

    public func transcribe(samples: [Float], language: SpokenLanguage, mode: TranscriptionMode,
                           progress: (@Sendable (TranscriptionProgressUpdate) -> Void)?) async throws -> Transcript {
        guard process?.isRunning == true else { throw TranscriptionError.modelNotLoaded }
        let duration = AudioDecoder.duration(ofSamples: samples.count)

        // Hand the audio over as a raw float32 file in a private temp dir (deleted right after).
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("bobnevis-\(UUID().uuidString).f32")
        try samples.withUnsafeBufferPointer { try Data(buffer: $0).write(to: url, options: .atomic) }
        defer { try? FileManager.default.removeItem(at: url) }

        stderrState.handler = progress.map { cb in { fraction in cb(TranscriptionProgressUpdate(fraction: fraction, partialText: "")) } }
        defer { stderrState.handler = nil }

        var req: [String: Any] = ["cmd": "transcribe", "audio": url.path, "final": mode == .accurate, "progress": progress != nil]
        req["language"] = language.whisperCode ?? NSNull()
        // Prompt only on accurate passes: on short live windows it can be echoed back.
        if mode == .accurate, let prompt = DecodingPrompt.text(for: language) { req["prompt"] = prompt }
        let reply = try await request(req)
        guard reply["ok"] as? Bool == true else {
            throw TranscriptionError.engineFailure(reply["error"] as? String ?? "MLX transcription failed")
        }
        let segments = HallucinationFilter.clean((reply["segments"] as? [[String: Any]] ?? []).compactMap { s -> TranscriptSegment? in
            guard let text = s["text"] as? String, !text.isEmpty else { return nil }
            return TranscriptSegment(start: s["start"] as? Double ?? 0, end: s["end"] as? Double ?? 0, text: text)
        })
        return Transcript(text: segments.map(\.text).joined(separator: " "), segments: segments,
                          language: reply["language"] as? String ?? language.whisperCode, duration: duration)
    }

    // MARK: - IPC

    private func request(_ object: [String: Any]) async throws -> [String: Any] {
        guard let stdinPipe, let reader else { throw TranscriptionError.modelNotLoaded }
        var data = try JSONSerialization.data(withJSONObject: object)
        data.append(0x0A)
        try stdinPipe.fileHandleForWriting.write(contentsOf: data)
        // Skip anything that isn't a JSON reply (stray library output).
        var next = await reader.nextLine()
        while let candidate = next, !candidate.hasPrefix("{") { next = await reader.nextLine() }
        guard let line = next else {
            throw TranscriptionError.engineFailure("The MLX helper stopped unexpectedly.")
        }
        guard let reply = try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else {
            throw TranscriptionError.engineFailure("Bad reply from the MLX helper.")
        }
        return reply
    }
}

/// Reads newline-delimited text from a pipe asynchronously.
final class LineReader: @unchecked Sendable {
    private let lock = NSLock()
    private var buffer = Data()
    private var lines: [String] = []
    private var waiters: [CheckedContinuation<String?, Never>] = []
    private var closed = false

    init(handle: FileHandle) {
        handle.readabilityHandler = { [weak self] h in
            let data = h.availableData
            if data.isEmpty { h.readabilityHandler = nil }
            self?.receive(data)
        }
    }

    private func receive(_ data: Data) {
        var resume: [(CheckedContinuation<String?, Never>, String?)] = []
        lock.withLock {
            if data.isEmpty {
                closed = true
                resume = waiters.map { ($0, nil) }
                waiters.removeAll()
                return
            }
            buffer.append(data)
            while let nl = buffer.firstIndex(of: 0x0A) {
                let lineData = buffer[buffer.startIndex ..< nl]
                buffer.removeSubrange(buffer.startIndex ... nl)
                let line = String(decoding: lineData, as: UTF8.self)
                if !waiters.isEmpty {
                    resume.append((waiters.removeFirst(), line))
                } else {
                    lines.append(line)
                }
            }
        }
        for (c, line) in resume { c.resume(returning: line) }
    }

    func nextLine() async -> String? {
        await withCheckedContinuation { c in
            lock.lock()
            if !lines.isEmpty {
                let line = lines.removeFirst()
                lock.unlock()
                c.resume(returning: line)
            } else if closed {
                lock.unlock()
                c.resume(returning: nil)
            } else {
                waiters.append(c)
                lock.unlock()
            }
        }
    }
}

/// Parses tqdm "123/4567" progress from the helper's stderr.
final class StderrProgress: @unchecked Sendable {
    private let lock = NSLock()
    private var _handler: (@Sendable (Double) -> Void)?
    var handler: (@Sendable (Double) -> Void)? {
        get { lock.withLock { _handler } }
        set { lock.withLock { _handler = newValue } }
    }

    private static let regex = try! NSRegularExpression(pattern: "(\\d+)/(\\d+)")

    func consume(_ text: String) {
        guard let handler else { return }
        let ns = text as NSString
        guard let match = Self.regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).last,
              let done = Double(ns.substring(with: match.range(at: 1))),
              let total = Double(ns.substring(with: match.range(at: 2))), total > 0
        else { return }
        handler(min(1, done / total))
    }
}
