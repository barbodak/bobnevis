import AppKit
import BobnevisCore
import BobnevisStorage
import UniformTypeIdentifiers

/// Saves a section's transcript as subtitles (SRT or WebVTT).
enum SubtitleExport {
    static func render(_ entry: Entry, vtt: Bool) -> String {
        let segments = entry.segments.isEmpty
            ? [TranscriptSegment(start: 0, end: max(entry.duration, 1), text: entry.text)]
            : entry.segments
        // If the user edited the text, subtitles follow the edit when segment count allows.
        let cues = SubtitleBuilder.cues(from: segments)
        return vtt ? SubtitleBuilder.vtt(cues) : SubtitleBuilder.srt(cues)
    }

    @MainActor
    static func save(_ entry: Entry) {
        let panel = NSSavePanel()
        let base = ((entry.sourceName ?? "transcript") as NSString).deletingPathExtension
        panel.nameFieldStringValue = "\(base).fa.srt"
        panel.allowedContentTypes = [UTType(filenameExtension: "srt") ?? .plainText, UTType(filenameExtension: "vtt") ?? .plainText]
        panel.allowsOtherFileTypes = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let vtt = url.pathExtension.lowercased() == "vtt"
        try? render(entry, vtt: vtt).write(to: url, atomically: true, encoding: .utf8)
    }

    /// Writes `video.fa.srt` beside the original video (found through its bookmark).
    @MainActor
    static func saveNextToSource(_ entry: Entry) {
        guard let bookmark = entry.sourceBookmark else { return }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &stale) else { return }
        write(entry, nextTo: url)
        NSWorkspace.shared.activateFileViewerSelecting([subtitleURL(for: url)])
    }

    static func write(_ entry: Entry, nextTo source: URL) {
        try? render(entry, vtt: false).write(to: subtitleURL(for: source), atomically: true, encoding: .utf8)
    }

    static func subtitleURL(for source: URL) -> URL {
        let lang = entry_language_suffix
        return source.deletingPathExtension().appendingPathExtension("\(lang).srt")
    }

    private static let entry_language_suffix = "fa"
}
