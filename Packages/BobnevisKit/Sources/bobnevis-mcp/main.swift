import BobnevisCore
import Foundation

// Bobnevis MCP server: local, on-device speech-to-text as a tool for AI agents
// (Claude Code, Claude Desktop, Cursor, …). The agent passes a file path and gets text
// back, so no audio ever goes to a cloud model, and it costs only the text's tokens.
//
//   claude mcp add bobnevis -- /Applications/Bobnevis.app/Contents/MacOS/bobnevis-mcp
//
// Protocol: MCP over stdio (JSON-RPC 2.0, one JSON object per line).

let serverVersion = "0.2.0"
let protocolVersion = "2025-06-18"

final class Server: @unchecked Sendable {
    private var engine: TranscriptionEngine?
    private var loadedModelID: String?

    /// The model selected in the Bobnevis app (shared preferences), or the best local one.
    @MainActor
    func resolveModel(_ requested: String?) -> (ModelDescriptor, URL)? {
        let appDefaults = UserDefaults(suiteName: "dev.bobnevis.Bobnevis") ?? .standard
        let store = ModelStore(defaults: appDefaults)
        let installed = store.allModels.filter { store.isInstalled($0) }
        let pick: ModelDescriptor?
        if let requested {
            pick = installed.first { $0.id == requested || $0.variant == requested || $0.repo == requested || $0.displayName == requested }
        } else if store.isInstalled(store.selectedModel) {
            pick = store.selectedModel
        } else {
            pick = installed.first { $0.isRecommended } ?? installed.first
        }
        guard let pick else { return nil }
        return (pick, store.folder(for: pick))
    }

    func readyEngine(model requested: String?) async throws -> (TranscriptionEngine, ModelDescriptor) {
        guard let (model, folder) = await resolveModel(requested) else {
            throw ToolError("No speech model is installed. Open Bobnevis once and download a model.")
        }
        if let engine, loadedModelID == model.id { return (engine, model) }
        await engine?.unload()
        let new = EngineFactory.make(model.engine)
        try await new.load(model: model, from: folder)
        engine = new
        loadedModelID = model.id
        return (new, model)
    }

    // MARK: Tools

    static let tools: [[String: Any]] = [
        [
            "name": "transcribe",
            "description": """
            Transcribe a local audio or video file to text, entirely on this Mac (Bobnevis, on-device Whisper; \
            excellent for Persian/Farsi, also English). Use this instead of uploading audio. Supports m4a, mp3, wav, \
            ogg/opus (Telegram/WhatsApp voice notes), flac, mp4, mov, mkv, webm and more. Returns plain text, \
            subtitles (srt/vtt) or timestamped segments.
            """,
            "inputSchema": [
                "type": "object",
                "properties": [
                    "path": ["type": "string", "description": "Absolute path to the audio or video file."],
                    "language": ["type": "string", "enum": ["fa", "en", "auto"], "description": "Spoken language. Default: fa (Persian)."],
                    "format": ["type": "string", "enum": ["text", "srt", "vtt", "segments"], "description": "Output format. Default: text."],
                    "model": ["type": "string", "description": "Optional model id; defaults to the model selected in Bobnevis."],
                ],
                "required": ["path"],
            ],
        ],
        [
            "name": "list_models",
            "description": "List the speech models installed in Bobnevis and which one is selected.",
            "inputSchema": ["type": "object", "properties": [String: Any]()],
        ],
    ]

