import BobnevisCore
import BobnevisIntegrations
import Foundation
import Security

/// A personal Telegram bot that transcribes voice notes, audio and videos sent to it,
/// on this Mac. Only paired Telegram accounts can use it; everyone else is refused.
///
/// Setup (done by the user in Settings): create a bot with @BotFather, paste its token,
/// then open the pairing link `t.me/<bot>?start=<code>` from their Telegram account.
@MainActor
public final class TelegramBotModule: IntegrationModule {
    public static let identifier = "telegram-bot"
    public var displayName: String { "Telegram" }
    public var summary: String { "Transcribe voice notes and videos sent to your own Telegram bot." }

    public enum Status: Equatable, Sendable {
        case stopped
        case connecting
        case running(botUsername: String)
        case error(String)
    }

    public struct Activity: Sendable, Equatable {
        public let date: Date
        public let description: String
    }

    // Observable-ish callbacks for the app.
    public var onStatus: ((Status) -> Void)?
    public var onActivity: ((Activity) -> Void)?
    public var onPaired: ((TelegramBotAPI.User) -> Void)?
    /// Called (main actor) when a chat's picture was saved to `avatarFolder`.
    public var onAvatar: ((String) -> Void)?
    /// Where chat pictures go, as "<chatId>.jpg" (groups and private chats).
    public var avatarFolder: URL?

    public private(set) var status: Status = .stopped { didSet { onStatus?(status) } }
    /// True when @BotFather's "Group Privacy" is on: the bot then can't see voice notes in groups.
    public private(set) var groupPrivacyOn = false
    public var isRunning: Bool { pollTask != nil }

    /// One-time code shown in the app; `/start <code>` from Telegram pairs that account.
    public var pairingCode: String

    private let store: TelegramSettingsStore
    private var pollTask: Task<Void, Never>?
    private var api: TelegramBotAPI?
    private var avatarChecked: [Int64: Date] = [:]
    private var service: TranscriptionService?
    private var refusedUsers: Set<Int64> = []

    public init(store: TelegramSettingsStore = .init()) {
        self.store = store
        self.pairingCode = Self.makeCode()
    }

    public static func makeCode() -> String {
        String((0 ..< 8).map { _ in "abcdefghjkmnpqrstuvwxyz23456789".randomElement()! })
    }

    // MARK: IntegrationModule

    public func start(service: TranscriptionService) async throws {
        guard pollTask == nil else { return }
        guard let token = store.token, !token.isEmpty else {
            status = .error("No bot token")
            return
        }
        self.service = service
        status = .connecting
        let api = TelegramBotAPI(token: token)
        self.api = api
        let me = try await api.getMe()
        store.botUsername = me.username
        groupPrivacyOn = me.canReadAllGroupMessages == false
        status = .running(botUsername: me.username ?? me.firstName)
        pollTask = Task { [weak self] in await self?.poll(api: api) }
    }

    public func stop() async {
        pollTask?.cancel()
        pollTask = nil
        status = .stopped
    }

    // MARK: Polling

    private func poll(api: TelegramBotAPI) async {
        var backoff: Double = 2
        while !Task.isCancelled {
            do {
                let updates = try await api.getUpdates(offset: store.updateOffset)
                backoff = 2
                if case .error = status, let name = store.botUsername { status = .running(botUsername: name) }
                for update in updates {
                    store.updateOffset = update.updateId + 1
                    if let message = update.message { await handle(message, api: api) }
                }
            } catch is CancellationError {
                return
            } catch let error as TelegramBotAPI.APIError where error.code == 401 || error.code == 409 {
                // 401 = token revoked; 409 = another client is polling this bot.
                status = .error(error.localizedDescription)
                pollTask = nil
                return
            } catch {
                if Task.isCancelled { return }
                status = .error(String(localized: "Connection problem, retrying… (\(error.localizedDescription))"))
                try? await Task.sleep(for: .seconds(backoff))
                backoff = min(backoff * 2, 60)
            }
        }
    }

    // MARK: Messages

