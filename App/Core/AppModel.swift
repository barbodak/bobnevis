import BobnevisCore
import BobnevisStorage
import Foundation
import Observation
import SwiftData

/// App-wide state and services. Views get it from the environment.
@MainActor
@Observable
final class AppModel {
    /// Debug: BOBNEVIS_SCRATCH=1 uses a throwaway in-memory library. Real files on disk
    /// (recordings, Telegram data) must never be cleaned up against it.
    static let isScratch = ProcessInfo.processInfo.environment["BOBNEVIS_SCRATCH"] == "1"

    enum EngineState: Equatable {
        case noModel
        case loading(String)
        case ready(String)
        case failed(String)

        var isReady: Bool { if case .ready = self { return true } else { return false } }
    }

    let models = ModelStore()
    /// One engine per backend; the selected model decides which one is used.
    @ObservationIgnored private var engines: [EngineKind: TranscriptionEngine] = [:]

    var engine: TranscriptionEngine { engine(for: models.selectedModel.engine) }

    private func engine(for kind: EngineKind) -> TranscriptionEngine {
        if let existing = engines[kind] { return existing }
        let created = EngineFactory.make(kind)
        engines[kind] = created
        return created
    }
    let container: ModelContainer

    private(set) var engineState: EngineState = .noModel
    var selectedProjectID: UUID? {
        didSet {
            // Remember where to go back to when leaving the Telegram chat list.
            if let old = oldValue, old != selectedProjectID, project(with: old)?.kind != .telegram {
                projectBeforeTelegram = old
            }
            if selectedProjectID != nil, selectedPersonID != nil { selectedPersonID = nil }
        }
    }
    /// A contact's page is open in the detail area (instead of a project).
    var selectedPersonID: UUID? {
        didSet { if selectedPersonID != nil, selectedProjectID != nil { selectedProjectID = nil } }
    }
    /// The Telegram chat open in the feed (its chatKey); nil = the most recent one.
    var selectedTelegramChat: String?
    @ObservationIgnored var projectBeforeTelegram: UUID?
    /// True while the bot badge flies between the sidebar row and the chat-list header
    /// (the real badges hide meanwhile).
    var botHeroFlying = false

    @ObservationIgnored lazy var queue = TranscriptionQueue(app: self)
    @ObservationIgnored lazy var recorder = LiveRecorder(app: self)
    @ObservationIgnored lazy var dictation = DictationController(app: self)
    @ObservationIgnored lazy var telegram = TelegramController(app: self)
    @ObservationIgnored let titler = AutoTitler()
    let playback = PlaybackController()
    @ObservationIgnored lazy var speakers = SpeakerService(app: self)
    @ObservationIgnored lazy var people = PeopleService(app: self)

    private var loadTask: Task<Void, Never>?

    init() {
        Prefs.register()
        do {
            // Debug: BOBNEVIS_SCRATCH=1 uses a throwaway library (for demos/snapshots).
            container = try BobnevisSchema.makeContainer(inMemory: Self.isScratch)
        } catch {
            // A broken store shouldn't brick the app; fall back to memory and say so in the log.
            NSLog("Bobnevis: couldn't open the library (\(error)); using a temporary one.")
            container = try! BobnevisSchema.makeContainer(inMemory: true)
        }
    }

    var context: ModelContext { container.mainContext }

    // MARK: - Engine

    /// Loads the selected model if it's on disk. Safe to call repeatedly.
    func loadSelectedModel() {
        let model = models.selectedModel
        guard models.isInstalled(model) else {
            engineState = .noModel
            return
        }
        if engineState == .ready(model.id) || engineState == .loading(model.id) { return }
        engineState = .loading(model.id)
        loadTask?.cancel()
        let folder = models.folder(for: model)
        let target = engine(for: model.engine)
        let others = engines.filter { $0.key != model.engine }.map(\.value)
        loadTask = Task {
            do {
                for other in others { await other.unload() } // free memory from the previous backend
                try await target.load(model: model, from: folder)
                if models.selectedModel.id == model.id { engineState = .ready(model.id) }
            } catch {
                engineState = .failed(error.localizedDescription)
            }
        }
    }

    /// Waits until a model is loaded, starting the load if needed.
    func readyEngine() async throws -> TranscriptionEngine {
        loadSelectedModel()
        while true {
            switch engineState {
            case .ready: return engine
            case .noModel: throw TranscriptionError.modelNotDownloaded(models.selectedModel.displayName)
            case .failed(let message): throw TranscriptionError.engineFailure(message)
            case .loading: try await Task.sleep(for: .milliseconds(150))
            }
        }
    }

    // MARK: - Projects

    @discardableResult
    func createProject(title: String = "") -> Project {
        let project = Project(title: title.isEmpty ? defaultProjectTitle() : title)
        context.insert(project)
        try? context.save()
        selectedProjectID = project.id
        return project
    }