    func call(_ name: String, _ args: [String: Any]) async throws -> String {
        switch name {
        case "transcribe":
            guard let path = args["path"] as? String else { throw ToolError("Missing 'path'.") }
            let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
            guard FileManager.default.fileExists(atPath: url.path) else { throw ToolError("File not found: \(url.path)") }
            let language = SpokenLanguage(rawValue: args["language"] as? String ?? "fa") ?? .persian
            let format = args["format"] as? String ?? "text"
            let (engine, model) = try await readyEngine(model: args["model"] as? String)
            let samples = try await AudioDecoder.decode(url: url)
            let transcript = try await engine.transcribeChunked(samples: samples, language: language, progress: nil)
            let normalizer = PersianNormalizer()
            let segments = transcript.segments.map {
                TranscriptSegment(start: $0.start, end: $0.end, text: normalizer.normalize($0.text), words: $0.words)
            }
            switch format {
            case "srt": return SubtitleBuilder.srt(SubtitleBuilder.cues(from: segments))
            case "vtt": return SubtitleBuilder.vtt(SubtitleBuilder.cues(from: segments))
            case "segments":
                return segments.map { String(format: "[%@ → %@] %@", clock($0.start), clock($0.end), $0.text) }
                    .joined(separator: "\n")
            default:
                let text = normalizer.normalize(transcript.text)
                let header = String(format: "(%@ of audio · model: %@)", clock(transcript.duration), model.displayName)
                return text.isEmpty ? "No speech found. \(header)" : "\(text)\n\n\(header)"
            }

        case "list_models":
            let appDefaults = UserDefaults(suiteName: "dev.bobnevis.Bobnevis") ?? .standard
            let lines = await MainActor.run { () -> [String] in
                let store = ModelStore(defaults: appDefaults)
                return store.allModels.map { m in
                    let mark = store.isInstalled(m) ? (store.selectedModelID == m.id ? "● selected" : "✓ installed") : "  not installed"
                    return "\(mark)  \(m.displayName)  [id: \(m.id)]"
                }
            }
            return lines.joined(separator: "\n")

        default:
            throw ToolError("Unknown tool: \(name)")
        }
    }

    // MARK: JSON-RPC

    func handle(_ request: [String: Any]) async -> [String: Any]? {
        let id = request["id"]
        let method = request["method"] as? String ?? ""
        let params = request["params"] as? [String: Any] ?? [:]
        switch method {
        case "initialize":
            return result(id, [
                "protocolVersion": (params["protocolVersion"] as? String) ?? protocolVersion,
                "capabilities": ["tools": ["listChanged": false]],
                "serverInfo": ["name": "bobnevis", "title": "Bobnevis (local speech-to-text)", "version": serverVersion],
                "instructions": "Use the `transcribe` tool to turn local audio/video files into text on-device (Persian and English).",
            ])
        case "notifications/initialized", "notifications/cancelled":
            return nil
        case "ping":
            return result(id, [:])
        case "tools/list":
            return result(id, ["tools": Self.tools])
        case "tools/call":
            let name = params["name"] as? String ?? ""
            let args = params["arguments"] as? [String: Any] ?? [:]
            do {
                let text = try await call(name, args)
                return result(id, ["content": [["type": "text", "text": text]], "isError": false])
            } catch {
                let message = (error as? ToolError)?.message ?? error.localizedDescription
                return result(id, ["content": [["type": "text", "text": message]], "isError": true])
            }
        default:
            if id == nil { return nil } // unknown notification
            return ["jsonrpc": "2.0", "id": id as Any, "error": ["code": -32601, "message": "Method not found: \(method)"]]
        }
    }

    func result(_ id: Any?, _ value: [String: Any]) -> [String: Any] {
        ["jsonrpc": "2.0", "id": id ?? NSNull(), "result": value]
    }
}

struct ToolError: Error {
    let message: String
    init(_ message: String) { self.message = message }
}

func clock(_ t: TimeInterval) -> String {
    let s = Int(t.rounded())
    return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
}

func send(_ object: [String: Any]) {
    guard let data = try? JSONSerialization.data(withJSONObject: object) else { return }
    FileHandle.standardOutput.write(data)
    FileHandle.standardOutput.write(Data([0x0A]))
}

// stdout is the protocol channel: keep library logs on stderr.
setvbuf(stdout, nil, _IOLBF, 0)
let server = Server()
let done = DispatchSemaphore(value: 0)
Task.detached {
    while let line = readLine(strippingNewline: true) {
        guard !line.trimmingCharacters(in: .whitespaces).isEmpty,
              let data = line.data(using: .utf8),
              let request = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else {
            send(["jsonrpc": "2.0", "id": NSNull(), "error": ["code": -32700, "message": "Parse error"]])
            continue
        }
        if let response = await server.handle(request) { send(response) }
    }
    done.signal()
}
while done.wait(timeout: .now()) == .timedOut {
    RunLoop.main.run(until: Date().addingTimeInterval(0.05))
}
