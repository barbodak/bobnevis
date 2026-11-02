import Foundation
import Observation
import WhisperKit

/// Knows which models exist, which are on disk, and downloads/deletes them.
/// Models live in ~/Library/Application Support/Bobnevis/Models.
@MainActor
@Observable
public final class ModelStore {
    public enum DownloadState: Equatable {
        case downloading(Double)
        case failed(String)
    }

    public private(set) var customModels: [ModelDescriptor] = []
    public private(set) var downloadStates: [String: DownloadState] = [:]
    public private(set) var installedIDs: Set<String> = []

    public var selectedModelID: String {
        didSet { defaults.set(selectedModelID, forKey: Keys.selected) }
    }

    public var allModels: [ModelDescriptor] { ModelCatalog.builtIn + customModels }

    public var selectedModel: ModelDescriptor {
        allModels.first { $0.id == selectedModelID } ?? ModelCatalog.defaultModel
    }

    public let baseURL: URL
    private let defaults: UserDefaults
    private var tasks: [String: Task<Void, Never>] = [:]

    enum Keys {
        static let selected = "selectedModelID"
        static let custom = "customModels"
    }

    public init(defaults: UserDefaults = .standard, baseURL: URL? = nil) {
        self.defaults = defaults
        self.baseURL = baseURL ?? Self.defaultBaseURL
        self.selectedModelID = defaults.string(forKey: Keys.selected) ?? ModelCatalog.defaultModel.id
        if let data = defaults.data(forKey: Keys.custom),
           let saved = try? JSONDecoder().decode([ModelDescriptor].self, from: data) {
            customModels = saved
        }
        refreshInstalled()
    }

    public static var defaultBaseURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Bobnevis/Models", isDirectory: true)
    }

    // MARK: - Queries

    /// Where the Hugging Face hub client puts a model's files.
    public func folder(for model: ModelDescriptor) -> URL {
        baseURL.appendingPathComponent("models/\(model.repo)/\(model.variant)", isDirectory: true)
    }

    public func isInstalled(_ model: ModelDescriptor) -> Bool { installedIDs.contains(model.id) }

    public var hasAnyInstalledModel: Bool { !installedIDs.isEmpty }

    public func refreshInstalled() {
        installedIDs = Set(allModels.filter { Self.looksComplete(folder(for: $0)) }.map(\.id))
    }

    static func looksComplete(_ folder: URL) -> Bool {
        let fm = FileManager.default
        return ["AudioEncoder.mlmodelc", "TextDecoder.mlmodelc", "MelSpectrogram.mlmodelc"]
            .allSatisfy { fm.fileExists(atPath: folder.appendingPathComponent($0).path) }
    }

    // MARK: - Download / delete

    public func download(_ model: ModelDescriptor) {
        guard tasks[model.id] == nil else { return }
        downloadStates[model.id] = .downloading(0)
        let base = baseURL
        tasks[model.id] = Task { [weak self] in
            do {
                try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
                _ = try await WhisperKit.download(
                    variant: model.variant,
                    downloadBase: base,
                    from: model.repo,
                    progressCallback: { progress in
                        let fraction = progress.fractionCompleted
                        Task { @MainActor [weak self] in
                            if case .downloading = self?.downloadStates[model.id] {
                                self?.downloadStates[model.id] = .downloading(fraction)
                            }
                        }
                    })
                await MainActor.run {
                    self?.downloadStates[model.id] = nil
                    self?.tasks[model.id] = nil
                    self?.refreshInstalled()
                }
            } catch is CancellationError {
                await MainActor.run {
                    self?.downloadStates[model.id] = nil
                    self?.tasks[model.id] = nil
                }
            } catch {
                await MainActor.run {
                    self?.downloadStates[model.id] = .failed(error.localizedDescription)
                    self?.tasks[model.id] = nil
                }
            }
        }
    }

    public func cancelDownload(_ model: ModelDescriptor) {
        tasks[model.id]?.cancel()
        tasks[model.id] = nil
        downloadStates[model.id] = nil
    }

    public func delete(_ model: ModelDescriptor) throws {
        let folder = folder(for: model)
        if FileManager.default.fileExists(atPath: folder.path) {
            try FileManager.default.removeItem(at: folder)
        }
        refreshInstalled()
    }

    // MARK: - Custom models

    public func addCustomModel(repo: String, variant: String, displayName: String?) {
        let model = ModelDescriptor(
            displayName: displayName?.isEmpty == false ? displayName! : variant,
            subtitle: repo, repo: repo, variant: variant,
            approximateSizeMB: 0, isCustom: true)
        guard !allModels.contains(where: { $0.id == model.id }) else { return }
        customModels.append(model)
        saveCustom()
        refreshInstalled()
    }

    public func removeCustomModel(_ model: ModelDescriptor) {
        try? delete(model)
        customModels.removeAll { $0.id == model.id }
        if selectedModelID == model.id { selectedModelID = ModelCatalog.defaultModel.id }
        saveCustom()
    }

    private func saveCustom() {
        if let data = try? JSONEncoder().encode(customModels) {
            defaults.set(data, forKey: Keys.custom)
        }
    }
}
