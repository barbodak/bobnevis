import BobnevisStorage
import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Names projects from their content with Apple's on-device model (Foundation Models):
/// a new title every time another 50 words have been added, until the user renames the
/// project themselves. Silently does nothing where Apple Intelligence isn't available.
@MainActor
final class AutoTitler {
    static let wordStep = 50
    private var running: Set<UUID> = []

    static var isAvailable: Bool {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            return SystemLanguageModel.default.availability == .available
        }
        #endif
        return false
    }

    /// Generates a new title right now (right-click → "Generate new title"). Turns auto-titling
    /// back on for this project.
    func regenerate(_ project: Project) {
        guard Self.isAvailable, !running.contains(project.id) else { return }
        let text = project.documentText
        guard !text.isEmpty else { return }
        project.titleIsAuto = true
        running.insert(project.id)
        Task {
            defer { running.remove(project.id) }
            if let title = await Self.generateTitle(for: text) {
                project.title = title
                project.titledAtWordCount = project.wordCount
            }
        }
    }

    /// Call whenever a project's text changed. `liveText` is text still being recorded.
    func update(_ project: Project, liveText: String = "") {
        guard project.kind == .regular, project.titleIsAuto, Self.isAvailable, !running.contains(project.id) else { return }
        let liveWords = liveText.split(whereSeparator: \.isWhitespace).count
        let words = project.wordCount + liveWords
        let step = Self.wordStep
        // Retitle at 50, 100, 150… words (each time a new 50-word mark is passed).
        guard words >= step, words / step > project.titledAtWordCount / step else { return }

        let text = [project.documentText, liveText].filter { !$0.isEmpty }.joined(separator: "\n\n")
        running.insert(project.id)
        Task {
            defer { running.remove(project.id) }
            guard let title = await Self.generateTitle(for: text), project.titleIsAuto else { return }
            project.title = title
            project.titledAtWordCount = words
        }
    }

    static func generateTitle(for text: String) async -> String? {
        #if canImport(FoundationModels)
        guard #available(macOS 26.0, *) else { return nil }
        // Beginning and end of the document keep the prompt small.
        let excerpt = text.count > 3000 ? String(text.prefix(2000)) + "\n…\n" + String(text.suffix(1000)) : text
        let session = LanguageModelSession(instructions: titlePrompt)
        do {
            let response = try await session.respond(to: "Transcript:\n\(excerpt)\n\nTitle:")
            return clean(response.content)
        } catch {
            return nil // unsupported language, guardrails, model busy… keep the old title
        }
        #else
        return nil
        #endif
    }

    static let defaultTitlePrompt = """
        You name transcripts so the user can find each one again in a long list. \
        Write a short, distinctive tag of 2 to 6 words that captures what makes THIS transcript \
        different from others: the specific topic, names, places, numbers or decisions it mentions. \
        Avoid generic words like "meeting", "conversation", "voice note", "discussion" or "topics" \
        unless they come with a specific detail. Prefer concrete nouns over vague summaries. \
        Use the same language as the transcript (Persian if the text is Persian). \
        Reply with only the tag: no quotes, no emoji, no trailing punctuation.
        """

    /// The instructions given to the model (editable in Settings → AI tools).
    static var titlePrompt: String {
        let custom = UserDefaults.standard.string(forKey: Prefs.Key.titlePrompt)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (custom?.isEmpty == false) ? custom! : defaultTitlePrompt
    }

    static func clean(_ raw: String) -> String? {
        var t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        t = t.components(separatedBy: .newlines).first ?? t
        t = t.trimmingCharacters(in: CharacterSet(charactersIn: "\"'«»“”*#:.،؛ "))
        if t.lowercased().hasPrefix("title") { t = String(t.drop(while: { $0 != ":" }).dropFirst()).trimmingCharacters(in: .whitespaces) }
        guard !t.isEmpty, t.count <= 80 else { return nil }
        return t
    }
}
