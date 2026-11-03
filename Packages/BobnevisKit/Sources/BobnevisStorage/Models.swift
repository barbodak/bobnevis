import BobnevisCore
import Foundation
import SwiftData

/// A conversation-like container of transcripts (one sidebar row).
@Model
public final class Project {
    public enum Kind: String, Codable, Sendable {
        case regular
        /// Built-in project that collects global-hotkey dictations.
        case dictations
        /// Built-in feed of Telegram bot transcripts (grouped by chat, no audio kept).
        case telegram
    }

    public var id: UUID = UUID()
    public var title: String = ""
    public var createdAt: Date = Date()
    public var updatedAt: Date = Date()
    public var kindRaw: String = Kind.regular.rawValue
    /// True while the title is machine-made (auto-titling may replace it). Set to false
    /// when the user renames the project.
    public var titleIsAuto: Bool = true
    /// Word count of the document when the title was last generated.
    public var titledAtWordCount: Int = 0
    /// Show speaker labels ("who said what") in this project's document.
    public var showSpeakers: Bool = false
    @Relationship(deleteRule: .cascade, inverse: \Entry.project)
    public var entries: [Entry]? = []

    public init(title: String, kind: Kind = .regular) {
        self.id = UUID()
        self.title = title
        self.kindRaw = kind.rawValue
        self.createdAt = Date()
        self.updatedAt = Date()
    }

    public var kind: Kind { Kind(rawValue: kindRaw) ?? .regular }

    public var sortedEntries: [Entry] {
        (entries ?? []).sorted { $0.createdAt < $1.createdAt }
    }

    /// Whole document text, in order.
    public var documentText: String {
        sortedEntries.map(\.text).filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    /// Most distinct speakers found in any one section (sections aren't linked yet).
    public var detectedSpeakerCount: Int {
        sortedEntries.map { Set(($0.speakerTurns ?? []).map(\.speaker)).count }.max() ?? 0
    }

    public var wordCount: Int {
        sortedEntries.reduce(0) { $0 + $1.text.split(whereSeparator: \.isWhitespace).count }
    }

    /// Short preview for the sidebar.
    public var preview: String {
        sortedEntries.last(where: { !$0.text.isEmpty })?.text ?? ""
    }
}

/// One transcript inside a project: a dropped file, a live recording or a dictation.
@Model
public final class Entry {
    public enum Kind: String, Codable, Sendable {
        case file, video, live, dictation, telegram
    }

    public enum Status: String, Codable, Sendable {
        case queued, transcribing, done, failed
    }

    public var id: UUID = UUID()
    public var kindRaw: String = Kind.file.rawValue
    public var statusRaw: String = Status.done.rawValue
    /// File name for `.file`; nil for live recordings.
    public var sourceName: String?
    public var createdAt: Date = Date()
    public var duration: Double = 0
    public var text: String = ""
    public var segmentsData: Data?
    public var language: String?
    public var modelID: String?
    public var errorMessage: String?
    /// Bookmark to the original file so it can be re-transcribed (the app never copies audio).
    public var sourceBookmark: Data?
    /// The machine transcript as it was before the user's first edit (nil = never edited).
    public var originalText: String?
    public var editedAt: Date?
    /// Recording kept by Bobnevis (project recordings), in Application Support/Bobnevis/Audio.
    public var audioFileName: String?
    /// Speaker turns from speaker detection (JSON [SpeakerTurn]); nil = not detected.
    public var speakersData: Data?
    /// User-given speaker names (JSON [Int: String]).
    public var speakerNamesData: Data?
    /// Telegram: who sent it, and from which chat (group title; nil chatTitle = private chat with the bot).
    public var senderName: String?
    public var forwardedBy: String?
    public var chatKey: String?
    public var chatTitle: String?
    public var project: Project?

    public init(kind: Kind, sourceName: String? = nil, status: Status = .done) {
        self.id = UUID()
        self.kindRaw = kind.rawValue
        self.statusRaw = status.rawValue
        self.sourceName = sourceName
        self.createdAt = Date()
    }

