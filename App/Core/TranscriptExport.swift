import AppKit
import BobnevisCore
import BobnevisStorage
import SwiftUI
import UniformTypeIdentifiers

enum TranscriptExport {
    enum Format: String, CaseIterable, Identifiable {
        case text, markdown, speakers, subtitles
        var id: String { rawValue }
        var title: String {
            switch self {
            case .text: return String(localized: "Plain text (.txt)")
            case .markdown: return String(localized: "Markdown (.md)")
            case .speakers: return String(localized: "With timestamps and speakers (.txt)")
            case .subtitles: return String(localized: "Subtitles (.srt)")
            }
        }
        var fileExtension: String {
            switch self {
            case .text, .speakers: return "txt"
            case .markdown: return "md"
            case .subtitles: return "srt"
            }
        }
    }

    static func timestamped(_ entry: Entry) -> String {
        entry.segments.map { "[\($0.start.clockString)] \($0.text)" }.joined(separator: "\n")
    }

    /// What a speaker is called in exports: a contact's name with their tag, or the
    /// section's name for them ("Speaker 2").
    @MainActor
    static func speakerLabel(_ entry: Entry, _ speaker: Int, people: PeopleService) -> String {
        if let person = people.confirmed(entry, speaker) { return "\(person.name) (\(person.tag))" }
        // No invisible direction marks in exported text (they break search).
        return people.displayName(entry, speaker).filter { !"\u{2066}\u{2067}\u{2068}\u{2069}".contains($0) }
    }

    /// Each speaker turn with its start time and who spoke:
    ///
    ///     [0:12] Sara (#K7Q2MX)
    ///     So the budget…
    ///
    /// Sections without speakers fall back to one timestamped line per segment.
    @MainActor
    static func timestampedWithSpeakers(_ entry: Entry, people: PeopleService) -> String {
        let segments = entry.segments
        guard entry.hasSpeakers else { return segments.isEmpty ? entry.text : timestamped(entry) }
        var turns: [(speaker: Int, start: TimeInterval, text: [String])] = []
        for seg in segments where !seg.text.trimmingCharacters(in: .whitespaces).isEmpty {
            let speaker = seg.speaker ?? -1
            if let last = turns.last, last.speaker == speaker {
                turns[turns.count - 1].text.append(seg.text.trimmingCharacters(in: .whitespaces))
            } else {
                turns.append((speaker, seg.start, [seg.text.trimmingCharacters(in: .whitespaces)]))
            }
        }
        return turns.map { "[\($0.start.clockString)] \(speakerLabel(entry, $0.speaker, people: people))\n\($0.text.joined(separator: " "))" }
            .joined(separator: "\n\n")
    }

    @MainActor
    static func render(_ project: Project, as format: Format, people: PeopleService) -> String {
        let entries = project.sortedEntries.filter { !$0.text.isEmpty }
        switch format {
        case .text:
            return entries.map { "\(heading(for: $0))\n\($0.text)" }.joined(separator: "\n\n")
        case .markdown:
            return "# \(project.title)\n\n" + entries.map { "## \(heading(for: $0))\n\n\($0.text)" }.joined(separator: "\n\n")
        case .speakers:
            return entries.map { "\(heading(for: $0))\n\n\(timestampedWithSpeakers($0, people: people))" }
                .joined(separator: "\n\n\n")
        case .subtitles:
            // Entries are laid end to end on one timeline.
            var index = 1, offset: TimeInterval = 0, out: [String] = []
            for entry in entries {
                let segments = entry.segments.isEmpty
                    ? [TranscriptSegment(start: 0, end: max(entry.duration, 1), text: entry.text)]
                    : entry.segments
                for seg in segments {
                    out.append("\(index)\n\(srtTime(seg.start + offset)) --> \(srtTime(seg.end + offset))\n\(seg.text)\n")
                    index += 1
                }
                offset += max(entry.duration, segments.last?.end ?? 0)
            }
            return out.joined(separator: "\n")
        }
    }

    static func heading(for entry: Entry) -> String {
        let when = entry.createdAt.formatted(date: .abbreviated, time: .shortened)
        let name: String
        switch entry.kind {
        case .file, .video, .telegram: name = entry.sourceName ?? "Audio"
        case .live: name = String(localized: "Live recording")
        case .dictation: name = String(localized: "Dictation")
        }
        return entry.duration > 0 ? "\(name) · \(when) · \(entry.duration.clockString)" : "\(name) · \(when)"
    }

    static func srtTime(_ t: TimeInterval) -> String {
        let ms = Int((t * 1000).rounded())
        return String(format: "%02d:%02d:%02d,%03d", ms / 3_600_000, (ms / 60_000) % 60, (ms / 1000) % 60, ms % 1000)
    }

    @MainActor
    static func save(_ project: Project, as format: Format, people: PeopleService) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(project.title).\(format.fileExtension)"
        panel.allowedContentTypes = [UTType(filenameExtension: format.fileExtension) ?? .plainText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        try? render(project, as: format, people: people).write(to: url, atomically: true, encoding: .utf8)
    }
}

struct ExportMenu: View {
    @Environment(AppModel.self) private var app
    let project: Project

    var body: some View {
        Menu {
            ForEach(TranscriptExport.Format.allCases) { format in
                Button(format.title) { TranscriptExport.save(project, as: format, people: app.people) }
            }
            Divider()
            Button("Copy all text") { copy(.text) }
            Button("Copy with timestamps and speakers") { copy(.speakers) }
        } label: {
            Label("Export", systemImage: "square.and.arrow.up")
        }
        .disabled((project.entries ?? []).isEmpty)
    }

    private func copy(_ format: TranscriptExport.Format) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(TranscriptExport.render(project, as: format, people: app.people), forType: .string)
    }
}