    func handle(_ message: TelegramBotAPI.Message, api: TelegramBotAPI) async {
        guard let user = message.from, user.isBot != true else { return }
        let chatId = message.chat.id
        let thread = message.messageThreadId // reply inside the same forum topic
        let isPrivateChat = message.chat.type == "private"

        // Commands.
        if let text = message.text?.trimmingCharacters(in: .whitespaces), text.hasPrefix("/") {
            let parts = text.split(separator: " ").map(String.init)
            let command = parts[0].split(separator: "@").first.map(String.init) ?? parts[0]
            switch command {
            case "/start":
                if parts.count > 1, parts[1] == pairingCode {
                    store.pair(user)
                    pairingCode = Self.makeCode() // one-time use
                    onPaired?(user)
                    _ = try? await api.sendMessage(chatId: chatId, thread: thread, text: Strings.paired(name: user.firstName))
                    report("Paired with \(user.displayName)")
                } else if store.isPaired(user.id) {
                    _ = try? await api.sendMessage(chatId: chatId, thread: thread, text: Strings.help)
                } else if isPrivateChat {
                    _ = try? await api.sendMessage(chatId: chatId, thread: thread, text: Strings.privateBot)
                }
                return
            case "/help":
                if store.isPaired(user.id) { _ = try? await api.sendMessage(chatId: chatId, thread: thread, text: Strings.help) }
                return
            case "/lang":
                guard store.isPaired(user.id) else { return }
                let lang = parts.count > 1 ? SpokenLanguage(rawValue: parts[1]) : nil
                if let lang {
                    store.setLanguage(lang, for: chatId)
                    _ = try? await api.sendMessage(chatId: chatId, thread: thread, text: Strings.languageSet(lang))
                } else {
                    _ = try? await api.sendMessage(chatId: chatId, thread: thread, text: Strings.languageUsage)
                }
                return
            default:
                return
            }
        }

        // Media.
        let media: (ref: TelegramBotAPI.FileRef, isVideo: Bool, label: String)? = {
            if let v = message.voice { return (v, false, "voice") }
            if let a = message.audio { return (a, false, a.fileName ?? "audio") }
            if let v = message.video { return (v, true, v.fileName ?? "video") }
            if let v = message.videoNote { return (v, true, "video note") }
            if let d = message.document, let mime = d.mimeType, mime.hasPrefix("audio/") || mime.hasPrefix("video/") {
                return (d, mime.hasPrefix("video/"), d.fileName ?? "file")
            }
            return nil
        }()
        guard let media else { return }

        guard store.isPaired(user.id) else {
            // In groups, quietly ignore people who haven't paired (no noise for everyone).
            if isPrivateChat, !refusedUsers.contains(user.id) {
                refusedUsers.insert(user.id)
                _ = try? await api.sendMessage(chatId: chatId, thread: thread, text: Strings.privateBot)
            }
            return
        }
        if let size = media.ref.fileSize, size > 20 * 1024 * 1024 {
            _ = try? await api.sendMessage(chatId: chatId, thread: thread, text: Strings.tooLarge, replyTo: message.messageId)
            return
        }
        guard let service else { return }

        report("Transcribing \(media.label) from \(user.displayName)…")
        await api.react(chatId: chatId, messageId: message.messageId, emoji: "✍")
        Task { await self.refreshAvatar(chatId: chatId) }
        await api.sendChatAction(chatId: chatId, thread: thread)
        var downloaded: URL?
        defer { if let downloaded { try? FileManager.default.removeItem(at: downloaded) } }
        do {
            let file = try await api.download(fileId: media.ref.fileId, suggestedName: media.ref.fileName)
            downloaded = file
            let typing = Task { // keep "typing…" visible during long transcriptions
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(4))
                    await api.sendChatAction(chatId: chatId, thread: thread)
                }
            }
            let transcript = try await service.transcribe(fileAt: file, language: store.language(for: chatId))
            typing.cancel()

