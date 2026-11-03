import AppKit
import BobnevisCore
import BobnevisStorage
import SwiftUI
import UniformTypeIdentifiers

enum TranscriptExport {
    enum Format: String, CaseIterable, Identifiable {
        case text = "txt", markdown = "md", subtitles = "srt"
        var id: String { rawValue }
        var title: String {
            switch self {
            case .text: return String(localized: "Plain text (.txt)")
            case .markdown: return String(localized: "Markdown (.md)")
            case .subtitles: return String(localized: "Subtitles (.srt)")
            }
        }
    }

    static func timestamped(_ entry: Entry) -> String {
        entry.segments.map { "[\($0.start.clockString)] \($0.text)" }.joined(separator: "\n")
    }

    static func render(_ project: Project, as format: Format) -> String {
        let entries = project.sortedEntries.filter { !$0.text.isEmpty }
        switch format {
        case .text:
            return entries.map { "\(heading(for: $0))\n\($0.text)" }.joined(separator: "\n\n")
        case .markdown:
            return "# \(project.title)\n\n" + entries.map { "## \(heading(for: $0))\n\n\($0.text)" }.joined(separator: "\n\n")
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
    static func save(_ project: Project, as format: Format) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(project.title).\(format.rawValue)"
        panel.allowedContentTypes = [UTType(filenameExtension: format.rawValue) ?? .plainText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        try? render(project, as: format).write(to: url, atomically: true, encoding: .utf8)
    }
}

struct ExportMenu: View {
    let project: Project

    var body: some View {
        Menu {
            ForEach(TranscriptExport.Format.allCases) { format in
                Button(format.title) { TranscriptExport.save(project, as: format) }
            }
            Divider()
            Button("Copy all text") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(TranscriptExport.render(project, as: .text), forType: .string)
            }
        } label: {
            Label("Export", systemImage: "square.and.arrow.up")
        }
        .disabled((project.entries ?? []).isEmpty)
    }
}
