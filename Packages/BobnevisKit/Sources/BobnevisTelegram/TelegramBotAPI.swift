import Foundation

/// Minimal Telegram Bot API client (https://core.telegram.org/bots/api).
public struct TelegramBotAPI: Sendable {
    public struct APIError: LocalizedError {
        public let code: Int
        public let description: String
        public var errorDescription: String? { "Telegram: \(description) (\(code))" }
    }

    public struct User: Decodable, Sendable, Hashable {
        public let id: Int64
        public let isBot: Bool?
        public let firstName: String
        public let lastName: String?
        public let username: String?
        /// getMe only: false while "Group Privacy" is on in @BotFather.
        public let canReadAllGroupMessages: Bool?

        public var displayName: String {
            [firstName, lastName].compactMap { $0 }.joined(separator: " ")
        }
    }

    public struct Chat: Decodable, Sendable {
        public let id: Int64
        public let type: String
        public let title: String?
        public let username: String?
        public let firstName: String?
    }

    public struct FileRef: Decodable, Sendable {
        public let fileId: String
        public let fileSize: Int?
        public let duration: Int?
        public let mimeType: String?
        public let fileName: String?
    }

    public struct Message: Decodable, Sendable {
        public let messageId: Int
        public let from: User?
        public let chat: Chat
        public let text: String?
        public let voice: FileRef?
        public let audio: FileRef?
        public let video: FileRef?
        public let videoNote: FileRef?
        public let document: FileRef?
        public let caption: String?
        /// The forum topic the message belongs to (groups with topics).
        public let messageThreadId: Int?
        /// For forwarded messages: who originally sent it.
        public let forwardOrigin: ForwardOrigin?
        public let forwardSenderName: String?
        public let forwardFrom: User?

        /// The person whose voice this is: the original author of a forwarded message,
        /// otherwise the sender.
        public var speakerName: String? {
            forwardOrigin?.displayName ?? forwardFrom?.displayName ?? forwardSenderName ?? from?.displayName
        }

        public var isForwarded: Bool { forwardOrigin != nil || forwardFrom != nil || forwardSenderName != nil }
    }

    public struct ForwardOrigin: Decodable, Sendable {
        public let type: String
        public let senderUser: User?
        public let senderUserName: String?
        public let senderChat: Chat?
        public let chat: Chat?
        public let authorSignature: String?

        public var displayName: String? {
            if let senderUser { return senderUser.displayName }
            if let senderUserName { return senderUserName }
            if let authorSignature { return authorSignature }
            return (senderChat ?? chat).map { $0.title ?? $0.firstName ?? $0.username ?? "" }
        }
    }

    public struct Update: Decodable, Sendable {
        public let updateId: Int64
        public let message: Message?
    }

    struct Envelope<T: Decodable>: Decodable {
        let ok: Bool
        let result: T?
        let description: String?
        let errorCode: Int?
    }

    struct File: Decodable { let filePath: String? }

    public struct ChatPhoto: Decodable, Sendable {
        public let smallFileId: String
        public let smallFileUniqueId: String
    }

    /// getChat result (only the fields we use).
    public struct ChatInfo: Decodable, Sendable {
        public let id: Int64
        public let type: String
        public let title: String?
        public let firstName: String?
        public let lastName: String?
        public let photo: ChatPhoto?

        public var displayName: String {
            title ?? [firstName, lastName].compactMap { $0 }.joined(separator: " ")
        }
    }

    public func getChat(_ chatId: Int64) async throws -> ChatInfo { try await call("getChat", ["chat_id": chatId]) }