            if transcript.text.isEmpty {
                _ = try await api.sendMessage(chatId: chatId, thread: thread, text: Strings.noSpeech, replyTo: message.messageId)
            } else {
                // Say whose voice it is (the original speaker for forwarded notes).
                let speaker = message.speakerName ?? user.displayName
                for chunk in Self.split("🎙 \(speaker):\n\(transcript.text)", limit: 4000) {
                    _ = try await api.sendMessage(chatId: chatId, thread: thread, text: chunk, replyTo: message.messageId)
                }
                if media.isVideo, !transcript.segments.isEmpty {
                    let srt = SubtitleBuilder.srt(SubtitleBuilder.cues(from: transcript.segments))
                    let base = ((media.ref.fileName ?? "video") as NSString).deletingPathExtension
                    try await api.sendDocument(chatId: chatId, thread: thread, fileName: "\(base).fa.srt", contents: Data(srt.utf8),
                                               caption: Strings.subtitlesCaption, replyTo: message.messageId)
                }
            }
            let source = IntegrationSource(
                botName: store.botUsername.map { "@\($0)" }, chatKey: String(chatId),
                chatTitle: isPrivateChat ? nil : (message.chat.title ?? String(chatId)),
                senderName: message.speakerName ?? user.displayName,
                forwardedBy: message.isForwarded ? user.displayName : nil, mediaLabel: media.label)
            try? await service.save(transcript, from: source)
            report("Sent transcript to \(user.displayName)")
        } catch {
            _ = try? await api.sendMessage(chatId: chatId, thread: thread, text: Strings.failed(error.localizedDescription), replyTo: message.messageId)
            report("Failed: \(error.localizedDescription)")
        }
    }

    // MARK: Chat pictures

    /// Fetches the chat's picture (group photo or the person's profile photo) at most
    /// every 12 hours per chat. Failures are ignored: there's simply no picture.
    public func refreshAvatar(chatId: Int64) async {
        guard let api, let folder = avatarFolder else { return }
        if let last = avatarChecked[chatId], Date().timeIntervalSince(last) < 12 * 3600 { return }
        avatarChecked[chatId] = Date()
        guard let info = try? await api.getChat(chatId) else { return }
        let dest = folder.appendingPathComponent("\(chatId).jpg")
        let marker = folder.appendingPathComponent("\(chatId).id")
        guard let photo = info.photo else {
            try? FileManager.default.removeItem(at: dest)
            return
        }
        if (try? String(contentsOf: marker, encoding: .utf8)) == photo.smallFileUniqueId,
           FileManager.default.fileExists(atPath: dest.path) { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        do {
            try await api.downloadFile(fileId: photo.smallFileId, to: dest)
            try? photo.smallFileUniqueId.write(to: marker, atomically: true, encoding: .utf8)
            onAvatar?(String(chatId))
        } catch {}
    }

    public func refreshAvatars(chatIds: [Int64]) async {
        for id in chatIds { await refreshAvatar(chatId: id) }
    }

    private func report(_ text: String) {
        onActivity?(Activity(date: Date(), description: text))
    }

    /// Splits long text at sentence/word boundaries under Telegram's 4096-char limit.
    static func split(_ text: String, limit: Int) -> [String] {
        guard text.count > limit else { return [text] }
        var chunks: [String] = []
        var current = ""
        for word in text.split(separator: " ", omittingEmptySubsequences: false) {
            if current.count + word.count + 1 > limit {
                chunks.append(current)
                current = String(word)
            } else {
                current += current.isEmpty ? String(word) : " " + word
            }
        }
        if !current.isEmpty { chunks.append(current) }
        return chunks
    }

    public var store_: TelegramSettingsStore { store }
}