    public var kind: Kind { Kind(rawValue: kindRaw) ?? .file }

    public var status: Status {
        get { Status(rawValue: statusRaw) ?? .done }
        set { statusRaw = newValue.rawValue }
    }

    public var segments: [TranscriptSegment] {
        get {
            guard let segmentsData else { return [] }
            return (try? JSONDecoder().decode([TranscriptSegment].self, from: segmentsData)) ?? []
        }
        set { segmentsData = try? JSONEncoder().encode(newValue) }
    }

    public var isEdited: Bool { originalText != nil && originalText != text }

    public var speakerTurns: [SpeakerTurn]? {
        get { speakersData.flatMap { try? JSONDecoder().decode([SpeakerTurn].self, from: $0) } }
        set { speakersData = newValue.flatMap { try? JSONEncoder().encode($0) } }
    }

    public var hasSpeakers: Bool { speakersData != nil && segments.contains { $0.speaker != nil } }

    public var speakerNames: [Int: String] {
        get {
            guard let data = speakerNamesData,
                  let raw = try? JSONDecoder().decode([String: String].self, from: data) else { return [:] }
            return Dictionary(uniqueKeysWithValues: raw.compactMap { k, v in Int(k).map { ($0, v) } })
        }
        set {
            speakerNamesData = try? JSONEncoder().encode(Dictionary(uniqueKeysWithValues: newValue.map { (String($0.key), $0.value) }))
        }
    }

    /// Consecutive segments by the same speaker, as paragraphs.
    public var speakerParagraphs: [(speaker: Int, segmentIndices: [Int], text: String)] {
        var out: [(Int, [Int], String)] = []
        for (i, seg) in segments.enumerated() {
            let speaker = seg.speaker ?? -1
            if let last = out.last, last.0 == speaker {
                out[out.count - 1].1.append(i)
                out[out.count - 1].2 += (seg.text.isEmpty ? "" : " " + seg.text)
            } else {
                out.append((speaker, [i], seg.text))
            }
        }
        return out.map { (speaker: $0.0, segmentIndices: $0.1, text: $0.2.trimmingCharacters(in: .whitespaces)) }
    }

    /// Records an edit to one speaker paragraph (keeps timing; the paragraph's first
    /// segment carries the new text).
    public func editParagraph(_ indices: [Int], to newText: String) {
        var segs = segments
        for (n, i) in indices.enumerated() where i < segs.count { segs[i].text = n == 0 ? newText : "" }
        segments = segs
        userEdited(to: speakerParagraphs.map(\.text).joined(separator: "\n\n"))
    }

    /// Records a user edit, keeping the first machine transcript as the original.
    public func userEdited(to newText: String) {
        guard newText != text else { return }
        if originalText == nil { originalText = text }
        text = newText
        editedAt = Date()
    }

    /// Puts the machine transcript back.
    public func restoreOriginal() {
        guard let originalText else { return }
        text = originalText
        self.originalText = nil
        editedAt = nil
    }

    public func apply(_ transcript: Transcript, text: String, modelID: String?) {
        self.text = text
        self.segments = transcript.segments
        self.duration = transcript.duration
        self.language = transcript.language
        self.modelID = modelID
        self.status = .done
        self.errorMessage = nil
        self.originalText = nil   // a fresh transcription replaces any edits
        self.editedAt = nil
    }
}

public enum BobnevisSchema {
    public static let models: [any PersistentModel.Type] = [Project.self, Entry.self]

    public static func makeContainer(inMemory: Bool = false) throws -> ModelContainer {
        let config: ModelConfiguration
        if inMemory {
            config = ModelConfiguration(isStoredInMemoryOnly: true)
        } else {
            let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("Bobnevis", isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            config = ModelConfiguration(url: dir.appendingPathComponent("Library.store"))
        }
        return try ModelContainer(for: Schema(models), configurations: config)
    }
}