    /// Downloads a Telegram file to `destination` (replacing it).
    public func downloadFile(fileId: String, to destination: URL) async throws {
        let file: File = try await call("getFile", ["file_id": fileId])
        guard let path = file.filePath else { throw APIError(code: 0, description: "file has no path") }
        let (tmp, response) = try await session.download(from: URL(string: "https://api.telegram.org/file/bot\(token)/\(path)")!)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw APIError(code: (response as? HTTPURLResponse)?.statusCode ?? 0, description: "download failed")
        }
        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.moveItem(at: tmp, to: destination)
    }

    public let token: String
    let session: URLSession

    public init(token: String) {
        self.token = token
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 75 // longer than the 50 s long-poll
        config.timeoutIntervalForResource = 600
        config.waitsForConnectivity = true
        session = URLSession(configuration: config)
    }

    var base: URL { URL(string: "https://api.telegram.org/bot\(token)/")! }

    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        return d
    }()

    func call<T: Decodable>(_ method: String, _ params: [String: Any] = [:]) async throws -> T {
        var request = URLRequest(url: base.appendingPathComponent(method))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: params)
        let (data, _) = try await session.data(for: request)
        let envelope = try Self.decoder.decode(Envelope<T>.self, from: data)
        guard envelope.ok, let result = envelope.result else {
            throw APIError(code: envelope.errorCode ?? 0, description: envelope.description ?? "unknown error")
        }
        return result
    }

    // MARK: Methods

    public func getMe() async throws -> User { try await call("getMe") }

    public func getUpdates(offset: Int64?, timeout: Int = 50) async throws -> [Update] {
        var params: [String: Any] = ["timeout": timeout, "allowed_updates": ["message"]]
        if let offset { params["offset"] = offset }
        return try await call("getUpdates", params)
    }

    /// Downloads a file (Bot API limit: 20 MB) to a temp URL with the right extension.
    public func download(fileId: String, suggestedName: String?) async throws -> URL {
        let file: File = try await call("getFile", ["file_id": fileId])
        guard let path = file.filePath else { throw APIError(code: 0, description: "file has no path") }
        let url = URL(string: "https://api.telegram.org/file/bot\(token)/\(path)")!
        let (tmp, response) = try await session.download(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw APIError(code: (response as? HTTPURLResponse)?.statusCode ?? 0, description: "download failed")
        }
        let ext = (suggestedName as NSString?)?.pathExtension.nonEmpty ?? (path as NSString).pathExtension.nonEmpty ?? "ogg"
        let dest = FileManager.default.temporaryDirectory.appendingPathComponent("bobnevis-tg-\(UUID().uuidString).\(ext)")
        try FileManager.default.moveItem(at: tmp, to: dest)
        return dest
    }

    @discardableResult
    public func sendMessage(chatId: Int64, thread: Int? = nil, text: String, replyTo: Int? = nil) async throws -> Message {
        var params: [String: Any] = ["chat_id": chatId, "text": text]
        if let thread { params["message_thread_id"] = thread }
        if let replyTo { params["reply_parameters"] = ["message_id": replyTo, "allow_sending_without_reply": true] }
        return try await call("sendMessage", params)
    }

    /// Puts an emoji reaction on a message (a visible "got it": bots can't mark messages as read).
    public func react(chatId: Int64, messageId: Int, emoji: String) async {
        _ = try? await call("setMessageReaction", ["chat_id": chatId, "message_id": messageId,
                                                   "reaction": [["type": "emoji", "emoji": emoji]]]) as Bool
    }

    public func sendChatAction(chatId: Int64, thread: Int? = nil, action: String = "typing") async {
        var params: [String: Any] = ["chat_id": chatId, "action": action]
        if let thread { params["message_thread_id"] = thread }
        _ = try? await call("sendChatAction", params) as Bool
    }

    /// Sends a text file (e.g. subtitles) as a document.
    public func sendDocument(chatId: Int64, thread: Int? = nil, fileName: String, contents: Data, caption: String?, replyTo: Int?) async throws {
        let boundary = "bobnevis-\(UUID().uuidString)"
        var body = Data()
        func field(_ name: String, _ value: String) {
            body.append("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".data(using: .utf8)!)
        }
        field("chat_id", String(chatId))
        if let thread { field("message_thread_id", String(thread)) }
        if let caption { field("caption", caption) }
        if let replyTo, let json = try? JSONSerialization.data(withJSONObject: ["message_id": replyTo, "allow_sending_without_reply": true]) {
            field("reply_parameters", String(data: json, encoding: .utf8) ?? "")
        }
        body.append("--\(boundary)\r\nContent-Disposition: form-data; name=\"document\"; filename=\"\(fileName)\"\r\nContent-Type: application/x-subrip\r\n\r\n".data(using: .utf8)!)
        body.append(contents)
        body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)

        var request = URLRequest(url: base.appendingPathComponent("sendDocument"))
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        let (data, _) = try await session.data(for: request)
        let envelope = try Self.decoder.decode(Envelope<Message>.self, from: data)
        if !envelope.ok { throw APIError(code: envelope.errorCode ?? 0, description: envelope.description ?? "sendDocument failed") }
    }
}

extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}
