import BobnevisCore
import BobnevisIntegrations
import BobnevisStorage
import BobnevisTelegram
import Foundation
import Observation
import SwiftData

/// The app's implementation of the integration contract: transcribe with the selected
/// model (chunked, normalized) and save results into a project.
final class AppTranscriptionService: TranscriptionService, @unchecked Sendable {
    private weak var app: AppModel?

    init(app: AppModel) { self.app = app }

    func transcribe(fileAt url: URL, language: SpokenLanguage) async throws -> IntegrationTranscript {
        guard let app else { throw TranscriptionError.modelNotLoaded }
        let (engine, modelID) = try await MainActor.run { () -> (TranscriptionEngine, String) in
            (app.engine, app.models.selectedModel.id)
        }
        _ = try await app.readyEngine()
        let samples = try await AudioDecoder.decode(url: url)
        let transcript = try await engine.transcribeChunked(samples: samples, language: language, progress: nil)
        let normalizer = await MainActor.run { Prefs.normalizer(isolateLatin: false) }
        let segments = transcript.segments.map {
            TranscriptSegment(start: $0.start, end: $0.end, text: normalizer.normalize($0.text), words: $0.words)
        }
        return IntegrationTranscript(text: normalizer.normalize(transcript.text), segments: segments,
                                     duration: transcript.duration, language: transcript.language, modelID: modelID)
    }

    @MainActor
    func save(_ transcript: IntegrationTranscript, from source: IntegrationSource) async throws {
        guard let app else { return }
        let project = app.telegramProject(botName: source.botName)
        let entry = Entry(kind: .telegram, sourceName: source.mediaLabel)
        entry.apply(Transcript(text: transcript.text, segments: transcript.segments,
                               language: transcript.language, duration: transcript.duration),
                    text: transcript.text, modelID: transcript.modelID)
        entry.senderName = source.senderName
        entry.forwardedBy = source.forwardedBy
        entry.chatKey = source.chatKey
        entry.chatTitle = source.chatTitle
        entry.speakerTurns = [] // no audio is kept, so no speaker detection
        entry.project = project
        app.context.insert(entry)
        app.touch(project)
    }
}

/// Owns the Telegram bot: starts it at launch when enabled, exposes status for the UI.
@MainActor
@Observable
final class TelegramController {
    private(set) var status: TelegramBotModule.Status = .stopped
    private(set) var activity: [TelegramBotModule.Activity] = []
    private(set) var pairedUsers: [TelegramSettingsStore.PairedUser] = []
    private(set) var botUsername: String?
    private(set) var hasToken = false
    /// @BotFather "Group Privacy" is on: voice notes in groups never reach the bot.
    private(set) var groupPrivacyOn = false
    var pairingCode: String { module.pairingCode }

    @ObservationIgnored private let store = TelegramSettingsStore()
    @ObservationIgnored private lazy var module = makeModule()
    @ObservationIgnored private weak var app: AppModel?

    static let enabledKey = "telegramEnabled"

    init(app: AppModel) {
        self.app = app
        refresh()
    }

    private func makeModule() -> TelegramBotModule {
        let m = TelegramBotModule(store: store)
        m.onStatus = { [weak self, weak m] s in
            self?.status = s
            self?.groupPrivacyOn = m?.groupPrivacyOn ?? false
        }
        m.onActivity = { [weak self] a in
            self?.activity.insert(a, at: 0)
            if (self?.activity.count ?? 0) > 20 { self?.activity.removeLast() }
        }
        m.onPaired = { [weak self] _ in self?.refresh() }
        return m
    }

    func refresh() {
        hasToken = !(store.token ?? "").isEmpty
        pairedUsers = store.pairedUsers
        botUsername = store.botUsername
    }

    var isEnabled: Bool { UserDefaults.standard.bool(forKey: Self.enabledKey) }

    var pairingLink: URL? {
        guard let botUsername else { return nil }
        return URL(string: "https://t.me/\(botUsername)?start=\(module.pairingCode)")
    }

    /// Validates a token with getMe and stores it (Keychain) on success.
    func setToken(_ token: String) async -> String? {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            let me = try await TelegramBotAPI(token: trimmed).getMe()
            await module.stop()
            store.token = trimmed
            store.botUsername = me.username
            refresh()
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    func startIfEnabled() {
        guard isEnabled, hasToken, let app else { return }
        Task { try? await module.start(service: AppTranscriptionService(app: app)) }
    }

    func setEnabled(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: Self.enabledKey)
        if on { startIfEnabled() } else { Task { await module.stop() } }
    }

    func unpair(_ user: TelegramSettingsStore.PairedUser) {
        store.unpair(user.id)
        refresh()
    }

    func removeBot() {
        setEnabled(false)
        store.token = nil
        store.botUsername = nil
        store.pairedUsers = []
        refresh()
    }
}