    func entry(with id: UUID) -> Entry? {
        let descriptor = FetchDescriptor<Entry>(predicate: #Predicate { $0.id == id })
        return try? context.fetch(descriptor).first
    }

    func project(with id: UUID?) -> Project? {
        guard let id else { return nil }
        let descriptor = FetchDescriptor<Project>(predicate: #Predicate { $0.id == id })
        return try? context.fetch(descriptor).first
    }

    /// The built-in project that collects hotkey dictations.
    func dictationsProject() -> Project {
        let raw = Project.Kind.dictations.rawValue
        let descriptor = FetchDescriptor<Project>(predicate: #Predicate { $0.kindRaw == raw })
        if let existing = try? context.fetch(descriptor).first { return existing }
        let project = Project(title: String(localized: "Dictations"), kind: .dictations)
        context.insert(project)
        try? context.save()
        return project
    }

    /// The Telegram feed if it exists (never creates it).
    func existingTelegramProject() -> Project? {
        let raw = Project.Kind.telegram.rawValue
        return try? context.fetch(FetchDescriptor<Project>(predicate: #Predicate { $0.kindRaw == raw })).first
    }

    /// The built-in Telegram feed (one per app; titled with the bot's @name).
    /// Older versions saved into a regular project named "Telegram": that one is adopted.
    func telegramProject(botName: String? = nil) -> Project {
        let raw = Project.Kind.telegram.rawValue
        let descriptor = FetchDescriptor<Project>(predicate: #Predicate { $0.kindRaw == raw })
        let project: Project
        if let existing = try? context.fetch(descriptor).first {
            project = existing
        } else if let old = ((try? context.fetch(FetchDescriptor<Project>(predicate: #Predicate { $0.title == "Telegram" }))) ?? [])
            .first(where: { p in (p.entries ?? []).allSatisfy { $0.kind == .telegram } }) {
            old.kindRaw = raw
            project = old
        } else {
            project = Project(title: "Telegram", kind: .telegram)
            context.insert(project)
        }
        if let botName, project.title != botName { project.title = botName }
        project.titleIsAuto = false
        try? context.save()
        return project
    }

    /// One time: moves Telegram transcripts saved by older versions (scattered across
    /// regular projects, often auto-renamed) into the Telegram feed. Old sourceName was
    /// "voice · <chat>", where <chat> is the group title or, for private chats, the sender.
    func migrateLegacyTelegramEntries(pairedNames: Set<String>, botName: String?, pairedIDs: [String: Int64] = [:]) {
        defer {
            // A private chat's id is the person's id: give old "private" entries their own chat.
            let raw = Entry.Kind.telegram.rawValue
            for e in (try? context.fetch(FetchDescriptor<Entry>(predicate: #Predicate { $0.kindRaw == raw }))) ?? []
                where e.chatKey == "private" {
                if let name = e.senderName, let id = pairedIDs[name] { e.chatKey = String(id) }
            }
            try? context.save()
        }
        let raw = Entry.Kind.telegram.rawValue
        let entries = ((try? context.fetch(FetchDescriptor<Entry>(predicate: #Predicate { $0.kindRaw == raw }))) ?? [])
            .filter { $0.chatKey == nil || $0.project?.kind != .telegram }
        guard !entries.isEmpty else { return }
        let feed = telegramProject(botName: botName)
        var touched: Set<PersistentIdentifier> = []
        for entry in entries {
            if let old = entry.project, old.kind != .telegram { touched.insert(old.persistentModelID) }
            if entry.chatKey == nil {
                let parts = (entry.sourceName ?? "").components(separatedBy: " · ")
                let label = parts.first ?? "voice"
                let chat = parts.count > 1 ? parts.dropFirst().joined(separator: " · ") : ""
                entry.sourceName = label
                if chat.isEmpty || pairedNames.contains(chat) {
                    entry.chatKey = "private"
                    entry.chatTitle = nil
                    entry.senderName = chat.isEmpty ? nil : chat
                } else {
                    entry.chatKey = "group:\(chat)"
                    entry.chatTitle = chat
                }
                if entry.speakersData == nil { entry.speakerTurns = [] }
            }
            entry.project = feed
        }
        // Remove the old projects that are now empty.
        let allEntries = (try? context.fetch(FetchDescriptor<Entry>())) ?? []
        let stillUsed = Set(allEntries.compactMap { $0.project?.persistentModelID })
        for project in (try? context.fetch(FetchDescriptor<Project>())) ?? []
            where touched.contains(project.persistentModelID) && !stillUsed.contains(project.persistentModelID) {
            if selectedProjectID == project.id { selectedProjectID = feed.id }
            context.delete(project)
        }
        try? context.save()
    }

    func delete(_ project: Project) {
        if selectedProjectID == project.id { selectedProjectID = nil }
        context.delete(project)
        try? context.save()
    }

    func touch(_ project: Project) {
        project.updatedAt = Date()
        try? context.save()
        titler.update(project)
    }

    private func defaultProjectTitle() -> String {
        let f = DateFormatter()
        f.dateFormat = "MMM d, HH:mm"
        return String(localized: "New project") + " · " + f.string(from: Date())
    }
}