/// Bot replies (Persian first, with English).
enum Strings {
    static let help = """
    سلام! پیام صوتی، فایل صوتی یا ویدیو بفرستید (یا فوروارد کنید) تا متنش را برایتان بنویسم. همه‌چیز روی مک خودتان انجام می‌شود.
    برای ویدیوها فایل زیرنویس (.srt) هم می‌فرستم.
    /lang fa | en | auto  ← زبان صحبت

    Send or forward a voice note, audio or video and I'll reply with the transcript (done on your own Mac). Videos also get an .srt file.
    """
    static let privateBot = "این ربات خصوصی است. 🔒\nThis bot is private."
    static let tooLarge = "این فایل بزرگ‌تر از ۲۰ مگابایت است و تلگرام اجازهٔ دانلودش را به ربات نمی‌دهد. لطفاً آن را مستقیم در باب‌نویس باز کنید.\nThis file is over Telegram's 20 MB bot limit; open it in Bobnevis on your Mac instead."
    static let noSpeech = "صحبتی پیدا نکردم. 🤔\nNo speech found."
    static let subtitlesCaption = "زیرنویس فارسی 🎬"
    static let languageUsage = "/lang fa  یا  /lang en  یا  /lang auto"
    static func paired(name: String) -> String {
        "✅ وصل شد، \(name)! حالا پیام صوتی یا ویدیو بفرستید.\nPaired! Send me a voice note or video."
    }
    static func languageSet(_ lang: SpokenLanguage) -> String { "زبان: \(lang.displayName) ✓" }
    static func failed(_ reason: String) -> String { "متأسفم، نشد. 😕\n\(reason)" }
}

/// Bot settings: token in the Keychain; paired users, offset and languages in defaults.
public final class TelegramSettingsStore: @unchecked Sendable {
    private let defaults: UserDefaults
    private let keychainService = "dev.bobnevis.telegram"

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public struct PairedUser: Codable, Hashable, Identifiable, Sendable {
        public let id: Int64
        public let name: String
        public let username: String?
    }

    public var token: String? {
        get { Keychain.read(service: keychainService, account: "botToken") }
        set {
            if let newValue, !newValue.isEmpty {
                Keychain.write(newValue, service: keychainService, account: "botToken")
            } else {
                Keychain.delete(service: keychainService, account: "botToken")
            }
            updateOffset = nil
        }
    }

    public var botUsername: String? {
        get { defaults.string(forKey: "tg.botUsername") }
        set { defaults.set(newValue, forKey: "tg.botUsername") }
    }

    public var updateOffset: Int64? {
        get { (defaults.object(forKey: "tg.offset") as? NSNumber)?.int64Value }
        set { defaults.set(newValue.map { NSNumber(value: $0) }, forKey: "tg.offset") }
    }

    public var pairedUsers: [PairedUser] {
        get { (defaults.data(forKey: "tg.paired")).flatMap { try? JSONDecoder().decode([PairedUser].self, from: $0) } ?? [] }
        set { defaults.set(try? JSONEncoder().encode(newValue), forKey: "tg.paired") }
    }

    public func isPaired(_ id: Int64) -> Bool { pairedUsers.contains { $0.id == id } }

    public func pair(_ user: TelegramBotAPI.User) {
        guard !isPaired(user.id) else { return }
        pairedUsers.append(PairedUser(id: user.id, name: user.displayName, username: user.username))
    }

    public func unpair(_ id: Int64) { pairedUsers.removeAll { $0.id == id } }

    public func language(for chat: Int64) -> SpokenLanguage {
        SpokenLanguage(rawValue: defaults.string(forKey: "tg.lang.\(chat)") ?? "") ?? .persian
    }

    public func setLanguage(_ lang: SpokenLanguage, for chat: Int64) {
        defaults.set(lang.rawValue, forKey: "tg.lang.\(chat)")
    }
}

enum Keychain {
    static func read(service: String, account: String) -> String? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                    kSecAttrAccount as String: account, kSecReturnData as String: true]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func write(_ value: String, service: String, account: String) {
        delete(service: service, account: account)
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                    kSecAttrAccount as String: account, kSecValueData as String: Data(value.utf8)]
        SecItemAdd(query as CFDictionary, nil)
    }

    static func delete(service: String, account: String) {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                    kSecAttrAccount as String: account]
        SecItemDelete(query as CFDictionary)
    }
}
